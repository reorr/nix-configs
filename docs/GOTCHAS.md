# GOTCHAS — bug log & fixes (read before debugging)

Everything below actually happened during VM validation. Order roughly by area.

## NixOS 27.05 / boot / Lanzaboote

- `boot.initrd.systemd.enable` was removed on 27.05 — systemd stage-1 is mandatory.
- **Lanzaboote needs the sbctl keys in the target before `nixos-install`**
  (`/mnt/var/lib/sbctl/keys/...`). Fresh disk → `Failed to read public key from
  /var/lib/sbctl/keys/db/db.pem` (install fails at bootloader stage). Restore keys first.
- **Always inspect `nixos-install` output** — don't pipe to `tail -2` and assume success.
  In the VM a run failed at the Lanzaboote step: ESP had UKIs but `efibootmgr` had
  no Linux entry → firmware dropped into its setup menu. Re-running
  `nixos-install --system <toplevel>` fixed it ("Successfully installed Lanzaboote").
- **Profile/ESP accumulation**: Lanzaboote's install creates a UKI for *every* system
  generation in `/nix/var/nix/profiles/system-*-link` (one VM install had 27 gens →
  ~160 MB on the 512 MB ESP, several duplicated `initrd-*.efi` ~48 MB each). Fix:
  `boot.lanzaboote.configurationLimit = 3;` (+ when pruning manually, delete old
  `system-*-link` and keep the newest UKI + its referenced
  `EFI/nixos/{kernel,initrd}-*.efi`; `sort -V` for gens, never lexicographic).
- `boot.consoleLogLevel = 0` — NixOS appends its own `loglevel=` (default 4) **after**
  `kernelParams`, so `loglevel=0` in `kernelParams` is overridden. `quiet` alone
  isn't enough for a text-free boot.
- **Do not load i915/virtio_gpu in the initrd** for Plymouth: Plymouth then renders
  on the CPU (initrd 2.8 s → 6.2 s, userspace 2.7 s → 9.6 s) and in the VM cage/Plymouth
  never handed the VT back to tuigreet. EFI framebuffer + quiet params are enough.
- `systemd-homed` firstboot wizard: gated on `ConditionFirstBoot=yes`, which a
  persisted `/etc/machine-id` suppresses. In the VM (persisted machine-id + old
  `/home/imo` + stale homed records `/persist/var/lib/systemd/home/*`) it *started
  but exited instantly* and created nothing; after deleting all of machine-id,
  `/home/*`, homed records, adding `console=tty0`, it still never prompted in the
  VM. Works/has not been proven on a truly fresh machine — hence the fallback in
  `RUNBOOK-REAL-INSTALL.md`.
- Root password via `users.users.root.hashedPassword` is ignored with default
  `users.mutableUsers = true` when `/etc/shadow` already exists (root:!). Temp
  workaround used in VM: `users.mutableUsers = false;` + hashedPassword (then
  revert), or patch `/etc/shadow` directly.
