#!/bin/sh
# install-nand.sh - установка NAND-образа установщика в NAND (spi0.0).
# Запускать с SD-карты (или eMMC). Записывает небольшую систему в NAND,
# из которой затем ставятся eMMC/NVMe (eMMC делит контроллер с SD, поэтому
# eMMC/NVMe можно ставить только из NAND).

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
printf "  BPI-R4 NAND Installer\n"
printf "=================================================\n"
printf "\n"

# || 0. Выбор варианта платы и объёма RAM ||||||||||||||||||||||||||||||||||||||||
# NAND-образ — установщик: в нём только необходимое для установки, поэтому
# он компактный. Варианты отличаются объёмом RAM (тренировка DRAM в BL2).

printf "Select your board RAM size:\n"
printf "\n"
printf "  1) 4GB wired (no WiFi)\n"
printf "  2) 8GB wired (no WiFi)\n"
printf "\n"
printf "Enter choice [1-2]: "
read RAM_CHOICE

# NAND-система ставит только eMMC/NVMe, поэтому всегда берётся из wired-релиза.
case "$RAM_CHOICE" in
    1) GH_TAG="release-4gb-wired"; SNAND_NAME="openwrt-mediatek-filogic-bananapi_bpi-r4-nand-snand-img.bin";     RAM_LABEL="4GB" ;;
    2) GH_TAG="release-8gb-wired"; SNAND_NAME="openwrt-mediatek-filogic-bananapi_bpi-r4-nand-8gb-snand-img.bin"; RAM_LABEL="8GB" ;;
    *)
        printf "\n${RED}ERROR: Invalid choice!${NC}\n\n"
        exit 1
        ;;
esac

SNAND_IMG="/tmp/${SNAND_NAME}"
SOURCE_IS_LOCAL=0

printf "\n"
printf "  Selected: %s (%s)\n" "$RAM_LABEL" "$GH_TAG"
printf "\n"

# || 1. Проверка носителя ||||||||||||||||||||||||||||||||||||||||||||||||||||||
# Нельзя загружаться из самого NAND: работающий NAND не перезаписать.

printf "[ 1/6 ] Checking boot media...\n"

if grep -q "ubi" /proc/cmdline 2>/dev/null; then
    printf "\n"
    printf "${RED}ERROR: You are booted from NAND -- cannot overwrite the running NAND.${NC}\n"
    printf "       Boot from the SD card (DIP = SD) and run this again.\n"
    printf "\n"
    exit 1
fi

printf "        OK -- not running from NAND\n"
printf "\n"

# || 2. Проверка устройства NAND ||||||||||||||||||||||||||||||||||||||||||||||||||||||

printf "[ 2/6 ] Checking NAND device...\n"

if ! grep -q "spi0.0" /proc/mtd 2>/dev/null; then
    printf "\n"
    printf "${RED}ERROR: NAND device (spi0.0) not found in /proc/mtd!${NC}\n"
    printf "\n"
    exit 1
fi

printf "        OK -- NAND device (spi0.0) found\n"
printf "\n"

# || 3. Источник файла ||||||||||||||||||||||||||||||||||||||||||||||||||||||||||||

printf "[ 3/6 ] File source...\n"
printf "\n"
printf "  [1] Download from GitHub (default)\n"
printf "  [2] Use local file from /tmp (development/testing)\n"
printf "\n"
printf "  Select [1/2]: "
read USE_LOCAL

