# hosts/aurynna.nix — Heather's desktop: Ryzen 7 7800X3D, RTX 4070 SUPER on a
# riser, MSI MPG B650I EDGE WIFI (Mini-ITX), 32 GB, Alienware AW3225QF
# (3840x2160 QD-OLED) over DisplayPort. Installed over Arch + GNOME with
# nixos-anywhere: hosts/aurynna-install.md.
#
# Built like liquidark (modules/desktop, modules/desktop-update.nix), but for a
# macOS user: no Konveyor, and a Mac-shaped Plasma in ./aurynna-plasma.nix.
# Two people with the same rights: heather (the everyday user) and brian.
{ config, lib, pkgs, inputs, ... }:

{
  imports = [ ./aurynna-plasma.nix ];

  networking.hostName = "aurynna";

  # ---------------------------------------------------------------------------
  # Disks
  # ---------------------------------------------------------------------------
  # The only disk, by id. Arch and everything on it are gone after the install.
  disko.devices.disk.main = {
    type = "disk";
    device = "/dev/disk/by-id/nvme-Samsung_SSD_980_PRO_2TB_S6B0NU0WA00499B";
    content = {
      type = "gpt";
      partitions = {
        boot = {
          size = "2G"; # about 48 MB per kernel and initrd; hard to grow later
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
            extraArgs = [ "-m" "1" ]; # the default 5% reserve is 93 GB here
            mountpoint = "/";
          };
        };
      };
    };
  };

  # ---------------------------------------------------------------------------
  # Hardware
  # ---------------------------------------------------------------------------
  boot.initrd.availableKernelModules = [ "nvme" "xhci_pci" "ahci" "usbhid" "usb_storage" "sd_mod" ];
  boot.kernelModules = [ "kvm-amd" ];
  hardware.cpu.amd.updateMicrocode = true;
  hardware.enableRedistributableFirmware = true; # MT7922 Wi-Fi/Bluetooth, amdgpu
  services.xserver.videoDrivers = [ "nvidia" ];

  # The CPU's Raphael iGPU is enabled too, with nothing plugged into it. KWin
  # takes the boot VGA device as its primary GPU, and the firmware marks the
  # 4070 SUPER as that (boot_vga=1 on Arch, 2026-12-12), so no KWIN_DRM_DEVICES.
  # If the iGPU is ever shown to win, pin KWin rather than disabling it blind.

  # 4K at 32 inches. A guess until the first boot: Plymouth's own heuristic
  # picks 1 at this panel's ~137 dpi, which leaves the logo small.
  boot.plymouth.extraConfig = "DeviceScale=2";

  # Razer Tartarus Pro, Orochi V2 and Goliathus: openrazer's daemon, as on Arch
  # (lighting, and the Tartarus's keys as a keyboard). input-remapper for the
  # Tartarus's key maps; its profiles were on Arch and did not survive.
  hardware.openrazer = {
    enable = true;
    users = [ "heather" ];
  };
  services.input-remapper.enable = true;

  # Lighting, two apps because neither covers everything (checked 2026-12-12
  # against openrazer 3.12.4's bound devices and OpenRGB 1.1's udev rules):
  #   - Polychromatic, the GUI for openrazer: the Orochi V2 (OpenRGB has no
  #     driver for it), the Tartarus Pro and the Goliathus Extended.
  #   - OpenRGB: the Leviathan V2 X speaker (openrazer has none), the
  #     board's MSI Mystic Light (1462:7d73) and the Lian Li SL Infinity hub.
  #     The service is OpenRGB's root server, which owns the hardware; the app
  #     connects to it. It can also see the Tartarus and Goliathus: set those
  #     in one app only, or they fight.
  # The Aula keyboard: it reports Apple's 05ac:024f in Mac mode, an id
  # OpenRGB lists for Keychron and Valkyrie boards, so OpenRGB may offer it
  # under the wrong name with a protocol that is not Aula's. Untested; its
  # own Fn keys are the known way.
  services.hardware.openrgb = {
    enable = true;
    motherboard = "amd";
  };

  # ---------------------------------------------------------------------------
  # Desktop — modules/desktop, plus ./aurynna-plasma.nix
  # ---------------------------------------------------------------------------
  desktop = {
    panelScript = ./aurynna-panel.js;
    # The script rebuilds the menu bar and dock only when neither is left, so
    # running it at every login repairs a reset layout (2026-12-12: WhiteSur's
    # own layout replaced Heather's, dock and all) and keeps her changes.
    panelScriptEveryLogin = true;
    users = [ "heather" "brian" ];
    konveyor.enable = false;
    # macOS's order: close, minimize, maximize, on the left.
    titleBarButtons = {
      left = "XIA";
      right = "";
    };
  };

  # Apps only this machine has. Shared ones: modules/desktop/apps.nix (Steam,
  # Lutris, Firefox, GE-Proton, gamemode). From what Arch had installed.
  environment.systemPackages = with pkgs; [
    discord
    polychromatic # Razer lighting, above
    wineWow64Packages.staging
    winetricks
    wowup-cf
  ];

  services.printing.enable = true;
  services.avahi = {
    enable = true;
    nssmdns4 = true;
  };

  # ---------------------------------------------------------------------------
  # People, login and network
  # ---------------------------------------------------------------------------
  # Same rights for both: wheel (sudo, with a password, as on liquidark) and
  # therefore nix's trusted-users. uids as on Arch.
  sops.secrets.brian_password_hash.neededForUsers = true;
  sops.secrets.heather_password_hash.neededForUsers = true;
  users.users.heather = {
    isNormalUser = true;
    uid = 1000;
    description = "Heather";
    hashedPasswordFile = config.sops.secrets.heather_password_hash.path;
    extraGroups = [ "wheel" "networkmanager" "audio" "gamemode" ];
  };
  users.users.brian = {
    uid = 1001;
    hashedPasswordFile = config.sops.secrets.brian_password_hash.path;
    extraGroups = [ "networkmanager" "audio" "gamemode" ];
  };
  security.sudo.wheelNeedsPassword = lib.mkForce true;

  networking.networkmanager.enable = true;
  homelab.tailscale.enable = false;

  # ---------------------------------------------------------------------------
  # Updates — modules/desktop-update.nix, as on liquidark
  # ---------------------------------------------------------------------------
  # Wakes at 05:30 and builds main. autoReboot stays off until the first boots
  # show the firmware starting NixOS by default; then it can come on here
  # (one disk, nothing to dual-boot), unlike liquidark.
  homelab.desktopUpdate.autoReboot = false;

  sops = {
    defaultSopsFile = ../secrets/aurynna.yaml;
    defaultSopsFormat = "yaml";
    age.keyFile = "/var/lib/sops-nix/key.txt";
    secrets.attic_push_token = { };
  };

  home-manager.users.brian.imports = [ inputs.dotfiles.homeModules.aurynna ];
  # Heather's Home Manager is only what this repo puts there (the panel, the
  # Kvantum theme): dotfiles is Brian's.
  home-manager.users.heather.home.stateVersion = "27.05";

  system.stateVersion = "27.05";
}
