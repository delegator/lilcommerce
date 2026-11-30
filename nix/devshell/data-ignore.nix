# devshell module: keep the project's data dir (PRJ_DATA_DIR) git-ignored.
# Runs src/data-ignore.sh on every shell entry; see the script for the steps.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.dataIgnore;
in
{
  options.dataIgnore.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Add the devshell data dir to .gitignore on shell entry when it is not ignored.";
  };

  config.devshell.startup.data-ignore = lib.mkIf cfg.enable {
    text = ''
      PATH="${pkgs.git}/bin:$PATH" ${pkgs.runtimeShell} ${../../src/data-ignore.sh}
    '';
  };
}
