# pkgs/fcp-support.nix — daemon behind alsa-scarlett-gui's mixer and routing.
#
# Not in nixpkgs. Pinned to the commit the Arch install runs, which is known to
# work with GUI 0.5.1. Move both together; newer versions also need
# systemd.tmpfiles.packages.
{ lib, stdenv, fetchFromGitHub, pkg-config, alsa-lib, openssl, systemd, zlib, json_c }:

stdenv.mkDerivation {
  pname = "fcp-support";
  version = "0.5-unstable-2026-05-19";

  src = fetchFromGitHub {
    owner = "geoffreybennett";
    repo = "fcp-support";
    rev = "8313436baf7f704adfab15c03c116ada30eb1b9a";
    hash = "sha256-pFONdGwwCFBjNzMQAld/XSAD5HqNskMH2gt1vdnAyxc=";
  };

  nativeBuildInputs = [ pkg-config ];
  buildInputs = [ alsa-lib openssl systemd zlib json_c ];
  makeFlags = [ "PREFIX=$(out)" ];

  meta = {
    description = "Focusrite Control Protocol server for Linux";
    homepage = "https://github.com/geoffreybennett/fcp-support";
    license = lib.licenses.gpl3Plus;
    platforms = lib.platforms.linux;
  };
}
