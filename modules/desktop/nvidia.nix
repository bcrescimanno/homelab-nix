# modules/desktop/nvidia.nix — what every NVIDIA desktop here needs.
#
# Hybrid graphics, power saving beyond suspend, and driver patches are per
# machine: see hosts/celes-graphics.nix.
{ config, lib, ... }:

{
  hardware.graphics = {
    enable = true;
    enable32Bit = true; # Wine/Lutris and 32-bit games
  };

  hardware.nvidia = {
    open = true;
    package = lib.mkDefault config.boot.kernelPackages.nvidiaPackages.latest;
    modesetting.enable = true;
    powerManagement.enable = true; # keeps video memory across suspend
  };
}
