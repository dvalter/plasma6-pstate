#!/bin/bash

# Reads and changes the CPU, Intel GPU and vendor specific power settings.
# The widget runs it through sudo, see 99-plasma-pstate.

# PLASMA_PSTATE_SYSFS lets the widget run against a fake sysfs tree for
# testing. It is ignored when running as root, so it can't be abused through
# the sudoers rule.
SYSFS=/sys
if [ "$EUID" -ne 0 ] && [ -n "$PLASMA_PSTATE_SYSFS" ]; then
    SYSFS=$PLASMA_PSTATE_SYSFS
fi

# Reading the settings runs every two seconds, so it avoids starting
# processes: no command substitutions or pipes, only builtins.

# get <variable> <file>: sets variable to the first line of file, or to
# nothing if there is no such file
get() {
    local -n _get_value=$1
    _get_value=
    if [ -r "$2" ]; then
        IFS= read -r _get_value < "$2"
    fi
    return 0
}

# find_file <variable> <content> <file>...: sets variable to the first file
# holding content, or to nothing
find_file() {
    local -n _found_file=$1
    local _want=$2 _file _content
    shift 2
    _found_file=
    for _file in "$@"; do
        get _content "$_file"
        if [ "$_content" == "$_want" ]; then
            _found_file=$_file
            return 0
        fi
    done
}

# watts <variable> <file>: sets variable to the microwatts in file as watts
watts() {
    local -n _watts=$1
    get _watts "$2"
    if [ -n "$_watts" ]; then
        _watts=$(( _watts / 1000000 ))
    fi
}

CPU=$SYSFS/devices/system/cpu
INTEL_PSTATE=$CPU/intel_pstate

# The first DRM cards with Intel's and Nvidia's PCI vendor ids
find_file GPU 0x8086 "$SYSFS"/class/drm/card?/device/vendor
GPU=${GPU%/device/vendor}
find_file NVIDIA_GPU 0x10de "$SYSFS"/class/drm/card?/device/vendor
NVIDIA_GPU=${NVIDIA_GPU%/device/vendor}

# Intel's Running Average Power Limit of the CPU package, with the start of
# the file names of its long and short term constraints
find_file INTEL_RAPL package-0 "$SYSFS"/class/powercap/intel-rapl/*/name
INTEL_RAPL=${INTEL_RAPL%/name}
RAPL_LONG=
RAPL_SHORT=
if [ -n "$INTEL_RAPL" ]; then
    find_file RAPL_LONG long_term "$INTEL_RAPL"/constraint_*_name
    RAPL_LONG=${RAPL_LONG%_name}
    find_file RAPL_SHORT short_term "$INTEL_RAPL"/constraint_*_name
    RAPL_SHORT=${RAPL_SHORT%_name}
fi

# rapl_max <variable> <constraint> <default>: sets variable to the most watts
# a limit may be set to, which the hardware may not tell
rapl_max() {
    local -n _rapl_max=$1
    _rapl_max=
    if [ -n "$2" ]; then
        watts _rapl_max "$2_max_power_uw"
        if [ "${_rapl_max:-0}" -le 0 ]; then
            _rapl_max=$3
        fi
    fi
}

rapl_max RAPL_LONG_MAX "$RAPL_LONG" 100
rapl_max RAPL_SHORT_MAX "$RAPL_SHORT" 200

# set_rapl <watts> <constraint>
set_rapl() {
    write $(( $1 * 1000000 )) "$2_power_limit_uw" && write 1 "$INTEL_RAPL/enabled"
}

# Turbo is switched with the generic cpufreq boost, intel_pstate's no_turbo or
# AMD's cpb
if [ -f "$CPU/cpufreq/boost" ]; then
    TURBO=$CPU/cpufreq/boost
    TURBO_ON=1
    TURBO_OFF=0
elif [ -f "$INTEL_PSTATE/no_turbo" ]; then
    TURBO=$INTEL_PSTATE/no_turbo
    TURBO_ON=0
    TURBO_OFF=1
elif [ -f "$CPU/cpufreq/policy0/cpb" ]; then
    TURBO=$CPU/cpufreq/policy0/cpb
    TURBO_ON=1
    TURBO_OFF=0
fi
LG_LAPTOP=$SYSFS/devices/platform/lg-laptop
# Intel's Thermal Control Circuit offset, lowering the throttling temperature
find_file INTEL_TCC "TCC Offset" "$SYSFS"/class/thermal/*/type
INTEL_TCC=${INTEL_TCC%/type}

