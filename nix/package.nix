# The lilcommerce launcher: bin/lilcommerce wraps `nu share/lilcommerce/lilcommerce.nu`
# with http-nu, nushell, node, coreutils and bash (>= 5.1) on PATH.
{
  pkgs,
  http-nu,
  assets,
}:
pkgs.stdenvNoCC.mkDerivation {
  pname = "lilcommerce";
  version = "0.1.1";

  src = pkgs.lib.fileset.toSource {
    root = ../.;
    fileset = pkgs.lib.fileset.unions [
      ../src
      ../tests/bc.live.nu
    ];
  };

  nativeBuildInputs = [ pkgs.makeWrapper ];
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    share=$out/share/lilcommerce
    mkdir -p $share/tests $out/bin
    cp -r src/. $share/
    cp tests/bc.live.nu $share/tests/
    makeWrapper ${pkgs.nushell}/bin/nu $out/bin/lilcommerce \
      --add-flags "$share/lilcommerce.nu" \
      --prefix PATH : ${
        pkgs.lib.makeBinPath [
          http-nu
          pkgs.nushell
          pkgs.nodejs_24
          pkgs.coreutils
          pkgs.bash
        ]
      } \
      --set LILCOMMERCE_SRC "$share" \
      --set LILCOMMERCE_BASH ${pkgs.bash}/bin/bash \
      --set LILCOMMERCE_HANDLEBARS ${assets.handlebars} \
      --set LILCOMMERCE_PICO_CSS ${assets.pico}
    runHook postInstall
  '';

  meta.mainProgram = "lilcommerce";
}
