#!/bin/bash
# Exercise set_prefs.sh against the mock sysfs tree and mock vendor tools.

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT=$HERE/../gr.ictpro.jsalatas.plasma.pstate/contents/code/set_prefs.sh
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

"$HERE/mock/setup.sh" "$WORK"
export PLASMA_PSTATE_SYSFS=$WORK/sys
export PATH=$HERE/mock/bin:$PATH

failures=0

# check <description> <key> <expected>: compare a key of -read-all output
check() {
    local actual
    actual=$("$SCRIPT" -read-all | python3 -c "import json,sys; print(json.load(sys.stdin).get('$2', '<missing>'))")
    if [ "$actual" == "$3" ]; then
        echo "ok   - $1"
    else
        echo "FAIL - $1: $2 is '$actual', expected '$3'"
        failures=$((failures + 1))
    fi
}

"$SCRIPT" -read-all | python3 -m json.tool > /dev/null || { echo "FAIL - -read-all is not valid JSON"; exit 1; }
echo "ok   - -read-all is valid JSON"

check "initial cpu min perf"       cpu_min_perf 20
check "initial turbo"              cpu_turbo true
check "initial gpu limits"         gpu_max_limit 1100
check "initial governor"           cpu_governor powersave
check "initial energy perf"        energy_perf balance_performance
check "thermal mode isn't polled"  thermal_mode '<missing>'
# check_privileged <description> <key> <expected>: like check, for -read-privileged
check_privileged() {
    local actual
    actual=$("$SCRIPT" -read-privileged | python3 -c "import json,sys; print(json.load(sys.stdin).get('$2', '<missing>'))")
    if [ "$actual" == "$3" ]; then
        echo "ok   - $1"
    else
        echo "FAIL - $1: $2 is '$actual', expected '$3'"
        failures=$((failures + 1))
    fi
}
check_privileged "initial dell thermal mode" thermal_mode balanced
check_privileged "no energy bias with a preference" energy_perf '<missing>'
check "initial lg battery limit"   lg_battery_charge_limit false
check "initial lg usb charge"      lg_usb_charge true
check "initial lg fan mode"        lg_fan_mode true
nvidia_log=$PLASMA_PSTATE_SYSFS/../nvidia-settings.log
rm -f "$nvidia_log"
check "powermizer isn't polled"    powermizer '<missing>'
if [ -e "$nvidia_log" ]; then
    echo "FAIL - -read-all ran nvidia-settings"
    failures=$((failures + 1))
else
    echo "ok   - -read-all doesn't run nvidia-settings"
fi
check_powermizer() {
    local actual
    actual=$("$SCRIPT" -read-powermizer)
    if [ "$actual" == "$2" ]; then
        echo "ok   - $1"
    else
        echo "FAIL - $1: -read-powermizer printed '$actual', expected '$2'"
        failures=$((failures + 1))
    fi
}
check_powermizer "read powermizer" '{"powermizer":"2"}'
check "initial rapl long term"     intel_rapl_long 28
check "rapl long term limit"       intel_rapl_long_max 45
check "initial rapl short term"    intel_rapl_short 64
check "default rapl short limit"   intel_rapl_short_max 200
check "no frequency list, no frequencies" cpufreq_scaling_min_freq '<missing>'
check "fan speeds"                 fan_speeds "2100 0 1800"
check "initial tcc offset"         intel_tcc_cur_state 0
check "tcc offset limit"           intel_tcc_max_state 63
check "nvidia runtime status"      nvidia_runtime_status suspended

"$SCRIPT" -cpu-min-perf 35;              check "set cpu min perf"      cpu_min_perf 35
"$SCRIPT" -cpu-max-perf 80;              check "set cpu max perf"      cpu_max_perf 80
"$SCRIPT" -cpu-min-perf 0;               check "min perf 0 is ignored" cpu_min_perf 35
"$SCRIPT" -cpu-turbo false;              check "disable turbo"         cpu_turbo false
"$SCRIPT" -gpu-min-freq 400;             check "set gpu min freq"      gpu_min_freq 400
"$SCRIPT" -gpu-max-freq 900;             check "set gpu max freq"      gpu_max_freq 900
"$SCRIPT" -gpu-boost-freq 1000;          check "set gpu boost freq"    gpu_boost_freq 1000
"$SCRIPT" -cpu-governor performance;     check "set governor"          cpu_governor performance
"$SCRIPT" -energy-perf power;            check "set energy perf"       energy_perf power
"$SCRIPT" -thermal-mode cool-bottom;     check_privileged "set dell thermal mode" thermal_mode cool-bottom
"$SCRIPT" -lg-battery-charge-limit true; check "set lg battery limit"  lg_battery_charge_limit true
"$SCRIPT" -lg-usb-charge false;          check "set lg usb charge"     lg_usb_charge false
"$SCRIPT" -lg-fan-mode false;            check "set lg fan mode"       lg_fan_mode false
"$SCRIPT" -intel-rapl-long 15;          check "set rapl long term"    intel_rapl_long 15
"$SCRIPT" -intel-rapl-short 30;         check "set rapl short term"   intel_rapl_short 30
rapl=$PLASMA_PSTATE_SYSFS/class/powercap/intel-rapl/intel-rapl:0
[ "$(cat "$rapl/constraint_0_power_limit_uw")" == 15000000 ] && [ "$(cat "$rapl/enabled")" == 1 ] || \
    { echo "FAIL - rapl not written in microwatts and enabled"; failures=$((failures + 1)); }
