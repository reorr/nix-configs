{ lib, config, ... }:

{
  imports = [ ./common.nix ];

  home.stateVersion = "24.11";

  # nix-darwin normally adds this via /etc/zshenv; ensure it is present anyway.
  home.sessionPath = [ "/etc/profiles/per-user/ulatbulu/bin" ];

  home.file = {
    # Rex ships its CLI inside the app bundle; expose it on PATH via ~/.local/bin.
    ".local/bin/rex".source = config.lib.file.mkOutOfStoreSymlink
      "${config.home.homeDirectory}/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex";
    # Brew's php@8.3 is keg-only and loses the `php` symlink on upgrade/relink.
    # ~/.local/bin precedes /opt/homebrew/bin, so this always wins.
    ".local/bin/php".source = config.lib.file.mkOutOfStoreSymlink
      "/opt/homebrew/opt/php@8.3/bin/php";
    # llm-agents.nix ships opencode v2 as `opencode2`; expose it under the usual name.
    ".local/bin/opencode".source = config.lib.file.mkOutOfStoreSymlink
      "/run/current-system/sw/bin/opencode2";
    ".config/ghostty/config".source = ../../dotfiles/ghostty/config;
    # ".config/tmux/tmux.conf".source = ../../dotfiles/tmux/tmux.conf;
    ".config/nvim".source = ../../dotfiles/nvim;
    ".config/containers".source = ../../dotfiles/containers;
    ".config/omniwm/settings.base.luau".source = ../../dotfiles/omniwm/settings.luau;
    ".config/sketchybar".source = ../../dotfiles/sketchybar;
    ".config/matugen".source = ../../dotfiles/matugen;
  };

  # OmniWM rewrites settings.luau itself, so it must be a real file rather than
  # a store symlink. Seed it from the repo copy and apply the wallpaper accent.
  home.activation.omniwmSettings = lib.hm.dag.entryAfter [ "linkGeneration" "installPackages" ] ''
    run mkdir -p "$HOME/.config/omniwm"
    run rm -f "$HOME/.config/omniwm/settings.luau"
    run install -m 600 "$HOME/.config/omniwm/settings.base.luau" "$HOME/.config/omniwm/settings.luau"
    run rm -f "$HOME/.config/omniwm/settings.toml"
    run "$HOME/.config/sketchybar/wallpaper-colors.sh" || true
  '';
}
