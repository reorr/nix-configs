# STATE — where things stand

Updated: end of VM validation phase; `nixos` rebased onto `main` (omniwm → luau migration). **Real-machine install not started yet**
(user has the USB ready; runbook in `RUNBOOK-REAL-INSTALL.md`).

## Branch map

- `main` — original darwin (`wono`) config.
- `nixos` — adds `nixosConfigurations.giri` + shared home-manager split. This is
  the branch to build/install from.
- `nixos-docs` — `nixos` + this `docs/` directory.

## Commits on `nixos` (oldest → newest, all verified in the VM unless noted)

| Commit | What |
|---|---|
| `16d87fd` | NixOS host `giri` (disko, lanzaboote, impermanence, niri, mandara, homed…) |
| `8604316` | Share home-manager config between darwin and linux (`modules/home/{common,darwin,linux}.nix`) |
| `9c7fd20` | Fix KDL comment syntax (`//`) in niri extraConfig |
| `9a2481a` | Keep virtio initrd modules for VM testing |
| `4b76129` | Add VM virtio output mode (`video=…` + `output "Virtual-1"`) |
| `bef9551` | niri Virtual-1 exact refresh `2160x1440@60.007` |
| `fae917f` | Drop LUKS from disko (plain btrfs); greetd + Plymouth mikuboot seamless boot |
| `12a1d26` | systemd-homed encrypted home + greetd/tuigreet password login; HM standalone |
| `8f2f0bf` | `hosts/giri/CAVEATS.md` (design caveats, incl. two open config bugs) |
| `a10b019` | Quiet boot (`consoleLogLevel = 0`, etc.), Tailscale, `enableRedistributableFirmware` |
| `2ca4e59` | Rice tuigreet greeter (later replaced), revert i915/virtio_gpu in initrd |
| `d042327` | Replace tuigreet with **Airlock** (Quickshell M3 greeter) under cage |
| `cb2a2bc` | No console text flash on greeter↔session transitions (zshenv guard, greeter redirect, niri-session patch) |
| `5a9ad4f` | Default avatar + wallpaper from `dotfiles/{avatar,bg}.jpg` |
| `c6b64e9` | Mandara wallpaper ↔ greeter bridge; default wallpaper only when unset |
| `16d77ce` | Install nautilus (`org.freedesktop.FileManager1`) |
| `abe2165` | Make Mandara Studio "Open folder" work (`[apps] file_manager = nautilus`) |
| `80951ae` | Default apps (loupe/papers/mpv), browsers (zen/helium/chrome), zed, llm-agents (pi + opencode) |
| `86aa835` | Share CLI basics + dev toolchain with darwin; **helix from main** via overlay; bluetooth, sushi, `lanzaboote.configurationLimit = 3` |
| `4c0fa1a` | gsettings/dconf/schemas so Mandara `theme.sync_system` drives the portal color-scheme |
| `86aab6a` | Refactor: share llm-agent harness set between darwin and giri (`llmHarnesses` = `pi` + `opencode2`; darwin drops claude-code/antigravity-cli/amp/t3code/t3code-desktop). **Not yet VM-verified.** |
| `420a6b7` | Pin helix flake input to `ffcec2ed` (was floating on `main`; reproducible builds). **Not yet VM-verified.** |
| `a4cbb49` | Drop `binutils` from shared home (collides with `gcc-wrapper` `bin/strings` on darwin); keep in linux.nix for `readelf`/`elfedit`. **Not yet VM-verified.** |
| `a665995` | Migrate brew pkgs to nix: `mise`/`wakeonlan`/`obs-studio`/`maple-mono` → common.nix; `incus` → linux.nix (Linux-only); drop `lsusb`. **Not yet VM-verified.** |
| `0fbc100` | **disko is now non-destructive**: keep the GPT, keep the NTFS "Data" partition (`nvme0n1p3`); only p1 (ESP 3 G) + p4 (btrfs 498 G) are reformatted, addressed by PARTLABEL (`disk-main-ESP` / `disk-main-root`). Real install runbook updated (manual mkfs/mount instead of `disko --mode destroy`). |
| `695fd27` | **Drop disko entirely**: replace `hosts/giri/disko.nix` with `hosts/giri/filesystems.nix` (explicit `fileSystems.*`, identical definitions; NixOS adds `x-initrd.mount` itself). Remove disko input/flake-lock/module. Verified: `config.fileSystems` identical, toplevel drvPath unchanged. **Not re-installed in VM** (no runtime change). |

## Verified working in the VM (final state, `4c0fa1a`; `0fbc100` only changed disko/install steps — evaluated, not VM-verified end-to-end)

