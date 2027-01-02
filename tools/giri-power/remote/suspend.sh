#!/run/current-system/sw/bin/bash
export PATH=/run/wrappers/bin:/etc/profiles/per-user/imo/bin:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin
# Args: DURATION_SECONDS OUTFILE. Run as root (systemd-run). Writes key=value result.
source "$(dirname "$0")/common.sh"
DURATION=${1:?duration}; OUTFILE=${2:-/tmp/giri-power-result.txt}
tmp="${OUTFILE}.tmp.$$"; exec > "$tmp" 2>&1
emit_kv mode sleep
emit_kv duration "$DURATION"
emit_kv t0 "$(date +%s)"
emit_kv pre_energy_uwh "$(bat_field ENERGY_NOW)"
emit_kv pre_capacity "$(bat_field CAPACITY)"
emit_kv pre_status "$(bat_field STATUS)"
emit_kv pre_ac "$(ac_online)"
emit_kv pre_s0_us "$(pmc_s0)"
emit_kv pre_pc10_us "$(pmc_pc10)"
emit_kv pre_gov "$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor)"
emit_kv pre_epp "$(cat /sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference)"
emit_kv pre_no_turbo "$(cat /sys/devices/system/cpu/intel_pstate/no_turbo)"
emit_kv pre_max_pct "$(cat /sys/devices/system/cpu/intel_pstate/max_perf_pct)"
emit_kv pre_touchpad "$(cat /sys/bus/i2c/devices/i2c-SYNA0103:00/power/wakeup)"
emit_kv pre_wol "$(ethtool enp0s31f6 2>/dev/null | awk '/Wake-on:/{print $2}')"
emit_kv pre_carrier "$(cat /sys/class/net/enp0s31f6/carrier)"
sleep 1
rtcwake -m mem -s "$DURATION"
rc=$?
emit_kv t1 "$(date +%s)"
emit_kv post_energy_uwh "$(bat_field ENERGY_NOW)"
emit_kv post_capacity "$(bat_field CAPACITY)"
emit_kv post_status "$(bat_field STATUS)"
emit_kv post_ac "$(ac_online)"
emit_kv post_s0_us "$(pmc_s0)"
emit_kv post_pc10_us "$(pmc_pc10)"
emit_kv rtcwake_rc "$rc"
try=$(ha_turn_on_until_ac || true)
emit_kv ac_restore_try "$try"
emit_kv ac_restored "$(ac_online)"
emit_kv restored_status "$(bat_field STATUS)"
emit_kv restored_capacity "$(bat_field CAPACITY)"
emit_kv restored_energy_uwh "$(bat_field ENERGY_NOW)"
restore_timers_file
emit_kv timers_restored 1
emit_kv finished_at "$(date +%s)"
mv "$tmp" "$OUTFILE"; chmod 644 "$OUTFILE"
