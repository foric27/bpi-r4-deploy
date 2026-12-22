#!/bin/sh
# install-nvme.sh - установка OpenWrt на NVMe (BPI-R4).
# Запускать из аварийной системы в NAND.

NVME_DEV="/dev/nvme0n1"
GH_USER="foric27"
GH_REPO="bpi-r4-deploy"
RED='\033[0;31m'
YELLOW='\033[1;33m'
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
printf "  BPI-R4 NVMe Installer\n"
printf "=================================================\n"
printf "\n"

# || 0. Выбор варианта платы |||||||||||||||||||||||||||||||||||||||||||||||||||||

printf "Select your board RAM size:\n"
printf "\n"
printf "  1) 4GB wired (no WiFi)\n"
printf "  2) 8GB wired (no WiFi)\n"
printf "\n"
printf "Enter choice [1-2]: "
read VARIANT

case "$VARIANT" in
    1) GH_TAG="release-4gb-wired";  ITB_NAME="bpi-r4.itb"; IMG_NAME="openwrt-mediatek-filogic-bananapi_bpi-r4-nvme-img.bin" ;;
    2) GH_TAG="release-8gb-wired";  ITB_NAME="bpi-r4.itb"; IMG_NAME="openwrt-mediatek-filogic-bananapi_bpi-r4-8gb-nvme-img.bin" ;;
    *)
        printf "\n${RED}ERROR: Invalid choice!${NC}\n\n"
        exit 1
        ;;
esac

ITB="/tmp/${ITB_NAME}"
IMG="/tmp/${IMG_NAME}"
SOURCE_IS_LOCAL=0

# Удаляем только скачанные файлы; локальные файлы пользователя из /tmp не трогаем.
cleanup_source() {
    if [ "$SOURCE_IS_LOCAL" = "0" ]; then
        rm -f "$ITB" "$IMG"
    fi
}

printf "\n"
printf "  Selected: %s\n" "$GH_TAG"
printf "\n"

# || 1. Проверка носителя |||||||||||||||||||||||||||||||||||||||||||||||||||||

printf "[ 1/7 ] Checking boot media...\n"

if ! grep -q "ubi" /proc/cmdline; then
    printf "\n${RED}ERROR: Must be run from NAND rescue system!${NC}\n"
    printf "       Current boot is not from NAND/UBI.\n\n"
    exit 1
fi

printf "        OK -- running from NAND rescue\n\n"

# || 2. Проверка устройства NVMe ||||||||||||||||||||||||||||||||||||||||||||||||||||

printf "[ 2/7 ] Checking NVMe device...\n"

if [ ! -b "$NVME_DEV" ]; then
    printf "\n${RED}ERROR: NVMe disk not found (%s does not exist).${NC}\n" "$NVME_DEV"
    printf "       Check physical connection and reboot.\n\n"
    exit 1
fi

printf "        OK -- found %s\n\n" "$NVME_DEV"

# Раскладка считается от фактического размера диска:
#   p1 — 256 МиБ (boot, ext4, в нём bpi-r4.itb);
#   p2 — production (raw FIT + оверлей), по умолчанию 16 ГиБ, но не в ущерб p3;
#   p3 — data (ext4, LABEL=data), остаток диска.
# Раньше p2 была жёстко 16 ГиБ: на диске 16 ГБ создание раздела падало
# («Could not create partition 2»), скрипт печатал OK, и запись rootfs
# упиралась в «No space left on device». Теперь размер проверяется ДО очистки.
NVME_SECTORS=$(cat "/sys/block/$(basename "$NVME_DEV")/size" 2>/dev/null || echo 0)
P1_START=2048
P1_END=526335                          # 2048..526335 = 256 МиБ
P2_START=526336
P2_DEFAULT_SECTORS=33554432            # 16 ГиБ
P2_MIN_SECTORS=2097152                 # 1 ГиБ — минимум под FIT и оверлей
P3_RESERVE_SECTORS=4194304             # 2 ГиБ под p3 (data)
GPT_TAIL_SECTORS=34                    # резервная GPT в конце диска

P2_END=$((P2_START + P2_DEFAULT_SECTORS - 1))
if [ "$NVME_SECTORS" -gt 0 ]; then
    _p2_end_max=$((NVME_SECTORS - P3_RESERVE_SECTORS - GPT_TAIL_SECTORS))
    if [ "$_p2_end_max" -lt "$P2_END" ]; then
        P2_END=$_p2_end_max
    fi
