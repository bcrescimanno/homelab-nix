# modules/desktop-update.nix — nightly updates for a desktop that sleeps (liquidark, aurynna)
#
# Wakes the machine at 05:30, builds main, and then, depending on what changed:
#
#   live      nothing a session could notice      switched; a desktop notification
#                                                  says so, once
#   relogin   the same nixpkgs, but something      switched, and you are asked to
#             a session reads only at its start    log out and in
#   reboot    nixpkgs, kernel, NVIDIA, systemd,    installed for the next boot;
#             firmware or kernel parameters        reboots if nothing is open,
#                                                  otherwise asks you to
#
# Never switched live: a new nixpkgs. It can replace Qt, Plasma or the NVIDIA
# libraries under a running session (celes, 2026-11-28: "Driver/library version
# mismatch" until the reboot).
#
# You are asked at once if you are at the desk, otherwise at the next unlock or
# login, and again at each one until it is done. The logic is desktop-update.sh.
#
# If the machine was woken for this and nobody is at the desk, it sleeps again.
{ config, lib, pkgs, ... }:

let
  cfg = config.homelab.desktopUpdate;

  desktop-update = pkgs.writeShellApplication {
    name = "desktop-update";
    runtimeInputs = [
      config.nix.package
      pkgs.coreutils
      pkgs.curl
      pkgs.diffutils
      pkgs.git
      pkgs.gnugrep
      pkgs.jq
      pkgs.procps
      pkgs.systemd
    ];
    runtimeEnv = {
      HOST = config.networking.hostName;
      REMOTE = "bcrescimanno/homelab-nix";
      AUTO_REBOOT = if cfg.autoReboot then "yes" else "no";
      # The people who log in here (brian; on aurynna also heather).
      USERS = toString (lib.attrNames (lib.filterAttrs (_: u: u.isNormalUser) config.users.users));
    };
    text = builtins.readFile ./desktop-update.sh;
  };

  # Asks, unless the screen is locked: then the unlock asks.
  ask = pkgs.writeShellApplication {
    name = "desktop-update-ask";
    runtimeInputs = [ pkgs.coreutils pkgs.glib pkgs.libnotify pkgs.systemd ];
    text = ''
      locked=$(gdbus call --session --dest org.freedesktop.ScreenSaver \
        --object-path /ScreenSaver --method org.freedesktop.ScreenSaver.GetActive) || locked=""
      if [[ $locked == "(true,)" ]]; then exit 0; fi

      # A live switch: told once per update. The seen marker is in ~/.local/state,
      # not XDG_RUNTIME_DIR, so a logout does not repeat it.
      a=/run/desktop-update/applied
      seen=''${XDG_STATE_HOME:-$HOME/.local/state}/desktop-update-seen
      if [[ -e $a ]] && ! cmp -s "$a" "$seen"; then
        notify-send -a update "Updated overnight" "$(< "$a")"
        mkdir -p "$(dirname "$seen")"
        cp "$a" "$seen"
      fi

      f=/run/desktop-update/pending
      if [[ ! -e $f ]]; then exit 0; fi
      what=$(< "$f")

      # A login after the update was applied has already picked it up.
      started=$(systemctl --user show graphical-session.target -p ActiveEnterTimestamp --value)
      if [[ $what == relogin && -n $started ]] && (( $(date -d "$started" +%s) > $(stat -c %Y "$f") )); then
        exit 0
      fi

      # Critical notifications stay until dismissed.
      if [[ $what == reboot ]]; then
        notify-send -u critical -a update "Reboot to finish updating" "An update is installed and takes effect at the next reboot."
      else
        notify-send -u critical -a update "Log out to finish updating" "An update is applied. Log out and back in to pick it up."
      fi
    '';
  };
in
{
  options.homelab.desktopUpdate.autoReboot = lib.mkEnableOption ''
    rebooting by itself overnight when nothing is open. Only once the firmware
    is known to boot this system by default
  '';

  config = {
    environment.systemPackages = [ desktop-update ];
    systemd.tmpfiles.rules = [ "d /run/desktop-update 0755 root root -" ];

    systemd.services.homelab-upgrade = {
      description = lib.mkForce "Update this desktop";
      serviceConfig.ExecStart = lib.mkForce "${lib.getExe desktop-update} update";
    };
    systemd.timers.homelab-upgrade.timerConfig = {
      OnCalendar = lib.mkForce "05:30";
      WakeSystem = true;
      # A missed run would otherwise start at power-on, under whoever did that.
      Persistent = lib.mkForce false;
      RandomizedDelaySec = lib.mkForce 0;
      AccuracySec = "1s";
    };

    # How desktop-update knows that its timer woke the machine.
    systemd.services.desktop-update-resumed = {
      description = "Note when this machine resumed";
      wantedBy = [ "suspend.target" ];
      after = [ "suspend.target" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${pkgs.coreutils}/bin/touch /run/desktop-update/resumed";
      };
    };

    systemd.user.paths.desktop-update-ask = {
      description = "Watch for an update that needs you, or was applied live";
      wantedBy = [ "graphical-session.target" ];
      partOf = [ "graphical-session.target" ];
      pathConfig.PathChanged = [ "/run/desktop-update/pending" "/run/desktop-update/applied" ];
    };
    systemd.user.services.desktop-update-ask = {
      description = "Announce an update, or ask for the logout or reboot it needs";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe ask;
      };
    };
    systemd.user.services.desktop-update-unlock = {
      description = "Ask again at login and at every unlock";
      wantedBy = [ "graphical-session.target" ];
      partOf = [ "graphical-session.target" ];
      after = [ "graphical-session.target" ];
      path = [ pkgs.glib pkgs.coreutils ];
      script = ''
        ${lib.getExe ask} || true
        gdbus monitor --session --dest org.freedesktop.ScreenSaver --object-path /ScreenSaver |
          while IFS= read -r line; do
            case $line in
              *ActiveChanged*false*) sleep 2; ${lib.getExe ask} || true ;;
            esac
          done
      '';
      serviceConfig = {
        Restart = "always";
        RestartSec = 5;
      };
    };
  };
}
