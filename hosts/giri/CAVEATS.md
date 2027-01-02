# giri — drawbacks & caveats

Notes on the current design: **systemd-homed encrypted home + ephemeral root
(impermanence) + no full-disk LUKS + Secure Boot (Lanzaboote) + niri/Mandara**.

## Must fix in the config

| # | Issue | Effect |
|---|-------|--------|
| 1 | **`/var/lib/sbctl` is not in the persistence list** | Ephemeral root wipes the Lanzaboote signing keys on the first reboot → `nixos-rebuild boot` fails with `Failed to read public key from /var/lib/sbctl/keys/db/db.pem` and new generations can't be signed. It worked in the VM only because the keys were re-copied from the installer every time. Also back them up off-machine. |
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
