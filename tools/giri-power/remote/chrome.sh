#!/run/current-system/sw/bin/bash
export PATH=/run/wrappers/bin:/etc/profiles/per-user/imo/bin:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin
# Chrome media workload via CDP. Run as imo. Args: start|stop|verify QUALITY [source]
source "$(dirname "$0")/common.sh"
cmd=${1:?start|stop|verify}; quality=${2:-1080p}; source_sel=${3:-auto}
case "$quality" in
  1080p|hd1080) quality=hd1080; want_w=1920; qtag=1080p;;
  2160p|4k|hd2160) quality=hd2160; want_w=3840; qtag=4k;;
  *) echo "quality must be 1080p or 4k" >&2; exit 2;;
esac
MEDIA_DIR=/home/imo/.local/share/giri-power/media
cdp() { "$PYTHON" "$(dirname "$0")/cdp.py" "$1"; }
kill_chrome() {
  /run/current-system/sw/bin/pkill -f '/tmp/giri-power-chrome' 2>/dev/null || true
  /run/current-system/sw/bin/pkill -f 'remote-debugging-port=9222' 2>/dev/null || true
  sleep 1
}
prepare_local_media() {
  mkdir -p "$MEDIA_DIR"
  local f="$MEDIA_DIR/giri-media-${qtag}.mp4"
  [ -s "$f" ] && { echo "$f"; return 0; }
  local ff; ff=$(command -v ffmpeg 2>/dev/null || true)
  [ -n "$ff" ] || { echo "ffmpeg not found" >&2; return 1; }
  local size=1920x1080; [ "$qtag" = 4k ] && size=3840x2160
  echo "generating $f ($size)..." >&2
  "$ff" -y -hide_banner -loglevel error -f lavfi -i "testsrc2=size=$size:rate=30" \
    -f lavfi -i "sine=frequency=440:sample_rate=44100" -t 12 \
    -c:v libx264 -preset ultrafast -crf 30 -g 30 -pix_fmt yuv420p \
    -c:a aac -b:a 64k -shortest -movflags +faststart "$f" || return 1
  echo "$f"
}
launch_chrome() { # url
  kill_chrome; rm -rf /tmp/giri-power-chrome
  nohup setsid env XDG_RUNTIME_DIR=/run/user/1000 WAYLAND_DISPLAY=wayland-1 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
    /run/current-system/sw/bin/google-chrome \
    --user-data-dir=/tmp/giri-power-chrome --password-store=basic --ozone-platform=wayland \
    --enable-features=VaapiVideoDecoder,VaapiVideoDecodeLinuxGL,VaapiVideoDecoderUseEGL \
    --disable-features=UseChromeOSDirectVideoDecoder,Vulkan --use-gl=angle --use-angle=gl \
    --autoplay-policy=no-user-gesture-required --no-first-run --no-default-browser-check \
    --disable-session-crashed-bubble --remote-debugging-port=9222 "--remote-allow-origins=*" \
    --start-maximized "$1" >/tmp/giri-power-chrome.log 2>&1 </dev/null &
  for i in $(seq 1 60); do curl -s -m 3 http://127.0.0.1:9222/json/list >/dev/null 2>&1 && break; sleep 0.5; done
}
check_js='(()=>{const p=document.getElementById("movie_player");const v=document.querySelector("video");const q=v&&v.getVideoPlaybackQuality?v.getVideoPlaybackQuality():{};return {q:p&&p.getPlaybackQuality?p.getPlaybackQuality():"local",w:v?v.videoWidth:0,h:v?v.videoHeight:0,paused:v?v.paused:null,dropped:q.droppedVideoFrames||0,total:q.totalVideoFrames||0,url:location.href.slice(0,80)};})()'
wait_video() { # quality youtube|local, tries
  local mode=$1 tries=$2 js out
  for i in $(seq 1 "$tries"); do
    if [ "$mode" = youtube ]; then
      js="(()=>{const p=document.getElementById('movie_player');const v=document.querySelector('video');if(!p||!v)return {ready:false};v.loop=true;p.setPlaybackQualityRange('$quality','$quality');p.setPlaybackQuality('$quality');v.currentTime=0;return {ready:true,w:v.videoWidth,h:v.videoHeight,q:p.getPlaybackQuality()};})()"
    else
      js='(()=>{const v=document.querySelector("video");if(!v)return {ready:false};v.loop=true;v.muted=false;v.play();return {ready:true,w:v.videoWidth,h:v.videoHeight,q:"local"};})()'
    fi
    out=$(cdp "$js" 2>/dev/null || true)
    if echo "$out" | grep -q "\"w\": $want_w" && echo "$out" | grep -q '"paused": false\|"ready": true\|"paused":false'; then echo "$out"; return 0; fi
    # for youtube require player present; detect caption block and bail early
    if echo "$out" | grep -q '"ready": false' || echo "$out" | grep -q '"w": 0'; then :; fi
    sleep 1
  done
  return 1
}
case "$cmd" in
  start)
    mode=$source_sel
    if [ "$mode" = auto ] || [ "$mode" = youtube ]; then
      launch_chrome "https://www.youtube.com/watch?v=dQw4w9WgXcQ"
      # give page up to 15s to load video or bot page
      you_ok=0
      for i in $(seq 1 15); do
        check=$(cdp "$check_js" 2>/dev/null || true)
        echo "$check" | grep -q 'google.com/sorry' && break
        echo "$check" | grep -q "\"w\": $want_w" && { you_ok=1; break; }
        # try forcing quality once player exists
        cdp "(()=>{const p=document.getElementById('movie_player');const v=document.querySelector('video');if(!p||!v)return {ready:false};v.loop=true;p.setPlaybackQualityRange('$quality','$quality');p.setPlaybackQuality('$quality');v.currentTime=0;return {ready:true,w:v.videoWidth,h:v.videoHeight,q:p.getPlaybackQuality()};})()" >/dev/null 2>&1 || true
        sleep 1
      done
      if [ "$you_ok" = 1 ]; then
        echo "chrome_source=youtube"
        echo "chrome_check $check"
        exit 0
      fi
      echo "youtube unavailable/blocked, falling back to local media" >&2
      if [ "$mode" = youtube ]; then echo "youtube source requested but unavailable" >&2; exit 1; fi
    fi
    urlfile=$(prepare_local_media) || exit 1
    launch_chrome "file://$urlfile"
    for i in $(seq 1 40); do
      cdp '(()=>{const v=document.querySelector("video");if(!v)return {ready:false};v.loop=true;v.play();return {ready:true,w:v.videoWidth,h:v.videoHeight,q:"local",paused:v.paused};})()' >/dev/null 2>&1 || true
      sleep 1
      check=$(cdp "$check_js" 2>/dev/null || true)
      echo "$check" | grep -q "\"w\": $want_w" && echo "$check" | grep -q '"paused": false' && break
    done
    echo "chrome_source=local"
    echo "chrome_check $check"
    echo "$check" | grep -q "\"w\": $want_w" || { echo "chrome quality check failed (wanted $want_w)" >&2; exit 1; }
    ;;
  verify)
    check=$(cdp "$check_js" 2>/dev/null || echo '{}')
    echo "chrome_check $check"
    echo "$check" | grep -q "\"w\": $want_w" || exit 1
    echo "$check" | grep -q '"paused": false' || exit 1
    ;;
  stop) kill_chrome; echo "chrome_stopped";;
esac