fi
P2_SECTORS=$((P2_END - P2_START + 1))

if [ "$NVME_SECTORS" -gt 0 ] && [ "$P2_SECTORS" -lt "$P2_MIN_SECTORS" ]; then
    NEED_SECTORS=$((P2_START + P2_MIN_SECTORS + P3_RESERVE_SECTORS + GPT_TAIL_SECTORS))
    printf "\n${RED}ERROR: disk is too small for this layout.${NC}\n"
    printf "       %s: %s GiB\n" "$NVME_DEV" "$((NVME_SECTORS / 2097152))"
    printf "       need at least %s GiB (256 MiB boot + 1 GiB production + 2 GiB data).\n" \
        "$(((NEED_SECTORS + 2097151) / 2097152))"
    printf "       Use a larger NVMe disk.\n\n"
    exit 1
fi

if [ "$NVME_SECTORS" -gt 0 ]; then
    printf "        INFO: disk %s GiB -- p2 production %s GiB, p3 data ~%s GiB\n" \
        "$((NVME_SECTORS / 2097152))" \
        "$((P2_SECTORS / 2097152))" \
        "$(((NVME_SECTORS - P2_END - GPT_TAIL_SECTORS) / 2097152))"
    printf "\n"
fi

# || 3. Проверка здоровья диска (SMART) ||||||||||||||||||||||||||||||||||||||||||||||||||||

printf "[ 3/7 ] Checking disk health (SMART)...\n\n"

SMART_OUT=$(smartctl -a "$NVME_DEV" 2>/dev/null)

if [ -z "$SMART_OUT" ]; then
    printf "${YELLOW}WARNING: Could not read SMART data -- smartctl failed.${NC}\n"
    printf "         Skipping disk health check.\n\n"
    SMART_SKIP=1
fi

if [ -z "$SMART_SKIP" ]; then
    FAIL=0
    WARN=0

    MODEL=$(echo "$SMART_OUT"    | grep "Model Number"       | sed 's/.*: *//')
    SERIAL=$(echo "$SMART_OUT"   | grep "Serial Number"      | sed 's/.*: *//')
    CAPACITY=$(echo "$SMART_OUT" | grep "Total NVM Capacity" | sed 's/.*: *//')
    printf "        Disk    : %s\n" "$MODEL"
    printf "        Serial  : %s\n" "$SERIAL"
    printf "        Capacity: %s\n\n" "$CAPACITY"

    HEALTH=$(echo "$SMART_OUT" | grep "SMART overall-health" | grep -o "PASSED\|FAILED")
    if [ "$HEALTH" = "FAILED" ]; then
        printf "${RED}  [FAIL] SMART overall-health: FAILED${NC}\n"; FAIL=1
    elif [ "$HEALTH" = "PASSED" ]; then
        printf "${GREEN}  [ OK ] SMART overall-health: PASSED${NC}\n"
    else
        printf "${YELLOW}  [WARN] SMART overall-health: not reported${NC}\n"; WARN=1
    fi

    CRIT=$(echo "$SMART_OUT" | grep "Critical Warning" | awk '{print $NF}')
    if [ -z "$CRIT" ]; then
        printf "${YELLOW}  [WARN] Critical Warning: not reported${NC}\n"; WARN=1
    elif [ "$CRIT" != "0x00" ]; then
        printf "${RED}  [FAIL] Critical Warning: %s${NC}\n" "$CRIT"; FAIL=1
    else
        printf "${GREEN}  [ OK ] Critical Warning: %s${NC}\n" "$CRIT"
    fi

    SPARE=$(echo "$SMART_OUT" | grep "Available Spare:" | grep -v Threshold | awk '{print $NF}' | tr -d '%')
    if [ -z "$SPARE" ]; then
        printf "${YELLOW}  [WARN] Available Spare: not reported${NC}\n"; WARN=1
    elif [ "$SPARE" -lt 10 ]; then
        printf "${RED}  [FAIL] Available Spare: %s%%${NC}\n" "$SPARE"; FAIL=1
    else
        printf "${GREEN}  [ OK ] Available Spare: %s%%${NC}\n" "$SPARE"
    fi

    USED=$(echo "$SMART_OUT" | grep "Percentage Used" | awk '{print $NF}' | tr -d '%')
    if [ -z "$USED" ]; then
        printf "${YELLOW}  [WARN] Percentage Used: not reported${NC}\n"; WARN=1
    elif [ "$USED" -ge 100 ]; then
        printf "${RED}  [FAIL] Percentage Used: %s%%${NC}\n" "$USED"; FAIL=1
    else
        printf "${GREEN}  [ OK ] Percentage Used: %s%%${NC}\n" "$USED"
    fi

    MEDIA_ERR=$(echo "$SMART_OUT" | grep "Media and Data Integrity Errors" | awk '{print $NF}')
    if [ -z "$MEDIA_ERR" ]; then
        printf "${YELLOW}  [WARN] Media and Data Integrity Errors: not reported${NC}\n"; WARN=1
    elif [ "$MEDIA_ERR" -gt 0 ]; then
        printf "${YELLOW}  [WARN] Media and Data Integrity Errors: %s${NC}\n" "$MEDIA_ERR"; WARN=1
    else
        printf "${GREEN}  [ OK ] Media and Data Integrity Errors: %s${NC}\n" "$MEDIA_ERR"
    fi

    TEMP=$(echo "$SMART_OUT" | grep "^Temperature:" | awk '{print $2}')
    if [ -z "$TEMP" ]; then
        printf "${YELLOW}  [WARN] Disk temperature: not reported${NC}\n"; WARN=1
    elif [ "$TEMP" -ge 70 ]; then
        printf "${YELLOW}  [WARN] Disk temperature: %s C${NC}\n" "$TEMP"; WARN=1
    else
        printf "${GREEN}  [ OK ] Disk temperature: %s C${NC}\n" "$TEMP"
    fi

    printf "\n"

    if [ "$FAIL" -eq 1 ]; then
        printf "${RED}=================================================\n"
        printf "  Disk is not suitable for installation.\n"
        printf "=================================================${NC}\n\n"
        exit 1
    fi

    if [ "$WARN" -eq 1 ]; then
        printf "${YELLOW}  Disk has warnings. Continue anyway? [y/N] ${NC}"
        read ANSWER
        case "$ANSWER" in
            y|Y) printf "\n" ;;
            *)   printf "  Installation cancelled.\n\n"; exit 1 ;;
        esac
    else
        printf "${GREEN}  Disk is healthy. Proceeding.${NC}\n\n"
    fi
