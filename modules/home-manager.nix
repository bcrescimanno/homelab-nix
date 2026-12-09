# modules/home-manager.nix — Home Manager as a NixOS module, for every host.
#
# Imported by base.nix. Brian's profile itself is per host:
# `home-manager.users.brian.imports` in hosts/<host>.nix pulls the dotfiles
# machine profile, and modules here add what depends on the system (Konveyor,
# the Plasma panel, ...).
#
# - useGlobalPkgs: Home Manager uses this system's pkgs, overlays and
#   nixpkgs config. dotfiles' own nixpkgs and its allowUnfree list do not
#   apply here; an unfree package in a host's profile must be allowed by the
#   system.
# - useUserPackages: home.packages land in /etc/profiles/per-user/brian, not
#   in ~/.nix-profile, so they belong to the system generation and roll back
#   with it.
# - backupFileExtension: a file in the way of a managed one is renamed, not
#   fatal. A `.backup` can still bite: an autostart entry renamed that way is
#   a second autostart (see modules/desktop/apps.nix).
{ inputs, ... }:
{
  imports = [ inputs.home-manager.nixosModules.home-manager ];

  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    backupFileExtension = "backup";
  };
}
