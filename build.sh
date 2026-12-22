#!/bin/bash
# Сборка одного варианта платы:
#
#   ./build.sh bpi-r4 wired          # полный сброс деревьев и полная сборка
#   ./build.sh bpi-r4 wired --inc    # инкрементально, без сброса деревьев
#     board:   bpi-r4                     (boards/<board>/board.sh)
#     variant: wired                      (boards/<board>/configs/<variant>.config)
#
# Запускать из корня репозитория. Без --inc исходники в ./openwrt и
# ./mtk-openwrt-feeds сбрасываются и очищаются (reset --hard + clean -dffx);
# сохраняется только ./openwrt/dl (скачанные исходники). При --inc сброса нет,
# пока HEAD в дереве совпадает с pins.conf: тогда между сборками живёт
# filetime-кэш openwrt/.ab/keep, prepare возвращает неизменённым файлам прежние
# mtime, и make пересобирает только затронутое. Если пин разошёлся, дерево всё
# равно сбрасывается полностью — об этом пишется в лог.
# Образы появляются в openwrt/bin/targets/mediatek/filogic.
#
# Параллелизм и кэш компилятора: JOBS=$(nproc) задач (все ядра; можно понизить
# через JOBS=20 …), ccache в $HOME/.ccache (если HOME только для чтения —
# в .agent/ccache), max_size 20 GiB (при 10G кэш переполнялся).
# MTK autobuild собирает с -j$((nproc+1)) (autobuild/unified/rules), а nproc
# учитывает OMP_NUM_THREADS, поэтому OMP_NUM_THREADS=JOBS-1 даёт ровно -jJOBS
# без правок в чужом дереве фида.
#
# Лог сборки: .agent/logs/build-<board>-<variant>-<дата>-<время>.log, ссылка
# .agent/logs/build-latest.log; вывод дублируется в консоль.
#
# Точечная пересборка в уже готовом дереве (без ./build.sh):
#   cd openwrt
#   make target/linux/clean && make target/linux/compile    # target-патчи
#   make package/<имя>/clean && make package/<имя>/compile  # один пакет
#   make -j$(nproc)                                        # дособрать всё
#   make -j$(nproc) V=s                                    # подробный лог
#
# То, что общее для всех плат, лежит в common/, специфичное — в boards/.
# Ревизии upstream — в pins.conf.
set -euo pipefail

usage_text() {
	cat <<'EOF'
usage: ./build.sh bpi-r4 wired [--inc]

  --inc  инкрементальная сборка: ./openwrt и ./mtk-openwrt-feeds не
         сбрасываются, если они уже на коммитах из pins.conf; перед prepare
         выполняется `autobuild.sh filogic clean`, который сохраняет
         filetime-кэш openwrt/.ab/keep (make пересобирает только изменившееся).
         Без флага — полный сброс: reset --hard + clean -dffx.
EOF
}

usage() {
	local rc=${1:-1}
	if [ "$rc" -eq 0 ]; then
		usage_text
	else
		usage_text >&2
	fi
	exit "$rc"
}

# -h|--help обрабатывается в любом месте аргументов до проверки платы.
for arg in "$@"; do
	case $arg in
		-h|--help) usage 0 ;;
	esac
done

BOARD=
VARIANT=
INC=0
positional=()
for arg in "$@"; do
	case $arg in
		--inc) INC=1 ;;
		-*) echo "неизвестный аргумент: $arg" >&2; usage ;;
		*) positional+=("$arg") ;;
	esac
done
[ "${#positional[@]}" -eq 2 ] || usage
BOARD=${positional[0]}
VARIANT=${positional[1]}

[ -f "boards/$BOARD/board.sh" ] || usage
[ -f "boards/$BOARD/configs/$VARIANT.config" ] || usage

REPO=$(pwd)
# Оба файла подключаются по вычисляемому пути (плата задаётся аргументом).
# shellcheck disable=SC1090
. "$REPO/scripts/common.sh"
# shellcheck disable=SC1090
. "$REPO/boards/$BOARD/board.sh"

# Профиль MediaTek autobuild без Wi-Fi: проводной BPI-R4.
PROFILE=filogic

