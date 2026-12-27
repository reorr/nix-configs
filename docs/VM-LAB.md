# VM LAB — testing giri config in QEMU

Everything was validated in a disposable QEMU VM before touching the real
laptop. The lab lives at **`/home/imo/Projects/reorr/nixos-giri/vm/`** (outside
this repo; `nixos-giri/` has its own scratch flake copy that is now **stale** —
always use the real repo `/home/imo/Projects/reorr/nix-configs` for builds).

## Files

| File | Purpose |
|---|---|
| `launch.sh` | QEMU launcher; arg = `installer` (boots the minimal ISO with a serial console), `disk` (boots the installed disk, no display), `graphical` (boots installed disk with GTK window + virtio-vga-gl 2160×1440) |
| `nixos-minimal.iso`, `iso/` | extracted NixOS minimal ISO used to boot `installer` mode with kernel/initrd directly |
| `giri.qcow2` | the VM disk (grows to ~10 GB) |
| `closure-cache/` | file:// nix store (`?compression=zstd`) mounted into the guest as 9p share `cache` → `/cache` |
| `tpm/` + `swtpm.sock` | swtpm TPM 2.0 state (started by `launch.sh`, `--flags not-need-init`) |
| `OVMF_VARS.fd` | UEFI NVRAM for OVMF (`OVMF_CODE.secboot.4m.fd` is read-only firmware, `/usr/share/edk2/x64/`) |
| `serial.sock`, `mon.sock` | unix sockets: guest serial console (ttyS0) and QEMU monitor (sendkey, screendump) |
| `iso/`, `*.py` | older helper scripts (install/answer/mount/disko drivers) — historical, the working pattern is inline python in bash like below |

`launch.sh` flags: `-machine q35,accel=kvm -m 6144 -smp 4`, OVMF Secure Boot
firmware + swtpm TPM, `-drive file=giri.qcow2,if=virtio` (→ `/dev/vda`),
`-netdev user,hostfwd=tcp::2222-:22` (SSH → `ssh -p 2222 imo@127.0.0.1`,
password `test`), `-virtfs …closure-cache,mount_tag=cache`, `-no-reboot`.

**`-no-reboot` matters**: `systemctl reboot` inside the guest exits QEMU; you then
relaunch `./launch.sh graphical`.

## SSH / login credentials

- user `imo`, password `test` (systemd-homed), root SSH disabled.
- Non-interactive SSH from the host:
  `/tmp/askpass.sh` contains `#!/bin/sh\necho test\n`;
  ```bash
  SSH_ASKPASS=/tmp/askpass.sh SSH_ASKPASS_REQUIRE=force setsid \
    ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
        -o PreferredAuthentications=password -p 2222 imo@127.0.0.1 'cmd'
  ```
  `setsid` is required so ssh actually uses the askpass.
- To type at the greeter / getty: QEMU monitor `sendkey` via `mon.sock`
  (python socket driver, `sendkey ret`, `sendkey t` etc.).
- Greeter (Airlock) flow: idle screen → any key (e.g. `ret`) opens the login card →
  type password → `ret` → niri starts.

## Build → cache → install cycle (what was done every change)

