# shellcheck shell=bash
# Шаги сборки, общие для всех плат; подключается из build.sh.
# $REPO — корень репозитория; шаги после fetch_sources и add_kernel_patches
# выполняются внутри $REPO/openwrt.

# --- Идемпотентное копирование (для --inc: не дёргать mtime неизменных файлов) ---

# Копирует файл, только если он отличается; mtime источника сохраняется (-p),
# поэтому неизменные файлы не триггерят пересборку в make.
copy_file_p() {
	local src=$1 dst=$2
	if [ -f "$dst" ] && cmp -s "$src" "$dst"; then
		return 0
	fi
	\cp -p "$src" "$dst"
}

# Манифесты копий: помним, какие файлы и из какого источника мы положили в
# целевой каталог, чтобы при --inc удалять из дерева только наши устаревшие
# копии и не трогать чужие/апстримные файлы в том же каталоге. Каталог лежит
# вне сборочных деревьев: переживает autobuild clean и prepare; при полном
# сбросе деревьев устаревшие записи просто не находят файлов и перезаписываются.
# Копии, сделанные старой версией скрипта до появления манифеста, на первом
# --inc не отслеживаются — для их чистки нужен полный сброс дерева.
COPY_STATE="$REPO/.agent/copy-manifests"

_copy_manifest_file() {
	local dst=$1
	mkdir -p "$COPY_STATE"
	printf '%s/copies-%s.list' "$COPY_STATE" \
		"$(printf '%s' "$dst" | sha256sum | cut -d' ' -f1)"
}

# Удаляет пустые каталоги, оставшиеся после удаления файла $2 внутри $1.
_prune_empty_dirs() {
	local base=$1 rel=$2 dir
	dir=$(dirname -- "$rel")
	while [ "$dir" != "." ] && [ "$dir" != "/" ]; do
		rmdir -- "$base/$dir" 2>/dev/null || break
		dir=$(dirname -- "$dir")
	done
}

# Синхронизирует манифест для пары источник→цель и удаляет устаревшие копии.
# $1 — абсолютный путь источника, $2 — абсолютный путь цели, $3 — файл со
# списком текущих относительных путей источника (по одному на строку).
_copy_manifest_sync() {
	local src=$1 dst=$2 list=$3
	local mf tmp rel owner owners remaining last
	local -A owners_map=()
	local -A current=()

	mf=$(_copy_manifest_file "$dst")
	if [ -f "$mf" ]; then
		while IFS=$'\t' read -r rel owner; do
			[ -n "$rel" ] || continue
			owners_map["$rel"]+="${owner}"$'\n'
		done <"$mf"
	fi
	while IFS= read -r rel; do
		[ -n "$rel" ] || continue
		current["$rel"]=1
	done <"$list"

	for rel in "${!owners_map[@]}"; do
		owners=${owners_map[$rel]}
		printf '%s' "$owners" | grep -Fxq -- "$src" || continue
		[ -n "${current[$rel]:-}" ] && continue
		remaining=$(printf '%s\n' "$owners" | grep -Fxv -- "$src" || true)
		if [ -n "$remaining" ]; then
			# Путь принадлежит ещё одному источнику (например, common и
			# boards): возвращаем его версию, не удаляя файл.
			owners_map["$rel"]="$remaining"$'\n'
			last=$(printf '%s\n' "$remaining" | tail -n1)
			if [ -e "$last/$rel" ]; then
				mkdir -p "$dst/$(dirname -- "$rel")"
				\cp -P -p -- "$last/$rel" "$dst/$rel"
			fi
		else
			unset 'owners_map[$rel]'
			rm -f -- "$dst/$rel"
			_prune_empty_dirs "$dst" "$rel"
		fi
	done

	for rel in "${!current[@]}"; do
		owners=${owners_map[$rel]:-}
		if ! printf '%s' "$owners" | grep -Fxq -- "$src"; then
			owners_map["$rel"]="${owners}${src}"$'\n'
		fi
	done

	tmp=$(mktemp "$COPY_STATE/.manifest.XXXXXX")
	{
		while IFS= read -r rel; do
			[ -n "$rel" ] || continue
			while IFS= read -r owner; do
				[ -n "$owner" ] || continue
				printf '%s\t%s\n' "$rel" "$owner"
			done <<<"${owners_map[$rel]}"
		done < <(printf '%s\n' "${!owners_map[@]}" | sort)
	} >"$tmp"
	mv -f -- "$tmp" "$mf"
}