# Параллелизм: по требованию владельца используем все доступные ядра.
# MTK autobuild собирает с -j$((nproc+1)), а nproc учитывает OMP_NUM_THREADS:
# OMP_NUM_THREADS=JOBS-1 превращает это в ровно -jJOBS. Если 24 задачи упрутся
# в 31 ГиБ RAM (OOM), JOBS можно понизить из окружения: JOBS=20 ./build.sh …
JOBS=${JOBS:-$(nproc)}
export OMP_NUM_THREADS=$((JOBS - 1))

# fakeroot: сборка идёт не от root, а apk при установке пакетов в rootfs
# пытается выставить владельца 0:0. В окружении без capabilities (WSL2,
# песочница) реальный chown()/lchown() возвращает EINVAL вместо привычного
# EPERM, и libfakeroot пробрасывает эту ошибку наружу: apk считает, что
# «failed to preserve …: owner», копит 505 таких ошибок и package/install
# падает с exit 99. FAKEROOTDONTTRYCHOWN=1 заставляет fakeroot не дёргать
# реальный syscall, а только эмулировать владельца — это его штатный режим
# для non-root. Проверено: до фикса — 6569 строк «failed to preserve» и
# Error 99, после — ноль и «OK: 64.9 MiB in 512 packages».
export FAKEROOTDONTTRYCHOWN=1

# Скачивание исходников: первым зеркалом идёт sources.cdn.openwrt.org
# (download.pl берёт DOWNLOAD_MIRROR раньше URL из Makefile), а CURL_OPTIONS
# обрывает соединения, которые отдают меньше 20 КБ/с дольше минуты: в этой сети
# апстрим-зеркала (sourceware, infraroot, savannah) иногда висят на сотнях байт
# в секунду, и без обрыва скачивание 641 МиБ занимает часы.
export DOWNLOAD_MIRROR="${DOWNLOAD_MIRROR:-https://sources.cdn.openwrt.org}"
export CURL_OPTIONS="${CURL_OPTIONS:---speed-limit 20000 --speed-time 60}"

# ccache: держим вне сборочных деревьев (иначе его стирает полный сброс),
# 20 GiB — с запасом под повторные сборки 4/8 ГБ и оба объёма RAM (при 10G
# кэш переполнялся, доля промахов доходила до ~69 %). Основной каталог —
# $HOME/.ccache; если HOME недоступен на запись (песочница, чужой HOME),
# откатываемся на .agent/ccache (он в .gitignore).
export CCACHE_DIR="${CCACHE_DIR:-$HOME/.ccache}"
export CCACHE_MAXSIZE="${CCACHE_MAXSIZE:-20G}"
command -v ccache >/dev/null ||
	{ echo "ошибка: ccache не найден (apt install ccache)" >&2; exit 1; }
if ! mkdir -p "$CCACHE_DIR" 2>/dev/null || [ ! -w "$CCACHE_DIR" ]; then
	echo "==> внимание: $CCACHE_DIR недоступен на запись — кэш в $REPO/.agent/ccache" >&2
	export CCACHE_DIR="$REPO/.agent/ccache"
	mkdir -p "$CCACHE_DIR"
fi

# Логи: файл с датой/временем в .agent/logs + ссылка build-latest.log.
LOG_DIR="$REPO/.agent/logs"
LOG_FILE="$LOG_DIR/build-$BOARD-$VARIANT-$(date +%Y%m%d-%H%M%S).log"
mkdir -p "$LOG_DIR"
ln -sfn "$(basename "$LOG_FILE")" "$LOG_DIR/build-latest.log"

# Краткая статистика ccache: видно, растёт ли кэш и сколько попаданий.
ccache_stats() {
	ccache -s 2>/dev/null |
		grep -E 'Cacheable calls|Hits:|Misses:|Cache size|Stats updated' || true
}

