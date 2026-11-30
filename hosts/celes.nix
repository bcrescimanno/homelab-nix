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
# ---------------------------------------------------------------------------
# Installation is a checklist in hosts/celes-install.md: terra's kexec
# recipe, wired through the CalDigit Thunderbolt dock (the G14 has no
# Ethernet port of its own, and the kexec installer has no Wi-Fi), with a
# NixOS USB stick on Wi-Fi as the fallback; plus the Wi-Fi/Bluetooth/bolt
# carry-over and the first-boot checks.
# ---------------------------------------------------------------------------

{ config, pkgs, lib, inputs, ... }:

let
  konveyor = pkgs.callPackage ../pkgs/konveyor.nix { };

  # Keyboard colours: see "Keyboard night mode". Night is day scaled down, so
  # the hue stays the same; kbdNightPercent is the knob for how dark.
  kbdDay = { r = 165; g = 110; b = 255; };
  kbdNightPercent = 25;
  kbdNight = lib.mapAttrs (_: v: v * kbdNightPercent / 100) kbdDay;
  kbdHex = c: lib.concatMapStrings
    (v: lib.fixedWidthString 2 "0" (lib.toHexString v)) [ c.r c.g c.b ];
in
{
  # ---------------------------------------------------------------------------
  # Identity
  # ---------------------------------------------------------------------------

  networking.hostName = "celes";

  # The NVIDIA driver is unfree (as on terra); scoped to this host.
  nixpkgs.config.allowUnfree = true;

  # ---------------------------------------------------------------------------
  # Boot & Disk
  # ---------------------------------------------------------------------------

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # Mainline, like terra. Not optional on ASUS hardware: TDP/PPT and the
  # MUX/dGPU switches come from the asus-armoury driver (mainline since 6.19),
  # and asusctl's own README says the minimum supported kernel is "always the
  # latest".
  boot.kernelPackages = pkgs.linuxPackages_latest;
  hardware.cpu.amd.updateMicrocode = true;

  # Boot and shutdown splash. Breeze with its stock Plasma logo, because the
  # splash Plasma shows after login is the same picture: white logo, centred on
  # black. theme = "breeze" alone would give NixOS's rebranded build of it (a
  # 48px snowflake), hence themePackages.
  #
  # DeviceScale is pinned to the panel's 200%, so the script theme never renders
  # at 1x (tiny). Plymouth has one scale, so an external screen gets 2x too. The
  # font is the one the theme asks for; only this file goes into the initrd.
  #
  # Escape shows the console. If a boot goes wrong, `e` in the systemd-boot menu
  # and `plymouth.enable=0 loglevel=7 systemd.show_status=true` gives text back.
  boot.plymouth = {
    enable = true;
    theme = "breeze";
    themePackages = [ pkgs.kdePackages.breeze-plymouth ];
    font = "${pkgs.noto-fonts}/share/fonts/noto/NotoSans.ttf";
    extraConfig = "DeviceScale=2";
  };
  # Keeps text off the screen before and after the splash. `auto` still prints
  # unit status when something fails or stalls. The module adds `splash`.
  boot.consoleLogLevel = 3;
  boot.kernelParams = [ "quiet" "udev.log_level=3" "systemd.show_status=auto" ];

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
  # Graphics — hybrid, dGPU asleep by default
  # ---------------------------------------------------------------------------
  #
  # The firmware MUX stays in hybrid (asus-armoury gpu_mux_mode = 1): the 780M
  # drives the panel and the desktop, and the 4070 sleeps in D3cold until
  # something renders on it. What picks the GPU is the API, not the compositor:
  #
  #   - Vulkan sees both GPUs, and DXVK sorts discrete adapters first
  #     (dxvk_instance.cpp, stable_sort on device type). So every Proton game
  #     and every Lutris/Wine game using DXVK or VKD3D-Proton lands on the
  #     4070 with no switch at all. Native Vulkan games mostly choose discrete
  #     themselves. This is the "automatic" switching, and it works only while the
  #     NVIDIA ICD stays visible. The Arch session's VK_ICD_FILENAMES=radeon
  #     (dotfiles env-celes, 2026-05-19) hid it to stop wakeups, which also sent
  #     DXVK games to the 780M. Games still reached the 4070 there only because
  #     Lutris's Wine runner had GPU = card1 (the NVIDIA card), which puts the ICD
  #     back for every Wine game. Don't reintroduce the session-wide hiding, and
  #     leave Lutris's GPU option on Auto here: it stores a DRM card name,
  #     and card numbers are not stable across boots or distros.
  #   - OpenGL picks the iGPU unless offloaded: `nvidia-offload <cmd>`
  #     (`nvidia-offload %command%` as a Steam launch option), Lutris's "GPU"
  #     system option, or Plasma's "Launch using dedicated GPU".
  #   - Steam's desktop entry has PrefersNonDefaultGPU=true, and Plasma obeys it
  #     through switcheroo-control. The Steam client itself (steamwebhelper)
  #     then renders on the 4070, which keeps the 4070 awake for as long as Steam is open,
  #     and every game it launches inherits the offload env. That trade-off is
  #     still undecided; see the measurement note below.
  #
  # supergfxctl is deliberately absent. Arch never had it installed, and
  # upstream did not move it when asusctl moved to OpenGamingCollective — last
  # release 5.2.7 (2025-02), last commit 2025-11.
  #
  # PORT WIRING: HDMI-A-1 and one USB-C DP output hang off the NVIDIA card;
  # the iGPU has the panel and the other USB-C outputs. Anything plugged into
  # HDMI wakes the dGPU for as long as it is connected.
  services.xserver.videoDrivers = [ "amdgpu" "nvidia" ];
  hardware.amdgpu.initrd.enable = true; # panel console from the first frame
  hardware.graphics = {
    enable = true;
    enable32Bit = true; # Wine/Lutris and 32-bit games
  };
  assertions = [
    (
      let
        version = config.boot.kernelPackages.nvidiaPackages.latest.version;
        reviewed = "620.73.04";
      in
      {
        assertion = version == reviewed;
        message = "celes: patches/nvidia-open-rtd3-kthread-nullfs.patch was reviewed for NVIDIA ${reviewed}, not ${version}. See hardware.nvidia in hosts/celes.nix.";
      }
    )
  ];

  hardware.nvidia = {
    # Ada works with either; the open modules are what Arch ran (nvidia-open).
    open = true;
    # The feature branch, as on terra — 615.x is also what Arch ran.
    #
    # The open module carries NVIDIA open-gpu-kernel-modules PR #1512, without
    # which RTD3 cannot work on this kernel: since Linux 7.3 ("fs,kthread: start
    # all kthreads in nullfs") the driver's nv-probe kthread resolves paths in
    # an empty root, its filp_open of /sys/bus/pci/devices/<bdf>/config fails
    # with ENOENT, and the driver silently disables dynamic power management.
    # The symptom is "Runtime D3 status: Not supported" in
    # /proc/driver/nvidia/gpus/0000:01:00.0/power with the 4070 pinned in D0
    # (issue #1507, NVIDIA internal bug 7039712). Found on first boot,
    # 2026-11-24, on 7.3.5 + 615.78.08; kthreadd's root there is dev 4/ino 1,
    # empty. Only `.open` is overridden — the userspace driver, firmware and
    # 32-bit libs are the stock derivations.
    #
    # The patch applies with fuzz to drivers nobody has looked at (it did to
    # 620.73.04, one hunk 1009 lines away), so `patch` failing is no safeguard.
    # The assertion below is: on any other version it fails `flake check`, and
    # with it the lock PR. Then check #1507/#1512. If that version has the fix,
    # delete the patch and the assertion; if not, read where each hunk lands and
    # update the version. 620.73.04 was reviewed, built, and RTD3 reached D3cold
    # on 2026-11-28. Not an overlayWorkarounds entry: those probe a top-level
    # pkgs attribute, and this is a kernelPackages-scoped module.
    package =
      let
        base = config.boot.kernelPackages.nvidiaPackages.latest;
      in
      base
      // {
        open = base.open.overrideAttrs (old: {
          patches = (old.patches or [ ]) ++ [ ../patches/nvidia-open-rtd3-kthread-nullfs.patch ];
        });
      };
    modesetting.enable = true;
    powerManagement = {
      enable = true;
      # NVreg_DynamicPowerManagement=0x02: fine-grained D3cold WITHOUT the
      # driver default's (3) periodic VRAM migration, which on Arch woke the
      # dGPU every few minutes (dotfiles 85ce0ac). Arch's fix lived in a
      # hand-made /etc/modprobe.d/nvidia-pm.conf that had since vanished — the
      # running driver reported 3 on 2026-10-13. Here it cannot drift.
      finegrained = true;
    };
    prime = {
      offload = {
        enable = true;
        enableOffloadCmd = true; # the `nvidia-offload` wrapper
      };
      # 0000:65:00.0 and 0000:01:00.0 in lspci; PCI:<bus>:<dev>:<fn>, decimal.
      amdgpuBusId = "PCI:101:0:0";
      nvidiaBusId = "PCI:1:0:0";
    };
  };

  # Known and left alone: on battery the 4070 wakes for ~22 s every few minutes.
  # It is firmware (EC query 0xB6 → NPCF notify), not an app. Findings, idle power
  # figures and how to measure: hosts/celes-power.md.

  # NOT SET YET: KWIN_DRM_DEVICES. On Arch, Hyprland had to be pinned to the
  # iGPU (AQ_DRM_DEVICES) or it kept opening the NVIDIA node and waking it, and
  # KWin has a reported twin of that bug: it opens the D3cold dGPU and stalls
  # its main thread ~12 s each time (KDE bug 519935, on a 2022 G14 under Plasma
  # 6.5.6). The fix is KWIN_DRM_DEVICES=<iGPU card> — but that also takes HDMI
  # away from KWin entirely, and card numbers are not stable (Arch had the
  # iGPU at card2), so it is not set blind. Measure first: idle on the desktop
  # and watch /sys/bus/pci/devices/0000:01:00.0/power/runtime_status and
  # runtime_active_time. Do not run lspci while measuring — it wakes the card.
  # Measure twice, Steam closed and Steam open. With the ICD visible, any
  # Vulkan app that creates an instance briefly wakes the card too. That
  # is the price of the automatic game switching above. Narrow it per app,
  # never by hiding the ICD session-wide.

  # ---------------------------------------------------------------------------
  # ASUS firmware controls — asusd
  # ---------------------------------------------------------------------------
  #
  # asusd keeps the charge limit, the keyboard backlight and the Slash lid bar.
  # It does NOT manage power profiles here: power-profiles-daemon does (below),
  # and asusctl's own docs say to run exactly one of the two, because both write
  # /sys/firmware/acpi/platform_profile and the CPU EPP. With PPD in charge the
  # three switches below must be false. That costs nothing on this machine —
  # every custom fan curve was disabled on Arch and no per-profile tunings were
  # set.
  #
  # These files are COPIED into /etc/asusd (the module sets mode 0644), not
  # linked, because asusd writes its config back. So rog-control-center and
  # `asusctl` still work and their changes stick until the next activation,
  # when the values here are written back. asusd reads the files only at start,
  # so in practice what is here is the state at boot.
  #
  # Verified on Arch under systemd 262: asusd reaches the Slash (0b05:193b) and
  # keyboard (0b05:19b6) hidraw nodes despite its unit's ProtectClock=yes, so
  # the device-policy trap in asusctl #400 does not apply on a current systemd.
  # If `asusctl leds get` ever says "No aura interface found", that is the
  # first suspect — fix with serviceConfig.DeviceAllow = [ "char-hidraw rw" ].
  services.asusd = {
    enable = true;
    asusdConfig.text = ''
      (
          charge_control_end_threshold: 80,
          base_charge_control_end_threshold: 0,
          disable_nvidia_powerd_on_battery: true,
          ac_command: "",
          bat_command: "",
          platform_profile_linked_epp: false,
          platform_profile_on_battery: Quiet,
          change_platform_profile_on_battery: false,
          platform_profile_on_ac: Performance,
          change_platform_profile_on_ac: false,
          profile_quiet_epp: Power,
          profile_balanced_epp: BalancePower,
          profile_custom_epp: Performance,
          profile_performance_epp: Performance,
          ac_profile_tunings: {},
          dc_profile_tunings: {},
          armoury_settings: {},
      )
    '';
    # Keyboard: single-zone, static lavender, bluer than on screen (the LEDs wash out). Brightness here is the boot
    # default; Plasma then sets it per power source (xdg/powerdevilrc) and changes it live.
    auraConfigs."19b6".text = ''
      (
          config_name: "aura_19b6.ron",
          brightness: Med,
          current_mode: Static,
          builtins: {
              Static: (
                  mode: Static,
                  zone: r#None,
                  colour1: (r: ${toString kbdDay.r}, g: ${toString kbdDay.g}, b: ${toString kbdDay.b}),
                  colour2: (r: 0, g: 0, b: 0),
                  speed: Med,
                  direction: Right,
              ),
          },
          multizone_on: false,
          enabled: (
              states: [
                  (zone: Keyboard, boot: true, awake: true, sleep: true, shutdown: true),
              ],
          ),
      )
    '';
  };

  # The Slash lid bar. The NixOS module has no option for slash.ron, so it is
  # written the same way the module writes its own files.
  environment.etc."asusd/slash.ron" = {
    mode = "0644";
    text = ''
      (
          enabled: true,
          brightness: 128,
          display_interval: 3,
          display_mode: Flux,
          show_on_boot: true,
          show_on_shutdown: true,
          show_on_sleep: true,
          show_on_battery: true,
          show_battery_warning: true,
          show_on_lid_closed: true,
      )
    '';
  };

  # Power profiles: PPD, so Plasma's battery-applet slider and its per-source
  # profile settings (System Settings → Power Management: AC / battery / low
  # battery) work. That per-source setting is what replaces asusd's old
  # Performance-on-AC / Quiet-on-battery switching — set it there. The plasma6
  # module already defaults this on; stated so the asusd block above has
  # something to point at.
  services.power-profiles-daemon.enable = true;

  # Started at boot, before SDDM, not left to D-Bus activation. The nixpkgs
  # module only adds the upstream unit through systemd.packages, whose
  # [Install] WantedBy= NixOS ignores, so PPD started on its first D-Bus call.
  # On the first boot (2026-11-24) that call came from powerdevil itself, in
  # the same second, and powerdevil's startup probe lost the race: the
  # per-source "Power Profile" settings were simply absent from System
  # Settings until powerdevil was restarted.
  systemd.services.power-profiles-daemon = {
    wantedBy = [ "multi-user.target" ];
    before = [ "display-manager.service" ];
  };

  # Plasma's "Launch using dedicated GPU" asks switcheroo-control which GPU is
  # discrete; the plasma6 module does not enable it.
  services.switcherooControl.enable = true;

  # ---------------------------------------------------------------------------
  # Desktop — Plasma 6
  # ---------------------------------------------------------------------------

  services.desktopManager.plasma6.enable = true;
  services.displayManager.sddm = {
    enable = true;
    wayland.enable = true;
  };

  # Same DrKonqi coredump loop terra hit (hosts/terra.nix): masked, not
  # excluded, for the same reasons. coredumpctl still has every dump.
  systemd.services."drkonqi-coredump-processor@".enable = false;

  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  hardware.bluetooth.enable = true;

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

  # The password manager holds the SSH key and signs git commits, through its
  # agent socket (dotfiles home/ssh-agent.nix, dotfiles.sshAgent = "bitwarden").
  # Lutris lives here rather than in dotfiles because it pulls in unfree Steam
  # runtime pieces, and only this host allows unfree.
  environment.systemPackages = [
    pkgs.bitwarden-desktop
    pkgs.lutris
    # Konveyor — scrolling column tiling as a KWin effect. Installed means on:
    # the package flips the effect's EnabledByDefault, and KWin finds it
    # through /run/current-system/sw/lib/qt-6/plugins. See pkgs/konveyor.nix.
    konveyor
    # Cursor theme `macOS`, the one liquidark uses (Arch's apple_cursor).
    # Selected in xdg/kcminputrc below.
    pkgs.apple-cursor
    # The panel's power button (celes-panel.js). Breeze's shutdown icon in
    # Breeze's red; the logout screen is the one Mod+Escape opens.
    (pkgs.makeDesktopItem {
      name = "celes-power";
      desktopName = "Log out, restart or shut down";
      exec = "qdbus org.kde.LogoutPrompt /LogoutPrompt promptAll";
      icon = "celes-power";
      noDisplay = true;
    })
    (pkgs.runCommandLocal "celes-power-icon" { } ''
      out=$out/share/icons/hicolor/scalable/apps
      mkdir -p $out
      sed 's/fill:currentColor/fill:#da4453/; s/class="ColorScheme-Text"//' \
        ${pkgs.kdePackages.breeze-icons}/share/icons/breeze/actions/22/system-shutdown.svg > $out/celes-power.svg
      grep -q 'fill:#da4453' $out/celes-power.svg
    '')
  ];

  # The cursor, locked ([$i]). Every Global Theme, Breeze included, writes its
  # own cursor to ~/.config/kdedefaults, which outranks /etc/xdg, and deletes the
  # user's key: a plain value in ~/.config/kcminputrc lasted four minutes
  # (2026-11-29, a switch to Breeze Dark). An immutable key is the one form a
  # theme cannot override. Read at login. 24 matches liquidark.
  environment.etc."xdg/kcminputrc".text = ''
    [Mouse]
    cursorTheme[$i]=macOS
    cursorSize[$i]=24
  '';

  # Bitwarden comes to the front for every unlock and SSH-agent approval. KWin's
  # focus stealing prevention can refuse that; off (0, forced = 2) for it alone.
  # Rules made in System Settings go to ~/.config/kwinrulesrc, beside this one.
  # How it opens (floating, centered) is Konveyor's: nix.kdl below.
  environment.etc."xdg/kwinrulesrc".text = ''
    [celes-bitwarden]
    Description=Bitwarden may come to the front
    wmclass=^[Bb]itwarden$
    wmclassmatch=3
    fsplevel=0
    fsplevelrule=2
  '';

  # No minimize, maximize or close button; H keeps the help button of dialogs
  # that have one. Plasma's GTK sync passes the layout on to GTK apps and Firefox.
  # Apps that draw their own buttons (Steam) ignore it.
  environment.etc."xdg/kwinrc".text = ''
    [org.kde.kdecoration2]
    ButtonsOnRight[$i]=H
  '';

  # Keyboard backlight: low on battery, medium on AC, applied when the power source
  # changes and at login. Of three levels, 33 % rounds to 1 and 67 % to 2. Idle at the
  # desktop draws 9.4 W with it on medium, 8.0 W on low, 6.7 W off (2026-11-29).
  # Defaults only: System Settings → Power Management writes ~/.config over them.
  environment.etc."xdg/powerdevilrc".text = ''
    [AC][Keyboard]
    UseProfileSpecificKeyboardBrightness=true
    KeyboardBrightness=67

    [Battery][Keyboard]
    UseProfileSpecificKeyboardBrightness=true
    KeyboardBrightness=33

    [LowBattery][Keyboard]
    UseProfileSpecificKeyboardBrightness=true
    KeyboardBrightness=33
  '';

  # Home Manager's .zshrc runs compinit. With /etc/zshrc running it too, the two
  # see different fpaths and each rewrites the other's ~/.zcompdump, in every
  # shell: about 3 s to a login prompt, 0.1 s without (2026-11-29).
  programs.zsh.enableGlobalCompInit = false;

  programs.firefox.enable = true;
  # Tridactyl reads its rc and theme (dotfiles) only through a native messenger.
  # Without one it runs with defaults and says nothing. liquidark's was
  # installed by hand in ~/.local/share/tridactyl. Toolbar layout is shared
  # through Firefox Sync: dotfiles home/firefox.nix.
  programs.firefox.nativeMessagingHosts.packages = [ pkgs.tridactyl-native ];
  programs.gamemode.enable = true;

  # Steam itself, the native module (FHS runtime, 32-bit libs, controller udev
  # rules via hardware.steam-hardware). Proton games then reach the 4070 on
  # their own (see the graphics block). Remote Play and LAN game transfers stay
  # closed in the firewall — it is a laptop, often on someone else's network.
  programs.steam.enable = true;

  # Steam's menu entry ships PrefersNonDefaultGPU=true, so Plasma launches the
  # client on the 4070 with __NV_PRIME_RENDER_OFFLOAD=1 /
  # __VK_LAYER_NV_optimus=NVIDIA_only, and every game inherits that. Measured
  # 2026-11-24 with RTD3 working: Steam idle at its main window kept the 4070
  # awake 60 s of 60 (steam + steamwebhelper hold /dev/nvidia*), so the dGPU
  # never slept while Steam was open. Launched without the env, Pixel Remaster
  # under Proton still landed on the 4070 (DXVK picks the discrete GPU itself)
  # and the client stayed off it. Cost: a native OpenGL game now starts on the
  # 780M — give it `__NV_PRIME_RENDER_OFFLOAD=1 __GLX_VENDOR_LIBRARY_NAME=nvidia
  # %command%` as its launch options. --replace-fail is the tripwire: if
  # upstream drops the key, the build fails and this override can go.
  programs.steam.package = pkgs.steam.override {
    steam-unwrapped = pkgs.steam-unwrapped.overrideAttrs (old: {
      postInstall = (old.postInstall or "") + ''
        substituteInPlace $out/share/applications/steam.desktop \
          --replace-fail 'PrefersNonDefaultGPU=true' 'PrefersNonDefaultGPU=false'
      '';
    });
  };

  # The terminal font dotfiles' Ghostty config names (home/terminal.nix).
  fonts.packages = [ pkgs.nerd-fonts.jetbrains-mono ];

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
  # Bitwarden rewrites this entry on every start with the store path it is
  # running from, so autostart pinned whichever version first created it (2026.10.4
  # was still starting with 2026.11.0 installed) until GC would have removed it.
  # It writes in place (fs::write), which follows this link into the read-only
  # store and fails harmlessly. Turning "start automatically on login" off in the
  # app deletes the link, and on again writes a plain file; the activation step
  # removes that file first. It must not survive as `bitwarden.desktop.backup`
  # (home-manager.backupFileExtension): systemd starts that as a second autostart
  # entry, and a second instance raises the window and asks to unlock.
  home-manager.users.brian.xdg.configFile."autostart/bitwarden.desktop" = {
    force = true;
    text = ''
      [Desktop Entry]
      Type=Application
      Name=Bitwarden
      Comment=Bitwarden startup script
      Exec=/run/current-system/sw/bin/bitwarden --autostart
      StartupNotify=false
      Terminal=false
    '';
  };

  home-manager.users.brian = {
    home.activation.bitwardenAutostart = inputs.home-manager.lib.hm.dag.entryBefore [ "checkLinkTargets" ] ''
      f="$HOME/.config/autostart/bitwarden.desktop"
      if [[ -e $f && ! -L $f ]]; then run rm -f "$f"; fi
      run rm -f "$f.backup"
    '';

    # The panel runs at 200%, where the shared 13pt (dotfiles terminal.nix) is
    # too large. Appended, because Ghostty takes the last font-size. One size
    # serves every screen, so text is smaller on an external at a lower scale.
    # No decoration at all: no titlebar from KWin or from GTK.
    home.file.".config/ghostty/config".text = lib.mkAfter ''
      font-size = 11
      window-decoration = none
    '';

    # The panel. Plasma rewrites its own layout file, so Nix owns a script that
    # plasmashell runs, not the file. It runs once per version of the script:
    # panel changes made by hand stay until celes-panel.js next changes.
    systemd.user.services.plasma-panel = {
      Unit = {
        Description = "Apply celes's Plasma panel layout";
        After = [ "plasma-plasmashell.service" ];
        PartOf = [ "graphical-session.target" ];
        StartLimitIntervalSec = 300;
        StartLimitBurst = 10;
      };
      Service = {
        Type = "oneshot";
        RemainAfterExit = true; # so a changed script restarts it on activation
        Restart = "on-failure"; # the panel may not exist yet at login
        RestartSec = 5;
        ExecStart = pkgs.writeShellScript "plasma-panel" ''
          stamp="''${XDG_STATE_HOME:-$HOME/.local/state}/plasma-panel"
          if [[ -e $stamp && $(<"$stamp") == ${./celes-panel.js} ]]; then exit 0; fi
          ${pkgs.systemd}/bin/busctl --user call org.kde.plasmashell /PlasmaShell \
            org.kde.PlasmaShell evaluateScript s "$(<${./celes-panel.js})" || exit 1
          ${pkgs.coreutils}/bin/mkdir -p "''${stamp%/*}"
          echo ${./celes-panel.js} > "$stamp"
        '';
      };
      Install.WantedBy = [ "plasma-workspace.target" ];
    };

    # Keyboard night mode: a dark version of the lavender while the built-in
    # screen is at 25% or below. The level comes from PowerDevil over D-Bus, not
    # /sys/class/backlight, which stays at maximum: KWin dims this OLED itself.
    # Idle dimming does not count (KWin applies it separately from the level).
    # The script only swaps between these two colours, so a colour or effect
    # picked in rog-control-center stays until the service next starts.
    systemd.user.services.kbd-night = {
      Unit = {
        Description = "Darken the keyboard colour when the screen is dim";
        After = [ "plasma-powerdevil.service" ];
        PartOf = [ "graphical-session.target" ];
      };
      Service = {
        Environment = [ "GI_TYPELIB_PATH=${lib.getLib pkgs.glib}/lib/girepository-1.0" ];
        ExecStart = lib.concatStringsSep " " [
          "${pkgs.python3.withPackages (p: [ p.pygobject3 ])}/bin/python3"
          "${./celes-kbd-night.py}"
          "25"
          (kbdHex kbdDay)
          (kbdHex kbdNight)
        ];
        Restart = "on-failure";
        RestartSec = 5;
      };
      Install.WantedBy = [ "plasma-workspace.target" ];
    };

    # Konveyor's config.kdl is the settings page's file (it rewrites it), so
    # Nix owns only this include. Being last, it wins over the same keys in
    # config.kdl's `layout`. Every other setting stays the settings page's.
    # Applies live when the file changes; windows already open keep their width.
    #
    # Widths are for the built-in panel only; external screens keep config.kdl's.
    # A monitor-profile, not `output "eDP-1"`: the settings page writes an
    # `output` block when that screen is customized, and two with one name is a
    # fatal config error. A monitor uses only the first profile it matches, and
    # the shipped ones (portrait, ultrawide) do not match this panel.
    xdg.configFile."konveyor/nix.kdl".text = ''
      layout {
          center-focused-column "always"
      }

      monitor-profile "celes-panel" {
          match name="^eDP-1$"
          layout {
              default-column-width { proportion 0.66; }
              preset-column-widths { proportion 0.33; proportion 0.66; proportion 1.0; }
              // Keeps the panel floating. Plasma docks it when a window is
              // within 1px of its 8px margins, and `gaps 16` lands exactly there.
              struts { top 1; }
          }
      }

      // Window rules from liquidark's Hyprland (dotfiles .config/hypr/rules),
      // sized for the panel's 1440x900. Floating windows open centered, above
      // the row. Read only when a window opens: a title that arrives later is
      // too late. Later rules win, so these override config.kdl's for Steam.
      window-rule {
          match app-id="^[Bb]itwarden$"
          open-floating true
          // Smaller than liquidark's 1000x800, which hid the whole 66% column
          // (923x831) behind it. Keep under that.
          default-column-width { fixed 760; }
          default-window-height { fixed 640; }
      }

      // Mod+M's own class: matching the title would depend on when it arrives.
      window-rule {
          match app-id=r#"^com\.mitchellh\.ghostty\.rmpc$"#
          open-floating true
          default-column-width { fixed 1100; }
          default-window-height { fixed 750; }
      }

      window-rule {
          match app-id="^steam$"
          open-floating true
      }

      window-rule {
          match app-id="^steam$" title="^Steam$"
          open-floating true
          default-column-width { fixed 1200; }
          default-window-height { fixed 750; }
      }

      window-rule {
          match app-id="^steam$" title="^Friends List$"
          open-floating true
          default-column-width { fixed 460; }
          default-window-height { fixed 750; }
      }

      window-rule {
          match app-id=r#"^net\.lutris\.Lutris$"#
          open-floating true
          default-column-width { fixed 1200; }
          default-window-height { fixed 750; }
      }

      // Same keys as liquidark's Hyprland (dotfiles .config/hypr/hyprland.lua).
      // A bind here replaces config.kdl's only when spelled the same (Mod, not
      // Super), and the settings page cannot change these. Konveyor takes keys
      // from KDE's default shortcuts, never from ones set by hand.
      binds {
          Mod+Return { spawn "ghostty"; }
          Mod+B hotkey-overlay-title="Firefox" { spawn "firefox"; }
          // No window-width/height: Ghostty applies the config's just after
          // opening, undoing the rmpc rule's size and leaving it off-center.
          Mod+M hotkey-overlay-title="Music" { spawn "ghostty --class=com.mitchellh.ghostty.rmpc --title=rmpc --window-width=0 --window-height=0 -e rmpc"; }
          Mod+Space hotkey-overlay-title="KRunner" { spawn "krunner"; }
          Mod+F { toggle-window-floating; } // fullscreen: Mod+Shift+F

          Mod+L { focus-column-right; }
          Mod+Shift+H { move-column-left; }
          Mod+Shift+L { move-column-right; }

          Mod+J { focus-workspace-down; }
          Mod+K { focus-workspace-up; }
          Mod+Shift+J { move-window-to-workspace-down; }
          Mod+Shift+K { move-window-to-workspace-up; }

          // Mod+L was KDE's lock, Mod+K the cheatsheet.
          Mod+Alt+L hotkey-overlay-title="Lock screen" { spawn "qdbus org.freedesktop.ScreenSaver /ScreenSaver Lock"; }
          Mod+Slash hotkey-overlay-title="Show Shortcut Cheatsheet" { show-hotkey-overlay; }
          Mod+Escape hotkey-overlay-title="Log out, restart or shut down" { spawn "qdbus org.kde.LogoutPrompt /LogoutPrompt promptAll"; }
      }
    '';

    # Append the include once. `optional`, so rolling back to a generation
    # without nix.kdl is not a config error. Without a config.kdl yet, start
    # from the shipped default as Konveyor would: it only copies that in when
    # no file exists, and a file holding just the include would have no binds.
    home.activation.konveyorInclude = inputs.home-manager.lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      f="$HOME/.config/konveyor/config.kdl"
      if [[ ! -e $f ]]; then
        run install -Dm644 ${konveyor}/share/konveyor/default-config.kdl "$f"
      fi
      if ! grep -qE '^include "nix\.kdl"' "$f" 2>/dev/null; then
        if [[ ! -v DRY_RUN ]]; then
          printf '\n// Set in homelab-nix hosts/celes.nix; keep last.\ninclude "nix.kdl" optional=true\n' >> "$f"
        fi
      fi
    '';

    imports = [ "${inputs.dotfiles}/machines/celes.nix" ];
  };

  system.stateVersion = "26.11";
}