# Копирует все *.patch из каталога в целевой (идемпотентно, mtime сохраняется)
# и убирает из цели ранее скопированные отсюда патчи, которых больше нет.
copy_patches() {
	local src=$1 dst=$2 p rel src_abs dst_abs list
	mkdir -p "$dst"
	src_abs=$(realpath -m -- "$src")
	dst_abs=$(cd "$dst" && pwd)
	list=$(mktemp)
	if [ -d "$src" ]; then
		for p in "$src"/*.patch; do
			[ -f "$p" ] || continue
			rel=$(basename -- "$p")
			copy_file_p "$p" "$dst/$rel"
			printf '%s\n' "$rel" >>"$list"
		done
	fi
	sort -o "$list" "$list"
	_copy_manifest_sync "$src_abs" "$dst_abs" "$list"
	rm -f -- "$list"
}

# Копирует дерево поверх, сохраняя mtime файлов (-p): изменённые файлы
# копируются, неизменные сохраняют старое время; ранее скопированные отсюда
# и удалённые из источника файлы убираются из цели.
copy_tree_p() {
	local src=$1 dst=$2 rel src_abs dst_abs list
	mkdir -p "$dst"
	[ -d "$src" ] || { echo "ошибка: каталог-источник не найден: $src" >&2; return 1; }
	src_abs=$(realpath -m -- "$src")
	dst_abs=$(cd "$dst" && pwd)
	list=$(mktemp)
	(
		cd "$src" &&
			find . \( -type f -o -type l \) -print |
			sed 's|^\./||' | LC_ALL=C sort
	) >"$list"
	while IFS= read -r rel; do
		[ -n "$rel" ] || continue
		mkdir -p "$dst/$(dirname -- "$rel")"
		if [ -L "$src/$rel" ]; then
			if [ -L "$dst/$rel" ] &&
				[ "$(readlink -- "$dst/$rel")" = "$(readlink -- "$src/$rel")" ]; then
				continue
			fi
			rm -f -- "$dst/$rel"
			\cp -P -p -- "$src/$rel" "$dst/$rel"
		else
			copy_file_p "$src/$rel" "$dst/$rel"
		fi
	done <"$list"
	_copy_manifest_sync "$src_abs" "$dst_abs" "$list"
	rm -f -- "$list"
}

# --- Состояние для --inc -----------------------------------------------------
# Маркеры лежат в openwrt/tmp/.build-state: каталог в .gitignore, поэтому
# `autobuild clean` (git clean -f -d, без -x) его не трогает, а полный сброс
# дерева (git clean -dffx) стирает вместе с tmp — тогда всё выполняется заново.
INCR_STATE=tmp/.build-state

# Отпечаток набора фидов: feeds.conf.default + HEAD каждого клонированного фида.
feeds_fingerprint() {
	local d
	{
		if [ -f feeds.conf.default ]; then sha256sum <feeds.conf.default; fi
		for d in feeds/*/; do
			[ -d "$d/.git" ] || continue
			printf '%s %s\n' "$(basename "$d")" "$(git -C "$d" rev-parse HEAD 2>/dev/null || echo none)"
		done
	} | sha256sum | cut -d' ' -f1
}

# Полный install фидов + запись маркера (используется и в fallback-путях,
# когда маркер пришлось инвалидировать).
feeds_install_now() {
	local fp
	mkdir -p "$INCR_STATE"
	./scripts/feeds install -a
	fp=$(feeds_fingerprint)
	printf '%s\n' "$fp" >"$INCR_STATE/feeds.installed"
}

# Ставит симлинки фидов, только если набор фидов изменился (или маркера нет).
feeds_install_maybe() {
	local marker="$INCR_STATE/feeds.installed" fp cur
	mkdir -p "$INCR_STATE"
	fp=$(feeds_fingerprint)
	cur=$(cat "$marker" 2>/dev/null || true)

	if [ -n "$cur" ] && [ "$cur" = "$fp" ] && [ -n "$(ls -A package/feeds 2>/dev/null || true)" ]; then
		echo "==> feeds install: пропуск (отпечаток фидов ${fp:0:12} не менялся)"
		return 0
	fi

	echo "==> feeds install: полный (было: ${cur:-нет}, стало: $fp)"
	feeds_install_now
}

# Сбрасывает маркер установленных фидов (если defconfig потерял пакеты).
feeds_forget_installed() {
	rm -f "$INCR_STATE/feeds.installed"
}

