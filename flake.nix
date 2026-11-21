{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
  };

  outputs = inputs@{ self, ... }:
  let
    pkgs = import inputs.nixpkgs {
      system = "x86_64-linux"; overlays = [ self.overlays.this ];
    };
  in {

    overlays.this = final: prev: {
      myHaskellPackages = prev.haskellPackages.override {
        overrides = hself: hsuper: {
          get-haskellstack-org = hself.callCabal2nix "get-haskellstack-org" ./. {};
        };
      };
    };

    packages.x86_64-linux.default = self.packages.x86_64-linux.get-haskellstack-org;
    packages.x86_64-linux.get-haskellstack-org = pkgs.haskell.lib.justStaticExecutables pkgs.myHaskellPackages.get-haskellstack-org;

    devShells.x86_64-linux.default = pkgs.myHaskellPackages.shellFor {
      packages = hpkgs: [ hpkgs.get-haskellstack-org ];
      nativeBuildInputs = [
        pkgs.cabal-install
        pkgs.haskell-language-server
      ];
    };
  };
}
