# giri-power — repeatable power/sleep tests for giri

Run from the control host (Mac) checkout of this repo. Drives giri over SSH and
the smartplug through Home Assistant. Remote scripts live in the giri repo
checkout (`/home/imo/Projects/reorr/nix-configs/tools/giri-power/remote`).

## Requirements
- SSH key login `imo@192.168.10.133` (passwordless sudo on giri).
- Home Assistant token: env `HA_TOKEN` or parses `~/.config/opencode/opencode.json`
  (never printed/committed; copied to giri only as `/tmp/giri-power-ha-token`
  0600 for the active test and removed after).
- Giri system packages: `ethtool`, `iw`, `python3` (added in `hosts/giri/default.nix`).
- Ethernet cable physically unplugged; smartplug must be ON / AC connected
  before starting a test.
- `GIRI_HOST`, `GIRI_REPO`, `HA_URL` env overrides supported.

## Usage
```bash
tools/giri-power/giri-power preflight
tools/giri-power/giri-power probe                         # 30 s battery S0ix probe
tools/giri-power/giri-power sleep --duration 1h           # auto probe + sleep test
tools/giri-power/giri-power sleep --duration 4h
tools/giri-power/giri-power sleep --duration 1h --no-probe
tools/giri-power/giri-power idle --duration 5m --brightness 1
tools/giri-power/giri-power idle --duration 3m --brightness 5 --screen-off
tools/giri-power/giri-power compile --duration 5m
tools/giri-power/giri-power media --duration 5m --brightness 10 --quality 1080p
tools/giri-power/giri-power media --duration 5m --brightness 10 --quality 4k --compile
tools/giri-power/giri-power reset-s0ix                    # PCI-reset reboot if SLP_S0 stuck at 0
tools/giri-power/giri-power cleanup
tools/giri-power/giri-power report
tools/giri-power/nightly                           # full overnight suite (4h sleep + awake + server soak)
```
Results are JSON in `power-results/<timestamp>-<label>.json` (gitignored).
Each exits non-zero when a regression check fails.

## Tests / thresholds
- **sleep**: stops due system timers (recorded and restored), copies HA token,
  cuts AC, runs `rtcwake` via a transient systemd unit with absolute bash and
  exported PATH, records battery energy / capacity / SLP_S0 / PC10, restores AC
  via HA after wake (worker) plus local safety watchdog, restores timers.
  - `sleep --duration >= 5m`: auto 30 s probe first (aborts if SLP_S0 not
    working, suggests `reset-s0ix`). Probe pass: SLP_S0 > 0 and >= 50% of wall.
  - Main pass: SLP_S0 ratio >= 98% (>= 15 min), average <= 0.249 W, AC restored,
    capacity >= 20%. 7-day retained % printed from 52.36 Wh reference.
- **idle**: temp niri + Mandara + PipeWire, sets backlight raw (96*percent),
  measures battery + RAPL package power; warns above 2 W, fails above 3 W.
  Restores greeter, brightness, seat group, timers.
- **compile**: 1-core gcc loop; fails above 8 W.
- **media**: Chrome 159 Wayland with `--password-store=basic`, iHD VAAPI, CDP
  helper forces YouTube quality (`1080p` or `4k`) and loops; measures battery +
  RAPL; fails above 8 W, wrong video width, or dropped frames > 0.
  `--compile` adds the 1-core compile task. `--source auto|youtube|local`
  (default `auto`): if YouTube returns a bot/CAPTCHA page, automatically falls
  back to a cached local 1080p/4K test video in
  `~/.local/share/giri-power/media/` (generated once with ffmpeg). Use
  `--source local` for deterministic offline runs.
- **reset-s0ix**: sets `/sys/kernel/reboot/type=pci` and reboots; use when
  probes show SLP_S0=0 after a long suspend (known stuck-state recovery).
- **cleanup**: kills test desktop/Chrome/compile, restores greeter, brightness
  96/9600, timers, AC ON, removes tokens/temp files.

## Baselines observed 2027-01-02 (latest config, power-saver on battery)
- sleep: 1 h = 0.190 W, SLP_S0 99.78%, PC10 +3596.1 s; 2 h = 0.18 W, 99.80%;
  15 min = 0.239 W, 99.24%; 30 s probe SLP_S0 ~26 s / 32 s.
- idle (10%? raw set): desktop 1% = 2.16 W, greeter = 2.28 W, screen-off = 1.40 W,
  Mandara stopped = 1.92 W.
- Chrome media at 10% brightness, power-saver: 1080p = 5.28 W, 4K = 5.76 W.
- compile 1-core = 6.40 W; compiled + Chrome/mpv power-saver combined ~8.5 W.
- power-saver on battery: TLP `SAV`, `no_turbo=1`, `max_perf_pct=60`, EPP
  `power`; 1080p VAAPI needs `intel-media-driver` + `LIBVA_DRIVERS_PATH`.

## Known pitfalls
- Remote worker must run with `/run/current-system/sw/bin/bash` and exported
  PATH; `systemd-run` minimal PATH breaks cat/awk/date/curl.
- Chrome network requests hang without `--password-store=basic`; VAAPI needs
  iHD (`/run/opengl-driver/lib/dri/iHD_drv_video.so`), not mesa fallback.
- Touchpad wakeup needs udev rule (tmpfiles races i2c-hid); preflight fails if
  enabled.
- S0ix on battery needs `nvme.noacpi=1`, TLP `WOL_DISABLE=N` + `Wake-on: g` +
  wakeup enabled + unplugged Ethernet, disabled touchpad/serio0/WiFi wakeups.
- If probes show SLP_S0=0 after a long suspend, ACPI reboots may not clear it;
  `reset-s0ix` does a PCI-reset reboot.
- Never leave smartplug OFF or greeter disabled; all tests restore AC ON and
  normal greeter.
