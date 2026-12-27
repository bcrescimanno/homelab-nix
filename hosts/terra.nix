# hosts/terra.nix — host-specific configuration for terra.
#
# terra is the living-room games console: AMD Ryzen 7 5700X3D, NVIDIA RTX 5070
# Ti (Blackwell, GB203), on the TV. It boots straight into Steam's Gaming Mode
# (the Steam Deck UI) via Jovian-NixOS, with Plasma 6 behind "Switch to
# Desktop". It is the only host here that is not a server.
#
# WHY NOT SteamOS: as of 2026-10 SteamOS has no public NVIDIA driver stack;
# Valve's own estimate was "not before late 2026", with no promise that
# Blackwell is in the first wave. Bazzite's deck-nvidia image was the other
# candidate and is the lower-effort couch experience, but it would be the one
# machine in the house managed differently. Revisit if SteamOS ships NVIDIA.
#
# NVIDIA CAVEAT: Jovian is developed on AMD hardware and says NVIDIA "may have
# issues". Known so far (2026): Remote Play broken in the NVIDIA gamescope
# session (upstream gamescope PR #2094), and a one-minute black screen that
# turned out to be bluez timing out with no adapter present (Jovian #542).
#
# FIRST THING TO CHECK after install: on Arch with the 595.x driver, gamescope's
# DRM backend flickered along the bottom of the screen on this card (NVIDIA bug
# 5240452). This config runs gamescope again, on 615.x. If the flicker is back,
# the fallback is greetd → Hyprland → `steam -gamepadui` with no gamescope —
# i.e. replace jovian.steam.autoStart, not the whole host. (615.x fixed that
# flicker, but a different corruption needed direct scan-out turned off — see
# the gamescope script under Gaming Mode.)
#
# ---------------------------------------------------------------------------
# Initial installation via nixos-anywhere (same recipe as orthanc). This WIPES
# the disk named in disko.devices below — check it against `lsblk` on terra.
#
#   age-keygen -o /tmp/terra-age-key.txt          # public key → .sops.yaml
#   mkdir -p /tmp/terra-extra/var/lib/sops-nix
#   cp /tmp/terra-age-key.txt /tmp/terra-extra/var/lib/sops-nix/key.txt
#
#   # Bluetooth pairings, so controllers work at first boot. They are keyed by
#   # the adapter's MAC, which the wipe does not change. Taken from Arch BEFORE
#   # the wipe; root-owned 0700 on the target, as bluez expects.
#   # (Arch's sudo wants a password, so -t; a tty mangles binary, so via a file)
#   ssh -t brian@terra 'sudo tar -C / -cf /tmp/bt.tar var/lib/bluetooth && sudo chown brian /tmp/bt.tar'
#   scp brian@terra:/tmp/bt.tar /tmp/bt.tar && tar -C /tmp/terra-extra -xf /tmp/bt.tar
#
#   nix run github:nix-community/nixos-anywhere -- \
#     --flake .#terra \
#     --extra-files /tmp/terra-extra \
#     root@<ip>
# ---------------------------------------------------------------------------

{ config, pkgs, lib, inputs, ... }:

let
  # A unit that holds a sleep inhibitor for exactly as long as `unit` runs —
  # see "Upgrades & health".
  sleepInhibitor = unit: why: {
    description = "Inhibit sleep: ${why}";
    wantedBy = [ "${unit}.service" ];
    bindsTo = [ "${unit}.service" ];
    serviceConfig.ExecStart = "${pkgs.systemd}/bin/systemd-inhibit --what=sleep:idle --who=${unit} --why='${why}' --mode=block ${pkgs.coreutils}/bin/sleep infinity";
  };

  # Exits 0 while some SSH connection is running something — see "Never
  # suspend under an SSH session". The user-side sshd process is
  # `sshd-session: user@…` (OpenSSH 9.8+; `sshd:` before), and an idle
  # multiplexed master has no children.
  sshSessionActive = pkgs.writeShellScript "ssh-session-active" ''
    for pid in $(${pkgs.procps}/bin/pgrep -f '^sshd(-session)?: [^ ]+@'); do
      ${pkgs.procps}/bin/pgrep -P "$pid" >/dev/null && exit 0
    done
    exit 1
  '';

  # Gets the picture back on the TV — see "Display recovery", and log every
  # occurrence in hosts/terra-display-glitches.md. `resume` (the
  # post-resume unit) acts only if the HDMI connector stayed disconnected
  # after waking; `now` (by hand: `sudo terra-display-recover now`) always
  # re-probes and restarts whichever session is up.
  displayRecover = pkgs.writeShellApplication {
    name = "terra-display-recover";
    runtimeInputs = with pkgs; [ coreutils curl procps systemd util-linux kdePackages.libkscreen ];
    text = ''
      mode=''${1:-now}
      user=${config.jovian.steam.user}
      uid=$(id -u "$user")
      status=$(echo /sys/class/drm/card*-HDMI-A-1/status)

      connected() { [ "$(cat "$status")" = connected ]; }
      gaming() { systemctl --user -M "$user@" is-active --quiet gamescope-session.service; }
      notify() {
        curl -s --connect-timeout 5 --max-time 20 --retry 5 --retry-delay 5 --retry-all-errors \
          -H "Title: $1" -H "Priority: $2" -H "Tags: tv" -d "$3" \
          http://10.0.1.9:2586/homelab >/dev/null || true
      }

      if [ "$mode" = resume ]; then
        # Normally gamescope sees the TV within a second of resume, even with
        # the TV in standby; 15s of disconnected is the failure, not a slow TV.
        for _ in $(seq 15); do
          connected && { echo "HDMI connected after resume, nothing to do"; exit 0; }
          sleep 1
        done
        echo "HDMI still disconnected 15s after resume, forcing a re-probe"
      fi

      # The kernel reads the cached state; writing `detect` makes the driver
      # probe the port again, and fires the hotplug the compositor missed.
      for _ in $(seq 6); do
        echo detect > "$status"
        connected && break
        sleep 5
      done
      if ! connected; then
        echo "HDMI still disconnected after re-probing; is the TV unplugged?"
        notify "terra: no TV on HDMI" 3 "HDMI-A-1 stayed disconnected after a forced re-probe ($mode). Nothing restarted."
        exit 0
      fi

      if gaming; then
        # The re-probe brings the picture back, but gamescope's output state
        # comes back corrupted (smeared/repeated regions, while its own
        # screenshot is clean). Only a fresh gamescope clears it. Restarting
        # the unit is refused (RefuseManualStart); SIGTERM ends the session
        # and SDDM's Relogin=true starts a new one.
        echo "restarting the Gaming Mode session"
        systemctl --user -M "$user@" kill gamescope-session.service
        for _ in $(seq 60); do
          sleep 1
          if gaming; then
            echo "Gaming Mode is back"
            notify "terra: display recovered" 2 "HDMI re-probed and Gaming Mode restarted ($mode)."
            exit 0
          fi
        done
        echo "Gaming Mode did not come back within 60s"
        notify "terra: Gaming Mode did not come back" 4 "Killed gamescope-session to recover the display ($mode); no new session after 60s. Check journalctl -u display-manager."
        exit 1
      fi

      # Desktop Mode: KWin takes the hotplug itself; cycling DPMS is what got
      # a dark TV back there (2026-10-12). Harmless if the screen was fine.
      if pgrep -u "$user" -f bin/plasmashell >/dev/null; then
        echo "cycling DPMS in Desktop Mode"
        runuser -u "$user" -- env XDG_RUNTIME_DIR="/run/user/$uid" WAYLAND_DISPLAY=wayland-0 \
          DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" \
          sh -c 'kscreen-doctor --dpms off; sleep 5; kscreen-doctor --dpms on' || true
      fi
      notify "terra: display recovered" 2 "HDMI re-probed ($mode)."
    '';
  };
