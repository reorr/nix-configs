# giri — drawbacks & caveats

Notes on the current design: **systemd-homed encrypted home + ephemeral root
(impermanence) + no full-disk LUKS + Secure Boot (Lanzaboote) + niri/Mandara**.

## Must fix in the config

| # | Issue | Effect |
|---|-------|--------|
| 1 | ~~**`/var/lib/sbctl` is not in the persistence list**~~ — **fixed 2027-01-02**: `/var/lib/sbctl` added to impermanence + `persistSpecs` (0700), existing keys copied to `/persist/var/lib/sbctl`, verified after reboot into gen 164 (`keys/db/db.pem` present, Secure Boot enabled / measured UKI+OS). Still back the keys up off-machine. | Ephemeral root used to wipe the Lanzaboote signing keys on reboot → `nixos-rebuild boot` would fail with `Failed to read public key from /var/lib/sbctl/keys/db/db.pem`. |
| 2 | ~~No UKI generation limit~~ — **fixed**: `boot.lanzaboote.configurationLimit = 3` | Without it every system generation in `/nix/var/nix/profiles` gets a UKI + kernel/initrd on the 512 MB ESP (one install with 27 profile gens filled ~160 MB; old gens are recreated by Lanzaboote install). |

## systemd-homed caveats

- **Dynamic UID (e.g. 60093)**: files copied from the old Omarchy install owned
  by uid 1000 show up as "nobody". Bind-mounting `~` into Docker containers
  exposes uid 60093 inside (vs 1000). If the account is ever deleted/recreated
  the UID can change (homed re-chowns inside the image, but container
  bind-mounts / NFS / numeric-id tooling break).
- **Home exists only while logged in**: nothing at boot can touch
  `/home/imo`. Any container bind-mount from `~`, cron job or system service
  reading it fails — and a process still holding files (tmux / systemd user
  unit / container) **prevents the home from locking on logout**
  ("home is busy, not deactivating").
- **Lock screen ≠ re-lock**: the LUKS key stays in RAM while the session lives;
  only a full logout / `homectl deactivate imo` relocks. Suspend keeps the key
  in RAM too (cold-boot/DMA exposure — the same as whole-disk LUKS while
  unlocked).
- **No recovery credential**: lose the password → the image is gone; no LUKS
  recovery key is configured (FIDO2/PKCS#11 can be added with
  `homectl add-pkcs11`; otherwise back up with restic/borg/rsync regularly).
  The home can't be snapshotted with btrfs (`btrfs send/receive` sends the
  whole 24 GB image), so backups are file-level (rsync/restic) from the
  unlocked home.
- **Resize**: growing online (`homectl resize imo 300G`) is fine; **shrinking
  isn't supported online** — and without `--luks-discard` the image file only
  grows. We do pass `--luks-discard=on`.
- **Not declarative**: no `users.users.imo`, so group membership and shell are
  applied by a runtime `homed-user-setup` oneshot (`homectl update imo
  --member-of=… --shell=…`). Changing groups = edit that script / run
  `homectl`, not `users.users`.
- **Home-Manager must stay standalone**, activated by a systemd *user* service
  at login: `nixos-rebuild switch` does **not** refresh user packages until
  re-login (or `systemctl --user restart home-manager`); each login runs the
  activation (~1–2 s).
- **NSS-dependent**: `imo` isn't in `/etc/passwd` (nss-systemd synthesises
  it). Static binaries, old chroot tools and some container tooling won't see
  the user. SSH unlock works (PAM `pam_systemd_home` — verified).
- **First boot is manual-ish**: `systemd-homed-firstboot` did not prompt in the
  VM (ConditionFirstBoot is suppressed by the persisted machine-id), so the
  runbook requires one `homectl create …` (see `hosts/giri/README.md`).

## No full-disk LUKS

- `/persist` is **plaintext**: Docker volumes/DB data, logs, NetworkManager
  Wi-Fi PSKs, SSH host keys, homed record metadata. Only `~` is confidential.
- `/nix` (public packages) and the ephemeral `/` are plaintext as well.
- **No disk swap** (zram only) → no plaintext memory written to disk; flip
  side: **no hibernation**.
- Physical-attack mitigation: Secure Boot + Lanzaboote gives *integrity*, not
  confidentiality. Set a firmware (BIOS) supervisor password and disable
  USB/network boot. If the laptop is stolen, `/persist` (incl. DBs) is
  readable from a live USB.
