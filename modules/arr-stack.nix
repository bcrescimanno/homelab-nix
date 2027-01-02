# modules/arr-stack.nix — VPN-connected container stack
#
# All arr containers share gluetun's network namespace. If the VPN
# drops, all containers lose connectivity — this is the kill switch.
#
# -----------------------------------------------------------------------------
# Why this is still containers (reviewed 2026-08-01)
#
# DECISION: stay on gluetun + containers. This is a deliberate exception to the
# "prefer declarative services" principle in CLAUDE.md, not an oversight, and it
# stands until the declarative path works with no extra hassle. Re-read this
# before anyone "fixes" it.
#
# What CHANGED — nixpkgs has caught up on the easy half. Every app in this
# stack now has a native module with real declarative config:
#   services.qbittorrent  — full deep-INI `serverConfig`. This alone would
#     retire most of the preStart dance below: the PBKDF2 password hash,
#     WebUI\LocalHostAuth, and the WebUI\BanList clearing all become plain Nix.
#     Only Session\Interface genuinely needs runtime resolution, since it is
#     tun0's address and changes per restart.
#   services.sabnzbd      — `settings` covers the whole ini INCLUDING `servers`,
#     with `secretFiles` for the Usenet password so it can finally come from
#     sops. This retires the "SAB's ini is imperative" constraint and makes the
#     open direct_unpack question a one-line change.
#   services.{radarr,sonarr,prowlarr,lidarr} — `settings` plus
#     `environmentFiles` taking ARR__SECTION__KEY=... for API keys.
#
# What did NOT change — the blocker was never the apps, it is the kill switch.
# There is no native equivalent of gluetun's netns. The candidate is the
# VPN-Confinement flake (Maroka-chan/VPN-Confinement), which does the netns and
# DNS-leak part properly: it sets NetworkNamespacePath on each unit and blocks
# /run/nscd and /run/resolvconf.
#
# The cost that makes it "extra hassle": VPN-Confinement has NO ProtonVPN
# NAT-PMP port forwarding. gluetun's port-forward negotiation and its ~60s
# renewal loop would have to be reimplemented here as a bespoke service —
# libnatpmp is in nixpkgs, so it is possible, but it means owning the fiddliest
# and most breakage-prone part of this stack by hand, and qbittorrent-port-sync
# would have to be rebuilt on top of it. That is a real regression in
# reliability traded for a principle, on the one service where a silent failure
# means seeding stops and the VPN may not be protecting anything.
#
# Do not migrate this piecemeal. Plan.md Phase 3 moves the whole stack to
# orthanc; the container->native change and the host move should happen in ONE
# migration, not two, because each one separately re-tests the same qBittorrent
# and gluetun behaviour that is expensive to verify.
#
# Revisit when EITHER: VPN-Confinement (or a successor) grows NAT-PMP port
# forwarding, OR gluetun gains a supported way to hand its forwarded port to a
# host-side service so the netns can hold only the torrent client.
# -----------------------------------------------------------------------------

{ config, pkgs, lib, ... }:

let
  # ---------------------------------------------------------------------------
  # Servarr local-address auth bypass
  #
  # All four apps are reached through Caddy on rivendell, from the LAN or the
  # tailnet, and none of them is published to the internet — the Cloudflare
  # Tunnel on orthanc carries only `stream` and `vault`. The login form was
  # therefore pure friction, so AuthenticationRequired is flipped to
  # DisabledForLocalAddresses: a request whose peer address is RFC1918 skips
  # the login page, anything else still gets Forms auth.
  #
  # AuthenticationMethod STAYS `Forms`. It is the fallback for a non-local
  # request; setting it to `None` would disable authentication unconditionally,
  # which is a different and much broader change.
  #
  # TrustedNetworks IS MANDATORY HERE, not optional hardening — without it
  # DisabledForLocalAddresses does nothing at all behind a reverse proxy.
  # It is Servarr's trusted-*proxy* list: an address in it is permitted to
  # assert a client IP via X-Forwarded-For.
  #
  # CVE-2026-30975 (GHSA-h5qx-5hjf-7c9r) was DisabledForLocalAddresses with no
  # trusted-proxy list — older builds honoured X-Forwarded-For from anyone, so
  # a caller could send `X-Forwarded-For: 127.0.0.1` and skip auth. The fix
  # FAILS CLOSED: on a patched build, a request that carries X-Forwarded-For
  # from a peer that is not in TrustedNetworks is treated as NON-local, even
  # though the peer itself is RFC1918. Measured on pirateship 2026-09-20,
  # against Radarr with an empty TrustedNetworks:
  #   curl 127.0.0.1:7878/                               -> 200 (bypassed)
  #   curl 127.0.0.1:7878/ -H 'X-Forwarded-For: 10.0.1.50' -> 302 /login
  # Caddy always sends X-Forwarded-For, so an empty list means every request
  # through the proxy — i.e. every real request — still gets the login form.
  # Lidarr 3.1.0 predates the fix and bypassed regardless; do not let that
  # mislead you into thinking the list is unnecessary.
  #
  # The two addresses are the two forms Caddy's connection can arrive in:
  # rivendell itself (10.0.1.9), and the podman bridge gateway (10.88.0.1) for
  # anything originating on pirateship, since the WebUIs live in gluetun's
  # netns and a host-side connection is SNAT'd. Both are the proxy, never a
  # client. Keep this list to proxies: any address added here is trusted to
  # name whichever client IP it likes.
  #
  # KNOWN LIMIT: with the proxy trusted, Servarr judges the REAL client, and
  # "local" means RFC1918. A tailnet client is 100.64.0.0/10, which is not,
  # so Tailscale users still get the login form. That is Servarr's own notion
  # of local and it is not configurable. The only way to cover the tailnet
  # would be to stop Caddy sending X-Forwarded-For to these vhosts, which
  # would make every client look like the proxy — deliberately not done.
  #
  # Re-asserted on every container start because the apps rewrite config.xml
  # themselves — on any settings change in the UI, and again on shutdown. Same
  # reason the qBittorrent preStart further down rewrites its values every time.
  # ---------------------------------------------------------------------------
  arrAuthPreStart = service: ''
    ${pkgs.python3}/bin/python3 - << 'PYEOF'
