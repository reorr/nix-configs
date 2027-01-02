# giri boot-time optimization log

Target: Panasonic CF-FV1, NixOS 27.05, custom 6.18 LTS kernel, Secure Boot +
Lanzaboote, systemd-homed + impermanence, Niri/Mandara/Airlock.

Measurement: `systemd-analyze time` per boot. Firmware phase varies by ~±0.2 s
and dominates total; compare both total and software-only phases
(loader + kernel + initrd + userspace). Every committed generation is booted
and checked for failed units, KVM `/dev/kvm`, Wi-Fi, Bluetooth, SOF audio,
webcam, touchpad, TPM, Tailscale and greeter startup.

## Generations

| Commit | Change | Boots | Total (median) | Firmware | Loader | Kernel | Initrd | Userspace | Graphical |
|---|---|---|---:|---:|---:|---:|---:|---:|---:|
| pre-opt baseline | before `65a250b` | 1 | 20.487 s | 10.844 s | 1.454 s | 1.004 s | 2.929 s | 4.255 s | 4.068 s |
| `fa17988` | prior boot stack, stock 6.18 LTS | 2 (median) | 18.427 s | 10.9 s | 1.32 s | 1.005 s | 2.291 s | 2.974 s | 2.499 s |
| `ac5b31a` | custom 6.18 LTS trimmed config | 3 median | 18.090 s | 10.85 s | 1.320 s | 0.911 s | 2.337 s | 2.644 s | 2.108 s |
| `8d9dc8d` | custom LTS + KVM/KVM_INTEL modules | 3 median | 18.051 s | 10.87 s | 1.320 s | 0.977 s | 2.365 s | 2.646 s | 2.163 s |
| `abb388d` | /home in initrd, early fast-user-sessions + nscd, wpa race fix, plymouth-read-write off sysinit, resolvconf no nscd restart | 1 | 18.000 s | 10.989 s | 1.316 s | 0.980 s | 2.267 s | 2.446 s | 2.023 s |
| initrd trim | 15-frame 720p Plymouth theme, TGL-only i915 firmware, decompressed initrd modules, subset systemd /bin, trimmed TPM2 initrd libs, zstd -19 | 3 median | 17.513 s | 10.888 s | 1.068 s | 0.935 s | 2.067 s | 2.527 s | 1.928 s |
| `4fad99e`-next kernel | CF-FV1-only 6.18 LTS config (298 kept module symbols, Btrfs/NVMe/TUN built in, ZSTD modules, no Rust/module BTF, BTF on for systemd BPF LSM) | 3 median | 17.393 s | 10.914 s | 1.068 s | 1.116 s | 1.939 s | 2.362 s | 1.877 s |
| zram + wrappers | zram swap via OnStartupSec timer (off sysinit), suid-sgid wrappers off sysinit and before greetd | 3 median | 17.156 s | 10.898 s | 1.068 s | 1.045 s | 1.892 s | 2.156 s | 1.574 s |
| defer background | logrotate-checkconf off multi-user; NM, Tailscale, TLP-pd, rex, HM, logrotate-checkconf timers OnStartupSec=3s | 3 median | 16.281 s | 10.938 s | 1.070 s | 1.043 s | 1.815 s | 1.439 s | 1.327 s |
| persist-init C helper | single static C helper replaces ~130 bash/coreutils process spawns for impermanence dirs in initrd activation | 3 median | 16.162 s | 10.921 s | 1.069 s | 1.036 s | 1.704 s | 1.417 s | 1.359 s |
| plymouth early handoff | plymouth-quit/quit-wait drop default After=basic.target and start right after fast-user-sessions, so greetd is no longer gated on dbus-broker | 3 median | 16.089 s | 10.924 s | 1.072 s | 1.042 s | 1.620 s | 1.357 s | 1.239 s |
| seatd + deferred docker/NM-dispatcher | seatd off basic.target; docker.socket and NetworkManager-dispatcher moved to 3s timers (NM itself already 3s) | 3 median | 16.052 s | 10.930 s | 1.073 s | 1.044 s | 1.657 s | 1.303 s | 1.188 s |
| init mount wrapper | LD_PRELOAD shim skips PID1 cold pstore/efivarfs mounts in initrd+userspace; 2s timer mounts them after boot | 3 median | 15.693 s | 11.006 s | 1.073 s | 1.041 s | 1.463 s | 1.100 s | 0.958 s |

## Notes

- `fa17988` total median from the two stock-kernel boots after prior initrd /
  userspace / network optimizations; software-only phases dropped from 9.642 s
  to 7.275 s (24.5%).