- Closing that gap later: `gocryptfs` volume for docker data (awkward —
  passphrase at boot before dockerd), or move DB storage into `~` (breaks when
  logged out), or full-disk LUKS (`cryptsetup resize` works but dual-boot gets
  harder).

## Battery degradation & charging (CF-VZSU1Q, 55.27 Wh design)

Measured 2026-12-31 / 2027-01-01:

- 2026-12-31: `386` cycles, `53.71 Wh` full → **97.2%** health.
- 2027-01-01 after a deep discharge: `387` cycles, `51.35 Wh` full → **92.9%** health.
- 2027-01-01 full calibration cycle (99→8% discharge, then 8→100% + 10 min top-off):
  `388` cycles, `52.36 Wh` full → **94.7%** health; `energy_full` unchanged by
  calibration. Discharge took 2 h 45 m (~15 W CPU load), charge 2 h 42 m.
- Sudden gauge jumps persisted: discharge `19% → 9%` in ~20 s (`5.08 Wh`), charge
  `90% → 100%` (`5.15 Wh`) — symmetric 10% steps, impossible at the recorded
  power (~15 W / ~3 W); fuel-gauge/EC reporting quirk, not real energy loss.
- Earlier gauge jump: UPower logged `21%` at 09:12:02 → `9%` at 09:13:13
  (12% in 71 s) while recording 6–7 W (~0.3 Wh, ~0.6%). That would need
  ~300 W; it was a fuel-gauge recalibration/voltage sag, not real consumption.
  `energy_full` also dropped 54.05 → 51.35 Wh then.
- Charging: ~54 W at low SoC, tapering to **~3.8 W at 91%**; 80→100% is slow
  CV/absorption phase. TLP reports generic Panasonic battery care with **no
  charge thresholds available**.
- Awake greeter idle: fixed from ~9 W to **~2.3–3.4 W** by removing Airlock's
  infinite pulsing opacity animation + Lava Lamp full-screen blur redraw.
- Awake power measurements 2027-01-02 (BAT1 energy delta, smartplug off,
  TLP battery profile; 0.01 Wh gauge quantisation makes 5-min tests ±0.12 W):
  - niri + Mandara desktop idle (temporary manual session, 1% brightness,
    PSR2 DEEP_SLEEP): **2.16 W** over 5 min (RAPL package 0.40 W).
  - Same with screen off (`niri msg output eDP-1 off`): **1.40 W** over
    3 min, so the panel/backlight costs ~0.75–0.9 W even at 1% + PSR2.
  - Same with Mandara stopped: **1.92 W** over 5 min, RAPL 0.36 W → Mandara
    idle costs ~0.1–0.2 W (polkit warning every 30 s was a temp-session
    artifact; resource/LED/clock services account for ~13 wakeups/s).
  - KFENCE boot param `kfence.sample_interval=0` (gen 164) removed
    `toggle_allocation_gate` ~9.6 wakeups/s + all-CPU static-key IPIs:
    greeter powertop wakeups dropped 199–232 -> **131/s**, tick_nohz handler
    90–119 -> **49/s**. Greeter battery idle after reboot: **2.28 W** over
    5 min (RAPL 0.43 W) — still above the 2 W target; the remaining gap is
    panel (~0.8 W) + platform (~1.0 W) + shell/CPU (~0.4 W).
  - 1-core `gcc -O2` compile loop: **6.40 W** over 3 min (RAPL 3.53 W).
  - 1080p30 H.264 playback (`mpv --hwdec=vaapi`, 1920x1080, EGL dmabuf
    interop; synthetic 56 MB file): **5.70 W** over 2 min (RAPL 2.18 W).
  - Unbinding unused active PCI devices (`sdhci-pci` card reader, `intel-spi`,
    `intel_vsec`, `intel_ish_ipc`) put each into D3/suspended; 5-min battery
    tests could not resolve any total-power change beyond gauge noise, so
    this was not committed (restored by reboot).