# Хэш board-конфига и CCACHE_DIR. add_config дописывает константы (пакеты
# TF-A для 4/8 ГБ, DEVEL/CCACHE); их правки попадают в отпечаток через хэш
# scripts/ в build_fingerprint. Используется в build_fingerprint, поэтому
# смена CCACHE_DIR тоже инвалидирует --inc. Пропуск перезаписи .config и
# `make defconfig` по этому хэшу сознательно НЕ делается: в t22 такой пропуск
# откатили — прогон упал на syncconfig с новым символом NVME_MULTIPATH (NEW).
# Defconfig выполняется всегда.
config_input_fingerprint() {
	{ sha256sum <"$1"; printf '%s\n' "${CCACHE_DIR:-}"; } | sha256sum | cut -d' ' -f1
}

# Пакеты, выбранные в board-конфиге (=y), но отсутствующие в .config.
# Используется для проверки, что пропуск feeds install не «сломал» конфиг.
missing_config_packages() {
	local cfg=$1 p
	# `|| true`: при set -o pipefail последний неудачный grep в цикле иначе
	# делает функцию неуспешной (а пустой список отсутствующих — это норма).
	{ grep -oE '^CONFIG_PACKAGE_[A-Za-z0-9_.+-]+=y$' "$cfg" |
		sed 's/^CONFIG_PACKAGE_//; s/=y$//' |
		while IFS= read -r p; do
			grep -qF "CONFIG_PACKAGE_$p=" .config || printf '%s\n' "$p"
		done; } || true
}

# Отпечаток всех входных данных сборки (наши файлы, board-конфиг и CCACHE_DIR,
# HEAD деревьев, набор фидов).
# Если он не менялся с прошлой успешной сборки и образы на месте, --inc сразу
# сообщает «нечего делать». Вызывать из каталога openwrt.
build_fingerprint() {
	{
		find "$REPO/build.sh" "$REPO/pins.conf" "$REPO/scripts" "$REPO/boards" "$REPO/common" \
			-type f -print0 2>/dev/null | sort -z | xargs -0 sha256sum
		config_input_fingerprint "$REPO/boards/$BOARD/configs/$VARIANT.config"
		git -C "$REPO/openwrt" rev-parse HEAD 2>/dev/null || true
		git -C "$REPO/mtk-openwrt-feeds" rev-parse HEAD 2>/dev/null || true
		feeds_fingerprint
	} | sha256sum | cut -d' ' -f1
}

# Все образы на месте (проверка для «нечего делать»).
images_present() {
	local d=bin/targets/mediatek/filogic
	[ -f "$d/openwrt-mediatek-filogic-bananapi_bpi-r4-squashfs-sysupgrade.itb" ] &&
		[ -f "$d/openwrt-mediatek-filogic-bananapi_bpi-r4-8gb-squashfs-sysupgrade.itb" ] &&
		[ -f "$d/openwrt-mediatek-filogic-bananapi_bpi-r4-nand-snand-img.bin" ] &&
		[ -f "$d/openwrt-mediatek-filogic-bananapi_bpi-r4-nand-8gb-snand-img.bin" ]
}

# Читает pins.conf; значение, уже заданное в окружении, имеет приоритет.
load_pins() {
	local key value
	while IFS='=' read -r key value; do
		case $key in ''|\#*) continue ;; esac
		[ -n "${!key:-}" ] || export "$key=$value"
	done < "$1"
}

# Готовит один источник: сброс и очистка дерева (кроме clean_exclude),
# затем переключение на закреплённый коммит.
fetch_source() {
	local dir=$1 url=$2 branch=$3 commit=$4 clean_exclude=${5:-}
	local -a clean_args=(-dffx)
	if [ -n "$clean_exclude" ]; then
		clean_args+=(-e "$clean_exclude")
	fi

	if [ ! -d "$dir/.git" ]; then
		rm -rf "$dir"
		git clone --single-branch --branch "$branch" "$url" "$dir"
	else
		git -C "$dir" reset --hard HEAD
		git -C "$dir" clean "${clean_args[@]}"
		# Докачиваем, если закреплённого коммита нет локально.
		git -C "$dir" cat-file -e "$commit^{commit}" 2>/dev/null || git -C "$dir" fetch origin "$branch"
	fi
	git -C "$dir" checkout "$commit"
}