- `abb388d` software-only phases: 7.009 s (vs 9.642 s baseline, −27.3%).
- initrd-trim software-only phases: 6.597 s (vs 9.642 s baseline, −31.6%).
  Three boots: 17.228 s / 17.513 s / 17.697 s. Initrd 29.4 MB -> 27 MB.
  Verified: Secure Boot/measured UKI, early TPM SRK setup, no failed units,
  no Plymouth crash, /dev/kvm, /home in initrd, Wi-Fi, Bluetooth, webcam,
  SOF audio card, Tailscale, Docker, greeter/cage/quickshell running.
- CF-FV1 kernel trim: 3 boots 17.393 s / 17.373 s / 17.595 s (median 17.393 s).
  Software-only median 6.485 s vs 6.597 s previous. Config 9679 -> ~3091
  enabled symbols, 290 -> 460 modules (after common-config defaults), bzImage
  13.8 -> 15.4 MB (BTF included), initrd 27 -> 25 MB before BTF rebuild.
  Note: an intermediate no-BTF build booted ~17.05 s but failed
  `bpf-restrict-fs: Failed to load BPF object`; BTF was restored (vmlinux BTF,
  module BTF off) so systemd's BPF LSM attaches (`LSM BPF program attached`).
  Verified: Secure Boot/measured UKI, early TPM SRK, no failed units, no
  Plymouth crash, `/dev/kvm` + kvm/kvm_intel, NVMe root + `/home`, e1000e,
  iwlwifi + Wi-Fi, Bluetooth intel firmware, SOF audio card, webcam, touchpad/
  i2c-hid, ISH/HID sensors, SDHCI, Thunderbolt, TYPEC/UCSI, TLP, Tailscale,
  Docker, greeter/cage/quickshell; fingerprint device still reports
  unsupported firmware as before.
- zram + wrappers: 3 boots 17.156 s / 17.047 s / 17.199 s (median 17.156 s).
  Graphical target 1.877 -> 1.574 s; userspace 2.362 -> 2.156 s.
  zram (7.6 GB zstd swap priority 5) activated by timer after startup and
  verified with `swapon`/`zramctl`; wrappers created before greetd;
  no failed units; BTF/BPF LSM attached; KVM verified.
- defer background: 3 boots 16.281 s / 16.323 s / 16.235 s (median 16.281 s).
  Software-only median 5.367 s (vs 9.642 s pre-opt baseline, −44.3%).
  Graphical target 1.327 s; userspace finish 1.439 s. `Startup finished` now
  ends at the graphical/login path; NetworkManager, Tailscale, TLP-pd,
  logrotate-checkconf, rex and HM timers were moved from OnBootSec=0 to
  OnStartupSec=3s (they still run ~3s after the systemd manager starts).
  Verified after timers fired: wired + Wi-Fi connected, Tailscale connected,
  TLP-pd/logrotate-checkconf/zram/greetd active, no failed units, KVM, BPF LSM.
- persist-init C helper: 3 boots 16.162 s / 16.060 s / 16.267 s (median 16.162 s).
  Software-only median 5.226 s (vs 9.642 s pre-opt baseline, −45.8%).
  Initrd activation 463 ms -> ~275 ms (C helper vs 26 bash + helper spawns).
  Verified persistence dirs/ownership/modes on /persist and `/` (incl. greeter
  0755, wallpapers 1777, /root/.cache/nix), machine-id + SSH key persistence,
  no failed units, KVM, networks, greeter.
- plymouth early handoff: 3 boots 16.090 s / 15.336 s / 16.089 s (median 16.089 s).
  Software-only median 5.091 s (vs 9.642 s baseline, −47.2%; previous 5.226 s).
  Graphical target 1.359 -> 1.239 s; userspace finish 1.417 -> 1.357 s.
  plymouth-quit/quit-wait were still waiting basic.target (~dbus-broker); with
  DefaultDependencies=false and explicit sysinit/system.slice/local-fs/
  plymouth-start/fast-user-sessions ordering they finish ~3.62-3.84 s, before
  basic.target. Verified Plymouth starts/terminates without crash or SEGV, no
  failed units, BTF/BPF LSM attached, KVM, wired+Wi-Fi, Tailscale, SOF audio,
  webcam, greeter/cage/quickshell.
