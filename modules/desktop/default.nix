# modules/desktop — the Plasma desktop, shared by celes and (planned) liquidark.
#
# What to edit for what:
#   keys                     konveyor-keys.kdl   (Konveyor's format, not Nix)
#   window rules and sizes   hosts/<host>-konveyor.kdl   (the same)
#   rules for every host     konveyor-rules.kdl          (the same)
#   top panel                hosts/<host>-panel.js
#   apps, fonts, Steam       apps.nix
#   cursor, title bars       plasma.nix
#   sound, Bluetooth         audio.nix
#   kernel, boot splash      boot.nix
#   NVIDIA basics            nvidia.nix
#
# Anything that depends on one machine's hardware belongs in hosts/.
{ lib, ... }:

{
  imports = [
    ./apps.nix
    ./audio.nix
    ./boot.nix
    ./konveyor.nix
    ./nvidia.nix
    ./plasma.nix
  ];

  # Each host sets these two, in hosts/<host>.nix.
  options.desktop = {
    panelScript = lib.mkOption {
      type = lib.types.path;
      description = "Plasma script that lays out this host's panel.";
    };
    konveyorConfig = lib.mkOption {
      type = lib.types.path;
      description = "This host's Konveyor layout and window rules (KDL).";
    };
  };
}