fi

# || 4. Источник файла ||||||||||||||||||||||||||||||||||||||||||||||||||||||||||

printf "[ 4/7 ] File source...\n\n"
printf "  [1] Download from GitHub (default)\n"
printf "  [2] Use local files from /tmp (development/testing)\n\n"
printf "  Select [1/2]: "
read USE_LOCAL

case "$USE_LOCAL" in
    2)
        SOURCE_IS_LOCAL=1
        printf "\n        INFO: Using local files from /tmp\n"
        printf "        Expecting the files of %s:\n" "$GH_TAG"
        printf "          %s\n          %s\n" "$ITB" "$IMG"
        for F in "$ITB" "$IMG"; do
            if [ ! -f "$F" ]; then
                printf "${RED}ERROR: %s not found!${NC}\n" "$F"
                printf "       Copy it there first, e.g.: scp %s root@<router>:/tmp/\n\n" "${F#/tmp/}"
                exit 1
            fi
        done
        printf "        OK -- both files present\n\n"
        ;;
    *)
        printf "\n  Use default release or your own fork?\n"
        printf "  [1] Default (foric27/bpi-r4-deploy)\n"
        printf "  [2] My fork (same repo name, different username)\n\n"
        printf "  Select [1/2]: "
        read USE_FORK

        case "$USE_FORK" in
            2)
                printf "\n        INFO: Fork repo name must remain 'bpi-r4-deploy'\n"
                printf "        Enter your GitHub username: "
                read GH_USER
                ;;
        esac

        BASE_URL="https://github.com/${GH_USER}/${GH_REPO}/releases/download/${GH_TAG}"
        ITB_URL="${BASE_URL}/${ITB_NAME}"
        IMG_URL="${BASE_URL}/${IMG_NAME}"

        printf "        URL: %s\n\n" "$BASE_URL"

        printf "[ 5/7 ] Network check...\n\n"
        printf "        INFO: Internet required (~585 MB download: itb + image)\n"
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
            printf "\n${RED}ERROR: No network connectivity -- check ethernet and try again.${NC}\n\n"
            exit 1
        fi
        printf "        OK -- network available\n\n"

        printf "        Checking release availability...\n"
        for CHECK_URL in "$ITB_URL" "$IMG_URL"; do
            HTTP_CODE=$(wget --server-response --spider "$CHECK_URL" 2>&1 | grep "HTTP/" | tail -1 | awk '{print $2}')
            if [ "$HTTP_CODE" != "200" ]; then
                printf "\n${RED}ERROR: Release not found on GitHub (tag: %s).\n" "$GH_TAG"
                printf "       Missing asset: %s\n" "${CHECK_URL##*/}"
                printf "       The build has not been created yet.\n"
                printf "       Please run the GitHub Actions workflow first:\n"
                printf "       https://github.com/${GH_USER}/${GH_REPO}/actions\n\n${NC}"
                exit 1
            fi
        done
        printf "        OK -- release available\n\n"

        printf "        Downloading %s...\n" "$ITB_NAME"
        wget -O "$ITB" "$ITB_URL"
        if [ $? -ne 0 ] || [ ! -s "$ITB" ]; then
            printf "\n${RED}ERROR: Download of %s failed.${NC}\n\n" "$ITB_NAME"
            rm -f "$ITB"; exit 1
        fi
        printf "        OK -- %s downloaded\n\n" "$ITB_NAME"

        printf "        Downloading %s...\n" "$IMG_NAME"
        wget -O "$IMG" "$IMG_URL"
        if [ $? -ne 0 ] || [ ! -s "$IMG" ]; then
            printf "\n${RED}ERROR: Download of %s failed.${NC}\n\n" "$IMG_NAME"
            rm -f "$ITB" "$IMG"; exit 1
        fi
        printf "        OK -- %s downloaded\n\n" "$IMG_NAME"

        # Целостность: сверяем sha256 обоих файлов с sha256sums того же релиза.
        if ! verify_sha256 "$ITB" "$ITB_NAME" "${BASE_URL}/sha256sums" ||
            ! verify_sha256 "$IMG" "$IMG_NAME" "${BASE_URL}/sha256sums"; then
            rm -f "$ITB" "$IMG"
            printf "  Nothing was written to %s.\n\n" "$NVME_DEV"
            exit 1
        fi
        ;;
