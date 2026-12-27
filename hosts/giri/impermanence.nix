{ pkgs, utils, ... }:

let
  rootDevice = "/dev/disk/by-partlabel/disk-main-root";
in
{
  # ── Ephemeral root ─────────────────────────────────────────────────────────
  # Every boot: throw away the /root btrfs subvolume and restore the pristine
  # snapshot "root-blank" (taken once, after the first install — see runbook).
  boot.initrd.systemd.services.rollback = {
    description = "Roll back the Btrfs root subvolume to a pristine snapshot";
    wantedBy = [ "initrd.target" ];
    before = [ "sysroot.mount" ];
    unitConfig.DefaultDependencies = "no";
    requires = [ "${utils.escapeSystemdPath rootDevice}.device" ];
    after = [ "${utils.escapeSystemdPath rootDevice}.device" "local-fs-pre.target" ];
    serviceConfig.Type = "oneshot";
    path = [ pkgs.btrfs-progs pkgs.coreutils pkgs.util-linux ];
    script = ''
      set -e
      mkdir -p /btrfs_tmp
      mount -o subvol=/ ${rootDevice} /btrfs_tmp
      btrfs subvolume delete -R /btrfs_tmp/root
      btrfs subvolume snapshot /btrfs_tmp/root-blank /btrfs_tmp/root
      umount /btrfs_tmp
    '';
  };

  boot.initrd.supportedFilesystems = [ "btrfs" ];

  # /persist must be mounted before activation so impermanence can bind-mount
  # the persisted paths into the fresh /.
  fileSystems."/persist".neededForBoot = true;

  # ── What survives a reboot ─────────────────────────────────────────────────
  # Everything NOT listed here is gone after reboot (by design).
  environment.persistence."/persist" = {
    hideMounts = true;
    directories = [
      "/var/lib/nixos"          # UID/GID map — MUST be persisted or ownership breaks
      "/var/log"
      "/var/lib/systemd"        # random seed, timers, etc.
      "/var/lib/NetworkManager"
      "/etc/NetworkManager/system-connections"
      "/var/lib/bluetooth"
      "/var/lib/AccountsService"
      "/var/lib/private"        # systemd DynamicUser state
      "/var/lib/tailscale"      # tailscaled node key / state
      # mandara.share_with_login writes the current wallpaper here as
      # <user>.jpg (sticky 1777) so the greeter can show it before /home is
      # unlocked
      { directory = "/var/lib/mandara-login"; user = "root"; group = "root"; mode = "0755"; }
      { directory = "/var/lib/mandara-login/wallpapers"; user = "root"; group = "root"; mode = "1777"; }
      "/root/.ssh"
    ];
    files = [
      "/etc/machine-id"
      "/etc/ssh/ssh_host_ed25519_key"
      "/etc/ssh/ssh_host_ed25519_key.pub"
      "/etc/adjtime"
    ];
  };

  # ── Docker — persistent state on /persist ──────────────────────────────────
  # Docker keeps images, containers, networks AND named volumes under data-root.
  # Pointing data-root at /persist makes all of it survive the root wipe, so
  # database containers (postgres, redis, …) keep their data across reboots.
  virtualisation.docker = {
    enable = true;
    storageDriver = "btrfs";
    daemon.settings = {
      data-root = "/persist/var/lib/docker";
    };
  };

  # Team tooling: `docker compose` + `docker buildx` plugins
  environment.systemPackages = with pkgs; [ docker-compose docker-buildx ];

  # data-root dir must exist before dockerd starts
  systemd.tmpfiles.rules = [
    "d /persist/var/lib/docker 0710 root root -"
  ];

}
