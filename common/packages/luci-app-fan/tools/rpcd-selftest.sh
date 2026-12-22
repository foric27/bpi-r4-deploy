#!/bin/sh
# Локальная проверка rpcd-модуля luci.fan без устройства.
#
# Используется настоящий jshn из собранного дерева OpenWrt и заглушки
# uci/fan-control; JSON подаётся в stdin так же, как его передаёт rpcd.
# Запуск: sh tools/rpcd-selftest.sh
set -eu

PKG_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
REPO_DIR=$(CDPATH='' cd -- "$PKG_DIR/../../.." && pwd)
RPCD="$PKG_DIR/root/usr/libexec/rpcd/luci.fan"
HOST_BIN="$REPO_DIR/openwrt/staging_dir/host/bin"
HOST_JSHN="$HOST_BIN/jshn"
HOST_JSHN_LIB="$REPO_DIR/openwrt/staging_dir/host/share/libubox/jshn.sh"

if [ ! -x "$HOST_JSHN" ] || [ ! -r "$HOST_JSHN_LIB" ]; then
	echo "SKIP: host jshn not found in $HOST_BIN" >&2
	exit 0
fi

# jshn.sh использует `export -n` и `[[ ... ]]`, которых нет в dash; на
# устройстве это busybox ash. Локально исполняем тем же классом shell — bash/ash.
RUNTIME_SHELL=$(command -v bash 2>/dev/null || true)
if [ -z "$RUNTIME_SHELL" ]; then
	echo 'SKIP: bash/ash is required to source jshn.sh locally' >&2
	exit 0
fi

if ! command -v node >/dev/null 2>&1; then
	echo 'SKIP: node is required for JSON checks' >&2
	exit 0
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT INT TERM

ROOT="$TMP/root"
STUB="$TMP/bin"
STATE="$TMP/state"
UCI_LOG="$TMP/uci.log"
FC_LOG="$TMP/fan-control.log"
RAW_FILE="$TMP/pwm-raw"
mkdir -p "$ROOT/usr/share/libubox" "$ROOT/usr/libexec" "$STUB"
cp "$HOST_JSHN_LIB" "$ROOT/usr/share/libubox/jshn.sh"
printf 'mode=monitor\nmanual_pwm=50\npoll_interval=5\nmax_rpm=3000\n' > "$STATE"
: > "$UCI_LOG"
: > "$FC_LOG"

cat > "$STUB/uci" <<'UCI'
#!/bin/sh
state=${FAN_TEST_STATE:?}
log=${FAN_TEST_UCI_LOG:?}
[ "$1" = '-q' ] && shift
cmd=$1
shift
case "$cmd" in
	get)
		key=$1
		leaf=${key##*.}
		sed -n "s/^${leaf}=//p" "$state" | tail -n 1
		;;
	set)
		pair=$1
		key=${pair%%=*}
		value=${pair#*=}
		leaf=${key##*.}
		sed -i "/^${leaf}=/d" "$state"
		printf '%s=%s\n' "$leaf" "$value" >> "$state"
		printf 'set %s=%s\n' "$leaf" "$value" >> "$log"
		;;
	commit)
		printf 'commit %s\n' "$1" >> "$log"
		;;
	*)
		exit 1
		;;
esac
UCI

cat > "$ROOT/usr/libexec/fan-control" <<'FC'
#!/bin/sh
state=${FAN_TEST_STATE:?}
log=${FAN_TEST_FC_LOG:?}
mode=$(sed -n 's/^mode=//p' "$state" | tail -n 1)
pwm=$(sed -n 's/^manual_pwm=//p' "$state" | tail -n 1)
raw=$(( (pwm * 255 + 50) / 100 ))
[ -r "${FAN_TEST_RAW_FILE:-}" ] && raw=$(cat "$FAN_TEST_RAW_FILE")
percent=$(( (raw * 100 + 127) / 255 ))
case "$1" in
	status)
		printf 'mode=%s\n' "$mode"
		printf 'supported=1\npwm_supported=1\nthermal_supported=1\n'
		printf 'hwmon_name=pwmfan\nhwmon_path=/sys/class/hwmon/hwmon9\n'
		printf 'pwm_path=/sys/class/hwmon/hwmon9/pwm1\n'
		printf 'pwm_raw=%s\npwm_percent=%s\npwm_enable=1\npwm_writable=1\n' "$raw" "$percent"
		printf 'tach_available=0\ntach_rpm=\n'
		printf 'zone=cpu_thermal\nzone_type=cpu-thermal\n'
		printf 'zone_temp=48000\nzone_temp_c=48.0\n'
		printf 'zone_max_trip=120000\nzone_max_trip_c=120.0\n'
		printf 'thermal_policy=step_wise\ncooling_name=pwm-fan\n'
		printf 'cooling_state=1\ncooling_max=3\n'
		;;
	apply)
		printf 'apply mode=%s pwm=%s\n' "$mode" "$pwm" >> "$log"
		[ "$mode" = 'manual' ] || exit 1
		;;
	*)
		exit 1
		;;
