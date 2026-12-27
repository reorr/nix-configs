{ config, lib, pkgs, hmActivation, ... }:

{
  boot = {
    # Lanzaboote replaces systemd-boot; it signs the UKI with the sbctl keys
    # already enrolled in the firmware (Omarchy's PK/KEK/db).
    loader.systemd-boot.enable = lib.mkForce false;
    loader.efi.canTouchEfiVariables = true;
    lanzaboote = {
      enable = true;
      pkiBundle = "/var/lib/sbctl";
    };
    # Boot splash (mikuboot plymouth theme)
    plymouth = {
      enable = true;
      theme = "mikuboot";
      themePackages = [ pkgs.mikuboot ];
    };
    # `quiet` (NixOS plymouth only adds `splash`) + KMS in initrd so Plymouth
    # owns the screen at native resolution from the start (no console text).
    # VM testing: video=Virtual-1 gives the virtio-gpu output a 2160x1440 mode
    kernelParams = [
      "console=tty0"
      "video=Virtual-1:2160x1440@60"
      "quiet" "systemd.show_status=false"
      "rd.udev.log_level=0" "vt.global_cursor_default=0"
    ];
    # NixOS appends loglevel= from this (default 4) — 0 = no kernel chatter
    consoleLogLevel = 0;
    initrd.availableKernelModules = [
      "nvme" "nvme_core" "sd_mod" "sr_mod"        # internal NVMe
      "i915" "virtio_gpu"                          # KMS for plymouth (GPU modeset early)
      "virtio_pci" "virtio_blk" "virtio_scsi" "virtio_net" # VM testing
      "xhci_pci" "usbhid" "usb_storage" "uas"      # USB (recovery, install USB)
    ];
  };

  environment.systemPackages = with pkgs; [
    sbctl
    ghostty
  ];

  time.timeZone = "Asia/Jakarta";

  # SSH with password login
  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = true;
      PermitRootLogin = "no";
    };
  };


  networking.hostName = "giri";
  networking.networkmanager.enable = true;

  hardware.graphics.enable = true;
  hardware.enableRedistributableFirmware = true;   # iwlwifi / i915 / ... firmware
  zramSwap.enable = true;

  # Tailscale — state lives in /persist/var/lib/tailscale (see impermanence.nix)
  services.tailscale = {
    enable = true;
    useRoutingFeatures = "client";
    openFirewall = true;   # udp/41641 for direct connections
  };

  # greetd + tuigreet: type the password once, then the niri session starts
  # automatically.
  services.greetd = {
    enable = true;
    useTextGreeter = true;
    settings.default_session = {
      command = "${pkgs.tuigreet}/bin/tuigreet --time --remember --cmd niri-session";
      user = "greeter";
    };
  };

  # systemd-homed: encrypted, resizable home area (LUKS2 image at /home/imo.home)
  # unlocked by the login password. The user is created on first boot by the
  # homed firstboot prompt (see runbook); this adds the groups/shell afterwards.
  services.homed = {
    enable = true;
    settings.Home = {
      DefaultStorage = "luks";
      DefaultFileSystemType = "btrfs";
    };
  };

  services.userdbd.silenceHighSystemUsers = true;

  systemd.services.homed-user-setup = {
    description = "Configure the systemd-homed user (groups, shell)";
    wantedBy = [ "multi-user.target" ];
    after = [ "systemd-homed.service" ];
    serviceConfig = { Type = "oneshot"; RemainAfterExit = true; };
    script = ''
      if homectl inspect imo >/dev/null 2>&1; then
        homectl update imo --offline \
          --member-of=wheel,networkmanager,video,audio,docker \
          --shell=/run/current-system/sw/bin/zsh 2>/dev/null || true
      fi
    '';
  };

  # Compositor + shell
  programs.niri.enable = true;
  programs.mandara = {
    enable = true;
    binaryCache.enable = true;
  };

  security.rtkit.enable = true;   # pipewire/audio (mandara module enables polkit)

  services.pipewire = {
    enable = true;
    audio.enable = true;
    pulse.enable = true;
  };

  # Home Manager (standalone) — the homed home only exists while logged in, so
  # activate it from a systemd user service at login.
  systemd.user.services.home-manager = {
    description = "Home Manager environment for imo";
    wantedBy = [ "default.target" ];
    path = [ config.nix.package pkgs.bash pkgs.coreutils ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = "yes";
    };
    script = ''
      ${hmActivation}/activate
      systemctl --user daemon-reload || true
      systemctl --user try-reload-or-restart mandara.service || true
    '';
  };

  # zsh as login shell (home-manager configures it)
  programs.zsh.enable = true;

  # ghostty config asks for "Maple Mono NF"
  fonts.packages = [ pkgs.maple-mono.NF ];

  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  system.stateVersion = "25.11";
}
