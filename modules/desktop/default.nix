# modules/desktop — the Plasma desktop, shared by celes, liquidark and aurynna.
#
# What to edit for what:
#   keys                     konveyor-keys.kdl   (Konveyor's format, not Nix)
#   window rules and sizes   hosts/<host>-konveyor.kdl   (the same)
#   rules for every host     konveyor-rules.kdl          (the same)
#   top panel                hosts/<host>-panel.js
#   apps, fonts, Steam       apps.nix
#   cursor, title bars       plasma.nix
#   sound, Bluetooth         audio.nix
#   printing                 printing.nix
#   idle suspend vs SSH/Claude  stay-awake.nix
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
    ./printing.nix
    ./stay-awake.nix
  ];

  # Each host sets panelScript, in hosts/<host>.nix; the rest have defaults.
  options.desktop = {
    panelScript = lib.mkOption {
      type = lib.types.path;
      description = "Plasma script that lays out this host's panel.";
    };
    panelScriptEveryLogin = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Run the panel script at every login instead of once per version. Only
        for a script that leaves an existing layout alone, so that it repairs a
        lost layout without undoing the user's changes (aurynna's).
      '';
    };
    users = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "brian" ];
      description = ''
        Accounts that get the per-user desktop setup: the panel script, and
        Konveyor's config where Konveyor is on.
      '';
    };
    titleBarButtons = {
      left = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "KWin's ButtonsOnLeft, locked; null leaves the theme's own.";
      };
      right = lib.mkOption {
        type = lib.types.str;
        default = "H";
        description = "KWin's ButtonsOnRight, locked.";
      };
    };
  };
}