"$SCRIPT" -intel-tcc-cur-state 10;      check "set tcc offset"        intel_tcc_cur_state 10
"$SCRIPT" -powermizer 1;                 check_powermizer "set nvidia powermizer" '{"powermizer":"1"}'

for cpu in 0 1 2 3; do
    gov=$(cat "$PLASMA_PSTATE_SYSFS/devices/system/cpu/cpu$cpu/cpufreq/scaling_governor")
    [ "$gov" == "performance" ] || { echo "FAIL - governor not applied to cpu$cpu"; failures=$((failures + 1)); }
done
echo "ok   - governor applied to all cpus"

# reject <option> <value>: the value must be refused and nothing changed
reject() {
    local before after
    before=$("$SCRIPT" -read-all)
    if "$SCRIPT" "$1" "$2" 2> /dev/null; then
        echo "FAIL - $1 accepted '$2'"
        failures=$((failures + 1))
        return
    fi
    after=$("$SCRIPT" -read-all)
    if [ "$before" != "$after" ]; then
        echo "FAIL - rejected $1 '$2' still changed settings"
        failures=$((failures + 1))
        return
    fi
    echo "ok   - $1 rejects '$2'"
}

reject -cpu-min-perf ""
reject -cpu-min-perf 101
reject -cpu-max-perf "50 51"
reject -cpu-turbo yes
reject -gpu-max-freq -100
reject -cpu-governor "performance; reboot"
reject -cpu-governor "../../../etc/passwd"
reject -cpu-governor schedutil
reject -energy-perf balance
reject -thermal-mode "--help"
reject -lg-fan-mode 1
reject -powermizer 3
reject -intel-tcc-cur-state 64
reject -intel-rapl-long 46
reject -intel-rapl-long 0
reject -intel-rapl-short 201
reject -intel-tcc-cur-state -1
reject -powermizer "1 --assign=Foo=1"

# The Intel GPU is found whichever card it is
drm=$PLASMA_PSTATE_SYSFS/class/drm
mv "$drm/card0" "$drm/card2"
check "Intel GPU found as card2"       gpu_cur_freq 450
"$SCRIPT" -gpu-max-freq 1000;          check "set gpu max freq on card2" gpu_max_freq 1000
mv "$drm/card2" "$drm/card0"

# smbios-thermal-ctl only runs on Dells
printf 'LENOVO\n' > "$PLASMA_PSTATE_SYSFS/class/dmi/id/sys_vendor"
smbios_log=$PLASMA_PSTATE_SYSFS/../smbios-thermal-ctl.log
rm -f "$smbios_log"
check_privileged "not a Dell, no thermal mode" thermal_mode '<missing>'
[ -e "$smbios_log" ] && { echo "FAIL - smbios-thermal-ctl ran on a non-Dell"; failures=$((failures + 1)); }
printf 'Dell Inc.\n' > "$PLASMA_PSTATE_SYSFS/class/dmi/id/sys_vendor"

# Settings of hardware that isn't there are left out
rm "$nvidia_log"
rm -r "$drm/card1"
check_powermizer "no Nvidia GPU, no powermizer" '{}'
[ -e "$nvidia_log" ] && { echo "FAIL - nvidia-settings ran without an Nvidia GPU"; failures=$((failures + 1)); }
rm -r "$PLASMA_PSTATE_SYSFS/class/drm/card0" "$PLASMA_PSTATE_SYSFS/devices/platform/lg-laptop"
check "missing GPU is left out"        gpu_min_freq '<missing>'
check "missing LG laptop is left out"  lg_fan_mode '<missing>'
mv "$PLASMA_PSTATE_SYSFS/devices/system/cpu/intel_pstate" "$WORK/intel_pstate"
check "missing intel_pstate is left out" cpu_min_perf '<missing>'
check "missing turbo is left out"      cpu_turbo '<missing>'
mv "$WORK/intel_pstate" "$PLASMA_PSTATE_SYSFS/devices/system/cpu/intel_pstate"

