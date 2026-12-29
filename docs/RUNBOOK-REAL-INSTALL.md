# RUNBOOK — real-machine install (CF-FV1)

Target: Panasonic CF-FV1 (currently Omarchy/Arch on the *same machine*) →
single-boot NixOS `giri`. User already has a USB prepared with the NixOS ISO.
Repo state to install: `nixos` branch @ `0fbc100` (or later).

## ⚠ Pre-flight (do these on the Arch host BEFORE installing)

**What gets wiped vs kept** (the install no longer repartitions the disk —
see section 3):

| Partition | FS | Content | Install action |
|---|---|---|---|
| `nvme0n1p1` (3 G) | vfat | old ESP (`/boot`) | **reformatted** → new ESP (`disk-main-ESP`) |
| `nvme0n1p3` (452.9 G) | NTFS "Data" (mounted at `/mnt/data`, ~360 G) | **kept untouched** | not touched at all |
| `nvme0n1p4` (498 G) | LUKS `omarchy_root` (Omarchy root + `/home`) | **wiped** | → plain btrfs (`disk-main-root`) |
| `sda1` (465.8 G USB, NTFS "Komik") | — | another disk | not touched |

So `nvme0n1p1` + `nvme0n1p4` are all that changes. Still back up from the old
Omarchy install (all on `/home/imo`, i.e. p4 → **gone**):

1. **Projects** (`~/Projects` etc. — user handles this).
2. **Secrets / configs worth keeping**:
   `~/.ssh`, `~/.gnupg`, `~/.local/share/keyrings`, `~/.docker`, `~/.android`,
   `~/.oci`, `~/.config/{google-chrome,zen,omarchy,glab-cli,git}`,
   `~/.config/NetworkManager` → actually Wi-Fi PSK is in
   `/etc/NetworkManager/system-connections/loweralpha.nmconnection` (root-only),
   AI-agent state `~/.pi ~/.claude ~/.codex ~/.gemini ~/.agents ~/.hermes`,
   `~/.local/bin` custom scripts, `~/.config/mise`, `~/bin`, `~/go`,
   `~/.zsh_history`.
3. **Media / docs**: `~/Documents ~/Work ~/Downloads ~/Pictures ~/Videos
   ~/Wallpapers ~/Games` (some are small/empty). `~/Wallpapers` is *not*
   the same as the new `~/Pictures/Wallpapers`.
4. **Back up the Secure Boot keys** (`/var/lib/sbctl`, ~32 KB — PK/KEK/db + GUID
   `c2dd3ca4-cfd2-4f40-9217-c0f6192b8626`; the *same* keys must be restored on the
   target so Lanzaboote can sign the UKI for the already-enrolled db):
   ```bash
   sudo tar czf ~/sbctl-backup.tar.gz -C /var/lib/sbctl .
   cp ~/sbctl-backup.tar.gz /path/to/usb-or-cloud/
   ```
5. **USB**: confirm it's the NixOS installer ISO. Optional offline install: copy the
   system closure (~11 GB for `.#nixosConfigurations.giri`) to the USB as a
   file:// store (`nix copy --to file:///mnt/usb/nix-cache?compression=zstd
   /nix/store/<toplevel>`) — otherwise install over network.
6. Before booting the installer USB: unmount `/mnt/data` on the running Arch
   (`sudo umount /mnt/data`) and close the old LUKS if it were still open
   (`sudo cryptsetup close omarchy_root` isn't possible while booted from it —
   the installer USB boot doesn't have it open anyway).
7. Decide the first-boot user-creation path (see "First boot" below). Simplest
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

## 3. Reformat p1+p4 (keep p3!), restore keys, install

**Do NOT use `disko --mode destroy` or a gpt/partitioning config** — an earlier
disko config recreated the GPT over the whole disk and would have destroyed the
NTFS "Data" partition. `hosts/giri/disko.nix` now only describes the two
existing partitions by PARTLABEL (for `fileSystems`), and the steps below do
the formatting explicitly.

```bash
# 0) check the current layout (p1 vfat 3G, p3 ntfs 452.9G, p4 LUKS 498G)
lsblk -o NAME,SIZE,FSTYPE,PARTLABEL,PARTUUID /dev/nvme0n1