- seatd + deferred docker/NM-dispatcher: 3 boots 16.052 s / 15.998 s / 16.098 s
  (median 16.052 s). Software-only median 5.077 s (vs 9.642 s baseline,
  −47.3%); userspace 1.357 -> 1.303 s, graphical 1.359 -> 1.188 s.
  `seatd.service` was after basic.target; it now starts after sysinit in
  parallel. `docker.socket` (sporadic 250 ms NSS lookup spike) and
  `NetworkManager-dispatcher.service` (~100-350 ms cold start) are no longer
  in basic/multi-user and start from the 3s timers; NM is already on a 3s
  timer. Verified: `/run/opengl-driver` exists, cage + quickshell running, no
  failed units, BPF LSM attached, KVM, TPM, wired+Wi-Fi, Tailscale, SOF audio,
  webcam, Docker 29.10.2, zram/TLP active.
- init mount wrapper: 3 boots 15.698 s / 15.693 s / 15.653 s (median 15.693 s).
  Software-only median 4.677 s (vs 9.642 s baseline, −51.5%; previous 5.077 s,
  −0.400 s). Userspace 1.303 -> 1.100 s, graphical 1.188 -> 0.958 s,
  initrd 1.657 -> 1.463 s.
  `init-wrapper.c` is a static `/init` wrapper setting `LD_PRELOAD=skip-efi-mounts.so`
  on PID1 (both initrd and userspace via `/run/current-system/systemd` tree).
  `mount-efi-late.service` (OnStartupSec=2s) then mounts pstore+efivarfs, locks
  `LoaderSystemToken` to 0600, and runs `systemd-pstore` if records exist.
  `systemd.tpm2_measured_os=1` preserves measured-OS TPM SRK/PCR setup while
  efivarfs is unavailable early; verified `bootctl status`: Secure Boot enabled,
  Measured UKI yes, Measured OS yes; `/sys/fs/pstore` + efivarfs mounted, token
  600, no failed units, `/run/opengl-driver` + cage/quickshell, KVM, TPM, SOF
  audio, webcam, wired+Wi-Fi, Tailscale, Docker 29.10.2, TLP/zram active.
- Failed experiment (not committed): overriding initrd `/init` with a wrapper
  requires explicitly listing the real systemd binary and preload .so in
  `boot.initrd.systemd.storePaths` (otherwise PID1 exec fails 127 and panics).
- Failed experiment (not committed): deferring `systemd-journal-flush.service`
  to an OnStartupSec timer creates an ordering cycle with
  `systemd-tmpfiles-setup.service` (journal-flush has Before=tmpfiles and the
  timer pulls via sysinit), so systemd deletes the tmpfiles job and
  `/run/opengl-driver` is missing, making cage fail EGL and greetd hit its
  start limit. Do not defer journal-flush with a timer; verify
  `/run/opengl-driver` and cage/quickshell after boot changes.
- Failed experiment (not committed): adding an initrd `prebind-sys` service
  that rbind-mounts initrd /sys onto /sysroot/sys before switch-root hung boot
  (network + AMT unreachable, recovered by power-cycle). Do not touch the
  initrd /sys tree this way.
- Firmware phase is not configurable from software; loaders/signing are fixed.

## Possible further optimizations (not implemented)

- Initrd activation (~270 ms): compile static C helpers to replace the two
  Perl scripts `update-users-groups.pl` (~70 ms) and `setup-etc.pl` (~45 ms),
  and/or fold the 4 impermanence `persist-files` helpers into `persist-init`.
  Estimated saving ~100-150 ms. Risk: must preserve `/etc` symlinks, UID/GID
  revival, shadow/subuid/subgid and all ownership/modes; failure breaks logins.
- Kernel rebuild (40 min): try `CONFIG_DEBUG_INFO_REDUCED=y` or smaller BTF
  while keeping vmlinux BTF (BPF LSM needs it); shrink bzImage/loader+kernel
  decompression. Estimated ~50-150 ms; must re-verify BPF LSM, KVM, hardware.
- Initrd size (26 MB compressed; loader ~1.07 s, kernel decompress ~1.04 s):
  find the minimal Plymouth plugin/font subset that avoids the prior
  `plymouthd` SEGV, trim unused firmware/modules. Estimated ~50-150 ms;
  high crash risk if Plymouth loses a required loader/plugin.
- Journal flush off sysinit (~100 ms): must suppress the upstream
  `systemd-journal-flush.service` and run a separate unit with a different
  name (timer on the upstream unit causes the tmpfiles ordering cycle above);
  verify `/run/opengl-driver`, tmpfiles and persistent journal.
- Backlight / seatd / logind micro-ordering: backlight save-restore and seatd
  are still near the 0.9-1.1 s graphical chain; moving either earlier risks
  brightness flash or seat ordering. Estimated <=50 ms, noisy.