import os, re

path = "/var/lib/${service}/config/config.xml"

# A fresh install has no config.xml until the app has run once. Leave it alone
# rather than writing a half-formed one; the next start picks it up.
if not os.path.exists(path):
    print("config.xml not present yet - leaving auth settings to the app")
    raise SystemExit(0)

with open(path) as f:
    content = f.read()


def set_element(text, name, value):
    pat = re.compile("<" + name + ">.*?</" + name + ">", re.DOTALL)
    repl = "<" + name + ">" + value + "</" + name + ">"
    if pat.search(text):
        return pat.sub(lambda m: repl, text, count=1)
    return text.replace("</Config>", "  " + repl + "\n</Config>", 1)


new = set_element(content, "AuthenticationRequired", "DisabledForLocalAddresses")
new = set_element(new, "TrustedNetworks", "10.0.1.9,10.88.0.1")

if new == content:
    print("auth settings already applied")
    raise SystemExit(0)

# The container runs as PUID/PGID 1000 and rewrites this file itself, so the
# replacement has to keep the original owner and mode. A root-owned config.xml
# would leave the app silently unable to save any setting.
st = os.stat(path)
tmp = path + ".auth-tmp"
with open(tmp, "w") as f:
    f.write(new)
os.chown(tmp, st.st_uid, st.st_gid)
os.chmod(tmp, st.st_mode & 0o7777)
os.replace(tmp, path)
print("set AuthenticationRequired=DisabledForLocalAddresses, TrustedNetworks=10.0.1.9,10.88.0.1")
PYEOF
  '';
in

