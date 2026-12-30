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
- Firmware phase is not configurable from software; loaders/signing are fixed.
