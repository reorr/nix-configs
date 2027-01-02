#!/run/current-system/sw/bin/bash
export PATH=/run/wrappers/bin:/etc/profiles/per-user/imo/bin:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin
# Deep-sleep + hardware prerequisite checks. Run as root.
source "$(dirname "$0")/common.sh"
fail=0; warn=0
ok()   { printf 'PASS  %s\n' "$*"; }
bad()  { printf 'FAIL  %s\n' "$*"; fail=1; }
note() { printf 'WARN  %s\n' "$*"; warn=1; }
cmdline=$(cat /proc/cmdline)
[[ " $cmdline " == *" nvme.noacpi=1 "* ]] && ok "cmdline nvme.noacpi=1" || bad "cmdline missing nvme.noacpi=1"
[[ " $cmdline " == *" kfence.sample_interval=0 "* ]] && ok "cmdline kfence.sample_interval=0" || bad "cmdline missing kfence.sample_interval=0"
[[ "$(cat /sys/power/mem_sleep)" == *"[s2idle]"* ]] && ok "mem_sleep=[s2idle]" || bad "mem_sleep not s2idle"
[[ "$(ac_online)" == 1 ]] && ok "AC online=1" || bad "AC online=$(ac_online)"
cap=$(bat_field CAPACITY); [ "${cap:-0}" -ge 30 ] && ok "battery capacity=${cap}% (>=30%)" || bad "battery capacity=${cap}% (<30%)"
fu=$(systemctl --failed --no-legend | wc -l); [ "$fu" -eq 0 ] && ok "failed units=0" || bad "failed units=$fu"
systemctl is-active --quiet greetd && ok "greetd active" || bad "greetd inactive"
grep -q '^WOL_DISABLE="N"\|^WOL_DISABLE=N' /etc/tlp.conf && ok "TLP WOL_DISABLE=N" || bad "TLP WOL_DISABLE not N"
grep -q 'TLP_PROFILE_BAT="SAV"\|TLP_PROFILE_BAT=SAV' /etc/tlp.conf && ok "TLP_PROFILE_BAT=SAV" || bad "TLP_PROFILE_BAT not SAV"
ethtool enp0s31f6 2>/dev/null | grep -q 'Wake-on: g' && ok "ethtool Wake-on: g" || bad "ethtool Wake-on not g"
[[ "$(cat /sys/bus/pci/devices/0000:00:1f.6/power/wakeup)" == enabled ]] && ok "e1000e power/wakeup=enabled" || bad "e1000e power/wakeup not enabled"
[[ "$(cat /sys/class/net/enp0s31f6/carrier)" == 0 ]] && ok "ethernet carrier=0 (cable unplugged)" || bad "ethernet carrier=$(cat /sys/class/net/enp0s31f6/carrier) (plug cable out)"
for pair in \
  "touchpad:/sys/bus/i2c/devices/i2c-SYNA0103:00/power/wakeup" \
  "serio0:/sys/bus/serio/devices/serio0/power/wakeup" \
  "wifi:/sys/class/net/wlp0s20f3/device/power/wakeup"; do
  n=${pair%%:*}; p=${pair#*:}; v=$(cat "$p" 2>/dev/null)
  [ "$v" = disabled ] && ok "${n} wakeup=disabled" || bad "${n} wakeup=${v:-missing} (expected disabled)"
done
[[ -e /run/opengl-driver/lib/dri/iHD_drv_video.so ]] && ok "iHD VAAPI driver present" || bad "iHD VAAPI driver missing"
[[ -s /var/lib/sbctl/keys/db/db.pem ]] && ok "sbctl keys present" || bad "sbctl keys missing"
[[ -e /dev/snd/controlC0 ]] && ok "audio /dev/snd present" || note "audio /dev/snd missing"
[[ -e /dev/video0 ]] && ok "webcam /dev/video0 present" || note "webcam /dev/video0 missing"
[[ -e /sys/class/bluetooth/hci0 ]] && ok "bluetooth hci0 present" || note "bluetooth hci0 missing"
systemctl is-active --quiet tailscaled-fast && ok "tailscale service active" || note "tailscale-fast inactive"
if [ "$fail" -ne 0 ]; then echo "PREFLIGHT_FAIL"; exit 1; fi
echo "PREFLIGHT_OK"; exit 0
