# hosts/celes-asus.nix — celes's ASUS hardware: charge limit, keyboard, Slash lid bar.
{ pkgs, lib, ... }:

let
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
  # ASUS firmware controls — asusd
  # ---------------------------------------------------------------------------
  #
  # asusd keeps the charge limit, the keyboard backlight and the Slash lid bar.
  # It does NOT manage power profiles here: power-profiles-daemon does
  # (modules/desktop/plasma.nix),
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

  home-manager.users.brian = {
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
  };
}
