{ pkgs, ... }:

{
  home.packages = with pkgs; [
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

  # Dotfiles that are platform-neutral (no macOS paths).
  home.file = {
    ".config/ghostty/config".source = ../../dotfiles/ghostty/config;
    ".config/nvim".source = ../../dotfiles/nvim;
    ".config/helix".source = ../../dotfiles/helix;
    ".config/tmux".source = ../../dotfiles/tmux;
    ".config/containers".source = ../../dotfiles/containers;
    ".config/matugen/config.toml".source = ../../dotfiles/matugen/config.toml;
  };
}
