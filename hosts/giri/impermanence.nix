{ lib, pkgs, utils, ... }:

let
  rootDevice = "/dev/nvme0n1p4";

  # Tiny static helper replaces btrfs-progs/coreutils/util-linux in the initrd.
  rollback = pkgs.pkgsStatic.stdenv.mkDerivation {
    pname = "giri-rollback";
    version = "1";
    dontUnpack = true;
    buildInputs = [ pkgs.linuxHeaders ];
    buildPhase = ''$CC -O2 -static -Wall -o rollback ${./rollback.c}'';
    installPhase = ''install -Dm755 rollback $out/bin/rollback'';
  };
  # Single-process replacement for impermanence's 26 bash + helper spawns.
  persistInit = pkgs.pkgsStatic.stdenv.mkDerivation {
    pname = "giri-persist-init";
    version = "1";
    dontUnpack = true;
    buildPhase = ''$CC -O2 -static -Wall -o persist-init ${./persist-init.c}'';
    installPhase = ''install -Dm755 persist-init $out/bin/persist-init'';
  };
  persistSpecs = pkgs.writeText "giri-persist-specs" ''
    /var root root 0755
    /var/lib root root 0755
    /etc root root 0755
    /etc/NetworkManager root root 0755
    /var/lib/mandara-login root root 0755
    /var/lib/sbctl root root 0700
    /var/cache root root 0755
    /root root root 0755
    /root/.cache root root 0755
    /var/lib/nixos root root 0755
    /var/log root root 0755
    /var/lib/systemd root root 0755
    /var/lib/NetworkManager root root 0755
    /etc/NetworkManager/system-connections root root 0755
    /var/lib/bluetooth root root 0755
    /var/lib/AccountsService root root 0755
    /var/lib/private root root 0755
    /var/lib/tailscale root root 0755
    /var/lib/mandara-login/wallpapers root root 1777
    /var/cache/astra-airlock greeter greeter 0755
    /root/.ssh root root 0755
    /root/.cache/nix root root 0700
    /etc/ssh root root 0755
  '';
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
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "/bin/rollback";
    };
  };

  boot.initrd.systemd.extraBin.rollback = "${rollback}/bin/rollback";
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
      "/var/lib/sbctl"          # Lanzaboote/Secure Boot signing keys — MUST survive root wipe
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
      # Airlock greeter settings + synced Mandara dynamic scheme (plaintext
      # colors/settings only); keeps the Dynamic scheme across the root wipe.
      { directory = "/var/cache/astra-airlock"; user = "greeter"; group = "greeter"; mode = "0755"; }
      "/root/.ssh"
      # Nix flake/eval cache: avoid re-downloading inputs after every reboot
      { directory = "/root/.cache/nix"; user = "root"; group = "root"; mode = "0700"; }
    ];
    files = [
      "/etc/machine-id"
      "/etc/ssh/ssh_host_ed25519_key"
      "/etc/ssh/ssh_host_ed25519_key.pub"
      "/etc/adjtime"
    ];
  };

  # Keep impermanence's persistence semantics but avoid spawning ~130
  # short-lived processes during initrd activation. Keep persistSpecs in sync
  # with the directories/files lists above.
  system.activationScripts.createPersistentStorageDirs.text = lib.mkForce
    "${persistInit}/bin/persist-init ${persistSpecs}";

  # ── Docker — persistent state on /persist ──────────────────────────────────
  # Docker keeps images, containers, networks AND named volumes under data-root.
  # Pointing data-root at /persist makes all of it survive the root wipe, so
  # database containers (postgres, redis, …) keep their data across reboots.
  virtualisation.docker = {
    enable = true;
    # Start on first socket use instead of blocking boot (no containers need to autostart).
    enableOnBoot = false;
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
