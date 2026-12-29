# ARCHITECTURE — how the giri config works

Two hosts, one repo:
- **`wono`** — MacBook Air M3, nix-darwin + home-manager + brew (`main` branch legacy)
- **`giri`** — Panasonic CF-FV1, NixOS (`nixos` branch)

## Repo layout

```
flake.nix                    inputs/outputs (wono + giri + homeConfigurations.imo)
flake.lock
hosts/giri/
  default.nix                NixOS module: boot, greeter, homed, packages, xdg defaults…
  filesystems.nix            explicit fileSystems: by-partlabel disk-main-ESP + disk-main-root
                             (subvols root/nix/persist/home); no LUKS, no repartitioning
  impermanence.nix           ephemeral root + persistence list + Docker config
  overlay.nix                package overrides: airlock patch, niri-session patch
  patches/airlock-userdb.patch
  README.md  CAVEATS.md      short docs
hosts/wono/default.nix       nix-darwin system config (brew, sketchybar, launchd, defaults)
modules/home/
  common.nix                 shared HM (darwin+linux): big CLI/dev package list, zsh,
                             starship, dotfiles, direnv
  linux.nix                  linux-only HM: incus, psmisc, gvfs, binutils, wayland utils, niri config,
                             mandara defaults service, opencode symlink, mandara-wallpaper
  darwin.nix                 macOS-only HM bits
dotfiles/                    ghostty, niri config (niri is in linux.nix), helix, nvim, tmux,
                             containers, matugen, gtk-4.0/gtk.css, avatar.jpg, bg.jpg
docs/                        this documentation (only on nixos-docs branch)
```

## flake.nix (giri side)

Inputs: `nixpkgs` (nixpkgs-unstable), `home-manager`, `lanzaboote/v1.2.0`,
`mandara` (github:theHamdiz/mandara), `impermanence`, `mikuboot`
(gitlab:evysgarden/mikuboot), `llm-agents` (numtide/llm-agents.nix, **no**
nixpkgs follows so the binary cache matches), `zen-browser`
(0xc000022070/zen-browser-flake), `helium-browser`
(oxcl/nix-flake-helium-browser), `helix` (github:helix-editor/helix, pinned to `ffcec2ed`).

- `nixConfig`: `extra-substituters = [ "https://cache.numtide.com" ]` + key
  `niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g=`
  (also in `nix.settings` of `hosts/giri/default.nix`).
- `helixOverlay = final: prev: { helix = helix.packages.${prev.stdenv.hostPlatform.system}.default; };`
  applied to **both** `giriPkgs` (overlays) and darwin's `configuration` module
  (`nixpkgs.overlays = [ helixOverlay ]`), so `pkgs.helix` = the pinned helix
  everywhere (nixpkgs 25.07.1 lacks system light/dark theme; the pin `ffcec2ed`
  reports `25.07.1`).
- `llmHarnesses = system: with llm-agents.packages.${system}; [ pi opencode2 ];`
  — the shared LLM-agent harness set, used by **both** wono (darwin) and giri
  (`++ llmHarnesses <system>` on each side).
- `giriPkgs = import nixpkgs { system = "x86_64-linux"; config.allowUnfree = true;
  overlays = [ helixOverlay (import ./hosts/giri/overlay.nix { inherit (nixpkgs) lib; }) ]; }`
- `giriHm = home-manager.lib.homeManagerConfiguration { pkgs = giriPkgs;
  modules = [ ./modules/home/linux.nix mandara.homeManagerModules.default
  { home.username = "imo"; home.homeDirectory = "/home/imo"; } ]; }`
  (no `extraSpecialArgs` currently).
- `nixosConfigurations."giri"` — modules: `hosts/giri/{default,filesystems,impermanence}.nix`,
  lanzaboote, mandara, impermanence, mikuboot NixOS modules.
  (`disko` was dropped: the real install formats/mounts manually — see
  `docs/RUNBOOK-REAL-INSTALL.md` — and `filesystems.nix` just supplies the
  `fileSystems.*` entries disko used to generate.)
  `specialArgs = { hmActivation = giriHm.activationPackage; zenBrowser;
  heliumBrowser; llmHarnesses = llmHarnesses "x86_64-linux"; helixOverlay; }`.
