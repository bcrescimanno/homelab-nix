# hosts/aurynna-plasma.nix — Plasma for someone who comes from macOS.
#
# Layout (./aurynna-panel.js): a menu bar across the top, with the launcher,
# the focused app's menus (Global Menu), tray and clock, and a centred,
# floating dock at the bottom holding Application Dashboard (Launchpad), pinned
# apps and the Trash. No tiling. Title bar buttons close/minimize/maximize on
# the left (hosts/aurynna.nix). Overview is on the top-left hot corner and
# Meta+W, which are Plasma's defaults.
#
# Look: WhiteSur (nixpkgs' whitesur-kde, patched for its login screen, and
# whitesur-icon-theme), set as defaults in /etc/xdg rather than by applying its Global Theme. Applying that
# would also run its panel layout, which needs a clock widget nixpkgs does not
# have and has no dock. Defaults, not locked: System Settings can change any of
# it. The cursor is the macOS one, locked, from modules/desktop/plasma.nix.
#
# Keys: copy, paste and the rest stay Ctrl, as in every Linux app and game. The
# key beside the space bar is Meta (the S98 Pro is in Mac mode: it reports
# Apple's 05ac:024f, so Linux sees Command as Meta), and Meta does what Command
# does to the desktop on a Mac:
#
#   Meta+Space        search (KRunner, macOS's Spotlight)
#   Meta+Tab          switch windows (Plasma's default already)
#   Meta+`            windows of the same app (Plasma's default already)
#   Meta+Q            close the window (instead of the activity switcher)
#   Meta+H, Meta+M    minimize
#   Ctrl+Meta+Q       lock the screen (beside Meta+L)
#   Meta+Alt+Esc      force quit: click the window to kill (Meta+Ctrl+Esc too)
#
# These are set once per version of the script below, then left to System
# Settings → Keyboard → Shortcuts. Never by editing kglobalshortcutsrc, which
# Plasma rewrites.
{ config, lib, pkgs, ... }:

let
  # Patched for its login screen on Plasma 6.8: ../pkgs/whitesur-kde-sddm-plasma-6.8.patch
  # (upstream PR #132, unmerged). Tracked in flake.nix's overlayWorkarounds.
  whitesur = pkgs.whitesur-kde.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ../pkgs/whitesur-kde-sddm-plasma-6.8.patch ];
  });

  # setForeignShortcutKeys replaces an action's whole key list, so each line
  # gives every key the action should keep. Key codes are Qt's (qnamespace.h).
  shortcuts = pkgs.writeShellScript "aurynna-shortcuts" ''
    set -euo pipefail
    META=$((0x10000000)) CTRL=$((0x04000000)) ALT=$((0x08000000))
    SPACE=$((0x20)) ESC=$((0x01000000)) F2=$((0x01000031)) F4=$((0x01000033))
    PGDOWN=$((0x01000017)) H=$((0x48)) L=$((0x4c)) M=$((0x4d)) Q=$((0x51))

    keys() { # component, action, friendly component, friendly action, keys...
      local c=$1 a=$2 cf=$3 af=$4 k args=()
      shift 4
      for k in "$@"; do args+=(4 "$k" 0 0 0); done
      ${pkgs.systemd}/bin/busctl --user call org.kde.kglobalaccel /kglobalaccel \
        org.kde.KGlobalAccel setForeignShortcutKeys 'asa(ai)' \
        4 "$c" "$a" "$cf" "$af" "$#" "''${args[@]}"
      echo "$c / $a: $(${pkgs.systemd}/bin/busctl --user call org.kde.kglobalaccel \
        /kglobalaccel org.kde.KGlobalAccel shortcutKeys as 4 "$c" "$a" "$cf" "$af")"
    }

    # Free Meta+Q first: it opens the activity switcher by default.
    keys plasmashell "manage activities" Plasma "Show Activity Switcher"
    keys kwin "Window Close" KWin "Close Window" $((ALT | F4)) $((META | Q))
    keys org.kde.krunner.desktop _launch KRunner KRunner \
      $((META | SPACE)) $((ALT | SPACE)) $((ALT | F2))
    keys kwin "Window Minimize" KWin "Minimize Window" \
      $((META | PGDOWN)) $((META | H)) $((META | M))
    keys ksmserver "Lock Session" "Session Management" "Lock Session" \
      $((META | L)) $((CTRL | META | Q))
    keys kwin "Kill Window" KWin "Kill Window" \
      $((META | CTRL | ESC)) $((META | ALT | ESC))
  '';
