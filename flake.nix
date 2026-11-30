{
  description = "LilCommerce: local BigCommerce Page Builder widget builder";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    systems.url = "github:nix-systems/default";
    devshell = {
      url = "github:numtide/devshell";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      systems,
      devshell,
    }:
    let
      eachSystem =
        f:
        nixpkgs.lib.genAttrs (import systems) (
          system:
          f (
            import nixpkgs {
              inherit system;
              overlays = [ devshell.overlays.default ];
            }
          )
        );
    in
    {
      packages = eachSystem (pkgs: {
        http-nu = import ./nix/http-nu.nix { inherit pkgs; };
      });

      devShells = eachSystem (pkgs: {
        default = pkgs.devshell.mkShell {
          name = "lilcommerce";
          packages = [
            pkgs.nushell
            pkgs.nodejs_24
            self.packages.${pkgs.stdenv.hostPlatform.system}.http-nu
            pkgs.jq
          ];
        };
      });
    };
}
