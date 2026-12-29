{ config, pkgs, ... }:

{
  imports = [ ./common.nix ];

  home.stateVersion = "25.11";

  # Linux-only packages; the shared CLI/dev basics live in common.nix.
  home.packages = with pkgs; [
    psmisc          # killall/pstree — not available on darwin
    gvfs            # trash/mounts in nautilus & GTK file choosers
    binutils        # readelf/elfedit (gcc in common.nix collides with it on darwin)
    incus           # Linux-only in nixpkgs (darwin keeps the brew client)
    wheelpad-go     # Let's Note circular-touchpad scroll daemon
    # Wayland desktop utilities
    wl-clipboard    # wl-copy / wl-paste
    playerctl
    brightnessctl
  ];

  home.file = {
    ".config/gtk-4.0/gtk.css".source = ../../dotfiles/gtk-4.0/gtk.css;
    # user image (AccountsService / mandara lock / any .face consumer)
    ".face".source = ../../dotfiles/avatar.jpg;
    ".face.icon".source = ../../dotfiles/avatar.jpg;
    # default desktop wallpaper (also shows up in mandara's picker)
    "Pictures/Wallpapers/bg.jpg".source = ../../dotfiles/bg.jpg;
    # llm-agents.nix ships opencode v2 as `opencode2`; expose it as `opencode`
    # (same trick as on darwin)
    ".local/bin/opencode".source = config.lib.file.mkOutOfStoreSymlink
      "/run/current-system/sw/bin/opencode2";
  };

  # Mandara defaults at login (only when unset — persisted in
  # ~/.config/mandara/config.toml afterwards, so changes made in Studio stick):
  # - wallpaper: seed with the repo image when "path" is null
  # - apps.file_manager: set to nautilus. Studio's "Open folder" opens folders
  #   via the portal's OpenURI, which xdg-desktop-portal 1.22 rejects for
  #   file:// URIs ("Not handling file uri ..."); with a preferred file
  #   manager configured mandara spawns it directly instead of the portal.
  systemd.user.services.mandara-wallpaper = {
    Unit = {
      Description = "Seed Mandara defaults (wallpaper, file manager) if unset";
      After = [ "mandara.service" ];
      PartOf = [ "mandara.service" ];
    };
    Install.WantedBy = [ "default.target" ];
    Service = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.writeShellScript "mandara-defaults" ''
        export PATH=${config.programs.mandara.package}/bin:$PATH
        cur=""
        for _ in $(seq 1 30); do
          cur=$(mandara msg wallpaper current 2>/dev/null) && break
          sleep 0.5
        done
        [ -n "$cur" ] || exit 1
        case "$cur" in
          *'"path": null'*) mandara msg wallpaper set "$HOME/Pictures/Wallpapers/bg.jpg" || true ;;
        esac
        fm=$(mandara msg --json config get /apps/file_manager 2>/dev/null || true)
        case "$fm" in
          *'"data":""'*) mandara msg config set /apps/file_manager nautilus || true ;;
        esac
        exit 0
      ''}";
    };
  };

  wayland.windowManager.niri = {
    enable = true;
    settings = {
      input.keyboard.xkb.layout = "us";
      layout.gaps = 8;
      prefer-no-csd = { };

      binds = {
        "Super+Return" = { fullscreen-window = { }; };
        "Super+D" = { spawn = [ "mandara" "msg" "launcher" "toggle" ]; };
        "Super+L" = { spawn = [ "mandara" "msg" "lock" ]; };
        "Ctrl+Super+Left" = { focus-column-left = { }; };
        "Ctrl+Super+Right" = { focus-column-right = { }; };
        "Ctrl+Super+Up" = { focus-window-up = { }; };
        "Ctrl+Super+Down" = { focus-window-down = { }; };
        "Super+Shift+E" = { quit = { }; };
      };
    };

    # Mandara writes its bar/workspace drop-in here.
    extraConfig = ''
      include optional=true "/home/imo/.config/mandara/generated/niri.kdl"

      // Tap-to-click: niri 26.04 models `tap` as a bare flag (no value),
      // which the typed `settings.touchpad.tap` serializes incorrectly.
      input {
          touchpad {
              tap
          }
      }

      // CF-FV1 panel: 2160x1440 native, 1.25x scale (logical 1728x1152)
      output "eDP-1" {
          scale 1.25
      }
      // VM (virtio-gpu) testing output
      output "Virtual-1" {
          mode "2160x1440@60.007"
          scale 1.25
      }
    '';
  };

  programs.mandara = {
    enable = true;
    systemd.enable = true;
  };

  # wheelpad-go: circular-touchpad scroll daemon (systemd user service)
  systemd.user.services.wheelpad = {
    Unit = {
      Description = "Lets Note Wheelpad Scroll Daemon";
      After = [ "graphical-session.target" ];
      StartLimitIntervalSec = 0;
    };
    Service = {
      Type = "simple";
      ExecStart = "${pkgs.wheelpad-go}/bin/wheelpad-go";
      Restart = "always";
      RestartSec = 5;
    };
    Install.WantedBy = [ "default.target" ];
  };
}
