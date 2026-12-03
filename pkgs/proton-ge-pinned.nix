# One GE-Proton release, frozen, for a game that must stay on it. Steam lists it
# under its own version ("GE-Proton10-15"), which is also the name a game's
# compatibility setting stores, so a mapping made on Arch finds it unchanged.
#
# The rolling build is nixpkgs' proton-ge-bin (modules/desktop/apps.nix), which
# registers as plain "GE-Proton" so lock bumps never strand a game. A pin here
# is invisible to Renovate and refresh-pins on purpose: it is meant to stand still.
#
# GE 10 and older only. From GE 11 the tarball and the tool name both end in
# "-x86_64".
{ mkProtonBinDerivation, fetchzip, version, hash }:

mkProtonBinDerivation {
  pname = "proton-ge-pinned";
  inherit version;
  steamDisplayName = version;

  variants.x86_64-linux = {
    toolName = version;
    src = fetchzip {
      url = "https://github.com/GloriousEggroll/proton-ge-custom/releases/download/${version}/${version}.tar.gz";
      inherit hash;
    };
  };

  meta.description = "${version}, kept beside the rolling GE-Proton for games mapped to it";
}
