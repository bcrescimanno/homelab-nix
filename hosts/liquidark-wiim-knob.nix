# The keyboard's volume knob drives the WiiM Amp Pro ("Office Music"), not
# PipeWire. The PC plays over S/PDIF into the amp (see the sound path in
# liquidark.nix), so the computer's own volume only scales a digital signal;
# the amp's is the one that matters.
#
#   knob -> Volume Up/Down/Mute -> KGlobalAccel -> wiim-volume.desktop action
#        -> wiim-vol -> https://<amp>/httpapi.asp (LinkPlay HTTP API)
#
# Shift+knob stays on Plasma's audio volume (1% steps of the PC's output), the
# way back to the PipeWire level if it is ever needed.
#
# Latency: every request is a fresh TLS handshake, about 70 ms (the WiiM serves
# no plain HTTP). A step costs one request while the knob is turning and two
# after a pause, when the script reads the volume back from the amp.
{ pkgs, ... }:

let
  # Office Music, as Music Assistant finds it over mDNS (_linkplay._tcp).
  ampHost = "10.0.1.20";

  wiim-vol = pkgs.writeShellApplication {
    name = "wiim-vol";
    runtimeInputs = with pkgs; [ coreutils curl jq systemd util-linux ];
    text = ''
      WIIM_HOST=${ampHost}
      WIIM_STEP=2
    '' + builtins.readFile ./liquidark-wiim-vol.sh;
  };

  # KGlobalAccel makes a shortcut component of every *application* whose entry
  # or actions carry X-KDE-Shortcuts (KApplicationTrader, at session start), and
  # runs an action's Exec when its key is pressed. A file only in
  # share/kglobalaccel is never found: that directory just keeps a known
  # component from being pruned, so it holds a link, as Spectacle's does.
  # NoDisplay keeps it out of the launcher without hiding it from the trader.
  # X-KDE-Shortcuts are only defaults, which lose to kmix's existing claim on
  # the keys; wiim-knob-keys below settles that.
  desktopEntry = pkgs.writeText "wiim-volume.desktop" ''
    [Desktop Entry]
    Type=Application
    Name=WiiM Volume
    Comment=The volume knob, sent to the WiiM Amp Pro
    Icon=audio-speakers
    Exec=${wiim-vol}/bin/wiim-vol up
    NoDisplay=true
    # Being an application also earns it Plasma's launch feedback: without
    # this, every detent bounces an icon beside the cursor.
    StartupNotify=false
    Actions=up;down;mute;

    [Desktop Action up]
    Name=Amp Volume Up
    Exec=${wiim-vol}/bin/wiim-vol up
    X-KDE-Shortcuts=Volume Up

    [Desktop Action down]
    Name=Amp Volume Down
    Exec=${wiim-vol}/bin/wiim-vol down
    X-KDE-Shortcuts=Volume Down

    [Desktop Action mute]
    Name=Amp Mute
    Exec=${wiim-vol}/bin/wiim-vol mute
    X-KDE-Shortcuts=Volume Mute
  '';
  shortcuts = pkgs.runCommand "wiim-volume-shortcuts" { } ''
    install -Dm644 ${desktopEntry} $out/share/applications/wiim-volume.desktop
    mkdir -p $out/share/kglobalaccel
    ln -s ../applications/wiim-volume.desktop $out/share/kglobalaccel/wiim-volume.desktop
  '';

  # Qt key codes, as KGlobalAccel's D-Bus API takes them (one int per chord).
  keys = {
    up = "16777330"; # Qt::Key_VolumeUp
    down = "16777328"; # Qt::Key_VolumeDown
    mute = "16777329"; # Qt::Key_VolumeMute
  };
in
{
  environment.systemPackages = [ wiim-vol shortcuts ];

  # Moves the three keys from Plasma's audio volume (stored as "kmix") to the
  # WiiM component, at every login. Plasma keeps shortcuts in
  # kglobalshortcutsrc and rewrites it itself, so this goes through
  # KGlobalAccel's D-Bus API rather than the file. Every login, not once: a
  # binding changed back in System Settings returns to this at the next one.
  home-manager.users.brian.systemd.user.services.wiim-knob-keys = {
    Unit = {
      Description = "Bind the volume knob to the WiiM Amp Pro";
      After = [ "plasma-plasmashell.service" ];
      PartOf = [ "graphical-session.target" ];
    };
    Service = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = pkgs.writeShellScript "wiim-knob-keys" ''
        set -eu
        accel() {
          ${pkgs.systemd}/bin/busctl --user call org.kde.kglobalaccel \
            /kglobalaccel org.kde.KGlobalAccel "$@"
        }
        # Missing until the first log-out after this is installed. Leave the
        # knob on PipeWire until then rather than unbind it.
        if ! accel getComponent s wiim-volume.desktop >/dev/null 2>&1; then
          echo "wiim-volume.desktop not loaded yet; log out and back in"
          exit 0
        fi
        # A key is held by one action at a time: free it before giving it away.
        accel setForeignShortcutKeys 'asa(ai)' 4 kmix increase_volume "Audio Volume" "Increase Volume" 0
        accel setForeignShortcutKeys 'asa(ai)' 4 kmix decrease_volume "Audio Volume" "Decrease Volume" 0
        accel setForeignShortcutKeys 'asa(ai)' 4 kmix mute "Audio Volume" "Mute" 0
        accel setForeignShortcutKeys 'asa(ai)' 4 wiim-volume.desktop up "WiiM Volume" "Amp Volume Up" 1 4 ${keys.up} 0 0 0
        accel setForeignShortcutKeys 'asa(ai)' 4 wiim-volume.desktop down "WiiM Volume" "Amp Volume Down" 1 4 ${keys.down} 0 0 0
        accel setForeignShortcutKeys 'asa(ai)' 4 wiim-volume.desktop mute "WiiM Volume" "Amp Mute" 1 4 ${keys.mute} 0 0 0
      '';
    };
    Install.WantedBy = [ "plasma-workspace.target" ];
  };
}
