{ lib, pkgs, ... }:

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
    # systemd stage-1 is mandatory on this nixpkgs; TPM2 unlock needs the
    # cryptsetup TPM2 token in the initrd.
    initrd.systemd.tpm2.enable = true;
    # VM testing: gives the virtio-gpu output a 2160x1440 (3:2) mode
    kernelParams = [ "video=Virtual-1:2160x1440@60" ];
    initrd.availableKernelModules = [
      "tpm_tis"
      "nvme" "nvme_core" "sd_mod" "sr_mod"        # internal NVMe
      "virtio_pci" "virtio_blk" "virtio_scsi" "virtio_net" # VM testing
      "xhci_pci" "usbhid" "usb_storage" "uas"      # USB (recovery, install USB)
    ];
  };

  environment.systemPackages = with pkgs; [
    sbctl
    tpm2-tools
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
  zramSwap.enable = true;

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

  # zsh as login shell (home-manager configures it)
  programs.zsh.enable = true;

  # ghostty config asks for "Maple Mono NF"
  fonts.packages = [ pkgs.maple-mono.NF ];

  users.users.imo = {
    isNormalUser = true;
    extraGroups = [ "wheel" "networkmanager" "video" "audio" ];
    shell = pkgs.zsh;
    initialPassword = "test";
  };

  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  system.stateVersion = "25.11";
}
