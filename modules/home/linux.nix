{ pkgs, ... }:

{
  imports = [ ./common.nix ];

  home.stateVersion = "25.11";

  # zshrc calls `mise activate zsh` (macOS gets it from brew).
  home.packages = with pkgs; [ mise ];

  home.file = {
    ".config/gtk-4.0/gtk.css".source = ../../dotfiles/gtk-4.0/gtk.css;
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
}
