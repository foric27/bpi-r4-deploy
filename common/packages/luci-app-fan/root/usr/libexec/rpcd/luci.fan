#!/bin/sh
# rpcd-модуль luci.fan: отдаёт LuCI состояние вентилятора.
#
# Основа — luci.fan из luci-app-fan (MedyMa/luci-app, Apache-2.0).
# Изменения для bpi-r4-deploy: getStatus только читает sysfs (через
# fan-control status) и UCI; обороты берутся с тахометра, а без него
# оцениваются по pwm_raw и max_rpm; apply сохраняет режим/скважность/лимит
# оборотов и применяет ШИМ только в manual. Режимы smart/turbo и запись
# trip points удалены.

JSHN_LIB="${IPKG_INSTROOT}/usr/share/libubox/jshn.sh"
# shellcheck disable=SC1090
. "$JSHN_LIB"

FAN_CONTROL="${IPKG_INSTROOT}/usr/libexec/fan-control"
SYSINFO_DIR="${IPKG_INSTROOT}/tmp/sysinfo"
DEFAULT_MODE='monitor'
DEFAULT_MANUAL_PWM=50
DEFAULT_POLL_INTERVAL=5
DEFAULT_MAX_RPM=3000
MIN_MAX_RPM=500
MAX_MAX_RPM=10000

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

normalize_uint() {
	value=$(printf '%s' "$1" | sed 's/^0*//')
	[ -n "$value" ] || value=0
	printf '%s\n' "$value"
}

clamp_uint() {
	value=$(normalize_uint "$1")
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

read_number() {
	value=$(read_trimmed "$1") || return 1
	is_uint "$value" || return 1
	normalize_uint "$value"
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
	normalize_uint "$value"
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

# Ищет настоящий тахометр fan1_input: сначала в каталоге найденного pwm-hwmon,
# затем в соседних hwmon с именем pwmfan. Возвращает только значение > 0.
read_tach_rpm() {
	value=''
	if [ -n "$HWMON_PATH" ]; then
		value=$(read_number "${IPKG_INSTROOT}${HWMON_PATH}/fan1_input") || value=''
		if [ -n "$value" ] && [ "$value" -gt 0 ]; then
			printf '%s\n' "$value"
			return 0
		fi
	fi

	for hwmon in "${IPKG_INSTROOT}"/sys/class/hwmon/hwmon*; do
		[ -d "$hwmon" ] || continue
		name=$(read_trimmed "$hwmon/name") || continue
		case "$name" in
			pwmfan|pwm-fan|pwm_fan)
				;;
			*)
				continue
				;;
		esac
		value=$(read_number "$hwmon/fan1_input") || continue
		[ "$value" -gt 0 ] || continue
		printf '%s\n' "$value"
		return 0
	done

	return 1
}

get_status() {
	MODE=$(read_mode)
	MANUAL_PWM=$(read_uci_uint manual_pwm) || MANUAL_PWM=$DEFAULT_MANUAL_PWM
	MANUAL_PWM=$(clamp_uint "$MANUAL_PWM" 0 100)
	POLL_INTERVAL=$(read_uci_uint poll_interval) || POLL_INTERVAL=$DEFAULT_POLL_INTERVAL
	POLL_INTERVAL=$(clamp_uint "$POLL_INTERVAL" 1 30)
	MAX_RPM=$(read_uci_uint max_rpm) || MAX_RPM=$DEFAULT_MAX_RPM
	MAX_RPM=$(printf '%s' "$MAX_RPM" | sed 's/^0*//')
	[ -n "$MAX_RPM" ] || MAX_RPM=0
	MAX_RPM=$(clamp_uint "$MAX_RPM" "$MIN_MAX_RPM" "$MAX_MAX_RPM")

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

	# Реальный тахометр важнее того, что успел найти fan-control.
	if measured_rpm=$(read_tach_rpm); then
		TACH_AVAILABLE=1
		TACH_RPM=$measured_rpm
	elif [ "$TACH_AVAILABLE" = '1' ] && is_uint "$TACH_RPM" && [ "$TACH_RPM" -gt 0 ]; then
		:
	else
		TACH_AVAILABLE=0
		TACH_RPM=''
	fi

	# Обороты: измеренные, иначе оценка по фактической скважности pwm_raw.
	if [ "$TACH_AVAILABLE" = '1' ]; then
		RPM=$TACH_RPM
		RPM_SOURCE='measured'
		RPM_ESTIMATED=0
	elif is_uint "$PWM_RAW"; then
		RPM=$(( (PWM_RAW * MAX_RPM + 127) / 255 ))
		RPM_SOURCE='estimated'
		RPM_ESTIMATED=1
	else
		RPM=''
		RPM_SOURCE='unavailable'
		RPM_ESTIMATED=0
	fi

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
	json_add_string rpm "$RPM"
	json_add_string rpm_source "$RPM_SOURCE"
	json_add_boolean rpm_estimated "$RPM_ESTIMATED"
	json_add_int max_rpm "$MAX_RPM"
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
	if [ "$1" = 'ok' ]; then
		json_add_boolean ok 1
	fi
	json_dump
	json_cleanup
}

