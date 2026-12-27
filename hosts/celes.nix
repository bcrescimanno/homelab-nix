# hosts/celes.nix — host-specific configuration for celes.
#
# celes is Brian's laptop: ASUS ROG Zephyrus G14 2024 (GA403UI) — Ryzen 9
# 8945HS with a Radeon 780M (Hawk Point), RTX 4070 Laptop (AD106, Ada), 32 GB,
# 2880x1800 120 Hz OLED. A desktop, not a server: Plasma 6, with the dGPU
# asleep unless something asks for it. It is also the trial run for Plasma on
# liquidark, which is why the Hyprland setup it ran on Arch is not carried over.
#
# There is NO nixos-hardware module for the GA403 (nixos-hardware #1136, open
# since 2024; PR #1255 closed unmerged). What the GA402X module does was
# checked against this machine before borrowing any of it, and almost nothing
# was needed: the Arch install ran a stock kernel cmdline with no ASUS
# workarounds. In particular its `mem_sleep_default=deep` is inert here —
# Hawk Point offers s2idle only (`/sys/power/mem_sleep` = `[s2idle]`).
#
# Everything below that describes "what Arch did" was read off the running
# Arch install on 2026-10-13 (kernel 7.2.9, BIOS GA403UI.311, asusctl 6.5.0,
# nvidia-open 615.71.09).
#
# The desktop itself is modules/desktop (what to edit for what: its default.nix).
# Beside this file: celes-graphics.nix, celes-asus.nix, celes-konveyor.kdl,
# celes-panel.js.
#
# ---------------------------------------------------------------------------
# Installation is a checklist in hosts/celes-install.md: terra's kexec
# recipe, wired through the CalDigit Thunderbolt dock (the G14 has no
# Ethernet port of its own, and the kexec installer has no Wi-Fi), with a
# NixOS USB stick on Wi-Fi as the fallback; plus the Wi-Fi/Bluetooth/bolt
# carry-over and the first-boot checks.
# ---------------------------------------------------------------------------

{ config, inputs, pkgs, ... }:

