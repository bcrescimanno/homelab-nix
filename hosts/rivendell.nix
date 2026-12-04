# hosts/rivendell.nix — host-specific configuration.
#
# rivendell: Raspberry Pi 5, 8GB RAM
# Role: Home Assistant, Matter Server, Caddy (reverse proxy),
#       Blocky + Unbound (secondary DNS), NUT (UPS), Glances

{ config, pkgs, lib, inputs, ... }:

{
  imports = [ (import ../lib/homelab.nix "github-runner-rivendell") ];

  # ---------------------------------------------------------------------------
  # Identity
  # ---------------------------------------------------------------------------

  networking.hostName = "rivendell";

  # ---------------------------------------------------------------------------
  # Boot & Disk
  # ---------------------------------------------------------------------------

  # disko will use this declaration to partition and format the NVMe drive
  # during initial installation via nixos-anywhere.
  #
  # Verify the device path with `lsblk` before running nixos-anywhere.
  # NVMe HAT typically presents as /dev/nvme0n1.
  disko.devices = {
    disk.nvme = {
      type = "disk";
      device = "/dev/nvme0n1";
      content = {
        type = "gpt";
        partitions = {
          boot = {
            size = "512M";
            type = "EF00";
            content = {
              type = "filesystem";
              format = "vfat";
              mountpoint = "/boot/firmware";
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

  boot.loader.raspberry-pi.bootloader = "kernel";

  # ---------------------------------------------------------------------------
  # Networking
  # ---------------------------------------------------------------------------

  networking.interfaces.eth0.useDHCP = true;

  # Static ULA for stable IPv6 service addressing, independent of the
  # ISP-delegated (Comcast) GUA prefix, which can rotate without notice.
  # Clients reach Blocky here over IPv6: the UDM Pro advertises this same /64
  # to the LAN and publishes ::8 (mirkwood) / ::9 (rivendell) as the IPv6 DNS
  # servers via RDNSS. SLAAC GUAs still apply for outbound v6 — this only adds
  # a stable, advertisable resolver address. Blocky binds dual-stack (*:53).
  networking.interfaces.eth0.ipv6.addresses = [{
    address = "fd0a:7e1:5e:1::9";
    prefixLength = 64;
  }];

  # VLAN 4 subinterface for IoT network — used exclusively to send Wake-on-LAN
  # broadcasts to IoT VLAN devices from Home Assistant. The switch port is
  # already a trunk ("Allow All" tagged VLANs), so no UniFi changes are needed.
  # HA sends magic packets to 10.0.15.255 (IoT /22 broadcast); the kernel routes
  # them out eth0.4 as a tagged L2 broadcast on VLAN 4. The NixOS firewall
  # default-drops inbound on this interface, so IoT devices cannot reach rivendell.
  networking.vlans."eth0.4" = {
    id = 4;
    interface = "eth0";
  };
  networking.interfaces."eth0.4" = {
    ipv4.addresses = [{
      address = "10.0.12.2";
      prefixLength = 22;
    }];
  };

  # ---------------------------------------------------------------------------
  # System state version
  # ---------------------------------------------------------------------------

  system.stateVersion = "25.11";

  # ---------------------------------------------------------------------------
  # SOPS Secrets
  # ---------------------------------------------------------------------------

  sops = {
    defaultSopsFile = ../secrets/rivendell.yaml;
    defaultSopsFormat = "yaml";
    age.keyFile = "/var/lib/sops-nix/key.txt";

    secrets = {
      # JWT push token for the attic post-build hook — provisioned in phase 2.
      # See step 5-6 in modules/attic.nix for setup instructions.
      attic_push_token = {};
      nut_upsmon_password = {};

      # Credential the three NUT secondaries authenticate with. Separate from
      # nut_upsmon_password on purpose — see the upsmon-secondary user in
      # modules/nut.nix for why a secondary must not hold primary privileges.
      nut_secondary_password = {};

      # SSH private key rivendell uses to power erebor off before the battery
      # dies (homelab.ups.remoteShutdown). A dedicated key rather than a host
      # key, same pattern as nix_remote_builder_key. Default 0400 root:root is
      # right — the shutdown unit runs as root.
      #
      # Public half must be authorized on erebor VIA THE UNIFI CONSOLE UI:
      #   ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHR2C10cUgtEdcQ7YdnDNBet9eTQmD5ByHcZT/920vIO rivendell-erebor-shutdown
      erebor_shutdown_key = {};

      # Group-readable so the Prometheus NUT exporter can read it. The exporter
      # runs with DynamicUser=true (the nixpkgs exporters default), so its UID is
      # not stable and the file cannot simply be chowned to it — a supplementary
      # group is the way in. See the SupplementaryGroups line in modules/nut.nix.
      #
      # Default sops mode is 0400 root:root, which the exporter cannot read; it
      # would start, fail to authenticate, and export nothing while the unit
      # still looked healthy.
      #
      # NUT itself is unaffected: upsd reads this as root, and root ignores the
      # group bits.
      nut_ha_password = {
        mode  = "0440";
        group = config.users.groups.nut-monitor.name;
      };
      github_runner_token = {
        owner = "github-runner-rivendell";
      };

      # Read-only GitHub token for the Gatus CI-runner checks (modules/gatus.nix).
      #
      # Deliberately NOT github_runner_token above. That one is the runner's
      # registration credential: rotating it must be paired with re-registering
      # both runners, and it carries write access it would be careless to hand
      # to a monitor. This one is a fine-grained PAT scoped to this repo with
      # a single permission — Administration: Read-only — which is what
      # GET /actions/runners requires. Same reasoning as the split between
      # nut_upsmon_password and nut_ha_password.
      #
      # Must be the full env-file line, not a bare token:
      #   GATUS_GITHUB_TOKEN=github_pat_...
      # sops default 0400 root:root is correct — systemd reads EnvironmentFile
      # as root before dropping to gatus' DynamicUser.
      gatus_github_token = {};
    };
  };

  home-manager.users.brian = {
    imports = [ "${inputs.dotfiles}/machines/rivendell.nix" ];
  };

  # ---------------------------------------------------------------------------
  # Backup
  # ---------------------------------------------------------------------------
  # Notify-only (Pis stay manual — see modules/reboot-policy.nix). dnsPeer is
  # set now so enabling `auto` later can never take both resolvers down.
  # ---------------------------------------------------------------------------
  # Wake shed hosts back up once mains is stably restored
  # ---------------------------------------------------------------------------
  #
  # orthanc sheds itself 5 minutes into an outage (homelab.ups.shed* in
  # hosts/orthanc.nix) to extend runtime for the DNS pair. That shed is a soft
  # poweroff while the UPS still supplies AC, so orthanc's BIOS never sees an AC
  # transition and cannot restore itself — a magic packet is the only way back.
  # rivendell is the right sender: it is Tier 0 and stays up throughout.
  #
  # minOutageMinutes matches orthanc's shedAfterMinutes: below 5 minutes nothing
  # would have shed, so an unreachable orthanc is down for an unrelated reason
  # and must be left alone. stableMinutes is the anti-flap buffer — utilities
  # bounce power repeatedly while restoring, and every bounce restarts it.
  #
  # MAC is enp5s0, orthanc's 10.0.1.10 LAN port, which is the interface with
  # wakeOnLan armed. Broadcast must be the LAN's own, not 255.255.255.255.
  # ---------------------------------------------------------------------------
  # Cleanly power off erebor before the battery dies
  # ---------------------------------------------------------------------------
  #
  # erebor is a UNAS Pro 4 on UniFi OS: no NUT client, cannot be an upsmon
  # secondary. Before this it ran until UPS output stopped and took an unclean
  # cut on a 4-disk Btrfs RAID 6 every outage — the largest remaining exposure in
  # the power chain. It is Debian 11 + systemd underneath, so SSH `poweroff`
  # works.
  #
  # 25% is chosen to sit well clear of `battery.charge.low` (10), where upsmon
  # sets FSD and everything else starts shutting down: the array needs its own
  # quiet window to flush, not a scramble shared with three other hosts.
  #
  # ORDERING. erebor's shares are `hard` NFS mounts, so IO to a vanished server
  # blocks forever. Consumers must be gone first or they hang, fail to unmount at
  # FSD, stall past systemd's timeout and take the very unclean cut this
  # prevents:
  #   * rivendell's OWN two mounts are lazily unmounted here (unmountFirst).
  #   * orthanc sheds at 5 min and pirateship at 35% charge, both before this
  #     25% trigger; waitForDown VERIFIES that rather than trusting it.
  # mirkwood is absent from waitForDown on purpose — it mounts erebor only for
  # restic, via an automount that is idle unless a backup is running.
  #
  # !! MANUAL PREREQUISITE !! The public half of erebor_shutdown_key must be
  # authorized on erebor, added through the **UniFi console's SSH-key UI** rather
  # than by hand-editing /root/.ssh/authorized_keys — a UniFi OS update will drop
  # a hand-added key and this would silently stop working. The script reports an
  # SSH failure at priority 5 precisely so that cannot go unnoticed.
  homelab.ups.remoteShutdown = {
    enable = true;
    belowCharge = 25;
    keyFile = config.sops.secrets.erebor_shutdown_key.path;
    unmountFirst = [
      "/var/backup/erebor"
      "/var/lib/media/music"
    ];
    waitForDown = [
      "10.0.1.10" # orthanc
      "10.0.1.35" # pirateship
    ];
    waitMinutes = 5;
    targets = [
      {
        name = "erebor";
        host = "10.0.1.22";
        user = "root";
      }
    ];
  };

  homelab.ups.wakeOnRestore = {
    enable = true;
    stableMinutes = 3;
    minOutageMinutes = 5;
    targets = [
      {
        name = "orthanc";
        mac = "fc:34:97:a6:4f:ad";
        ip = "10.0.1.10";
      }
    ];
  };

  homelab.reboot.dnsPeer = "10.0.1.8";  # mirkwood

  homelab.backup.paths = [
    "/var/lib/homeassistant/config"

    # Matter fabric. Back to the container path — services.matter-server was
    # reverted (see modules/homeassistant.nix). If the native module is ever
    # re-enabled this MUST become /var/lib/private/matter-server: that module
    # uses DynamicUser=true, so systemd keeps the real state directory under
    # /var/lib/private and leaves a symlink at the unprefixed path, and restic
    # archives a symlink as a symlink — backing up the unprefixed path would
    # capture a link and none of the fabric, discovered only at restore time.
    "/var/lib/matter-server/data"

    # Thread dataset. otbr-agent runs as root (no DynamicUser), so
    # StateDirectory=thread is a real directory and needs no private/ prefix.
    "/var/lib/thread"

    "/var/lib/caddy"

    # Music Assistant: library DB, provider config, and the streams/webserver
    # publish_ip pin (see the comment in modules/music-assistant.nix). The
    # /var/lib/private prefix is REQUIRED — services.music-assistant sets
    # DynamicUser=true, exactly the case the matter-server note above warns
    # about. This was "/var/lib/music-assistant" from 2026-03-28 to 2026-08-10
    # and every snapshot in that window holds a single 0-byte symlink and no MA
    # data at all. Verify after changing with:
    #   restic ls <snap> | grep -c '^/var/lib/private/music-assistant'
    "/var/lib/private/music-assistant"
  ];

  # ---------------------------------------------------------------------------
  # NFS client support
  # ---------------------------------------------------------------------------
  boot.supportedFilesystems = [ "nfs" ];
  services.rpcbind.enable = true;

  # ---------------------------------------------------------------------------
  # NAS mounts (erebor — music library, read-only)
  #
  # Music Assistant reads the library directly from erebor rather than going
  # through Navidrome. Mount is read-only since rivendell never writes media.
  # _netdev + automount ensures boot doesn't hang if erebor is unavailable.
  #
  # Note: the music-assistant service user must be able to read the mounted
  # files. Configure the erebor NFS export with appropriate uid mapping
  # (e.g. all_squash + anonuid/anongid, or world-readable file permissions).
  # ---------------------------------------------------------------------------
  fileSystems."/var/lib/media/music" = {
    device = "erebor.theshire.io:/var/nfs/shared/media/music";
    fsType = "nfs";
    options = [ "_netdev" "nofail" "x-systemd.automount" "noauto" "ro" ];
  };

  # ---------------------------------------------------------------------------
  # GitHub Actions self-hosted runner — aarch64 pre-build for flake updates
  #
  # Builds all Pi closures natively when Renovate opens a flake.lock PR.
  # The nix-daemon's post-build hook pushes results to attic automatically,
  # so deploys that follow get cache hits instead of recompiling.
  #
  # ---------------------------------------------------------------------------
  services.github-runners.rivendell = {
    enable = true;
    url = "https://github.com/bcrescimanno/homelab-nix";
    tokenFile = config.sops.secrets.github_runner_token.path;
    name = "rivendell";
    extraLabels = [ "nix-builder" ];
    replace = true;
    user = "github-runner-rivendell";
    extraPackages = with pkgs; [ nix git openssh ];
    # No `package` override needed: Node 20 reached EOL and was removed from
    # nixpkgs, so github-runner now defaults to nodeRuntimes = [ "node24" ].
  };

  # The runner's own cgroup holds the CI job's `nix build` CLIENT, which is
  # where evaluation happens — the builds themselves land under nix-daemon
  # (below). Evaluating three Pi toplevels took ~1.5 GB RSS on 2026-10-21 and
  # 2.3 GB of anon memory on 2026-11-02. Its memory budget is shared with
  # nix-daemon through build.slice (below), not set per service.
  systemd.services.github-runner-rivendell.serviceConfig.Slice = "build.slice";

  # A switch must not kill a CI job mid-build. Renovate's lock PRs used to open
  # around 12:00–12:20 UTC, which is rivendell's 04:20 nightly upgrade
  # (base.nix); on 2026-11-07 that upgrade restarted this unit and cancelled
  # #964's pre-build. renovate.json now schedules them for the evening, but a
  # PR whose CI is still running (a slow lock, a hand-pushed branch) can still
  # meet the upgrade, so this stays. nix-daemon restarting in the same switch
  # is harmless: it runs KillMode=process, so the worker serving the build
  # survives.
  #
  # The cost: a changed runner (version, token, extraPackages) takes effect
  # only at the next reboot or `systemctl restart github-runner-rivendell`.
  # rivendell does not auto-reboot, so restart it by hand after changing the
  # runner config. A new unit still gets started on a switch; this only stops
  # an already-running one being restarted.
  systemd.services.github-runner-rivendell.restartIfChanged = false;

  # An OOM-killed build must fail the JOB, not end the runner. With systemd's
  # default OOMPolicy=stop, build.slice killing the job's `nix` client on
  # 2026-11-07 10:07 stopped the whole service, and with the module's
  # Restart=no (forced over below) it stayed down for 5h40m. Every PR's required aarch64 check
  # queued behind it (#964–#967). `continue` lets the kernel kill the child
  # while Runner.Listener reports the failure and takes the next job.
  # Restart=on-failure covers any other kind of crash.
  systemd.services.github-runner-rivendell.serviceConfig = {
    OOMPolicy = "continue";
    Restart = lib.mkForce "on-failure"; # the module sets "no" unless ephemeral
    RestartSec = "30s";
  };

  # ---------------------------------------------------------------------------
  # Build resource limits — rivendell is NOT a dedicated builder
  #
  # This host serves Caddy (all *.theshire.io TLS), Home Assistant, secondary
  # DNS, ntfy and Gatus while also acting as the aarch64 CI runner. On
  # 2026-07-31 a pre-build run took the whole host down: base.nix sets
  # max-jobs = 4, so four concurrent Go compiles (the Caddy cloudflare-dns
  # plugin peaks at ~2.2GB RSS each) exhausted 8GB of RAM *and* the 4GB zram
  # swap. zram stores compressed pages in RAM, so filling it consumed the very
  # memory it was meant to relieve. Result: load average 58, ~9MB available,
  # kernel still answering ICMP but no userspace process able to make progress
  # — Caddy, DNS and even sshd wedged. Recovery required a power cycle.
  #
  # NB: builds run as children of nix-daemon, NOT inside the github-runner
  # cgroup, so limiting the runner service alone would have no effect. The
  # limits have to land on nix-daemon.
  # ---------------------------------------------------------------------------

  # Serialise builds and leave CPU for the services this host actually exists
  # to run. Overrides base.nix's max-jobs = 4.
  nix.settings.max-jobs = lib.mkForce 1;
  nix.settings.cores = 2;

  # Builds yield to interactive/service workloads.
  nix.daemonCPUSchedPolicy = "idle";
  nix.daemonIOSchedClass = "idle";

  # Hard backstop: a runaway build gets OOM-killed inside build.slice instead
  # of taking the host with it. A failed build is recoverable; a wedged
  # rivendell needs physical access.
  #
  # ONE budget for everything build-shaped, not one per service. Until
  # 2026-11-02 the runner had 3G and nix-daemon 4G of their own: 7 of 8 GiB.
  # Lock PR #950's eval (2.3 GB, runner) plus a vaultwarden Rust compile
  # (~2 GB, nix-daemon) each stayed under its own cap while together they took
  # anon memory to 6.1 GiB, squeezed the page cache to 0.1 GiB and thrashed the
  # host for an hour (17k major faults/s) — sshd, DNS, Caddy, HA, ntfy and the
  # NUT primary all dark until a power cycle. Per-cgroup caps protect nothing
  # if their sum leaves the services no room. 4G leaves ~4 GiB for a host whose
  # services sit at ~1.3 GiB with a few GiB of cache they depend on.
  #
  # A cgroup at its MemoryMax with no swap does not necessarily OOM: the kernel
  # keeps reclaiming the slice's own file pages (rustc, the nix binary) and the
  # build crawls instead of dying. systemd-oomd ends that: it kills the
  # thrashing child once the slice's memory pressure stays above the limit.
  # oomd needs PSI, which the RPi kernel builds but leaves off
  # (CONFIG_PSI_DEFAULT_DISABLED=y) — hence `psi=1`, effective after a reboot.
  # Verify with `ls /proc/pressure` and `systemctl is-active systemd-oomd`.
  #
  # MemorySwapMax = 0 is what makes MemoryMax a backstop. MemoryMax caps only
  # the cgroup's RAM. With swap left unlimited, a build pushed past its limit
  # swaps instead of dying, and zram keeps the compressed pages in host RAM,
  # where this cgroup is not charged for them. It is the 2026-07-31 failure
  # by another route. On 2026-10-20 the lock PR's duckdb compile froze the host
  # from 20:05 to 22:45 under exactly these limits: no OOM kill, no scrapes,
  # journald 40 minutes behind, tailscaled and the UPS USB link both lost.
  #
  # Neither limit is enforced unless the kernel has the memory
  # controller, which the Pi firmware disables. See `cgroup_enable=memory` in
  # flake.nix's piModules. Until a reboot onto that cmdline they are inert.
  #
  # No MemoryHigh. Once the controller worked (2026-10-21), MemoryHigh = 3G
  # combined with no swap left a 3.8 GB pytest throttled for 34 minutes with
  # zero OOM kills. MemoryHigh slows a cgroup down; it never kills anything.
  # A build over budget should fail fast at MemoryMax, not stall the CI
  # runner for hours.
  systemd.slices.build = {
    description = "Nix builds and CI evaluation (shared memory budget)";
    sliceConfig = {
      MemoryMax = "4G";
      MemorySwapMax = "0";
      ManagedOOMMemoryPressure = "kill";
      ManagedOOMMemoryPressureLimit = "40%";
      ManagedOOMMemoryPressureDurationSec = "20s";
    };
  };

  systemd.services.nix-daemon.serviceConfig.Slice = "build.slice";

  systemd.oomd.enable = true;
  boot.kernelParams = [ "psi=1" ];
}
