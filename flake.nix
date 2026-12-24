{
  description = "Bitbucket Cloud pull requests in the Noctalia shell bar";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAll = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      # $out/bitbucket, so $out works as a Noctalia "path" plugin source.
      packages = forAll (pkgs: {
        default = pkgs.callPackage ./nix/package.nix { };
      });

      homeManagerModules.default = import ./nix/hm-module.nix self;

      checks = forAll (pkgs: {
        tests = pkgs.runCommand "noctalia-bitbucket-tests" { nativeBuildInputs = [ pkgs.luau ]; } ''
          cd ${./.}
          luau tests/run.luau
          touch $out
        '';
        module = import ./nix/module-check.nix { inherit pkgs self; };
      });

      devShells = forAll (pkgs: {
        default = pkgs.mkShell { packages = [ pkgs.luau ]; };
      });
    };
}
