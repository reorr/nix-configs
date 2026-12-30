{ config, lib, pkgs, zenBrowser, heliumBrowser, llmHarnesses, helixOverlay, wheelpad-go-src, ... }:

{
  boot = {
    # Lanzaboote replaces systemd-boot; it signs the UKI with the sbctl keys
    # already enrolled in the firmware (Omarchy's PK/KEK/db).
    loader.systemd-boot.enable = lib.mkForce false;
    loader.efi.canTouchEfiVariables = true;
    lanzaboote = {
      enable = true;
      pkiBundle = "/var/lib/sbctl";
      # see CAVEATS: without this the ESP accumulates a UKI + initrd per gen
      configurationLimit = 3;
    };
    # Boot splash (mikuboot plymouth theme)
    plymouth = {
      enable = true;
      theme = "mikuboot";
      themePackages = [ pkgs.mikuboot ];
    };
    consoleLogLevel = 0;  # kernel messages: emergencies only
    # VM testing: video=Virtual-1 gives the virtio-gpu output a 2160x1440 mode
    kernelParams = [
      "quiet"                          # suppress kernel + systemd console output
      "rd.systemd.show_status=false"    # no initrd unit status spam
      "systemd.show_status=false"       # no boot unit status spam
      "console=tty0"
      "video=Virtual-1:2160x1440@60"
    ];
    initrd.availableKernelModules = [
      "nvme" "nvme_core" "sd_mod" "sr_mod"        # internal NVMe
      "tpm_crb" "tpm_tis"                          # TPM (pcrphase expects /dev/tpm0)
      "i915"                                       # Iris Xe DRM/KMS: early Plymouth splash
      "virtio_pci" "virtio_blk" "virtio_scsi" "virtio_net" # VM testing
      "xhci_pci" "usbhid" "usb_storage" "uas"      # USB (recovery, install USB)
    ];
  };

  nixpkgs.config.allowUnfree = true;  # google-chrome, claude-code, ...

  users.users.root.initialPassword = "root";  # diagnostic: emergency shell access

  users.users.imo = {
    isNormalUser = true;
    home = "/home/imo";
    extraGroups = [ "wheel" "networkmanager" "video" "audio" "docker" "input" "rex" ];
    shell = pkgs.zsh;
    # placeholder password — replace with your own via `openssl passwd -6 <pw>`
    hashedPassword = "$6$q4cELhiLqzB6U39M$iG1ffETSYUjMcU47xBxZ5ncOwSSntpTiOtnide8Y1exXVrzH1Wzh.HatFu/jg5GQ6Fq/uHYaeeatA4FCPpsvL/";
  };

  environment.systemPackages =
    (with pkgs; [
      sbctl
      ghostty
      # file manager: answers org.freedesktop.FileManager1 (mandara "Open
      # folder" / "Show in folder") and registers the inode/directory handler
      nautilus
      # gsettings + schemas must be in the *system* profile: NixOS compiles
      # share/glib-2.0/schemas there (environment.systemPackages builder).
      # Mandara's theme.sync_system runs `gsettings set
      # org.gnome.desktop.interface color-scheme` -> portal color-scheme ->
      # GTK4/libadwaita, Qt6, ghostty, browsers
      glib
      gsettings-desktop-schemas
      # default apps
      loupe          # image viewer
      papers         # PDF viewer (GNOME Papers)
      mpv            # video player
      google-chrome
      zed-editor     # IDE
    ])
    ++ [
      zenBrowser       # Zen Browser (flake)
      heliumBrowser    # Helium Browser (flake)
    ]
    # LLM agent harnesses (llm-agents.nix): shared with darwin
    ++ llmHarnesses;

  # Default applications (mimeapps.list in /etc/xdg)
  xdg.mime.defaultApplications = {
    "inode/directory" = "org.gnome.Nautilus.desktop";
    "image/*" = "org.gnome.Loupe.desktop";
    "application/pdf" = "org.gnome.Papers.desktop";
    "video/*" = "mpv.desktop";
    "text/html" = "zen-beta.desktop";
    "x-scheme-handler/http" = "zen-beta.desktop";
    "x-scheme-handler/https" = "zen-beta.desktop";
    "x-scheme-handler/about" = "zen-beta.desktop";
    "x-scheme-handler/unknown" = "zen-beta.desktop";
  };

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
  hardware.bluetooth.enable = true;                # CF-FV1 has bluetooth; /var/lib/bluetooth is persisted
  # dconf D-Bus service: Mandara's theme.sync_system calls `gsettings set
  # org.gnome.desktop.interface color-scheme` (which the XDG Settings portal
  # serves to GTK4/libadwaita, Qt6, browsers, ghostty)
  programs.dconf.enable = true;
  # gsettings CLI looks for compiled schemas in XDG_DATA_DIRS; nixpkgs ships
  # them under share/gsettings-schemas/<name>
  environment.sessionVariables.XDG_DATA_DIRS = [
    "${pkgs.gsettings-desktop-schemas}/share/gsettings-schemas/${pkgs.gsettings-desktop-schemas.name}"
  ];
  services.gnome.sushi.enable = true;               # Nautilus previewer (org.gnome.NautilusPreviewer)
  zramSwap.enable = true;

  # wheelpad-go: uinput for the virtual scroll device. imo joins the `input`
  # group (which owns /dev/input/* and /dev/uinput here); `uaccess` can't work
  # from 99-local.rules because it runs after 73-seat-late.rules.
  services.udev.extraRules = ''
    KERNEL=="uinput", SUBSYSTEM=="misc", GROUP="input", MODE="0660", OPTIONS+="static_node=uinput"
  '';

  # Synaptics touchpad (i2c-SYNA0103:00) fires ~1 wakeup interrupt every 0.4s during
  # s2idle, keeping the SoC out of deep idle and draining ~40% battery over 8h.
  # It never actually wakes the system, so disable it as a wake source (power button
  # and lid still wake). This firmware has no S3, only s2idle (S0).
  # serio0 (i8042 PS/2 keyboard port) also fires (1759 events) — disable it too;
  # the built-in keyboard won't wake the laptop, use the power button.

  # wheelpad-go config: CF-FV1 square Synaptics touchpad (SYNA0103, 771x771).
  environment.etc."wheelpad/config.toml".text = ''
    [device]
    name = "SYNA0103:00 06CB:CE53 Touchpad"

    [wheelpad]
    center_x = 385
    center_y = 385
    deadzone = 285.0
  '';

  # Tailscale — state lives in /persist/var/lib/tailscale (see impermanence.nix)
  services.tailscale = {
    enable = true;
    useRoutingFeatures = "client";
    openFirewall = true;   # udp/41641 for direct connections
  };

  # greetd + Airlock (Material 3 Quickshell greeter under cage). The greeter
  # draws the login screen in its own tiny Wayland session; niri starts from
  # the session picked after login (niri-session).
  services.greetd = {
    enable = true;
    settings.default_session = {
      user = "greeter";
      # Same as the airlock module default, plus redirect: cage/wlroots log
      # to stderr, which greetd connects to tty1 — without this you see
      # console text flash before the greeter draws.
      command = lib.mkForce
        "${lib.getExe pkgs.cage} -s -- ${lib.getExe pkgs.airlock} >/dev/null 2>&1";
    };
  };
  services.displayManager.airlock = {
    enable = true;
    syncDynamicScheme.enable = true;  # wheel can push the desktop theme to the greeter
  };
  users.users.greeter.extraGroups = [ "video" "input" ];  # DRM + input for cage
  services.seatd.enable = true;  # libseat seat for cage (greeter has no logind session)
  services.rex.enable = true;    # rex server (terminal workspace manager), CLI for all users
  services.fprintd.enable = true;  # fingerprint auth (Synaptics 06cb:00c6); enroll with `fprintd-enroll`

  # Lid switch: suspend on battery, stay awake on AC. (Docked is irrelevant here.)
  services.logind.lidSwitch = "suspend";
  services.logind.lidSwitchExternalPower = "ignore";

  # Passwordless sudo for the `wheel` group (imo is a member).
  security.sudo.wheelNeedsPassword = false;

  # Airlock assumes Arch layouts: /usr/share/*-sessions. On NixOS sessions live
  # in the displayManager sessionData store dir — link the session dirs into
  # /usr/share for the greeter. (The user is a normal declarative user now, so
  # no userdb patch is needed.)
  nixpkgs.overlays = [ helixOverlay (import ./overlay.nix { inherit lib wheelpad-go-src; }) ];
  systemd.tmpfiles.rules = [
    "d /usr/share 0755 root root -"
    "w /sys/bus/i2c/devices/i2c-SYNA0103:00/power/wakeup - - - - disabled"
    "w /sys/bus/serio/devices/serio0/power/wakeup - - - - disabled"
    "L+ /usr/share/wayland-sessions - - - - ${config.services.displayManager.sessionData.desktops}/share/wayland-sessions"
    "L+ /usr/share/xsessions - - - - ${config.services.displayManager.sessionData.desktops}/share/xsessions"
    # Airlock reads the greeter avatar/wallpaper from its own cache dirs
    # (/var/cache is ephemeral, so link the repo images in at every boot)
    "d /var/cache/astra-airlock/avatars 0755 greeter greeter -"
    "L+ /var/cache/astra-airlock/avatars/imo - - - - ${../../dotfiles/avatar.jpg}"
    "d /var/cache/astra-airlock/wallpapers 0755 greeter greeter -"
    # follow mandara's shared wallpaper (wallpaper.share_with_login=true in
    # mandara's config -> /var/lib/mandara-login/wallpapers/<user>.jpg)
    "L+ /var/cache/astra-airlock/wallpapers/imo - - - - /var/lib/mandara-login/wallpapers/imo.jpg"
  ];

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
  fonts.packages = [ pkgs.maple-mono.NF pkgs.google-sans-flex pkgs.unbounded ];

  nix.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    # llm-agents.nix binary cache
    extra-substituters = [ "https://cache.numtide.com" ];
    extra-trusted-public-keys = [ "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g=" ];
  };
  system.stateVersion = "25.11";
}
