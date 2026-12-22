# export_fitblk_bootdev и апгрейд через fitblk (BPI-R4).
# NVMe: имя диска определяется из phandle pcie3 и sysfs (не хардкодится).

nvme_find_disk() {
	local pdev="$1" b real
	# Сначала ищем блочное устройство NVMe под найденным PCIe-контроллером
	# (для NVMe chosen/rootdisk указывает на &pcie3).
	if [ -n "$pdev" ]; then
		for b in /sys/class/block/nvme*n*; do
			[ -e "$b" ] || continue
			[ -e "$b/partition" ] && continue
			real="$(readlink -f "$b/device" 2>/dev/null)"
			case "$real" in
			"$pdev"/*)
				echo "/dev/${b##*/}"
				return 0
				;;
			esac
		done
	fi
	# Запасной поиск: NVMe-диск с разделами p1 и p2 (раскладка установщика).
	for b in /sys/class/block/nvme*n*; do
		[ -e "$b" ] || continue
		[ -e "$b/partition" ] && continue
		if [ -b "/dev/${b##*/}p1" ] && [ -b "/dev/${b##*/}p2" ]; then
			echo "/dev/${b##*/}"
			return 0
		fi
	done
	return 1
}

export_fitblk_bootdev() {
	# Определяем, с какого носителя смонтирован корень, по chosen/rootdisk,
	# и выставляем CI_METHOD/CI_KERNPART/CI_KERNVOLID для апгрейда.
	[ -e /sys/firmware/devicetree/base/chosen/rootdisk ] || return
	local rootdisk="$(cat /sys/firmware/devicetree/base/chosen/rootdisk)"
	local handle bootdev
	for handle in /sys/class/mtd/mtd*/of_node/volumes/*/phandle; do
		[ ! -e "$handle" ] && continue
		if [ "$rootdisk" = "$(cat "$handle")" ]; then
			if [ -e "${handle%/phandle}/volname" ]; then
				export CI_KERNPART="$(cat "${handle%/phandle}/volname")"
			elif [ -e "${handle%/phandle}/volid" ]; then
				export CI_KERNVOLID="$(cat "${handle%/phandle}/volid")"
			else
				return
			fi
			export CI_UBIPART="$(cat "${handle%%/of_node*}/name")"
			export CI_METHOD="ubi"
			return
		fi
	done
	for handle in /sys/class/mtd/mtd*/of_node/phandle; do
		[ ! -e "$handle" ] && continue
		if [ "$rootdisk" = "$(cat $handle)" ]; then
			bootdev="${handle%/of_node/phandle}"
			bootdev="${bootdev#/sys/class/mtd/}"
			export PART_NAME="/dev/$bootdev"
			export CI_METHOD="default"
			return
		fi
	done
	for handle in /sys/class/block/*/of_node/phandle; do
		[ ! -e "$handle" ] && continue
		if [ "$rootdisk" = "$(cat $handle)" ]; then
			bootdev="${handle%/of_node/phandle}"
			bootdev="${bootdev#/sys/class/block/}"
			export EMMC_KERN_DEV="/dev/$bootdev"
			export CI_METHOD="emmc"
			return
		fi
	done
	for handle in /sys/devices/platform/soc/*/of_node/phandle; do
		[ ! -e "$handle" ] && continue
		if [ "$rootdisk" = "$(cat $handle)" ]; then
			bootdev="${handle%/of_node/phandle}"
			NVME_DISK="$(nvme_find_disk "$bootdev")" || return
			export NVME_DISK
			# F-29: в uboot-envtools mediatek_filogic (30_uboot-envtools)
			# ветки nvme в case нет, поэтому /etc/fw_env.config на NVMe
			# создаёт board-скрипт 31-ubootenv-nvme (ubiattach SPI-NAND,
			# тома ubootenv/ubootenv2, без ubiformat). На железе не
			# проверялось.
			export CI_METHOD="nvme"
			return
		fi
	done
}

nvme_do_upgrade() {
	local itb="$1"
	local disk="${NVME_DISK:-}" p1 p2
	local p1_size p2_size itb_sectors

	if [ -z "$disk" ]; then
		disk="$(nvme_find_disk "")" || true
	fi
	if [ -z "$disk" ]; then
		echo "ERROR: NVMe disk not found"
		return 1
	fi
	p1="${disk}p1"
	p2="${disk}p2"

	if [ ! -b "$p1" ] || [ ! -b "$p2" ]; then
		echo "ERROR: NVMe partitions $p1/$p2 not found"
		return 1
	fi
	if [ ! -f "$itb" ]; then
		echo "ERROR: image $itb not found"
		return 1
	fi
	p1_size="$(cat "/sys/class/block/$(basename "$p1")/size" 2>/dev/null || echo 0)"
	p2_size="$(cat "/sys/class/block/$(basename "$p2")/size" 2>/dev/null || echo 0)"
	itb_sectors=$(( ($(wc -c < "$itb" 2>/dev/null || echo 0) + 511) / 512 ))
	if [ "$p1_size" -le 0 ] || [ "$p2_size" -le 0 ]; then
		echo "ERROR: NVMe partitions have zero size ($p1=$p1_size, $p2=$p2_size)"
		return 1
	fi
	if [ "$itb_sectors" -le 0 ] || [ "$itb_sectors" -gt "$p1_size" ] ||
		[ "$itb_sectors" -gt "$p2_size" ]; then
		echo "ERROR: image ($itb_sectors sectors) does not fit $p1/$p2 (${p1_size}/${p2_size} sectors)"
		return 1
	fi

	# ядро пишем в p1 (ext4), rootfs — в p2 (raw FIT)
	if ! mkdir -p /mnt/nvme_upgrade; then
		echo "ERROR: Cannot create /mnt/nvme_upgrade"
		return 1
	fi
	if ! mount "$p1" /mnt/nvme_upgrade; then
		echo "ERROR: Cannot mount $p1"
		return 1
	fi
	if ! cp "$itb" /mnt/nvme_upgrade/bpi-r4.itb; then
		echo "ERROR: Cannot copy image to $p1"
		umount /mnt/nvme_upgrade || true
		return 1
	fi
	if ! sync; then
		echo "ERROR: sync failed after copying to $p1"
		umount /mnt/nvme_upgrade || true
		return 1
	fi
	if ! umount /mnt/nvme_upgrade; then
		echo "ERROR: Cannot unmount $p1"
		return 1
	fi
	if ! dd if="$itb" of="$p2" bs=1M conv=fsync; then
		echo "ERROR: Cannot write image to $p2"
		return 1
	fi
	if ! sync; then
		echo "ERROR: sync failed after writing $p2"
		return 1
	fi
	return 0
}

fit_do_upgrade() {
	export_fitblk_bootdev
	[ -n "$CI_METHOD" ] || return 1
	[ -e /dev/fit0 ] && fitblk /dev/fit0
	[ -e /dev/fitrw ] && fitblk /dev/fitrw
	case "$CI_METHOD" in
	emmc)
		emmc_do_upgrade "$1"
		;;
	default)
		default_do_upgrade "$1"
		;;
	ubi)
		nand_do_upgrade "$1"
		;;
	nvme)
		nvme_do_upgrade "$1"
		;;
	esac
}

fit_check_image() {
	local magic="$(get_magic_long "$1")"
	[ "$magic" != "d00dfeed" ] && {
		echo "Invalid image type."
		return 74
	}
	fit_check_sign -f "$1" >/dev/null || return 74
}