# 1) label the two partitions we will use. This only edits the GPT name fields
#    of p1 & p4; the p3 entry (PARTUUID 62489024-ca3b-460b-8730-8ac98744724f) is
#    untouched.
sudo sgdisk -c 1:disk-main-ESP -c 4:disk-main-root /dev/nvme0n1
sudo partprobe /dev/nvme0n1
lsblk -o NAME,SIZE,FSTYPE,PARTLABEL /dev/nvme0n1   # p3 must still be ntfs 452.9G

# 2) reformat ONLY p1 (ESP, stays 3G) and p4 (btrfs, stays 498G)
sudo mkfs.vfat -F32 -n ESP /dev/disk/by-partlabel/disk-main-ESP
sudo wipefs -a /dev/disk/by-partlabel/disk-main-root
sudo mkfs.btrfs -f -L nixos /dev/disk/by-partlabel/disk-main-root

# 3) create the subvolumes
sudo mkdir -p /btrfs
sudo mount -o subvolid=5 /dev/disk/by-partlabel/disk-main-root /btrfs
sudo btrfs subvolume create /btrfs/root /btrfs/nix /btrfs/persist /btrfs/home
sudo umount /btrfs && sudo rmdir /btrfs

# 4) mount them for the install (same options as the old disko config)
sudo mkdir -p /mnt/{boot,nix,persist,home}
sudo mount -o compress=zstd,noatime,subvol=/root    /dev/disk/by-partlabel/disk-main-root /mnt
sudo mount -o compress=zstd,noatime,subvol=/nix     /dev/disk/by-partlabel/disk-main-root /mnt/nix
sudo mount -o compress=zstd,noatime,subvol=/persist /dev/disk/by-partlabel/disk-main-root /mnt/persist
sudo mount -o compress=zstd,noatime,subvol=/home    /dev/disk/by-partlabel/disk-main-root /mnt/home
sudo mount -o umask=0077 /dev/disk/by-partlabel/disk-main-ESP /mnt/boot

# 5) restore sbctl keys BEFORE nixos-install (Lanzaboote fails without them)
sudo mkdir -p /mnt/var/lib/sbctl
sudo tar xzf /path/sbctl-backup.tar.gz -C /mnt/var/lib/sbctl
ls /mnt/var/lib/sbctl/keys/{PK,KEK,db}        # expect *.key/*.pem

# 6) install (network; helix (pinned) compiles from source → allow 10–20 min)
sudo nixos-install --flake /tmp/nc#giri --no-root-passwd

# 7) REQUIRED: root-blank snapshot for the ephemeral-root rollback
sudo mkdir -p /btrfsmnt
sudo mount -o subvol=/ /dev/disk/by-partlabel/disk-main-root /btrfsmnt
sudo btrfs subvolume snapshot /btrfsmnt/root /btrfsmnt/root-blank
sudo umount /btrfsmnt

sync; sudo umount -R /mnt; sudo poweroff
```
Remove USB.

Notes:
- Alternative: after step 1, `nix run github:nix-community/disko -- --mode
  format,mount --flake /tmp/nc#giri` does steps 2–4 (formats the two labelled
  partitions, creates subvols, mounts; it never touches p3). Manual commands
  above are recommended during the real install so you see each step.
- `hosts/giri/disko.nix` is still imported (it generates `fileSystems.*` with
  `/dev/disk/by-partlabel/disk-main-{root,ESP}` — identical to before, so
  impermanence's rollback unit path and the generated fstab work unchanged).
- **Verify p3 after formatting**: `lsblk -o NAME,SIZE,FSTYPE,PARTLABEL,PARTUUID
  /dev/nvme0n1` → `nvme0n1p3 ntfs 452.9G` with PARTUUID
  `62489024-ca3b-460b-8730-8ac98744724f`, and after first boot
  `sudo mount -o ro /dev/nvme0n1p3 /mnt/data && ls /mnt/data` shows `Anime`,
  `Komik`, `Backup`, … (unmount afterwards; it's not in fstab).

> If the install is offline via USB cache: replace step 6 with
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
