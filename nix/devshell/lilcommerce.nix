# devshell module: the `lilcommerce` launcher for a store project, configured
# through LILCOMMERCE_* env (caller's env wins), BC_* credentials decrypted
# from a sops file at shell entry, and a one-service group giving
# `lilcommerce:start` / `lilcommerce:stop`. The flake passes `self` so the
# module uses this flake's package for the shell's system.
{ self }:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.lilcommerce;
  inherit (lib) mkOption types;
  package = self.packages.${pkgs.stdenv.hostPlatform.system}.lilcommerce;
  # `export NAME=${NAME:-default}`: a value the caller already exported wins.
  callerWins = name: default: {
    inherit name;
    eval = "\${${name}:-${default}}";
  };
  secretKeys = [
    "BC_STORE_HASH"
    "BC_ACCESS_TOKEN"
  ];
in
{
  imports = [ self.devshellModules.data-ignore ];

  options.lilcommerce = {
    enable = mkOption {
      type = types.bool;
      default = true;
      description = "Add the lilcommerce launcher, its env and the lilcommerce service group.";
    };
    widgetsDir = mkOption {
      type = types.str;
      default = "widgets";
      description = "Widget folders, relative to PRJ_ROOT (LILCOMMERCE_WIDGETS_DIR).";
    };
    secretsFile = mkOption {
      type = types.nullOr types.path;
      default = null;
      description = "sops file holding BC_STORE_HASH and BC_ACCESS_TOKEN, decrypted at shell entry.";
    };
    port = mkOption {
      type = types.nullOr types.port;
      default = null;
      description = "Fixed port (LILCOMMERCE_PORT); null uses the cached per-project port.";
    };
    previewCss = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Preview stylesheet URLs (LILCOMMERCE_PREVIEW_CSS, space-separated).";
    };
    storeLive = mkOption {
      type = types.bool;
      default = false;
      description = "The store is live: no auto-push or forced Push (LILCOMMERCE_STORE_LIVE).";
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        packages = [ package ];
        env = [
          (callerWins "LILCOMMERCE_WIDGETS_DIR" "$PRJ_ROOT/${lib.escapeShellArg cfg.widgetsDir}")
          (callerWins "LILCOMMERCE_STORE_LIVE" (lib.boolToString cfg.storeLive))
          (callerWins "LILCOMMERCE_PREVIEW_CSS" (lib.escapeShellArg (lib.concatStringsSep " " cfg.previewCss)))
        ]
        ++ lib.optional (cfg.port != null) (callerWins "LILCOMMERCE_PORT" (toString cfg.port));
        serviceGroups.lilcommerce = {
          description = "LilCommerce";
          services.lilcommerce.command = "lilcommerce";
        };
      }
      (lib.mkIf (cfg.secretsFile != null) {
        packages = [
          pkgs.sops
          pkgs.age
        ];
        # Decrypted by bash at shell entry, never at Nix eval time.
        env = map (key: {
          name = key;
          eval = "$(${pkgs.sops}/bin/sops -d --extract '[\"${key}\"]' ${lib.escapeShellArg "${cfg.secretsFile}"} 2>/dev/null)";
        }) secretKeys;
        devshell.startup.lilcommerce-secrets.text = ''
          if [ -z "''${BC_STORE_HASH:-}" ] || [ -z "''${BC_ACCESS_TOKEN:-}" ]; then
            echo "lilcommerce: secrets not decrypted (no usable age key?)" >&2
          fi
        '';
      })
    ]
  );
}
