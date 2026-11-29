# modules/laptop-update.nix — on-demand updates for celes: `update` and `tweak`
#
# Both are thin wrappers around nh (build, package diff, confirm).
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
# No health check or rollback runs after either one, unlike homelab-upgrade:
# someone is at the keyboard. The previous generation is in the boot menu.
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

  update = pkgs.writeShellApplication {
    name = "update";
    runtimeInputs = [ config.programs.nh.package pkgs.coreutils ];
    text = common + ''
      nh os boot --ask --refresh --fallback --diff always \
        -H ${host} ${remote} "$@"

      # Compare through `activate`: deploy-rs installs a wrapper around the
      # system, so the profile's own path never equals the booted one.
      next=$(dirname "$(readlink -f /nix/var/nix/profiles/system/activate)")
      if [[ $next == "$(readlink -f /run/booted-system)" ]]; then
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

  # Updates are on demand here. The service stays (and deploy still works);
  # only its schedule goes, so nothing switches a running session by itself.
  systemd.timers.homelab-upgrade.wantedBy = lib.mkForce [ ];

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