Boot (gl VM): Lanzaboote → Plymouth mikuboot (quiet, no console text) → **Airlock**
greeter (avatar `imo` from repo, blurred wallpaper from mandara's shared
`/var/lib/mandara-login/wallpapers/imo.jpg`, session picker "Niri") → password →
**niri + Mandara** → Home-Manager activation via user service.

Also verified:
- systemd-homed unlocked by login password via PAM; SSH login works (unlocks home)
- root login disabled; `wheel` sudo with password works
- Docker (btrfs driver, `data-root=/persist/var/lib/docker`, survives reboot)
- Impermanence: `/` resets from `root-blank` each boot
- Tailscale: service active, state persisted `/persist/var/lib/tailscale`
- Mandara: wallpaper set/persist, picker directory, `share_with_login`, Studio
  "Open folder" → spawns nautilus via `[apps] file_manager`, `theme mode`
  light/dark → gsettings `color-scheme` + portal `org.freedesktop.appearance`
  (light → `v v u 2`, dark → `v v u 1`)
- default apps via `xdg.mime.defaultApplications`: image/* → Loupe, pdf →
  Papers, video/* → mpv, inode/directory → Nautilus, http/https/text/html → Zen
- binaries: `git`, `hx` 25.07.1 (ffcec2ed, pinned helix), `7z`/`7zz`, `zeditor`
  (zed-editor), `zen-beta`, `helium`, `google-chrome`, `loupe`, `papers`, `mpv`,
  `nautilus`, `sushi` (D-Bus `org.gnome.NautilusPreviewer`), `pi`, `opencode`
  (symlink to `opencode2`), `direnv` (+ nix-direnv), `gcc`, `make`, `pkg-config`,
  `bluetoothctl`, `gsettings`, `wl-copy`, `grim`/`slurp` NOT installed
- darwin config still evaluates: `darwin-system-…drv` (`nix eval
  .#darwinConfigurations.wono.system.drvPath`)

Boot timings: VM ~6 s (kernel 0.5 + initrd 2.7 + userspace 2.7). Real hardware:
firmware alone measured **17.2 s** (TPM log) + loader 1.4 s + kernel 11.5 s (incl.
LUKS passphrase typing) + userspace 2.8 s = 32.9 s on the current Arch install.

## Not done / next steps

1. **Real-machine install** — see `RUNBOOK-REAL-INSTALL.md`. Pre-flight: back up
   `/var/lib/sbctl`, NTFS "Data" partition is preserved by the non-destructive install, USB ready.
2. **First boot user creation** — fresh installs should get the systemd-homed
   first-boot wizard (`ConditionFirstBoot`), but in the VM it never prompted
   (state pollution). `RUNBOOK-REAL-INSTALL.md` has the fallback (`homectl create`
   from a root console with a temp root password). After creating, re-snapshot
   `root-blank` without the temp password.
3. Optional polish (not blocking):
   - Remove VM artifacts from `hosts/giri/default.nix` after real install:
     `video=Virtual-1:2160x1440@60` kernelParam, `virtio_*`/`sr_mod` initrd modules,
     `output "Virtual-1"` in `modules/home/linux.nix`.
   - Persist `/var/lib/sbctl` explicitly (currently it lives in `root-blank`
     because it's there at snapshot time — works, but fragile; see `CAVEATS.md`).
   - SOPS/sops-nix for secrets (user wants to learn it later).
   - Mandara app-theme integrations (`[integrations] gtk4/ghostty = false` now):
     to get mandara palette in GTK/ghostty, not just light/dark, enable in
     Mandara and make `~/.config/gtk-4.0/gtk.css` a real file (not HM symlink).
   - `tailscale up` authentication (interactive) on the real machine.
   - `mise` tool config (`~/.config/mise/config.toml` on Arch has go/herdr/node/uv;
     not in dotfiles).
   - Firmware POST tuning in BIOS (Fast Boot, disable PXE etc.) — 17 s is the
     boot floor.
4. `nixos-docs` branch should be kept in sync when `nixos` changes (merge/rebase +
   update these docs).

## Useful commands

```bash
# eval / build giri toplevel (host is Arch, nix installed)
cd ~/Projects/reorr/nix-configs
nix build --extra-experimental-features 'nix-command flakes' \
  --option extra-substituters https://cache.numtide.com \
  --option extra-trusted-public-keys 'niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g=' \
  '.#nixosConfigurations.giri.config.system.build.toplevel' --no-link --print-out-paths

# eval darwin only (don't build)
nix eval --extra-experimental-features 'nix-command flakes' --raw \
  '.#darwinConfigurations.wono.system.drvPath'

git push origin nixos nixos-docs
```

The numtide cache options are needed for `llm-agents` (pi, opencode2) to avoid
compiling from source; also configured in the flake's `nixConfig` and
`nix.settings` on giri.
