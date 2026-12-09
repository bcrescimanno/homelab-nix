# modules/base.nix — shared configuration for all Pi devices.
#

{ config, pkgs, lib, brianSshKey, ... }:

let
  # Staggered upgrade times: orthanc warms attic first, then Pis pull cached artifacts.
  upgradeTime = {
    orthanc    = "04:00";
    rivendell  = "04:20";
    mirkwood   = "04:40";
    pirateship = "05:00";
    terra      = "05:20"; # last; nothing else pulls from what it builds
  }.${config.networking.hostName} or "04:00";
in
{
  imports = [ ./alloy.nix ./attic-push.nix ./home-manager.nix ./post-upgrade-check.nix ./reboot-policy.nix ./tailscale.nix ];

  # ---------------------------------------------------------------------------
  # Users
  # ---------------------------------------------------------------------------

  # `users.mutableUsers = false` is an important NixOS concept. It means
  # that users and passwords can ONLY be set via this configuration — you
  # cannot use `adduser` or `passwd` on the running system and have it
  # persist. This enforces that your config file is the single source of
  # truth for who can log in.
  users.mutableUsers = false;

  programs.zsh.enable = true;

  users.users.brian = {
    shell = pkgs.zsh;
    isNormalUser = true;
    # `wheel` allows `sudo`. `podman` allows managing containers without sudo.
    extraGroups = [ "wheel" "podman" ];

    # Your public SSH key goes here. You will never need a password to log in.
    # Generate with `ssh-keygen -t ed25519` if you don't have one.
    openssh.authorizedKeys.keys = [ brianSshKey ];
  };

  # Allow wheel group to use sudo without a password.
  # Remove `NOPASSWD` if you want to require the password on sudo.
  security.sudo.wheelNeedsPassword = false;

  # ---------------------------------------------------------------------------
  # SSH
  # ---------------------------------------------------------------------------

  services.openssh = {
    enable = true;
    settings = {
      # Never allow root login — always log in as your user and sudo if needed.
      PermitRootLogin = "no";
      # Disable password authentication entirely. SSH keys only.
      # This is safe because we've declared our key above.
      PasswordAuthentication = false;
    };
  };

  # ---------------------------------------------------------------------------
  # Firewall
  # ---------------------------------------------------------------------------

  # NixOS enables a firewall by default. We explicitly allow only what we need.
  # Services declared elsewhere in your config (like openssh above) will
  # automatically open their ports — you don't need to list port 22 here.
  # Append search domain so bare hostnames resolve (e.g. `mirkwood` → `mirkwood.home.theshire.io`).
  # This lets containers and services reference each other without the full suffix.
  networking.search = [ "home.theshire.io" ];

  # network-online.target must mean "IPv4 works". dhcpcd's default (`waitip`
  # with no family) forks — and so reaches network-online — on the FIRST
  # address of any kind, and the router advertisement's ULA routinely beats
  # the DHCPv4 ACK by several seconds. Everything this lab reaches over the
  # network is IPv4 (erebor's NFS, GitHub for the nightly upgrade, upsd by IP),
  # so in that window it fails with "Network is unreachable". Seen on orthanc
  # 2026-10-04: network-online at 04:02:27, Jellyfin tripped the media
  # automount at :30, IPv4 lease at :33 — var-lib-media.mount left failed.
  networking.dhcpcd.wait = "ipv4";

  networking.firewall = {
    enable = true;
    # Open additional ports as needed. For example, if you want to access
    # the arr stack web UIs directly from your local network:
    # allowedTCPPorts = [ 8989 7878 9696 8080 ]; # sonarr radarr prowlarr qbit
  };

  # ---------------------------------------------------------------------------
  # Podman
  # ---------------------------------------------------------------------------

  # Enable Podman as the container runtime. NixOS's virtualisation module
  # handles installing Podman, configuring the socket, and setting up the
  # default OCI runtime (crun).
  virtualisation.podman = {
    enable = true;
    dockerSocket.enable = true;
    # Creates a `docker` symlink so any tools or scripts that call `docker`
    # will transparently use Podman instead. Handy for compatibility.
    dockerCompat = true;
    # Enables the Podman socket, which lets tools like podman-compose
    # and some GUIs communicate with Podman the same way they would Docker.
    # Disable Podman's built-in container DNS (aardvark-dns). None of our
    # containers need to resolve each other by name — they use IPs or ports
    # directly. Keeping this enabled occupies port 53 on the bridge interface
    # which conflicts with Technitium on hosts that run it.
    defaultNetwork.settings.dns_enabled = false;
  };

  virtualisation.oci-containers.backend = "podman";

  # ---------------------------------------------------------------------------
  # Automatic updates
  # ---------------------------------------------------------------------------

  # homelab-upgrade is a shared oneshot service present on all hosts.
  # Each host upgrades independently on a staggered schedule (see timer below):
  # orthanc first (warms attic), then rivendell, mirkwood, pirateship.
  # Each runs nixos-rebuild switch and sends its own ntfy notification.
  systemd.services.homelab-upgrade = {
    description = "Homelab NixOS upgrade";
    requires = [ "network-online.target" ];
    after = [ "network-online.target" ];

    # This unit activates the closure that contains this unit, so without
    # these two lines it restarts itself out from under the upgrade.
    #
    # Every NixOS-generated unit embeds coreutils/findutils/gnugrep/gnused/
    # systemd store paths in its Environment=PATH, so a stdenv-wide bump
    # changes homelab-upgrade.service's own unit FILE. switch-to-configuration
    # then dutifully restarts it. nixos-rebuild runs activation in a detached
    # `systemd-run --unit=nixos-rebuild-switch-to-configuration` transient
    # unit, so the switch survives — but the shell driving it takes SIGTERM
    # mid-run (result 'signal' -> OnFailure -> ntfy), and the restart starts a
    # SECOND nixos-rebuild that collides with the still-running transient unit:
    #   Failed to start transient service unit: Unit
    #   nixos-rebuild-switch-to-configuration.service was already loaded or
    #   has a fragment file.
    # That is a second failure and a second ntfy, for an upgrade that in fact
    # applied cleanly. Hit orthanc, mirkwood and pirateship on 2026-08-30
    # (systemd 261 -> 261.2, findutils 4.10 -> 4.11, tzdata 2026b -> 2026c);
    # rivendell was spared only because a manual deploy the day before had
    # already taken that stdenv bump while this unit was not running.
    #
    # restartIfChanged = false makes switch-to-configuration leave the unit
    # alone; the new definition is picked up at the next timer trigger, which
    # is the only time a oneshot upgrade unit runs anyway. Upstream's
    # system.autoUpgrade does exactly this, including X-StopOnRemoval.
    #
    # It is NOT sufficient on its own: X-RestartIfChanged only governs whether
    # an ACTIVE unit is restarted, and this oneshot is inactive between timer
    # triggers. X-OnlyManualStart (below) is the marker that stops s-t-c
    # STARTING it -- which here would mean an upgrade recursively launching a
    # second upgrade. See modules/music-sync.nix for how this bit us.
    restartIfChanged = false;

    serviceConfig = {
      Type = "oneshot";
      # --refresh re-fetches the latest flake revision from GitHub.
      ExecStart = toString (pkgs.writeShellScript "homelab-upgrade-run" ''
        exec /run/current-system/sw/bin/nixos-rebuild switch \
          --flake "github:bcrescimanno/homelab-nix#${config.networking.hostName}" \
          --refresh
      '');
    };
    unitConfig = {
      OnSuccess = "homelab-upgrade-check.service";
      OnFailure = "homelab-upgrade-notify-failure.service";
      # Do not stop a running upgrade just because the unit disappeared from
      # the closure it is currently activating.
      X-StopOnRemoval = false;
      # Never let activation start an upgrade; only the timer may.
      X-OnlyManualStart = true;
    };
  };

  systemd.timers.homelab-upgrade = {
    description = "Daily NixOS upgrade";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = upgradeTime;
      Persistent = true;
      # Small jitter to avoid GitHub rate-limiting when multiple hosts hit
      # the flake source at nearly the same second.
      RandomizedDelaySec = "2m";
    };
  };

  systemd.services.homelab-upgrade-notify-failure = {
    description = "Notify ntfy of failed homelab upgrade";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.curl}/bin/curl -s "
        + "--connect-timeout 5 --max-time 30 --retry 5 --retry-delay 15 --retry-all-errors "
        + "-H 'Title: NixOS Upgrade FAILED' "
        + "-H 'Priority: 4' "
        + "-H 'Tags: rotating_light' "
        + "-d '${config.networking.hostName} upgrade failed — check journalctl -u homelab-upgrade' "
        + "http://10.0.1.9:2586/homelab";
    };
  };

  # ---------------------------------------------------------------------------
  # Common packages
  # ---------------------------------------------------------------------------

  # These are packages installed at the system level, available to all users.
  # In Nix, installing a package here doesn't "pollute" the system — it's
  # tracked and can be removed just as declaratively as it was added.
  environment.systemPackages = with pkgs; [
    git
    btop
    curl
    wget
    jq
    lsof
    home-manager
    python3
    sqlite
    bind.dnsutils  # dig, nslookup
    usbutils       # lsusb
    # Only the terminfo output (a cached download, no Ghostty build). Without it
    # an SSH login from Ghostty prints "can't find terminal definition for
    # xterm-ghostty" twice from set-environment's `export TERM=$TERM`; ncurses
    # 6.6 ships `ghostty` but not the `xterm-ghostty` name Ghostty sends.
    ghostty.terminfo
    ripgrep
  ];

  # ---------------------------------------------------------------------------
  # Locale & timezone
  # ---------------------------------------------------------------------------

  time.timeZone = "America/Los_Angeles"; # adjust to your timezone
  i18n.defaultLocale = "en_US.UTF-8";

  # ---------------------------------------------------------------------------
  # Misc
  # ---------------------------------------------------------------------------

  # systemd ≥260 tries to set vm.mmap_rnd_bits but the RPi kernel doesn't
  # support this sysctl. The '-' prefix makes the write failure non-fatal.
  # File sorts after NixOS's own 60-nixos.conf to ensure it takes precedence.
  environment.etc."sysctl.d/99-rpi-compat.conf".text = "-vm.mmap_rnd_bits = 32\n";

  # Write the current system configuration (the /nix/store path) to
  # /run/current-system/configuration. Handy for debugging.
  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  # Build locally on all hosts — heavy aarch64 artifacts (kernel, etc.) are
  # pre-built by the rivendell CI runner and pushed to attic before deploys.
  nix.settings.max-jobs = 4;

  # Allow the nix daemon to be used by wheel users for building.
  nix.settings.trusted-users = [ "root" "@wheel" ];

  # Increase download buffer to avoid "download buffer is full" warnings during
  # deploys. Default is 64MB; 256MB is comfortable on Pi 5 (4-8GB RAM).
  nix.settings.download-buffer-size = 256 * 1024 * 1024;

  # zram swap: gives 4GB Pis breathing room during memory-intensive builds
  # (e.g. kernel compilation). zram compresses pages in RAM — no disk I/O,
  # ~2x memory multiplier typical. Without this, parallel `make` during kernel
  # builds OOM-kills the process on 4GB Pis.
  zramSwap.enable = true;

  # Periodically clean up old generations to free disk space.
  # Keeps the last 7 days of builds. You can always roll back within that window.
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 7d";
  };
}