esac

# || 6. Запись образа |||||||||||||||||||||||||||||||||||||||||||||||||||||||||||

printf "[ 6/7 ] Writing image...\n\n"
printf "${RED}  WARNING: This will ERASE ALL DATA on %s.${NC}\n\n" "$NVME_DEV"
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

MOUNTED=$(mount | grep "^/dev/nvme0" | awk '{print $1}')
if [ -n "$MOUNTED" ]; then
    for DEV in $MOUNTED; do
        umount "$DEV" 2>/dev/null || true
    done
fi

printf "        Wiping disk (stale GPT + fs signatures)...\n"
sgdisk --zap-all "$NVME_DEV" 2>/dev/null || true
# wipefs чистит подписи ФС/RAID; если утилиты нет или она не сработала —
# предупреждаем и продолжаем: диск всё равно чистится sgdisk + dd.
if command -v wipefs >/dev/null 2>&1; then
    wipefs -a "$NVME_DEV" || printf "        WARNING: wipefs failed, continuing\n"
else
    printf "        WARNING: wipefs not found, continuing\n"
fi
if ! dd if=/dev/zero of="$NVME_DEV" bs=1M count=100 conv=fsync; then
    printf "\n${RED}ERROR: wiping the NVMe disk (dd zero) failed.${NC}\n\n"
    cleanup_source
    exit 1
fi
sync
printf "        OK -- disk wiped\n\n"
printf "        Writing partition layout (nvme-img.bin)...\n"
dd if="$IMG" of="$NVME_DEV" bs=1M conv=fsync
if [ $? -ne 0 ]; then
    printf "\n${RED}ERROR: dd nvme-img.bin failed.${NC}\n\n"
    cleanup_source
    exit 1
fi
sync
partprobe "$NVME_DEV" 2>/dev/null
sleep 2
printf "        OK\n\n"

