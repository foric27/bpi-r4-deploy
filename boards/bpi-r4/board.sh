# shellcheck shell=bash
# Banana Pi BPI-R4 (4 ГБ, 8 ГБ); файл подключается из build.sh.

board_tree() {
	local b=$REPO/boards/bpi-r4

	add_common_tree_patches
	# copy_patches/copy_file_p: идемпотентно и с сохранением mtime (-p), чтобы
	# в --inc неизменные патчи и перезаписи не триггерили пересборку.
	copy_patches "$b/patches/uboot" package/boot/uboot-mediatek/patches
	copy_patches "$b/patches/target" target/linux/mediatek/patches-6.12
	copy_file_p "$b/filogic.mk" target/linux/mediatek/image/filogic.mk

	# Светодиоды платы и Ethernet: оверлей leds поверх NVMe-оверлея,
	# чтобы светодиоды портов работали через триггер PHY.
	# mtime у filogic.mk должен обновиться: от него зависит перегенерация
	# tmp/.targetinfo (устройства -8gb/-nand). Поэтому никакого touch -r:
	# иначе make считает метаданные свежими и теряет наши варианты устройств.
	sed -i 's/mt7988a-bananapi-bpi-r4-nvme$/mt7988a-bananapi-bpi-r4-nvme mt7988a-bananapi-bpi-r4-leds/' target/linux/mediatek/image/filogic.mk

	grep -qx 'CONFIG_LED_TRIGGER_PHY=y' target/linux/mediatek/filogic/config-6.12 ||
		echo "CONFIG_LED_TRIGGER_PHY=y" >>target/linux/mediatek/filogic/config-6.12

	# Makefile TF-A с поддержкой BPI-R4 (BL2 для eMMC/SD/NAND).
	# Это Makefile из закреплённого OpenWrt (PKG_SOURCE 2025-07-11, 78a0dfd…),
	# а не из MTK-фида (2026-01-23, e06f258…): в версии MTK-фида другая
	# редакция TF-A и нет целей *-comb-4bg (DDR4_4BG_MODE), нужных для
	# 8-ГБ BL2. Переход на Makefile MTK-фида потребует отдельной полной
	# сборки и проверки загрузки/тренировки DRAM 8 ГБ на плате (F-82).
	copy_file_p "$b/arm-trusted-firmware-mediatek-Makefile" \
		package/boot/arm-trusted-firmware-mediatek/Makefile

	grep -qx 'CONFIG_BLK_DEV_NVME=y' target/linux/mediatek/filogic/config-6.12 ||
		echo "CONFIG_BLK_DEV_NVME=y" >>target/linux/mediatek/filogic/config-6.12
	[ "$VARIANT" = wired ] &&
		{ grep -qx 'CONFIG_TASK_IO_ACCOUNTING=y' target/linux/mediatek/filogic/config-6.12 ||
			echo "CONFIG_TASK_IO_ACCOUNTING=y" >>target/linux/mediatek/filogic/config-6.12; }
	return 0
}
