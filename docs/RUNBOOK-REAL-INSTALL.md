# RUNBOOK — real-machine install (CF-FV1)

Target: Panasonic CF-FV1 (currently Omarchy/Arch on the *same machine*) →
single-boot NixOS `giri`. User already has a USB prepared with the NixOS ISO.
Repo state to install: `nixos` branch @ `86aab6a` (or later).

## ⚠ Pre-flight (do these on the Arch host BEFORE wiping)

1. **Data**: `disko.nix` wipes the **whole NVMe**:
   - old Omarchy root (LUKS, 498 G) — gone
   - **NTFS "Data" partition `nvme0n1p3` (452.9 G)** — gone
   - `/home/imo` on Arch — gone
   Back up anything needed. (Old `/home/imo/.config/*` dotfiles were already
   copied into this repo's `dotfiles/`.)
2. **Back up the Secure Boot keys** (`/var/lib/sbctl`, ~32 KB — PK/KEK/db + GUID
   `c2dd3ca4-cfd2-4f40-9217-c0f6192b8626`; the *same* keys must be restored on the
   target so Lanzaboote can sign the UKI for the already-enrolled db):
   ```bash
   sudo tar czf ~/sbctl-backup.tar.gz -C /var/lib/sbctl .
   cp ~/sbctl-backup.tar.gz /path/to/usb-or-cloud/
   ```
3. USB: confirm it's the NixOS installer ISO. Optional offline install: copy the
   system closure (~11.2 GiB for `.#nixosConfigurations.giri`) to the USB as a
   file:// store (`nix copy --to file:///mnt/usb/nix-cache?compression=zstd
   /nix/store/<toplevel>`) — otherwise install over network.
4. Decide the first-boot user-creation path (see "First boot" below). Simplest
   is hoping the homed first-boot wizard appears (it should on a truly fresh
   `/persist`); keep the fallback ready.

## 1. BIOS (AMI Aptio 2.70)

- **Secure Boot → Disabled** (or Setup). **Do NOT clear/restore factory keys** —
  keep the enrolled custom PK/KEK/db.
- Boot from USB (F7/F12 boot menu).
- Optional: disable Fast Boot / network boot (PXE) for the install.

## 2. NixOS installer (USB)

- Boot to shell. Connect Wi-Fi:
  ```bash
  nmcli device wifi connect "<SSID>" password "<pw>"     # or: iwctl …
  ping -c1 1.1.1.1
  ```
- Fetch this repo:
  ```bash
  git clone -b nixos https://github.com/reorr/nix-configs /tmp/nc
  ```

## 3. Partition, restore keys, install

```bash
# 1) wipe whole NVMe + create ESP (disk-main-ESP) + btrfs (disk-main-root) subvols, mount /mnt
nix run github:nix-community/disko -- --mode destroy,format,mount --flake /tmp/nc#giri

# 2) restore sbctl keys BEFORE nixos-install (Lanzaboote fails without them)
sudo mkdir -p /mnt/var/lib/sbctl
sudo tar xzf /path/sbctl-backup.tar.gz -C /mnt/var/lib/sbctl
ls /mnt/var/lib/sbctl/keys/{PK,KEK,db}        # expect *.key/*.pem

# 3) install (network; helix (pinned) compiles from source → allow 10–20 min)
sudo nixos-install --flake /tmp/nc#giri --no-root-passwd

# 4) REQUIRED: root-blank snapshot for the ephemeral-root rollback
sudo mkdir -p /btrfsmnt
sudo mount -o subvol=/ /dev/disk/by-partlabel/disk-main-root /btrfsmnt
sudo btrfs subvolume snapshot /btrfsmnt/root /btrfsmnt/root-blank
sudo umount /btrfsmnt

sync; sudo umount -R /mnt; sudo poweroff
```
Remove USB.

> If the install is offline via USB cache: replace step 3 with
> `sudo nix copy --extra-experimental-features 'nix-command flakes' --from file:///mnt/usb/nix-cache --no-check-sigs --to 'local?root=/mnt' <toplevel>` then
> `sudo nixos-install --system <toplevel> --no-root-passwd`.

**Check the `nixos-install` output**: it must print `installating the boot loader…`
/ `Successfully installed Lanzaboote.` (in the VM a silent bootloader step
failure left no efibootmgr entry and the firmware dropped to its setup menu —
see `GOTCHAS.md`). Check `efibootmgr` shows a Linux/Lanzaboote entry and ESP has
`EFI/Linux/nixos-generation-*.efi` plus matching `EFI/nixos/{kernel,initrd}-*.efi`.

## 4. First boot

- BIOS: **re-enable Secure Boot** (keys are still the same custom ones).
- First boot flow: Lanzaboote → Plymouth mikuboot (quiet) →
  **systemd-homed first-boot wizard** on the console (`ConditionFirstBoot=yes`
  because `/persist` is fresh → `/etc/machine-id` "uninitialized") asking for
  username `imo` + password → then Airlock greeter (avatar from repo; background
  = Airlock default until Mandara shares once) → login `imo` + password →
  niri + Mandara.
  - If the wizard asks for groups/shell: groups can be anything — the
    `homed-user-setup` oneshot adds `wheel,networkmanager,video,audio,docker` and
    sets shell zsh on every boot anyway.

### Fallback if the wizard doesn't prompt (like in the VM)
Boot the installer USB again, mount the target, give root a temp password on
the root subvol, boot, then Ctrl+Alt+F2 root:
```bash
# from installer USB:
sudo mount -o subvol=/root /dev/disk/by-partlabel/disk-main-root /mnt
sudo nixos-enter --root /mnt -c 'usermod -p <SHA512 hash> root'   # or edit /mnt/etc/shadow
# boot normally, Ctrl+Alt+F2, login root:
homectl create imo --storage=luks --fs-type=btrfs --luks-discard=on -P \
  --shell=/run/current-system/sw/bin/zsh \
  --member-of=wheel,networkmanager,video,audio,docker
# then remove the temp root password & re-snapshot root-blank (installer USB):
sudo mount -o subvol=/ /dev/disk/by-partlabel/disk-main-root /btrfsmnt
#   (restore original shadow: root:!)
sudo btrfs subvolume delete /btrfsmnt/root-blank
sudo btrfs subvolume snapshot /btrfsmnt/root /btrfsmnt/root-blank
```

## 5. Post-install checks (first login)

- Wi-Fi: `nmcli device wifi connect …` (NM connections persisted in
  `/persist/etc/NetworkManager/system-connections`).
- `niri` + Mandara; touchpad/keyboard/brightness (`brightnessctl`), audio
  (`wpctl status`), bluetooth (`bluetoothctl` / Mandara panel), battery.
- Greeter next boot: `systemctl reboot` → Airlock shows `imo` avatar + blurred
  mandara-shared wallpaper (`/var/lib/mandara-login/wallpapers/imo.jpg`).
- `sbctl status` → Secure Boot enabled, keys custom; `systemd-analyze time`
  (expect ~23–26 s total, firmware ~17 s).
- Apps: `git`, `hx`, `zeditor`, `zen-beta`, `helium`, `google-chrome`, `pi`,
  `opencode`, `docker`, `tailscale` (`sudo tailscale up` to authenticate).
- Impermanence sanity: `touch /tmp/x`, reboot → `/tmp` clean; `/persist` and
  `/home` keep data; `btrfs subvolume list /` shows `root-blank`.
- Optional cleanups after it works: drop VM-only bits from config
  (`video=Virtual-1` kernelParam, `virtio_*`/`sr_mod` initrd modules, niri
  `output "Virtual-1"` block), add `/var/lib/sbctl` to impermanence persistence
  (see `CAVEATS.md`), then `nixos-rebuild boot` + reboot.

## Rollback / recovery notes

- `root-blank` is the baseline for `/`. If you break `/` during a rebuild, the
  next boot resets `/` to `root-blank`; `/nix` (system generations) and
  `/persist` are untouched → pick the previous generation at boot
  (`systemd-boot`/Lanzaboote menu; `configurationLimit = 3` keeps 3 gens).
- Losing `/var/lib/sbctl` = can't sign new UKIs; back it up to USB/cloud and
  (recommended) persist it.
