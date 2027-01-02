#!/run/current-system/sw/bin/bash
export PATH=/run/wrappers/bin:/etc/profiles/per-user/imo/bin:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin
# Shared remote helpers for giri-power. Source this from remote scripts.
export PATH=/run/wrappers/bin:/etc/profiles/per-user/imo/bin:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin
export XDG_RUNTIME_DIR=/run/user/1000
export DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus
export WAYLAND_DISPLAY=wayland-1
export NIRI_SOCKET="$(ls /run/user/1000/niri.wayland-*.sock 2>/dev/null | head -1)"
# Python is not in system PATH on giri; the python3 in the tlp-pd closure is
# stable, or the caller can set GIRI_PYTHON.
PYTHON=${GIRI_PYTHON:-$(command -v python3 2>/dev/null || true)}
if [ -z "$PYTHON" ]; then
  PYTHON=$(ls /nix/store/*-python3-3.*/bin/python3 2>/dev/null | head -1)
fi
HA_TOKEN_FILE=/tmp/giri-power-ha-token
HA_URL=http://192.168.10.4:8123
BAT_UEVENT=/sys/class/power_supply/BAT1/uevent
AC_ONLINE=/sys/class/power_supply/AC/online
RAPL=/sys/class/powercap/intel-rapl:0/energy_uj
PMC=/sys/kernel/debug/pmc_core

bat_field() { awk -F= -v k="POWER_SUPPLY_$1" '$1==k{print $2}' "$BAT_UEVENT"; }
ac_online() { cat "$AC_ONLINE"; }
rapl_uj() { cat "$RAPL"; }
pmc_s0() { cat "$PMC/slp_s0_residency_usec"; }
pmc_pc10() { awk '/Package C10 :/{print $4}' "$PMC/package_cstate_show"; }
ha_service() {
  [ -r "$HA_TOKEN_FILE" ] || return 1
  curl -s -m 15 -X POST \
    -H "Authorization: Bearer $(cat "$HA_TOKEN_FILE")" \
    -H "Content-Type: application/json" \
    -d '{"entity_id":"switch.smart_plug_socket_1"}' \
    "$HA_URL/api/services/switch/$1" >/dev/null 2>&1
}
ha_turn_on_until_ac() {
  local try
  for try in $(seq 1 60); do
    ha_service turn_on || true
    sleep 2
    [ "$(ac_online)" = 1 ] && { echo "$try"; return 0; }
  done
  echo "60"; return 1
}
restore_timers_file() {
  local f=/tmp/giri-power-timers t
  [ -r "$f" ] || return 0
  while IFS= read -r t; do
    [ -n "$t" ] && systemctl start "$t" >/dev/null 2>&1 || true
  done < "$f"
}
emit_kv() { printf '%s=%s\n' "$1" "$2"; }
