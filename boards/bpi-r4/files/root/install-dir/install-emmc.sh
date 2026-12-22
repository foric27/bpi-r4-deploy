#!/bin/sh
# install-emmc.sh - установка OpenWrt на eMMC.
# Запускать только из аварийной системы в NAND!

EMMC_DEV="/dev/mmcblk0"
EMMC_BOOT="/dev/mmcblk0boot0"
GH_USER="foric27"
GH_REPO="bpi-r4-deploy"
RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

# Проверка скачанного образа по sha256sums из того же релиза.
# Аргументы: путь к файлу, имя файла в sha256sums, URL sha256sums.
# Возврат: 0 — совпало либо проверить не удалось (предупреждение),
#          1 — контрольная сумма не совпала (образ повреждён или подменён).
verify_sha256() {
    _vs_file="$1"
    _vs_name="$2"
    _vs_url="$3"
    _vs_sums="/tmp/.sha256sums.$$"

    if ! wget -q -O "$_vs_sums" "$_vs_url" 2>/dev/null || [ ! -s "$_vs_sums" ]; then
        printf "        WARN: sha256sums not available -- integrity check skipped\n"
        rm -f "$_vs_sums"
        return 0
    fi

    _vs_expected=$(awk -v n="$_vs_name" '$2 == n || $2 == "*" n { print $1; exit }' "$_vs_sums")
    rm -f "$_vs_sums"

    if [ -z "$_vs_expected" ]; then
        printf "        WARN: %s not listed in sha256sums -- integrity check skipped\n" "$_vs_name"
        return 0
    fi

    _vs_actual=$(sha256sum "$_vs_file" | awk '{ print $1 }')
    if [ "$_vs_expected" != "$_vs_actual" ]; then
        printf "\n${RED}ERROR: sha256 mismatch for %s${NC}\n" "$_vs_name"
        printf "       expected: %s\n" "$_vs_expected"
        printf "       actual:   %s\n\n" "$_vs_actual"
        return 1
    fi

    printf "        OK -- sha256 verified\n"
    return 0
}

printf "\n"
printf "=================================================\n"
printf "  BPI-R4 eMMC Installer\n"
printf "=================================================\n"
printf "\n"

# || 0. Выбор варианта платы |||||||||||||||||||||||||||||||||||||||||||||||||

printf "Select your board RAM size:\n"
printf "\n"
printf "  1) 4GB wired (no WiFi)\n"
printf "  2) 8GB wired (no WiFi)\n"
printf "\n"
printf "Enter choice [1-2]: "
read VARIANT

case "$VARIANT" in
    1) GH_TAG="release-4gb-wired";  EMMC_NAME="openwrt-mediatek-filogic-bananapi_bpi-r4-emmc-img.bin" ;;
    2) GH_TAG="release-8gb-wired";  EMMC_NAME="openwrt-mediatek-filogic-bananapi_bpi-r4-8gb-emmc-img.bin" ;;
    *)
        printf "\n${RED}ERROR: Invalid choice!${NC}\n\n"
        exit 1
        ;;
esac

EMMC_IMG="/tmp/${EMMC_NAME}"
SOURCE_IS_LOCAL=0

# Удаляем только скачанный файл; локальный файл пользователя из /tmp не трогаем.
cleanup_source() {
    if [ "$SOURCE_IS_LOCAL" = "0" ]; then
        rm -f "$EMMC_IMG"
    fi
}

printf "\n"
printf "  Selected: %s\n" "$GH_TAG"
printf "\n"

# || 1. Проверка носителя |||||||||||||||||||||||||||||||||||||||||||||||||||||

printf "[ 1/7 ] Checking boot media...\n"

if ! grep -q "ubi" /proc/cmdline; then
    printf "\n"
    printf "${RED}ERROR: Must be run from NAND rescue system!${NC}\n"
    printf "       Current boot is not from NAND/UBI.\n"
    printf "\n"
    exit 1
fi

printf "        OK -- running from NAND rescue\n"
printf "\n"

# || 2. Проверка устройства eMMC ||||||||||||||||||||||||||||||||||||||||||||||||||||