in
{
  # ---------------------------------------------------------------------------
  # Identity
  # ---------------------------------------------------------------------------

  networking.hostName = "terra";

  # Steam and the NVIDIA driver are both unfree, and so is a long tail of
  # Steam's runtime dependencies — a predicate would be a list nobody keeps
  # current. Scoped to this host; the servers stay free-only.
  nixpkgs.config.allowUnfree = true;

  # ---------------------------------------------------------------------------
  # Boot & Disk
  # ---------------------------------------------------------------------------

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  # A console nobody sees boot: keep the generation menu reachable (hold a key)
  # for rollbacks, but don't sit on it.
  boot.loader.timeout = 1;

  # Mainline, not the LTS default every server runs: terra is a desktop on an
  # out-of-tree NVIDIA driver, and 7.x + 615.x is the pairing it ran on Arch.
  # If nixpkgs moves _latest past what the driver supports, the nightly build
  # fails before switching and terra stays on its current system.
  boot.kernelPackages = pkgs.linuxPackages_latest;
  boot.kernelParams = [ "amd_pstate=active" ];
  hardware.cpu.amd.updateMicrocode = true;

  # Gigabyte AB350N-Gaming WIFI: the Realtek RTL8111 NIC (rtl_nic), the Intel
  # 3165 Wi-Fi and its 8087:0a2a Bluetooth all load firmware from
  # linux-firmware. Without this, Bluetooth controllers have no adapter.
  hardware.enableRedistributableFirmware = true;

  disko.devices = {
    disk.main = {
      type = "disk";
      # Samsung 980 PRO 1TB — terra's ONLY disk, so installing replaces Arch
      # and everything on it. Steam games are re-downloaded, not restored;
      # back up anything non-Steam first.
      # By id rather than /dev/nvme0n1 so this can never name another disk.
      device = "/dev/disk/by-id/nvme-Samsung_SSD_980_PRO_1TB_S5P2NS0X203728Y";
      content = {
        type = "gpt";
        partitions = {
          boot = {
            size = "1G"; # room for several kernel+initrd generations
            type = "EF00";
            content = {
              type = "filesystem";
              format = "vfat";
              mountpoint = "/boot";
              mountOptions = [ "umask=0077" ];
            };
          };
          root = {
            size = "100%";
            content = {
              type = "filesystem";
              format = "ext4";
              mountpoint = "/";
            };
          };
        };
      };
    };
  };

  # ---------------------------------------------------------------------------
  # Graphics — NVIDIA
  # ---------------------------------------------------------------------------
  #
  # `open = true` is not a preference: Blackwell is supported ONLY by the open
  # kernel modules. `latest` (the new-feature branch, 615.x at the 2026-10-07
  # lock) rather than `stable`, which in nixpkgs aliases the long-lived
  # production branch (595.x) — gamescope/Proton fixes on NVIDIA land in the
  # feature branch first. It is the same driver terra ran on Arch.
  services.xserver.videoDrivers = [ "nvidia" ];
  hardware.graphics = {
    enable = true;
    enable32Bit = true; # 32-bit games and parts of the Steam runtime
  };
  hardware.nvidia = {
    open = true;
    package = config.boot.kernelPackages.nvidiaPackages.latest;
    # gamescope drives the display through KMS; without modesetting there is no
    # DRM device for it to take.
    modesetting.enable = true;
    # Saves VRAM across suspend (NVreg_PreserveVideoMemoryAllocations) so
    # sleeping from Gaming Mode does not come back to a corrupted session.
    powerManagement.enable = true;
  };

  # ---------------------------------------------------------------------------
  # Gaming Mode — Jovian-NixOS
  # ---------------------------------------------------------------------------
  #
  # autoStart replaces a display manager: SDDM auto-logs brian straight into
  # the gamescope session, and "Switch to Desktop" lands in Plasma. Plasma
  # rather than the Hyprland setup terra ran on Arch because it is Jovian's
  # documented desktop and SteamOS's own — Desktop Mode is the fallback for the
  # odd non-Steam task, not somewhere anyone lives.
  #
  # The Arch install passed `gamescope -r 120`; in Gaming Mode the refresh rate
  # is Steam's own Settings → Display, so it is set there, not here.
  jovian.steam = {
    enable = true;
    autoStart = true;
    user = "brian";
    desktopSession = "plasma";
  };

  # useSteamOSConfig (on by default with jovian.steam.enable) brings Valve's
  # sysctls, bluetooth config, zram and earlyoom — wanted. Its kernel cmdline
  # is NOT wanted: besides inert amdgpu.* tuning it sets `amd_iommu=off` and
  # `ttm.pages_min=2097152` (an 8 GiB TTM floor, sized for the Deck's shared
  # memory — half of terra's RAM). Both are Deck assumptions.
  jovian.steamos.enableDefaultCmdlineConfig = false;

  # No screen reader. Jovian's steam module and plasma6 both default
  # services.orca.enable on, which installs orca.service for steamos-manager
  # to start whenever Steam's ScreenReaderEnabled is set. A Steam first-run
  # setup after a CMOS reset (2026-12-12) left that flag on, and Orca then
  # ran in every Gaming Mode session. Without the unit there is nothing for
  # the Steam toggle to start. Jovian also adds an EnvironmentFile drop-in for
  # orca.service, which on its own would generate a stub unit; masking it
  # leaves nothing behind that a toggle could start.
  services.orca.enable = false;
  systemd.user.services.orca.enable = false;

  # Direct scan-out is off: gamescope composites every frame itself instead of
  # handing a client's buffer straight to a KMS plane. With scan-out on, the TV
  # intermittently showed screen-wide corruption — smeared colours, regions
  # repeated elsewhere, flicker — while `gamescopectl screenshot` of the same
  # moment was clean, i.e. the frames were right and the plane was misreading
  # them. Proven by A/B on 2026-10-10 (615.71.09, gamescope 3.16.30, 4K60
  # HDR): `gamescopectl composite_force 0` brought the corruption back the
  # instant it was set, `1` cleared it. It comes and goes because gamescope
  # only scans out when a single client buffer can be shown as-is. Desktop
  # Mode (KWin, SDR) never showed it. The cost is one extra composite pass per
  # frame — nothing on this GPU.
  #
  # Set through gamescope's Lua config rather than `--force-composition`,
  # because Jovian's session script owns the command line; gamescope runs
  # every .lua under /etc/gamescope at startup. Retest after a driver bump by
  # flipping the convar live (see above) — if scan-out stays clean, drop this.
  environment.etc."gamescope/scripts/90-terra-force-composition.lua".text = ''
    gamescope.convars.composite_force.value = true
  '';

  # Steam's Settings → Software Updates asks Jovian's `steamos-update check`
  # stub, which reports "restart pending" (exit 8) when the booted kernel and
  # the system profile's kernel differ — compared with a bare `readlink`, i.e.
  # by symlink TARGET. deploy-rs installs an `activatable-nixos-system-*`
  # wrapper whose `kernel` points at the inner toplevel's `kernel`, not at the
  # bzImage, so after any `deploy terra` the strings differ while the kernel is
  # identical: a permanent yellow "!" that "Restart" (a real reboot) never
  # clears. `readlink -f` compares what the links resolve to, which keeps the
  # check honest for a real kernel update. Upstream: Jovian-NixOS
  # pkgs/jovian-stubs/holo-update.
  #
  # Not in flake.nix's overlayWorkarounds: that probe builds a nixpkgs package
  # unpatched, and this is neither. --replace-fail is the probe instead — once
  # upstream changes the line, terra's build fails and this block goes, in the
  # same PR as the jovian lock bump. mkAfter: it must apply after Jovian's own
  # overlay, which is what defines jovian-stubs.
  nixpkgs.overlays = lib.mkAfter [
    (final: prev: {
      jovian-stubs = prev.jovian-stubs.overrideAttrs (old: {
        buildCommand = old.buildCommand + ''
          for f in $out/bin/holo-update $out/bin/steamos-polkit-helpers/steamos-update; do
            substituteInPlace "$f" \
              --replace-fail '"$(readlink /run/booted-system/kernel)"' '"$(readlink -f /run/booted-system/kernel)"' \
              --replace-fail '"$(readlink /nix/var/nix/profiles/system/kernel)"' '"$(readlink -f /nix/var/nix/profiles/system/kernel)"'
          done
        '';
      });
    })

    # gamescope{,-session} held at 3.17.0 / 3.17.0-3. Jovian 44bbab0b
    # (2026-12-16) moved both to 3.17.1 and the first boot on it gave type-D
    # scan-out corruption (hosts/terra-display-glitches.md, 2026-12-16) that a
    # cold power-off did not clear; one-shot booting the previous generation —
    # whose only display-path difference is these two packages — did. Pinned
    # to Jovian's own previous sources, so this is exactly what gen 41 ran.
    #
    # Not in overlayWorkarounds for the same reason as jovian-stubs: its probes
    # see plain nixpkgs, not Jovian's gamescope. The throw is the probe: once
    # Jovian moves past the `known` versions the lock PR fails to evaluate
    # terra, and the new version gets retested (one-shot boot, then delete
    # this block).
    #
    # Jovian d8f1b9cc (2026-12-18) moved both to 3.17.2 and fired this on lock
    # PR #1159. 3.17.2 is NOT retested yet: it was added to `known` to unblock
    # the lock while terra stays on 3.17.0 (3.17.1 stays listed only so this
    # evaluates against the lock from before that PR). Retest 3.17.2 (or
    # whatever is current) and delete this block — extending `known` again only
    # defers it.
    #
    # The module takes both from the pkgs.jovianPackages scope (top-level
    # pkgs.gamescope is nixpkgs' and unused by the session), hence
    # overrideScope; the scope's gamescope-wsi is `self.gamescope.override`,
    # so it follows the pin as it followed Jovian's.
    #
    # Pinning gamescope's source was not enough: gamescope is also built
    # whole from gen 47's nixpkgs (inputs.nixpkgs-terra-display), which
    # yields gen 47's exact store path (c4b7qxlz…-gamescope-3.17.0). On
    # 2026-12-25 the first lock in a week rebuilt the same 3.17.0 source
    # against newer deps and type D came back on every boot, cold included
    # (hosts/terra-display-glitches.md, 2026-12-25). Bisected on terra:
    #   - holding wlroots 0.20.2 + Xwayland 24.1.15 only: still corrupt, with
    #     libinput 1.33.0 / libwacom 2.20.1 and today's toolchain left as
    #     the only differences in gamescope's loaded libraries;
    #   - gamescope from the old nixpkgs, everything else today's: clean.
    # So the cause is one of libinput 1.33, libwacom 2.20.1 or the toolchain
    # rebuild — not yet narrowed further. gamescope is its own process, so
    # its old closure never shares an address space with today's libraries
    # (the NVIDIA userspace it loads comes from /run/opengl-driver, as it
    # did in gen 47). When retiring this pin, retest with today's nixpkgs
    # and compare gamescope's closure, not just its version.
    (final: prev: {
      jovianPackages = prev.jovianPackages.overrideScope (jfinal: jprev:
      let
        displayPkgs = import inputs.nixpkgs-terra-display {
          inherit (final.stdenv.hostPlatform) system;
        };
        known = [ "3.17.1" "3.17.2" ];
        check = pkg: v:
          if !(builtins.elem v known) then
            throw "terra: Jovian's ${pkg} is now ${v}, past the ${final.lib.last known} this pin was written against. Retest it on terra (hosts/terra-display-glitches.md, 2026-12-16) and delete the gamescope pin in hosts/terra.nix."
          else true;
      in {
        gamescope = assert check "gamescope" jprev.gamescope.version;
          displayPkgs.gamescope.overrideAttrs (old: {
            version = "3.17.0";
            src = final.fetchFromGitHub {
              owner = "ValveSoftware";
              repo = "gamescope";
              rev = "3.17.0";
              fetchSubmodules = true;
              hash = "sha256-7+KC69Ps86IkICMJdtg2x9b0A6SwE7ITKP0yibZ2bx8=";
            };
          });
        # Session versions carry a package release ("3.17.1-1"); compare the
        # gamescope part only.
        gamescope-session = assert check "gamescope-session"
          (builtins.head (final.lib.splitString "-" jprev.gamescope-session.version));
          jprev.gamescope-session.overrideAttrs (old: {
            version = "3.17.0-3";
            src = final.fetchFromGitHub {
              owner = "Jovian-Experiments";
              repo = "PKGBUILDs-mirror";
              rev = "jupiter-main/gamescope-3.17.0-3";
              hash = "sha256-de8Pff7NTqHlEaZtvEbrlrgZ6WB8xewxw+1iDgSet8k=";
            };
          });
      });
    })
  ];

  # Steam runs as brian, so the couch session gets the same home-manager
  # profile as every other machine (the Arch install's separate `gamers`
  # account is retired). The trade-off is accepted knowingly: brian is in
  # wheel and base.nix makes wheel passwordless, so every game and Proton
  # prefix runs as a user with root a `sudo` away.
  users.users.brian.extraGroups = [ "networkmanager" ];

  services.desktopManager.plasma6.enable = true;

  # No DrKonqi. Its coredump processor runs for every systemd-coredump and
  # hands the dump to a per-user launcher; on terra that launcher itself
  # aborts, which is a new coredump, which starts the processor again — a
  # self-feeding loop at ~2 dumps/s from 2026-10-09 (set off by a burst of
  # RetroArch crashes) until this landed: 5,221 dumps in three days. A crash
  # dialog is useless on a console anyway; coredumpctl still has every dump.
  # Masked rather than excluded: the plasma6 module adds the unit through
  # systemd.packages unconditionally, the package carries its own
  # systemd-coredump@.service.wants link, and excludePackages left drkonqi in
  # the profile anyway (other Plasma packages pull it in). The binaries stay;
  # nothing starts them.
  systemd.services."drkonqi-coredump-processor@".enable = false;

  # brian has no password (users.mutableUsers = false, keys only), so a Plasma
  # lock screen would be a lock nobody can open. Gaming Mode never locks.
  environment.etc."xdg/kscreenlockerrc".text = ''
    [Daemon]
    Autolock=false
    LockOnResume=false
  '';

  # Steam is an X11 client, and in Desktop Mode it drives the controller as a
  # mouse/keyboard by injecting input through Xwayland. KWin 6 gates that
  # behind kwin_eis_prompter's "steam is asking to control input devices"
  # dialog — which the controller cannot answer, because the controller IS
  # that input: it goes dead the moment the dialog appears (2026-10-09, first
  # Desktop Mode launch). Pre-allowing the client name is what the dialog's
  # own "Always allow" checkbox writes. Accepted trade-off on a console: any
  # X11 app calling itself "steam" can inject input. System-level /etc/xdg so
  # a fresh home directory never sees the dialog; KWin reads it at startup.
  # SteamOS puts a "Return to Gaming Mode" icon on the desktop; Jovian does not
  # ship one, which left Desktop Mode with no way back (2026-10-09). Plasma's
  # Log Out is NOT a substitute: "Switch to Desktop" leaves an SDDM one-shot
  # (/etc/sddm.conf.d/zzt-holo-temp-login.conf, Session=plasma.desktop) that
  # steamos-manager only cleans at the start of a graphical session, so a
  # relogin can land straight back in Plasma. steamosctl is SteamOS's own path
  # and handles that file. In the app launcher, and on the desktop (Plasma
  # only shows a ~/Desktop launcher that is executable — hence the flag).
  environment.systemPackages = [
    displayRecover # see "Display recovery"
    (pkgs.makeDesktopItem {
      name = "return-to-gaming-mode";
      desktopName = "Return to Gaming Mode";
      exec = "steamosctl switch-to-game-mode";
      icon = "steam";
      categories = [ "Game" ];
    })
  ];
  home-manager.users.brian.home.file."Desktop/Return to Gaming Mode.desktop" = {
    executable = true;
    text = ''
      [Desktop Entry]
      Type=Application
      Name=Return to Gaming Mode
      Exec=steamosctl switch-to-game-mode
      Icon=steam
    '';
  };

  environment.etc."xdg/kwinrc".text = ''
    [Xwayland]
    XwaylandEisNoPromptApps=steam
  '';

  # Steam's LAN game-transfer and Remote Play ports. Remote Play is currently
  # broken under NVIDIA gamescope anyway (see header); the transfer port is the
  # one that matters.
  programs.steam = {
    remotePlay.openFirewall = true;
    localNetworkGameTransfers.openFirewall = true;
  };

  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  # ---------------------------------------------------------------------------
  # Networking
  # ---------------------------------------------------------------------------
  #
  # 10.0.1.215 is a DHCP reservation on the UDM Pro, and Blocky maps
  # terra.home.theshire.io to it statically (modules/dns.nix) so the name
  # resolves the moment WoL fires, before any lease exists.
  #
  # NetworkManager rather than the dhcpcd every other host uses: the Steam Deck
  # UI talks to it for its network settings, and its first-run setup cannot
  # complete without it (Jovian warns at eval time when it is off).
  networking.networkmanager.enable = true;

  # Wake-on-LAN on enp9s0 (RTL8111, 1c:1b:0d:9a:b4:a8). terra suspends rather
  # than powering off, and is woken from suspend over the LAN. On Arch this was
  # the NetworkManager profile's `wake-on-lan=magic`; NM re-applies its setting
  # on every activation, so it — not a .link file like orthanc's — is the one
  # place that must say magic, or NM would quietly disarm it. Set as the global
  # default because the wired profile is NM's auto-created one.
  #
  # The value is the NM_SETTING_WIRED_WAKE_ON_LAN flag as an INTEGER (64 =
  # magic). NetworkManager.conf parses this key numerically, unlike nmcli: the
  # string "magic" fails to parse, falls back to `ignore` with nothing logged,
  # and the first install booted with ethtool showing `Wake-on: d`.
  networking.networkmanager.settings.connection."ethernet.wake-on-lan" = 64;

  # ---------------------------------------------------------------------------
  # Sleep
  # ---------------------------------------------------------------------------

  # IN GAMING MODE THIS DOES NOTHING. logind only acts on sessions that report
  # an idle hint, and gamescope never does (IdleSinceHint=0 for the whole
  # session, verified 2026-10-09). What actually sleeps terra there is Steam's
  # own Settings → Power → Sleep → When Plugged In, set to 30 minutes. That
  # lives in Steam's config under ~/.local/share/Steam, not here, so a
  # reinstall must set it again. It is also what puts terra back to sleep after
  # the 05:20 upgrade wake. Kept for Desktop Mode, where Plasma does report idle.
  services.logind.settings.Login = {
    IdleAction = "suspend";
    IdleActionSec = "30min";
  };

  # Wake from suspend with a Bluetooth controller: the Intel BT adapter AND the
  # USB root hub it hangs off must both be wake-enabled (ported from Arch's
  # 90-bt-wakeup.rules). The DEVPATH is the AB350N's xHCI at 02:00.0 — fixed
  # hardware topology, not enumeration order.
  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="usb", ATTRS{idVendor}=="8087", ATTRS{idProduct}=="0a2a", ATTR{power/wakeup}="enabled"
    ACTION=="add", SUBSYSTEM=="usb", ENV{DEVPATH}=="/devices/pci0000:00/0000:00:01.3/0000:02:00.0/usb1", ATTR{power/wakeup}="enabled"
  '';

  # Never suspend under an SSH session (ported from Arch's ssh-sleep-inhibit).
  # Load-bearing for deploys: a 30-minute idle suspend mid-`deploy terra`
  # drops the connection and deploy-rs's magic rollback undoes the deploy.
  #
  # "Under an SSH session" means a connection that is RUNNING something, not
  # merely open. liquidark's ssh config multiplexes (ControlMaster,
  # ControlPersist 30m), so every `ssh terra` leaves an idle master connection
  # behind for half an hour. Counting that as a session vetoed Steam's idle
  # sleep at 21:26 on 2026-10-10, and Steam does not survive a refused sleep:
  # it blanks the screen first and never un-blanks it (the black is Steam's
  # own layer; gamescope kept rendering underneath), so the TV stayed black
  # until a real suspend+wake. An idle master is a user-side
  # `sshd-session: user@…` with no child processes; a shell, a command, or
  # deploy-rs's copy/activate/confirm steps are its children. A logged-in
  # shell sitting at its prompt still counts — that is someone using it.
  # Both units below ask `sshSessionActive` (top of file).
  systemd.services.ssh-sleep-inhibit = {
    description = "Inhibit sleep while SSH sessions are active";
    wantedBy = [ "multi-user.target" ];
    after = [ "sshd.service" ];
    path = [ pkgs.systemd pkgs.coreutils ];
    # Polls every 20s and holds each inhibitor for 30s, so they overlap.
    script = ''
      while true; do
        if ${sshSessionActive}; then
          systemd-inhibit --what=sleep:idle --who=ssh-guard \
            --why="Active SSH session" --mode=block sleep 30 &
        fi
        sleep 20
      done
    '';
    serviceConfig = {
      Restart = "always";
      RestartSec = 5;
    };
  };

  # ...and REFUSE to suspend under one, because the inhibitor above is only
  # advisory. It stops logind's IdleAction, but on Arch a plain
  # `systemctl suspend` from the desktop session got past it (2026-10-08), and
  # Gaming Mode's Sleep button takes that same path. Being RequiredBy
  # sleep.target makes the suspend job itself fail while SSH is up, whoever
  # asked. Safe with this GPU only because no nvidia-suspend/-resume units
  # exist (the driver uses kernel suspend notifiers): a refused suspend cannot
  # strand the GPU half-suspended.
  systemd.services.ssh-sleep-veto = {
    description = "Refuse to sleep while SSH sessions are active";
    requiredBy = [ "sleep.target" ];
    before = [ "sleep.target" ];
    unitConfig = {
      DefaultDependencies = false;
      # Stop again when sleep.target stops after resume, so the check runs on
      # every sleep attempt rather than once.
      StopWhenUnneeded = true;
    };
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      if ${sshSessionActive}; then
        echo "refusing to sleep: active SSH session(s)" >&2
        exit 1
      fi
    '';
  };

  # Stay awake while ES-DE is scraping (a multi-scrape of hundreds of games
  # runs for hours with nobody touching a controller). DESKTOP MODE ONLY, on
  # purpose: in Gaming Mode it is Steam that sleeps the machine, Steam does
  # not check inhibitors before trying, and a refused sleep leaves the TV
  # black (see above) — so there an inhibitor would turn "slept mid-scrape"
  # into "black screen mid-scrape". Scrape from Desktop Mode, where logind's
  # IdleAction and Plasma's powerdevil both honour it.
  #
  # "Scraping" is the es-de process holding an established TCP connection:
  # the scraper fetches metadata and media continuously, and an idle ES-DE
  # holds none. Each sighting holds the inhibitor for 5 min, so a gap
  # between games never lets it lapse and a finished scrape releases it
  # within 5 min.
  systemd.services.esde-scrape-inhibit = {
    description = "Inhibit sleep while ES-DE is scraping in Desktop Mode";
    wantedBy = [ "multi-user.target" ];
    path = [ pkgs.systemd pkgs.coreutils pkgs.procps pkgs.iproute2 pkgs.gnugrep ];
    script = ''
      while true; do
        if pgrep -x plasmashell >/dev/null \
          && ss -tnpH state established | grep -q '(("es-de",'; then
          systemd-inhibit --what=sleep:idle --who=esde-scrape \
            --why="ES-DE scraping" --mode=block sleep 300 &
        fi
        sleep 20
      done
    '';
    serviceConfig = {
      Restart = "always";
      RestartSec = 5;
    };
  };

  # ---------------------------------------------------------------------------
  # Display recovery
  # ---------------------------------------------------------------------------
  #
  # On 2026-10-12 terra resumed with HDMI-A-1 reading `disconnected` — the
  # driver checked the port before the TV answered and never looked again —
  # so gamescope had no output and the TV stayed black (`cannot find any
  # connected connector!`). In every other resume in the journal gamescope saw
  # the TV within a second, TV on or in standby. Writing `detect` to the
  # connector got the picture back, but corrupted, and nothing short of a
  # fresh gamescope cleared that (composite_force, a TV input switch and HDR
  # off all did not).
  #
  # So after every resume, terra-display-recover waits 15s for the connector,
  # and only if it never appears re-probes it and restarts the Gaming Mode
  # session (quitting Steam — the screen is black anyway). Each recovery
  # pushes to ntfy so how often this happens is on record. By hand, for a
  # dark or garbled TV without a resume: `sudo terra-display-recover now`.
  systemd.services.terra-display-resume-check = {
    description = "Recover the TV if HDMI was lost across resume";
    wantedBy = [ "suspend.target" ];
    after = [ "suspend.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${displayRecover}/bin/terra-display-recover resume";
      TimeoutStartSec = "3min";
    };
  };

  # ---------------------------------------------------------------------------
  # Upgrades & health
  # ---------------------------------------------------------------------------
  #
  # The goal is that the nightly upgrade never starts under a game. terra
  # spends its nights SUSPENDED, and a calendar timer that elapses during
  # suspend fires on resume — i.e. the moment someone picks up a controller.
  # So the timer wakes the machine at its slot instead (WakeSystem), the
  # upgrade runs, and the 30-minute idle suspend below puts it back to sleep.
  # Persistent is off for the rarer fully-powered-off night, for the same
  # reason: Persistent would run the missed upgrade at power-on.
  #
  # The switch never restarts the display manager, so even a mid-game upgrade
  # would not end the session — this is about not compiling a driver under a
  # game.
  systemd.timers.homelab-upgrade.timerConfig = {
    WakeSystem = true;
    Persistent = lib.mkForce false;
  };

  # Wait for a real network before upgrading. network-online.target stays
  # reached across suspend, so after the wake above the upgrade starts the
  # same second the machine resumes, before the link is back. nix then cannot
  # reach GitHub and quietly builds from its CACHED copy of the flake, and the
  # switch fails anyway: Home Manager's activation touches ~/ROMs links, which
  # triggers the /mnt/games NFS automount with no network. Both happened on
  # 2026-12-18 (resume 05:20:47, failed 05:20:56, stale main without #1156).
  # Two minutes, then fail loudly — an ntfy beats a silent stale upgrade.
  # mkBefore: wait first, then post-upgrade-check.nix records the previous
  # system.
  systemd.services.homelab-upgrade.serviceConfig.ExecStartPre = lib.mkBefore [
    (toString (pkgs.writeShellScript "homelab-upgrade-wait-network" ''
      for _ in $(seq 24); do
        ${pkgs.curl}/bin/curl -sS -o /dev/null --max-time 5 https://api.github.com && exit 0
        sleep 5
      done
      echo "no route to GitHub 2 minutes after wake; not upgrading from a stale flake" >&2
      exit 1
    ''))
  ];

  # Emulator saves are backed up (modules/emulation.nix) on the same terms:
  # backup.nix's 03:00/04:00 slots would elapse during suspend and fire on
  # resume, under a game, so terra's repos run on wake timers just ahead of
  # the upgrade — the one wake serves all three. Not Persistent, for the same
  # reason as the upgrade. Its onsite repo is a subdirectory because
  # backups/terra/ on erebor already holds the Arch-era plain copy of ~/ROMs
  # and ~/ES-DE.
  services.restic.backups.local.timerConfig = lib.mkForce {
    OnCalendar = "05:00";
    WakeSystem = true;
  };
  services.restic.backups.offsite.timerConfig = lib.mkForce {
    OnCalendar = "05:05";
    WakeSystem = true;
  };
  homelab.backup.localRepository = "/var/backup/erebor/terra/restic";

  # Hold off idle suspend for as long as each of those runs: the machine was
  # woken just for it, nobody is touching it, and IdleAction would otherwise
  # suspend it mid-build (a cold NVIDIA module build can run past 30 min).
  # No After=: started alongside the oneshot, and BindsTo stops it the moment
  # the unit goes inactive, success or failure.
  systemd.services.homelab-upgrade-inhibit =
    sleepInhibitor "homelab-upgrade" "NixOS upgrade running";
  systemd.services.restic-backups-local-inhibit =
    sleepInhibitor "restic-backups-local" "Backup to erebor running";
  systemd.services.restic-backups-offsite-inhibit =
    sleepInhibitor "restic-backups-offsite" "Backup to R2 running";

  # Gaming Mode is the whole job: a closure that boots to a black screen is a
  # failed upgrade, and post-upgrade-check rolls it back.
  homelab.postUpgradeCheck.services = [ "display-manager" ];

  # Reboot for a new kernel straight after the nightly upgrade (inside
  # reboot-policy's 03:00–07:00 window). The alternative is a "reboot pending"
  # push every night: terra suspends rather than powering off, so on its own it
  # would never pick a kernel up. Nobody is on a living-room console at 05:30,
  # and Gaming Mode autostarts again on the way back up.
  homelab.reboot.auto = true;
  # Also for NVIDIA, systemd, firmware and kernel parameters (reboot-policy.nix).
  homelab.reboot.wide = true;

  # ---------------------------------------------------------------------------
  # SOPS Secrets
  # ---------------------------------------------------------------------------
  #
  # Only what base.nix's imports need. tailscale_auth_key is declared by
  # modules/tailscale.nix, restic_password and restic_r2_env by backup.nix
  # (emulator saves); all three are the same value as in every other host's
  # yaml.
  sops = {
    defaultSopsFile = ../secrets/terra.yaml;
    defaultSopsFormat = "yaml";
    age.keyFile = "/var/lib/sops-nix/key.txt";

    secrets = {
      # JWT push token for the attic post-build hook — anything terra builds
      # (the NVIDIA module against its kernel, mostly) is then cached.
      attic_push_token = {};
    };
  };

  # ---------------------------------------------------------------------------
  # Home Manager
  # ---------------------------------------------------------------------------

  home-manager.users.brian = {
    imports = [ inputs.dotfiles.homeModules.terra ];
  };

  system.stateVersion = "26.11";
}