case "$USE_LOCAL" in
    2)
        SOURCE_IS_LOCAL=1
        printf "\n"
        printf "        INFO: Using local file from /tmp\n"
        printf "        Expecting: %s\n" "$SNAND_IMG"
        if [ ! -f "$SNAND_IMG" ]; then
            printf "${RED}ERROR: %s not found!${NC}\n" "$SNAND_IMG"
            printf "       Copy the NAND image there first, e.g.:\n"
            printf "       scp %s root@<router>:/tmp/\n\n" "$SNAND_NAME"
            exit 1
        fi
        printf "        OK -- file present (%s)\n\n" "$(du -h "$SNAND_IMG" | cut -f1)"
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

        SNAND_URL="https://github.com/${GH_USER}/${GH_REPO}/releases/download/${GH_TAG}/${SNAND_NAME}"
        printf "        URL: %s\n\n" "$SNAND_URL"

        # || 4. Проверка сети ||||||||||||||||||||||||||||||||||||||||||||||||
        printf "[ 4/6 ] Network check...\n"
        printf "\n"
        printf "        INFO: Internet required -- file size is listed in the release notes\n"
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
        HTTP_CODE=$(wget --server-response --spider "$SNAND_URL" 2>&1 | grep "HTTP/" | tail -1 | awk '{print $2}')
        if [ "$HTTP_CODE" != "200" ]; then
            printf "\n${RED}ERROR: Release not found on GitHub (tag: %s).\n" "$GH_TAG"
            printf "       The build has not been created yet.\n"
            printf "       Please run the GitHub Actions workflow first:\n"
            printf "       https://github.com/${GH_USER}/${GH_REPO}/actions\n\n${NC}"
            exit 1
        fi
        printf "        OK -- release available\n\n"

        # || 5. Скачивание snand-img.bin |||||||||||||||||||||||||||||||||||||||
        printf "[ 5/6 ] Downloading %s...\n\n" "$SNAND_NAME"

        wget -O "$SNAND_IMG" "$SNAND_URL"

        if [ $? -ne 0 ] || [ ! -s "$SNAND_IMG" ]; then
            printf "\n${RED}ERROR: Download failed.${NC}\n"
            printf "       Check network or URL and try again.\n\n"
            rm -f "$SNAND_IMG"
            exit 1
        fi

        printf "\n        OK -- downloaded (%s)\n\n" "$(du -h "$SNAND_IMG" | cut -f1)"

        # Целостность: сверяем sha256 с файлом sha256sums того же релиза.
        if ! verify_sha256 "$SNAND_IMG" "$SNAND_NAME" \
            "https://github.com/${GH_USER}/${GH_REPO}/releases/download/${GH_TAG}/sha256sums"; then
            rm -f "$SNAND_IMG"
            printf "  Nothing was written to NAND.\n\n"
            exit 1
        fi
        ;;
esac

# || 6. Подтверждение и запись ||||||||||||||||||||||||||||||||||||||||||||||||||||||

printf "[ 6/6 ] Writing image to NAND...\n"
printf "\n"
printf "${RED}  WARNING: This will ERASE the entire NAND (spi0.0).${NC}\n"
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
        [ "$SOURCE_IS_LOCAL" = "0" ] && rm -f "$SNAND_IMG"
        exit 1
        ;;
esac

printf "\n"
printf "        Writing %s image to NAND...\n" "$RAM_LABEL"
mtd -e spi0.0 write "$SNAND_IMG" spi0.0
if [ $? -ne 0 ]; then
    printf "\n${RED}ERROR: mtd write failed.${NC}\n\n"
    [ "$SOURCE_IS_LOCAL" = "0" ] && rm -f "$SNAND_IMG"
    exit 1
fi
sync
printf "        OK -- image written to NAND\n\n"

# Локальные файлы для тестов оставляем, удаляем только скачанные.
if [ "$SOURCE_IS_LOCAL" = "0" ]; then
    rm -f "$SNAND_IMG"
    printf "        OK -- cleanup done\n"
else
    printf "        INFO: kept local file %s\n" "$SNAND_IMG"
fi
printf "\n"

printf "${GREEN}=================================================${NC}\n"
printf "${GREEN}  NAND installation complete!${NC}\n"
printf "${GREEN}=================================================${NC}\n"
printf "\n"
printf "  Next steps:\n"
printf "  1. Power off the device\n"
printf "  2. Set DIP switch to NAND boot (SW3-A=0, SW3-B=1)\n"
printf "  3. Power on\n"
printf "  4. Login via SSH and install eMMC/NVMe:\n"
printf "     /root/install-dir/install-nvme.sh\n"
printf "     /root/install-dir/install-emmc.sh\n"
printf "\n"
