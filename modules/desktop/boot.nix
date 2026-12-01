# modules/desktop/boot.nix — kernel, boot loader, boot splash.
{ pkgs, ... }:

{
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # Mainline, like terra. Not optional on celes's ASUS hardware: TDP/PPT and the
  # MUX/dGPU switches come from the asus-armoury driver (mainline since 6.19),
  # and asusctl's own README says the minimum supported kernel is "always the
  # latest".
  boot.kernelPackages = pkgs.linuxPackages_latest;

  # Boot and shutdown splash. Breeze with its stock Plasma logo, because the
  # splash Plasma shows after login is the same picture: white logo, centred on
  # black. theme = "breeze" alone would give NixOS's rebranded build of it (a
  # 48px snowflake), hence themePackages.
  #
  # The font is the one the theme asks for; only this file goes into the initrd.
  # Each host sets the scale: boot.plymouth.extraConfig = "DeviceScale=...".
  #
  # Escape shows the console. If a boot goes wrong, `e` in the systemd-boot menu
  # and `plymouth.enable=0 loglevel=7 systemd.show_status=true` gives text back.
  boot.plymouth = {
    enable = true;
    theme = "breeze";
    themePackages = [ pkgs.kdePackages.breeze-plymouth ];
    font = "${pkgs.noto-fonts}/share/fonts/noto/NotoSans.ttf";
  };
  # Keeps text off the screen before and after the splash. `auto` still prints
  # unit status when something fails or stalls. The module adds `splash`.
  boot.consoleLogLevel = 3;
  boot.kernelParams = [ "quiet" "udev.log_level=3" "systemd.show_status=auto" ];
}
