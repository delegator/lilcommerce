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
        lilcommerce = import ./nix/package.nix {
          inherit pkgs;
          http-nu = self.packages.${pkgs.stdenv.hostPlatform.system}.http-nu;
          assets = assetsFor pkgs;
        };
        default = self.packages.${pkgs.stdenv.hostPlatform.system}.lilcommerce;
      });

      apps = eachSystem (pkgs: {
        default = {
          type = "app";
          program = "${self.packages.${pkgs.stdenv.hostPlatform.system}.lilcommerce}/bin/lilcommerce";
        };
      });

      devshellModules.data-ignore = ./nix/devshell/data-ignore.nix;
      devshellModules.lilcommerce = import ./nix/devshell/lilcommerce.nix { inherit self; };

      checks = eachSystem (pkgs: {
        offline = (checksFor pkgs).offline;
        package = (checksFor pkgs).package self.packages.${pkgs.stdenv.hostPlatform.system}.lilcommerce;
      });

      devShells = eachSystem (
        pkgs:
        let
          assets = assetsFor pkgs;
        in
        {
          default = pkgs.devshell.mkShell {
            name = "lilcommerce";
            imports = [ self.devshellModules.data-ignore ];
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