- S2idle sleep drain: **fixed 2027-01-02**. Three blockers all had to be
  removed to enter S0ix:
  1. **Intel AMT/CSME manageability enabled in firmware.** Disabled via
     BIOS/MEBx (`Intel AMT Configuration` → Manageability Feature Selection →
     Disabled). AMT KVM/WS-Man is now unavailable; re-enabling it makes
     `SLP_S0=0` again. Remote recovery is WiFi/Tailscale SSH + physical access.
  2. **I219-LM WoL cleared at boot.** S0ix needs magic-packet WoL with no
     Ethernet link (`ethtool -s enp0s31f6 wol g`, `power/wakeup=enabled`); TLP
     defaults to `WOL_DISABLE=Y` and cleared it. Config sets `WOL_DISABLE="N"`.
     The Ethernet cable must stay physically unplugged during suspend (a
     plugged link also blocks S0ix, same as CF-SV1 bug 2192979).
  3. **Giri-only `OEM_Rtd3` NVMe ACPI storage-D3 path.** Kernel parameter
     `nvme.noacpi=1` makes NVMe use simple suspend; without it, AMT off + WoL g
     still gives `SLP_S0=0`.
  Validated on a clean boot: `SLP_S0`/`last_hw_sleep` 10.8–14.2 s per 15 s
  probe (4/4 AC, 1/1 battery), PC10 increased during suspend. 20-minute
  battery suspend drain (2027-01-02 06:37–06:57): 1195.03 s of 1202 s
  (`SLP_S0` = `last_hw_sleep` = 1195.03 s = 99.4%), PC10 +1195.77 s, battery
  50.80 → 50.75 Wh = 0.050 Wh = **0.15 W average**, capacity unchanged at 97%.
  2-hour battery suspend with smartplug off (07:04:56–09:04:58): wall 7202 s,
  `SLP_S0` 7187.46 s = **99.80%**, PC10 +7195.89 s, battery 50.64 → 50.28 Wh
  = 0.36 Wh = **0.18 W average**, capacity 97 → 96% (0.69% of full).
  (`last_hw_sleep` sysfs truncates the 7,187,461,762 µs counter to 32 bits:
  2,892,494,466 = 7,187,461,762 − 2^32.) Extrapolated 8 h ≈ 1.44 Wh (~2.75%
  on 52.36 Wh → ~97.3% retention); full 8 h overnight test not run. The old
  ~2.3 W failure state was 36% / 19.5 Wh over 8h19m.
- **Sleep preflight fix (2027-01-02, commit `f72f84c`):** touchpad wakeup
  (`i2c-SYNA0103:00`) was `enabled` again after reboot — the early
  `systemd-tmpfiles` write loses the race with i2c-hid device creation.
  Added a udev `add|change` rule forcing `power/wakeup=disabled`; verified
  after reboot (`touchpad=disabled`, `serio0=disabled`, WiFi wakeup disabled,
  Ethernet `wakeup=enabled`/`Wake-on: g` with carrier 0). Before a 4 h suspend
  also stop `systemd-tmpfiles-clean.timer` and `logrotate.timer` (next
  occurrences fall inside the window), restore AC after wake.
- **15-minute battery suspend re-validation (gen 164, 2027-01-02, smartplug
  off):** wall 902 s, `SLP_S0` 895.119 s = **99.24%**, PC10 +895.713 s,
  battery 49.28 → 49.22 Wh = 0.06 Wh = **0.239 W average** (15-min gauge
  quantisation ±0.04 W), capacity stayed 94%, plug restored ON and charging.
  This confirms KFENCE-off + persisted-sbctl generation did not regress S0ix.
  Projection: at the existing 2-hour 0.18 W rate, 7 days = 30.2 Wh = 57.8%
  of 52.36 Wh → **~42% retained**; at the conservative 15-min 0.24 W rate,
  7 days = 40.3 Wh = 77.0% → ~23% retained (allowed average is 0.249 W for
  ≥20% retained). 15-min quantisation is coarse and BMS/self-discharge margin
  (~2–3%/week) is not included; the 2-hour result has the large margin and a
  full 7-day soak is still the only definitive check.
- **1-hour battery S0ix validation (2027-01-02 19:11:00–20:11:02, latest
  config after rebuild + 3 reboots):** 30 s preflight probe was SLP_S0
  26.035 s / 32 s (working after PCI-reset reboot fix, see below). 1-hour
  test: wall 3602 s, battery 50.24 → 50.05 Wh = **0.19 Wh = 0.190 W average**,
  capacity stayed 96%, `SLP_S0` delta **3593.954 s (99.78% of wall)**, PC10
  +3596.106 s, `rtcwake_rc=0`; smartplug ON after wake, AC=1 charging,
  timers restored, touchpad wake disabled. 7-day projection at 0.19 W:
  31.9 Wh = 61.0% of 52.36 Wh → **~39% retained** (allowed average is
  0.249 W for ≥20% retained; 24% margin).
