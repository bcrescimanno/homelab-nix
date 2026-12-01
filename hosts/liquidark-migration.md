# liquidark: moving off Hyprland

Plan for moving liquidark (desktop: RTX 5090, 5120x2160@165 over HDMI) from Arch + Hyprland + Quickshell to Plasma 6 + Konveyor, the desktop celes runs. Written 2026-11-30. Nothing here has been started.

There are two ways to do it: **A, NixOS on the unused second disk**, and **B, Plasma on the existing Arch install**. Sections 1 and 2 are the same for both.

Claims are marked where it matters: **tested** (run on liquidark or in a container on 2026-11-30), **read** (from code, logs or docs), **assumed** (nobody has checked).

## Why

The desktop feels cobbled together. Every problem added code, and it is no longer clear which of it is needed. The goal is fewer parts, not a port of the current ones.

What this will **not** fix: liquidark's GPU losses (Xid 154, five between 2026-09-20 and 11-16), page-flip timeouts (36 since driver 620 arrived on 11-13, one before that) and the marginal PCIe riser. Those are driver or hardware, and Plasma uses the same driver.

## Rules

1. **Start with no workarounds.** Nothing from `.config/bin` comes along by default.
2. **A workaround is added only when** the problem recurs, the fix is shown to work by testing with it *and* without it, and it carries a removal condition. If it can't be tested both ways, it isn't added.
3. **When audio dies, power-cycle the Scarlett first**, before restarting anything, and log the result. On 10-04 and 10-22 that is what brought sound back (on 10-04 only after a reboot too).
4. **One change at a time.** Plasma before Konveyor; no driver bump, riser work or BIOS change in the middle of a measurement.
5. **Konveyor is a requirement.** Losing scrolling tiling is a reason to stop.

## 1. Before either path

- [ ] **Back up what exists only on liquidark**: uncommitted and unpushed work in `~/code` (check every repo, including those with no remote), packaging work kept in clones of other people's repos, `~/maple-bisect`, `~/wine-bug-60527`, the custom Protons, the EAC prefix, Lutris and Firefox profiles, and the key material in `~`. There is no scheduled backup.
- [ ] **Write down a baseline** from the current setup, so the trial is compared with numbers and not impressions: resumes, Xids, flip timeouts and hard resets per week.
  ```bash
  journalctl -t kernel --since -14d -o short-iso -g 'PM: suspend exit|NVRM: Xid|Flip event timeout' | cat
  ```
  Use `-t kernel`, not `-k`: `-k` silently limits the search to the current boot.
- [ ] **Test audio without `audio-resume`.** Remove it from `after_sleep_cmd` in `hypridle.conf` and suspend normally for a week. It restarts WirePlumber on every wake, so nobody knows whether it is needed. If audio survives, delete it.
- [ ] **Fix the `#!/bin/bash` scripts** (about ten in dotfiles `.config/bin`, two in Lutris) to `#!/usr/bin/env bash`.
- [ ] **Delete celes's Arch leftovers** from dotfiles: `power-brightness`, `power-source`, `hypridle-power-watch`, `hypridle-smart`, `hypridle-battery.conf`.
- [ ] **Merge or close #1064** (Bitwarden pop-out). liquidark needs the same rule.

## 2. Settings for liquidark's screen

Both paths use the same Konveyor file. Settings that differ from celes:

