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

{ config, lib, inputs, ... }:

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
    konveyorConfig = ./celes-konveyor.kdl;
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
  home-manager.users.brian = {
    # The panel runs at 200%, where the shared 13pt (dotfiles terminal.nix) is
    # too large. Appended, because Ghostty takes the last font-size. One size
    # serves every screen, so text is smaller on an external at a lower scale.
    # No decoration at all: no titlebar from KWin or from GTK.
    home.file.".config/ghostty/config".text = lib.mkAfter ''
      font-size = 11
      window-decoration = none
    '';

    imports = [ "${inputs.dotfiles}/machines/celes.nix" ];
  };

  system.stateVersion = "26.11";
}
