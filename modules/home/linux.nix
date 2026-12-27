{ config, pkgs, ... }:

{
  imports = [ ./common.nix ];

  home.stateVersion = "25.11";

  # zshrc calls `mise activate zsh` (macOS gets it from brew).
  home.packages = with pkgs; [ mise ];

  home.file = {
    ".config/gtk-4.0/gtk.css".source = ../../dotfiles/gtk-4.0/gtk.css;
    # user image (AccountsService / mandara lock / any .face consumer)
    ".face".source = ../../dotfiles/avatar.jpg;
    ".face.icon".source = ../../dotfiles/avatar.jpg;
    # default desktop wallpaper (also shows up in mandara's picker)
    "Pictures/Wallpapers/bg.jpg".source = ../../dotfiles/bg.jpg;
  };

  # Apply the repo wallpaper as mandara's current wallpaper at login. mandara
  # persists the path in ~/.config/mandara/config.toml, so this is a one-time
  # no-op afterwards; the retry covers mandara not being ready yet.
  systemd.user.services.mandara-wallpaper = {
    Unit = {
      Description = "Set Mandara wallpaper to ~/Pictures/Wallpapers/bg.jpg";
      After = [ "mandara.service" ];
      PartOf = [ "mandara.service" ];
    };
    Install.WantedBy = [ "default.target" ];
    Service = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.bash}/bin/bash -c 'for i in $(seq 1 30); do "
        + "${config.programs.mandara.package}/bin/mandara msg wallpaper set "
        + "\"$HOME/Pictures/Wallpapers/bg.jpg\" >/dev/null 2>&1 && exit 0; sleep 0.5; done; exit 1'";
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
