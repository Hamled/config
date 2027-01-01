{
  lib,
  pkgs,
  inputs,
  ...
}: {
  environment = {
    systemPackages = with pkgs; [
      binutils
      coreutils
      moreutils
      curl
      git
      gptfdisk
      lsof
      vim
      wget
      htop

      man
      man-pages
      man-pages-posix
    ];
  };

  users.mutableUsers = true;

  nixpkgs = {
    config.allowUnfree = true;
    overlays = [
      (final: prev: {
        unstable = import inputs.nixpkgs-unstable {
          system = "x86_64-linux";
          config.allowUnfree = true;
        };
      })
      (final: prev: {
        nixos-23_11 = import inputs.nixos-23_11 {
          system = "x86_64-linux";
          config.allowUnfree = true;
        };
      })
      (final: prev: {
        # Claude Code runs hooks, Bash tool commands and local MCP servers through
        # CLAUDE_CODE_SHELL_PREFIX. It sets CLAUDE_PROJECT_DIR for all of them
        # except Bash tool commands, which must use the project's interpreters.
        #
        # CLAUDE_CODE_SHELL_EXTRA can name a script to source before each command.
        # That script can read hook_path and the command in $1. PATH changes do not
        # reach Bash tool commands, because Claude Code resets PATH for those.
        claude-code = prev.symlinkJoin {
          inherit (prev.claude-code) pname version meta;
          paths = [prev.claude-code];
          nativeBuildInputs = [prev.makeWrapper];
          postBuild = ''
            wrapProgram $out/bin/claude --set-default CLAUDE_CODE_SHELL_PREFIX ${prev.writeShellScript "claude-code-shell" ''
              # These interpreters are used by hooks for plugins I have installed,
              # but there may be no system-wide installation.
              hook_path=${prev.lib.makeBinPath [prev.python3 prev.nodejs]}
              if [ -n "''${CLAUDE_PROJECT_DIR:-}" ]; then
                # These go last to serve as a fallback when the environment that Claude Code
                # is run within does not provide them.
                PATH="$PATH:$hook_path"
              fi

              if [ -n "''${CLAUDE_CODE_SHELL_EXTRA:-}" ]; then
                . "$CLAUDE_CODE_SHELL_EXTRA"
              fi
              exec ${prev.bashInteractive}/bin/bash -c "$1"
            ''}
          '';
        };
      })
    ];
  };

  nix = let
    substituters = {
      "https://nix-community.cachix.org" = "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs=";
      "https://devenv.cachix.org" = "devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr6cv/Hm9XgU50cw=";
      "https://nixpkgs-python.cachix.org" = "nixpkgs-python.cachix.org-1:hxjI7pFxTyuTHn2NkvWCrAUcNZLNS3ZAvfYNuYifcEU=";
      "https://nixpkgs-terraform.cachix.org" = "nixpkgs-terraform.cachix.org-1:8Sit092rIdAVENA3ZVeH9hzSiqI/jng6JiCrQ1Dmusw=";
    };
  in {
    package = pkgs.nixVersions.latest;
    settings = {
      system-features = ["nixos-test" "benchmark" "big-parallel" "kvm"];
      sandbox = true;
      auto-optimise-store = true;

      trusted-users = ["root" "@wheel"];
      allowed-users = ["@wheel"];
    };

    gc.automatic = true;
    optimise.automatic = true;

    extraOptions = ''
      min-free = ${toString (512 * 1024 * 1024)}
      keep-outputs = true
      keep-derivations = true
      fallback = true

      extra-experimental-features = nix-command flakes
      extra-substituters = ${
        lib.concatStringsSep " " (builtins.attrNames substituters)
      }
      extra-trusted-public-keys = ${
        lib.concatStringsSep " " (builtins.attrValues substituters)
      }
    '';

    nixPath = [
      "nixpkgs=${pkgs.path}"
      "nixos-config=${inputs.self}"
      "home-manager=${inputs.home}"
    ];

    registry = {
      nixpkgs.flake = inputs.nixpkgs;
      home-manager.flake = inputs.home;
    };
  };

  hardware.enableRedistributableFirmware = true;

  system.configurationRevision = lib.mkIf (inputs.self ? rev) inputs.self.rev;
}