# p2 (production) = raw FIT + оверлей f2fs (корень системы); остальное место
# диска уходит в p3 (data, ext4, LABEL=data) — хранилище, не теряемое при
# обновлении. Размер p2 посчитан выше от фактического размера диска.
printf "        Repartitioning (p1=256MiB, p2=%sGiB, p3=data)...\n" "$((P2_SECTORS / 2097152))"

sgdisk -d 1 "$NVME_DEV" >/dev/null 2>&1 || true
sgdisk -d 2 "$NVME_DEV" >/dev/null 2>&1 || true

if ! sgdisk -n "1:${P1_START}:${P1_END}" "$NVME_DEV" >/dev/null 2>&1; then
    printf "\n${RED}ERROR: failed to create boot partition (p1: %s..%s).${NC}\n\n" "$P1_START" "$P1_END"
    cleanup_source
    exit 1
fi
sgdisk -t 1:8300 "$NVME_DEV" >/dev/null 2>&1 || true
sgdisk -c 1:boot "$NVME_DEV" >/dev/null 2>&1 || true

if ! sgdisk -n "2:${P2_START}:${P2_END}" "$NVME_DEV" >/dev/null 2>&1; then
    printf "\n${RED}ERROR: failed to create production partition (p2: %s..%s).${NC}\n" "$P2_START" "$P2_END"
    printf "       The disk may be smaller than the requested layout.\n\n"
    cleanup_source
    exit 1
fi
# Тип 0xFFFF — служебный код OpenWrt для production. sgdisk предупреждает о
# неизвестном типе, но применяет его; ошибку здесь фатальной не считаем.
sgdisk -t 2:FFFF "$NVME_DEV" >/dev/null 2>&1 || true
sgdisk -c 2:production "$NVME_DEV" >/dev/null 2>&1 ||
    printf "        WARNING: could not set partition name 'production'\n"

partprobe "$NVME_DEV" 2>/dev/null || true
sleep 2

if [ ! -b "${NVME_DEV}p1" ] || [ ! -b "${NVME_DEV}p2" ]; then
    printf "\n${RED}ERROR: partitions were not created (${NVME_DEV}p1/p2 missing).${NC}\n"
    printf "       Check kernel messages (dmesg) and retry.\n\n"
    cleanup_source
    exit 1
fi

# Проверяем фактическую геометрию через sysfs: узлы p1/p2 могли остаться от
# образа nvme-img.bin, поэтому одних [ -b ] мало — сверяем начало разделов.
P1_START_ACTUAL=$(cat "/sys/class/block/$(basename "$NVME_DEV")p1/start" 2>/dev/null || true)
P2_START_ACTUAL=$(cat "/sys/class/block/$(basename "$NVME_DEV")p2/start" 2>/dev/null || true)
if [ "$P1_START_ACTUAL" != "$P1_START" ] || [ "$P2_START_ACTUAL" != "$P2_START" ]; then
    printf "\n${RED}ERROR: new partition table is not active.${NC}\n"
    printf "       p1 starts at '%s' (expected %s), p2 starts at '%s' (expected %s).\n" \
        "$P1_START_ACTUAL" "$P1_START" "$P2_START_ACTUAL" "$P2_START"
    printf "       Check kernel messages (dmesg) and retry.\n\n"
    cleanup_source
    exit 1
fi

printf "        OK\n\n"

printf "        Formatting boot partition (p1 ext4)...\n"
if ! mkfs.ext4 -F "${NVME_DEV}p1"; then
    printf "\n${RED}ERROR: mkfs.ext4 on p1 failed.${NC}\n\n"
    cleanup_source
    exit 1
fi
printf "        OK\n\n"

printf "        Writing kernel to p1...\n"
mkdir -p /mnt/nvme
if ! mount "${NVME_DEV}p1" /mnt/nvme; then
    printf "\n${RED}ERROR: failed to mount %s on /mnt/nvme.${NC}\n\n" "${NVME_DEV}p1"
    cleanup_source
    exit 1
fi
if ! cp "$ITB" /mnt/nvme/bpi-r4.itb; then
    umount /mnt/nvme 2>/dev/null || true
    printf "\n${RED}ERROR: failed to copy kernel to p1.${NC}\n\n"
    cleanup_source
    exit 1
fi
sync
if [ ! -f /mnt/nvme/bpi-r4.itb ]; then
    umount /mnt/nvme 2>/dev/null || true
    printf "\n${RED}ERROR: /mnt/nvme/bpi-r4.itb missing after copy.${NC}\n\n"
    cleanup_source
    exit 1