```bash
cd ~/Projects/reorr/nix-configs
T=$(nix build --extra-experimental-features 'nix-command flakes' \
     --option extra-substituters https://cache.numtide.com \
     --option extra-trusted-public-keys 'niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g=' \
     '.#nixosConfigurations.giri.config.system.build.toplevel' --no-link --print-out-paths | tail -1)
C=~/Projects/reorr/nixos-giri/vm/closure-cache
nix copy --extra-experimental-features 'nix-command flakes' --to "file://$C?compression=zstd" "$T"
# completeness check (important — the installer copy fails opaquely on missing paths)
nix path-info -r "$T" | while read p; do h=$(basename "$p"|cut -c1-32);
  [ -f "$C/$h.narinfo" ] || echo "MISSING $p"; done
# also copy the initrd if not in cache (usually covered by -r above)

cd ~/Projects/reorr/nixos-giri/vm
kill $(pgrep -x qemu-system-x86) 2>/dev/null; sleep 2; rm -f serial.sock mon.sock
nohup ./launch.sh installer > qemu.log 2>&1 &   # boots ISO; serial console on serial.sock
sleep 16
# then drive the serial console with python (connect unix serial.sock, wait for
# "nixos@nixos" prompt):
#   sudo mkdir -p /cache && sudo mount -t 9p -o trans=virtio,version=9p2000.L cache /cache
#   sudo mkdir -p /mnt/{nix,persist,home,boot}
#   sudo mount -o compress=zstd,noatime,subvol=/root /dev/vda2 /mnt
#   sudo mount …subvol=/nix|persist|home …; sudo mount -o umask=0077 /dev/vda1 /mnt/boot
#   sudo nix copy --extra-experimental-features 'nix-command flakes' \
#        --from file:///cache --no-check-sigs --to 'local?root=/mnt' "$T"
#   sudo nixos-install --system "$T" --no-root-passwd      # capture output — see gotchas!
#   # cleanup + snapshot:
#   cd /mnt/boot/EFI/Linux; u=$(ls | sort -V | tail -1); for f in *.efi; do [ "$f" = "$u" ]||rm -f "$f"; done
#   cd /mnt/boot/EFI/nixos; keep only the kernel-*/initrd-* referenced by $u
#   cd /mnt/nix/var/nix/profiles; keep only newest system-*-link
#   mount -o subvol=/ /dev/vda2 /btrfsmnt
#   btrfs subvolume delete /btrfsmnt/root-blank; btrfs subvolume snapshot /btrfsmnt/root /btrfsmnt/root-blank
#   (also fix /mnt/root-blank/{tmp,var/tmp}? — root-blank is whole `/root`; the
#    /tmp etc are separate dirs created at boot; see gotchas)
#   sync; sudo poweroff   (graceful! then kill qemu if it lingers)
```

Then `./launch.sh graphical` (fullscreen with `hyprctl dispatch
'hl.dsp.window.fullscreen()'` on the Hyprland host), log in via `sendkey`, and
verify via SSH.

Notes:
- Kernel params for the VM: `video=Virtual-1:2160x1440@60` + niri `output
  "Virtual-1" { mode "2160x1440@60.007"; scale 1.25; }` (exact refresh string).
- Screenshots: with `gl=on` the QEMU `screendump` monitor command fails; either
  (a) temporarily edit `launch.sh` graphical to `-display gtk -device
  virtio-vga,xres=2160,yres=1440` (non-GL; **then niri can't render**, only the
  greeter/TUI — restore afterwards!) or (b) take a niri screenshot over SSH:
  `NIRI_SOCKET=$(ls /run/user/60093/niri.*.sock|tail -1) niri msg action
  screenshot-screen; base64 ~/Pictures/Screenshots/<latest>.png`.
- VM `~/.config`, homed image, `/persist` survive reinstalls (disk persists).
  `root-blank` is re-snapshotted after every install cycle.
- VM boot after install: `systemd-analyze time` → kernel 0.5 s + initrd 2.7 s +
  userspace 2.7 s ≈ 6 s; root rollback costs ~30 ms.
- Before running the VM: kill any previous qemu first (`pgrep -x qemu-system-x86`);
  remove `serial.sock mon.sock` (they are created by the new qemu).
- Serial python driver pattern (used everywhere in this session):
  ```python
  import socket, time, re
  s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM); s.connect("serial.sock"); s.setblocking(False)
  def pump(t=0.3):
      time.sleep(t)
      try:
          while True:
              d = s.recv(65536)
              if not d: break
              buf += d
      except BlockingIOError: pass
  ```
  QEMU monitor equivalent (`sendkey`, `screendump`):
  `printf 'sendkey ret\n' | socat - unix-connect:mon.sock` or python socket.

## Debugging tips

- Serial console in `installer`/`disk` mode: connect `serial.sock`.
- Inside installed system: `journalctl --user -b`, `systemctl --user status <unit>`,
  `mandara msg …` CLI (run as imo inside the niri session for full env; over SSH
  export `XDG_RUNTIME_DIR=/run/user/<uid>` / `DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/<uid>/bus`
  when calling D-Bus/portal things).
- Homed uid is dynamic; in the VM it has been **60093** — get it with `id -u imo`.
- Guest hard poweroff (`kill` qemu) can leave a 0-byte file if a write was in
  flight (happened with mandara's shared wallpaper) — use `sync; poweroff` inside
  the guest when persistence matters.
