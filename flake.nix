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

    checks.x86_64-linux = let
      pkgs = inputs.nixpkgs.legacyPackages.x86_64-linux;
      packages = ./users/charles/packages;
    in {
      abbrase-select = pkgs.callPackage (packages + "/abbrase-select/test.nix") {
        abbrase-select = pkgs.callPackage (packages + "/abbrase-select") {
          abbrase = pkgs.callPackage (packages + "/abbrase") {};
        };
      };
      change-password = pkgs.testers.runNixOSTest (packages + "/change-password/test.nix");
    };
  };
}
