# Offline test suite: node checker tests + every tests/*.test.nu (not bc.live.nu,
# which calls BigCommerce). `runner` is the same suite as a command, used by the
# devshell (`lilcommerce-dev-test`) against the working tree; `offline` runs it
# in the Nix sandbox (no network, no HOME) against a copy of src/ and tests/.
{
  pkgs,
  http-nu,
  assets,
}:
let
  inherit (pkgs) lib;

  runner = pkgs.writeShellApplication {
    name = "lilcommerce-dev-test";
    runtimeInputs = [
      pkgs.bash
      pkgs.coreutils
      pkgs.git
      pkgs.gnugrep
      pkgs.nodejs_24
      pkgs.nushell
      http-nu
    ];
    text = ''
      # usage: lilcommerce-dev-test [repo-root]   (default: $PRJ_ROOT, else .)
      root="''${1:-''${PRJ_ROOT:-.}}"
      cd "$root"
      export LILCOMMERCE_HANDLEBARS="${assets.handlebars}"
      export LILCOMMERCE_PICO_CSS="${assets.pico}"
      node --test tests/*.test.mjs
      for f in tests/*.test.nu; do
        echo "== $f"
        timeout 60 http-nu eval -I "$PWD/src/lib" --store "$(mktemp -d)" "$f"
      done
    '';
  };

  src = lib.fileset.toSource {
    root = ../.;
    fileset = lib.fileset.unions [
      ../src
      ../tests
    ];
  };
in
{
  inherit runner;

  # Loopback only: the launcher tests pick and bind local ports.
  offline = pkgs.runCommand "lilcommerce-offline-tests" { __darwinAllowLocalNetworking = true; } ''
    export HOME="$TMPDIR/home"
    mkdir -p "$HOME"
    cp -r ${src} repo
    chmod -R u+w repo
    ${lib.getExe runner} "$PWD/repo"
    touch $out
  '';

  # The built package: the wrapper runs and ships the files it needs at runtime.
  package =
    pkg:
    pkgs.runCommand "lilcommerce-package-check" { } ''
      export HOME="$TMPDIR/home"
      mkdir -p "$HOME"
      share=${pkg}/share/lilcommerce
      for f in "$share/supervise.sh" "$share/tests/bc.live.nu"; do
        [ -f "$f" ] || { echo "missing $f" >&2; exit 1; }
      done
      ${lib.getExe pkg} --help > help.txt
      grep -q -- "--reset-port" help.txt || { cat help.txt >&2; echo "unexpected --help output" >&2; exit 1; }
      touch $out
    '';
}