# write <value> <file>...: only writes to existing files
write() {
    local value=$1 file
    shift
    for file in "$@"; do
        if [ ! -f "$file" ]; then
            echo "set_prefs.sh: $file doesn't exist" >&2
            return 1
        fi
        printf '%s\n' "$value" > "$file" || return
    done
}

# write_nonzero <value> <file>: like write, but ignores 0
write_nonzero() {
    if [ "$1" != "0" ]; then
        write "$1" "$2"
    fi
}

# write_bool <value> <file> <value for true> <value for false>
write_bool() {
    if [ "$1" == "true" ]; then
        write "$3" "$2"
    else
        write "$4" "$2"
    fi
}

# list <variable> <file>: sets variable to the words in file, separated by
# single spaces
list() {
    local -n _list=$1
    local _words=()
    if [ -r "$2" ]; then
        read -r -a _words < "$2"
    fi
    _list=${_words[*]}
}

# bool <variable> <file> <value for false>: sets variable to true unless the
# file holds the value for false
bool() {
    local -n _bool=$1
    get _bool "$2"
    if [ "$_bool" == "$3" ]; then
        _bool=false
    else
        _bool=true
    fi
}

# Only Dells have thermal modes. smbios-thermal-ctl is slow, and on Dells
# its SMM calls stall all CPUs for a moment, so don't run it needlessly.
is_dell() {
    local vendor
    get vendor "$SYSFS/class/dmi/id/sys_vendor"
    [[ "$vendor" == Dell* ]]
}

has_lg_laptop() {
    [ -d "$LG_LAPTOP" ]
}


