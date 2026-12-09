# hosts/liquidark.nix — Brian's desktop: Ryzen 7 9800X3D, RTX 5090, LG TV at
# 5120x2160@165 over HDMI. Plasma + Konveyor from modules/desktop, on trial
# beside the Arch install on the other disk.
#
# No workaround comes over from Arch. One is added only when the problem recurs
# and the fix is shown to work with it and without it.
{ config, lib, pkgs, inputs, ... }:

let
  fcp-support = pkgs.callPackage ../pkgs/fcp-support.nix { };
  wine = pkgs.callPackage ../pkgs/wine-staging.nix { };
in
{
  imports = [ ./liquidark-wiim-knob.nix ];

  networking.hostName = "liquidark";

  # ---------------------------------------------------------------------------
  # Disks
  # ---------------------------------------------------------------------------
  # The 9100 PRO, by id and nothing else: the two disks swap nvme numbers between
  # boots, and the other one holds Arch and Games.
  disko.rootMountPoint = "/mnt/nixos"; # installed from Arch, which uses /mnt
  disko.devices.disk.main = {
    type = "disk";
    device = "/dev/disk/by-id/nvme-Samsung_SSD_9100_PRO_2TB_S7YCNJ0Y203356N";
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

  # Shared with Arch, on its disk. Not in disko, so disko can never format it.
  fileSystems."/home/brian/Games" = {
    device = "/dev/disk/by-uuid/8923dc4d-3ecc-4c30-8bf6-ab878581bb8f";
    fsType = "ext4";
    options = [ "nofail" "x-systemd.device-timeout=10s" ];
  };

  fileSystems."/mnt/erebor/media" = {
    device = "10.0.1.21:/var/nfs/shared/media";
    fsType = "nfs";
    options = [ "_netdev" "nofail" "soft" "timeo=30" "retrans=2" "x-systemd.automount" ];
  };

  # The music on that share, as ~/Music (mpd and rmpc read it there). Declared
  # here, from the mount itself, so the link cannot outlive or miss a change to
  # the mount; it used to be in dotfiles' machines/liquidark-nixos.nix, which
  # had to know this host's mount point. force replaces an existing link, but
  # never a real directory.
  home-manager.users.brian.home.file."Music" = {
    source = config.home-manager.users.brian.lib.file.mkOutOfStoreSymlink
      "${config.fileSystems."/mnt/erebor/media".mountPoint}/music";
    force = true;
  };

  # ---------------------------------------------------------------------------
  # Hardware
  # ---------------------------------------------------------------------------
  boot.initrd.availableKernelModules = [ "nvme" "xhci_pci" "ahci" "usbhid" "sd_mod" ];
  boot.kernelModules = [ "kvm-amd" "sg" ]; # sg: EAC and MakeMKV
  hardware.cpu.amd.updateMicrocode = true;
  hardware.enableRedistributableFirmware = true;
  services.xserver.videoDrivers = [ "nvidia" ];
  boot.plymouth.extraConfig = "DeviceScale=1";

  # The firmware leaves the screen at 3440x1440, which the TV stretches over its
  # 5120x2160: a huge, blurry boot menu. "max" has systemd-boot pick the highest
  # mode instead. The kernel's first framebuffer (simpledrm) inherits that mode,
  # and Plymouth starts on it about 10 s before nvidia-drm takes over; laid out
  # at 3440x1440, its logo sat in the top-left corner of the 5120x2160 screen.
  boot.loader.systemd-boot.consoleMode = "max";

  # As on Arch, so the trial measures the desktop and not these.
  boot.kernelParams = [
    "pcie_aspm=off"
    "no_console_suspend"
    "nvidia.NVreg_TemporaryFilePath=/var/tmp"
  ];
  boot.kernel.sysctl = {
    "kernel.softlockup_panic" = 1;
    "vm.swappiness" = 180;
    "vm.watermark_boost_factor" = 0;
    "vm.watermark_scale_factor" = 125;
    "vm.page-cluster" = 0;
  };
  systemd.oomd = {
    enableRootSlice = true;
    enableUserSlices = true;
    settings.OOM = {
      SwapUsedLimit = "90%";
      DefaultMemoryPressureLimit = "50%";
      DefaultMemoryPressureDurationSec = "20s";
    };
  };

  # Apple's SuperDrive stays asleep until it is sent this.
  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="block", KERNEL=="sr[0-9]*", ATTRS{idVendor}=="05ac", ATTRS{idProduct}=="1500", RUN+="${pkgs.sg3_utils}/bin/sg_raw /dev/%k EA 00 00 00 00 00 01"
  '';

  # The Scarlett's mixer and routing. Audio itself is the kernel driver's.
  services.udev.packages = [ fcp-support ];
  systemd.packages = [ fcp-support ];

  # Sound path. The PC plays over optical, never over USB: the Scarlett's USB
  # link is switched between machines for the mic.
  #
  #   motherboard S/PDIF out -> Scarlett S/PDIF in (mixer inputs 25/26)
  #     -> Mix A/B -> Scarlett S/PDIF out 1/2 -> WiiM Amp Pro
  #
  # In the Scarlett's mixer "PCM n" is whatever a computer sends over USB and
  # "S/PDIF n" as a source is the optical input; Mix A/B deliberately carry only
  # the latter. WirePlumber ranks the Scarlett's USB output (1100) above the
  # motherboard's S/PDIF (805), so with no saved default it picked USB and the
  # sound went nowhere (2026-12-03). The Scarlett's output node is disabled
  # (its input, the SM7B, stays) and S/PDIF is made the top-ranked output.
  services.pipewire.wireplumber.extraConfig."51-liquidark-output" = {
    "monitor.alsa.rules" = [
      {
        matches = [ { "node.name" = "~alsa_output\\.usb-Focusrite_Scarlett_16i16_4th_Gen.*"; } ];
        actions.update-props."node.disabled" = true;
      }
      {
        matches = [ { "node.name" = "alsa_output.usb-Generic_USB_Audio-00.HiFi__SPDIF__sink"; } ];
        actions.update-props."priority.session" = 2000;
      }
    ];
  };

  # The Scarlett's mixer, saved at shutdown (/var/lib/alsa/asound.state) and put
  # back whenever the card appears, as Arch's alsa-utils did. fcp-server's
  # "Invalid enumerated value 48" for the Main Group sources at every start is
  # harmless: the analogue outputs are unused.
  hardware.alsa.enablePersistence = true;

  # ---------------------------------------------------------------------------
  # Desktop — modules/desktop
  # ---------------------------------------------------------------------------
  desktop = {
    panelScript = ./liquidark-panel.js;
    konveyorConfig = ./liquidark-konveyor.kdl;
  };

  # Focus follows the mouse, KWin's way: focus moves when the pointer enters a
  # window, without raising it (AutoRaise stays off). Konveyor's own
  # focus-follows-mouse activated the window under the pointer on any motion,
  # and activating raises: a dialog (Steam's game properties) went behind its
  # parent within a second of opening. Konveyor still scrolls to whatever KWin
  # focuses. Appended to modules/desktop/plasma.nix's file; not locked, so
  # System Settings → Window Behavior can change it.
  environment.etc."xdg/kwinrc".text = lib.mkAfter ''

    [Windows]
    FocusPolicy=FocusFollowsMouse
  '';

  # The Razer Mouse Dock Pro (1532:00a4 = 5426:164 below) exposes two pointer
  # devices that both report motion: "Razer Razer Mouse Dock Pro" (USB
  # interface 0) and "... Mouse" (interface 1). Arch's Hyprland config kept only
  # the first; Plasma enabled both, and in-app cursors that follow pointer
  # events (the MapleStory launcher's hand) trailed far behind the real one.
  # Disabling the second fixed it (2026-12-03). Not locked, so System Settings
  # can still flip it back; KWin applies it as the device appears.
  environment.etc."xdg/kcminputrc".text = lib.mkAfter ''

    [Libinput][5426][164][Razer Razer Mouse Dock Pro Mouse]
    Enabled=false
  '';

  # Apps only this machine has. Shared ones: modules/desktop/apps.nix.
  environment.systemPackages = [
    fcp-support
    wine
  ] ++ (with pkgs; [
    act
    age
    alsa-scarlett-gui
    cameractrls
    discord
    ffmpeg
    flac
    gh
    gimp
    innoextract
    lame
    makemkv
    mediainfo
    mktorrent
    mkvtoolnix
    nodejs
    picard
    prismlauncher
    protontricks
    rclone
    sg3_utils
    sops
    umu-launcher
    winetricks
    wowup-cf
  ]);
  # Beside the rolling GE-Proton (modules/desktop/apps.nix): one game was set to
  # this exact version on Arch, and Steam stores the name.
  programs.steam.extraCompatPackages = [
    (pkgs.callPackage ../pkgs/proton-ge-pinned.nix {
      version = "GE-Proton10-15";
      hash = "sha256-VS9oFut8Wz2sbMwtX5tZkeusLDcZP3FOLUsQRabaZ0c=";
    })
  ];

  # The Windows 11 fonts, as on Arch (ttf-ms-win11-auto). Not in this repo;
  # pkgs/ms-win11-fonts.nix says how they get into the store.
  fonts.packages = [ (pkgs.callPackage ../pkgs/ms-win11-fonts.nix { }) ];

  programs.nix-ld.enable = true;
  programs.gamescope.enable = true;
  # Gamescope's WSI layer, inside Steam's runtime. Vulkan apps under gamescope
  # present to it directly over Wayland instead of through its Xwayland, as on
  # Arch (the layer ships with Arch's gamescope; nixpkgs splits it out, and
  # programs.gamescope does not install it). Without it the MapleStory
  # launcher (Chromium on DXVK) ran a 58.8 fps fallback clock and its in-page
  # cursor trailed the real one; Arch's Proton log showed the layer loaded in
  # that launcher, NixOS's never had it (2026-12-08). On only under gamescope,
  # which sets ENABLE_GAMESCOPE_WSI=1.
  programs.steam.extraPackages = [ pkgs.gamescope-wsi ];
  programs.nh.enable = true;

  services.printing.enable = true;
  services.avahi = {
    enable = true;
    nssmdns4 = true;
  };

  # ---------------------------------------------------------------------------
  # Login and network
  # ---------------------------------------------------------------------------
  sops.secrets.brian_password_hash.neededForUsers = true;
  users.users.brian = {
    uid = 1000; # owns ~/Games
    hashedPasswordFile = config.sops.secrets.brian_password_hash.path;
    extraGroups = [ "networkmanager" "audio" "cdrom" "gamemode" ];
  };
  security.sudo.wheelNeedsPassword = lib.mkForce true;

  networking.networkmanager.enable = true;
  homelab.tailscale.enable = false;

  # ---------------------------------------------------------------------------
  # Updates — modules/desktop-update.nix
  # ---------------------------------------------------------------------------
  # Waking at 05:30 for the update (the module's default) is on: suspend and
  # resume were proven over many cycles by 2026-12-05, the only fault being KDE
  # 523988's stuck dimming, which is worked around. autoReboot stays off until
  # the firmware is known to boot this disk by default.
  homelab.desktopUpdate.autoReboot = false;

  sops = {
    defaultSopsFile = ../secrets/liquidark.yaml;
    defaultSopsFormat = "yaml";
    age.keyFile = "/var/lib/sops-nix/key.txt";
    secrets.attic_push_token = { };
  };

  home-manager.users.brian.imports = [ "${inputs.dotfiles}/machines/liquidark-nixos.nix" ];

  system.stateVersion = "27.05";
}