printf "[ 2/7 ] Checking eMMC device...\n"

if [ ! -b "$EMMC_DEV" ]; then
    printf "\n"
    printf "${RED}ERROR: eMMC not found (%s does not exist).${NC}\n" "$EMMC_DEV"
    printf "       Check hardware and reboot.\n"
    printf "\n"
    exit 1
fi

if [ ! -b "$EMMC_BOOT" ]; then
    printf "\n"
    printf "${RED}ERROR: %s not found -- this may be SD card, not eMMC!${NC}\n" "$EMMC_BOOT"
    printf "       Make sure eMMC is installed and detected.\n"
    printf "\n"
    exit 1
fi

printf "        OK -- found %s (eMMC confirmed via %s)\n" "$EMMC_DEV" "$EMMC_BOOT"
printf "\n"

# || 3. Источник файла ||||||||||||||||||||||||||||||||||||||||||||||||||||||||||

printf "[ 3/7 ] File source...\n"
printf "\n"
printf "  [1] Download from GitHub (default)\n"
printf "  [2] Use local files from /tmp (development/testing)\n"
printf "\n"
printf "  Select [1/2]: "
read USE_LOCAL

case "$USE_LOCAL" in
    2)
        SOURCE_IS_LOCAL=1
        printf "\n"
        printf "        INFO: Using local files from /tmp\n"
        printf "        Expecting: %s\n" "$EMMC_IMG"
        if [ ! -f "$EMMC_IMG" ]; then
            printf "${RED}ERROR: %s not found!${NC}\n" "$EMMC_IMG"
            printf "       Copy it there first, e.g.: scp %s root@<router>:/tmp/\n\n" "$EMMC_NAME"
            exit 1
        fi
        printf "        OK -- file present\n\n"
        ;;
    *)
        printf "\n"
        printf "  Use default release or your own fork?\n"
        printf "  [1] Default (foric27/bpi-r4-deploy)\n"
        printf "  [2] My fork (same repo name, different username)\n"
        printf "\n"
        printf "  Select [1/2]: "
        read USE_FORK

        case "$USE_FORK" in
            2)
                printf "\n"
                printf "        INFO: Fork repo name must remain 'bpi-r4-deploy'\n"
                printf "        Enter your GitHub username: "
                read GH_USER
                ;;
            *)
                ;;
        esac

        EMMC_IMG_URL="https://github.com/${GH_USER}/${GH_REPO}/releases/download/${GH_TAG}/${EMMC_NAME}"
        printf "        URL: %s\n\n" "$EMMC_IMG_URL"

        # || 4. Проверка сети ||||||||||||||||||||||||||||||||||||||||||||||||

        printf "[ 4/7 ] Network check...\n"
        printf "\n"
        printf "        INFO: Internet required (~91 MB download)\n"
        printf "        Is ethernet connected? [yes/no]: "
        read NET_CONFIRM

        # Регистр не важен: yes/YES/Yes принимаются одинаково.
        case "$NET_CONFIRM" in
            [Yy][Ee][Ss]) ;;
            *)
                printf "\n        Connect ethernet and run the script again.\n\n"
                exit 0
                ;;
        esac

        if ! ping -c 1 -W 3 github.com > /dev/null 2>&1; then
            printf "\n"
            printf "${RED}ERROR: No network connectivity -- check ethernet and try again.${NC}\n"
            printf "\n"
            exit 1
        fi

        printf "        OK -- network available\n\n"

        printf "        Checking release availability...\n"
        HTTP_CODE=$(wget --server-response --spider "$EMMC_IMG_URL" 2>&1 | grep "HTTP/" | tail -1 | awk '{print $2}')
        if [ "$HTTP_CODE" != "200" ]; then
            printf "\n${RED}ERROR: Release not found on GitHub (tag: %s).\n" "$GH_TAG"
            printf "       The build has not been created yet.\n"
            printf "       Please run the GitHub Actions workflow first:\n"
            printf "       https://github.com/${GH_USER}/${GH_REPO}/actions\n\n${NC}"
            exit 1
        fi
        printf "        OK -- release available\n\n"

        # || 5. Скачивание emmc-img.bin ||||||||||||||||||||||||||||||||||||||||

        printf "[ 5/7 ] Downloading %s...\n\n" "$EMMC_NAME"

        wget -O "$EMMC_IMG" "$EMMC_IMG_URL"

        if [ $? -ne 0 ] || [ ! -s "$EMMC_IMG" ]; then
            printf "\n${RED}ERROR: Download failed.${NC}\n"
            printf "       Check network or URL and try again.\n\n"
            rm -f "$EMMC_IMG"
            exit 1
        fi

        printf "\n        OK -- downloaded\n\n"

        # Целостность: сверяем sha256 с файлом sha256sums того же релиза.
        if ! verify_sha256 "$EMMC_IMG" "$EMMC_NAME" \
            "https://github.com/${GH_USER}/${GH_REPO}/releases/download/${GH_TAG}/sha256sums"; then
            rm -f "$EMMC_IMG"
            printf "  Nothing was written to %s.\n\n" "$EMMC_DEV"
            exit 1
        fi
        ;;
