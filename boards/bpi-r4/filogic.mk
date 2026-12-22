DTS_DIR := $(DTS_DIR)/mediatek
# BPI_R4_FIP_NAME используется в $$(...) рецептов ARTIFACT; Device/Export
# экспортирует только DEVICE_VARS (F-31).
DEVICE_VARS += BPI_R4_FIP_NAME

define Image/Prepare
	# Для UBI нужен ровно один лишний блок
	rm -f $(KDIR)/ubi_mark
	echo -ne '\xde\xad\xc0\xde' > $(KDIR)/ubi_mark
	$(if $(CONFIG_MTK_FW_ENC),$(call Image/fw-enc-key-derive))
	$(if $(CONFIG_MTK_ANTI_ROLLBACK),$(call Image/gen-fw-ar-ver))
endef

define Build/mt7988-bl2
	cat $(STAGING_DIR_IMAGE)/mt7988-$1-bl2.img >> $@
endef

define Build/mt7988-bl31-uboot
	cat $(STAGING_DIR_IMAGE)/mt7988_$1-u-boot.fip >> $@
endef

define Build/mt798x-gpt
	cp $@ $@.tmp 2>/dev/null || true
	ptgen -g -o $@.tmp -a 1 -l 1024 \
		$(if $(findstring sdmmc,$1), \
			-H \
			-t 0x83	-N bl2		-r	-p 4079k@17k \
		) \
			-t 0x83	-N ubootenv	-r	-p 512k@4M \
			-t 0x83	-N factory	-r	-p 2M@4608k \
			-t 0xef	-N fip		-r	-p 4M@6656k \
				-N recovery	-r	-p 32M@12M \
		$(if $(findstring sdmmc,$1), \
				-N install	-r	-p 20M@44M \
			-t 0x2e -N production		-p $(CONFIG_TARGET_ROOTFS_PARTSIZE)M@64M \
		) \
		$(if $(findstring emmc,$1), \
			-t 0x2e -N production		-p $(CONFIG_TARGET_ROOTFS_PARTSIZE)M@64M \
		)
	cat $@.tmp >> $@
	rm $@.tmp
endef

# Компактная GPT-заготовка для install-nvme.sh (F-30): p1 boot 256 МиБ с 1 МиБ,
# как в установщике (P1_START=2048, P1_END=526335). p2 production здесь минимального
# размера (1 ГиБ — P2_MIN_SECTORS установщика), чтобы GPT помещалась на любой
# поддерживаемый им диск (~4 ГиБ+); установщик после записи образа удаляет p1/p2
# и пересоздаёт их вместе с p3 data по фактическому размеру диска (p2 до 16 ГиБ).
# Система в образ не входит: bpi-r4.itb установщик пишет отдельно.
define Build/mt798x-gpt-nvme
	cp $@ $@.tmp 2>/dev/null || true
	ptgen -g -o $@.tmp -a 1 -l 1024 \
			-t 0x83 -N boot		-r	-p 256M@1M \
			-t 0x2e -N production		-p 1G@257M
	cat $@.tmp >> $@
	rm $@.tmp
endef

# Общий шаблон всех устройств BPI-R4. $(1) — суффикс BL2 для тренировки DDR:
# пусто для 4 ГБ и "-4bg" для 8 ГБ (DRAM_USE_COMB + DDR4_4BG_MODE в TF-A).
# FIP U-Boot у всех вариантов один: BPI_R4_FIP_NAME — в DEVICE_VARS (F-31).
define Device/bananapi_bpi-r4-common
  DEVICE_VENDOR := Bananapi
  DEVICE_DTS_DIR := $(DTS_DIR)/
  DEVICE_DTS_LOADADDR := 0x45f00000
  DEVICE_DTS_OVERLAY:= \
mt7988a-bananapi-bpi-r4-emmc \
mt7988a-bananapi-bpi-r4-rtc \
mt7988a-bananapi-bpi-r4-sd \
mt7988a-bananapi-bpi-r4-spim-nand \
mt7988a-bananapi-bpi-r4-spim-nand-nmbm \
mt7988a-bananapi-bpi-r4-nvme
  DEVICE_DTC_FLAGS := --pad 4096
  DEVICE_PACKAGES := -wpad-basic-mbedtls kmod-hwmon-pwmfan kmod-i2c-mux-pca954x kmod-eeprom-at24 \
    kmod-rtc-pcf8563 kmod-sfp kmod-phy-aquantia kmod-usb3 e2fsprogs f2fsck mkf2fs
  DEVICE_COMPAT_VERSION := 1.1
  DEVICE_COMPAT_MESSAGE := The non-switch ports were renamed to match the board/case labels
  KERNEL_LOADADDR := 0x46000000
  BPI_R4_FIP_NAME := bananapi_bpi-r4

  ARTIFACT/emmc-img.bin := mt798x-gpt emmc | \
  pad-to 17k | mt7988-bl2 emmc-comb$(1) | \
  pad-to 6656k | mt7988-bl31-uboot $$(BPI_R4_FIP_NAME)-emmc | \
  pad-to 64M | append-image squashfs-sysupgrade.itb
  ARTIFACT/nvme-img.bin := mt798x-gpt-nvme
  ARTIFACT/snand-img.bin := mt7988-bl2 spim-nand-ubi-comb$(1) | \
  pad-to 2048k | \
  ubinize-image fit squashfs-sysupgrade.itb
  ARTIFACT/sdcard.img.gz := mt798x-gpt sdmmc |\
  pad-to 17k | mt7988-bl2 sdmmc-comb$(1) |\
  pad-to 6656k | mt7988-bl31-uboot $$(BPI_R4_FIP_NAME)-sdmmc |\
  pad-to 44M | mt7988-bl2 spim-nand-ubi-comb$(1) |\
  pad-to 45M | mt7988-bl31-uboot $$(BPI_R4_FIP_NAME)-snand |\
  pad-to 51M | mt7988-bl2 emmc-comb$(1) |\
  pad-to 52M | mt7988-bl31-uboot $$(BPI_R4_FIP_NAME)-emmc |\
  pad-to 56M | mt798x-gpt emmc |\
