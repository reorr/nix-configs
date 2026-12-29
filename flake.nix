{
  description = "wono (MacBook Air M3) — nix-darwin + home-manager + homebrew; giri (Panasonic CF-FV1) — NixOS";

  # Binary cache for llm-agents.nix (claude-code, pi, opencode2, ...) — see
  # https://github.com/numtide/llm-agents.nix#binary-cache
  nixConfig = {
    extra-substituters = [ "https://cache.numtide.com" ];
    extra-trusted-public-keys = [ "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g=" ];
  };

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    nix-darwin = {
      url = "github:nix-darwin/nix-darwin/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-homebrew = {
      url = "github:zhaofengli-wip/nix-homebrew";
    };
    homebrew-bundle = {
      url = "github:homebrew/homebrew-bundle";
      flake = false;
    };
    homebrew-core = {
      url = "github:homebrew/homebrew-core";
      flake = false;
    };
    homebrew-cask = {
      url = "github:homebrew/homebrew-cask";
      flake = false;
    };
    # No `inputs.nixpkgs.follows`: llm-agents.nix's prebuilt binaries come from
    # the Numtide cache only when built against its own pinned nixpkgs.
    llm-agents = {
      url = "github:numtide/llm-agents.nix";
    };
    # --- giri (NixOS, x86_64-linux) ---
    lanzaboote = {
      url = "github:nix-community/lanzaboote/v1.2.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    mandara = {
      url = "github:theHamdiz/mandara";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    impermanence = {
      url = "github:nix-community/impermanence";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    mikuboot = {
      url = "gitlab:evysgarden/mikuboot";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Browsers (not in nixpkgs yet)
    zen-browser = {
      url = "github:0xc000022070/zen-browser-flake";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };
    helium-browser = {
      url = "github:oxcl/nix-flake-helium-browser";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # helix pinned to a commit: nixpkgs' 25.07.1 lacks the system light/dark
    # theme. Pinned (not `main`) so every machine builds the same helix.
    helix = {
      url = "github:helix-editor/helix/ffcec2edeb996a0169ca50e5d3e707cf1a1fb4b4";
    };
    # wheelpad-go: Panasonic Let's Note circular-touchpad scroll daemon
    wheelpad-go = {
      url = "github:kuroiko0429/wheelpad-go/e9532292430cdddd4e6596ab77678cba4fd8fcd1";
      flake = false;
    };
    # rex: terminal workspace manager (server + CLI, stable channel)
    rex = {
      url = "https://pkgs.superlogical.com/rex/nix/stable.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = inputs@{ self, nix-darwin, nixpkgs, home-manager, nix-homebrew, homebrew-bundle, homebrew-core, homebrew-cask, llm-agents, lanzaboote, mandara, impermanence, mikuboot, zen-browser, helium-browser, helix, wheelpad-go, rex }:
  let
    darwin_ARM = "aarch64-darwin";

    # helix from a pinned main-branch commit, shared by darwin and giri
    # (overlay so both package sets get it as pkgs.helix)
    helixOverlay = final: prev: {
      helix = helix.packages.${prev.stdenv.hostPlatform.system}.default;
    };

    # LLM agent harnesses shared by wono (darwin) and giri (NixOS).
    llmHarnesses = system:
      with llm-agents.packages.${system};
      [ pi opencode2 ];

    configuration = { pkgs, ... }: {
      # List packages installed in system profile. To search by name, run:
      # $ nix-env -qaP | grep wget
      environment.systemPackages =
      [ pkgs.vim pkgs.omniwm ]
      ++ llmHarnesses darwin_ARM;

      # opencode2 (and other llm-agents binaries) are unfree upstream binaries.
      nixpkgs.config.allowUnfree = true;

      nixpkgs.overlays = [ helixOverlay ];

      # Necessary for using flakes on this system.
      nix.settings.experimental-features = "nix-command flakes";

      # Enable alternative shell support in nix-darwin.
      # programs.fish.enable = true;

      # Set Git commit hash for darwin-version.
      system.configurationRevision = self.rev or self.dirtyRev or null;

      # Used for backwards compatibility, please read the changelog before changing.
      # $ darwin-rebuild changelog
      system.stateVersion = 6;

      # The platform the configuration will be used on.
      # nixpkgs.hostPlatform = "aarch64-darwin";
    };
  in
  {
    darwinConfigurations."wono" = nix-darwin.lib.darwinSystem {
      system = darwin_ARM;
      modules = [
        configuration
        ./hosts/wono/default.nix
        home-manager.darwinModules.home-manager
        {
          home-manager.useGlobalPkgs = true;
          home-manager.useUserPackages = true;
          home-manager.backupFileExtension = "hm-backup";
          home-manager.users.ulatbulu = import ./modules/home/darwin.nix;
        }
      ];
    };

    nixosConfigurations."giri" = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = {
        zenBrowser = zen-browser.packages.x86_64-linux.default;
        heliumBrowser = helium-browser.packages.x86_64-linux.default;
        llmHarnesses = llmHarnesses "x86_64-linux";
        wheelpad-go-src = wheelpad-go;
        inherit helixOverlay;
      };
      modules = [
        ./hosts/giri/default.nix
        ./hosts/giri/filesystems.nix
        ./hosts/giri/impermanence.nix
        lanzaboote.nixosModules.lanzaboote
        mandara.nixosModules.default
        impermanence.nixosModules.impermanence
        mikuboot.nixosModules.default
        rex.nixosModules.default
        home-manager.nixosModules.home-manager
        {
          home-manager.useGlobalPkgs = true;
          home-manager.useUserPackages = true;
          home-manager.backupFileExtension = "hm-backup";
          home-manager.users.imo = {
            imports = [ ./modules/home/linux.nix mandara.homeManagerModules.default ];
          };
        }
      ];
    };
  };
}
