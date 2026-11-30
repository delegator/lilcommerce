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
      assetsFor = pkgs: import ./nix/assets.nix { inherit pkgs; };
      checksFor =
        pkgs:
        import ./nix/checks.nix {
          inherit pkgs;
          http-nu = self.packages.${pkgs.stdenv.hostPlatform.system}.http-nu;
          assets = assetsFor pkgs;
        };
    in
    {
      packages = eachSystem (pkgs: {
        http-nu = import ./nix/http-nu.nix { inherit pkgs; };
      });

      checks = eachSystem (pkgs: {
        offline = (checksFor pkgs).offline;
      });

      devShells = eachSystem (
        pkgs:
        let
          assets = assetsFor pkgs;
        in
        {
          default = pkgs.devshell.mkShell {
            name = "lilcommerce";
            packages = [
              pkgs.nushell
              pkgs.nodejs_24
              self.packages.${pkgs.stdenv.hostPlatform.system}.http-nu
              pkgs.jq
            ];
            env = [
              {
                name = "LILCOMMERCE_HANDLEBARS";
                value = "${assets.handlebars}";
              }
              {
                name = "LILCOMMERCE_PICO_CSS";
                value = "${assets.pico}";
              }
            ];
            commands = [
              {
                name = "lilcommerce-dev-test";
                help = "run the offline test suite against the working tree";
                package = (checksFor pkgs).runner;
              }
            ];
          };
        }
      );
    };
}