rm -r "$PLASMA_PSTATE_SYSFS/class/powercap" "$PLASMA_PSTATE_SYSFS/class/thermal" "$PLASMA_PSTATE_SYSFS/class/hwmon"
check "no fans, no fan speeds"         fan_speeds '<missing>'
check "missing RAPL is left out"       intel_rapl_long '<missing>'
check "missing TCC is left out"        intel_tcc_cur_state '<missing>'
for option in -intel-rapl-long -intel-rapl-short -intel-tcc-cur-state; do
    if (cd "$WORK" && "$SCRIPT" $option 10 2> /dev/null) || ls "$WORK" | grep -q power_limit; then
        echo "FAIL - $option without the hardware"
        failures=$((failures + 1))
    else
        echo "ok   - $option fails without the hardware"
    fi
done

# Like a missing GPU, whose directory is then /
rm "$PLASMA_PSTATE_SYSFS/devices/system/cpu/intel_pstate/max_perf_pct"
if "$SCRIPT" -cpu-max-perf 50 2> /dev/null || [ -e "$PLASMA_PSTATE_SYSFS/devices/system/cpu/intel_pstate/max_perf_pct" ]; then
    echo "FAIL - writing a missing setting"
    failures=$((failures + 1))
else
    echo "ok   - writing a missing setting fails and creates nothing"
fi
printf '100\n' > "$PLASMA_PSTATE_SYSFS/devices/system/cpu/intel_pstate/max_perf_pct"

chmod a-w "$PLASMA_PSTATE_SYSFS/devices/system/cpu/intel_pstate/max_perf_pct"
if "$SCRIPT" -cpu-max-perf 50 2> /dev/null; then
    echo "FAIL - failed write exits with 0"
    failures=$((failures + 1))
else
    echo "ok   - failed write exits with an error"
fi

# A CPU without intel_pstate, with turbo through the generic cpufreq boost,
# and then AMD's cpb
"$HERE/mock/setup.sh" "$WORK/amd" amd
export PLASMA_PSTATE_SYSFS=$WORK/amd/sys
boost=$PLASMA_PSTATE_SYSFS/devices/system/cpu/cpufreq/boost
check "amd: no intel_pstate"            cpu_min_perf '<missing>'
check "amd: boost on"                   cpu_turbo true
check "amd: available governors"        cpu_available_governors "conservative ondemand userspace powersave performance schedutil"
"$SCRIPT" -cpu-governor ondemand
check "amd: set ondemand governor"      cpu_governor ondemand
check "amd: available frequencies"      cpu_available_frequencies "3600000 2800000 2200000"
check "amd: min frequency"              cpufreq_scaling_min_freq 2200000
"$SCRIPT" -cpufreq-scaling-max-freq 2800000
check "amd: set max frequency"          cpufreq_scaling_max_freq 2800000
for cpu in 0 1 2 3; do
    [ "$(cat "$PLASMA_PSTATE_SYSFS/devices/system/cpu/cpu$cpu/cpufreq/scaling_max_freq")" == 2800000 ] || \
        { echo "FAIL - max frequency not applied to cpu$cpu"; failures=$((failures + 1)); }
done
reject -cpufreq-scaling-min-freq 3000000
reject -cpufreq-scaling-min-freq "2200000 1"
"$SCRIPT" -cpu-turbo false
check "amd: disable boost"              cpu_turbo false
[ "$(cat "$boost")" == 0 ] || { echo "FAIL - boost not written"; failures=$((failures + 1)); }
mkdir -p "$PLASMA_PSTATE_SYSFS/devices/system/cpu/cpufreq/policy0"
mv "$boost" "$PLASMA_PSTATE_SYSFS/devices/system/cpu/cpufreq/policy0/cpb"
check "amd: cpb off"                    cpu_turbo false
"$SCRIPT" -cpu-turbo true
check "amd: enable cpb"                 cpu_turbo true
rm "$PLASMA_PSTATE_SYSFS/devices/system/cpu/cpufreq/policy0/cpb"
check "no turbo switch at all"          cpu_turbo '<missing>'
if "$SCRIPT" -cpu-turbo true 2> /dev/null; then
    echo "FAIL - setting turbo without a switch"
    failures=$((failures + 1))
fi

if [ $failures -ne 0 ]; then
    echo "$failures failure(s)"
    exit 1
fi
echo "All tests passed"
