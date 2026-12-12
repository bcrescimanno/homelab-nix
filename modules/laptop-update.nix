# modules/laptop-update.nix — updates for celes: auto-staging, `update`, `tweak`
#
# homelab-upgrade here STAGES: when main has moved it builds it and makes it the
# next boot's default, then says so on the desktop. It never switches. It tries
# every two hours and skips quietly on battery, offline, or on a metered link.
# A revision that failed is retried once a day. Staging main replaces a `tweak`
# that was never merged at the next boot.
#
# `update` and `tweak` are thin wrappers around nh (build, diff, confirm).
#
#   update   Everything on main, from GitHub. Installs it for the NEXT BOOT and
#            offers the reboot. Never touches the running session: `switch`
#            cannot replace a running kernel, D-Bus or Plasma, and an NVIDIA
#            bump leaves the old module under the new libraries (2026-11-28:
#            "Driver/library version mismatch" until the reboot).
#   tweak    A config change, applied live. Builds ~/code/homelab-nix if it
#            exists (uncommitted edits included; `git add` new files), else
#            main from GitHub. REFUSES anything that needs a reboot, and then
#            activates exactly the path it checked, not a second evaluation.
#
# Extra arguments go to nh, e.g. to try an unpushed dotfiles change:
#   tweak --override-input dotfiles path:$HOME/code/dotfiles
#
# tweak's first test is the nixpkgs revision, not a package list: any nixpkgs
# move can change Qt, Plasma or D-Bus under the session. The boot-component
# comparison after it catches same-nixpkgs changes (kernel params, modules, a
# driver patch). It compares with the BOOTED system, which is what is running.
#
# No health check or rollback runs after any of these: they would test the
# running system, which staging does not change. The previous generation is in
# the boot menu.
#
# --fallback: away from the LAN cache.theshire.io may be unreachable, and then
# Nix must build or use cache.nixos.org rather than fail.

{ config, lib, pkgs, inputs, ... }:

