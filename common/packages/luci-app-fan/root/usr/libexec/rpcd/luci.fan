#!/bin/sh
# rpcd-модуль luci.fan: отдаёт LuCI состояние вентилятора.
#
# Основа — luci.fan из luci-app-fan (MedyMa/luci-app, Apache-2.0).
# Изменения для bpi-r4-deploy: метод только читает sysfs (через fan-control
# status) и UCI; режимы smart/turbo и запись trip points удалены.

JSHN_LIB="${IPKG_INSTROOT}/usr/share/libubox/jshn.sh"
# shellcheck disable=SC1090
. "$JSHN_LIB"

FAN_CONTROL="${IPKG_INSTROOT}/usr/libexec/fan-control"
SYSINFO_DIR="${IPKG_INSTROOT}/tmp/sysinfo"
DEFAULT_MODE='monitor'
DEFAULT_MANUAL_PWM=50
DEFAULT_POLL_INTERVAL=5

is_uint() {
	case "$1" in
		''|*[!0-9]*)
			return 1
			;;
		*)
			return 0
			;;
	esac
}

clamp_uint() {
	value=$1
	minimum=$2
	maximum=$3

	[ "$value" -lt "$minimum" ] && value=$minimum
	[ "$value" -gt "$maximum" ] && value=$maximum
	printf '%s\n' "$value"
}

read_trimmed() {
	[ -r "$1" ] || return 1
	value=$(cat "$1" 2>/dev/null) || return 1
	printf '%s' "$value" | tr -d '\r' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//'
}

read_mode() {
	value=$(uci -q get 'luci-fan.@luci-fan[0].mode' 2>/dev/null)
	case "$value" in
		manual)
			printf '%s\n' 'manual'
			;;
		*)
			printf '%s\n' "$DEFAULT_MODE"
			;;
	esac
}

read_uci_uint() {
	value=$(uci -q get "luci-fan.@luci-fan[0].$1" 2>/dev/null)
	is_uint "$value" || return 1
	printf '%s\n' "$value"
}

load_board_profile() {
	BOARD_NAME=$(read_trimmed "$SYSINFO_DIR/board_name") || BOARD_NAME=''
	MODEL_NAME=$(read_trimmed "$SYSINFO_DIR/model") || MODEL_NAME=''
	lowered=$(printf '%s %s\n' "$BOARD_NAME" "$MODEL_NAME" | tr '[:upper:]' '[:lower:]')

	if printf '%s\n' "$lowered" | grep -Eiq 'bpi[-[:space:]]*r4|mt7988'; then
		IS_BPI_R4=1
		PROFILE='bpi-r4'
	else
		IS_BPI_R4=0
		PROFILE='generic'
	fi
}

# Разбирает key=value из fan-control status в переменные модуля.
parse_fan_status() {
	while IFS='=' read -r key value; do
		case "$key" in
			supported)            SUPPORTED=$value ;;
			pwm_supported)        PWM_SUPPORTED=$value ;;
			thermal_supported)    THERMAL_SUPPORTED=$value ;;
			hwmon_name)           HWMON_NAME=$value ;;
			hwmon_path)           HWMON_PATH=$value ;;
			pwm_path)             PWM_PATH=$value ;;
			pwm_raw)              PWM_RAW=$value ;;
			pwm_percent)          PWM_PERCENT=$value ;;
			pwm_enable)           PWM_ENABLE=$value ;;
			pwm_writable)         PWM_WRITABLE=$value ;;
			tach_available)       TACH_AVAILABLE=$value ;;
			tach_rpm)             TACH_RPM=$value ;;
			zone)                 ZONE=$value ;;
			zone_type)            ZONE_TYPE=$value ;;
			zone_temp_c)          ZONE_TEMP_C=$value ;;
			zone_max_trip_c)      ZONE_MAX_TRIP_C=$value ;;
			thermal_policy)       THERMAL_POLICY=$value ;;
			cooling_name)         COOLING_NAME=$value ;;
			cooling_state)        COOLING_STATE=$value ;;
			cooling_max)          COOLING_MAX=$value ;;
		esac
	done <<EOF
