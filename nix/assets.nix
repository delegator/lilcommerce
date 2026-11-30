# Runtime assets fetched by Nix (no npm, no CDN at runtime).
#   handlebars: unpacked handlebars 4.7.8 npm package (CJS build; require() the directory)
#   pico:       Pico CSS 2.1.1 pico.min.css
{ pkgs }:
let
  handlebarsTgz = pkgs.fetchurl {
    url = "https://registry.npmjs.org/handlebars/-/handlebars-4.7.8.tgz";
    hash = "sha256-La39Z0Oh4Nh25V1cViJFCpnBMWhIBIvGwTGl/ELndqY=";
  };
in
{
  handlebars = pkgs.runCommand "handlebars-4.7.8" { } ''
    mkdir -p $out
    tar -xzf ${handlebarsTgz} -C $out --strip-components=1
  '';

  pico = pkgs.fetchurl {
    name = "pico.min.css";
    url = "https://cdn.jsdelivr.net/npm/@picocss/pico@2.1.1/css/pico.min.css";
    hash = "sha256-+8mmP8n8n3LRL9f8mAbhH6n3euT5ytFGsnADoRGbo9s=";
  };
}