set_energy_perf() {
    if [ -f "$CPU/cpu0/cpufreq/energy_performance_preference" ]; then
        write "$1" "$CPU"/cpu*/cpufreq/energy_performance_preference
    else
        local pnum
        pnum=$(echo "$1" | sed -r 's/^performance$/0/;
                                   s/^balance_performance$/4/;
                                   s/^(default|normal)$/6/;
                                   s/^balance_power?$/8/;
                                   s/^power(save)?$/15/')
        x86_energy_perf_policy "$pnum" > /dev/null 2>&1
    fi
}

# The energy performance bias, used without an energy performance preference
read_energy_perf_bias() {
    x86_energy_perf_policy -r 2> /dev/null | grep -v 'HWP_' | \
        sed -r 's/://;
                s/(0x0000000000000000|EPB 0)/performance/;
                s/(0x0000000000000004|EPB 4)/balance_performance/;
                s/(0x0000000000000006|EPB 6)/default/;
                s/(0x0000000000000008|EPB 8)/balance_power/;
                s/(0x000000000000000f|EPB 15)/power/' | \
        awk '{ printf "%s\n", $2; }' | head -n 1
}

read_thermal_mode() {
    smbios-thermal-ctl -g | grep -C 1 "Current Thermal Modes:" | tail -n 1 | \
        awk '{$1=$1;print}' | sed "s/\t//g; s/ /-/g" | tr "[A-Z]" "[a-z]"
}

# Asking nvidia-settings wakes up the GPU, so this isn't part of read_all. It
# doesn't need root.
read_powermizer() {
    local powermizer
    if [ -n "$NVIDIA_GPU" ]; then
        powermizer=$(nvidia-settings -q GpuPowerMizerMode 2> /dev/null | \
            grep "Attribute 'GPUPowerMizerMode'" | \
            awk -F "): " '{print $2}' | awk -F "." '{print $1}')
    fi
    if [ -n "$powermizer" ]; then
        echo "{\"powermizer\":\"$powermizer\"}"
    else
        echo "{}"
    fi
}

fields=()

# field <name> <value>: adds a setting to the output, unless the hardware
# lacks it
field() {
    if [ -n "$2" ]; then
        fields+=("\"$1\":\"$2\"")
    fi
}

# field_file <name> <file>: adds a setting with the first line of file
field_file() {
    local value
    get value "$2"
    field "$1" "$value"
}

print_fields() {
    local IFS=,
    echo "{${fields[*]}}"
}

# The settings that need root to read. They are only read when the widget
# starts and after changing them.
read_privileged() {
    if is_dell; then
        field thermal_mode "$(read_thermal_mode)"
    fi
    if [ ! -f "$CPU/cpu0/cpufreq/energy_performance_preference" ]; then
        field energy_perf "$(read_energy_perf_bias)"
    fi
    print_fields
}

# All other settings, which don't need root
read_all() {
    local value

    field_file cpu_min_perf "$INTEL_PSTATE/min_perf_pct"
    field_file cpu_max_perf "$INTEL_PSTATE/max_perf_pct"
    if [ -n "$TURBO" ]; then
        bool value "$TURBO" "$TURBO_OFF"
        field cpu_turbo "$value"
    fi
    if [ -n "$GPU" ]; then
        field_file gpu_min_freq "$GPU/gt_min_freq_mhz"
        field_file gpu_max_freq "$GPU/gt_max_freq_mhz"
        field_file gpu_min_limit "$GPU/gt_RP1_freq_mhz"
        field_file gpu_max_limit "$GPU/gt_RP0_freq_mhz"
        field_file gpu_boost_freq "$GPU/gt_boost_freq_mhz"
        field_file gpu_cur_freq "$GPU/gt_cur_freq_mhz"
    fi
    field_file cpu_governor "$CPU/cpu0/cpufreq/scaling_governor"
    list value "$CPU/cpu0/cpufreq/scaling_available_governors"
    field cpu_available_governors "$value"
    field_file energy_perf "$CPU/cpu0/cpufreq/energy_performance_preference"

    # Only offered by drivers listing the frequencies they support
    local frequencies=$CPU/cpu0/cpufreq/scaling_available_frequencies
    if [ -f "$frequencies" ]; then
        list value "$frequencies"
        field cpu_available_frequencies "$value"
        field_file cpufreq_scaling_min_freq "$CPU/cpu0/cpufreq/scaling_min_freq"
        field_file cpufreq_scaling_max_freq "$CPU/cpu0/cpufreq/scaling_max_freq"
    fi

    if [ -n "$RAPL_LONG" ]; then
        watts value "${RAPL_LONG}_power_limit_uw"
        field intel_rapl_long "$value"
        field intel_rapl_long_max "$RAPL_LONG_MAX"
    fi
    if [ -n "$RAPL_SHORT" ]; then
        watts value "${RAPL_SHORT}_power_limit_uw"
        field intel_rapl_short "$value"
        field intel_rapl_short_max "$RAPL_SHORT_MAX"
    fi

    if [ -n "$INTEL_TCC" ]; then
        field_file intel_tcc_cur_state "$INTEL_TCC/cur_state"
        field_file intel_tcc_max_state "$INTEL_TCC/max_state"
    fi

    # The speeds of all fans the hwmon drivers know
    local fan speeds=()
    for fan in "$SYSFS"/class/hwmon/hwmon*/fan[0-9]*_input; do
        get value "$fan"
        if [ -n "$value" ]; then
            speeds+=("$value")
        fi
    done
    field fan_speeds "${speeds[*]}"

    # Whether the Nvidia GPU is active or suspended, read without waking it up
    if [ -n "$NVIDIA_GPU" ]; then
        field_file nvidia_runtime_status "$NVIDIA_GPU/device/power/runtime_status"
    fi

    if has_lg_laptop; then
        get value "$LG_LAPTOP/battery_care_limit"
        if [ "$value" == "80" ]; then
            field lg_battery_charge_limit true
        else
            field lg_battery_charge_limit false
        fi
        bool value "$LG_LAPTOP/usb_charge" 0
        field lg_usb_charge "$value"
        bool value "$LG_LAPTOP/fan_mode" 1
        field lg_fan_mode "$value"
    fi

    print_fields
}

usage() {
    echo "Usage:"
    echo "1: set_prefs.sh [ -cpu-min-perf |"
    echo "                  -cpu-max-perf |"
    echo "                  -cpu-turbo |"
    echo "                  -gpu-min-freq |"
    echo "                  -gpu-max-freq |"
    echo "                  -gpu-boost-freq |"
    echo "                  -cpu-governor |"
    echo "                  -energy-perf |"
    echo "                  -thermal-mode |"
    echo "                  -lg-battery-charge-limit |"
    echo "                  -lg-fan-mode |"
    echo "                  -lg-usb-charge |"
    echo "                  -powermizer |"
    echo "                  -intel-tcc-cur-state |"
    echo "                  -intel-rapl-long |"
    echo "                  -intel-rapl-short |"
    echo "                  -cpufreq-scaling-min-freq |"
    echo "                  -cpufreq-scaling-max-freq ] value"
    echo "2: set_prefs.sh -read-all"
    echo "3: set_prefs.sh -read-privileged"
    echo "4: set_prefs.sh -read-powermizer"
    exit 3
}

# This runs as root, so only accept the values the widget can send.
PERCENT='[0-9]|[1-9][0-9]|100'
MHZ='[0-9]{1,5}'
BOOL='true|false'
GOVERNOR='[a-z_]+'
ENERGY_PERF='default|performance|balance_performance|balance_power|power'
THERMAL_MODE='performance|balanced|cool-bottom|quiet'
POWERMIZER='[0-2]'
TCC='[0-9]{1,3}'
WATTS='[1-9][0-9]{0,3}'
KHZ='[0-9]{1,9}'
FREQUENCIES=$CPU/cpu0/cpufreq/scaling_available_frequencies

# accept <regex>: exits unless the value matches regex
accept() {
    if ! [[ $value =~ ^($1)$ ]]; then
        echo "set_prefs.sh: invalid value for $option: '$value'" >&2
        exit 2
    fi
}

# accept_at_most <number>: exits unless the value is at most number
accept_at_most() {
    if [ -n "$1" ] && [ "$value" -gt "$1" ]; then
        echo "set_prefs.sh: $value is too large for $option" >&2
        exit 2
    fi
}

# accept_listed <file>: exits unless the value is one of the words in file,
# if it exists
accept_listed() {
    if [ -f "$1" ] && ! [[ " $(cat "$1") " == *" $value "* ]]; then
        echo "set_prefs.sh: $value isn't available for $option" >&2
        exit 2
    fi
}

option=$1
value=$2

case $option in
    -cpu-min-perf)            accept "$PERCENT";      write_nonzero "$value" "$INTEL_PSTATE/min_perf_pct" ;;
    -cpu-max-perf)            accept "$PERCENT";      write_nonzero "$value" "$INTEL_PSTATE/max_perf_pct" ;;
    -cpu-turbo)               accept "$BOOL";         write_bool "$value" "$TURBO" "$TURBO_ON" "$TURBO_OFF" ;;
    -gpu-min-freq)            accept "$MHZ";          write_nonzero "$value" "$GPU/gt_min_freq_mhz" ;;
    -gpu-max-freq)            accept "$MHZ";          write_nonzero "$value" "$GPU/gt_max_freq_mhz" ;;
    -gpu-boost-freq)          accept "$MHZ";          write_nonzero "$value" "$GPU/gt_boost_freq_mhz" ;;
    -cpu-governor)            accept "$GOVERNOR";     accept_listed "$CPU/cpu0/cpufreq/scaling_available_governors"; write "$value" "$CPU"/cpu*/cpufreq/scaling_governor ;;
    -energy-perf)             accept "$ENERGY_PERF";  set_energy_perf "$value" ;;
    -thermal-mode)            accept "$THERMAL_MODE"; smbios-thermal-ctl --set-thermal-mode="$value" 2> /dev/null ;;
    -lg-battery-charge-limit) accept "$BOOL";         write_bool "$value" "$LG_LAPTOP/battery_care_limit" 80 100 ;;
    -lg-fan-mode)             accept "$BOOL";         write_bool "$value" "$LG_LAPTOP/fan_mode" 0 1 ;;
    -lg-usb-charge)           accept "$BOOL";         write_bool "$value" "$LG_LAPTOP/usb_charge" 1 0 ;;
    -powermizer)              accept "$POWERMIZER";   nvidia-settings -a "[gpu:0]/GpuPowerMizerMode=$value" 2> /dev/null ;;
    -intel-tcc-cur-state)     accept "$TCC";          accept_at_most "$(cat "$INTEL_TCC/max_state" 2> /dev/null)"; write "$value" "$INTEL_TCC/cur_state" ;;
    -intel-rapl-long)         accept "$WATTS";        accept_at_most "$RAPL_LONG_MAX"; set_rapl "$value" "$RAPL_LONG" ;;
    -intel-rapl-short)        accept "$WATTS";        accept_at_most "$RAPL_SHORT_MAX"; set_rapl "$value" "$RAPL_SHORT" ;;
    -cpufreq-scaling-min-freq) accept "$KHZ";        accept_listed "$FREQUENCIES"; write "$value" "$CPU"/cpu*/cpufreq/scaling_min_freq ;;
    -cpufreq-scaling-max-freq) accept "$KHZ";        accept_listed "$FREQUENCIES"; write "$value" "$CPU"/cpu*/cpufreq/scaling_max_freq ;;
    -read-all)                read_all ;;
    -read-privileged)         read_privileged ;;
    -read-powermizer)         read_powermizer ;;
    *)                        usage ;;
esac