- `homeConfigurations."imo" = giriHm;` (lets you `home-manager switch --flake .#imo`).

### ⚠ Why Home-Manager is **standalone**, not the NixOS module
`systemd-homed` owns `imo` (dynamic UID 60001+, not in `/etc/passwd`).
The HM NixOS module (`home-manager.users.imo`) writes `users.users.imo.*`, which
creates a passwd entry that shadows the homed user and fails NixOS assertions,
and it activates HM at boot when the homed home isn't unlocked. Therefore:
- no `users.users.imo` anywhere
- HM activation runs from a **systemd user service** (`home-manager` unit) at login
  (see below), using `${hmActivation}/activate`, with `path = [ config.nix.package
  pkgs.bash pkgs.coreutils ]`, then `systemctl --user daemon-reload`,
  `try-reload-or-restart mandara.service`, `start mandara-wallpaper.service`.

## hosts/giri/default.nix — subsystems

| Area | Setting |
|---|---|
| Boot | `loader.systemd-boot.enable = mkForce false`; `lanzaboote = { enable; pkiBundle = "/var/lib/sbctl"; configurationLimit = 3; }`; `loader.efi.canTouchEfiVariables = true` |
| Plymouth | `boot.plymouth = { enable; theme = "mikuboot"; themePackages = [ pkgs.mikuboot ]; }` |
| Kernel params | `console=tty0`, `video=Virtual-1:2160x1440@60` (VM artifact — drop later), `quiet`, `systemd.show_status=false`, `rd.udev.log_level=0`, `vt.global_cursor_default=0`, `consoleLogLevel = 0` (NixOS appends `loglevel=` from this — passing `loglevel=0` in kernelParams is ignored) |
| initrd | `availableKernelModules`: nvme/nvme_core/sd_mod/sr_mod, virtio_pci/blk/scsi/net (VM), xhci_pci/usbhid/usb_storage/uas. Do **not** add i915/virtio_gpu (Plymouth renders on CPU → slow; VM doesn't hand the VT back) |
| Greeter | `services.greetd` with `default_session.user = "greeter"`, `command = lib.mkForce "${cage}/bin/cage -s -- ${airlock}/bin/astra-airlock >/dev/null 2>&1"` (redirect kills cage/wlroots stderr flashing on tty1) |
| Airlock | `services.displayManager.airlock = { enable; syncDynamicScheme.enable; }`, `users.users.greeter.extraGroups = [ "video" "input" ]`, `services.seatd.enable = true` |
| Airlock NixOS fixes | tmpfiles: `d /usr/share`, `L+ /usr/share/wayland-sessions → ${sessionData.desktops}/share/wayland-sessions`, same for xsessions (Airlock hardcodes `/usr/share/*-sessions`); `L+ /var/cache/astra-airlock/avatars/imo → dotfiles/avatar.jpg`; `L+ /var/cache/astra-airlock/wallpapers/imo → /var/lib/mandara-login/wallpapers/imo.jpg`; overlay patches airlock (see below) |
| homed | `services.homed = { enable; settings.Home = { DefaultStorage = "luks"; DefaultFileSystemType = "btrfs"; }; }`; `services.userdbd.silenceHighSystemUsers = true`; oneshot `homed-user-setup` runs `homectl update imo --offline --member-of=wheel,networkmanager,video,audio,docker --shell=/run/current-system/sw/bin/zsh` |
| SSH | `services.openssh` password auth on, `PermitRootLogin = "no"` |
| Network | `networking.hostName = "giri"`, NetworkManager |
| Hardware | `hardware.graphics.enable`, `hardware.enableRedistributableFirmware`, `hardware.bluetooth.enable`, `zramSwap.enable` |
| DBus/GSettings | `programs.dconf.enable = true`; system packages `glib`, `gsettings-desktop-schemas`; `environment.sessionVariables.XDG_DATA_DIRS = [ "${pkgs.gsettings-desktop-schemas}/share/gsettings-schemas/${pkgs.gsettings-desktop-schemas.name}" ]` — so Mandara's `theme.sync_system` (`gsettings set org.gnome.desktop.interface color-scheme`) works and the portal serves it |
| Desktop | `programs.niri.enable`, `programs.mandara = { enable; binaryCache.enable; }`, `security.rtkit.enable`, `services.pipewire` |
| Tailscale | `services.tailscale = { enable; useRoutingFeatures = "client"; openFirewall = true; }` |
| GNOME preview | `services.gnome.sushi.enable = true` |
| nixpkgs | `nixpkgs.config.allowUnfree = true` (google-chrome, llm-agents) |
| nix | `nix.settings = { experimental-features = [nix-command flakes]; extra-substituters = [cache.numtide.com]; extra-trusted-public-keys = [...]; }` |
| systemPackages | sbctl, ghostty, nautilus, glib, gsettings-desktop-schemas, loupe, papers, mpv, google-chrome, zed-editor, `zenBrowser`, `heliumBrowser`, llmHarnesses: `pi`, `opencode2` |
| xdg defaults | `xdg.mime.defaultApplications`: `inode/directory`→Nautilus, `image/*`→Loupe, `application/pdf`→Papers, `video/*`→mpv, `text/html` + `x-scheme-handler/{http,https,about,unknown}`→`zen-beta.desktop` |
| fonts | `fonts.packages = [ maple-mono.NF ]`; `programs.zsh.enable` |
| state | `system.stateVersion = "25.11"` |

## hosts/giri/overlay.nix (applied to giriPkgs and giri system pkgs)

- `airlock = prev.airlock.overrideAttrs (old: { patches = old.patches ++ [ ./patches/airlock-userdb.patch ]; });`
- `niri = prev.symlinkJoin { name = "niri-patched"; paths = [ prev.niri ]; postBuild = "rm $out/bin/niri-session; substitute … 'systemctl --user import-environment' '… 2>/dev/null'; 'dbus-update-activation-environment --all' '… 2>/dev/null'; chmod +x"; passthru.providedSessions; meta = prev.niri.meta // { mainProgram = "niri"; }; }`
  (niri-session's deprecated no-arg `import-environment` printed a warning to tty1 before niri took DRM; patched without recompiling niri. `meta.mainProgram` is needed for `lib.getExe` in the HM niri module.)
- **The overlay is applied to `giriPkgs` in flake.nix too**, otherwise the HM profile
  installs an unpatched `~/.nix-profile/bin/niri-session` that shadows the system one.

## patches/airlock-userdb.patch

Airlock (1.3.0, Quickshell M3 greeter) hardcodes Arch paths and parses
`/etc/passwd` for users:
- sessions: fixed in NixOS config with `/usr/share/wayland-sessions` symlinks
- users: homed users are **not** in `/etc/passwd` → greeter showed fallback
  "greeter". Patch adds a QProcess call to
  `/run/current-system/sw/bin/userdbctl user --json=short` and adds entries with
  `disposition == "regular"` + non-nologin shell. **Gotcha**: for an *inactive*
  homed record the unprivileged `greeter` sees `uid: 0`, so filter on
  `disposition`, not uid.

## hosts/giri/impermanence.nix

- Custom rollback initrd unit (`rollback.service`, ordered after the
  `disk-main-root` device, before `sysroot.mount`): deletes `/root` btrfs subvol
  and snapshots `root-blank` → `root` on every boot (source of the UI-less
  ephemeral root; **`root-blank` must exist** — created right after install).
- `boot.initrd.supportedFilesystems = [ "btrfs" ]`; `/persist` neededForBoot.
- `environment.persistence."/persist" = { hideMounts = true; directories = [...]; files = [...]; }`:
  - directories: `/var/lib/nixos` (uid/gid map — MUST persist), `/var/log`,
    `/var/lib/systemd` (homed local records, random seed), `/var/lib/NetworkManager`,
    `/etc/NetworkManager/system-connections`, `/var/lib/bluetooth`,
    `/var/lib/AccountsService`, `/var/lib/private`, `/var/lib/tailscale`,
    `{ directory = "/var/lib/mandara-login"; mode 0755 }`,
    `{ directory = "/var/lib/mandara-login/wallpapers"; mode 1777 }`, `/root/.ssh`
  - files: `/etc/machine-id`, `/etc/ssh/ssh_host_ed25519_key{,.pub}`, `/etc/adjtime`
  - `/home` is a separate persistent btrfs subvol (homed image lives there)
- Docker: `virtualisation.docker = { enable; storageDriver = "btrfs";
  daemon.settings.data-root = "/persist/var/lib/docker"; }` + `docker-compose`,
  `docker-buildx`, tmpfiles dir.
- ⚠ See `CAVEATS.md`: **`/var/lib/sbctl` is not in the persistence list**; it
  survives because it is present when `root-blank` is snapshotted. Consider
  persisting it explicitly.

## hosts/giri/filesystems.nix

Explicit `fileSystems.*` for the existing CF-FV1 NVMe (this replaced the old
`disko.nix`; **disko input/module was removed** — it only generated these
mounts, and the real install does mkfs/mount manually):
- `/dev/disk/by-partlabel/disk-main-root` (btrfs, `compress=zstd,noatime`):
  `/` (`subvol=/root`), `/nix` (`subvol=/nix`), `/persist` (`subvol=/persist`),
  `/home` (`subvol=/home`). NixOS adds `x-initrd.mount` automatically to `/`,
  `/nix`, `/persist` (stage-1) — don't write it by hand (it gets duplicated).
- `/dev/disk/by-partlabel/disk-main-ESP` vfat → `/boot` (`umask=0077`).
- `nvme0n1p3` **NTFS "Data" (452.9 G) is deliberately not referenced** → never
  touched by the config/install. An earlier disko config recreated a GPT over
  the whole disk (would have wiped it) — never add partitioning again.
- Partlabels are set once, manually, in the installer:
  `sgdisk -c 1:disk-main-ESP -c 4:disk-main-root /dev/nvme0n1`.
- no LUKS (plain btrfs; user wants easy resize/dual-boot later). Encryption =
  systemd-homed LUKS2 image `/home/imo.home` only.

## modules/home/linux.nix (giri HM)

- `home.packages`: `psmisc, gvfs, binutils, incus, wl-clipboard, playerctl, brightnessctl`
  (everything portable is in `common.nix`).
- `home.file`: `.config/gtk-4.0/gtk.css` ← `dotfiles/gtk-4.0/gtk.css` (store symlink!),
  `.face`/`.face.icon` ← `dotfiles/avatar.jpg`, `Pictures/Wallpapers/bg.jpg` ←
  `dotfiles/bg.jpg`, `.local/bin/opencode` → mkOutOfStoreSymlink
  `/run/current-system/sw/bin/opencode2`.
- `wayland.windowManager.niri` (HM module): `enable`, xkb us, gaps 8, `prefer-no-csd`,
  keybinds (`Super+Return` fullscreen-window, `Super+D` mandara launcher,
  `Super+L` mandara lock, Ctrl+Super arrows, `Super+Shift+E` quit),
  `extraConfig`: include `/home/imo/.config/mandara/generated/niri.kdl`,
  `output "eDP-1" { scale 1.25 }`, `output "Virtual-1" { mode "2160x1440@60.007" scale 1.25 }` (VM artifact — drop `Virtual-1` on real hardware).
- `programs.mandara = { enable = true; systemd.enable = true; }`.
- `systemd.user.services.mandara-wallpaper` (oneshot, RuntimeAfter mandara.service,
  ExecStart is a `writeShellScript "mandara-defaults"`): waits for mandara, then
  - `mandara msg wallpaper current` → if `"path": null` → `mandara msg wallpaper set "$HOME/Pictures/Wallpapers/bg.jpg"` (only when unset!)
  - `mandara msg --json config get /apps/file_manager` → if `"data":""` →
    `mandara msg config set /apps/file_manager nautilus` (makes Studio's "Open
    folder" spawn nautilus directly; the portal OpenURI path rejects `file://`).
  The login HM user service also `systemctl --user start mandara-wallpaper.service`.

## modules/home/common.nix (shared darwin + linux)

- `home.packages`: `git, helix, file, unzip, zip, _7zz, tree, fd, ripgrep, htop,
  lsof, bc, xxd, dnsutils, pciutils, usbutils, whois, ffmpeg,
  imagemagick, fastfetch, nix-tree, nix-index, gcc, gnumake, pkg-config, mise,
  wakeonlan, obs-studio, maple-mono.NF, maple-mono.NF-CN` plus the
  original set: `aria2 bat btop cloudflared dive fzf glab glow grpcurl hey
  httpie iperf3 just jq matugen jwt-cli redis uv watch wget yt-dlp prettyping
  scrcpy`.
  - **clang is intentionally absent**: `clang-wrapper` and `gcc-wrapper` both
    ship `bin/c++` → HM buildEnv collision error.
  - **binutils is linux-only** (`modules/home/linux.nix`): `gcc-wrapper` already
    ships `strings/ar/nm/objdump/…`, so `binutils` in the same buildEnv collides
    on `bin/strings` (darwin). Linux keeps it for `readelf`/`elfedit`.
- `programs.direnv = { enable = true; nix-direnv.enable = true; }`.
- `programs.zsh` with oh-my-zsh plugins (docker, history-substring-search,
  zsh-autosuggestions, zsh-syntax-highlighting, fzf); `envExtra` guards
  `~/.cargo/env` with `[[ -f ]]`.
- `programs.starship`; `home.sessionPath = [ "$HOME/.local/bin/" ]`; `FZF_BASE`.
- `home.file`: dotfiles `.config/{ghostty/config,nvim,helix,tmux,containers,matugen/config.toml}`
  + `.local/bin/7z` → `${pkgs._7zz}/bin/7zz`.

## Mandara ↔ greeter wallpaper pipeline

1. Mandara config `[wallpaper] path` points to the current image (set via
   `mandara msg wallpaper set` / picker; persisted in `~/.config/mandara/config.toml`).
2. `wallpaper.share_with_login = true` (default) → Mandara writes a JPEG copy
   (≤2560×1600) to `/var/lib/mandara-login/wallpapers/<user>.jpg` (sticky 1777 dir;
   persisted via impermanence so the greeter can read it before `/home` unlocks).
3. Airlock reads `/var/cache/astra-airlock/wallpapers/<current user>`; our tmpfiles
   symlinks `…/wallpapers/imo → /var/lib/mandara-login/wallpapers/imo.jpg`.
4. Before the very first login that file doesn't exist → Airlock shows its own
   default background (acceptable). After first login it always follows Mandara.

## AirLlock / greeter details

- `~/.cache/mandara/themes` etc unused (app-theme `[integrations] gtk4/ghostty… = false`).
- Mandara dark/light: `[theme] mode`, `auto` (`manual|system|schedule`),
  `sync_system = true` (default) → `gsettings set org.gnome.desktop.interface
  color-scheme prefer-dark|prefer-light` → portal `org.freedesktop.appearance
  color-scheme` → GTK4/libadwaita, Qt6, Ghostty, browsers.
  (Worked only after adding `glib`+`gsettings-desktop-schemas` + XDG_DATA_DIRS
  schemas path + `programs.dconf.enable`.)
- Mandara's "Open folder" (Studio → wallpaper page) calls
  `session::open_uri` → portal `OpenURI` with a `file://` URI, which
  xdg-desktop-portal 1.22 rejects by design → fixed via `[apps] file_manager`
  (mandara then spawns it directly). Nautilus `ShowItems` path
  (`org.freedesktop.FileManager1`) works once nautilus installed.

## Darwin (`wono`) side

- `flake.nix` `configuration` module: `environment.systemPackages = [ pkgs.vim
  pkgs.omniwm ] ++ llmHarnesses darwin_ARM` (the shared `pi` + `opencode2` set),
  `nixpkgs.config.allowUnfree = true`, `nixpkgs.overlays = [ helixOverlay ]`.
- `hosts/wono/default.nix`: macOS defaults, sketchybar, launchd redis, homebrew
  brews/casks.
- `modules/home/darwin.nix` (imports `common.nix`): macOS zsh bits, fnm, orbstack,
  `~/.local/bin/{rex,php,opencode}` symlinks, omniwm settings seeding, matugen
  sketchybar template.
- Note: darwin gets `git`/CLT from macOS; `mise` now comes from nix on both
  (migrated from brew). `incus` and `ghostty` stay on brew/cask: nixpkgs marks
  both Linux-only. Everything else in `common.nix` is shared and builds on
  aarch64-darwin.
