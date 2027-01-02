#!/run/current-system/sw/bin/bash
export PATH=/run/wrappers/bin:/etc/profiles/per-user/imo/bin:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin
# Temporary niri+Mandara desktop session for awake power tests. Run as imo.
source "$(dirname "$0")/common.sh"
cmd=${1:?start|stop|brightness|screen|status}
case "$cmd" in
  start)
    sudo systemctl stop greetd >/dev/null 2>&1 || true
    sleep 2
    if ! id -nG imo | grep -qw seat; then sudo gpasswd -a imo seat >/dev/null; fi
    if ! pgrep -x niri >/dev/null; then
      nohup setsid sg seat -c "env XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus XDG_SESSION_TYPE=wayland XDG_CURRENT_DESKTOP=niri /run/current-system/sw/bin/niri --session" >/tmp/giri-power-niri.log 2>&1 </dev/null &
    fi
    for i in $(seq 1 60); do
      sock=$(ls /run/user/1000/niri.wayland-*.sock 2>/dev/null | head -1)
      [ -n "$sock" ] && NIRI_SOCKET="$sock" /run/current-system/sw/bin/niri msg outputs >/dev/null 2>&1 && break
      sleep 0.25
    done
    systemctl --user start mandara mandara-wallpaper pipewire pipewire-pulse wireplumber >/dev/null 2>&1 || true
    sleep 2
    sock=$(ls /run/user/1000/niri.wayland-*.sock 2>/dev/null | head -1)
    echo "session_started socket=${sock:-missing}"
    [ -n "$sock" ] || exit 1
    ;;
  stop)
    /run/current-system/sw/bin/pkill -f '/tmp/giri-power-chrome' 2>/dev/null || true
    /run/current-system/sw/bin/pkill -x mpv 2>/dev/null || true
    [ -f /tmp/giri-power-compile.pid ] && kill -TERM -"$(cat /tmp/giri-power-compile.pid)" 2>/dev/null || true
    rm -f /tmp/giri-power-compile.pid
    systemctl --user stop mandara mandara-wallpaper pipewire pipewire-pulse wireplumber >/dev/null 2>&1 || true
    /run/current-system/sw/bin/pkill -x niri 2>/dev/null || true
    sleep 2
    sudo systemctl start greetd >/dev/null 2>&1 || true
    printf '96\n' | sudo tee /sys/class/backlight/intel_backlight/brightness >/dev/null
    if id -nG imo | grep -qw seat; then sudo gpasswd -d imo seat >/dev/null 2>&1 || true; fi
    echo "session_stopped greeter=$(systemctl is-active greetd)"
    ;;
  brightness)
    pct=${2:?percent}; raw=$(( pct * 96 ))
    [ "$raw" -lt 1 ] && raw=1
    printf '%s\n' "$raw" | sudo tee /sys/class/backlight/intel_backlight/brightness >/dev/null
    echo "brightness=$raw/9600"
    ;;
  screen)
    action=${2:?on|off}; sock=$(ls /run/user/1000/niri.wayland-*.sock 2>/dev/null | head -1)
    NIRI_SOCKET="$sock" /run/current-system/sw/bin/niri msg output eDP-1 "$action" >/dev/null
    echo "screen=$action"
    ;;
  status)
    sock=$(ls /run/user/1000/niri.wayland-*.sock 2>/dev/null | head -1)
    echo "niri=$(pgrep -x niri >/dev/null && echo yes || echo no) socket=${sock:-missing} greetd=$(systemctl is-active greetd)"
    ;;
  *) echo "unknown session command $cmd" >&2; exit 2;;
esac
