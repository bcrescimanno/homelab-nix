# modules/desktop/konveyor.nix — scrolling column tiling (pkgs/konveyor.nix).
#
# Keys are in konveyor-keys.kdl, rules for every host in konveyor-rules.kdl,
# layout and per-host rules in hosts/<host>-konveyor.kdl. Together they
# become ~/.config/konveyor/nix.kdl.
#
# On unless a host turns it off (aurynna: a macOS user's desktop, no tiling).
{ config, lib, pkgs, ... }:

let
  konveyor = pkgs.callPackage ../../pkgs/konveyor.nix { };
  inherit (config) desktop;
  host = config.networking.hostName;

  # Checked together with the shipped config, as it is used: a mistake in either
  # file fails the build, and so the PR.
  nixKdl = pkgs.runCommandLocal "nix.kdl" { } ''
    cat ${./konveyor-rules.kdl} ${desktop.konveyor.config} ${./konveyor-keys.kdl} > nix.kdl
    cp ${konveyor}/share/konveyor/default-config.kdl config.kdl
    chmod +w config.kdl
    echo 'include "nix.kdl"' >> config.kdl
    HOME=$PWD QT_QPA_PLATFORM=offscreen ${konveyor}/bin/konveyor validate -c config.kdl
    cp nix.kdl $out
  '';
in
{
  options.desktop.konveyor = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Konveyor, scrolling column tiling as a KWin effect.";
    };
    config = lib.mkOption {
      type = lib.types.path;
      description = "This host's Konveyor layout and window rules (KDL).";
    };
  };

  config = lib.mkIf desktop.konveyor.enable {
    environment.systemPackages = [
      # Konveyor — scrolling column tiling as a KWin effect. Installed means on:
      # the package flips the effect's EnabledByDefault, and KWin finds it
      # through /run/current-system/sw/lib/qt-6/plugins. See pkgs/konveyor.nix.
      konveyor
    ];

    home-manager.users = lib.genAttrs desktop.users (_: { lib, ... }: {
      # Konveyor's config.kdl is the settings page's file (it rewrites it), so
      # Nix owns only this include. Being last, it wins over the same keys in
      # config.kdl's `layout`. Every other setting stays the settings page's.
      # Applies live when the file changes; windows already open keep their width.
      xdg.configFile."konveyor/nix.kdl".source = nixKdl;

      # Append the include once. `optional`, so rolling back to a generation
      # without nix.kdl is not a config error. Without a config.kdl yet, start
      # from the shipped default as Konveyor would: it only copies that in when
      # no file exists, and a file holding just the include would have no binds.
      home.activation.konveyorInclude = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
        f="$HOME/.config/konveyor/config.kdl"
        if [[ ! -e $f ]]; then
          run install -Dm644 ${konveyor}/share/konveyor/default-config.kdl "$f"
        fi
        if ! grep -qE '^include "nix\.kdl"' "$f" 2>/dev/null; then
          if [[ ! -v DRY_RUN ]]; then
            printf '\n// Set in homelab-nix hosts/${host}.nix; keep last.\ninclude "nix.kdl" optional=true\n' >> "$f"
          fi
        fi
      '';
    });
  };
}