- `-no-reboot` in launch.sh → `systemctl reboot` in the guest kills QEMU; relaunch.
- **Graceful shutdown matters**: hard-killing QEMU left a 0-byte
  `/var/lib/mandara-login/wallpapers/imo.jpg` (mandara's share write in flight).
  Use `sync; poweroff` inside the guest when testing persistence.

## btrfs / impermanence / disko

- **Never define a whole-disk GPT in disko for this machine**: the original
  `hosts/giri/disko.nix` recreated the GPT over the whole NVMe → would wipe the
  NTFS "Data" partition (`nvme0n1p3`, 452.9 G, used by the user). Current config
  lists only p1 (ESP) + p4 (root) as `disk` entries with filesystem content
  (`type = "disk"; device = "/dev/disk/by-partlabel/…"; content = { type =
  "filesystem"/"btrfs" … }`) — disko `disk`→filesystem content formats just
  that device; `--mode destroy` is not defined for it, and p3 isn't mentioned
  at all. Partition labels are set with `sgdisk -c 1:disk-main-ESP -c
  4:disk-main-root /dev/nvme0n1` (p3 entry/PARTUUID untouched).

- `/etc/machine-id` present in `/mnt` at install time breaks impermanence's
  machine-id handling — it gets fixed on first boot (moved to
  `/persist/etc/machine-id`, 0-byte in root). Keep `/persist/etc/machine-id`.
- VM `root-blank` snapshot originally included btrfs subvols `/tmp`, `/var/tmp`,
  `srv`, `var/lib/{portables,machines}` → EPERM on rollback → dbus-broker failed.
  Those must be plain dirs (1777) in `root-blank` (check `/btrfsmnt/root`).
- `root-blank` must exist before first boot (rollback unit snapshots it over `/root`
  on every boot). Snapshot it right after install; if you change `/etc/shadow`
  etc. post-install, **re-snapshot `root-blank`** or the change is wiped on boot.
- Cleanup on ESP must `sort -V` (gen-10 vs gen-2), and must keep the
  `EFI/nixos/kernel-*.efi` + `initrd-*.efi` that the kept UKI references (they are
  shared/deduped by hash across gens).
- `/var/lib/sbctl` is **not** in the impermanence list; it survives because it's
  present when `root-blank` is snapshotted. Fragile — consider persisting.

## systemd-homed

- Home-Manager **NixOS module** can't be used: it writes `users.users.imo.*`
  (passwd entry shadows homed user, assertions) and activates HM at boot when the
  home doesn't exist. → standalone `homeConfigurations."imo"` + systemd **user**
  service at login.
- That user service needs `path = [ config.nix.package pkgs.bash pkgs.coreutils ]`
  — otherwise `nix-env`/`readlink` missing → `home-manager.service` fails (status 127).
- Homed user appears as `getent passwd imo` (NSS) but **not** in `/etc/passwd`,
  and `getent passwd` enumeration doesn't list it. `userdbctl user --json=short`
  does (as unprivileged `greeter` too) — but for an *inactive* homed record the
  unprivileged view has **`uid: 0`**; filter on `disposition == "regular"` + shell.
- Homed unlock on SSH login works via PAM (`pam_systemd_home`). `homectl
  deactivate imo` refuses while any session uses it.
- `homectl update imo --offline --member-of=… --shell=…` in `homed-user-setup`
  oneshot (runs each boot, harmless).
- Root SSH login disabled (`PermitRootLogin = "no"`); root's shadow entry is `!`.

## Niri / niri-session

- KDL comments must be `//` (a `#` comment made niri config validation fail).
- `output "Virtual-1" { mode "2160x1440@60.007"; }` — needs the exact refresh
  string (60.007), plain 60 fails.
- `niri-session` calls `systemctl --user import-environment` (no args) → systemd
  260+ deprecation warning **printed on tty1** before niri takes DRM. Patched
  with `substituteInPlace` via `symlinkJoin` (`niri-patched`), redirecting those
  calls to `2>/dev/null`. **The overlay must also apply to `giriPkgs`** (used by
  HM), else `~/.nix-profile/bin/niri-session` (HM's niri) shadows the patched
  system one and the warning persists. `symlinkJoin` drops `meta.mainProgram` →
  set `meta = prev.niri.meta // { mainProgram = "niri"; }` for `lib.getExe`.
- `~/.zshenv` `envExtra` sourced missing `~/.cargo/env` → error on every shell;
  guard with `[[ -f … ]]` (was in `common.nix`).

## greetd / Airlock greeter

- greetd connects greeter/session stdio to tty1 → any stderr before the compositor
  takes DRM is visible text. Fixes: redirect greeter command
  (`cage -s -- astra-airlock >/dev/null 2>&1`), silence niri-session, fix zshenv.
- Don't use `services.greetd.useTextGreeter = true` with Airlock (sets TTYPath etc.
  for TUI greeters); set `default_session.command` yourself with `lib.mkForce`
  (airlock module provides a default command via mkDefault).
- Airlock hardcodes `/usr/share/wayland-sessions` + `/usr/share/xsessions` →
  tmpfiles symlinks to `config.services.displayManager.sessionData.desktops`.
- Airlock user discovery parses `/etc/passwd` → homed user missing → fallback
  "greeter". `patches/airlock-userdb.patch` adds `userdbctl user --json=short`.
- cage needs DRM/input: `users.users.greeter.extraGroups = [ "video" "input" ]`,
  and `services.seatd.enable = true` (greeter has no logind session; libseat needs
  seatd).
- Airlock avatar: `/var/cache/astra-airlock/avatars/<user>`; wallpaper:
  `/var/cache/astra-airlock/wallpapers/<user>`; both under ephemeral `/var/cache`
  → linked via tmpfiles each boot.
- Greeter transitions: the `niri → greeter` way also flashes text if cage logs to
  the VT (redirect handles it).

## Mandara

- "Open folder" in Studio (wallpaper page → `wallgen_page::reveal`) calls
  `session::open_uri` → portal `org.freedesktop.portal.OpenURI.OpenURI` with a
  `file://` URI. xdg-desktop-portal 1.22 logs `Not handling file uri …` /
  `content-type couldn't be fetched` → response code 2 → nothing happens.
  Workaround: set `[apps] file_manager = "nautilus"` (mandara then spawns it
  directly via `preferred_argv`). Other buttons use
  `org.freedesktop.FileManager1.ShowItems` — needs a file manager installed
  (nautilus ships the D-Bus service).
- Mandara writes `[wallpaper] path = "…"` into `~/.config/mandara/config.toml`.
  Using `mandara msg config set` is live-reloaded.
- `share_with_login = true` (default) copies current wallpaper to
  `/var/lib/mandara-login/wallpapers/<user>.jpg` (mode 1777 sticky dir; mandara
  only writes if dir exists & writable; atomically renames). Persist that dir via
  impermanence so the greeter can show it before homed unlocks.
- Mandara yellow "dark/light" switch didn't affect other apps because
  `theme.sync_system` runs `gsettings` — which was **not installed** and no
  compiled GSettings schemas were on `XDG_DATA_DIRS`. Fix: `programs.dconf.enable`,
  `glib` + `gsettings-desktop-schemas` in **system** packages, and
  `environment.sessionVariables.XDG_DATA_DIRS +=
  ${pkgs.gsettings-desktop-schemas}/share/gsettings-schemas/${name}` (compiled
  `gschemas.compiled` lives there; `glib-compile-schemas` itself is in glib's
  `dev` output so NixOS's system-path compile doesn't help by itself).
- `[integrations] gtk4/ghostty/… = false` by default → mandara doesn't write
  palette files for apps. Enabling gtk4 would also need
  `~/.config/gtk-4.0/gtk.css` to be a **regular writable file** (it's a HM store
  symlink today) — mandara appends an `@import url(…)`.
- Mandara CLI: `mandara msg [--json] <cmd>`; `mandara msg config get/set <json-pointer> <value>`;
  `mandara msg theme mode dark|light`; `mandara msg wallpaper current|set|random|picker …`.

## Package / build gotchas

- `gcc` + `clang` in the same HM `home.packages` → buildEnv error:
  `two given paths contain a conflicting subpath …/bin/c++`. Keep `gcc` only.
- `gcc` + `binutils` in the same HM `home.packages` → buildEnv error on darwin:
  `…/gcc-wrapper-*/bin/strings` vs `…/binutils-wrapper-*/bin/strings` (gcc-wrapper
  already ships the binutils tools). `binutils` stays in `linux.nix` for
  `readelf`/`elfedit`; darwin gets the rest from `gcc-wrapper`.
- `_7zz` installs only `7zz` → HM symlink `~/.local/bin/7z` → `${pkgs._7zz}/bin/7zz`.
- `llm-agents` must **not** follow nixpkgs (`inputs.nixpkgs.follows`) or the
  Numtide binary cache misses and things like `codex` compile from source
  (t3code depends on codex). Current giri set: `pi`, `opencode2` only.
- helix (pinned to `ffcec2ed` via the flake URL) has no binary cache → ~10 min
  build (tree-sitter grammars + helix-unwrapped); done once locally, again when
  the pin changes. The `helixOverlay` must be applied to both `giriPkgs` and darwin.
- `nix copy --to file://cache` copies the closure only if all deps exist in the
  local store; verify with `nix path-info -r $T` vs `cache/*.narinfo`. When
  piping long nix output through `head` over a serial socket, SIGPIPE can kill
  the copy — avoid.
- VM closure cache + 9p: mount at `/cache` (not `/mnt/cache`);
  `nix copy --from file:///cache --no-check-sigs --to 'local?root=/mnt' $TOPL`.
- `swtpm` needs `--flags not-need-init` (and persisted `tpm/` dir).
- `screendump` fails in QEMU when `gl=on`; non-GL boot (virtio-vga) can't render
  niri (no GL) — only good for greeter/tty screenshots. For niri use its own
  screenshot via SSH.
- The pinned helix (overlay from the helix flake) reports version `25.07.1`
  (same number as nixpkgs) at commit `ffcec2ed` — don't "fix" the version number.
- `nix eval .#darwinConfigurations.wono.system.drvPath` is the quick way to
  check darwin still evaluates after shared (common.nix) changes.