esac
FC
chmod +x "$STUB/uci" "$ROOT/usr/libexec/fan-control"

fail() {
	echo "FAIL: $*" >&2
	exit 1
}

run_method() {
	method=$1
	payload=${2:-'{}'}
	printf '%s\n' "$payload" | \
		FAN_TEST_STATE="$STATE" FAN_TEST_UCI_LOG="$UCI_LOG" FAN_TEST_FC_LOG="$FC_LOG" \
		FAN_TEST_RAW_FILE="$RAW_FILE" \
		IPKG_INSTROOT="$ROOT" PATH="$STUB:$HOST_BIN:$PATH" \
		"$RUNTIME_SHELL" "$RPCD" call "$method"
}

set_raw() {
	printf '%s\n' "$1" > "$RAW_FILE"
}

clear_raw() {
	rm -f "$RAW_FILE"
}

set_uci() {
	leaf=$1
	value=$2
	sed -i "/^${leaf}=/d" "$STATE"
	printf '%s=%s\n' "$leaf" "$value" >> "$STATE"
}

add_tach() {
	mkdir -p "$ROOT/sys/class/hwmon/hwmon9"
	printf 'pwmfan\n' > "$ROOT/sys/class/hwmon/hwmon9/name"
	printf '%s\n' "$1" > "$ROOT/sys/class/hwmon/hwmon9/fan1_input"
}

remove_tach() {
	rm -rf "$ROOT/sys/class/hwmon/hwmon9"
}

# Проверяет пары key=value в JSON-ответе (вложенность через точки).
json_check() {
	json=$1
	shift
	printf '%s' "$json" | node -e '
		let raw = "";
		process.stdin.on("data", chunk => raw += chunk);
		process.stdin.on("end", () => {
			const data = JSON.parse(raw);
			for (const spec of process.argv.slice(1)) {
				const idx = spec.indexOf("=");
				const path = spec.slice(0, idx);
				const expected = spec.slice(idx + 1);
				const value = path.split(".").reduce((node, key) => node == null ? undefined : node[key], data);
				if (String(value) !== expected) {
					console.error(`FAIL ${path}: expected ${expected}, got ${value}`);
					process.exit(1);
				}
			}
		});
	' "$@"
}

json_contains() {
	printf '%s' "$1" | tr -d '[:space:]' |
		grep -q -- "$(printf '%s' "$2" | tr -d '[:space:]')" ||
		fail "response does not contain '$2': $1"
}

config_state() {
	cat "$STATE"
}

uci_writes() {
	wc -l < "$UCI_LOG" | tr -d ' '
}

fc_applies() {
	grep -c '^apply' "$FC_LOG" 2>/dev/null || true
}

echo '== list =='
list=$(IPKG_INSTROOT="$ROOT" PATH="$STUB:$HOST_BIN:$PATH" "$RUNTIME_SHELL" "$RPCD" list)
json_contains "$list" '"getStatus":{}'
json_contains "$list" '"apply":{"mode":"string","pwm":"int","max_rpm":"int"}'
echo "list: $list"

echo '== rpm: оценка по pwm_raw и max_rpm =='
set_raw 80
set_uci max_rpm 3000
out=$(run_method getStatus)
json_check "$out" 'tach_available=false' 'rpm=941' 'rpm_source=estimated' 'rpm_estimated=true' 'max_rpm=3000'
echo 'raw=80, max=3000 -> rpm=941'
set_raw 255
out=$(run_method getStatus)
json_check "$out" 'rpm=3000' 'rpm_estimated=true'
echo 'raw=255, max=3000 -> rpm=3000'
set_raw 0
out=$(run_method getStatus)
json_check "$out" 'rpm=0' 'rpm_estimated=true'
echo 'raw=0 -> rpm=0'
set_raw 80
set_uci max_rpm 100
out=$(run_method getStatus)
json_check "$out" 'max_rpm=500' 'rpm=157'
echo 'max_rpm=100 -> clamp 500, raw=80 -> rpm=157'
set_uci max_rpm 20000
out=$(run_method getStatus)
json_check "$out" 'max_rpm=10000'
echo 'max_rpm=20000 -> clamp 10000'
set_uci max_rpm 3000

echo '== rpm: настоящий fan1_input =='
add_tach 1234
out=$(run_method getStatus)
json_check "$out" 'tach_available=true' 'rpm=1234' 'rpm_source=measured' 'rpm_estimated=false'
echo 'fan1_input=1234 -> rpm=1234, measured'
remove_tach
out=$(run_method getStatus)
json_check "$out" 'tach_available=false' 'rpm_source=estimated' 'rpm_estimated=true'
echo 'без fan1_input -> estimated'
clear_raw

