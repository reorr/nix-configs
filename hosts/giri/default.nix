{ config, lib, pkgs, hmActivation, zenBrowser, heliumBrowser, llmAgents, helixOverlay, ... }:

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
    # `quiet` (NixOS plymouth only adds `splash`), so no kernel text before
    # the splash. Do NOT load a GPU driver in the initrd: plymouth then renders
    # in DRM mode on the CPU (boot ~2.5x slower) and in VMs doesn't release the
    # screen back to the greeter. The EFI framebuffer is fine.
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
      "virtio_pci" "virtio_blk" "virtio_scsi" "virtio_net" # VM testing
      "xhci_pci" "usbhid" "usb_storage" "uas"      # USB (recovery, install USB)
    ];
  };

  nixpkgs.config.allowUnfree = true;  # google-chrome, claude-code, ...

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
    # LLM agent harnesses (llm-agents.nix): pi + opencode (v2, as on darwin)
    ++ (with llmAgents; [
      pi
      opencode2
    ]);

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

  # Airlock assumes Arch layouts: /usr/share/*-sessions and /etc/passwd. On
  # NixOS sessions live in the displayManager sessionData store dir, and the
  # homed user isn't in /etc/passwd — patch user discovery to read userdb
  # (userdbctl) and link the session dirs into /usr/share for the greeter.
  nixpkgs.overlays = [ helixOverlay (import ./overlay.nix { inherit lib; }) ];
  systemd.tmpfiles.rules = [
    "d /usr/share 0755 root root -"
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
      # first login: the wallpaper unit was just installed above — start it
      systemctl --user start mandara-wallpaper.service || true
    '';
  };

  # zsh as login shell (home-manager configures it)
  programs.zsh.enable = true;

  # ghostty config asks for "Maple Mono NF"
  fonts.packages = [ pkgs.maple-mono.NF ];

  nix.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    # llm-agents.nix binary cache
    extra-substituters = [ "https://cache.numtide.com" ];
    extra-trusted-public-keys = [ "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g=" ];
  };
  system.stateVersion = "25.11";
}
