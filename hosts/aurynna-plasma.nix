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
# whitesur-icon-theme), named as the default Global Theme. Not applied:
# startplasma writes the default theme's settings into ~/.config/kdedefaults at
# every login, and that directory outranks /etc/xdg. So defaults placed in
# /etc/xdg lost to Breeze's (2026-12-12), and the only way to make a theme the
# default is to name it. That writes WhiteSur's colours, icons, Kvantum style,
# Plasma theme, title bars and splash, and no layout for an existing account
# (Defaults mode applies none). A new account's first layout does come from it
# (one top panel, with a clock widget nixpkgs lacks), which ./aurynna-panel.js
# rebuilds into the menu bar before adding the dock. Choosing another
# Global Theme in System Settings still works. The cursor (macOS) and the
# button layout stay locked from modules/desktop/plasma.nix, ahead of either.
#
# Panels: the WhiteSur-dark Plasma Style (menu bar, dock, widgets), with apps
# left light. WhiteSur's light panels are translucent and vanished against
# Heather's light wallpaper (2026-12-12); she chose the dark style. No WhiteSur
# Global Theme pairs the two, and a Plasma Style in /etc/xdg would lose to
# kdedefaults like any theme default, so it is set once per version, below,
# with plasma-apply-desktoptheme. System Settings → Plasma Style changes it.
#
# GTK apps (Firefox above all) get WhiteSur-Light. Plasma's GTK sync (the
# gtkconfig kded module) keeps the theme name in the user's own
# ~/.config/gtk-3.0/settings.ini, written as Breeze at first login, so no
# system default can reach it. It is set once per version, below, through
# that module's setGtkTheme: the call System Settings → Application Style →
# GTK makes, which updates GTK 2/3/4, gsettings and xsettings together.
#
# Fonts: Inter, the usual free stand-in for SF Pro, everywhere Plasma has a UI
# font, and DejaVu Sans Mono (which Apple's Menlo is derived from) as the
# fixed-width one. Plasma's GTK sync passes both on to GTK apps, and
# fontconfig's defaults make them Firefox's sans-serif and monospace (and so
# what web pages asking for system-ui get). Defaults, not locked: System
# Settings → Text & Fonts. Global Themes carry no fonts, so kdedefaults
# does not override these.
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

  plasmaStyle = pkgs.writeShellScript "aurynna-plasma-style" ''
    ${pkgs.kdePackages.plasma-workspace}/bin/plasma-apply-desktoptheme WhiteSur-dark
  '';

  gtkTheme = pkgs.writeShellScript "aurynna-gtk-theme" ''
    ${pkgs.systemd}/bin/busctl --user call org.kde.kded6 /modules/gtkconfig \
      org.kde.GtkConfig setGtkTheme s WhiteSur-Light
  '';

  # A user service that runs `script` once per version of it, then stays out
  # of the way: what it set is the user's to change afterwards.
  once = { name, description, after, script }: {
    Unit = {
      Description = description;
      After = after;
      PartOf = [ "graphical-session.target" ];
      StartLimitIntervalSec = 300;
      StartLimitBurst = 10;
    };
    Service = {
      Type = "oneshot";
      RemainAfterExit = true;
      Restart = "on-failure"; # the session's services may not be up yet
      RestartSec = 5;
      ExecStart = pkgs.writeShellScript "${name}-once" ''
        stamp="''${XDG_STATE_HOME:-$HOME/.local/state}/${name}"
        if [[ -e $stamp && $(<"$stamp") == ${script} ]]; then exit 0; fi
        ${script} || exit 1
        ${pkgs.coreutils}/bin/mkdir -p "''${stamp%/*}"
        echo ${script} > "$stamp"
      '';
    };
    Install.WantedBy = [ "plasma-workspace.target" ];
  };

  # QFont::toString() as Qt 6.12 writes it (KConfig's Font type).
  font = family: size: styleHint: "${family},${toString size},-1,${toString styleHint},400,0,0,0,0,0,0,0,0,0,0,1,,0,0";
  ui = font "Inter" 10 0;
in
{
  environment.systemPackages = [
    whitesur
    pkgs.whitesur-icon-theme
    pkgs.kdePackages.qtstyleplugin-kvantum # WhiteSur's widget style is a Kvantum theme
    pkgs.whitesur-gtk-theme
  ];

  fonts.packages = [ pkgs.inter pkgs.dejavu_fonts ];
  fonts.fontconfig.defaultFonts = {
    sansSerif = [ "Inter" ];
    monospace = [ "DejaVu Sans Mono" ];
  };

  # The default Global Theme (header), and the fonts.
  environment.etc."xdg/kdeglobals".text = ''
    [KDE]
    LookAndFeelPackage=com.github.vinceliuice.WhiteSur

    [General]
    font=${ui}
    menuFont=${ui}
    toolBarFont=${ui}
    smallestReadableFont=${font "Inter" 8 0}
    fixed=${font "DejaVu Sans Mono" 10 2}

    [WM]
    activeFont=${ui}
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

    # The Meta shortcuts, the Plasma Style and the GTK theme above, each once
    # per version.
    systemd.user.services.aurynna-shortcuts = once {
      name = "aurynna-shortcuts";
      description = "Apply aurynna's macOS-style global shortcuts";
      after = [ "plasma-kglobalaccel.service" "plasma-plasmashell.service" ];
      script = shortcuts;
    };
    systemd.user.services.aurynna-plasma-style = once {
      name = "aurynna-plasma-style";
      description = "Set aurynna's Plasma Style to WhiteSur-dark";
      after = [ "plasma-plasmashell.service" ];
      script = plasmaStyle;
    };
    systemd.user.services.aurynna-gtk-theme = once {
      name = "aurynna-gtk-theme";
      description = "Set aurynna's GTK theme to WhiteSur-Light";
      after = [ "plasma-kded6.service" ];
      script = gtkTheme;
    };
  });
}
