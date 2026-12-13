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
  # The Aula keyboard is kept away from OpenRGB. In Mac mode it reports
  # Apple's 05ac:024f, an id OpenRGB 1.1 probes with three detectors for other
  # boards (Keychron K3 V2 Optical, Valkyrie VK99 / VK99 Pro), whose protocols
  # are not Aula's, and its settings live in its own firmware. Its lights are
  # Aula's own Windows app's job, run under Wine (below). Two locks:
  #   - the server's OpenRGB.json disables those detectors, re-asserted at
  #     every start (OpenRGB rewrites the file). Names from
  #     Controllers/{Keychron,Valkyrie}KeyboardController/*Detect.cpp.
  #   - the app scans by itself when the server is down, as the user, and
  #     OpenRGB's udev rules give users the keyboard's hidraw. That is taken
  #     back for the keyboard (interface 0), mouse (1) and media keys (2);
  #     typing goes through evdev and never needed it.
  # If OpenRGB adds another detector for 05ac:024f, add its name here.
  #
  # Aula's app ("AULA S98Pro", Heather's download, 2026-12-12) needs the two
  # vendor interfaces, 3 (usage page 0xFF60) and 4 (0xFF59). Wine hands
  # vendor-page HID to Windows apps (winebus.sys is_hidraw_enabled withholds
  # only keyboard, mouse and touchscreen), but only what it can open, and
  # hidraw is root-only. So the seat's user gets those two back. No OpenRGB
  # detector for 05ac:024f matches them: Valkyrie's want page 0xFF13, the
  # Keychron one interface 0. Seen on the 2.4 GHz dongle ("S98Pro Dongle");
  # wired or Bluetooth may enumerate differently.
  services.hardware.openrgb = {
    enable = true;
    motherboard = "amd";
  };
  systemd.services.openrgb = {
    # Its config directory is $XDG_CONFIG_HOME/OpenRGB; pinned to the state
    # directory rather than left to $HOME, which a system service lacks.
    environment.XDG_CONFIG_HOME = "/var/lib";
    serviceConfig.ExecStartPre = pkgs.writeShellScript "openrgb-skip-aula" ''
      set -euo pipefail
      f=/var/lib/OpenRGB/OpenRGB.json
      [[ -s $f ]] || echo '{}' > "$f"
      ${pkgs.jq}/bin/jq '.Detectors.detectors += {
        "Keychron Gaming Keyboard 1": false,
        "Valkyrie VK99": false,
        "Valkyrie VK99 Pro": false
      }' "$f" > "$f.new"
      mv "$f.new" "$f"
    '';
  };
  # After OpenRGB's 60-openrgb.rules adds the tag, before 73-seat-late.rules
  # acts on it (extraRules would land in 99, too late). The interface number
  # is on a different parent than the ids, and one rule's ATTRS must all match
  # one parent, so it comes from usb_id's properties.
  services.udev.packages = [
    (pkgs.writeTextDir "lib/udev/rules.d/70-aula.rules" ''
      SUBSYSTEM=="hidraw", ATTRS{idVendor}=="05ac", ATTRS{idProduct}=="024f", TAG-="uaccess", IMPORT{builtin}="usb_id"
      SUBSYSTEM=="usb", ATTR{idVendor}=="05ac", ATTR{idProduct}=="024f", TAG-="uaccess"
      SUBSYSTEM=="hidraw", ENV{ID_VENDOR_ID}=="05ac", ENV{ID_MODEL_ID}=="024f", ENV{ID_USB_INTERFACE_NUM}=="03|04", TAG+="uaccess"
    '')
  ];

  # Aula's app itself is installed by hand into Heather's Wine prefix
  # (~/.wine), from Aula's site. Two things in it are wrong for her keyboard,
  # found 2026-12-12, and repaired here at every login, as long as the app is
  # installed (a reinstall brings both back):
  #   - config.xml names the dongle "2.4G Dongle", and the app accepts a
  #     device only if HidD_GetProductString equals that name exactly (its
  #     check at 0x450c30, Beta 1.0.0.3). Her dongle says "S98Pro Dongle", on
  #     Windows too, so the app saw no keyboard.
  #   - the installer's menu shortcut stores the folder name's Chinese half
  #     (三模机械键盘) in a Chinese ANSI code page, which reads back as
  #     "??????": the entry Wine made never starts. It is hidden, and the
  #     entry below starts the program directly.
  home-manager.users.heather = { config, ... }:
    let
      app = "${config.home.homeDirectory}/.wine/drive_c/Program Files (x86)/AULA S98Pro三模机械键盘";
    in
    {
      home.stateVersion = "27.05";
      xdg.desktopEntries.aula-s98pro = {
        name = "AULA S98 Pro";
        comment = "Keyboard lighting and screen (Aula's Windows app, under Wine)";
        exec = ''env WINEPREFIX=${config.home.homeDirectory}/.wine wine "${app}/DeviceDriver.exe"'';
        icon = "input-keyboard";
        categories = [ "Utility" ];
        settings.Path = app;
      };
      systemd.user.services.aula-app-fixups = {
        Unit.Description = "Repair the Aula S98 Pro app's dongle name and menu entry";
        Service = {
          Type = "oneshot";
          ExecStart = toString (pkgs.writeShellScript "aula-app-fixups" ''
            set -eu
            cfg="${app}/config.xml"
            if [[ -f $cfg ]] && ${pkgs.gnugrep}/bin/grep -q 'product_name="2.4G Dongle"' "$cfg"; then
              ${pkgs.gnused}/bin/sed -i 's/product_name="2\.4G Dongle"/product_name="S98Pro Dongle"/' "$cfg"
              echo "config.xml: dongle name set to S98Pro Dongle"
            fi
            apps="${config.xdg.dataHome}/applications/wine"
            [[ -d $apps ]] || exit 0
            ${pkgs.findutils}/bin/find "$apps" -name '*AULA*.desktop' -print0 |
              while IFS= read -r -d "" f; do
                ${pkgs.gnugrep}/bin/grep -q '^NoDisplay=' "$f" && continue
                echo NoDisplay=true >> "$f"
                echo "hidden: $f"
              done
          '');
        };
        Install.WantedBy = [ "default.target" ];
      };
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
  # Kvantum theme, the Aula app's repairs above): dotfiles is Brian's. Her
  # home.stateVersion is set there too.

  system.stateVersion = "27.05";
}
