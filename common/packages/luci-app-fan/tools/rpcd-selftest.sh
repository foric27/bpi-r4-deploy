#!/bin/sh
# Локальная проверка rpcd-модуля luci.fan без устройства.
#
# Используется настоящий jshn из собранного дерева OpenWrt и заглушки
# uci/fan-control; JSON подаётся в stdin так же, как его передаёт rpcd.
# Запуск: sh tools/rpcd-selftest.sh
set -eu

PKG_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
REPO_DIR=$(CDPATH= cd -- "$PKG_DIR/../../.." && pwd)
RPCD="$PKG_DIR/root/usr/libexec/rpcd/luci.fan"
HOST_BIN="$REPO_DIR/openwrt/staging_dir/host/bin"
HOST_JSHN="$HOST_BIN/jshn"
HOST_JSHN_LIB="$REPO_DIR/openwrt/staging_dir/host/share/libubox/jshn.sh"

if [ ! -x "$HOST_JSHN" ] || [ ! -r "$HOST_JSHN_LIB" ]; then
	echo "SKIP: host jshn not found in $HOST_BIN" >&2
	exit 0
fi

# jshn.sh использует `export --`, которого нет в dash; на устройстве это
# busybox ash. Локально исполняем тем же классом shell — bash/ash.
RUNTIME_SHELL=$(command -v bash 2>/dev/null || true)
if [ -z "$RUNTIME_SHELL" ]; then
	echo 'SKIP: bash/ash is required to source jshn.sh locally' >&2
	exit 0
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT INT TERM

ROOT="$TMP/root"
STUB="$TMP/bin"
STATE="$TMP/state"
UCI_LOG="$TMP/uci.log"
FC_LOG="$TMP/fan-control.log"
mkdir -p "$ROOT/usr/share/libubox" "$ROOT/usr/libexec" "$STUB"
cp "$HOST_JSHN_LIB" "$ROOT/usr/share/libubox/jshn.sh"
printf 'mode=monitor\nmanual_pwm=50\npoll_interval=5\n' > "$STATE"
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
case "$1" in
	status)
		printf 'mode=%s\n' "$mode"
		printf 'supported=1\npwm_supported=1\nthermal_supported=1\n'
		printf 'hwmon_name=pwmfan\nhwmon_path=/sys/class/hwmon/hwmon9\n'
		printf 'pwm_path=/sys/class/hwmon/hwmon9/pwm1\n'
		printf 'pwm_raw=204\npwm_percent=%s\npwm_enable=1\npwm_writable=1\n' "$pwm"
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
		IPKG_INSTROOT="$ROOT" PATH="$STUB:$HOST_BIN:$PATH" \
		"$RUNTIME_SHELL" "$RPCD" call "$method"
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
json_contains "$list" '"apply":{"mode":"mode","pwm":"pwm"}'
echo "list: $list"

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

echo '== пустой JSON: значения из UCI =='
before=$(fc_applies)
out=$(run_method apply '{}')
json_check "$out" 'ok=true' 'mode=manual' 'manual_pwm=80'
[ "$(fc_applies)" -eq $((before + 1)) ] || fail 'empty JSON did not apply current UCI values'
echo '{}: ok=true, mode=manual, manual_pwm=80 (из UCI)'

echo '== битый JSON: отказ =='
state_before=$(config_state)
out=$(run_method apply '{' 2>/dev/null)
json_check "$out" 'ok=false'
json_contains "$out" 'invalid JSON'
[ "$(config_state)" = "$state_before" ] || fail 'config changed on malformed JSON'
echo "invalid JSON: $out"

echo 'PASS rpcd luci.fan: list/getStatus/apply, validation, monitor no-write, manual apply'