esac

# || 6. Подтверждение и запись ||||||||||||||||||||||||||||||||||||||||||||||||||||

printf "[ 6/7 ] Writing image...\n"
printf "\n"
printf "${RED}  WARNING: This will ERASE ALL DATA on %s.${NC}\n" "$EMMC_DEV"
printf "\n"
printf "  Are you sure? Type YES to confirm: "
read CONFIRM

# Регистр не важен: YES/yes/Yes — все принимаются. Защита остаётся: нужно
# ввести именно слово, случайное нажатие Enter не запускает запись.
case "$CONFIRM" in
    [Yy][Ee][Ss]) ;;
    *)
        printf "\n${RED}  Installation cancelled.${NC}\n"
        printf "  Confirmation requires typing YES (case does not matter); you entered: '%s'\n\n" "$CONFIRM"
        cleanup_source
        exit 1
        ;;
esac

printf "\n"
printf "        Wiping disk (stale GPT + fs signatures)...\n"
sgdisk --zap-all "$EMMC_DEV" 2>/dev/null || true
# wipefs чистит подписи ФС/RAID; если утилиты нет или она не сработала —
# предупреждаем и продолжаем: диск всё равно чистится sgdisk + dd.
if command -v wipefs >/dev/null 2>&1; then
    wipefs -a "$EMMC_DEV" || printf "        WARNING: wipefs failed, continuing\n"
else
    printf "        WARNING: wipefs not found, continuing\n"
fi
if ! dd if=/dev/zero of="$EMMC_DEV" bs=1M count=100 conv=fsync; then
    printf "\n${RED}ERROR: wiping the eMMC (dd zero) failed.${NC}\n\n"
    cleanup_source
    exit 1
fi
sync
printf "        OK -- disk wiped\n\n"
printf "        Writing image to %s...\n" "$EMMC_DEV"
dd if="$EMMC_IMG" of="$EMMC_DEV" bs=1M conv=fsync
if [ $? -ne 0 ]; then
    printf "\n${RED}ERROR: dd failed.${NC}\n\n"
    cleanup_source
    exit 1
fi
sync
printf "        OK -- image written\n\n"

# Расширяем раздел 'production' на весь eMMC, чтобы оверлей f2fs (rootfs_data)
# занимал весь диск. Образ записывается целиком (dd), поэтому резервная копия GPT
# остаётся в конце образа и GPT считает, что диск кончается раньше. Сначала
# sgdisk -e переносит резервную GPT и правит заголовок под РЕАЛЬНЫЙ конец диска
# (размер берётся из sysfs на ходу, так что подходит любой eMMC).
# Сам f2fs форматируется на первом запуске и заполняет выросшую область.
printf "        Expanding production to fill eMMC...\n"
if ! sgdisk -e "$EMMC_DEV" >/dev/null 2>&1; then
    printf "        WARNING: sgdisk -e failed (GPT backup not moved), continuing\n"
