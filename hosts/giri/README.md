# giri — Panasonic CF-FV1 (NixOS)

niri + Mandara, Secure Boot (Lanzaboote), plain btrfs (no LUKS), ephemeral
root (impermanence + btrfs rollback), **systemd-homed** encrypted home,
greetd + Airlock (Material 3 Quickshell design greeter) login, Plymouth (mikuboot).

## One-time setup after the first boot

The user `imo` is managed by **systemd-homed** — there is no `users.users.imo`
in the NixOS config. Create the encrypted home once:

```bash
# On first boot the systemd-homed first-boot wizard may prompt on the console.
# If it does not, root is locked (installed with --no-root-passwd), so use the
# runbook fallback: set a temp root password AND bake it into the root-blank
# snapshot first (docs/RUNBOOK-REAL-INSTALL.md), then run:
homectl create imo \
  --storage=luks --fs-type=btrfs --luks-discard=on -P \
  --shell=/run/current-system/sw/bin/zsh \
  --member-of=wheel,networkmanager,video,audio,docker
```

Then log in at the Airlock prompt (username `imo` + the password you set).

## How it fits together

- `hosts/giri/filesystems.nix` — explicit `fileSystems` for the existing
  partitions (ESP `disk-main-ESP` → `/boot`; plain btrfs `disk-main-root` →
  subvols `root/nix/persist/home`; no LUKS). The GPT is not repartitioned:
  the NTFS "Data" partition (`nvme0n1p3`) is left untouched. Formatting and
  mounting during install are manual — see `docs/RUNBOOK-REAL-INSTALL.md` on
  the `nixos-docs` branch. (disko was dropped.)
- `hosts/giri/impermanence.nix` — wipes `/` from the `root-blank` snapshot on
  every boot; `/persist` holds the state worth keeping (incl. docker data-root).
  `root-blank` is created right after install:
  `btrfs subvolume snapshot /btrfsmnt/root /btrfsmnt/root-blank`.
- `hosts/giri/default.nix` — boot (Lanzaboote, plymouth + mikuboot, greetd +
  Airlock under cage), systemd-homed, and a systemd **user** service that runs
  the Home-Manager activation at login (the homed home only exists while
  logged in). `hosts/giri/patches/airlock-userdb.patch` teaches Airlock's user
  discovery about userdb (homed users aren't in `/etc/passwd`).
- `flake.nix` — Home Manager is a **standalone** `homeConfigurations."imo"`
  (not the NixOS `home-manager.users` module, which would add `users.users.imo`
  and clash with the homed account).
