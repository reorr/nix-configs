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

  # Seed mandara's wallpaper with the repo image, but only when no wallpaper
  # is configured yet (unset = "path": null in `mandara msg wallpaper
  # current`). mandara persists the choice in ~/.config/mandara/config.toml
  # and (with wallpaper.share_with_login) shares it to the greeter.
  systemd.user.services.mandara-wallpaper = {
    Unit = {
      Description = "Seed Mandara wallpaper with ~/Pictures/Wallpapers/bg.jpg if unset";
      After = [ "mandara.service" ];
      PartOf = [ "mandara.service" ];
    };
    Install.WantedBy = [ "default.target" ];
    Service = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.writeShellScript "mandara-default-wallpaper" ''
        export PATH=${config.programs.mandara.package}/bin:$PATH
        for _ in $(seq 1 30); do
          cur=$(mandara msg wallpaper current 2>/dev/null) || { sleep 0.5; continue; }
          case "$cur" in
            *'"path": null'*) mandara msg wallpaper set "$HOME/Pictures/Wallpapers/bg.jpg" && exit 0 ;;
            *) exit 0 ;;
          esac
        done
        exit 1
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