{
  imports = [
    ./celes-asus.nix
    ./celes-graphics.nix
  ];

  # ---------------------------------------------------------------------------
  # Identity
  # ---------------------------------------------------------------------------

  networking.hostName = "celes";

  # ---------------------------------------------------------------------------
  # Boot & Disk
  # ---------------------------------------------------------------------------

  hardware.cpu.amd.updateMicrocode = true;

  # DeviceScale is pinned to the panel's 200%, so the script theme never renders
  # at 1x (tiny). Plymouth has one scale, so an external screen gets 2x too.
  boot.plymouth.extraConfig = "DeviceScale=2";

  # MT7922 Wi-Fi/Bluetooth, and the Cirrus CS35L56 speaker amps — their tuning
  # (cirrus/cs35l56-b0-dsp1-misc-10431b13-*) is in linux-firmware. Without
  # this the speakers are silent.
  hardware.enableRedistributableFirmware = true;

  # Plain ext4, no LUKS — decided 2026-10-13. Same layout the Arch install had.
  # No swap partition: base.nix's zram covers memory pressure, and nobody asked
  # for hibernate (which would need ~32 GB of disk swap).
  disko.devices = {
    disk.main = {
      type = "disk";
      # WD PC SN5000S 1TB — the only disk. By id so this can never name another.
      device = "/dev/disk/by-id/nvme-WD_PC_SN5000S_SDEQNSJ-1T00-1002_24212T808076";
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
  # Desktop — modules/desktop
  # ---------------------------------------------------------------------------

  desktop = {
    panelScript = ./celes-panel.js;

    # Widths are for the built-in panel only; external screens keep config.kdl's.
    # A monitor-profile, not `output "eDP-1"`: the settings page writes an
    # `output` block when that screen is customized, and two with one name is a
    # fatal config error. A monitor uses only the first profile it matches, and
    # the shipped ones (portrait, ultrawide) do not match this panel.
    konveyor.config = ./celes-konveyor.kdl;
  };

  # Thunderbolt/USB4 device authorization. The domain's security level is
  # `user`, so a dock's PCIe tunnel — and with it the CalDigit TB4 Pro Dock's
  # Intel 2.5GbE NIC (igc, enp100s0), celes's only wired port — does not
  # exist until something writes `authorized`. On Arch that was boltd; the
  # plasma6 module does not enable it, so without this line the dock's
  # Ethernet silently never appears. The dock's enrolment (policy iommu) is
  # carried over from Arch in /var/lib/boltd, so it is authorized at boot
  # with no prompt.
  services.hardware.bolt.enable = true;

  # Authorization alone is not enough: the PCIe root port the USB4 tunnel
  # hangs off (0000:00:03.1, buses 05–100; celes has one USB4 domain and this
  # is its only tunnel port) runtime-suspends when nothing is behind it, and
  # once suspended it misses the tunnel coming up. First boot, 2026-11-24:
  # after a Thunderbolt link drop the dock re-enumerated and boltd
  # re-authorized it ("auto-auth: authorization successful"), yet no
  # `pciehp: Link Up` and no NIC appeared until the port was woken by hand —
  # then the dock's switch, igc and 10.0.1.85 were back within a second.
  #
  # So pin that one port awake. Matched by exact address on purpose: the
  # other hotplug-capable root port, 00:01.1, is the 4070's bridge, and
  # anything broader (or `pcie_port_pm=off`) would hold the dGPU out of
  # D3cold. Root-port addresses are fixed by the SoC, not enumerated.
  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="pci", KERNEL=="0000:00:03.1", ATTR{power/control}="on"
  '';

  # Bitwarden's Firefox pop-out (passkey prompts, "pop out"), floated by a KWin
  # script: Firefox retitles it after it opens, too late for a Konveyor rule.
  # On by default, so being installed is what turns it on. KWin loads scripts
  # at login only.
  environment.systemPackages = [
    (pkgs.runCommandLocal "celes-bitwarden-popout" { } ''
      d=$out/share/kwin/scripts/celes-bitwarden-popout
      install -Dm644 ${./celes-bitwarden-popout.js} $d/contents/code/main.js
      cp ${pkgs.writeText "metadata.json" (builtins.toJSON {
        KPackageStructure = "KWin/Script";
        X-Plasma-API = "javascript";
        KPlugin = {
          Id = "celes-bitwarden-popout";
          Name = "Float Bitwarden's Firefox pop-out";
          EnabledByDefault = true;
        };
      })} $d/metadata.json
    '')
  ];

  # ---------------------------------------------------------------------------
  # Login
  # ---------------------------------------------------------------------------
  #
  # base.nix sets users.mutableUsers = false and gives brian no password —
  # fine for the servers and terra (which never locks), not for a laptop that
  # needs a login screen and a lock screen. The hash comes from sops;
  # neededForUsers makes sops-nix decrypt it before users are created.
  # base.nix's passwordless sudo for wheel still applies.
  sops.secrets.brian_password_hash.neededForUsers = true;
  users.users.brian = {
    hashedPasswordFile = config.sops.secrets.brian_password_hash.path;
    extraGroups = [ "networkmanager" ];
  };

  # Face unlock with Howdy, on the webcam's Windows Hello IR sensor. The camera
  # (USB 3277:0051) is two devices: interface 1.0 is the RGB camera, 1.2 the
  # IR one (640x360 GREY, 15 fps). The IR emitter needs no
  # linux-enable-ir-emitter: it strobes on its own whenever the IR node
  # streams — measured 2026-12-12, frames alternate lit (mean ~20) and dark
  # (~0.6), and Howdy skips the dark ones.
  #
  # Where it applies, and where it deliberately does not:
  #  - `kde` (lock screen) and `polkit-1` (admin prompts) only. The global
  #    `security.pam.howdy.enable = false` stops the module adding it to every
  #    PAM service, which is what `services.howdy.enable` alone would do.
  #  - NOT sddm/login: the password typed there is what unlocks KWallet
  #    (pam_kwallet), and a face cannot. First login stays a password.
  #  - NOT sudo: base.nix's wheelNeedsPassword = false means sudo never
  #    authenticates, so it would be dead config.
  # `sufficient` makes it face OR password; the module's default, `required`,
  # would make the face a second factor. Howdy has no liveness check (the
  # module's docs warn a good photo can fool it), which is why the password
  # always remains a way in. It aborts with the lid closed (docked) and over
  # SSH — module defaults, kept. On the lock screen it is in the main `kde`
  # service, which Plasma keeps fingerprint OUT of because it can delay a
  # typed password; here the cost is at most `video.timeout` (4 s) when no
  # face is found.
  #
  # Enrol once on the machine: `sudo howdy add`; test with `sudo howdy test`.
  services.howdy = {
    enable = true;
    control = "sufficient";
    settings.video = {
      # By path, not /dev/video2: the internal camera's PCI/USB address is
      # fixed, the video node number is not.
      device_path = "/dev/v4l/by-path/pci-0000:65:00.4-usb-0:1:1.2-video-index0";
      # Howdy skips a frame when more than this % of its pixels fall in the
      # darkest histogram bucket (0–31). Lit frames from this sensor measured
      # 82–84% there (the default, 60, would skip every frame); strobe-off
      # frames are 100%, so 90 still rejects those.
      dark_threshold = 90;
    };
  };
  # Plasma 6's lock screen runs PAM in kscreenlocker_greet, as brian, not
  # root — so Howdy reads the face model (written by root at `howdy add`)
  # unprivileged. Pin the directory world-readable rather than trust a umask.
  systemd.tmpfiles.rules = [ "d /var/lib/howdy/models 0755 root root -" ];
  security.pam.howdy.enable = false;
  security.pam.services = {
    kde.howdy.enable = true;
    polkit-1.howdy.enable = true;
  };

  # ---------------------------------------------------------------------------
  # Networking
  # ---------------------------------------------------------------------------
  #
  # NetworkManager, as on terra: Plasma's network applet drives it, and a
  # laptop roams. Its addresses are DHCP: 10.0.1.214 on the home Wi-Fi
# (wlp3s0), 10.0.1.85 through the dock (enp100s0). celes.home.theshire.io
# follows whichever UniFi saw last, so the SSH host key is pinned to neither.
  networking.networkmanager.enable = true;

  # ---------------------------------------------------------------------------
  # Upgrades
  # ---------------------------------------------------------------------------
  #
  # modules/laptop-update.nix: new revisions of main are staged for the next
  # boot automatically, plus `update` and `tweak` by hand. Nothing unattended
  # ever switches the running session.

  # homelab.reboot.auto stays false: a laptop is not rebooted from under its
  # user. `update` offers the reboot; staging only notifies.

  # ---------------------------------------------------------------------------
  # SOPS Secrets
  # ---------------------------------------------------------------------------
  #
  # tailscale_auth_key is declared by modules/tailscale.nix (the same value as
  # every other host's yaml); brian_password_hash under Login above.
  sops = {
    defaultSopsFile = ../secrets/celes.yaml;
    defaultSopsFormat = "yaml";
    age.keyFile = "/var/lib/sops-nix/key.txt";

    secrets = {
      # JWT push token for the attic post-build hook — the NVIDIA module built
      # against celes's kernel is then cached.
      attic_push_token = {};
    };
  };

  # ---------------------------------------------------------------------------
  # Home Manager
  # ---------------------------------------------------------------------------
  # Ghostty's font size and decoration for this panel live in dotfiles'
  # machines/celes.nix with the rest of the Ghostty config.
  home-manager.users.brian = {
    imports = [ inputs.dotfiles.homeModules.celes ];
  };

  system.stateVersion = "26.11";
}