fetch_sources() {
	# Скачанные исходники сохраняем; удаляем вложенные репозитории фидов
	# и всё состояние сборки.
	fetch_source openwrt https://github.com/openwrt/openwrt.git openwrt-25.12 "$OPENWRT_COMMIT" /dl
	fetch_source mtk-openwrt-feeds https://github.com/mediatek/mtk-openwrt-feeds main "$MTK_COMMIT"
}

# Инкрементальный вариант fetch_source: дерево не трогаем, если оно уже на
# закреплённом коммите. Сброс нужен только когда пин в pins.conf изменился или
# клона нет — тогда filetime-кэш этого дерева теряется, о чём пишем в лог.
check_source_pin() {
	local dir=$1 url=$2 branch=$3 commit=$4 clean_exclude=${5:-}
	local cur

	if [ ! -d "$dir/.git" ]; then
		echo "==> $dir: нет git-клона — полный fetch и сброс"
		fetch_source "$dir" "$url" "$branch" "$commit" "$clean_exclude"
		return
	fi

	cur=$(git -C "$dir" rev-parse --verify HEAD 2>/dev/null || true)
	if [ "$cur" = "$commit" ]; then
		echo "==> $dir: уже на ${commit:0:8} (пин совпадает, сброс не нужен)"
		return
	fi

	echo "==> $dir: HEAD ${cur:0:8} не совпадает с пином ${commit:0:8}"
	echo "    пин изменился — дерево сбрасывается полностью, кэш для него теряется"
	fetch_source "$dir" "$url" "$branch" "$commit" "$clean_exclude"
}

# fetch_sources для --inc: сбрасываем дерево только при смене пина.
fetch_sources_inc() {
	check_source_pin openwrt https://github.com/openwrt/openwrt.git openwrt-25.12 \
		"$OPENWRT_COMMIT" /dl
	check_source_pin mtk-openwrt-feeds https://github.com/mediatek/mtk-openwrt-feeds main \
		"$MTK_COMMIT"
}

# Патчи ядра для всех плат кладём в MTK-фид, поэтому шаг prepare автоборки
# кладёт их рядом с патчами MediaTek.
add_kernel_patches() {
	copy_patches "$REPO/common/patches/kernel" \
		mtk-openwrt-feeds/25.12/files/target/linux/mediatek/patches-6.12

	# История обхода (снят 2026-12-06). MTK-фид 8074fe5b (2026-11-03) заменил
	# драйвер Aeonsemi AS21xxx на v2.5.3 (as2xxxx.c), и мы молча удаляли патч
	# 999-ephy-as21xxx-02-update-driver-to-v2.5.3.patch, чтобы остаться на
	# прежнем драйвере: на BPI-R4 Pro 8X комбо-порт LAN (PHY Aeonsemi за портом 5
	# MxL862xx, mxl_lan5) с новым драйвером поднимал медный линк 1G, но кадры не
	# проходили (rx_packets оставался 0 и в бридже, и вне его). В ветке «только
	# BPI-R4 wired 4/8 ГБ» этот обход не нужен: у BPI-R4 PHY Aeonsemi нет, Pro 8X
	# из проекта исключён, а сам патч в закреплённом MTK присутствует. Больше
	# ничего за драйвером не тянулось (firmware as21x1x_fw.bin и
	# CONFIG_AS21XXX_PHY не менялись), так что удаление обхода безопасно.
}

# Патчи, которые все платы берут из common/patches: поддержка NVMe/NAND/MMC
# в U-Boot, NVMe DT-overlay и загрузка через fitblk. Отдельно — host-пакет dtc:
# с системным gcc 15 его meson (werror=true) падает на const-qualifier в
# libfdt, поэтому кладём туда наш патч (см. common/patches/dtc/).
add_common_tree_patches() {
	copy_patches "$REPO/common/patches/uboot" package/boot/uboot-mediatek/patches
	copy_patches "$REPO/common/patches/target" target/linux/mediatek/patches-6.12
	copy_patches "$REPO/common/patches/dtc" package/utils/dtc/patches
}

