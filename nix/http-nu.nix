# http-nu 0.19.0, built ahead of nixpkgs. Internal: not exported as an overlay.
{ pkgs }:
pkgs.http-nu.overrideAttrs (
  finalAttrs: old: {
    version = "0.19.0";
    src = pkgs.fetchFromGitHub {
      owner = "cablehead";
      repo = "http-nu";
      tag = "v${finalAttrs.version}";
      hash = "sha256-aiFZ5Liql+KjQ+W+5PSPZZtVMF0jnc5zMEeJw+yklo4=";
    };
    cargoDeps = pkgs.rustPlatform.fetchCargoVendor {
      inherit (finalAttrs) src;
      name = "http-nu-${finalAttrs.version}";
      hash = "sha256-UUxam6cF00h6qQpUQVfFg/MhlvK0b6HKlqd+tcf3oEw=";
    };
    # 0.19.0 pulls in aws-lc-sys; nixpkgs builds it against system AWS-LC.
    buildInputs = old.buildInputs ++ [ pkgs.aws-lc ];
  }
)