echo '== monitor: PWM не пишется =='
out=$(run_method apply '{"mode":"monitor","pwm":90}')
json_check "$out" 'ok=true' 'mode=monitor' 'manual_pwm=90' 'state=kernel'
[ "$(fc_applies)" = '0' ] || fail 'fan-control apply was called in monitor mode'
grep -q '^set mode=monitor$' "$UCI_LOG" || fail 'mode was not saved'
grep -q '^set manual_pwm=90$' "$UCI_LOG" || fail 'manual_pwm was not saved'
grep -q '^commit luci-fan$' "$UCI_LOG" || fail 'uci commit was not called'
echo 'monitor: ok=true, mode=monitor, fan-control apply не вызван'

echo '== manual 80: применяется fan-control apply =='
before=$(fc_applies)
out=$(run_method apply '{"mode":"manual","pwm":80}')
json_check "$out" 'ok=true' 'mode=manual' 'manual_pwm=80' 'state=manual'
grep -q '^set mode=manual$' "$UCI_LOG" || fail 'mode=manual was not saved'
grep -q '^set manual_pwm=80$' "$UCI_LOG" || fail 'manual_pwm=80 was not saved'
[ "$(fc_applies)" -eq $((before + 1)) ] || fail 'fan-control apply was not called exactly once'
grep -q '^apply mode=manual pwm=80$' "$FC_LOG" || fail 'fan-control saw wrong values'
echo 'manual: ok=true, mode=manual, manual_pwm=80, fan-control apply вызван'

echo '== pwm 150: отказ, конфиг не изменён =='
state_before=$(config_state)
uci_before=$(uci_writes)
fc_before=$(fc_applies)
out=$(run_method apply '{"mode":"manual","pwm":150}')
json_check "$out" 'ok=false'
json_contains "$out" 'between 0 and 100'
[ "$(config_state)" = "$state_before" ] || fail 'config changed on invalid pwm'
[ "$(uci_writes)" = "$uci_before" ] || fail 'uci was written on invalid pwm'
[ "$(fc_applies)" = "$fc_before" ] || fail 'fan-control was called on invalid pwm'
echo "pwm 150: $out"

echo '== неверный режим: отказ, конфиг не изменён =='
state_before=$(config_state)
out=$(run_method apply '{"mode":"turbo","pwm":10}')
json_check "$out" 'ok=false'
json_contains "$out" 'monitor'
[ "$(config_state)" = "$state_before" ] || fail 'config changed on invalid mode'
echo "mode turbo: $out"

echo '== нецелое pwm: отказ =='
out=$(run_method apply '{"mode":"manual","pwm":"50.5"}')
json_check "$out" 'ok=false'
json_contains "$out" 'between 0 and 100'
echo "pwm 50.5: $out"

echo '== пустой mode: отказ =='
state_before=$(config_state)
out=$(run_method apply '{"mode":""}')
json_check "$out" 'ok=false'
json_contains "$out" 'monitor'
[ "$(config_state)" = "$state_before" ] || fail 'config changed on empty mode'
echo "mode empty: $out"

echo '== пустой pwm: отказ =='
out=$(run_method apply '{"pwm":""}')
json_check "$out" 'ok=false'
json_contains "$out" 'between 0 and 100'
echo "pwm empty: $out"

echo '== apply max_rpm 100: отказ, конфиг не изменён =='
state_before=$(config_state)
uci_before=$(uci_writes)
out=$(run_method apply '{"max_rpm":100}')
json_check "$out" 'ok=false'
json_contains "$out" '500 and 10000'
[ "$(config_state)" = "$state_before" ] || fail 'config changed on invalid max_rpm'
[ "$(uci_writes)" = "$uci_before" ] || fail 'uci was written on invalid max_rpm'
echo "max_rpm 100: $out"

echo '== apply manual 50 max_rpm 4000 =='
before=$(fc_applies)
out=$(run_method apply '{"mode":"manual","pwm":50,"max_rpm":4000}')
json_check "$out" 'ok=true' 'mode=manual' 'manual_pwm=50' 'max_rpm=4000' \
	'rpm=2008' 'rpm_source=estimated' 'rpm_estimated=true'
grep -q '^set max_rpm=4000$' "$UCI_LOG" || fail 'max_rpm=4000 was not saved'
[ "$(fc_applies)" -eq $((before + 1)) ] || fail 'fan-control apply was not called for max_rpm test'
echo 'manual 50, max_rpm=4000 -> raw=128, rpm=2008'

echo '== пустой JSON: значения из UCI =='
before=$(fc_applies)
out=$(run_method apply '{}')
json_check "$out" 'ok=true' 'mode=manual' 'manual_pwm=50' 'max_rpm=4000' 'rpm=2008'
[ "$(fc_applies)" -eq $((before + 1)) ] || fail 'empty JSON did not apply current UCI values'
echo '{}: ok=true, mode=manual, manual_pwm=50, max_rpm=4000 (из UCI)'

echo '== битый JSON: отказ =='
state_before=$(config_state)
out=$(run_method apply '{' 2>/dev/null)
json_check "$out" 'ok=false'
json_contains "$out" 'invalid JSON'
[ "$(config_state)" = "$state_before" ] || fail 'config changed on malformed JSON'
echo "invalid JSON: $out"

echo 'PASS rpcd luci.fan: list/getStatus/apply, validation, monitor no-write, manual apply'