# Файлы, попадающие в образ: common/files, затем файлы платы поверх них.
add_files() {
	local srcpkg pkgdir pkgname build_stamp

	copy_tree_p "$REPO/common/files" files
	copy_tree_p "$REPO/boards/$BOARD/files" files

	# Наши собственные пакеты (LuCI-приложения и прочее) кладём в package/,
	# чтобы они собирались как локальные пакеты. Делается именно здесь,
	# в add_files(): это ПОСЛЕ autobuild.sh clean, который чистит
	# неотслеживаемые файлы в openwrt/ (git clean -f -d) и иначе снёс бы их —
	# та же ловушка, что и с нашими kernel-патчами (см. build.sh).
	# Метаданные пакетов после копирования сбрасываются ниже в build.sh
	# (rm -rf tmp/info), иначе mtime-кэш не увидит новые пакеты.
	if [ -d "$REPO/common/packages" ]; then
		copy_tree_p "$REPO/common/packages" package
		# Свежий mtime для файлов наших пакетов. copy_tree_p использует cp -p и
		# тащит mtime из репозитория, а его значение уезжает в образ и в заголовок
		# Last-Modified статики LuCI. Если mtime не меняется от сборки к сборке,
		# браузер считает кэш свежим (эвристика по Last-Modified) и показывает
		# старую страницу даже после прошивки — так было с view/fan.js.
		for srcpkg in "$REPO"/common/packages/*/; do
			[ -f "$srcpkg/Makefile" ] || continue
			pkgname=$(basename -- "$srcpkg")
			pkgdir="package/$pkgname"
			[ -d "$pkgdir" ] || continue
			find "$pkgdir" -type f -exec touch {} +
			# apk ставит файлы с временем из get_source_date_epoch.sh, а для
			# каталога пакета он берёт дату коммита OpenWrt (в нашем случае
			# 2026-12-05). В итоге Last-Modified статики LuCI не менялся от
			# сборки к сборке, и браузер показывал старую страницу. Штатный
			# способ переопределить время — файл version.date в каталоге пакета.
			date +%s >"$pkgdir/version.date"
			# apk не переустанавливает файл, если его содержимое не изменилось,
			# и старый mtime остаётся в образе. Поэтому в конец каждого .js
			# добавляем метку сборки: содержимое меняется, файл переписывается,
			# Last-Modified обновляется и браузер перезапрашивает страницу LuCI.
			build_stamp=$(date +%s)
			find "$pkgdir" -name '*.js' -type f -exec \
				sh -c 'printf "\n/* build %s */\n" "$1" >>"$2"' _ "$build_stamp" {} \;
			# Форсируем переупаковку: при неизменном Makefile OpenWrt не
			# пересобирает пакет, и в образе остаётся файл со старым mtime —
			# тогда Last-Modified статики не меняется и браузер держит кэш.
			# Наши пакеты маленькие, пересборка занимает секунды.
			rm -rf build_dir/target-*"/$pkgname" 2>/dev/null || true
		done
	fi
}

add_after_feeds() {
	# Если у платы есть свой fit.sh, подменяем штатный; иначе остаётся
	# апстримный.
	if [ -f "$REPO/boards/$BOARD/fit.sh" ]; then
		copy_file_p "$REPO/boards/$BOARD/fit.sh" package/utils/fitblk/files/fit.sh
	fi
}

# Ставит значение символа .config: убирает прежнюю строку (в том числе
# «# CONFIG_X is not set») и дописывает в конец, чтобы значение из add_config
# имело приоритет и в файле не было дубликатов (kconfig иначе ругается
# «warning: override», а make читает последнее значение).
set_config() {
	local cfg=${3:-.config}
	sed -i "/^$1=/d; /^# $1 is not set$/d" "$cfg"
	echo "$1=$2" >>"$cfg"
}

# Дописывается в .config после defconfig: trusted-firmware-a под 4 ГБ RAM и
# ccache. CONFIG_CCACHE объявлен в config/Config-devel.in под `if DEVEL`,
# поэтому нужен и CONFIG_DEVEL (на саму сборку он не влияет — других проверок
# CONFIG_DEVEL в правилах нет). Каталог кэша задаём явно — тот же, что build.sh
# экспортирует в CCACHE_DIR: пустое значение означает $(TOPDIR)/.ccache,
# который стирает полный сброс сборочного дерева.
add_config() {
	local cfg=${1:-.config}
	set_config CONFIG_PACKAGE_trusted-firmware-a-mt7988-emmc-comb-4bg y "$cfg"
	set_config CONFIG_PACKAGE_trusted-firmware-a-mt7988-sdmmc-comb-4bg y "$cfg"
	set_config CONFIG_PACKAGE_trusted-firmware-a-mt7988-spim-nand-ubi-comb-4bg y "$cfg"
	set_config CONFIG_DEVEL y "$cfg"
	set_config CONFIG_CCACHE y "$cfg"
	set_config CONFIG_CCACHE_DIR "\"${CCACHE_DIR:-$HOME/.ccache}\"" "$cfg"
}
