{ config, pkgs, ... }:

let
  airlockSchemeTemplate = ./airlock-scheme.json.j2;
  airlockSchemeSync = "/run/current-system/sw/bin/airlock-mandara-sync";
  tailremote = pkgs.callPackage ../../hosts/giri/tailremote.nix { };
in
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
    tailremote      # remote desktop host over Tailscale / LAN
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
  # - Airlock dynamic scheme: a Mandara user template writes the full M3
  #   palette for both modes; the templates-rendered hook copies it to
  #   Airlock's dynamic scheme cache.
  systemd.user.services.mandara-wallpaper = {
    Unit = {
      Description = "Seed Mandara defaults (wallpaper, file manager) and sync Airlock scheme";
      After = [ "mandara.service" ];
      PartOf = [ "mandara.service" ];
    };
    Install.WantedBy = [ "default.target" ];
    Service = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.writeShellScript "mandara-defaults" ''
        export PATH=${config.programs.mandara.package}/bin:${pkgs.jq}/bin:$PATH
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

        cfg=$(mandara msg --json config get 2>/dev/null || true)
        if [ -n "$cfg" ]; then
          current=$(printf '%s' "$cfg" | jq -c '.data | {
            enabled: .integrations.app_themes.user.airlock.enabled,
            content: .integrations.app_themes.user.airlock.content,
            output: .integrations.app_themes.user.airlock.output_path,
            rules: .hooks.rules
          }')
          next=$(printf '%s' "$cfg" | jq -c --rawfile content "${airlockSchemeTemplate}" --arg sync "${airlockSchemeSync}" '
            .data
            | .integrations.app_themes.user.airlock = {
                enabled: true,
                content: $content,
                output_path: "~/.local/state/mandara/airlock-scheme.json"
              }
            | .hooks.enabled = true
            | .hooks.rules = (
                ((.hooks.rules // []) | map(select(.event != "templates-rendered" or .command != $sync)))
                + [{event: "templates-rendered", command: $sync, enabled: true, timeout_s: 10}]
              )
          ')
          wanted=$(printf '%s' "$next" | jq -c '{
            enabled: .integrations.app_themes.user.airlock.enabled,
            content: .integrations.app_themes.user.airlock.content,
            output: .integrations.app_themes.user.airlock.output_path,
            rules: .hooks.rules
          }')
          if [ "$current" != "$wanted" ]; then
            mandara msg --json config apply "$next" >/dev/null 2>&1 || true
            mandara msg --json theme export >/dev/null 2>&1 || true
          fi
          "${airlockSchemeSync}" || true
        fi
        exit 0
      ''}";
    };
  };

  wayland.windowManager.niri = {
    enable = true;
    settings = {
      input.keyboard.xkb.layout = "us";
      input.touchpad.tap = { };
      prefer-no-csd = { };

      binds = {
        "Super+Return" = { fullscreen-window = { }; };
        "Super+D" = { spawn = [ "mandara" "msg" "launcher" "toggle" ]; };
        "Super+L" = { spawn = [ "mandara" "msg" "lock" ]; };
        "Ctrl+Super+Left" = { focus-column-left = { }; };
        "Ctrl+Super+Right" = { focus-column-right = { }; };
        "Ctrl+Super+Up" = { focus-window-up = { }; };
        "Ctrl+Super+Down" = { focus-window-down = { }; };
        "Super+1" = { focus-workspace = 1; };
        "Super+2" = { focus-workspace = 2; };
        "Super+3" = { focus-workspace = 3; };
        "Super+4" = { focus-workspace = 4; };
        "Super+5" = { focus-workspace = 5; };
        "Super+6" = { focus-workspace = 6; };
        "Super+7" = { focus-workspace = 7; };
        "Super+Comma" = { switch-preset-column-width-back = { }; };
        "Super+Period" = { switch-preset-column-width = { }; };
        "Super+Shift+1" = { move-window-to-workspace = 1; };
        "Super+Shift+2" = { move-window-to-workspace = 2; };
        "Super+Shift+3" = { move-window-to-workspace = 3; };
        "Super+Shift+4" = { move-window-to-workspace = 4; };
        "Super+Shift+5" = { move-window-to-workspace = 5; };
        "Super+Shift+6" = { move-window-to-workspace = 6; };
        "Super+Shift+7" = { move-window-to-workspace = 7; };
        "Ctrl+Super+Alt+Up" = { move-window-up = { }; };
        "Ctrl+Super+Alt+Down" = { move-window-down = { }; };
        "Ctrl+Super+Shift+Left" = { move-column-left = { }; };
        "Ctrl+Super+Shift+Right" = { move-column-right = { }; };
        "Ctrl+Super+1" = { focus-column = 1; };
        "Ctrl+Super+2" = { focus-column = 2; };
        "Ctrl+Super+3" = { focus-column = 3; };
        "Ctrl+Super+4" = { focus-column = 4; };
        "Ctrl+Super+5" = { focus-column = 5; };
        "Ctrl+Super+6" = { focus-column = 6; };
        "Ctrl+Super+7" = { focus-column = 7; };
        "Super+Home" = { focus-column-first = { }; };
        "Super+End" = { focus-column-last = { }; };
        "Ctrl+Super+Tab" = { focus-workspace-previous = { }; };
        "Super+Shift+E" = { quit = { }; };
      };
    };

    # Mandara writes its bar/workspace drop-in here.
    extraConfig = ''
      include optional=true "/home/imo/.config/mandara/generated/niri.kdl"

      // Seven static workspaces (1-7); workspace 8 is niri's dynamic spare.
      workspace "1" {}
      workspace "2" {}
      workspace "3" {}
      workspace "4" {}
      workspace "5" {}
      workspace "6" {}
      workspace "7" {}

      // Mirror omniwm: default column width 90%, 5 preset widths (1/3, 1/2, 2/3, 0.9, 1.0).
      layout {
          gaps 8
          default-column-width { proportion 0.9; }
          preset-column-widths {
              proportion 0.33333
              proportion 0.5
              proportion 0.66667
              proportion 0.9
              proportion 1.0
          }
      }

      // CF-FV1 panel: 2160x1440 native, 1.25x scale (logical 1728x1152)
      output "eDP-1" {
          scale 1.25
      }
    '';
  };

  programs.mandara = {
    enable = true;
    systemd.enable = true;
  };

  # Mandara's bar/workspace state is derived from niri, so keep it in lockstep:
  # order it after niri and restart it whenever niri restarts.
  systemd.user.services.mandara = {
    Unit.After = [ "niri.service" ];
    Unit.PartOf = [ "niri.service" ];
  };

  systemd.user.services.tailremote-host = {
    Unit = {
      Description = "TailRemote Host";
      Documentation = "https://github.com/LewisOrton/tailremote";
      After = [ "graphical-session.target" "pipewire.service" "wireplumber.service" ];
      PartOf = [ "graphical-session.target" ];
      StartLimitIntervalSec = 60;
      StartLimitBurst = 10;
    };
    Service = {
      Type = "simple";
      ExecStart = "${tailremote}/bin/tailremote up --web-dir ${tailremote}/share/tailremote/web";
      Restart = "on-failure";
      RestartSec = 3;
      TimeoutStopSec = 5;
    };
    Install.WantedBy = [ "graphical-session.target" ];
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