let
  host = config.networking.hostName;
  remote = "github:bcrescimanno/homelab-nix";
  rev = inputs.nixpkgs.rev;

  # Prompts default to no, and EOF counts as no.
  common = ''
    if (( EUID == 0 )); then
      echo "Run this as yourself; nh asks for root when it needs it." >&2
      exit 1
    fi
    confirm() {
      local reply=""
      read -r -p "$1 [y/N] " reply || true
      [[ $reply == [yY] ]]
    }
    for online in /sys/class/power_supply/A*/online; do
      if [[ -r $online && $(< "$online") == 0 ]]; then
        echo "On battery: anything not in a binary cache will be compiled here."
        confirm "Continue?" || exit 1
      fi
    done
  '';

  # Is a reboot worth it? Yes if the next boot's system is not the one running,
  # or is, but was switched to live over an older kernel, modules (which carry
  # NVIDIA's) or systemd. Comparing with the booted system alone called every
  # deploy or tweak a pending update. Resolved through `activate`: deploy-rs
  # installs a wrapper, so the profile's own path never equals a system's.
  pendingFn = ''
    next=$(dirname "$(readlink -f /nix/var/nix/profiles/system/activate)")
    reboot_pending() {
      local part
      [[ $next == "$(readlink -f /run/current-system)" ]] || return 0
      for part in kernel kernel-modules systemd; do
        if [[ $(readlink -f "/run/booted-system/$part") != "$(readlink -f "$next/$part")" ]]; then
          return 0
        fi
      done
      ! cmp -s /run/booted-system/kernel-params "$next/kernel-params"
    }
  '';

  # "Restart to finish updating", as a critical notification: it stays until
  # dismissed. A normal one showed for a few seconds once, after staging, and
  # was missed (2026-12-12). Run in brian's session by homelab-stage after it
  # stages, and again at every login and unlock by update-ready-unlock, until
  # the reboot. Quiet while the screen is locked (the unlock asks), and it
  # replaces its own previous notice instead of stacking one per unlock.
  readyAsk = pkgs.writeShellApplication {
    name = "update-ready-ask";
    runtimeInputs = [ pkgs.coreutils pkgs.diffutils pkgs.glib pkgs.libnotify ];
    text = ''
      ${pendingFn}
      if ! reboot_pending; then exit 0; fi
      locked=$(gdbus call --session --dest org.freedesktop.ScreenSaver \
        --object-path /ScreenSaver --method org.freedesktop.ScreenSaver.GetActive) || locked=""
      if [[ $locked == "(true,)" ]]; then exit 0; fi

      idfile=''${XDG_RUNTIME_DIR:-/run/user/$UID}/update-ready-id
      replace=()
      if [[ -s $idfile ]]; then replace=(-r "$(< "$idfile")"); fi
      notify-send -p -u critical -a update "''${replace[@]}" \
        "Restart to finish updating" \
        "An update is installed and takes effect at the next restart." > "$idfile.new"
      mv "$idfile.new" "$idfile"
    '';
  };

  update = pkgs.writeShellApplication {
    name = "update";
    runtimeInputs = [ config.programs.nh.package pkgs.coreutils pkgs.diffutils ];
    text = common + ''
      nh os boot --ask --refresh --fallback --diff always \
        -H ${host} ${remote} "$@"

      ${pendingFn}
      if ! reboot_pending; then
        echo "Nothing to reboot into."
        exit 0
      fi
      echo "The default boot entry is now $(basename "$next")."
      if confirm "Reboot now?"; then
        systemctl reboot
      else
        echo "It takes effect at the next reboot."
      fi
    '';
  };

  tweak = pkgs.writeShellApplication {
    name = "tweak";
    runtimeInputs = [
      config.programs.nh.package
      config.nix.package
      pkgs.coreutils
      pkgs.diffutils
      pkgs.gnugrep
    ];
    text = common + ''
      flake="$HOME/code/homelab-nix"
      if [[ ! -e $flake/flake.nix ]]; then
        flake=${remote}
      fi
      echo "Building from $flake"

      tmp=$(mktemp -d)
      trap 'rm -rf "$tmp"' EXIT
      nh os build --refresh --fallback --diff always \
        -H ${host} --out-link "$tmp/result" "$flake" "$@"
      new=$(readlink -f "$tmp/result")
      booted=$(readlink -f /run/booted-system)

      reasons=()
      rev_of() { "$1/sw/bin/nixos-version" --json | ${lib.getExe pkgs.jq} -r .nixpkgsRevision; }
      old_rev=$(rev_of "$booted")
      new_rev=$(rev_of "$new")
      if [[ $old_rev != "$new_rev" || -z $new_rev || $new_rev == null ]]; then
        reasons+=("nixpkgs ''${old_rev:0:10} -> ''${new_rev:0:10}")
      fi
      for part in kernel kernel-modules initrd systemd firmware; do
        if [[ $(readlink -f "$booted/$part") != "$(readlink -f "$new/$part")" ]]; then
          reasons+=("$part")
        fi
      done
      if ! cmp -s "$booted/kernel-params" "$new/kernel-params"; then
        reasons+=("kernel parameters")
      fi
      nvidia_of() { nix-store -qR "$1" | grep -E -- '-nvidia-(x11|open)-' | sort || true; }
      if [[ $(nvidia_of "$booted") != "$(nvidia_of "$new")" ]]; then
        reasons+=("NVIDIA driver")
      fi

      if (( ''${#reasons[@]} > 0 )); then
        echo
        echo "Not applied. This differs from the booted system in ways that need a reboot:" >&2
        printf '  - %s\n' "''${reasons[@]}" >&2
        echo "Use 'update' for what is on main (an already-installed update just needs a reboot)." >&2
        echo "For a local checkout: nh os boot --ask -H ${host} $flake" >&2
        exit 2
      fi
      if [[ $new == "$(readlink -f /run/current-system)" ]]; then
        echo "Already running this."
        exit 0
      fi
      confirm "Apply now?" || exit 1
      nh os switch --diff never "$new"
    '';
  };

  stage = pkgs.writeShellApplication {
    name = "homelab-stage";
    runtimeInputs = [
      pkgs.git
      pkgs.coreutils
      pkgs.diffutils
      pkgs.gnugrep
      pkgs.util-linux
      pkgs.libnotify
      pkgs.systemd
      config.nix.package
      config.system.build.nixos-rebuild
    ];
    text = ''
      state=/var/lib/homelab-upgrade
      ask() {
        runuser -u brian -- env XDG_RUNTIME_DIR=/run/user/1000 \
          DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
          ${lib.getExe readyAsk} || true
      }

      # NMMetered: 1 = yes, 3 = guessed yes.
      metered=$(busctl get-property org.freedesktop.NetworkManager \
        /org/freedesktop/NetworkManager org.freedesktop.NetworkManager Metered || true)
      if [[ $metered == "u 1" || $metered == "u 3" ]]; then
        echo "metered connection, skipping"
        exit 0
      fi

      # DNS is often not up yet just after a resume.
      rev=""
      for _ in {1..10}; do
        rev=$(timeout 20 git ls-remote https://github.com/bcrescimanno/homelab-nix refs/heads/main | cut -f1) || rev=""
        if [[ -n $rev ]]; then break; fi
        sleep 15
      done
      if ! grep -qE '^[0-9a-f]{40}$' <<< "$rev"; then
        echo "GitHub unreachable, trying again later"
        exit 0
      fi

      if [[ -e $state/staged && $(< "$state/staged") == "$rev" ]]; then
        echo "$rev already staged"
        exit 0
      fi
      if [[ -e $state/failed && $(< "$state/failed") == "$rev" ]] &&
        (( $(date +%s) - $(stat -c %Y "$state/failed") < 86400 )); then
        echo "$rev failed less than a day ago, not retrying yet"
        exit 0
      fi

      echo "$rev" > "$state/failed"
      nixos-rebuild boot --fallback --flake "${remote}/$rev#${host}"
      echo "$rev" > "$state/staged"
      rm -f "$state/failed"

      ask
    '';
  };

  # Measures what is RUNNING against main: the revision is baked in, as in
  # flake-freshness.nix. Quiet unless main has actually moved on.
  reminder = pkgs.writeShellApplication {
    name = "update-reminder";
    runtimeInputs = [ pkgs.curl pkgs.jq pkgs.libnotify pkgs.coreutils ];
    text = ''
      lock=$(curl -fsSL --max-time 30 --retry 5 --retry-delay 20 --retry-all-errors \
        https://raw.githubusercontent.com/bcrescimanno/homelab-nix/main/flake.lock) || {
        # Not an all-clear: say so once the running system is old regardless.
        age=$(( ($(date +%s) - ${toString inputs.nixpkgs.lastModified}) / 86400 ))
        if (( age > 21 )); then
          notify-send -a update "System is $age days old" "Couldn't check for updates. Run: update"
        fi
        exit 0
      }
      # The root input's node name is not reliably "nixpkgs".
      read -r rev modified < <(jq -r '
        .nodes[.nodes[.root].inputs.nixpkgs].locked | "\(.rev) \(.lastModified)"' <<< "$lock")
      behind=$(( (modified - ${toString inputs.nixpkgs.lastModified}) / 86400 ))
      echo "running ${rev}, main $rev, $behind days apart"
      if [[ $rev != ${rev} ]] && (( behind > 10 )); then
        notify-send -a update "$behind days of updates waiting" "Run: update"
      fi
    '';
  };
in
{
  programs.nh.enable = true;
  environment.systemPackages = [ update tweak ];

  systemd.services.homelab-upgrade = {
    description = lib.mkForce "Stage the latest homelab-nix for the next boot";
    serviceConfig.ExecStart = lib.mkForce (lib.getExe stage);
    unitConfig = {
      ConditionACPower = true;
      # The check and its rollback examine the running system; see the header.
      OnSuccess = lib.mkForce [ ];
    };
  };
  systemd.timers.homelab-upgrade.timerConfig.OnCalendar = lib.mkForce "00/2:00";

  systemd.user.services.update-ready-unlock = {
    description = "Ask for the restart a staged update needs, at login and every unlock";
    unitConfig.ConditionUser = "brian";
    wantedBy = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    path = [ pkgs.glib pkgs.coreutils ];
    script = ''
      ${lib.getExe readyAsk} || true
      gdbus monitor --session --dest org.freedesktop.ScreenSaver --object-path /ScreenSaver |
        while IFS= read -r line; do
          case $line in
            *ActiveChanged*false*) sleep 2; ${lib.getExe readyAsk} || true ;;
          esac
        done
    '';
    serviceConfig = {
      Restart = "always";
      RestartSec = 5;
    };
  };

  systemd.user.services.update-reminder = {
    description = "Remind when this system is well behind main";
    unitConfig.ConditionUser = "brian";
    restartIfChanged = false;
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe reminder;
    };
  };
  systemd.user.timers.update-reminder = {
    description = "Daily update reminder";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "12:00";
      Persistent = true;
      RandomizedDelaySec = "5m";
    };
  };
}
