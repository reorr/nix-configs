#!/run/current-system/sw/bin/bash
export PATH=/run/wrappers/bin:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin
# Chrome YouTube workload via CDP. Run as imo. Args: start|stop|verify QUALITY
source "$(dirname "$0")/common.sh"
cmd=${1:?start|stop|verify}; quality=${2:-hd1080}
case "$quality" in 1080p|hd1080) quality=hd1080; want_w=1920;; 2160p|4k|hd2160) quality=hd2160; want_w=3840;; *) echo "quality must be 1080p or 2160p" >&2; exit 2;; esac
cdp() { "$PYTHON" "$(dirname "$0")/cdp.py" "$1"; }
case "$cmd" in
  start)
    /run/current-system/sw/bin/pkill -f '/tmp/giri-power-chrome' 2>/dev/null || true
    rm -rf /tmp/giri-power-chrome
    nohup setsid env XDG_RUNTIME_DIR=/run/user/1000 WAYLAND_DISPLAY=wayland-1 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
      /run/current-system/sw/bin/google-chrome \
      --user-data-dir=/tmp/giri-power-chrome --password-store=basic --ozone-platform=wayland \
      --enable-features=VaapiVideoDecoder,VaapiVideoDecodeLinuxGL,VaapiVideoDecoderUseEGL \
      --disable-features=UseChromeOSDirectVideoDecoder,Vulkan --use-gl=angle --use-angle=gl \
      --autoplay-policy=no-user-gesture-required --no-first-run --no-default-browser-check \
      --disable-session-crashed-bubble --remote-debugging-port=9222 "--remote-allow-origins=*" \
      --start-maximized "https://www.youtube.com/watch?v=dQw4w9WgXcQ" \
      >/tmp/giri-power-chrome.log 2>&1 </dev/null &
    for i in $(seq 1 60); do curl -s -m 3 http://127.0.0.1:9222/json/list >/dev/null 2>&1 && break; sleep 0.5; done
    js="(()=>{const p=document.getElementById('movie_player');const v=document.querySelector('video');if(!p||!v)return {ready:false};v.loop=true;p.setPlaybackQualityRange('$quality','$quality');p.setPlaybackQuality('$quality');v.currentTime=0;return {ready:true,q:p.getPlaybackQuality(),w:v.videoWidth,h:v.videoHeight,paused:v.paused};})()"
    for i in $(seq 1 40); do
      out=$(cdp "$js" 2>/dev/null || true)
      echo "$out" | grep -q '"w":[0-9]' && echo "$out" | grep -q "\"w\": $want_w" && break
      sleep 1
    done
    check=$(cdp '(()=>{const p=document.getElementById("movie_player");const v=document.querySelector("video");const q=v&&v.getVideoPlaybackQuality?v.getVideoPlaybackQuality():{};return {q:p?p.getPlaybackQuality():null,w:v?v.videoWidth:0,h:v?v.videoHeight:0,paused:v?v.paused:null,dropped:q.droppedVideoFrames||0,total:q.totalVideoFrames||0};})()' 2>/dev/null || echo '{}')
    echo "chrome_check $check"
    echo "$check" | grep -q "\"w\": $want_w" || { echo "chrome quality check failed (wanted $want_w)" >&2; exit 1; }
    ;;
  verify)
    check=$(cdp '(()=>{const p=document.getElementById("movie_player");const v=document.querySelector("video");const q=v&&v.getVideoPlaybackQuality?v.getVideoPlaybackQuality():{};return {q:p?p.getPlaybackQuality():null,w:v?v.videoWidth:0,h:v?v.videoHeight:0,paused:v?v.paused:null,dropped:q.droppedVideoFrames||0,total:q.totalVideoFrames||0};})()' 2>/dev/null || echo '{}')
    echo "chrome_check $check"
    echo "$check" | grep -q "\"w\": $want_w" || exit 1
    echo "$check" | grep -q '"paused":false' || exit 1
    ;;
  stop)
    /run/current-system/sw/bin/pkill -f '/tmp/giri-power-chrome' 2>/dev/null || true
    /run/current-system/sw/bin/pkill -f 'remote-debugging-port=9222' 2>/dev/null || true
    sleep 1
    echo "chrome_stopped"
    ;;
esac