$(if $(CONFIG_TARGET_ROOTFS_SQUASHFS),\
  pad-to 64M | append-image squashfs-sysupgrade.itb | check-size |\
) \
  gzip

  KERNEL := kernel-bin | gzip
  IMAGES := sysupgrade.itb
  IMAGE/sysupgrade.itb := append-kernel | fit gzip $$(KDIR)/image-$$(firstword $$(DEVICE_DTS)).dtb external-with-rootfs | pad-rootfs | append-metadata
ifeq ($(DUMP),)
  IMAGE_SIZE := $$(shell expr 64 + $$(CONFIG_TARGET_ROOTFS_PARTSIZE))m
endif

  BLOCKSIZE := 128k
  PAGESIZE := 2048
  UBOOTENV_IN_UBI := 1
  UBINIZE_PARTS := fip=:$(STAGING_DIR_IMAGE)/mt7988_bananapi_bpi-r4-snand-u-boot.fip
endef

# ВАЖНО (F-32): все четыре устройства должны оставаться включёнными в
# wired.config. Пакеты U-Boot (openwrt/package/boot/uboot-mediatek/Makefile)
# имеют BUILD_DEVICES:=bananapi_bpi-r4 (только 4 ГБ) и выбираются DEFAULT:=y
# именно по включённому устройству bananapi_bpi-r4; 8-ГБ образы используют те
# же FIP (BPI_R4_FIP_NAME := bananapi_bpi-r4). Если оставить в конфиге только
# 8-ГБ варианты, U-Boot не попадёт в сборку и FIP для 8 ГБ не соберутся.
define Device/bananapi_bpi-r4
  DEVICE_MODEL := BPi-R4
  DEVICE_DTS := mt7988a-bananapi-bpi-r4
  DEVICE_DTS_CONFIG := config-mt7988a-bananapi-bpi-r4
  $(call Device/bananapi_bpi-r4-common)
  ARTIFACTS := emmc-img.bin nvme-img.bin sdcard.img.gz
endef
TARGET_DEVICES += bananapi_bpi-r4

define Device/bananapi_bpi-r4-8gb
  DEVICE_MODEL := BPi-R4 8GB
  DEVICE_DTS := mt7988a-bananapi-bpi-r4
  DEVICE_DTS_CONFIG := config-mt7988a-bananapi-bpi-r4
  $(call Device/bananapi_bpi-r4-common,-4bg)
  ARTIFACTS := emmc-img.bin nvme-img.bin sdcard.img.gz
  SUPPORTED_DEVICES += bananapi,bpi-r4
endef
TARGET_DEVICES += bananapi_bpi-r4-8gb

# --- NAND-образы: только установщики, собирается один snand-img.bin ---
# В NAND 128 МиБ, поэтому образ собран без лишнего: собирается только
# snand-img.bin, с которого затем ставятся eMMC/NVMe (eMMC делит контроллер
# с SD, так что ставить их можно только из NAND). Варианты отличаются
# объёмом RAM — тренировкой DRAM в BL2.
define Device/bananapi_bpi-r4-nand
  DEVICE_MODEL := BPi-R4 NAND installer
  DEVICE_DTS := mt7988a-bananapi-bpi-r4
  DEVICE_DTS_CONFIG := config-mt7988a-bananapi-bpi-r4
  $(call Device/bananapi_bpi-r4-common)
  ARTIFACTS := snand-img.bin
endef
TARGET_DEVICES += bananapi_bpi-r4-nand

define Device/bananapi_bpi-r4-nand-8gb
  DEVICE_MODEL := BPi-R4 NAND installer 8GB
  DEVICE_DTS := mt7988a-bananapi-bpi-r4
  DEVICE_DTS_CONFIG := config-mt7988a-bananapi-bpi-r4
  $(call Device/bananapi_bpi-r4-common,-4bg)
  ARTIFACTS := snand-img.bin
endef
TARGET_DEVICES += bananapi_bpi-r4-nand-8gb