- **4-hour attempt (14:04:54–18:04:57) was invalid, do not use as sleep
  evidence:** suspend/resume held 4 h, but the `systemd-run` job lacked
  `PATH` (cat/awk/date failed), so pre/post, SLP_S0/PC10 were not captured
  and auto AC-restore failed. Battery went ~48.62 → 46.75 Wh (~0.48 W) and
  post-wake `SLP_S0` read 0: S0ix had not asserted. Several ACPI reboots
  kept `SLP_S0=0`; a `/sys/kernel/reboot/type=pci` reboot restored S0ix
  (`SLP_S0` 25.9–26.0 s in 30 s probes). The 1-hour script now uses
  `/run/current-system/sw/bin/bash` with exported PATH and remote HA
  AC-restore; a clean 4 h rerun is still needed if required.
- **Workday extrapolation (8 h unplugged not run in this session):**
  measured awake rates are 2.16–2.28 W idle, 5.70 W 1080p30 VAAPI video,
  6.40 W 1-core compile. A mixed 8 h day averaging ≤5 W uses ≤40 Wh = 76.4%
  of 52.36 Wh, leaving ≥~20% from 96–100% start; typical office/programming
  is estimated 3–5 W from these measurements but was not measured as an 8 h
  real workday. The ≤2 W idle goal was missed by ~0.2–0.3 W (panel ~0.75–0.9 W
  even at 1% + PSR2; platform ~1.0 W; shell/CPU ~0.4 W).
- **Multi-task YouTube 1080p brightness test (2027-01-02, battery, 10 min
  each):** actual YouTube `dQw4w9WgXcQ` via mpv/yt-dlp (format 137 = 1920x1080
  H.264 25 fps) + format 140 AAC audio over PipeWire, VAAPI decode, looping,
  plus a 1-core `gcc -O2` compile loop as the other task:
  - 5% backlight (raw 480/9600): **10.26 W average** (1.71 Wh / 600 s,
    RAPL package 5.42–5.92 W across repeat).
  - 10% backlight (raw 960/9600): **10.32 W average** (1.72 Wh / 600 s,
    RAPL 5.92 W).
  Difference 0.06 W is within gauge quantisation (0.01 Wh/600 s = 0.06 W):
  at this ~10 W workload the 5%-vs-10% backlight step is negligible. A 5%-10%
  backlight alone is worth at most ~0.1–0.2 W based on the earlier screen-off
  delta (~0.75–0.9 W total panel at 1%); runtime at this workload is ~4 h on
  the usable 90→20% portion. First 5% run was discarded because the mpv
  timeout expired ~20 s before the measurement ended; clean rerun kept mpv
  alive at the end (verified).
  The above 5/10% runs were on TLP battery profile (`powersave` governor,
  EPP `balance_power`, turbo allowed) — **not** the desktop power-saver
  profile (PowerProfiles `ActiveProfile` was still `performance`).
- **Power-saver profile tuning (2027-01-02):** `power-saver` now means
  `CPU_BOOST_ON_SAV=0` (no turbo), `CPU_MAX_PERF_ON_SAV=60`,
  `CPU_ENERGY_PERF_POLICY_ON_SAV=power`, and `TLP_PROFILE_BAT="SAV"` so
  unplugging selects power-saver automatically. Verified after reboot: on
  battery TLP profile **power-saver/SAV**, PowerProfiles **power-saver**,
  `no_turbo=1`, `max_perf_pct=60`, EPP `power`; replug restores
  performance/AC. Same 10%-brightness YouTube 1080p + 1-core compile test
  (300 s): **8.52 W** (RAPL 4.27 W, -1.8 W / -17% vs 10.32 W); max-perf 45%
  gave 8.49 W (same plateau) and GPU max-freq cap 600 MHz gave 8.55 W (no
  further gain — decode already runs at 400 MHz). Still slightly above the
  ≤8 W heavy target for this synthetic CPU-saturated combo; VAAPI playback
  stayed alive. Config commit `ec94518`.