| Setting | celes | liquidark |
|---|---|---|
| Scale | 200% | 100% |
| Column widths | 0.33 / 0.66 / 1.0, opens at 0.66 | opens at 0.32 (Hyprland's `column_width`); Firefox 0.66 to be decided |
| Centering | `always` | start with `never` (Hyprland only scrolls as far as needed) |
| Bitwarden / Steam / Lutris | 760x640 / 1200x750 / 1200x750 | 1000x800 / 2000x1400 / 2000x1400 |
| Ghostty | 11pt | 13pt (the shared default) |
| Color | HDR on | 10-bit, wide gamut, HDR **off** to start |

- The shipped `ultrawide` monitor profile matches this screen (2.37:1). A monitor uses only the **first** profile it matches, so liquidark's own must not lose to it: test, or set the same keys in plain `layout`.
- celes's `struts { top 1; }` is tuned to its gaps. Recheck it.
- Not ported yet: EAC's focus suppression (`fsplevel` in KWin rules is the candidate) and its progress dialog following the main window, Battle.net, Guild Wars 2, WoW, Eden, qsynth, rpi-imager, and the phantom Razer dock devices. Add each when missed.
- Accepted losses: the pacman update list, theme picker and CAVA bars in the panel; the `Super+S` scratchpad; the monocle workspace (tabbed columns are the substitute).

## 3. Which path

| | A: NixOS on the 9100 PRO | B: Arch, in place |
|---|---|---|
| Clean start | Yes. Arch is untouched on the other disk | No. 1,176 packages and years of `/etc` edits stay, including 565 files no package owns (many generated, the rest by hand) |
| Every setting has a recorded reason | By construction | Only with discipline |
| Desktop config | The same module as celes | The same Konveyor file; KDE locks and the panel need an Arch variant |
| A KWin that Konveyor can't build against | The lock PR fails CI; the old pair keeps running. **Blocks updates for every host** | With the packaging below, pacman refuses the upgrade; the old pair keeps running. Blocks updates for liquidark only |
| A KWin that builds but misbehaves | Boot the previous generation | Downgrade Plasma packages by hand (ext4, no snapshots) |
| Packaging to write | fcp-support, and a Wine override unless nixpkgs has 11.23 by then, beyond Konveyor (done, for celes). EverQuest Companion if it's played again | Konveyor only |
| Package gaps | Very small (section 4.2) | None; everything is installed |
| Effort to start | A day or two | An evening |
| Undoing it | Pick the other disk at boot | Pick Hyprland at login, until the login manager changes |
| After cutover | One more host in this repo, same workflow as celes | The machine stays the odd one out |

**Correction.** Earlier advice said a KWin update on Arch would leave liquidark without tiling until Konveyor caught up, and treated that as the main argument for NixOS. That is true of upstream's `install.sh`, and false if Konveyor is packaged with an exact KWin dependency (section 5, tested). Konveyor is no longer a reason to prefer NixOS.

**Recommendation: A.** What is left in its favor is the complaint that started this. Plasma replaces most of the desktop code on either path, but only A starts empty, so anything added has to be justified, and only A shares one definition with celes. B leaves the old workarounds in place, and each would have to be removed one by one to learn whether it mattered.

**Choose B if** the packaging cost in section 4 looks like more of the same problem, or if gaming on NixOS is a worry. B also answers "do I like this desktop on this screen?" in an evening. It is not wasted if A follows: the Konveyor file is shared.

Not recommended: a **fresh Arch install on the 9100 PRO**. It gets A's clean start, but the drift begins again on the first day.

## 4. Path A: NixOS on the second disk

### 4.1 Write the host

- [ ] Move celes's desktop config (Plasma, panel, Konveyor, KWin rules, locks) out of `hosts/celes.nix` into a shared module, with scale and sizes as options. celes must evaluate to the same system before and after (compare `toplevel`), except for what the move must change.
- [ ] `hosts/liquidark.nix`:
  - disko on `/dev/disk/by-id/nvme-Samsung_SSD_9100_PRO_2TB_S7YCNJ0Y203356N` **only**, with its own ESP. **Never `/dev/nvme0n1`**: the two disks swap numbers (the old fstab has them the other way round).
  - `/home/brian/Games` by UUID `8923dc4d-3ecc-4c30-8bf6-ab878581bb8f`, `nofail`. Do not mount Arch's `/` or share `/home`.
  - NVIDIA `latest`, open, `powerManagement.enable`. Not celes's hybrid, RTD3 or PRIME settings. `boot.kernelPackages = linuxPackages_latest`.
  - Carried over because they change what is being measured: `pcie_aspm=off`, `no_console_suspend`, `kernel.softlockup_panic=1`, zram, oomd, no s2idle fallback (`mem_sleep` is `deep`).
  - Carried over because they are features: the Home Assistant monitor sync (it hardcodes `/usr/bin/nm-online`), mpd, the SM7B source, the NFS media mount, the `sg` module, the SuperDrive udev rule (hardcodes `/usr/bin/sg_raw`), `cdrom` and `audio` groups, `programs.nix-ld`, `hardware.keyboard.qmk`.
  - **Not** carried over: the greeter audio drop-ins, `disable-suspension.conf`, `snd_hda_intel power_save=0`, every script in `.config/bin`, and the world-writable hidraw rule.
- [ ] A dotfiles machine file for NixOS without `arch.nix`, `wayland.nix` or `greeter.nix`, and without the qbt-tui activation (dropped).
- [ ] Secrets: `secrets/liquidark.yaml` with a new host key and all three recipients. The admin key is a separate key and stays in `~`.
- [ ] Decide:
  - [ ] **Passwordless sudo.** `base.nix` enables it. liquidark asks for a password today and holds the admin key.
  - [ ] **Tailscale.** `base.nix` enrolls every host under `tag:homelab`. liquidark isn't on it now.
  - [ ] **Updates.** `base.nix` upgrades nightly and *switches*. Use `modules/laptop-update.nix` (stages for the next boot), which needs a look for celes-only assumptions.
  - [ ] **CI.** Building liquidark on every PR keeps a broken Konveyor off `main`, and adds a second desktop whose failure blocks every host. celes already does this with the same Konveyor, so it may be enough.

### 4.2 Packages

Checked against nixpkgs `78cc855` (2026-11-27). A throwaway system with most of these plus Plasma, Steam and NVIDIA evaluates (**tested**); it was not built or booted.

- [ ] **Wine: staging, 11.22 or newer. Not stable 11.0** (Brian, 2026-11-30). 11.20 and 11.21 can't read the CD drives (WineHQ 60527) and 11.21 is what nixpkgs has. **Tested** with `~/wine-bug-60527/sptest.c` on both drives: 11.21 fails; 11.0, 11.19, 11.22 and 11.23 pass. A copy of the real EAC prefix updates to 11.23 and sees both drives. Not tested: EAC itself or a rip.
  - If nixpkgs #590608 (11.23; two approvals on 11-30, open because it breaks `vinegar`) has reached the lock by install day: use nixpkgs' package, no override.
  - If not: the override below. **Tested**: 11.22 gives the same store path as editing nixpkgs' `sources.nix` directly, and 11.23 builds in about 10 minutes. It steps aside once nixpkgs is as new. Add an `overlayWorkarounds` entry.
  - It is rebuilt whenever a lock bump changes Wine's build inputs, so let CI build it and liquidark pull it from attic.
  - **Don't bump it unattended.** Tracking the newest release would have taken 11.20. Run `sptest` before each move; CI has no drive.
  - Being behind is normal, not an anomaly. Measured 2026-11-30: in 2026 nixpkgs merged a release a median 8 days after it came out and skipped 8 of 21 (2024: 1–2 days, two skipped). This repo's lock was current on 8% of days since March, two or more releases behind on about half, and four weeks or more past the first missing release on 28%.

  ```nix
  # pkgs/wine-staging.nix
  { lib, fetchurl, fetchFromGitLab, wineWow64Packages }:
  let
    version = "11.23";
    hash = "sha256-s+7uiDc4Oz7vtl5blYUaJWjR3FRwLLEAIH3QCCsaIn8=";
    stagingHash = "sha256-JphzwUoaKzrVhH8Kb5hmATuEoQw0uHnGUKDJg4mK3DM=";
    base = wineWow64Packages.staging;
    bump = old: fetchurl {
      url = "https://dl.winehq.org/wine/source/${lib.versions.major version}.x/wine-${version}.tar.xz";
      inherit hash;
    } // {
      inherit version;
      inherit (old) patches gecko32 gecko64 mono updateScript;
      staging = fetchFromGitLab {
        domain = "gitlab.winehq.org";
        owner = "wine";
        repo = "wine-staging";
        rev = "v${version}";
        hash = stagingHash;
      } // { inherit version; inherit (old.staging) disabledPatchsets; };
    };
    bumped = base.override (old: {
      callPackage = fn: args:
        let r = old.callPackage fn args;
        in if builtins.isPath fn && baseNameOf fn == "sources.nix" then r // { unstable = bump r.unstable; } else r;
    });
  in
  if lib.versionAtLeast base.version version then base
  # nixpkgs moved its Wine files: without this the bump would silently not happen.
  else assert lib.assertMsg (bumped.version == version) "wine-staging override no longer applies"; bumped
  ```
  - Copy the EAC prefix, don't share it with Arch. It was last updated by 11.19 (an earlier draft wrongly said 11.22).
  - Return of Reckoning is the one Lutris game set to the `system` Wine. Give it a GE-Proton runner.
  - When testing Wine prefixes, set `WINEDLLOVERRIDES=winemenubuilder.exe=d`. Without it a throwaway prefix takes over the file associations in `~/.local/share/applications`.
- [ ] **fcp-support: required, the only new package.** liquidark is the only machine that manages the Scarlett, and `alsa-scarlett-gui` (in nixpkgs, 0.5.1, the same as Arch) has no mixer or routing controls without its daemon. Audio itself is the kernel driver's.
  - **Pin the commit Arch runs** (`8313436`, 2026-05-19). With GUI 0.5.1 that pair is known to work here, and it keeps the Scarlett's software the same on both sides of the trial. Move to 1.0 and a matching GUI afterwards; newer versions need `systemd.tmpfiles.packages` too.
  - **Tested** 2026-11-30: builds unpatched, reads the Scarlett, and NixOS generates the right unit and udev rule. Not tested: the daemon running on NixOS, or the mixer.
  - Brian must be in `audio`. `programs.alsa-scarlett-gui` doesn't exist; it's a plain package. Arch's polkit rule (start/stop without a password) is the AUR package's own addition; leave it out unless something asks. Firmware updates need the separate firmware package; not included.

  ```nix
  # pkgs/fcp-support.nix
  stdenv.mkDerivation {
    pname = "fcp-support";
    version = "0.5-unstable-2026-05-19";
    src = fetchFromGitHub {
      owner = "geoffreybennett";
      repo = "fcp-support";
      rev = "8313436baf7f704adfab15c03c116ada30eb1b9a";
      hash = "sha256-pFONdGwwCFBjNzMQAld/XSAD5HqNskMH2gt1vdnAyxc=";
    };
    nativeBuildInputs = [ pkg-config ];
    buildInputs = [ alsa-lib openssl systemd zlib json_c ];
    makeFlags = [ "PREFIX=$(out)" ];
  }

  # hosts/liquidark.nix
  environment.systemPackages = [ fcp-support pkgs.alsa-scarlett-gui ];
  services.udev.packages = [ fcp-support ];
  systemd.packages = [ fcp-support ];
  users.users.brian.extraGroups = [ "audio" ];
  ```
- When missed, not before:
  - **EverQuest Companion** (last used with the game, 2026-09-22): app bundles (`buildNpmPackage` + `importNpmLock`) and engine (`cargoRoot = "engine"`, `src` = the whole repo) both build (**tested**). The Arch PKGBUILD's patches and launcher still need porting.
- Dropped for lack of use: Helium, qbittorrent-tui (Brian, 2026-11-30), CurseForge (last data 2026-06-17; Prism installs CurseForge packs) and both anime launchers (last data 2025-03 and 2024-10), with their host blocks.
- Dropped: the Minecraft launcher (Prism instead), Quake II RTX (needs OpenSSL 1.1, removed from nixpkgs), Windows 11 fonts (`corefonts` and `vista-fonts` cover part), the Brother driver (the printer advertises AirPrint; print a page), and everything that only serves Hyprland or pacman.
- Lutris: set `gpu` to Auto, drop `WINE_MONO_CACHE_DIR`.

### 4.3 Install

- [ ] **Confirm the 9100 PRO is empty.** It shows no partitions, which does not prove it. Both must report nothing:
  ```bash
  D=/dev/disk/by-id/nvme-Samsung_SSD_9100_PRO_2TB_S7YCNJ0Y203356N
  sudo wipefs "$D"
  sudo cmp -n 1G "$D" /dev/zero
  ```
- [ ] Boot the NixOS ISO from a USB stick. Check the target by id once more, then run disko and `nixos-install` against that disk alone.
- [ ] **Before rebooting, check Arch can still boot.** Arch boots from the firmware's fallback entry (`\EFI\BOOT\BOOTX64.EFI` on the 980 PRO), not a named one. Keep that entry, and test both from the boot menu.
- [ ] Copy Arch's `/etc/ssh/ssh_host_*` so the host key doesn't change. Same MAC, so it keeps its address.
- [ ] Copy into the new `~` (below), after the first Home Manager activation.

**The home directory.** A new one; Arch's is mounted read-only for the copy and never shared. Sizes from 2026-11-30. About 20 GB, if the "decide" row is left behind.

| | What |
|---|---|
| Home Manager | Everything in dotfiles, including git identity, default apps, folders, the Music link, Tridactyl's messenger, the EAC entry and the Qsynth scripts (dotfiles #18). On NixOS also add `pkgs.qsynth` |
| Share | `~/Games`, by UUID |
| Copy | Documents, Pictures, Videos, Downloads (not `nixos-iso`), `~/code` (`no-intro-cleaner`, `plans` and `ansible` have no remote), `~/.mozilla` with Firefox closed, sops age key, `known_hosts`, `.claude` and `.claude.json`, Bitwarden, `~/.local/share/{eac,diasurgical,PrismLauncher,icons/hicolor}`, Picard, beets `library.db`, Qsynth and BambuStudio settings, app credentials that are awkward to recreate |
| Steam | `userdata`, `config`, `steamapps/compatdata` (1.3 GB) |
| Lutris | `games/`, `pga.db`, artwork, settings. Reinstall `wine-ge-8-26` and `GE-Proton11-5`, which games name |
| Leave | Caches, Trash, `maple-*` Proton builds (can't be downloaded again; they stay on Arch), umu, Go, Cargo, npm, containers, Helium, anime launchers, Alacritty, `.gnupg` (no private keys), `*.backup`, `~/.gitconfig`, Hyprland, GNOME and COSMIC settings, systemd user units, anything linking into `/nix/store` |
| Decide | `Videos/THE_MATRIX` (21 GB, to erebor?), CurseForge and Modrinth (check for worlds), the Apple Music web app |

- `users.users.brian.uid = 1000`; copy with `--chown=brian:users`.
- Firefox: in the copied `profiles.ini`, move `Default=1` to `eiru80di.default-release`. nixpkgs sets `MOZ_LEGACY_PROFILES`, which ignores the per-install default; today's `Default=1` is an empty profile.
- The Qsynth SoundFont is in `~/Downloads`. Move it somewhere permanent and update Qsynth's setting.
- `~/Music` must not be a real directory, or activation fails.
- `~/Games` prefixes are shared, so a newer Wine or Proton upgrades them for Arch too. Make the empty mount point immutable, so Steam can't install onto `/`.
- liquidark has no scheduled backup. Arch's disk is the second copy until there is one.

### 4.4 Trial

- [ ] Days 1–3: **stock Plasma, Konveyor disabled** (untick it in Desktop Effects), so KWin and NVIDIA problems aren't blamed on Konveyor.
- [ ] Then Konveyor.
- [ ] **Automatic suspend off. Suspend by hand, and let games exit fully first.** On 11-15 a suspend while a game was still in the NVIDIA driver ended with the GPU lost. `safe-suspend` guarded against that, and is deliberately not here.
- [ ] Run the checks in section 6.

### 4.5 Afterwards

- [ ] Pass: compare the two homes once more, keep Arch bootable for another month (`~/Games` is on its disk: never wipe it whole), then archive liquidark-shell and delete the Hyprland half of dotfiles.
- [ ] Fail: boot Arch. Delete the host from the flake.

## 5. Path B: Plasma on the existing Arch install

### 5.1 Konveyor as a pacman package

Don't use upstream's `install.sh`: it follows a moving branch and rebuilds itself on every system update. Package the same pinned commit celes uses, with an exact KWin dependency:

```bash
pkgname=konveyor
pkgver=0.1.0.r20261117.k$(LC_ALL=C pacman -Q kwin | cut -d" " -f2 | tr - .)
pkgrel=1
_rev=178b9f2291401a1bdf644ca1019d0940ae777231
arch=(x86_64)
license=(GPL3)
depends=("kwin=$(LC_ALL=C pacman -Q kwin | cut -d' ' -f2)" kirigami-addons layer-shell-qt libkscreen python-dbus)
makedepends=(cmake ninja extra-cmake-modules qt6-shadertools vulkan-headers libplasma kcmutils)
options=(!debug)
source=("https://github.com/DevL0rd/Konveyor/archive/$_rev.tar.gz")
sha256sums=(SKIP) # pin it
prepare(){ sed -i 's/"EnabledByDefault": false/"EnabledByDefault": true/' Konveyor-$_rev/src/effect/plugin/metadata.json; }
build(){ cmake -GNinja -S Konveyor-$_rev -B b -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr -DKONVEYOR_BUILD_TESTS=OFF -DCMAKE_COMPILE_WARNING_AS_ERROR=OFF; ninja -C b; }
package(){ DESTDIR="$pkgdir" cmake --install b; }
```

**Tested** in an Arch container, real KWin 6.8.2-2 → 6.8.3-3:

1. It builds against both, in a few minutes.
2. With only the old build installed, `pacman -Syu` **refuses**: `installing kwin (6.8.3-3) breaks dependency 'kwin=6.8.2-2' required by konveyor`. Nothing is changed.
3. With the matching build in a local repo (`file://`, `repo-add`), one `pacman -Syu` upgrades both together.

Not tested: that the effect loads and tiles. The container has no session.

What it costs:

- The new Konveyor must be built against a KWin that isn't installed yet, so it needs a container (or clean chroot). That is **a build script to keep**, run before any update that moves KWin. The archive has eight KWin 6.8 package builds from 10-14 to 11-23, some of them testing-only, and the exact pin reacts to every one that reaches the stable repos.
- While blocked, **everything** waits, security fixes included. `--ignore kwin` is a partial upgrade, which Arch does not support.
- The version is in the package name's version on purpose. Two builds with the same version are the same package to pacman, and the upgrade is refused (found the hard way).
- Don't call the local repo `[local]`; pacman reserves it.

### 5.2 Keep the sessions apart

Today's Hyprland services start in *any* graphical session. Before the first Plasma login:

- [ ] `ConditionEnvironment=XDG_CURRENT_DESKTOP=Hyprland` drop-ins for hypridle, hyprpaper, hyprpolkitagent and elephant. Otherwise hypridle runs under Plasma, locking with hyprlock.
- [ ] Rename `portals.conf` to `hyprland-portals.conf`. As named, it forces the Hyprland portal everywhere and breaks screen sharing.
- [ ] Plasma does not read `~/.config/uwsm/env`. Put `WEBKIT_DISABLE_DMABUF_RENDERER`, `LIBVA_DRIVER_NAME` and the cursor variables in `~/.config/plasma-workspace/env/`. Not `QT_QPA_PLATFORMTHEME=qt6ct`.
- [ ] Leave `home/greeter.nix` alone: ReGreet can start Plasma. The login manager changes only at cutover.
- [ ] Keep gnome-keyring, disable KWallet.

### 5.3 Settings without `/etc/xdg`

celes locks KDE keys with `[$i]` in `/etc/xdg`, which Home Manager can't write on Arch. A directory under `~` in `XDG_CONFIG_DIRS` works instead. **Tested** with `kreadconfig6`: the lock beat both the user's file and `kdedefaults`, in either order. Set it in `plasma-workspace/env/`.

Expect the startup order there to need checking on the real session. The panel script ports, minus the Nix icon and `/run/current-system` paths.

### 5.4 Trial

- [ ] Install `plasma-desktop` and friends (165 packages, about 310 MB to download). `/` is 88% full, so check space.
- [ ] Days 1–3: stock Plasma. Then Konveyor.
- [ ] **To honor rule 1, disable the old workarounds for this session**: the greeter audio drop-ins, `disable-suspension.conf`, `snd_hda_intel power_save=0`. They are system-wide, so they affect Hyprland too, and are easy to forget. This is B's real weakness.
- [ ] `safe-suspend`, `suspend-unless-claude` and `audio-resume` stop working under Plasma whatever we do: nothing starts them, and one looks for hyprlock. Automatic suspend off; suspend by hand, and let games exit first.
- [ ] Run the checks in section 6.

### 5.5 Afterwards

- [ ] Pass: install a login manager. **Extend the audio drop-ins first if they are still in use**: they name the user `greeter`, and SDDM and plasma-login-manager run as other users. Then remove Hyprland, Quickshell and the rest of section 4.2's dropped list.
- [ ] Fail: log in to Hyprland. `pacman -Rns` the Plasma set.

## 6. Go or no-go

After at least **40 resumes** (about two weeks at the measured 212 in 96 days):

- [ ] No lock-screen hang. KDE's locker also draws through NVIDIA EGL, so this is not a given.
- [ ] Xids and failed resumes no worse than the baseline.
- [ ] Audio returns after resume, and every failure has a "did the Scarlett power cycle fix it?" answer.
- [ ] SM7B and Scarlett routing.
- [ ] A real EAC rip, and one disc in MakeMKV.
- [ ] Main games: War Thunder, MapleStory (gamescope), WoW, Guild Wars 2, EverQuest Legends with qsynth. WoW unfocused, and anything in fullscreen over Konveyor.
- [ ] Discord screen sharing.
- [ ] Bitwarden unlock prompts and commit signing, and `remote` from celes.
- [ ] A printed page.
- [ ] Konveyor survives one KWin update.
- [ ] **How many workarounds were added.** More than two or three means the approach isn't delivering what it was for.

If resume is still unreliable, the cause is below the desktop. Test the riser (replays flat for 60 s under `vkcube`; Gen 4 in the BIOS if not) and the HDMI link before adding any code.

## 7. If `suspend-unless-claude` is wanted back

It is a feature, not a workaround, so it may return after the trial. Build it for logind rather than for a desktop: an idle hint and lock state from logind instead of `pgrep hyprlock`, and the exiting-task check in a unit ordered before `nvidia-suspend.service` and required by `systemd-suspend.service`, so Plasma's own Sleep button goes through it too.

## Log

Note anything that went differently from the above, with the date.