fi
DISK_SECTORS=$(cat "/sys/class/block/$(basename "$EMMC_DEV")/size" 2>/dev/null || echo 0)
printf "        Real eMMC size: %s sectors (~%s GiB)\n" "$DISK_SECTORS" "$((DISK_SECTORS/2097152))"
PNUM=$(sgdisk -p "$EMMC_DEV" 2>/dev/null | awk '$NF=="production"{print $1}')
if [ -z "$PNUM" ]; then
    printf "\n${RED}ERROR: 'production' partition not found in the image GPT.${NC}\n"
    printf "       The eMMC image is corrupt or from an incompatible build.\n\n"
    cleanup_source
    exit 1
fi
if ! parted -s "$EMMC_DEV" resizepart "$PNUM" 100%; then
    printf "\n${RED}ERROR: failed to resize partition %s to fill eMMC.${NC}\n\n" "$PNUM"
    cleanup_source
    exit 1
fi
partprobe "$EMMC_DEV" 2>/dev/null || true
printf "        OK -- production fills eMMC (f2fs overlay fills on first boot)\n\n"

printf "        Writing BL2 to boot partition...\n"
# Путь через basename от EMMC_BOOT, чтобы не зависеть от захардкоженного имени.
if ! echo 0 > "/sys/block/$(basename "$EMMC_BOOT")/force_ro"; then
    printf "\n${RED}ERROR: failed to clear force_ro on %s.${NC}\n\n" "$EMMC_BOOT"
    cleanup_source
    exit 1
fi
if ! dd if="$EMMC_IMG" of="$EMMC_BOOT" bs=512 skip=34 count=512 conv=fsync; then
    printf "\n${RED}ERROR: dd BL2 to %s failed.${NC}\n\n" "$EMMC_BOOT"
    cleanup_source
    exit 1
fi
sync
# Сверяем записанные 512 секторов BL2 с фрагментом образа (skip=34).
BL2_READ="/tmp/.bl2-read.$$"
BL2_REF="/tmp/.bl2-ref.$$"
if ! dd if="$EMMC_BOOT" of="$BL2_READ" bs=512 count=512 2>/dev/null ||
    ! dd if="$EMMC_IMG" of="$BL2_REF" bs=512 skip=34 count=512 2>/dev/null; then
    rm -f "$BL2_READ" "$BL2_REF"
    printf "\n${RED}ERROR: could not read back BL2 from %s.${NC}\n\n" "$EMMC_BOOT"
    cleanup_source
    exit 1
fi
BL2_EXPECTED=$(sha256sum "$BL2_REF" | awk '{print $1}')
BL2_ACTUAL=$(sha256sum "$BL2_READ" | awk '{print $1}')
rm -f "$BL2_READ" "$BL2_REF"
if [ "$BL2_EXPECTED" != "$BL2_ACTUAL" ]; then
    printf "\n${RED}ERROR: BL2 verify failed (%s does not match image).${NC}\n\n" "$EMMC_BOOT"
    cleanup_source
    exit 1
fi
printf "        OK -- BL2 written and verified\n\n"

# || 7. Загрузочный раздел и уборка |||||||||||||||||||||||||||||||||||||||||

printf "[ 7/7 ] Finalizing...\n"

if ! mmc bootpart enable 1 1 "$EMMC_DEV"; then
    printf "\n${RED}ERROR: mmc bootpart enable failed.${NC}\n\n"
    cleanup_source
    exit 1
fi
printf "        OK -- eMMC boot partition set\n"

# Локальные файлы для тестов оставляем, удаляем только скачанные.
if [ "$SOURCE_IS_LOCAL" = "0" ]; then
    rm -f "$EMMC_IMG"
    printf "        OK -- cleanup done\n"
else
    printf "        INFO: kept local file %s\n" "$EMMC_IMG"
fi
printf "\n"

printf "${GREEN}=================================================${NC}\n"
printf "${GREEN}  Installation complete!${NC}\n"
printf "${GREEN}=================================================${NC}\n"
printf "\n"
printf "  Next steps:\n"
printf "  1. Power off the device\n"
printf "  2. Set DIP switch: SW3-A=1, SW3-B=0 (eMMC boot)\n"
printf "  3. Power on\n"
printf "\n"
