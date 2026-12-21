{ pkgs, config, ... }:

{
  system.primaryUser = "ulatbulu";

  system.defaults.universalaccess.reduceMotion = true;
  system.defaults.NSGlobalDomain._HIHideMenuBar = true;

  system.defaults.trackpad = {
    Clicking = true;
    TrackpadThreeFingerDrag = true;
    TrackpadPinch = true;
    TrackpadRotate = true;
    TrackpadRightClick = true;
    TrackpadTwoFingerDoubleTapGesture = true;
    TrackpadMomentumScroll = true;
    TrackpadThreeFingerHorizSwipeGesture = 0;
    TrackpadThreeFingerVertSwipeGesture = 0;
    TrackpadThreeFingerTapGesture = 0;
    TrackpadFourFingerHorizSwipeGesture = 0;
    TrackpadFourFingerVertSwipeGesture = 0;
    TrackpadFourFingerPinchGesture = 2;
    TrackpadTwoFingerFromRightEdgeSwipeGesture = 3;
  };

  system.defaults.dock = {
    autohide = true;
    show-recents = false;
    orientation = "bottom";
    tilesize = 53;
    largesize = 70;
    magnification = true;
    expose-group-apps = true;
    showMissionControlGestureEnabled = false;
    wvous-br-corner = 14;
  };

  users.knownUsers = [ "ulatbulu" ];
  users.users.ulatbulu = {
    uid = 501;
    gid = 20;
    home = "/Users/ulatbulu";
  };

  # Touch ID for sudo (nix-darwin manages /etc/pam.d/sudo_local).
  security.pam.services.sudo_local.touchIdAuth = true;

  services.sketchybar = {
    enable = true;
    # 2.24.0 mispositions the bar under the menu bar on macOS 26 external displays;
    # the fix is in 2.24.1 (nixpkgs still ships 2.24.0).
    package = pkgs.sketchybar.overrideAttrs (_: {
      version = "2.24.1";
      src = pkgs.fetchFromGitHub {
        owner = "FelixKratz";
        repo = "SketchyBar";
        rev = "v2.24.1";
        hash = "sha256-fEbVzafjFTigR7TjQ41gOnDpk6S4B8qCwpz890ZNgwE=";
      };
    });
    # Config lives in ~/.config/sketchybar (HM). Empty `config` => not managed here.
    extraPackages = [ pkgs.jq ];
  };

  # redis is in home.packages; run it as an agent (the old homebrew agent
  # pointed at a formula that homebrew cleanup had removed).
  launchd.user.agents.redis = {
    script = ''
      dir="${config.users.users.ulatbulu.home}/Library/Application Support/redis"
      mkdir -p "$dir"
      exec ${pkgs.redis}/bin/redis-server --dir "$dir"
    '';
    serviceConfig = {
      RunAtLoad = true;
      KeepAlive = true;
      StandardOutPath = "${config.users.users.ulatbulu.home}/Library/Logs/redis.log";
      StandardErrorPath = "${config.users.users.ulatbulu.home}/Library/Logs/redis.log";
      LimitLoadToSessionType = "Aqua";
    };
  };

  # Re-theme sketchybar when wallpaper changes; also runs at login.
  launchd.user.agents.sketchybar-wallpaper-colors = {
    path = [ pkgs.matugen "/run/current-system/sw/bin" "/usr/bin" "/bin" "/usr/sbin" "/sbin" ];
    command = "${config.users.users.ulatbulu.home}/.config/sketchybar/wallpaper-colors.sh";
    serviceConfig = {
      RunAtLoad = true;
      WatchPaths = [
        "${config.users.users.ulatbulu.home}/Library/Application Support/com.apple.wallpaper/Store"
        "${config.users.users.ulatbulu.home}/Library/Application Support/com.apple.wallpaper/Store/Index.plist"
      ];
      ThrottleInterval = 2;
      LimitLoadToSessionType = "Aqua";
    };
  };

  homebrew = {
    enable = true;
    onActivation = {
      autoUpdate = false;
      upgrade = false;
      cleanup = "uninstall";
    };
    taps = [
      "abue-ammar/tinycast"
      "anomalyco/tap"
      "darrylmorley/whatcable"
      "subhashhhhhh/tether"
    ];
    brews = [
      "composer"
      "fnm"
      "gradle"
      "herdr"
      "incus"
      "libpq@16"
      "lsusb"
      "mise"
      "mole"
      "openjdk@21"
      "pgcli"
      "php-cs-fixer"
      "php@8.3"
      "rtk"
      "wakeonlan"
    ];
    casks = [
      "amp-app"
      "bruno"
      "dbeaver-community"
      "dbx"
      "devtoys"
      "font-gabarito"
      "font-maple-mono"
      "font-maple-mono-nf"
      "font-maple-mono-nf-cn"
      "ghostty"
      "obs"
      "orbstack"
      "postman"
      "tether"
      "tinycast"
      "utm"
      "whatcable"
      "wifiman"
      "wireshark-app"
    ];
  };
}