fi
if ! umount "${NVME_DEV}p1"; then
    printf "\n${RED}ERROR: failed to unmount %s.${NC}\n\n" "${NVME_DEV}p1"
    cleanup_source
    exit 1
fi
printf "        OK -- kernel written to p1\n\n"

printf "        Writing rootfs to p2 (raw FIT)...\n"
dd if="$ITB" of="${NVME_DEV}p2" bs=1M conv=fsync
if [ $? -ne 0 ]; then
    printf "\n${RED}ERROR: dd rootfs failed.${NC}\n\n"
    cleanup_source
    exit 1
fi
sync
printf "        OK -- rootfs written to p2\n\n"

printf "        Creating data partition (p3)...\n"
if ! sgdisk -e "$NVME_DEV" >/dev/null 2>&1; then
    printf "\n${RED}ERROR: sgdisk -e failed (could not move backup GPT).${NC}\n\n"
    cleanup_source
    exit 1
fi
if ! sgdisk -n 3:0:0 "$NVME_DEV" >/dev/null 2>&1; then
    printf "\n${RED}ERROR: failed to create data partition (p3).${NC}\n\n"
    cleanup_source
    exit 1
fi
sgdisk -t 3:8300 "$NVME_DEV" >/dev/null 2>&1 || true
sgdisk -c 3:data "$NVME_DEV" >/dev/null 2>&1 || true
partprobe "$NVME_DEV" 2>/dev/null || true
sleep 2
if [ ! -b "${NVME_DEV}p3" ]; then
    printf "\n${RED}ERROR: data partition (${NVME_DEV}p3) was not created.${NC}\n\n"
    cleanup_source
    exit 1
fi
P3_START_ACTUAL=$(cat "/sys/class/block/$(basename "$NVME_DEV")p3/start" 2>/dev/null || true)
P3_SIZE_ACTUAL=$(cat "/sys/class/block/$(basename "$NVME_DEV")p3/size" 2>/dev/null || true)
if [ -z "$P3_START_ACTUAL" ] || [ -z "$P3_SIZE_ACTUAL" ]; then
    printf "\n${RED}ERROR: could not read geometry of ${NVME_DEV}p3 from sysfs.${NC}\n\n"
    cleanup_source
    exit 1
fi
if [ "$NVME_SECTORS" -gt 0 ]; then
    P3_END_ACTUAL=$((P3_START_ACTUAL + P3_SIZE_ACTUAL))
    P3_MIN_END=$((NVME_SECTORS - GPT_TAIL_SECTORS))
    if [ "$P3_END_ACTUAL" -lt "$P3_MIN_END" ]; then
        printf "\n${RED}ERROR: data partition p3 does not reach the end of the disk.${NC}\n"
        printf "       p3 ends at sector %s, disk has %s sectors.\n\n" "$P3_END_ACTUAL" "$NVME_SECTORS"
        cleanup_source
        exit 1
    fi
fi
umount "${NVME_DEV}p3" 2>/dev/null || true
if ! mkfs.ext4 -F -L data "${NVME_DEV}p3"; then
    printf "\n${RED}ERROR: mkfs.ext4 on p3 failed.${NC}\n\n"
    cleanup_source
    exit 1
fi
printf "        OK -- p3 data partition created\n\n"

# Локальные файлы для тестов оставляем, удаляем только скачанные.
if [ "$SOURCE_IS_LOCAL" = "0" ]; then
    rm -f "$ITB" "$IMG"
    printf "        OK -- cleanup done\n"
else
    printf "        INFO: kept local files %s and %s\n" "$ITB" "$IMG"
fi

# || 7. Завершение |||||||||||||||||||||||||||||||||||||||||||||||||||||||||||||

printf "[ 7/7 ] Finalizing...\n\n"

printf "        Setting U-Boot env for NVMe boot...\n"
fw_setenv nvme_boot 1
if [ $? -ne 0 ]; then
    printf "${YELLOW}WARNING: fw_setenv failed -- set nvme_boot manually${NC}\n"
else
    printf "        OK -- nvme_boot=1 set\n"
fi
printf "\n"

printf "${GREEN}=================================================\n"
printf "  Installation complete! Rebooting...\n"
printf "=================================================${NC}\n\n"
sleep 2
reboot