in
{
  environment.systemPackages = [
    whitesur
    pkgs.whitesur-icon-theme
    pkgs.kdePackages.qtstyleplugin-kvantum # WhiteSur's widget style is a Kvantum theme
  ];

  # Colours: a colour scheme is kdeglobals groups, and naming it alone
  # (ColorScheme=) recolours nothing until something applies it, so the scheme
  # file itself is the default. The later [KDE] group adds to the file's.
  environment.etc."xdg/kdeglobals".text = builtins.readFile "${whitesur}/share/color-schemes/WhiteSur.colors" + ''

    [Icons]
    Theme=WhiteSur

    [KDE]
    widgetStyle=kvantum
  '';

  environment.etc."xdg/plasmarc".text = ''
    [Theme]
    name=WhiteSur
  '';

  # After modules/desktop/plasma.nix's locked button layout, in the same group.
  environment.etc."xdg/kwinrc".text = lib.mkAfter ''

    [org.kde.kdecoration2]
    library=org.kde.kwin.aurorae
    theme=__aurorae__svg__WhiteSur
  '';

  # Natural scrolling on the Orochi V2 (1532:0094), as macOS does by default.
  # KWin only reads it per device. Not locked: System Settings → Mouse.
  environment.etc."xdg/kcminputrc".text = lib.mkAfter ''

    [Libinput][5426][148][Razer Orochi V2]
    NaturalScroll=true
  '';

  # The login screen, in the same theme. Unpatched, it failed at the first boot
  # (2026-12-12): "Main.qml:316:9: VirtualKeyboardLoader is not a type",
  # because Plasma 6.8 dropped that component, and nobody could log in. The
  # patch above moves it to KWinVirtualKeyboard. extraPackages: the QML imports
  # Breeze's own theme does not already pull in, plus nixpkgs' advice for
  # these themes (plasma-desktop, qtsvg for the .svgz icons).
  #
  # Before changing the theme or the patch, load it offscreen as the greeter
  # would; a QML error prints there instead of on the login screen:
  #   QT_QPA_PLATFORM=offscreen <sddm>/bin/sddm-greeter-qt6 --test-mode \
  #     --theme <system>/sw/share/sddm/themes/WhiteSur-light
  services.displayManager.sddm = {
    theme = "WhiteSur-light";
    extraPackages = with pkgs.kdePackages; [ qt5compat plasma5support plasma-desktop qtsvg ];
  };

  home-manager.users = lib.genAttrs config.desktop.users (_: { lib, ... }: {
    # Kvantum's theme choice. Seeded, not linked: Kvantum Manager writes this
    # file, and a store link would make it fail.
    home.activation.kvantumTheme = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      f="$HOME/.config/Kvantum/kvantum.kvconfig"
      if [[ ! -e $f && ! -v DRY_RUN ]]; then
        mkdir -p "''${f%/*}"
        printf '[General]\ntheme=WhiteSur\n' > "$f"
      fi
    '';

    # The Meta shortcuts above, once per version of the script, like the panel.
    systemd.user.services.aurynna-shortcuts = {
      Unit = {
        Description = "Apply aurynna's macOS-style global shortcuts";
        After = [ "plasma-kglobalaccel.service" "plasma-plasmashell.service" ];
        PartOf = [ "graphical-session.target" ];
        StartLimitIntervalSec = 300;
        StartLimitBurst = 10;
      };
      Service = {
        Type = "oneshot";
        RemainAfterExit = true;
        Restart = "on-failure"; # kglobalaccel may not have its components yet
        RestartSec = 5;
        ExecStart = pkgs.writeShellScript "aurynna-shortcuts-once" ''
          stamp="''${XDG_STATE_HOME:-$HOME/.local/state}/aurynna-shortcuts"
          if [[ -e $stamp && $(<"$stamp") == ${shortcuts} ]]; then exit 0; fi
          ${shortcuts} || exit 1
          ${pkgs.coreutils}/bin/mkdir -p "''${stamp%/*}"
          echo ${shortcuts} > "$stamp"
        '';
      };
      Install.WantedBy = [ "plasma-workspace.target" ];
    };
  });
}