# Ошибка apply: конфиг и PWM не трогаются, ответ понятен LuCI.
json_error() {
	json_init
	json_add_boolean ok 0
	json_add_string error "$1"
	json_dump
	json_cleanup
}

# rpcd передаёт аргументы метода JSON-объектом в stdin.
read_input() {
	input=''
	read -r input || true
	[ -n "$input" ] || input='{}'
	printf '%s' "$input"
}

# Сохраняет режим, скважность и max_rpm в UCI, применяет ШИМ только в manual.
# Все поля JSON необязательны: отсутствующее берётся из UCI.
apply_settings() {
	input=$(read_input)
	# json_load() в jshn.sh теряет код возврата jshn: пустой вывод после
	# ошибки разбора даёт eval с кодом 0. Поэтому сначала проверяем JSON
	# отдельным вызовом jshn, затем загружаем гарантированно валидный объект.
	if ! jshn -r "$input" >/dev/null 2>&1; then
		json_error 'invalid JSON payload'
		return 0
	fi
	json_load "$input"

	requested_mode=''
	requested_pwm=''
	requested_max_rpm=''
	mode_present=1
	pwm_present=1
	max_rpm_present=1
	if json_get_type value_type mode; then
		mode_present=0
		json_get_var requested_mode mode
	fi
	if json_get_type value_type pwm; then
		pwm_present=0
		json_get_var requested_pwm pwm
	fi
	if json_get_type value_type max_rpm; then
		max_rpm_present=0
		json_get_var requested_max_rpm max_rpm
	fi
	json_cleanup

	if [ "$mode_present" = '0' ]; then
		case "$requested_mode" in
			monitor|manual)
				MODE=$requested_mode
				;;
			*)
				json_error 'mode must be "monitor" or "manual"'
				return 0
				;;
		esac
	else
		MODE=$(read_mode)
	fi

	if [ "$pwm_present" = '0' ]; then
		is_uint "$requested_pwm" || {
			json_error 'pwm must be an integer between 0 and 100'
			return 0
		}
		# Ведущие нули убираем: 080 — это 80, а не восьмеричное число.
		requested_pwm=$(printf '%s' "$requested_pwm" | sed 's/^0*//')
		[ -n "$requested_pwm" ] || requested_pwm=0
		if [ "$requested_pwm" -gt 100 ]; then
			json_error 'pwm must be an integer between 0 and 100'
			return 0
		fi
		PWM=$requested_pwm
	else
		PWM=$(read_uci_uint manual_pwm) || PWM=$DEFAULT_MANUAL_PWM
		PWM=$(clamp_uint "$PWM" 0 100)
	fi

	if [ "$max_rpm_present" = '0' ]; then
		is_uint "$requested_max_rpm" || {
			json_error 'max_rpm must be an integer between 500 and 10000'
			return 0
		}
		requested_max_rpm=$(printf '%s' "$requested_max_rpm" | sed 's/^0*//')
		[ -n "$requested_max_rpm" ] || requested_max_rpm=0
		if [ "$requested_max_rpm" -lt "$MIN_MAX_RPM" ] || [ "$requested_max_rpm" -gt "$MAX_MAX_RPM" ]; then
			json_error 'max_rpm must be an integer between 500 and 10000'
			return 0
		fi
		MAX_RPM=$requested_max_rpm
	else
		MAX_RPM=$(read_uci_uint max_rpm) || MAX_RPM=$DEFAULT_MAX_RPM
		MAX_RPM=$(printf '%s' "$MAX_RPM" | sed 's/^0*//')
		[ -n "$MAX_RPM" ] || MAX_RPM=0
		MAX_RPM=$(clamp_uint "$MAX_RPM" "$MIN_MAX_RPM" "$MAX_MAX_RPM")
	fi

	if ! uci -q set "luci-fan.@luci-fan[0].mode=$MODE"; then
		json_error 'failed to update UCI'
		return 0
	fi
	if ! uci -q set "luci-fan.@luci-fan[0].manual_pwm=$PWM"; then
		json_error 'failed to update UCI'
		return 0
	fi
	if ! uci -q set "luci-fan.@luci-fan[0].max_rpm=$MAX_RPM"; then
		json_error 'failed to update UCI'
		return 0
	fi
	if ! uci -q commit luci-fan; then
		json_error 'failed to commit UCI'
		return 0
	fi

	if [ "$MODE" = 'manual' ]; then
		if [ ! -x "$FAN_CONTROL" ]; then
			json_error 'fan-control is not available'
			return 0
		fi
		if ! "$FAN_CONTROL" apply >/dev/null 2>&1; then
			json_error 'failed to apply PWM'
			return 0
		fi
	fi

	get_status ok
}

case "$1" in
	list)
		json_init
		json_add_object getStatus
		json_close_object
		json_add_object apply
		json_add_string mode string
		json_add_string pwm int
		json_add_string max_rpm int
		json_close_object
		json_dump
		json_cleanup
		;;
	call)
		case "$2" in
			getStatus)
				get_status
				;;
			apply)
				apply_settings
				;;
		esac
		;;
esac
