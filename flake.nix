{
  description = "NixOS configurations";

  inputs = {
    flake-compat.url = "github:nix-community/flake-compat";

    nixpkgs.url = "nixpkgs/nixos-unstable";

    home = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = inputs: let
    users = import ./users inputs;
  in {
    nixosConfigurations = {
      hana = import ./machines/hana inputs {inherit (users) charles;};
    };

    checks.x86_64-linux.change-password =
      inputs.nixpkgs.legacyPackages.x86_64-linux.testers.runNixOSTest
      ./users/charles/packages/change-password/test.nix;
  };
}
