# hosts/celes-graphics.nix — celes's hybrid graphics: the 780M drives the desktop,
# the 4070 sleeps until something asks for it. Shared NVIDIA settings are in
# modules/desktop/nvidia.nix.
{ config, pkgs, ... }:

{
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
  assertions = [
    (
      let
        version = config.boot.kernelPackages.nvidiaPackages.latest.version;
        reviewed = "620.73.04";
      in
      {
        assertion = version == reviewed;
        message = "celes: patches/nvidia-open-rtd3-kthread-nullfs.patch was reviewed for NVIDIA ${reviewed}, not ${version}. See hardware.nvidia in hosts/celes-graphics.nix.";
      }
    )
  ];

  hardware.nvidia = {
    # Open modules (modules/desktop/nvidia.nix): Ada works with either; Arch ran these.
    #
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
    powerManagement = {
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

  # Plasma's "Launch using dedicated GPU" asks switcheroo-control which GPU is
  # discrete; the plasma6 module does not enable it.
  services.switcherooControl.enable = true;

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
}
