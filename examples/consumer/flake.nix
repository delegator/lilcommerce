{
  description = "Example LilCommerce consumer: a store project's devshell";

  inputs = {
    # A store project uses "github:delegator/lilcommerce".
    lilcommerce.url = "path:../..";
    nixpkgs.follows = "lilcommerce/nixpkgs";
    devshell.follows = "lilcommerce/devshell";
    systems.follows = "lilcommerce/systems";
  };

  outputs =
    {
      nixpkgs,
      devshell,
      systems,
      lilcommerce,
      ...
    }:
    {
      devShells = nixpkgs.lib.genAttrs (import systems) (system: {
        default = devshell.legacyPackages.${system}.mkShell {
          name = "consumer";
          imports = [ lilcommerce.devshellModules.lilcommerce ];
          lilcommerce = {
            widgetsDir = "widgets";
            storeLive = false;
            # secretsFile = ./secrets.enc.json;  # sops file with BC_STORE_HASH, BC_ACCESS_TOKEN
          };
        };
      });
    };
}
