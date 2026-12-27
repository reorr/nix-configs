# PREFERENCES — decisions, conventions, do-nots

User's choices, recorded so they aren't re-litigated in a new session.

## Hardware / identity
- Laptop **Panasonic CF-FV1** (`giri`), i5-1145G7, Iris Xe, 16 GB RAM,
  NVMe `ADATA SX8200PNP_2N162LA984X1` (953.9 G), panel `eDP-1` 2160×1440 (3:2),
  AMI Aptio 2.70, TPM 2.0, Secure Boot currently enabled in User Mode with keys
  enrolled by Omarchy (`/var/lib/sbctl`, Owner GUID
  `c2dd3ca4-cfd2-4f40-9217-c0f6192b8626`).
- Timezone **Asia/Jakarta**. Hostname **giri**.
- The laptop *currently* boots Omarchy/Arch. It is the **same host** running
  these bash commands (`hostname giri`). The migration will wipe it.
- Firmware POST is ~17 s (measured from TPM log) — boot time floor.

## Desktop / greeter
- Compositor **niri** (not Hyprland; umbriel was the alternative — niri chosen
  for maturity + nixpkgs/HM modules + compile-time KDL validation).
- Shell **Mandara** (not waybar/fuzzel/mako/swaylock).
- Greeter **Airlock** (Quickshell Material 3 under cage) — replaced tuigreet
  after trying it. Greeter should be "riced" (avatar, blurred mandara wallpaper,
  Niri session picker, `super+D` launcher etc.).
- **Password at boot is acceptable** — what the user wanted is that after typing
  the password the graphical session (niri) starts automatically (no TTY
  `niri-session` typing). greetd `default_session` = cage→Airlock, no
  `initial_session` because homed needs the password.
- Seamless look: quiet boot (no kernel console text), Plymouth theme **mikuboot**,
  no console flash on greeter↔session transitions.
- niri keybinds modelled on omniwm: `Control→Ctrl`, `Option→Super`,
  `Command→Alt` (Super+Return = fullscreen window, Super+D launcher via
  `mandara msg launcher toggle`, Super+L lock, Ctrl+Super arrows focus,
  Super+Shift+E quit).
- VM display: native 2160×1440 with niri `scale 1.25`; QEMU fullscreen on host.

## Storage / encryption
- **No full-disk LUKS** — user wants easy resizing / possible dual-boot later.
  → plain btrfs subvols `root/nix/persist/home`; ESP 512M.
- User data encryption = **systemd-homed** LUKS2 image for `/home/imo.home`
  (unlocked at login, btrfs inside, `--luks-discard=on`). `/persist` stays
  plaintext (docker data, logs, ssh host keys) — acceptable, documented in
  `CAVEATS.md`.
- **Secure Boot via Lanzaboote reusing the existing Omarchy sbctl keys** (do not
  create new keys / re-enroll; temporarily disable Secure Boot in firmware —
  not clear keys — to boot the installer).
- **Ephemeral root**: custom btrfs rollback unit from `root-blank`; state via
  `environment.persistence."/persist"`.
- **Docker is mandatory** (team projects) — btrfs storage driver,
  `data-root=/persist/var/lib/docker` so DB volumes survive reboots. `docker
  compose` + `buildx` installed.
- **No SOPS for now** — user wants to learn sops-nix later.
- Tailscale wanted (client, `openFirewall`, state persisted).

## Packages / defaults (final decisions)
- Default apps: images → **loupe**, PDF → **papers**, video → **mpv**, dir →
  **nautilus** (+ **sushi** previewer), browser default → **zen** (installed:
  **zen** (flake), **helium** (flake), **google-chrome** (nixpkgs, unfree)).
- IDE: **zed-editor** (binary `zeditor`).
- **helix** pinned to **`ffcec2ed`** (flake overlay, shared darwin+linux) —
  nixpkgs 25.07.1 lacks system light/dark theme follow.
- LLM-agent harnesses on giri: only **`pi`** and **`opencode`** (`opencode2`
  exposed as `~/.local/bin/opencode`), not the whole darwin set.
- Share CLI basics/dev toolchain with darwin via `modules/home/common.nix`
  whenever the package builds on aarch64-darwin (verified with
  `lib.meta.availableOn`).
- **Don't install**: `gh` (user doesn't use GitHub CLI; `glab` is already in
  common.nix), `neovim`, `tmux` (configs exist in dotfiles but binaries not
  installed on giri), `grim`/`slurp` (Mandara has screenshots), `bluez` package
  (`hardware.bluetooth.enable` already brings it), `eza`, `zoxide`,
  `python3`/`nodejs` (handled by **mise**), other GUI apps (libreoffice, obsidian,
  obs, etc.) unless asked.
- Use **nixpkgs or flakes** (user said "if possible") — zen/helium via flake,
  chrome/zed/loupe/papers/mpv/nixpkgs.
- Dev toolchain: keep `gcc`, `gnumake`, `pkg-config` (clang dropped due to
  buildEnv collision) — shared with darwin.
- VM artifacts in config (`video=Virtual-1…`, virtio initrd modules, niri
  Virtual-1 output) are tolerated during VM testing; can be removed after real
  install.

## Workflow conventions
- **Plan first when the user asks for a plan** ("plan first", "do not execute
  directly") — wait for "go"/"lfg".
- **"Think"** = pause and reason about sharing/design before editing.
- Commit & push both `nixos` and `nixos-docs` branches; commit messages explain
  *why*.
- Verify in VM before declaring done; never claim untested things.
- VM: user/`imo` password `test`; SSH host port 2222 (`ssh -p 2222 imo@127.0.0.1`).
- Upload plans/docs as HTML to copyparty when user asks
  (`http://192.168.10.4:3923/nixos-plans/…`, auth `pi:123`).
- Every destructive proposal: confirm with user first (the real disk has not
  been wiped as of this doc).