- Boot-time greeter prewarm: earlier 452 MB mapped-file prewarm gave no UX win
  and +0.23 s contention; leaving cold cage/quickshell startup alone is safer.
- Firmware (~11 s) is fixed; loader (~1.07 s) is Secure Boot UKI reading and
  signing, not removable from software.
- **S2idle/S0ix fix (2027-01-02):** Intel AMT/MEBx manageability was disabled
  in firmware to let CSME power-gate on S0ix; this replaces the AMT KVM/WS-Man
  recovery path (use WiFi/Tailscale SSH + physical access/Lanzaboote rollback).
  The required software side is `nvme.noacpi=1` plus TLP `WOL_DISABLE="N"` so
  e1000e keeps WoL `g` + `wakeup=enabled` across boot. Ethernet cable must be
  unplugged during suspend. Clean-boot short probes reached S0ix reliably
  (`SLP_S0`/`last_hw_sleep` 10.8–14.2 s per 15 s; 4/4 AC, 1/1 battery);
  20-minute battery suspend used 0.050 Wh (0.15 W average, 99.4% S0ix,
  PC10 +1195.77 s); 2-hour battery suspend used 0.36 Wh (**0.18 W average**,
  **99.80% S0ix**, PC10 +7195.89 s, capacity 97 → 96%). Details in
  `CAVEATS.md`. Boot time is unchanged.
- **Wakeups / KFENCE + sbctl persistence (2027-01-02, gen 164):**
  `kfence.sample_interval=0` boot param disables KFENCE's 100 ms static-key
  toggling (`toggle_allocation_gate` ~9.6 wakeups/s + all-CPU IPIs).
  Powertop idle wakeups dropped from 199–232/s (desktop) to **131/s**
  (greeter); `tick_nohz_handler` 90–119/s -> 49/s. Greeter battery idle is
  **2.28 W** (5-min, RAPL 0.43 W); desktop idle was 2.16 W pre-KFENCE
  (RAPL 0.40 W), screen-off 1.40 W, Mandara-off 1.92 W. Light 1-core compile
  **6.40 W**; 1080p30 VAAPI mpv playback **5.70 W** (RAPL 2.18 W).
  `/var/lib/sbctl` is now persisted under `/persist` (keys copied before
  reboot; verified present after boot into gen 164); fixes CAVEATS #1.
  Remaining idle gap to the ≤2 W target is panel backlight/panel (~0.75–0.9 W
  even at 1% + PSR2 deep sleep) + platform (~1.0 W) + shell (~0.2 W) — not
  solvable by further TLP/kernel-node tweaks tested (EPP `power` vs
  `balance_power` gave 0.40 vs 0.41 W RAPL; SD reader/intel-spi/intel_vsec/
  ISH unbind below gauge resolution).
- **Gen 164 re-validation (2027-01-02):** 15-min battery suspend 902 s,
  `SLP_S0` 895.119 s = 99.24%, PC10 +895.713 s, 49.28 → 49.22 Wh = 0.06 Wh
  = **0.239 W** (15-min quantisation ±0.04 W); existing 2-h 0.18 W still
  gives ~42% retained after 7 days, conservative 0.24 W gives ~23%. 5-boot
  median **17.052 s** total (firmware 12.317 s, loader 1.146 s, kernel
  1.109 s, initrd 1.358 s, userspace 1.183 s, graphical 932 ms; software-only
  median 4.769 s). `kexec -l` load-only succeeds and unloads; not defaulted
  because it skips Lanzaboote Secure Boot/measured UKI+TPM. Server mode AC
  verified (lid-ignore config, Tailscale SSH, Docker, detached job survived,
  compile 47–48 °C max, 0 failed units). Details in `CAVEATS.md`.
- **1-hour S0ix validation (2027-01-02, rebuilt latest config + 3 ACPI
  reboots):** 3602 s wall, battery 50.24 → 50.05 Wh = **0.19 Wh / 0.190 W**,
  `SLP_S0` **3593.954 s = 99.78%**, PC10 +3596.106 s, capacity 96% unchanged,
  smartplug auto-restored ON, timers restored, touchpad wake disabled.
  7-day projection at 0.190 W = 31.9 Wh = 61% of 52.36 Wh → **~39% retained**.
  Earlier 4 h attempt was invalid (missing PATH in systemd-run job; S0ix
  did not assert and post-wake SLP_S0=0; recovered with
  `/sys/kernel/reboot/type=pci` reboot).
