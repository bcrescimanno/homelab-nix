# The Windows 11 fonts (Segoe UI, Arial, Calibri, Consolas, Tahoma, ...), as
# Arch's AUR ttf-ms-win11-auto installed them. Microsoft's license keeps them
# out of nixpkgs and out of this public repo, so only their hash is here: the
# files enter the store once, by hand, from a copy already owned.
#
# Fixed-output, so the store path depends on nothing but this name and hash: a
# nixpkgs bump never rebuilds it, and the system closure keeps it from GC. Only
# a fresh install needs the files again. nixpkgs' corefonts and vista-fonts are
# older subsets with no Segoe UI or Tahoma; not installed beside these, so each
# family resolves to one font.
#
# Liquidark only: any host using this fails to build without the files, CI
# included.
{ requireFile }:

requireFile {
  name = "ms-win11-fonts";
  hashMode = "recursive";
  hash = "sha256-whTRCB0TcvSsCXKJCLA7eEjZz6whQudmkXrxrOxzDrg=";
  message = ''
    The Windows 11 fonts are not in the Nix store. Put the .ttf/.ttc files in
    ms-win11-fonts/share/fonts/truetype/ and add that directory:

      nix-store --add-fixed --recursive sha256 ./ms-win11-fonts

    From an Arch install with ttf-ms-win11-auto, ~/liquidark-install/collect-win11-fonts.sh
    (local only, not in this repo) collects exactly that package's files and does both.
  '';
}