$(status_output)
EOF
}

# Отдельная функция, чтобы heredoc не тянул подстановку команды в parse.
status_output() {
	[ -x "$FAN_CONTROL" ] || return 0
	"$FAN_CONTROL" status 2>/dev/null
}

get_status() {
	MODE=$(read_mode)
	MANUAL_PWM=$(read_uci_uint manual_pwm) || MANUAL_PWM=$DEFAULT_MANUAL_PWM
	MANUAL_PWM=$(clamp_uint "$MANUAL_PWM" 0 100)
	POLL_INTERVAL=$(read_uci_uint poll_interval) || POLL_INTERVAL=$DEFAULT_POLL_INTERVAL
	POLL_INTERVAL=$(clamp_uint "$POLL_INTERVAL" 1 30)

	SUPPORTED=0
	PWM_SUPPORTED=0
	THERMAL_SUPPORTED=0
	HWMON_NAME=''
	HWMON_PATH=''
	PWM_PATH=''
	PWM_RAW=''
	PWM_PERCENT=''
	PWM_ENABLE=''
	PWM_WRITABLE=0
	TACH_AVAILABLE=0
	TACH_RPM=''
	ZONE=''
	ZONE_TYPE=''
	ZONE_TEMP_C=''
	ZONE_MAX_TRIP_C=''
	THERMAL_POLICY=''
	COOLING_NAME=''
	COOLING_STATE=''
	COOLING_MAX=''

	parse_fan_status
	load_board_profile

	STATE='unavailable'
	if [ "$SUPPORTED" = '1' ]; then
		if [ "$MODE" = 'manual' ]; then
			STATE='manual'
		else
			STATE='kernel'
		fi
	fi

	ERROR=''
	if [ "$PWM_SUPPORTED" != '1' ]; then
		ERROR='No pwm-fan hwmon interface was detected.'
	elif [ "$THERMAL_SUPPORTED" != '1' ]; then
		ERROR='No readable thermal zone was detected.'
	fi

	json_init
	json_add_string board_name "$BOARD_NAME"
	json_add_string model_name "$MODEL_NAME"
	json_add_boolean is_bpi_r4 "$IS_BPI_R4"
	json_add_string profile "$PROFILE"
	json_add_string mode "$MODE"
	json_add_int manual_pwm "$MANUAL_PWM"
	json_add_int poll_interval "$POLL_INTERVAL"
	json_add_string state "$STATE"
	json_add_boolean supported "$SUPPORTED"
	json_add_boolean pwm_supported "$PWM_SUPPORTED"
	json_add_boolean thermal_supported "$THERMAL_SUPPORTED"
	json_add_boolean pwm_writable "$PWM_WRITABLE"
	json_add_boolean tach_available "$TACH_AVAILABLE"
	json_add_string hwmon_name "$HWMON_NAME"
	json_add_string hwmon_path "$HWMON_PATH"
	json_add_string pwm_path "$PWM_PATH"
	json_add_string pwm_raw "$PWM_RAW"
	json_add_string pwm_percent "$PWM_PERCENT"
	json_add_string pwm_enable "$PWM_ENABLE"
	json_add_string tach_rpm "$TACH_RPM"
	json_add_string zone "$ZONE"
	json_add_string zone_type "$ZONE_TYPE"
	json_add_string zone_temp "$ZONE_TEMP_C"
	json_add_string zone_max_trip "$ZONE_MAX_TRIP_C"
	json_add_string thermal_policy "$THERMAL_POLICY"
	json_add_string cooling_name "$COOLING_NAME"
	json_add_string cooling_state "$COOLING_STATE"
	json_add_string cooling_max "$COOLING_MAX"
	json_add_string error "$ERROR"
	json_dump
	json_cleanup
}

case "$1" in
	list)
		json_init
		json_add_object getStatus
		json_close_object
		json_dump
		json_cleanup
		;;
	call)
		case "$2" in
			getStatus)
				get_status
				;;
		esac
		;;
esac
