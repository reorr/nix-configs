{ pkgs, ... }:

{
  home.packages = with pkgs; [
    # shared CLI basics + dev toolchain (also on darwin)
    git
    helix
    file
    unzip
    zip
    _7zz
    tree
    fd
    ripgrep
    htop
    lsof
    bc
    xxd
    dnsutils
    pciutils
    usbutils
    whois
    ffmpeg
    imagemagick
    fastfetch
    nix-tree
    nix-index
    # gcc only (not clang or binutils): gcc-wrapper already ships bin/c++ AND
    # the binutils tools (strings/ar/nm/objdump/…), which collide with
    # clang-wrapper (bin/c++) and binutils (bin/strings) in the HM buildEnv.
    # binutils lives in linux.nix for readelf/elfedit (no collision on Linux).
    gcc
    gnumake
    pkg-config

    # migrated from Homebrew (shared darwin + linux)
    mise
    wakeonlan
    obs-studio
    maple-mono.NF       # replaces font-maple-mono + font-maple-mono-nf
    maple-mono.NF-CN    # replaces font-maple-mono-nf-cn

    aria2
    bat
    btop
    cloudflared
    dive
    fzf
    glab
    glow
    grpcurl
    hey
    httpie
    iperf3
    just
    jq
    matugen
    jwt-cli
    redis
    uv
    watch
    wget
    yt-dlp
    prettyping
    scrcpy
  ];

  programs.direnv = {
    enable = true;
    nix-direnv.enable = true;
  };

  programs.git = {
    enable = true;
    settings.alias = {
      co = "checkout";
      st = "status";
    };
  };

  home.sessionPath = [ "$HOME/.local/bin/" ];

  # oh-my-zsh's fzf plugin needs the fzf share dir; nix fzf isn't in its search list.
  home.sessionVariables.FZF_BASE = "${pkgs.fzf}/share/fzf";

  programs.zsh = {
    enable = true;
    # oh-my-zsh handles completion; keep HM from adding a second compinit.
    enableCompletion = false;

    oh-my-zsh = {
      enable = true;
      plugins = [
        "docker"
        "history-substring-search"
        "zsh-autosuggestions"
        "zsh-syntax-highlighting"
        "fzf"
      ];
    };

    initContent = ''
      bindkey "^[[A" history-substring-search-up
      bindkey "^[[B" history-substring-search-down

      HISTSIZE=100000
      HISTFILE=~/.zsh_history
      SAVEHIST=$HISTSIZE
      HISTDUP=erase
      setopt INC_APPEND_HISTORY
      setopt EXTENDED_HISTORY
      setopt APPEND_HISTORY
      setopt SHARE_HISTORY
      setopt HIST_EXPIRE_DUPS_FIRST
      setopt HIST_IGNORE_DUPS
      setopt HIST_IGNORE_ALL_DUPS
      setopt HIST_IGNORE_SPACE
      setopt HIST_FIND_NO_DUPS
      setopt HIST_SAVE_NO_DUPS
      setopt HIST_BEEP

      eval "$(starship init zsh)"

      export PATH="$HOME/go/bin:$PATH"
      export PATH="$HOME/.local/bin:$PATH"
      export PATH="$HOME/.blood/bin:$PATH"

      # bun completions
      [ -s "$HOME/.bun/_bun" ] && source "$HOME/.bun/_bun"

      # bun
      export BUN_INSTALL="$HOME/.bun"
      export PATH="$BUN_INSTALL/bin:$PATH"

      # Mise
      eval "$(mise activate zsh)"

      # Nix
      if [ -e '/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh' ]; then
        . '/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh'
      fi
      # End Nix
    '';

    envExtra = ''
      [[ -f "$HOME/.cargo/env" ]] && . "$HOME/.cargo/env"
    '';
  };

  programs.starship = {
    enable = true;
    # Already initialised in initContent; avoid a second `starship init zsh`.
    enableZshIntegration = false;
    settings = {
      add_newline = false;
      aws.disabled = true;
      gcloud.disabled = true;
      line_break.disabled = true;
    };
  };

  xdg.configFile."btop/btop.conf".text = ''
    color_theme = "TTY"
    theme_background = false
    truecolor = true
  '';

  # Dotfiles that are platform-neutral (no macOS paths).
  home.file = {
    ".config/ghostty/config".source = ../../dotfiles/ghostty/config;
    ".config/nvim".source = ../../dotfiles/nvim;
    ".config/helix".source = ../../dotfiles/helix;
    ".config/tmux".source = ../../dotfiles/tmux;
    ".config/containers".source = ../../dotfiles/containers;
    ".config/matugen/config.toml".source = ../../dotfiles/matugen/config.toml;
    # _7zz installs `7zz` only; expose the usual `7z` name too
    ".local/bin/7z".source = "${pkgs._7zz}/bin/7zz";
  };
}