main() {
	load_pins "$REPO/pins.conf"

	if [ "$INC" = 1 ]; then
		echo "==> $BOARD/$VARIANT: инкрементально (--inc), сброс только при смене пина"
	else
		echo "==> $BOARD/$VARIANT: полный сброс деревьев"
	fi
	echo "==> лог: $LOG_FILE"
	# Фактические параметры параллелизма: nproc учитывает OMP_NUM_THREADS,
	# поэтому «ядер» и «nproc» здесь могут отличаться — автоборка считает от nproc.
	echo "==> параллелизм: ядер=$(getconf _NPROCESSORS_ONLN), JOBS=$JOBS," \
		"OMP_NUM_THREADS=$OMP_NUM_THREADS, autobuild получит -j$(($(nproc) + 1))"
	echo "==> ccache: DIR=$CCACHE_DIR, MAXSIZE=$CCACHE_MAXSIZE"

	if [ "$INC" = 1 ]; then
		fetch_sources_inc
	else
		fetch_sources
	fi

	cd openwrt

	if [ "$INC" = 1 ]; then
		mkdir -p "$INCR_STATE"
		# Если входные данные (наши файлы, HEAD деревьев, набор фидов) не
		# менялись с прошлой успешной сборки и образы на месте — делать нечего.
		fp=$(build_fingerprint)
		if [ -f "$INCR_STATE/fingerprint" ] &&
			[ "$(cat "$INCR_STATE/fingerprint")" = "$fp" ] && images_present; then
			echo "==> нечего делать: входные данные не менялись (${fp:0:12})"
			echo "    для принудительной сборки удалите $INCR_STATE/fingerprint"
			echo "    или запустите ./build.sh $BOARD $VARIANT без --inc"
			return 0
		fi
		echo "==> --inc: входные данные изменились (${fp:0:12}), пересобираем"

		# Дерево не сбрасывалось — сначала убираем результаты прошлой сборки.
		# `clean` (а не `fullclean`) сохраняет filetime-кэш .ab/keep: prepare
		# вернёт неизменённым файлам старые mtime, и make пересоберёт только
		# затронутое.
		echo "==> autobuild.sh $PROFILE clean (filetime-кэш .ab/keep сохраняется)"
		bash ../mtk-openwrt-feeds/autobuild/unified/autobuild.sh "$PROFILE" clean
	fi

	# Патчи кладём ПОСЛЕ clean и ДО prepare.
	# autobuild clean делает `git checkout .`/`git clean -f -d` в том числе в
	# mtk-openwrt-feeds, поэтому скопированные туда наши патчи (999-sfp-*,
	# 999-eth-21) он удалял — и `--inc` собирался без них (в логе это строки
	# «Удаление 25.12/files/target/linux/mediatek/patches-6.12/999-sfp-22-…»).
	# Чистая сборка (без --inc) clean не запускает, поэтому там всё работало, а
	# локальный --inc молча терял SFP-фиксы. Подоболочка возвращает cwd в
	# openwrt: copy_patches пишет в mtk-openwrt-feeds относительно корня репо.
	( cd "$REPO" && add_kernel_patches )

	echo "==> autobuild.sh $PROFILE prepare"
	bash ../mtk-openwrt-feeds/autobuild/unified/autobuild.sh "$PROFILE" prepare

	board_tree
	add_files

	# Наши перезаписи копируются с сохранением mtime (cp -p), поэтому make
	# считает кэш дампов пакетов (tmp/info/.packageinfo-*) и уже сгенерированные
	# метаданные (tmp/.packageinfo, tmp/.config-package.in) актуальными и не
	# сканирует дерево заново. Из-за этого символы из наших перезаписей не
	# попадают в kconfig и молча становятся «мёртвыми» (=y игнорируется): так
	# было с trusted-firmware-a-mt7988-{emmc,sdmmc,spim-nand-ubi}-comb-4bg —
	# образы 8 ГБ собирались из устаревших bl2 в staging_dir, а чистая сборка
	# падала на отсутствующем mt7988-*-comb-4bg-bl2.img.
	# Кэш tmp/info обязателен к удалению: он ключуется по mtime Makefile, а
	# наши файлы приносят старый mtime, поэтому без этого метаданные не
	# обновляются.
	rm -rf tmp/info
	rm -f tmp/.packageinfo tmp/.config-package.in tmp/.packagedeps \
		tmp/.packageauxvars tmp/.packageusergroup
	# Метка времени сборки. OpenWrt берёт SOURCE_DATE_EPOCH из даты коммита
	# (scripts/get_source_date_epoch.sh) и ставит её же как mtime файлов в
	# образе. Тогда Last-Modified статики LuCI не меняется от сборки к сборке,
	# и браузер показывает старую страницу даже после прошивки (так было с
	# view/fan.js). version.date в корне дерева переопределяет значение на
	# текущее время сборки: содержимое файлов от этого не меняется, но кэш
	# браузера инвалидируется. Файл создаётся после autobuild clean (иначе его
	# удалил бы git clean) и до make.
	date +%s >version.date


	./scripts/feeds update -a
	feeds_install_maybe

	# Гигиена staging: часть пакетов при пересборке накапливает мусор в build_dir,
	# и он попадает в образ. ca-certificates дописывает дубли *_2.crt, *_3.crt
	# (в чистой сборке 121 сертификат, после нескольких --inc — 239), pciutils
	# оставляет устаревший dev-симлинк libpci.so. Чистим их перед каждой сборкой:
	# пакеты маленькие, пересборка занимает секунды. pciutils лежит в фиде,
	# поэтому путь идёт через package/feeds/packages/ и чистить его нужно уже
	# после установки фидов; отсутствие каталога не скрываем молча.
	for pkg in package/system/ca-certificates package/feeds/packages/pciutils; do
		if [ ! -d "$pkg" ]; then
			echo "==> гигиена staging: $pkg отсутствует — clean пропущен" >&2
			continue
		fi
		echo "==> гигиена staging: make $pkg/clean"
		make "$pkg/clean"
	done

	add_after_feeds

	# .config: всегда перезаписываем и гоняем make defconfig. Попытка пропускать
	# это при неизменном конфиге (t22) оказалась небезопасной: без defconfig
	# ядро получает «NEW»-символы и падает на syncconfig
	# («NVMe multipath support (NVME_MULTIPATH) [N/y/?] (NEW)»). Выигрыш ~1 мин
	# не стоит риска, поэтому defconfig выполняется как раньше.
	\cp "$REPO/boards/$BOARD/configs/$VARIANT.config" .config
	if ! make defconfig; then
		echo "==> defconfig упал — инвалидируем маркер фидов и ставим фиды заново"
		feeds_forget_installed
		feeds_install_now
		\cp "$REPO/boards/$BOARD/configs/$VARIANT.config" .config
		make defconfig
	fi

	# Проверка, что пропуск feeds install не «потерял» пакеты: сравниваем
	# набор отсутствующих с прошлым; если он вырос — переставляем фиды.
	missing=$(missing_config_packages "$REPO/boards/$BOARD/configs/$VARIANT.config")
	missing_prev=$(cat "$INCR_STATE/config.missing" 2>/dev/null || true)
	if [ "$missing" != "$missing_prev" ] && [ -f "$INCR_STATE/feeds.installed" ]; then
		echo "==> defconfig: набор отсутствующих пакетов изменился — переставляем фиды"
		feeds_forget_installed
		feeds_install_now
		\cp "$REPO/boards/$BOARD/configs/$VARIANT.config" .config
		make defconfig
		missing=$(missing_config_packages "$REPO/boards/$BOARD/configs/$VARIANT.config")
	fi
	mkdir -p "$INCR_STATE"
	printf '%s\n' "$missing" >"$INCR_STATE/config.missing"
	if [ -n "$missing" ]; then
		echo "==> .config: пакеты из board-конфига отсутствуют ($(printf '%s\n' "$missing" | wc -l)):"
		printf '%s\n' "$missing" | sed 's/^/    - /'
	fi

	add_config
	# Аудит: ccache/DEVEL должны попасть в .config, иначе кэш не включится.
	grep -E '^CONFIG_(DEVEL|CCACHE|CCACHE_DIR)=' .config || true
	echo "==> ccache до сборки:"
	ccache_stats

	echo "==> autobuild.sh $PROFILE build (-j$JOBS)"
	bash ../mtk-openwrt-feeds/autobuild/unified/autobuild.sh "$PROFILE" build

	echo "==> ccache после сборки:"
	ccache_stats

	# Отпечаток успешной сборки: следующий --inc без изменений сразу скажет
	# «нечего делать».
	mkdir -p "$INCR_STATE"
	build_fingerprint >"$INCR_STATE/fingerprint"
	echo "==> отпечаток сборки: $(cat "$INCR_STATE/fingerprint")"
	echo "==> готово, образы: openwrt/bin/targets/mediatek/filogic"
}

main "$@" 2>&1 | tee -a "$LOG_FILE"