{
  virtualisation.oci-containers.containers = {

    gluetun = {
      image = "ghcr.io/qdm12/gluetun:latest@sha256:663048f4e4d141ed513c218893966a73e63dcce6ea679f6bd633db28e05faa2f";
      autoStart = true;
      volumes = [
        "/var/lib/gluetun:/gluetun"
        "/var/lib/gluetun/tmp:/tmp/gluetun"
      ];

      environment = {
        VPN_SERVICE_PROVIDER = "protonvpn";
        VPN_TYPE = "wireguard";
        # No SERVER_COUNTRIES filter — allow any server that supports port forwarding
        VPN_PORT_FORWARDING = "on";
        PORT_FORWARD_ONLY = "on";
        WIREGUARD_IMPLEMENTATION = "userspace";
        BLOCK_MALICIOUS = "off";
        WIREGUARD_MTU = "1280";

        # Allow egress to orthanc ONLY, so radarr/sonarr can push library
        # updates to Jellyfin (10.0.1.10:8096) — see modules/jellyfin-notify.nix.
        #
        # Without this the netns has no LAN access at all: policy rule 101 sends
        # everything without the WireGuard fwmark into tun0, and the iptables
        # OUTPUT policy is DROP with eth0 permitted only for the podman bridge
        # and WireGuard UDP to the VPN endpoint. Verified before the change:
        # 10.0.1.10 and 10.0.1.1 both blackholed (rc=124), 1.1.1.1 reachable,
        # container egress IP 146.70.98.171 vs host 73.231.204.140.
        #
        # This does NOT weaken the kill switch. gluetun matches the exception on
        # DESTINATION address, so an internet-bound packet still fails to match,
        # still routes to tun0, and still hits OUTPUT DROP on eth0. A /32 rather
        # than 10.0.1.0/24 keeps blocky (10.0.1.8/.9) and the UDM Pro
        # unreachable from the netns, closing the one realistic bypass vector —
        # a container resolver pointed at LAN DNS leaking queries out the home
        # IP instead of the tunnel.
        FIREWALL_OUTBOUND_SUBNETS = "10.0.1.10/32";
      };

      extraOptions = [
        "--privileged"
        "--device=/dev/net/tun:/dev/net/tun"
        "--env-file=/run/secrets/vpn_env"
      ];

      ports = [
        "8000:8000"   # gluetun control server
        "8888:8888"   # gluetun HTTP proxy
        "8388:8388"   # gluetun Shadowsocks
        "9091:9091"   # qBittorrent web UI (same port as Transmission was — no Caddy change needed)
        "7878:7878"   # Radarr
        "8989:8989"   # Sonarr
        "9696:9696"   # Prowlarr
        "8686:8686"   # Lidarr
        "8080:8080"   # SABnzbd
      ];
    };

    # NOTE: Use the libtorrentv1 tag, not latest.
    #
    # With Connection\Interface unset (binding to 0.0.0.0), gluetun's policy
    # routing (rule 101: no-fwmark traffic → table 51820 → tun0) routes all
    # qBittorrent traffic through the VPN. The v1 tag is kept as a conservative
    # choice; v2 may also work but has not been tested in this configuration.
    #
    # VERSIONED TAG, NOT THE FLOATING `libtorrentv1`. Redacted only accepts
    # announces from whitelisted client versions and is often days or weeks
    # behind a qBittorrent release. On the floating tag a new qBittorrent
    # version arrived as an anonymous "update digest" PR, indistinguishable
    # from the routine linuxserver rebuilds, and automerged: #1018 shipped
    # 5.3.1 on 2026-11-24 before Redacted had whitelisted it (#1030 rolled
    # back). The tag reads libtorrentv1-<qBittorrent>_v<libtorrent>-ls<build>,
    # and updates move in two lanes:
    #
    #   ls<build> only      Renovate, automerged. renovate.json captures the
    #                       qBittorrent version as the versioning's
    #                       `compatibility`, so Renovate never proposes a
    #                       different one.
    #   qBittorrent version .github/workflows/qbittorrent-version-watch.yml
    #                       opens a PR labelled `needs-redacted-whitelist`,
    #                       never armed. Merge it only after finding the new
    #                       version on Redacted's client whitelist.
    #                       pr-automerge-watch pushes a reminder while it waits.
    #
    # The `_v1.2.` is part of both matchers on purpose: the registry also holds
    # a mis-published libtorrentv1-5.3.0_v2.0.15-ls139.
    #
    # If a rejection gets through anyway, qbittorrent-seed-policy reports every
    # private torrent whose tracker refuses the client, and grafana.nix alerts
    # on it (QbittorrentClientRejected).
    qbittorrent = {
      image = "lscr.io/linuxserver/qbittorrent:libtorrentv1-5.3.0_v1.2.20-ls144@sha256:3f4e61ffef408311bbe26ccda03e6e691ec218633cdf8a458bd277ae154c0bac";
      autoStart = true;
      dependsOn = [ "gluetun" ];
      extraOptions = [ "--network=container:gluetun" ];
      environment = {
        PUID = "1000";
        PGID = "1000";
        TZ = "America/Los_Angeles";
        WEBUI_PORT = "9091";
      };
      volumes = [
        "/var/lib/qbittorrent/config:/config"
        "/var/lib/media:/media"
      ];
    };

    radarr = {
      image = "lscr.io/linuxserver/radarr:latest@sha256:19c62708aa10459ab1a71261e0b3d4827f619a08a6b0d9b10deea854b587f25a";
      autoStart = true;
      dependsOn = [ "gluetun" ];
      extraOptions = [ "--network=container:gluetun" ];
      environment = {
        PUID = "1000";
        PGID = "1000";
        TZ = "America/Los_Angeles";
      };
      volumes = [
        "/var/lib/radarr/config:/config"
        "/var/lib/media:/media"
      ];
    };

    sonarr = {
      image = "lscr.io/linuxserver/sonarr:latest@sha256:ef73b1d80bb71ca20de19b95079b714cab67b685ecf9e6b442cabdbb1da9fbd7";
      autoStart = true;
      dependsOn = [ "gluetun" ];
      extraOptions = [ "--network=container:gluetun" ];
      environment = {
        PUID = "1000";
        PGID = "1000";
        TZ = "America/Los_Angeles";
      };
      volumes = [
        "/var/lib/sonarr/config:/config"
        "/var/lib/media:/media"
      ];
    };

    prowlarr = {
      image = "lscr.io/linuxserver/prowlarr:latest@sha256:1e7ebf860496bf38d1fd2886a8589ec13b833f56f41e5a02f2ced826292673ae";
      autoStart = true;
      dependsOn = [ "gluetun" ];
      extraOptions = [ "--network=container:gluetun" ];
      environment = {
        PUID = "1000";
        PGID = "1000";
        TZ = "America/Los_Angeles";
      };
      volumes = [
        "/var/lib/prowlarr/config:/config"
      ];
    };

    # Cloudflare challenge solver for Prowlarr (today: 1337x only; EZTV was
    # dropped upstream as malware and deleted 2027-01-02).
    #
    # MUST live in gluetun's netns, which is why it is a container and not the
    # native services.flaresolverr. FlareSolverr fetches the tracker page itself
    # in a headless Chromium. Running it on the host would (a) solve the
    # challenge from the home WAN IP, so Prowlarr's follow-up requests — which
    # leave through the VPN — would present a cf_clearance cookie bound to a
    # different IP and be challenged again, and (b) show the tracker the home
    # IP, which no check in vpn-killswitch.nix would see because the traffic
    # never originates in the netns it watches.
    #
    # Deliberately NOT published on gluetun's `ports`: Prowlarr reaches it at
    # http://localhost:8191 inside the shared netns, and FlareSolverr has no
    # authentication — anything that can reach 8191 gets a VPN-egressing
    # browser.
    #
    # No memory limit. Until 2026-10-21 one would have been inert: the Pi
    # firmware disabled the memory cgroup controller (see `cgroup_enable=memory`
    # in flake.nix's piModules). It works after a reboot onto that cmdline, but
    # none is needed: v3 starts a browser per request and closes it afterwards,
    # so idle cost is the Python process only.
    #
    # Prowlarr side is UI state (its DB), set once: Settings → Indexers →
    # Indexer Proxies → FlareSolverr, Host http://localhost:8191/, tag
    # `flaresolverr`; then add that tag to each Cloudflare-fronted indexer.
    # Prowlarr only routes TAGGED indexers through the proxy.
    flaresolverr = {
      image = "ghcr.io/flaresolverr/flaresolverr:latest@sha256:c80ae007ce2ccdcd217a12426e4f039ef763ff90738c808d38810c3e59323767";
      autoStart = true;
      dependsOn = [ "gluetun" ];
      extraOptions = [ "--network=container:gluetun" ];
      environment = {
        TZ = "America/Los_Angeles";
        LOG_LEVEL = "info";
      };
    };

    lidarr = {
      image = "lscr.io/linuxserver/lidarr:latest@sha256:bf97a09d257a9b6545ffd6dc1d14ac9c1d87ad8a59e7ff18cc008ef20de9038a";
      autoStart = true;
      dependsOn = [ "gluetun" ];
      extraOptions = [ "--network=container:gluetun" ];
      environment = {
        PUID = "1000";
        PGID = "1000";
        TZ = "America/Los_Angeles";
      };
      volumes = [
        "/var/lib/lidarr/config:/config"
        "/var/lib/media:/media"
      ];
    };

    sabnzbd = {
      image = "lscr.io/linuxserver/sabnzbd:latest@sha256:dfadf85afbfbc13e93454e6f281cfdfc0ede61f91430274c095d35905862466b";
      autoStart = true;
      dependsOn = [ "gluetun" ];
      extraOptions = [ "--network=container:gluetun" ];
      environment = {
        PUID = "1000";
        PGID = "1000";
        TZ = "America/Los_Angeles";
      };
      volumes = [
        "/var/lib/sabnzbd/config:/config"
        "/var/lib/media:/media"
      ];
    };

  };

  # Drop the login prompt for local clients on each Servarr app. See the
  # arrAuthPreStart comment at the top of this file — especially the paragraph
  # on why TrustedNetworks stays empty — before changing any of this.
  systemd.services.podman-radarr.preStart   = arrAuthPreStart "radarr";
  systemd.services.podman-sonarr.preStart   = arrAuthPreStart "sonarr";
  systemd.services.podman-prowlarr.preStart = arrAuthPreStart "prowlarr";
  systemd.services.podman-lidarr.preStart   = arrAuthPreStart "lidarr";

  # Seed qBittorrent.conf before the container starts, then wait for gluetun's
  # VPN tunnel to be established.
  #
  # WHY Session\Interface IS SET TO THE IP, NOT THE NAME:
  # Three approaches were tried:
  #   1. Interface=tun0 (name): libtorrent fails to bind to TUN devices by name
  #      → zero UDP sockets, no DHT.
  #   2. Interface="" (any): libtorrent enumerates physical interfaces only,
  #      creating sockets on eth0 (10.88.0.12). gluetun's policy rule 100 routes
  #      traffic from 10.88.0.12 → table 200 → eth0, which iptables then DROPs
  #      for external destinations. DHT still 0 nodes.
  #   3. Interface=10.2.0.2 (tun0's IP, resolved dynamically in preStart): libtorrent
  #      binds directly to the IP — this works. Traffic from 10.2.0.2 hits policy
  #      rule 101 (non-fwmark → table 51820 → default dev tun0), routing correctly
  #      through the VPN. DHT bootstraps successfully.
  # The IP is resolved each restart via `podman exec gluetun ip addr show tun0`,
  # with fallback to parsing WIREGUARD_ADDRESSES from the vpn_env sops secret.
  #
  # WHY THE STARTUP WAIT MATTERS:
  # Waiting for the forwarded_port file ensures the WireGuard tunnel is active
  # and port forwarding is established before qBittorrent initializes libtorrent.
  # Without this, qBittorrent would start with no active VPN, and gluetun's
  # kill switch would block all peer traffic until the tunnel came up.
  systemd.services.podman-qbittorrent = {
    # Expose QBT_USERNAME / QBT_PASSWORD to preStart so we can generate the
    # PBKDF2 hash and write it into qBittorrent.conf before the container
    # starts — preventing the linuxserver init from overwriting with an
    # unknown hardcoded default.
    serviceConfig.EnvironmentFile = config.sops.secrets.qbt_credentials.path;

    preStart = ''
      ${pkgs.python3}/bin/python3 - << 'PYEOF'
import hashlib, secrets, base64, os, re, sys, subprocess

conf_dir = "/var/lib/qbittorrent/config/qBittorrent"
conf_path = conf_dir + "/qBittorrent.conf"
os.makedirs(conf_dir, exist_ok=True)

username = os.environ.get("QBT_USERNAME", "admin")
password = os.environ.get("QBT_PASSWORD", "")
if not password:
    print("QBT_PASSWORD not set in qbt_credentials secret", file=sys.stderr)
    sys.exit(1)

# Generate PBKDF2-SHA512 hash in qBittorrent's @ByteArray format.
# Writing this before the container starts prevents the linuxserver init
# script from regenerating an unknown default password.
salt = secrets.token_bytes(16)
key = hashlib.pbkdf2_hmac("sha512", password.encode("utf-8"), salt, 100000, dklen=64)
pw_hash = "@ByteArray(" + base64.b64encode(salt).decode() + ":" + base64.b64encode(key).decode() + ")"

pw_line   = 'WebUI\\Password_PBKDF2="' + pw_hash + '"'
user_line = "WebUI\\Username=" + username
auth_line = "WebUI\\LocalHostAuth=false"

# No login prompt for local clients.
#
# qBittorrent matches the PEER address against this list, and the peer is
# always one of two things: Caddy on rivendell (10.0.1.9) for anything arriving
# via dl.theshire.io, or the podman bridge gateway for a connection made from
# pirateship itself — the WebUI lives in gluetun's netns, so a host-side
# connection is SNAT'd to 10.88.0.1. 127.0.0.1/32 is belt-and-braces alongside
# LocalHostAuth=false above.
#
# Deliberately NOT 100.64.0.0/10: a tailnet client reaches this through Caddy
# like every other client, so the tailnet never needs to be trusted here.
# qBittorrent's reverse-proxy support stays OFF, so a client-supplied
# X-Forwarded-For is never consulted and none of this can be spoofed.
webui_subnets = "10.0.1.0/24, 10.88.0.0/16, 127.0.0.1/32"
subnet_lines = [
    "WebUI\\AuthSubnetWhitelistEnabled=true",
    "WebUI\\AuthSubnetWhitelist=" + webui_subnets,
]


def ensure_pref(content, line):
    """Set a [Preferences] key, replacing any existing value for it."""
    key = line.split("=", 1)[0]
    pat = re.compile("^" + re.escape(key) + "=.*$", re.MULTILINE)
    if pat.search(content):
        return pat.sub(lambda m: line, content, count=1)
    return content.replace("[Preferences]\n", "[Preferences]\n" + line + "\n", 1)

# Resolve tun0's IP address for libtorrent binding.
#
# We cannot use Interface=tun0 (by name): libtorrent fails to bind to TUN
# devices by name, leaving qBittorrent with zero UDP sockets and no DHT.
# We cannot use Interface="" (any): libtorrent enumerates physical interfaces
# only, creating sockets on eth0 (10.88.0.12) which gluetun's iptables drops
# (rule 100: from 10.88.0.12 → table 200 → eth0 → DROP for external traffic).
# Binding to tun0's IP directly (10.2.0.2) works: libtorrent creates sockets
# on that IP, and gluetun's policy routing (rule 101: non-fwmark → table 51820
# → default dev tun0) correctly routes all outbound traffic through the VPN.
tun0_ip = None

# Method 1: ask the running gluetun container (most reliable)
try:
    r = subprocess.run(
        ["podman", "exec", "gluetun", "ip", "-4", "addr", "show", "dev", "tun0"],
        capture_output=True, text=True, timeout=10
    )
    m = re.search(r"inet (\d+\.\d+\.\d+\.\d+)", r.stdout)
    if m:
        tun0_ip = m.group(1)
except Exception as e:
    print(f"Warning: podman exec gluetun failed: {e}", file=sys.stderr)

# Method 2: parse WIREGUARD_ADDRESSES from vpn_env sops secret
if not tun0_ip:
    try:
        with open("/run/secrets/vpn_env") as f:
            for line in f:
                m = re.match(r"WIREGUARD_ADDRESSES=(\d+\.\d+\.\d+\.\d+)", line.strip())
                if m:
                    tun0_ip = m.group(1)
                    break
    except Exception:
        pass

if tun0_ip:
    print(f"tun0 IP for qBittorrent binding: {tun0_ip}")
    iface_line = "Session\\Interface=" + tun0_ip + "\n"
else:
    print("Warning: could not determine tun0 IP; qBittorrent will bind to all interfaces", file=sys.stderr)
    iface_line = ""

def ensure_bittorrent_iface(content, iface_line):
    """Insert Session\\Interface into [BitTorrent] section, or append section."""
    if not iface_line:
        return content
    if "[BitTorrent]\n" in content:
        return content.replace("[BitTorrent]\n", "[BitTorrent]\n" + iface_line, 1)
    return content + "\n[BitTorrent]\n" + iface_line

if not os.path.exists(conf_path):
    with open(conf_path, "w") as f:
        f.write("[Preferences]\n")
        f.write(auth_line + "\n")
        f.write(user_line + "\n")
        f.write(pw_line + "\n")
        for line in subnet_lines:
            f.write(line + "\n")
        if iface_line:
            f.write("\n[BitTorrent]\n")
            f.write(iface_line)
    print("Seeded fresh qBittorrent.conf")
else:
    with open(conf_path, "r") as f:
        content = f.read()

    # Always clear IP ban — bans survive restarts and create a painful loop
    content = re.sub(r"^WebUI\\BanList=.*\n?", "", content, flags=re.MULTILINE)

    # Strip all interface settings (qBittorrent 4.x [Preferences] and 5.x
    # [BitTorrent] locations), then re-add Session\Interface with the IP.
    content = re.sub(r"^Connection\\Interface.*\n?", "", content, flags=re.MULTILINE)
    content = re.sub(r"^Connection\\InterfaceName.*\n?", "", content, flags=re.MULTILINE)
    content = re.sub(r"^Connection\\InterfaceAddress.*\n?", "", content, flags=re.MULTILINE)
    content = re.sub(r"^Session\\Interface=.*\n?", "", content, flags=re.MULTILINE)
    content = re.sub(r"^Session\\InterfaceName=.*\n?", "", content, flags=re.MULTILINE)
    content = ensure_bittorrent_iface(content, iface_line)

    # Always sync password from sops secret (re.sub replacement needs \\\\ for one \)
    pw_repl = 'WebUI\\\\Password_PBKDF2="' + pw_hash + '"'
    if re.search(r"^WebUI\\Password_PBKDF2=", content, re.MULTILINE):
        content = re.sub(r"^WebUI\\Password_PBKDF2=.*", pw_repl, content, flags=re.MULTILINE)
    else:
        content = content.replace("[Preferences]\n", "[Preferences]\n" + pw_line + "\n", 1)

    # Always sync username from sops secret
    user_repl = "WebUI\\\\Username=" + username
    if re.search(r"^WebUI\\Username=", content, re.MULTILINE):
        content = re.sub(r"^WebUI\\Username=.*", user_repl, content, flags=re.MULTILINE)
    else:
        content = content.replace("[Preferences]\n", "[Preferences]\n" + user_line + "\n", 1)

    # Ensure localhost auth bypass (prevents arr apps from triggering bans)
    if not re.search(r"^WebUI\\LocalHostAuth=", content, re.MULTILINE):
        content = content.replace("[Preferences]\n", "[Preferences]\n" + auth_line + "\n", 1)

    # Always re-assert the WebUI auth whitelist. qBittorrent 5.x rewrites its
    # preferences on a graceful shutdown, so a value set here can be replaced
    # by whatever the running instance held — the same reason the password and
    # interface are re-written above rather than seeded once.
    for line in subnet_lines:
        content = ensure_pref(content, line)

    with open(conf_path, "w") as f:
        f.write(content)
    print("Updated qBittorrent.conf")
PYEOF

      echo "Waiting for gluetun VPN to establish (up to 90s)..."
      for i in $(seq 1 30); do
        if [ -s "/var/lib/gluetun/tmp/forwarded_port" ]; then
          PORT=$(cat /var/lib/gluetun/tmp/forwarded_port | tr -d '[:space:]')
          echo "gluetun VPN established, forwarded port: $PORT"
          break
        fi
        sleep 3
      done
    '';
  };

  # Sync the gluetun-forwarded port into qBittorrent immediately when it changes.
  #
  # Uses inotifywait to watch /var/lib/gluetun/tmp/ for writes to forwarded_port,
  # so a port change after VPN reconnect is picked up within ~1 second instead of
  # waiting for the next 5-minute polling cycle.  A 5-minute timeout on inotifywait
  # also acts as a periodic heartbeat — if qBittorrent's port was reset externally
  # (e.g. after a container restart) it will be corrected without waiting for gluetun
  # to write a new port.
  #
  # Credentials (QBT_USERNAME / QBT_PASSWORD) come from the qbt_credentials
  # sops secret — the same secret the preStart uses to generate the WebUI
  # password hash. Update the secret and redeploy to change credentials.
  systemd.services.qbittorrent-port-sync = {
    description = "Sync gluetun forwarded port to qBittorrent";
    after = [ "podman-gluetun.service" "podman-qbittorrent.service" ];
    wantedBy = [ "multi-user.target" ];

    serviceConfig = {
      Type = "simple";
      Restart = "always";
      RestartSec = "10s";
      EnvironmentFile = "/run/secrets/qbt_credentials";
    };

    script = ''
      PORT_FILE="/var/lib/gluetun/tmp/forwarded_port"
      PORT_DIR="/var/lib/gluetun/tmp"

      # Alert after this many consecutive login failures (~15 min at 5-min intervals)
      LOGIN_FAIL_THRESHOLD=3
      login_fail_count=0

      sync_port() {
        local PORT COOKIE_FILE LOGIN
        PORT=$(cat "$PORT_FILE" 2>/dev/null | tr -d '[:space:]')
        if [ -z "$PORT" ] || [ "$PORT" = "0" ]; then
          echo "Port file empty — gluetun port forwarding not yet established"
          return 0
        fi

        echo "Syncing forwarded port $PORT to qBittorrent..."
        COOKIE_FILE=$(${pkgs.coreutils}/bin/mktemp)

        LOGIN=$(${pkgs.curl}/bin/curl -sf --max-time 15 \
          -c "$COOKIE_FILE" \
          --data "username=$QBT_USERNAME&password=$QBT_PASSWORD" \
          http://localhost:9091/api/v2/auth/login 2>&1) || LOGIN="curl_error"

        # qBittorrent < 5.x: success = "Ok.", failure = "Fails."
        # qBittorrent >= 5.x: success = HTTP 204 empty body, failure = HTTP 401 (curl exits non-zero → "curl_error")
        if [ "$LOGIN" = "Fails." ] || [ "$LOGIN" = "curl_error" ]; then
          ${pkgs.coreutils}/bin/rm -f "$COOKIE_FILE"
          echo "qBittorrent login failed (response: ''${LOGIN})"
          login_fail_count=$(( login_fail_count + 1 ))
          if [ "$login_fail_count" -ge "$LOGIN_FAIL_THRESHOLD" ]; then
            echo "WARN: qBittorrent WebUI unreachable for $login_fail_count consecutive attempts — alerting"
            ${pkgs.curl}/bin/curl -sf --max-time 5 \
              -d "qBittorrent WebUI unreachable — port sync failing (''${login_fail_count} consecutive login failures)" \
              http://rivendell:2586/homelab || true
            login_fail_count=0  # reset so alert fires again after another threshold if still broken
          fi
          return 1
        fi

        login_fail_count=0  # reset on successful login

        ${pkgs.curl}/bin/curl -sf \
          -b "$COOKIE_FILE" \
          --data "json={\"listen_port\":$PORT}" \
          http://localhost:9091/api/v2/app/setPreferences \
          && echo "Updated qBittorrent listening port to $PORT" \
          || echo "Warning: setPreferences API call failed"

        ${pkgs.curl}/bin/curl -sf \
          -b "$COOKIE_FILE" \
          http://localhost:9091/api/v2/auth/logout || true

        ${pkgs.coreutils}/bin/rm -f "$COOKIE_FILE"
      }

      # Sync once at startup (covers the case where the service restarts
      # after a valid port is already in the file). Use || true because NixOS
      # service scripts run under set -e — a failure here would exit the script
      # before entering the watch loop, causing a restart storm if qBittorrent
      # isn't up yet when this service starts.
      sync_port || true

      while true; do
        # Block until forwarded_port is written (or 5-minute timeout for
        # periodic verification in case qBittorrent's port was reset externally).
        #
        # inotifywait exit codes are 0 = event, 1 = error, 2 = -t timeout.
        # BOTH details here are load-bearing and were previously wrong:
        #
        #   1. The `|| STATUS=$?` is mandatory. NixOS service scripts run under
        #      set -e, so a bare inotifywait call kills the shell the instant it
        #      returns non-zero — which the 300s timeout does on every normal
        #      cycle. `STATUS=$?` on the next line never ran.
        #   2. Timeout is 2, not 1. The old code treated `>= 2` as the error
        #      branch, i.e. it had the timeout and error cases swapped.
        #
        # Together those made the service exit 2 every ~5 minutes and rely on
        # Restart=always to resurrect it. The port still got synced (by the
        # startup sync_port on each restart) so it looked healthy, but it left
        # the unit permanently in a restart loop — which intermittently fails
        # switch-to-configuration and thus the nightly homelab-upgrade — and it
        # reset login_fail_count on every restart, so the qBittorrent-
        # unreachable ntfy alert below could never reach its threshold of 3.
        STATUS=0
        ${pkgs.inotify-tools}/bin/inotifywait -q -t 300 \
          -e close_write,create,moved_to \
          --include 'forwarded_port' \
          "$PORT_DIR" 2>/dev/null || STATUS=$?

        if [ "$STATUS" -ne 0 ] && [ "$STATUS" -ne 2 ]; then
          # inotifywait error — directory may not exist yet, back off
          echo "inotifywait error (status $STATUS), sleeping 30s before retry..."
          sleep 30
          continue
        fi

        # status 0 = file event; status 2 = 5-minute timeout — sync either way
        sleep 1  # brief debounce in case gluetun writes in multiple steps
        sync_port || echo "Port sync failed, will retry on next event or timeout"
      done
    '';
  };

  # Watchdog that auto-restarts gluetun if port forwarding stays broken.
  #
  # When gluetun's NAT-PMP renewal fails it clears forwarded_port and logs
  # "port forwarding starting" — but it can silently get stuck there for hours
  # without establishing a new port.  This service detects that condition and
  # kicks gluetun to reconnect to a fresh server.
  #
  # Thresholds:
  #   STUCK_THRESHOLD   — 15 min without a valid port → restart gluetun
  #   COOLDOWN          — 30 min minimum between auto-restarts (avoid storms)
  #
  # A ntfy notification is sent to rivendell on every auto-restart so the
  # event is visible even if it self-heals without intervention.
  systemd.services.gluetun-watchdog = {
    description = "Restart gluetun if port forwarding stays broken";
    after = [ "podman-gluetun.service" ];
    wantedBy = [ "multi-user.target" ];

    serviceConfig = {
      Type = "simple";
      Restart = "always";
      RestartSec = "10s";
    };

    script = ''
      PORT_FILE="/var/lib/gluetun/tmp/forwarded_port"
      PORT_DIR="/var/lib/gluetun/tmp"
      STUCK_THRESHOLD=900   # 15 minutes in seconds
      COOLDOWN=1800          # 30 minutes in seconds

      last_valid=$(${pkgs.coreutils}/bin/date +%s)
      last_restart=0

      check_port() {
        local PORT
        PORT=$(cat "$PORT_FILE" 2>/dev/null | tr -d '[:space:]')
        [ -n "$PORT" ] && [ "$PORT" != "0" ] && echo "$PORT"
      }

      # If we restart with a valid port already in the file, mark now as valid
      if check_port > /dev/null; then
        last_valid=$(${pkgs.coreutils}/bin/date +%s)
      fi

      while true; do
        # Wait for any write to forwarded_port (or 60s timeout for periodic check)
        ${pkgs.inotify-tools}/bin/inotifywait -q -t 60 \
          -e close_write,create,moved_to \
          --include 'forwarded_port' \
          "$PORT_DIR" 2>/dev/null || true

        sleep 1  # debounce

        now=$(${pkgs.coreutils}/bin/date +%s)

        if check_port > /dev/null; then
          # Port is valid — reset the stuck timer
          last_valid=$now
        else
          # Port file is empty — check how long it's been gone
          empty_for=$(( now - last_valid ))
          since_restart=$(( now - last_restart ))

          if [ "$empty_for" -ge "$STUCK_THRESHOLD" ] && [ "$since_restart" -ge "$COOLDOWN" ]; then
            echo "Port forwarding absent for ''${STUCK_THRESHOLD}s — auto-restarting gluetun"

            ${pkgs.curl}/bin/curl -sf --max-time 5 \
              -d "gluetun port forwarding stuck (''${empty_for}s) — auto-restarting" \
              http://rivendell:2586/homelab || true

            ${pkgs.systemd}/bin/systemctl restart podman-gluetun || true

            last_restart=$now
            last_valid=$now  # reset; let the port sync service confirm success
          else
            echo "Port forwarding absent for ''${empty_for}s (threshold: ''${STUCK_THRESHOLD}s, cooldown remaining: $(( COOLDOWN - since_restart ))s)"
          fi
        fi
      done
    '';
  };

  systemd.services.podman-gluetun = {
    postStart = ''
      sleep 5
      ${pkgs.iproute2}/bin/ip link set tun0 mtu 1280 2>/dev/null || true
      ${pkgs.ethtool}/bin/ethtool -K tun0 gso off gro off 2>/dev/null || true
    '';
  };

  systemd.tmpfiles.rules = [
    "d /var/lib/qbittorrent/config 0755 brian users -"
    "d /var/lib/radarr/config 0755 brian users -"
    "d /var/lib/sonarr/config 0755 brian users -"
    "d /var/lib/prowlarr/config 0755 brian users -"
    "d /var/lib/media/torrents 0755 brian users -"
    "d /var/lib/media/movies 0755 brian users -"
    "d /var/lib/media/tv 0755 brian users -"
    "d /var/lib/gluetun/auth 0755 brian users -"
    "d /var/lib/gluetun/tmp 0755 brian users -"
    "d /var/lib/media/torrents/complete/radarr 0755 brian users -"
    "d /var/lib/media/torrents/complete/sonarr 0755 brian users -"
    "d /var/lib/media/torrents/complete/lidarr 0755 brian users -"
    "f /var/lib/gluetun/auth/config.toml 0644 brian users -"
    "d /var/lib/lidarr/config 0755 brian users -"
    "d /var/lib/media/music 0755 brian users -"
    "d /var/lib/sabnzbd/config 0755 brian users -"
    "d /var/lib/media/usenet 0755 brian users -"
    "d /var/lib/media/usenet/incomplete 0755 brian users -"
    "d /var/lib/media/usenet/complete 0755 brian users -"
  ];

  # recyclarr — native NixOS service (was an OCI container sharing gluetun's
  # netns). It only talks to the radarr/sonarr APIs, which gluetun publishes on
  # the pirateship host loopback (ports 7878/8989), so it does not need to be
  # behind the VPN. Config is now fully declarative; API keys are injected via
  # systemd LoadCredential from sops (genJqSecretsReplacement resolves _secret).
  #
  # One multi-resolution guide profile per app, not a stack of per-resolution
  # ones. The single-resolution TRaSH profiles (e.g. "Remux + WEB 2160p") allow
  # ONLY their own tier, so a title with no 2160p release available never gets
  # grabbed at all. These profiles span both resolutions in one ordered
  # cascade, and because Radarr/Sonarr's DownloadDecisionComparer ranks by
  # quality-profile index BEFORE custom format score, that ordering is what
  # actually decides grabs — CF scores only break ties within a tier:
  #
  #   Radarr  Remux 2160p (Combined)
  #             Remux-2160p > Bluray-2160p > WEB 2160p > Remux-1080p
  #             > Bluray-1080p > WEB 1080p        (nothing below 1080p allowed)
  #   Sonarr  Remux 2160p (Alternative)
  #             Remux-2160p > WEB 2160p > Bluray-2160p > Remux-1080p
  #             > WEB 1080p > Bluray-1080p > HDTV-1080p
  #             > WEB 720p > Bluray-720p > HDTV-720p
  #
  # Sonarr is NOT on WEB-2160p (Combined) any more, which allowed WEB only. Two
  # things were wrong with that. Older shows often have no WEB release at all,
  # only Bluray or HDTV, so they were never grabbed. Worse, every disallowed
  # quality sorts BELOW the allowed ones in Sonarr's profile, so a WEB-1080p
  # counted as an UPGRADE over an existing Bluray-1080p Remux — 153 Brooklyn
  # Nine-Nine remux episodes were one RSS hit from being swapped for WEB.
  # (Combined) is no good either: it drops Bluray encodes and HDTV entirely.
  # Bluray-2160p sits below WEB 2160p because TRaSH scores no encode groups
  # for Sonarr, while a 4K WEB-DL is the untouched stream. The 720p and HDTV
  # tiers are fallbacks for shows that never had anything better.
  #
  # The cost is size: a 4K TV remux season runs to hundreds of GB, and with
  # the cutoff at Remux-2160p one that appears in RSS replaces a 4K WEB-DL.
  #
  # Both profiles ship upgradeAllowed=true with cutoff at their top tier and
  # cutoffFormatScore=10000, so a title grabbed at a lower tier stays eligible
  # to be replaced when a higher-tier release appears. That replacement only
  # fires when the release shows up in an RSS sync — there is no scheduled
  # Cutoff Unmet search, so backfilling an existing library needs a one-off
  # manual "Cutoff Unmet" search from the UI.
  #
  # min_upgrade_format_score overrides the guide's default of 1, which otherwise
  # re-downloads a file for any custom-format gain at all — a release-group tier
  # shuffle is only +100 and a streaming-service boost only +75, so old TV with
  # no 4K release churns endlessly for no visible difference. 500 is the
  # smallest gain worth the bandwidth: it is exactly the SDR -> HDR delta, and
  # sits above tier shuffles (100), service boosts (75), release-group flags
  # (15-20) and repacks (5-7), while still allowing audio upgrades (DD -> DTS-HD
  # MA is +1750) and unscored-group -> Remux Tier 01 (+1950).
  #
  # This only gates upgrades at an EQUAL quality-profile index. Radarr's and
  # Sonarr's UpgradableSpecification.IsUpgradable returns on the quality
  # comparison before reaching this check, so resolution upgrades — the whole
  # point of the combined profiles above — are never blocked by it.
  sops.secrets.recyclarr_sonarr_api_key = {};
  sops.secrets.recyclarr_radarr_api_key = {};

  # Consumed by modules/jellyfin-notify.nix to configure the library-update
  # push in radarr, sonarr and bazarr.
  sops.secrets.jellyfin_api_key = {};

  services.recyclarr = {
    enable = true;
    schedule = "daily";
    configuration = {
      sonarr.sonarr-main = {
        base_url = "http://localhost:8989";
        api_key._secret = config.sops.secrets.recyclarr_sonarr_api_key.path;
        delete_old_custom_formats = true;
        quality_definition.type = "series";
        quality_profiles = [
          { # Remux 2160p (Alternative)
            trash_id = "361717d531db5a6002e0f547ace46551";
            reset_unmatched_scores.enabled = true;
            min_upgrade_format_score = 500;
          }
        ];
      };
      radarr.radarr-main = {
        base_url = "http://localhost:7878";
        api_key._secret = config.sops.secrets.recyclarr_radarr_api_key.path;
        delete_old_custom_formats = true;
        quality_definition.type = "movie";
        quality_profiles = [
          { # Remux 2160p (Combined)
            trash_id = "d1d310673359205736b4b84acd5ea8c8";
            reset_unmatched_scores.enabled = true;
            min_upgrade_format_score = 500;
          }
        ];
      };
    };
  };

  homelab.postUpgradeCheck.services = [
    "podman-gluetun" "podman-qbittorrent" "podman-radarr"
    "podman-sonarr"  "podman-prowlarr"    "podman-lidarr"
    "podman-sabnzbd" "podman-flaresolverr" "qbittorrent-port-sync"
  ];
}