- **Chrome + real YouTube 1080p/4K with VAAPI (2027-01-02):** earlier mpv
  runs were missing the Intel iHD VAAPI driver (`vaInitialize failed: unknown
  libva error`); added `intel-media-driver` to `hardware.graphics.extraPackages`
  and `LIBVA_DRIVERS_PATH=/run/opengl-driver/lib/dri`. Chrome 159 launched on
  Wayland with `--password-store=basic` (without it network requests hang on
  Secret Service), `--enable-features=VaapiVideoDecoder,VaapiVideoDecodeLinuxGL`
  and iHD loaded in the GPU process. Actual YouTube `dQw4w9WgXcQ` played in
  Chrome (quality forced via `movie_player.setPlaybackQualityRange`, video
  `loop=true`), 10% brightness, battery power-saver (TLP `power-saver/SAV`,
  `no_turbo=1`, `max_perf_pct=60`, EPP `power`), 300 s each:
  - 1080p (`w=1920,h=1080`): **5.28 W** average (0.44 Wh/300 s, RAPL 1.94 W),
    0 dropped frames.
  - 4K (`w=3840,h=2160`): **5.76 W** average (0.48 Wh/300 s, RAPL 2.14 W),
    0 dropped frames.
  So Chrome 4K hardware-decoded playback is well under the ≤8 W media target;
  the earlier 10.3 W / 8.5 W numbers were software decode + a CPU-saturated
  compile loop.
- **Server/AC mode verified:** `/etc/systemd/logind.conf` has
  `HandleLidSwitch=suspend` + `HandleLidSwitchExternalPower=ignore` (AC stays
  awake with lid closed; config verified, physical lid not actuated).
  Tailscale SSH from another machine to `100.102.254.15` works; LAN
  `192.168.10.133` works; Docker 29.10.2/btrfs `hello-world` works; a
  background job survived client disconnect; 4 parallel `gcc` loops for 25 s
  kept max thermal zone at 47–48 °C, CPU 2.3 GHz performance, 0 failed units.
  Ethernet cable remains **unplugged** (`enp0s31f6` carrier 0, `Link detected:
  no`, Wake-on `g`, wakeup enabled) — required for S0ix; server reachability
  is WiFi/Tailscale. AC smartplug left ON, battery charging at 95%.
- **Boot timing gen 164 (5 boots, 2027-01-02):** totals 17.274 / 16.942 /
  16.987 / 17.052 / 17.117 s → **median 17.052 s**; median phases: firmware
  **12.317 s** (12.218–12.349), loader 1.146 s, kernel 1.109 s, initrd
  1.358 s, userspace 1.183 s, graphical target reached **932 ms** in
  userspace; software-only median **4.769 s**. Cold boot <5 s is not
  physically available without firmware changes: POST/loader/kernel alone
  are ~14.6 s. 0 failed units on all 5 boots; generation 164 selected on all.
  `kexec -l` of the current bzImage+initrd succeeds (`kexec_loaded=1`) and
  unloads cleanly (`kexec -u`), but was not executed/defaulted: it bypasses
  Lanzaboote Secure Boot + measured UKI/TPM chain, so cold firmware floor
  stays 12.3 s. An 8 s AC RTC suspend/resume took 9.999 s wall (~2.0 s
  overhead incl. rtcwake setup; AC probe S0ix residency only 3.38 s), while
  the battery 15-min suspend hit 99.24% S0ix; AC is server-stay-awake mode.

## Impermanence caveats

- **Anything not in the persistence list is silently lost on reboot** — the
  classic footgun (#1 above is exactly that). Whenever a new service is added,
  check where it keeps state.
- `root-blank` is a fixed snapshot taken right after install — changes to the
  ephemeral parts of `/` never stick; re-snapshot to move the baseline.
- Debugging "why did this not persist?" is a recurring pastime; `/var/log`
  **is** persisted so the journal survives reboots ✓.
- Persisted `/etc/machine-id` suppresses `ConditionFirstBoot` → suppresses the
  homed first-boot wizard.
- Generations: `nixos-rebuild boot` + reboot; the generation list lives on the
  ESP (see #2).

## Misc / polish

- ~~`video=Virtual-1:2160x1440@60` in `kernelParams`~~ — **fixed**: removed VM
  artifact; `console=tty0` stays.
- Docker on the **btrfs storage driver** (required — `overlay2` doesn't work on
  btrfs): fine for compose/buildx, but it's the least-exercised graph driver
  upstream; `docker system prune` space accounting can be surprising.
- Lanzaboote assumes the Omarchy sbctl keys survive: **back up
  `/var/lib/sbctl` before wiping** and temporarily disable Secure Boot (do
  **not** clear the keys) for the installer ISO.
- On the real install: `nixos-install` needs the keys at `/mnt/var/lib/sbctl`,
  and `root-blank` must be snapshotted afterwards.
