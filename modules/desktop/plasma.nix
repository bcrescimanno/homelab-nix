# modules/desktop/plasma.nix — Plasma itself: login, panel, cursor, title bars.
{ config, lib, pkgs, ... }:

let
  inherit (config) desktop;
  # The panel script finds its power button by "<host>-power", so renaming it
  # would strand the button on a panel already laid out.
  host = config.networking.hostName;
in
{
  services.desktopManager.plasma6.enable = true;
  services.displayManager.sddm = {
    enable = true;
    wayland.enable = true;
  };

  # Same DrKonqi coredump loop terra hit (hosts/terra.nix): masked, not
  # excluded, for the same reasons. coredumpctl still has every dump.
  systemd.services."drkonqi-coredump-processor@".enable = false;

  # Power profiles: PPD, so Plasma's battery-applet slider and its per-source
  # profile settings (System Settings → Power Management: AC / battery / low
  # battery) work. That per-source setting is what replaces asusd's old
  # Performance-on-AC / Quiet-on-battery switching — set it there. The plasma6
  # module already defaults this on; stated because celes's asusd
  # must not manage profiles too (hosts/celes-asus.nix).
  services.power-profiles-daemon.enable = true;

  # Started at boot, before SDDM, not left to D-Bus activation. The nixpkgs
  # module only adds the upstream unit through systemd.packages, whose
  # [Install] WantedBy= NixOS ignores, so PPD started on its first D-Bus call.
  # On the first boot (2026-11-24) that call came from powerdevil itself, in
  # the same second, and powerdevil's startup probe lost the race: the
  # per-source "Power Profile" settings were simply absent from System
  # Settings until powerdevil was restarted.
  systemd.services.power-profiles-daemon = {
    wantedBy = [ "multi-user.target" ];
    before = [ "display-manager.service" ];
  };

  environment.systemPackages = [
    # Cursor theme `macOS`, the one liquidark uses (Arch's apple_cursor).
    # Selected in xdg/kcminputrc below.
    pkgs.apple-cursor
    # The panel's power button (the panel script). Breeze's shutdown icon in
    # Breeze's red; the logout screen is the one Mod+Escape opens.
    (pkgs.makeDesktopItem {
      name = "${host}-power";
      desktopName = "Log out, restart or shut down";
      exec = "qdbus org.kde.LogoutPrompt /LogoutPrompt promptAll";
      icon = "${host}-power";
      noDisplay = true;
    })
    (pkgs.runCommandLocal "${host}-power-icon" { } ''
      out=$out/share/icons/hicolor/scalable/apps
      mkdir -p $out
      sed 's/fill:currentColor/fill:#da4453/; s/class="ColorScheme-Text"//' \
        ${pkgs.kdePackages.breeze-icons}/share/icons/breeze/actions/22/system-shutdown.svg > $out/${host}-power.svg
      grep -q 'fill:#da4453' $out/${host}-power.svg
    '')
  ];

  # The cursor, locked ([$i]). Every Global Theme, Breeze included, writes its
  # own cursor to ~/.config/kdedefaults, which outranks /etc/xdg, and deletes the
  # user's key: a plain value in ~/.config/kcminputrc lasted four minutes
  # (2026-11-29, a switch to Breeze Dark). An immutable key is the one form a
  # theme cannot override. Read at login. 24 matches liquidark.
  environment.etc."xdg/kcminputrc".text = ''
    [Mouse]
    cursorTheme[$i]=macOS
    cursorSize[$i]=24
  '';

  # Steam's interface (steamwebhelper) runs in its pressure-vessel container,
  # which sees neither /run/current-system nor the theme above, so it fell back
  # to X's default cursor. The container does search the Steam FHS environment's
  # /usr/share/icons (as /run/host/share/icons): the theme goes there too.
  # XWayland already names it (Xcursor.theme, set by plasma-setup-xwayland).
  programs.steam.extraPackages = [ pkgs.apple-cursor ];

  # Bitwarden comes to the front for every unlock and SSH-agent approval. KWin's
  # focus stealing prevention can refuse that; off (0, forced = 2) for it alone.
  # Rules made in System Settings go to ~/.config/kwinrulesrc, beside this one.
  # How it opens (floating, centered) is Konveyor's: hosts/<host>-konveyor.kdl.
  environment.etc."xdg/kwinrulesrc".text = ''
    [${host}-bitwarden]
    Description=Bitwarden may come to the front
    wmclass=^[Bb]itwarden$
    wmclassmatch=3
    fsplevel=0
    fsplevelrule=2
  '';

  # Title bar buttons, locked so no theme can move them. The default is no
  # minimize, maximize or close button; H keeps the help button of dialogs that
  # have one. aurynna sets macOS's close, minimize, maximize on the left.
  # Plasma's GTK sync passes the layout on to GTK apps and Firefox. Apps that
  # draw their own buttons (Steam) ignore it.
  environment.etc."xdg/kwinrc".text = ''
    [org.kde.kdecoration2]
    ButtonsOnRight[$i]=${desktop.titleBarButtons.right}
  '' + lib.optionalString (desktop.titleBarButtons.left != null) ''
    ButtonsOnLeft[$i]=${desktop.titleBarButtons.left}
  '';

  home-manager.users = lib.genAttrs desktop.users (_: {
    # The panel. Plasma rewrites its own layout file, so Nix owns a script that
    # plasmashell runs, not the file. It runs once per version of the script:
    # panel changes made by hand stay until the script next changes. With
    # desktop.panelScriptEveryLogin it runs at every login instead, and the
    # script itself decides what to leave alone.
    systemd.user.services.plasma-panel = {
      Unit = {
        Description = "Apply ${host}'s Plasma panel layout";
        After = [ "plasma-plasmashell.service" ];
        PartOf = [ "graphical-session.target" ];
        StartLimitIntervalSec = 300;
        StartLimitBurst = 10;
      };
      Service = {
        Type = "oneshot";
        RemainAfterExit = true; # so a changed script restarts it on activation
        Restart = "on-failure"; # the panel may not exist yet at login
        RestartSec = 5;
        ExecStart = pkgs.writeShellScript "plasma-panel" ''
          stamp="''${XDG_STATE_HOME:-$HOME/.local/state}/plasma-panel"
          ${lib.optionalString (!desktop.panelScriptEveryLogin)
            ''if [[ -e $stamp && $(<"$stamp") == ${desktop.panelScript} ]]; then exit 0; fi''}
          ${pkgs.systemd}/bin/busctl --user call org.kde.plasmashell /PlasmaShell \
            org.kde.PlasmaShell evaluateScript s "$(<${desktop.panelScript})" || exit 1
          ${pkgs.coreutils}/bin/mkdir -p "''${stamp%/*}"
          echo ${desktop.panelScript} > "$stamp"
        '';
      };
      Install.WantedBy = [ "plasma-workspace.target" ];
    };
  });
}
