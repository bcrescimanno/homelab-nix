{
  description = "Homelab NixOS configurations";

  inputs = {
    # nixos-unstable, not nixpkgs-unstable. nixpkgs-unstable advances more often
    # (median gap 0.5d vs 1.8d, Jun–Nov 2026) but gates only on package builds,
    # so it repeatedly landed on revs whose aarch64 builds Hydra hadn't finished:
    # torch at 4fe25e1 (#964), grafana at 619c39f (#1016) — each time rivendell
    # compiled it from source. The nixos-unstable revs of the same weeks had both
    # cached. It is also the channel Jovian asserts on (version >= 27.05 while
    # nixpkgs-unstable still said 26.11). We moved off it in March only for
    # libraop/cliairplay, long since in both channels.
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # TEMPORARY: recyclarr on the Pis only. From the 2026-12-18 nixos-unstable
    # on, the aarch64 dotnet bootstrap is broken (dotnet-stage0-sdk-10.0.115's
    # installPhase copies lib/dotnet-sdk-10.0.115-linux-arm64 out of a
    # stage0-vmr that contains no SDK, so Hydra has no aarch64 dotnet) and
    # pirateship's recyclarr wedged lock PR #1159 for a week. This is the
    # last nixos-unstable rev whose aarch64 recyclarr is on cache.nixos.org.
    # Pinned by rev, so lock maintenance never moves it. Consumed only by
    # recyclarrDotnetOverlay; delete both when the `recyclarr` entry in
    # overlayWorkarounds reports droppable.
    nixpkgs-recyclarr.url = "github:NixOS/nixpkgs/1417b54b9c5f208fb6c5a8c08f80984f29416759";
    # TEMPORARY: terra's gamescope. The nixos-unstable rev of terra's last
    # clean generation (gen 47): gamescope 3.17.0 is built whole from here,
    # because the same source built against the 2026-12-16+ lock gave type-D
    # corruption (hosts/terra-display-glitches.md, 2026-12-25).
    # Consumed only by the gamescope pin in hosts/terra.nix; delete with it.
    # Renovate must never move it (renovate.json, pinned-nixpkgs rule).
    nixpkgs-terra-display.url = "github:NixOS/nixpkgs/81dec27f63cf4eb5e1d9808fd0a79baaccedccf6";
    # Track `nixos-unstable` (not `main`): we run nixos-unstable, and this is
    # nixos-raspberrypi's branch for that channel, so the two move
    # together. The stable `main` branch lags — it froze at 2026-05-17 with an
    # unguarded `boot.loader.kernelFile = …stdenv.hostPlatform.linux-kernel.target`,
    # which broke once nixpkgs 26.11 removed that attribute. nixos-unstable carries
    # the version-guarded fix.
    nixos-raspberrypi.url = "github:nvmd/nixos-raspberrypi/nixos-unstable";
    nixos-raspberrypi.inputs.nixpkgs.follows = "nixpkgs";

    # Same flake, deliberately NOT following our nixpkgs. Making nixos-raspberrypi
    # follow ours changes the kernel's derivation hash, so the prebuilt kernel in
    # nixos-raspberrypi.cachix.org never matches and every nixpkgs bump forces a
    # multi-hour from-source kernel build on the Pi itself. Measured 2026-07-31:
    # identical version 6.18.34-unstable_20260604, upstream's hash cached (200),
    # ours uncached (404 in cachix, attic and cache.nixos.org alike).
    #
    # Taking only boot.kernelPackages from this un-followed instance makes the
    # kernel a download again while userland stays on our current nixpkgs.
    nixos-raspberrypi-cached.url = "github:nvmd/nixos-raspberrypi/nixos-unstable";
    disko.url = "github:nix-community/disko";
    disko.inputs.nixpkgs.follows = "nixpkgs";
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # home-manager: homelab-nix owns this pin; dotfiles follows it when consumed
    # here so both always run the same HM version against the same nixpkgs.
    # dotfiles continues to declare its own home-manager for standalone use.
    home-manager.url = "github:nix-community/home-manager";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";
    dotfiles.url = "github:bcrescimanno/dotfiles";
    dotfiles.inputs.nixpkgs.follows = "nixpkgs";
    dotfiles.inputs.home-manager.follows = "home-manager";
    deploy-rs = {
      url = "github:serokell/deploy-rs";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Steam Deck Gaming Mode on NixOS, for terra. Follows our nixpkgs: Jovian
    # validates against nixos-unstable, and asserts nixpkgs is new enough.
    jovian.url = "github:Jovian-Experiments/Jovian-NixOS/development";
    jovian.inputs.nixpkgs.follows = "nixpkgs";
  };

  nixConfig = {
    extra-substituters = [
      "https://nixos-raspberrypi.cachix.org"
      "https://cache.theshire.io/nixpkgs"
    ];
    extra-trusted-public-keys = [
      "nixos-raspberrypi.cachix.org-1:4iMO9LXa8BqhU+Rpg6LQKiGa2lsNh/j2oiYLNOQ5sPI="
      "nixpkgs:4zoHH4lPBJuJfPmH0/FjKl5yIYfG0yCZc39m492t+jM="
    ];
  };

  outputs = { self, nixpkgs, nixos-raspberrypi, disko, sops-nix, home-manager, deploy-rs, ... }@inputs:
    let
      # Systems we can build the standalone packages below for. aarch64 is what
      # actually runs them; x86_64 exists so the pin-refresh tooling and a local
      # `nix build` work without a Pi.
      pkgSystems = [ "x86_64-linux" "aarch64-linux" ];
      forAllSystems = f:
        nixpkgs.lib.genAttrs pkgSystems (system: f nixpkgs.legacyPackages.${system});

      # Not secret — appears in R2 endpoint URLs. Set this to your Cloudflare account ID.
      r2AccountId = "e10a637fb9ef49068ff75e106b7a7c19";
      brianSshKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBEjcQUPpiMkeQJFlkrERftafbT/CpjaeRzbHUv/0P2W";

      # glances test failures in the Nix sandbox:
      # - test_phys_core_returns_int: psutil.cpu_count(logical=False) returns None on aarch64 (no CPU topology)
      # - test_api.py, test_memoryleak.py: psutil.net_if_stats() → ioctl(SIOCETHTOOL) fails in sandbox
      # - test_restful / test_xmlrpc / test_browser_restful: require a running server/network
      # - test_core.py: test_000_update fails in sandbox (no real system stats available)
      glancesOverlay = final: prev: {
        glances = prev.glances.overrideAttrs (oldAttrs: {
          pytestFlags = (oldAttrs.pytestFlags or [ ]) ++ [
            "--deselect=tests/test_plugin_load.py::TestLoadHelperFunctions::test_phys_core_returns_int"
            "--ignore=tests/test_api.py"
            "--ignore=tests/test_browser_restful.py"
            "--ignore=tests/test_core.py"
            "--ignore=tests/test_memoryleak.py"
            "--ignore=tests/test_restful.py"
            "--ignore=tests/test_xmlrpc.py"
          ];
        });
      };

      # music-assistant's test suite is skipped entirely on the Pis. It is never
      # substituted here: the overlays above change its closure hash, so every
      # lock bump reruns it on rivendell (12,700 tests, ~10 min, ~4 GB). Once
      # the memory controller was live (2026-10-21) it hit nix-daemon's 4G cap
      # and OOM-killed an xdist worker, and running it pinned the cap long
      # enough to fire MemoryPressure on rivendell. It also hid two
      # deterministic Pi-only failures: AirPlay pipe-stall tests that assume
      # 64 KiB pipes, where the Pi 5's 16K pages give 256 KiB. Hydra's x86_64
      # and aarch64 builds still run the suite upstream.
      # overrideAttrs, NOT overridePythonAttrs: the latter drops `.override`,
      # which the upstream module (finalPackage) and ours (PYTHONPATH) call.
      # With overrideAttrs, buildPythonPackage's doCheck is already lowered to
      # doInstallCheck, so that is the attribute to set.
      musicAssistantOverlay = final: prev: {
        music-assistant = prev.music-assistant.overrideAttrs { doInstallCheck = false; };
      };

      # torch + torchaudio are stripped from music-assistant on the Pis. They
      # are in MA's core pyproject dependencies, but only two providers import
      # them: smart_fades (beat-aligned crossfades) and sonic_analysis. Neither
      # is configured on rivendell. smart_fades is in MA's DEFAULT_PROVIDERS
      # but was never set up there: no settings.json entry and never loaded
      # (checked 2026-11-11; Loudness Analysis is the only audio_analysis
      # provider that loads). Nothing on any Pi imports torch.
      #
      # Carrying it anyway is a standing risk to rivendell. Hydra's aarch64
      # torch build is easily cancelled by a newer eval (buildstatus 4), and
      # then every lock PR makes rivendell compile PyTorch in build.slice for
      # hours. Lock PR #964 sat a week like that: nixpkgs-unstable was stuck
      # at 4fe25e1 behind the staging-next world rebuild (nixpkgs #580394, the
      # 26.11 ZHF window), and aarch64 torch never started on Hydra. Without
      # torch, a lock PR depends only on how fast Hydra serves ordinary
      # packages, not on whether its slowest aarch64 job finished.
      #
      # Mechanics: filtering propagatedBuildInputs removes them from the
      # closure (the module's PYTHONPATH is provider deps + MA's own
      # site-packages, so nothing re-adds them). pythonRemoveDeps strips them
      # from the wheel metadata so the runtime-deps check does not fail.
      # Upstream relaxes torch, so it also comes out of pythonRelaxDeps.
      # overrideAttrs, not overridePythonAttrs, for the same `.override`
      # reason as the overlay above.
      #
      # Reverting is deleting this overlay, and is wanted if smart_fades or
      # sonic_analysis is ever enabled: their imports fail without torch, and
      # MA shows the provider as "Reconfigure". This also retired the
      # torchaudio overlay (tests skipped because Hydra had no aarch64 cache
      # since GCC 16 and its pytest OOMed rivendell): with torch gone, no Pi
      # closure contains torchaudio, so that overlay changed nothing and its
      # weekly probe would have reported "still needed" for a package we no
      # longer ship. Re-add it alongside any revert of this one.
      #
      # Unlike every other overlay here, this is a CHOICE, not a workaround
      # for a bug, so "builds unpatched" cannot say it is droppable. Its
      # overlayWorkarounds entry uses probe = "eval" instead: it flags the day
      # unpatched nixpkgs MA stops pulling torch in at all (upstream moving it
      # into the providers' own requirements), when this is dead weight.
      maNoTorchOverlay = final: prev: {
        music-assistant = prev.music-assistant.overrideAttrs (old:
          let
            torchy = [ "torch" "torchaudio" ];
            isTorchy = d: builtins.elem (d.pname or "") torchy;
          in {
            propagatedBuildInputs = builtins.filter (d: !isTorchy d) old.propagatedBuildInputs;
            pythonRelaxDeps = builtins.filter (n: !builtins.elem n torchy) (old.pythonRelaxDeps or [ ]);
            pythonRemoveDeps = (old.pythonRemoveDeps or [ ]) ++ torchy;
          });
      };

      # pylitterbot (Home Assistant's `litterrobot` integration) is stripped of
      # fastmcp. nixpkgs lists fastmcp as a core dependency, but upstream's
      # pyproject has it only under the optional `mcp` extra
      # (`mcp[cli]>=1.0.0,<2`); the library itself never imports it. Since
      # nixpkgs moved mcp to 2.x, fastmcp-slim is meta.broken
      # (`versionAtLeast mcp.version "2"`), so the bogus edge made rivendell's
      # whole system fail to EVALUATE and wedged lock PR #989.
      #
      # pythonPackagesExtensions, not a python3Packages override: Home
      # Assistant builds its own python set via packageOverrides, which a
      # top-level python3Packages overlay never reaches. Nothing calls
      # `.override` on pylitterbot, so overridePythonAttrs is safe here. The
      # tests/test_mcp_*.py files exercise that optional MCP server and are
      # skipped with it.
      # Droppable when nixpkgs stops listing fastmcp, or un-breaks fastmcp-slim
      # (see its overlayWorkarounds entry).
      pylitterbotNoFastmcpOverlay = final: prev: {
        pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
          (pyFinal: pyPrev: {
            pylitterbot = pyPrev.pylitterbot.overridePythonAttrs (old: {
              dependencies = builtins.filter
                (d: (d.pname or "") != "fastmcp")
                (old.dependencies or [ ]);
              # Its MCP-server tests import `mcp`, which is now absent.
              disabledTestPaths = (old.disabledTestPaths or [ ]) ++ [ "tests/test_mcp_*.py" ];
            });
          })
        ];
      };

      # aiohomeconnect (Home Assistant's `home_connect` integration) is held at
      # the version HA 2026.11 pins. nixpkgs bumped the library to 0.41.0 (its
      # PR #583502) while HA stayed on 2026.11.x, which wants ==0.39.1. 0.41.0's
      # event stream yields None once connected; HA 2026.11's listener reads
      # `.ha_id` off it, the task dies with an AttributeError at startup, and no
      # Home Connect push update arrives until the next restart, where it dies
      # again. Entities still load and look healthy, so it failed silently from
      # 2026-11-11 to 2026-11-30, taking the pizza preheat ping with it.
      #
      # HA 2026.12 handles the None and wants aiohomeconnect 0.43, so holding
      # the old version there would break it the other way round. Hence the
      # version guard: the overlay switches ITSELF off at 2026.12 and the lock
      # bump that brings it needs no change here. Delete it once it is off.
      homeConnectPinOverlay = final: prev: {
        pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
          (pyFinal: pyPrev: {
            aiohomeconnect =
              if prev.lib.versionOlder prev.home-assistant.version "2026.12"
              then pyPrev.aiohomeconnect.overridePythonAttrs (old: {
                version = "0.39.1";
                src = final.fetchFromGitHub {
                  owner = "MartinHjelmare";
                  repo = "aiohomeconnect";
                  tag = "v0.39.1";
                  hash = "sha256-RvbCWZX51K5+5HNPjcQBGiq7Lwo3ng3+UFOECATjIK4=";
                };
              })
              else pyPrev.aiohomeconnect;
          })
        ];
      };

      # aiopyarr (HA's lidarr/radarr/sonarr integrations) is built without its
      # tests. Its test-only dep aresponses pulls in pytest-asyncio_0 (0.26),
      # whose plugin reads FixtureManager._arg2fixturedefs, which pytest 9.2
      # removed, so every test module errors at collection. Nothing is wrong
      # with aiopyarr itself; it broke lock PR #1192 on every architecture.
      # pythonPackagesExtensions so it reaches HA's own python set (see
      # pylitterbotNoFastmcpOverlay). Droppable when its `python3Packages.aiopyarr`
      # overlayWorkarounds entry builds clean.
      aiopyarrNoTestsOverlay = final: prev: {
        pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
          (pyFinal: pyPrev: {
            aiopyarr = pyPrev.aiopyarr.overridePythonAttrs { doCheck = false; };
          })
        ];
      };

      # python-roborock (HA's `roborock` integration) declares
      # pycryptodome~=3.18, and nixpkgs moved pycryptodome to 4.6.0, so the
      # runtime-deps check rejects the wheel. Only the version pin is wrong:
      # with it relaxed, roborock's own suite (2585 tests, which cover its
      # AES/padding paths) passes against 4.6.0. Tests stay on, so a real API
      # break would still fail the build. Droppable when its
      # `python3Packages.python-roborock` overlayWorkarounds entry builds clean.
      roborockPycryptodomeOverlay = final: prev: {
        pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
          (pyFinal: pyPrev: {
            python-roborock = pyPrev.python-roborock.overridePythonAttrs (old: {
              pythonRelaxDeps = (old.pythonRelaxDeps or [ ]) ++ [ "pycryptodome" ];
            });
          })
        ];
      };

      # TEMPORARY — REMOVE when the `recyclarr` overlayWorkarounds entry says
      # droppable (the weekly check-overlays run on rivendell). recyclarr is a
      # .NET app, and since the 2026-12-18 nixos-unstable the aarch64 dotnet
      # SDK fails to build from its own bootstrap (see the nixpkgs-recyclarr
      # input), so Hydra has no aarch64 recyclarr and every Pi closure that
      # contains it tries to compile dotnet on rivendell, and fails. Same
      # version (8.8.1) on both revs, so this changes nothing about recyclarr
      # except which nixpkgs built it. Not self-disabling: there is nothing to
      # compare at eval time; the cache probe is the signal. Removing it is
      # deleting this overlay, its piOverlays entry, the nixpkgs-recyclarr
      # input and the overlayWorkarounds entry.
      recyclarrDotnetOverlay = final: prev: {
        recyclarr = (import inputs.nixpkgs-recyclarr {
          system = final.stdenv.hostPlatform.system;
        }).recyclarr;
      };

      commonOverlays = [ glancesOverlay ];
      piOverlays = commonOverlays ++ [ musicAssistantOverlay maNoTorchOverlay pylitterbotNoFastmcpOverlay homeConnectPinOverlay aiopyarrNoTestsOverlay roborockPycryptodomeOverlay recyclarrDotnetOverlay ];

      # Every overlay above is a workaround for an upstream bug, and every one
      # of their comments ends with some form of "remove once nixpkgs fixes it".
      # Nothing checked, so they accrued — and the dangerous direction is silent:
      # an overlay that is no longer NEEDED keeps applying forever, disabling
      # tests that would now pass. Same shape as a redundant --replace-fail patch
      # in pkgs/materialious.nix.
      #
      # This list is the machine-checkable form of that question.
      # scripts/check-overlays builds each package UNPATCHED against the current
      # lock; a clean build means the overlay can go. Adding an overlay without
      # adding it here is the mistake to avoid.
      #
      # `arch` records where the failure the overlay works around actually
      # occurs, because that determines where the probe is meaningful — the
      # entries below reproduce only on aarch64, so an x86_64 probe would
      # say nothing at all about whether they are still load-bearing.
      #
      # `flaky` records whether that failure is TIMING-DEPENDENT, and it changes
      # what a clean build is worth. For a deterministic failure — glances'
      # aarch64 psutil topology check — one clean build is proof the bug is
      # fixed. For a race, one clean build only proves the race was won that
      # time, which is the single-trial-on-an-intermittent-bug error, and acting
      # on it would reintroduce an overlay-shaped hole that fails a few builds
      # in a hundred.
      #
      # Marked entries must come back clean on every one of several forced
      # rebuilds before the probe will call them droppable.
      #
      # `probe` is what the probe does. "build" builds the package unpatched.
      # "cache" asks only whether the unpatched package can be SUBSTITUTED
      # (`--max-jobs 0`), for an overlay that works around a missing cache entry
      # rather than a broken build: building such a package unpatched would
      # compile its uncached dependencies on rivendell every week, which is
      # the stall the overlay exists to prevent (narwhals → duckdb froze
      # rivendell on 2026-10-20). "eval" builds nothing: the entry carries
      # `droppableWhen = pkgs: <bool>`, evaluated against the unpatched
      # package set, for an overlay that is a deliberate choice rather than a
      # bug workaround (the key is then a label, not a package path).
      #
      # A "build" probe also refuses to compile anything but the package
      # itself: if an unpatched dependency is not substitutable, the result is
      # inconclusive. Otherwise the music-assistant probe would compile
      # PyTorch on rivendell whenever Hydra lacks it, now that the lock PR's
      # own CI no longer builds torch and so no longer blocks such a lock.
      #
      # All three fields are mandatory on every entry: an absent field would be
      # read as a default, and a default that silently means "not flaky" is the
      # failure mode this whole module exists to avoid.
      overlayWorkarounds = {
        # Not an overlay: pkgs/wine-staging.nix, used by liquidark.
        wine-staging-11-23 = {
          arch = "any";
          flaky = false;
          probe = "eval";
          droppableWhen = pkgs: pkgs.lib.versionAtLeast pkgs.wineWow64Packages.staging.version "11.23";
          note = "nixpkgs' 11.21 can't read liquidark's CD drives; droppable (delete pkgs/wine-staging.nix) once nixpkgs has 11.23";
        };
        # Not an overlay: the override in hosts/aurynna-plasma.nix.
        whitesur-kde-sddm-plasma-6-8 = {
          arch = "any";
          flaky = false;
          probe = "eval";
          droppableWhen = pkgs: pkgs.whitesur-kde.version != "2024-11-18";
          note = "WhiteSur's SDDM theme needs VirtualKeyboardLoader, gone in Plasma 6.8 (upstream PR #132). A new whitesur-kde release only MAY carry the fix: check it has sddm/WhiteSur-6.8, then delete the override and pkgs/whitesur-kde-sddm-plasma-6.8.patch";
        };
        glances = {
          arch = "aarch64";
          flaky = false;
          probe = "build";
          note = "sandbox + network-dependent tests; psutil topology returns None on aarch64";
        };
        music-assistant = {
          arch = "aarch64";
          flaky = false;
          probe = "build";
          note = "suite never substituted on Pis (overlaid closure); ~4 GB / 10 min on rivendell; 16K-page pipe tests fail; tests skipped";
        };
        # Keyed by a label, not a package path: probe = "eval" builds nothing
        # and only evaluates `droppableWhen` against the UNPATCHED package set.
        music-assistant-no-torch = {
          arch = "any";
          flaky = false;
          probe = "eval";
          droppableWhen = pkgs:
            !builtins.any (d: builtins.elem (d.pname or "") [ "torch" "torchaudio" ])
              pkgs.music-assistant.propagatedBuildInputs;
          note = "torch/torchaudio stripped from MA: only smart_fades/sonic_analysis use them (neither enabled) and an uncached aarch64 torch stalled lock PR #964 for a week; droppable when upstream MA no longer depends on torch, or delete it to enable smart_fades";
        };
        # Also an eval probe: the failure is an evaluation refusal (fastmcp-slim
        # meta.broken), so there is nothing to build. Droppable once unpatched
        # pylitterbot no longer pulls fastmcp, or fastmcp-slim is not broken.
        pylitterbot-no-fastmcp = {
          arch = "any";
          flaky = false;
          probe = "eval";
          droppableWhen = pkgs:
            let py = pkgs.python3Packages; in
            !(builtins.any (d: (d.pname or "") == "fastmcp") py.pylitterbot.propagatedBuildInputs)
            || !(py.fastmcp-slim.meta.broken or false);
          note = "nixpkgs lists fastmcp as a core pylitterbot dep (upstream: optional `mcp` extra); fastmcp-slim is meta.broken with mcp >= 2, which broke rivendell eval on lock PR #989";
        };
        # Eval probe: the unpatched package builds fine, it is just the wrong
        # version for this HA. The second arm covers nixpkgs downgrading it.
        home-connect-pin = {
          arch = "any";
          flaky = false;
          probe = "eval";
          droppableWhen = pkgs:
            pkgs.lib.versionAtLeast pkgs.home-assistant.version "2026.12"
            || pkgs.lib.versionOlder pkgs.python3Packages.aiohomeconnect.version "0.41";
          note = "aiohomeconnect 0.41 yields None on connect and kills HA 2026.11's Home Connect listener; HA 2026.12 handles it (the overlay is already inert there)";
        };
        # Deterministic, and reproduces on x86_64 too: the unpatched build is
        # cheap pure Python, so a plain build probe is safe on rivendell.
        "python3Packages.aiopyarr" = {
          arch = "any";
          flaky = false;
          probe = "build";
          note = "test collection fails: aresponses' pytest-asyncio 0.26 reads FixtureManager._arg2fixturedefs, gone in pytest 9.2; tests skipped (lock PR #1192)";
        };
        # Deterministic metadata check; reproduces on x86_64.
        "python3Packages.python-roborock" = {
          arch = "any";
          flaky = false;
          probe = "build";
          note = "pins pycryptodome~=3.18; nixpkgs has 4.6.0 and the runtime-deps check fails; relaxed, its 2585 tests pass (lock PR #1192)";
        };
        # Cache probe: the overlay exists because Hydra has no aarch64 dotnet,
        # and building unpatched recyclarr on rivendell would mean compiling
        # (today: failing to compile) the .NET SDK. Droppable the week unpatched
        # recyclarr substitutes: delete recyclarrDotnetOverlay and the
        # nixpkgs-recyclarr input.
        recyclarr = {
          arch = "aarch64";
          flaky = false;
          probe = "cache";
          note = "aarch64 dotnet-stage0-sdk-10.0.115 fails (stage0-vmr ships no linux-arm64 SDK) since the 2026-12-18 nixos-unstable; recyclarr taken from pinned nixpkgs 0e38b80 (2026-12-15) on the Pis; wedged lock PR #1159";
        };
      };

      piModules = extraModules: [
        ({ lib, ... }: {
          imports = with nixos-raspberrypi.nixosModules; [
            raspberry-pi-5.base
            raspberry-pi-5.bluetooth
          ];

          # Take the kernel from the un-followed nixos-raspberrypi instance so it
          # resolves to upstream's cachix-cached build instead of being compiled
          # from source here. All three Pis are Pi 5s, so one package set covers
          # them. See the input comment above for the measured justification.
          boot.kernelPackages =
            lib.mkForce inputs.nixos-raspberrypi-cached.packages.aarch64-linux.linuxPackages_rpi5;

          # The Pi firmware puts `cgroup_disable=memory` on the kernel command
          # line from the device tree, ahead of cmdline.txt, so it shows in
          # /proc/cmdline but nowhere in this repo. Without the memory
          # controller every MemoryMax/MemoryHigh/MemorySwapMax and podman
          # `--memory` on a Pi is silently ignored. That is why rivendell's
          # nix-daemon caps never contained a build: on 2026-07-31, in the
          # torchaudio OOM, and in the 2026-10-20 duckdb freeze. The RPi
          # kernel's cgroup_enable= handler runs after the firmware's disable
          # and turns the controller back on. Takes effect at the next reboot.
          # Verify with `grep memory /sys/fs/cgroup/cgroup.controllers`.
          boot.kernelParams = [ "cgroup_enable=memory" ];
        })
        disko.nixosModules.disko
        sops-nix.nixosModules.sops
        { nixpkgs.overlays = piOverlays; }
        ./modules/base.nix
        ./modules/backup.nix
      ] ++ extraModules;

      # deploy-rs activate helpers per architecture
      activate    = deploy-rs.lib.aarch64-linux.activate.nixos;
      activateX86 = deploy-rs.lib.x86_64-linux.activate.nixos;

      # Common deploy profile settings:
      # - sshUser: SSH as brian, sudo to root for activation
      # - remoteBuild: build on the Pi itself (avoids x86_64 → aarch64 cross-compilation)
      # - magicRollback: if activation breaks SSH, automatically roll back
      # - autoRollback: roll back if the activation script exits non-zero
      piProfile = hostname: config: {
        inherit hostname;
        profiles.system = {
          sshUser      = "brian";
          user         = "root";
          remoteBuild  = true;
          magicRollback = true;
          autoRollback  = true;
          fastConnection = true;
          path         = activate config;
        };
      };
    in
    {
    nixosConfigurations = {
      pirateship = nixos-raspberrypi.lib.nixosSystem {
        modules = piModules [
          ./hosts/pirateship.nix
          ./modules/arr-stack.nix
          ./modules/bazarr.nix
          ./modules/jellyfin-notify.nix
          ./modules/lidarr-formats.nix
          ./modules/monitoring.nix
          ./modules/music-sync.nix
          ./modules/nut-secondary.nix
          ./modules/navidrome.nix
          ./modules/qbittorrent-seed-policy.nix
          ./modules/vpn-killswitch.nix
          ./modules/vpn-port-reachability.nix
        ];
        specialArgs = { inherit inputs nixos-raspberrypi r2AccountId brianSshKey; };
      };

      rivendell = nixos-raspberrypi.lib.nixosSystem {
        modules = piModules [
          ./hosts/rivendell.nix
          ./modules/dns.nix
          ./modules/homeassistant.nix
          ./modules/ha-window-notifications.nix
          ./modules/ha-dashboard.nix
          ./modules/ha-bathroom-lights.nix
          ./modules/ha-hood-light.nix
          ./modules/ha-litter-robots.nix
          ./modules/ha-hvac-openings.nix
          ./modules/ha-pizza-preheat.nix
          ./modules/ha-daily-digest.nix
          ./modules/ha-chores.nix
          ./modules/caddy.nix
          ./modules/materialious.nix
          ./modules/monitoring.nix
          ./modules/nut.nix
          ./modules/ntfy.nix
          ./modules/gatus.nix
          ./modules/flake-freshness.nix
          ./modules/pr-automerge-watch.nix
          ./modules/music-assistant.nix
          ./modules/vaultwarden.nix
          ./modules/daily-digest.nix
          # github-runners.nix is not in nixos-raspberrypi's default module set
          "${nixpkgs}/nixos/modules/services/continuous-integration/github-runners.nix"
        ];
        specialArgs = { inherit inputs nixos-raspberrypi r2AccountId brianSshKey; };
      };

      mirkwood = nixos-raspberrypi.lib.nixosSystem {
        modules = piModules [
          ./hosts/mirkwood.nix
          ./modules/dns.nix
          ./modules/homepage.nix
          ./modules/monitoring.nix
          ./modules/nut-secondary.nix
          ./modules/grafana.nix
          ./modules/deadman.nix
        ];
        specialArgs = { inherit inputs nixos-raspberrypi r2AccountId brianSshKey; };
      };
      orthanc = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          disko.nixosModules.disko
          sops-nix.nixosModules.sops
          { nixpkgs.overlays = commonOverlays; }
          ./modules/base.nix
          ./modules/backup.nix
          ./modules/monitoring.nix
          ./modules/nut-secondary.nix
          ./modules/minecraft.nix
          ./modules/jellyfin.nix
          ./modules/attic.nix
          ./modules/invidious.nix
          ./modules/deadman.nix
          ./modules/loki.nix
          ./hosts/orthanc.nix
        ];
        specialArgs = { inherit inputs r2AccountId brianSshKey; };
      };

      # The living-room games console. Not a server: no monitoring or NUT
      # modules — see hosts/terra.nix. backup.nix is here only for emulator
      # saves (modules/emulation.nix).
      terra = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          disko.nixosModules.disko
          sops-nix.nixosModules.sops
          inputs.jovian.nixosModules.default
          { nixpkgs.overlays = commonOverlays; }
          ./modules/base.nix
          ./modules/backup.nix
          ./modules/emulation.nix
          ./hosts/terra.nix
        ];
        specialArgs = { inherit inputs r2AccountId brianSshKey; };
      };

      # Brian's laptop (Zephyrus G14 2024). A desktop, like terra: base.nix for
      # users/SSH/upgrades/tailnet, no monitoring, NUT or backups — see
      # hosts/celes.nix.
      celes = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          disko.nixosModules.disko
          sops-nix.nixosModules.sops
          { nixpkgs.overlays = commonOverlays; }
          ./modules/base.nix
          ./modules/laptop-update.nix
          ./modules/desktop
          ./hosts/celes.nix
        ];
        specialArgs = { inherit inputs r2AccountId brianSshKey; };
      };

      # Brian's desktop, on trial beside Arch. See hosts/liquidark.nix.
      liquidark = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          disko.nixosModules.disko
          sops-nix.nixosModules.sops
          { nixpkgs.overlays = commonOverlays; }
          ./modules/base.nix
          ./modules/desktop
          ./modules/desktop-update.nix
          ./hosts/liquidark.nix
        ];
        specialArgs = { inherit inputs r2AccountId brianSshKey; };
      };

      # Heather's desktop. See hosts/aurynna.nix.
      aurynna = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          disko.nixosModules.disko
          sops-nix.nixosModules.sops
          { nixpkgs.overlays = commonOverlays; }
          ./modules/base.nix
          ./modules/desktop
          ./modules/desktop-update.nix
          ./hosts/aurynna.nix
        ];
        specialArgs = { inherit inputs r2AccountId brianSshKey; };
      };

      # Custom installer ISO for orthanc (x86_64).
      # Build: nix build .#nixosConfigurations.orthanc-installer.config.system.build.isoImage
      # Write:  sudo dd if=result/iso/*.iso of=/dev/sdX bs=4M status=progress oflag=sync
      orthanc-installer = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          "${nixpkgs}/nixos/modules/installer/cd-dvd/installation-cd-minimal.nix"
          ({ lib, ... }: {
            # The stock installer profile enables ZFS. Nothing in this lab uses
            # it (every host evaluates boot.zfs.enabled = false; erebor is NFS),
            # and since 26.11 it also warns that boot.zfs.forceImportRoot is
            # still on its old default. Dropping it rather than setting that
            # option also means a zfs-kernel lagging the latest kernel can
            # never block this ISO's build.
            boot.supportedFilesystems.zfs = lib.mkForce false;

            # SSH enabled with key auth so nixos-anywhere can connect remotely.
            services.openssh = {
              enable = true;
              settings = {
                PermitRootLogin = "yes";
                PasswordAuthentication = false;
              };
            };

            users.users.root.openssh.authorizedKeys.keys = [ brianSshKey ];

            # Suppress the "what are you trying to do?" nag on first boot.
            system.stateVersion = "25.11";
          })
        ];
      };
    };

    # Standalone packages. These are the two pins Renovate cannot see — a
    # fetchFromGitHub tag and a Go-module-graph FOD hash — and exposing them as
    # flake outputs is what lets scripts/refresh-pins update them without a
    # human transcribing hashes out of CI logs. Both are consumed by the NixOS
    # modules via callPackage on the same files, so there is one definition
    # each and the flake output cannot drift from what the hosts build.
    packages = forAllSystems (pkgs: {
      materialious     = pkgs.callPackage ./pkgs/materialious.nix { };
      caddy-cloudflare = pkgs.callPackage ./pkgs/caddy-cloudflare.nix { };
    });

    # Consumed by scripts/check-overlays. Kept as data next to the overlays it
    # describes so the two cannot drift; `nix flake show` will call this an
    # unknown output, same as `deploy` above, which is fine.
    inherit overlayWorkarounds;

    deploy.nodes = {
      pirateship = piProfile "pirateship.home.theshire.io" self.nixosConfigurations.pirateship;
      rivendell  = piProfile "rivendell.home.theshire.io"  self.nixosConfigurations.rivendell;
      mirkwood   = piProfile "mirkwood.home.theshire.io"   self.nixosConfigurations.mirkwood;
      orthanc = {
        hostname = "orthanc.home.theshire.io";
        profiles.system = {
          sshUser       = "brian";
          user          = "root";
          # x86_64: build locally (same arch as deploy machine), push result
          remoteBuild   = false;
          magicRollback = true;
          autoRollback  = true;
          fastConnection = true;
          path          = activateX86 self.nixosConfigurations.orthanc;
        };
      };
      # Same shape as orthanc: x86_64, so it builds here and pushes the result.
      terra = {
        hostname = "terra.home.theshire.io";
        profiles.system = {
          sshUser       = "brian";
          user          = "root";
          remoteBuild   = false;
          magicRollback = true;
          autoRollback  = true;
          fastConnection = true;
          path          = activateX86 self.nixosConfigurations.terra;
        };
      };
      # Same shape again. Single-host only in scripts/deploy: a laptop is
      # asleep or away more often than not.
      celes = {
        hostname = "celes.home.theshire.io";
        profiles.system = {
          sshUser       = "brian";
          user          = "root";
          remoteBuild   = false;
          magicRollback = true;
          autoRollback  = true;
          fastConnection = true;
          path          = activateX86 self.nixosConfigurations.celes;
        };
      };
    };

  };
}
