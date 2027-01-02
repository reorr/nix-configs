#!/run/current-system/sw/bin/bash
export PATH=/run/wrappers/bin:/etc/profiles/per-user/imo/bin:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin
# Fixed-duration awake battery measurement. Args: SECONDS OUTFILE. Run as root.
source "$(dirname "$0")/common.sh"
SECS=${1:?seconds}; OUTFILE=${2:-/tmp/giri-power-result.txt}
tmp="${OUTFILE}.tmp.$$"; exec > "$tmp" 2>&1
emit_kv mode measure
emit_kv duration "$SECS"
emit_kv t0 "$(date +%s)"
emit_kv pre_energy_uwh "$(bat_field ENERGY_NOW)"
emit_kv pre_capacity "$(bat_field CAPACITY)"
emit_kv pre_status "$(bat_field STATUS)"
emit_kv pre_ac "$(ac_online)"
emit_kv pre_rapl_uj "$(rapl_uj)"
emit_kv pre_gov "$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor)"
emit_kv pre_epp "$(cat /sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference)"
emit_kv pre_no_turbo "$(cat /sys/devices/system/cpu/intel_pstate/no_turbo)"
emit_kv pre_max_pct "$(cat /sys/devices/system/cpu/intel_pstate/max_perf_pct)"
sleep "$SECS"
emit_kv t1 "$(date +%s)"
emit_kv post_energy_uwh "$(bat_field ENERGY_NOW)"
emit_kv post_capacity "$(bat_field CAPACITY)"
emit_kv post_status "$(bat_field STATUS)"
emit_kv post_ac "$(ac_online)"
emit_kv post_rapl_uj "$(rapl_uj)"
mv "$tmp" "$OUTFILE"; chmod 644 "$OUTFILE"
