# giri NixOS migration — docs & agent handoff

This branch (`nixos-docs`) documents everything that was learned while turning the
Panasonic CF-FV1 laptop (**giri**, currently running Omarchy/Arch) into a
single-boot NixOS machine with **niri + Mandara + Airlock greeter + systemd-homed +
ephemeral root + Secure Boot (Lanzaboote)** — validated end-to-end in a QEMU VM.

The actual configuration lives on the **`nixos`** branch (forked from `main`);
this branch is the same code plus `docs/`. Read `STATE.md` first, then the
document that matches your task.

## Files

| File | What's in it |
|---|---|
| [`STATE.md`](STATE.md) | Current status, commit map, what's verified, what remains (real install), open items |
| [`ARCHITECTURE.md`](ARCHITECTURE.md) | How the giri config works (every subsystem, file, service, patch) + darwin sharing |
| [`VM-LAB.md`](VM-LAB.md) | The QEMU test lab: scripts, install cycle, sockets, serial drivers, workflow rules |
| [`RUNBOOK-REAL-INSTALL.md`](RUNBOOK-REAL-INSTALL.md) | Step-by-step plan for wiping the real laptop and installing NixOS |
| [`GOTCHAS.md`](GOTCHAS.md) | Every bug found during VM work + its fix (read before debugging!) |
| [`PREFERENCES.md`](PREFERENCES.md) | User decisions, conventions, do-nots (so you don't re-litigate them) |

Existing docs on the `nixos` branch:
- `hosts/giri/README.md` — short architecture + post-install `homectl create`
- `hosts/giri/CAVEATS.md` — drawbacks & caveats of the design (homed, impermanence, no LUKS)

## Quick orientation

- **Repo**: `github.com/reorr/nix-configs` — branch `nixos` (NixOS + still-working
  `wono` darwin config) and `main`. Working copy on the Arch host:
  `/home/imo/Projects/reorr/nix-configs`.
- **The real machine *is* the current Arch host** (`hostname giri`, Panasonic
  CF-FV1, i5-1145G7, Iris Xe, 16 GB, NVMe `ADATA SX8200PNP_2N162LA984X1` —
  `/dev/disk/by-id/nvme-ADATA_SX8200PNP_2N162LA984X1`, panel eDP-1 2160×1440).
- **VM lab** (not in repo, disposable):
  `/home/imo/Projects/reorr/nixos-giri/vm/` — uses `giri.qcow2`, `closure-cache/`,
  a NixOS minimal ISO and swtpm TPM. See `VM-LAB.md`.
- **Goal state**: NixOS on the laptop only (Omarchy wiped), Secure Boot still
  enabled with the keys already enrolled by Omarchy, systemd-homed encrypted
  home, ephemeral root (btrfs `root-blank` rollback), Docker persistent data on
  `/persist`, niri + Mandara, Airlock greeter, Plymouth mikuboot, quiet boot.

## Rules that matter when continuing

1. **Verify in the VM before committing** — the workflow has been: build
   toplevel → `nix copy` closure to `vm/closure-cache` → install into VM →
   reboot → check → commit + push (see `VM-LAB.md`).
2. **Never fabricate** status: say what was actually run/verified.
3. **Keep both `install`-time and runtime working**: HM for giri is **standalone**
   (`homeConfigurations."imo"`), not the NixOS home-manager module — because
   homed owns the user. Do not re-add `users.users.imo` (see `ARCHITECTURE.md`).
4. **Ask before destructive actions on the real host** (disk wipe, BIOS changes,
   Secure Boot). The real install hasn't happened yet (until `STATE.md` says so).
5. Push to both `nixos` and `nixos-docs` when changing code/docs (keep this
   branch rebased/merged with `nixos`).
