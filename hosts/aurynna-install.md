# aurynna install checklist

Moving aurynna (Heather's desktop: 7800X3D, RTX 4070 SUPER on a riser, MSI MPG B650I EDGE WIFI, Samsung 980 PRO 2TB) from Arch + GNOME to NixOS + Plasma 6 with nixos-anywhere. The config is `hosts/aurynna.nix` and `hosts/aurynna-plasma.nix`. Tick the boxes as you go, and note anything that went differently in the log at the end.

**This wipes aurynna's only disk.** Heather confirmed nothing on it needs keeping (2026-12-12): no backup, and games re-download.

## What Arch looked like (2026-12-12)

- Wired on `enp12s0` (RTL8125), at 10.0.1.187 by DHCP. MT7922 Wi-Fi unused.
- Accounts: `heather` (uid 1000, wheel, openrazer) and `brian` (uid 1001, wheel). sudo asks for a password. The uids carry over.
- UEFI, systemd-boot. **Secure Boot was on, in user mode** (custom keys).
- Monitor: Alienware AW3225QF, 3840x2160, on the 4070 SUPER's DP. The CPU's iGPU is enabled too, with nothing on it. The 4070 SUPER is `boot_vga=1`.
- **Xid 79 ("GPU has fallen off the bus") 34 s into the 2026-12-12 boot**, the first in eight boots, after the machine had been off since May. Brian's diagnosis: a firmware reset put the riser's slot back to a PCIe generation the riser can't carry.
- Input: S98 Pro keyboard in Mac mode (reports Apple's `05ac:024f`, so Command is Meta), Razer Orochi V2, Tartarus Pro (mapped with input-remapper; profiles not kept), Goliathus Chroma.

## 1. Prepare

- [ ] **BIOS: Secure Boot off.** NixOS's systemd-boot is unsigned. Lanzaboote can come later.
- [ ] **BIOS: set the GPU slot's PCIe generation for the riser** (whatever it carried before the reset). Then boot Arch once and check that the GPU stays on the bus:
  ```bash
  ssh aurynna 'sleep 120; journalctl -k -b | grep -c "Xid"; nvidia-smi -L'   # 0, and the card listed
  ```
- [ ] **Heather's password.** Have Heather run `mkpasswd -m yescrypt` (from `nix shell nixpkgs#mkpasswd`) and give you the hash, never the password. Then, on liquidark:
  ```bash
  SOPS_AGE_KEY_FILE=~/.config/sops/age/keys.txt sops set secrets/aurynna.yaml '["heather_password_hash"]' '"<the $y$… hash>"'
  ```
  The build fails without it (`the key 'heather_password_hash' cannot be found`), so this cannot be forgotten silently. brian's hash is already there, the same password as on liquidark.
- [ ] **dotfiles first.** Merge the dotfiles PR that adds `homeModules.aurynna`, then `nix flake update dotfiles` on this branch. Until then, homelab-nix only evaluates with `--override-input dotfiles path:…`.
- [ ] **This PR on main.** The installed system updates itself from main every night (`modules/desktop-update.nix`), so main has to know aurynna before the first 05:30.
- [ ] Unlock Bitwarden on liquidark for the SSH key, and work from `~/code/homelab-nix` on an up-to-date `main`.
- [ ] The host key is in `~/.local/share/aurynna-install/var/lib/sops-nix/key.txt` (made 2026-12-12). Check that it matches `&aurynna` in `.sops.yaml`:
  ```bash
  nix shell nixpkgs#age -c age-keygen -y ~/.local/share/aurynna-install/var/lib/sops-nix/key.txt
  ```

## 2. Install

nixos-anywhere needs root on the target, and Arch's sudo asks for a password. Arch is about to be erased, so let brian sudo without one for the install:

- [ ] ```bash
  ssh -t brian@10.0.1.187 'echo "brian ALL=(ALL) NOPASSWD: ALL" | sudo tee /etc/sudoers.d/99-nixos-anywhere'
  ```
- [x] **`cpio` on Arch.** The kexec step repacks an initrd on the target (your SSH key, the network settings) and aborts with `no cpio command found, but required to build the new initrd` without it. Arch doesn't install it by default:
  ```bash
  ssh brian@10.0.1.187 'sudo pacman -S --needed cpio'
  ```
- [ ] Install. The closure builds on liquidark (same architecture) and is copied over the wire. The machine kexecs into the installer, partitions, installs and reboots by itself:
  ```bash
  nix run github:nix-community/nixos-anywhere -- \
    --flake .#aurynna \
    --extra-files ~/.local/share/aurynna-install \
    brian@10.0.1.187
  ```
  If it does not come back after the kexec, the installer's network did not come up. Look at the screen; the fallback is a NixOS ISO on a stick, as on celes (`hosts/celes-install.md` 4b).

## 3. First boot

- [ ] **Boot menu and splash.** Is systemd-boot's menu legible? If it is huge and blurry, set `boot.loader.systemd-boot.consoleMode = "max"` as on liquidark. Is the Plymouth logo a sensible size at `DeviceScale=2`? Change it in `hosts/aurynna.nix` if not.
- [ ] **Login screen.** WhiteSur-light failed at first (`Main.qml:316:9: VirtualKeyboardLoader is not a type`: Plasma 6.8 dropped that component), then Breeze, now WhiteSur again with upstream PR #132's fix (`pkgs/whitesur-kde-sddm-plasma-6.8.patch`). Check that it shows the WhiteSur login, that typing a password works, and that Caps Lock shows its notice.
- [ ] **Secrets.** Both accounts can log in at SDDM, and `ls /run/secrets/` shows `attic_push_token`.
- [ ] **GPU.** `nvidia-smi` lists the card, `journalctl -k -b | grep -c Xid` prints 0, and KWin renders on the NVIDIA card:
  ```bash
  qdbus org.kde.KWin /KWin supportInformation | grep -i "opengl renderer"   # NVIDIA GeForce RTX 4070 SUPER
  ```
  If it names the Radeon iGPU, pin KWin (`KWIN_DRM_DEVICES`) rather than disabling the iGPU, and note it here.
- [ ] **Display.** System Settings → Display: 3840x2160 at 240 Hz, the scale KWin chose (probably 150% or 175%), adaptive sync on.
- [ ] On liquidark, forget the old SSH host key. The new system has a new one:
  ```bash
  ssh-keygen -R aurynna; ssh-keygen -R aurynna.home.theshire.io; ssh-keygen -R 10.0.1.187
  ```
- [ ] On liquidark, `rm -rf ~/.local/share/aurynna-install`. It holds aurynna's private age key.

## 4. Heather's desktop

Log in as heather (then once as brian, who gets the same layout).

- [ ] **Panels.** A menu bar on top (launcher, the app's menus, tray, clock) and a centred floating dock at the bottom (Application Dashboard, Dolphin, Firefox, Steam, Discord, Lutris, System Settings, Trash). If not, `journalctl --user -u plasma-panel`.
- [ ] **Global menu.** Open Dolphin: its File/Edit/View menus show in the top bar. GTK apps do not export menus on Wayland, which is upstream behaviour.
- [ ] **Look.** WhiteSur colours, icons and Kvantum widgets; traffic-light buttons on the left of every title bar; the WhiteSur wallpaper.
- [ ] **Shortcuts.** `journalctl --user -u aurynna-shortcuts` prints each action's keys. Then try Meta+Space (search), Meta+Tab, Meta+Q (closes the window), Meta+H, Ctrl+Meta+Q (locks). An action whose keys came back short lost a conflict: free the key in System Settings → Shortcuts, then `rm ~/.local/state/aurynna-shortcuts` and log in again.
- [ ] **Mouse.** Natural scrolling on the Orochi V2. Ask Heather whether she wants it: System Settings → Mouse → Invert scroll direction.
- [ ] **Razer.** `systemctl --user status openrazer-daemon` (heather), and the Tartarus works. Rebuild her input-remapper profiles with Heather (the Input Remapper app).
- [ ] **Lighting.** Polychromatic lists the Orochi V2, Tartarus Pro and Goliathus; OpenRGB lists the Leviathan V2 X, the MSI board and the Lian Li hub. OpenRGB must **not** list the Aula keyboard (kept away on purpose, see `hosts/aurynna.nix`); `sudo jq .Detectors /var/lib/OpenRGB/OpenRGB.json` shows the three detectors false.
- [ ] **Aula app.** Aula's own Windows app is installed by hand into Heather's `~/.wine` (from Aula's site; on 2026-12-12 `AULA S98Pro` Beta 1.0.0.3). Nix gives it the keyboard's two vendor interfaces (`70-aula.rules`), a menu entry, **AULA S98 Pro**, that starts it directly, and a login job (`systemctl --user status aula-app-fixups`) that fixes the dongle's name in its `config.xml` and hides Wine's broken shortcut after any reinstall. With the dongle plugged in it finds the keyboard. Not yet tried over the cable (the app expects `0c45:800a` named `AULA-S98Pro` there).
- [ ] **Steam, Lutris, WowUp, Discord** start; one game launches on the 4070.
- [ ] **GTK theme and fonts.** After a re-login, Firefox draws with WhiteSur-Light (`journalctl --user -u aurynna-gtk-theme` shows it ran), and menus, title bars and Firefox's UI are in Inter.

## 5. Updates

- [ ] `systemctl list-timers homelab-upgrade` shows 05:30. After the first night, `journalctl -u homelab-upgrade` shows a clean run and the machine went back to sleep.
- [ ] After a few boots show the firmware starting NixOS by default, set `homelab.desktopUpdate.autoReboot = true` in `hosts/aurynna.nix` (one disk, nothing to dual-boot).
- [ ] Remove `/etc/sudoers.d/99-nixos-anywhere`. It should be gone already, since the install erased Arch; check anyway.

## Not carried over yet

These need deciding:
- **macOS screenshot keys** (Meta+Shift+3/4/5). Left out until it is verified how KWin matches Shift+digit keys; Print and Meta+Shift+Print work.
- **Windows fonts.** Arch had `ttf-ms-win11-auto`. `pkgs/ms-win11-fonts.nix` needs a manual store add (see its header).
- **Backups.** None, as on liquidark. Steam saves are mostly in the cloud; ask Heather.
- **A deploy-rs node.** None, as on liquidark: main reaches it every night. sudo asks for a password, so a node would need `interactiveSudo`.

## Log

Note anything that went differently from the steps above, with the date.

### 2026-12-12 — install

- **Prepared:** BIOS done (Secure Boot off; the riser slot capped at PCIe Gen 3). Afterwards no Xid, and `nvidia-smi` saw the card. Heather's hash was added, checked as well-formed yescrypt and decryptable with the host key.
- **First nixos-anywhere run aborted at "Gathering machine facts"** with `no cpio command found`. Installed `cpio` with pacman (2.15) and re-ran. That step is now in section 2.
- **The installer took a new DHCP lease.** After the kexec it came up on 10.0.1.188, not 10.0.1.187, and nixos-anywhere waited on the old address until it gave up. Found by MAC (`nmap -sn` then `ip neigh`), and resumed with `--phases disko,install,reboot root@10.0.1.188`; the installer has no brian account. The `ignoring substitute … from 'local'` warnings during the copy are harmless. The installed system took 10.0.1.187 again.
- **First boot:** no failed units, secrets decrypted, the 4070 SUPER on driver 620.73 with no Xid and the Gen 3 cap held. The splash was too quick to judge.
- **The WhiteSur SDDM theme broke the login screen** (`Main.qml:316:9: VirtualKeyboardLoader is not a type`). Switched to Breeze.
- **WhiteSur's login screen restored** with upstream PR #132's `Main.qml` change (VirtualKeyboardLoader → `KWinVirtualKeyboard`), applied to `WhiteSur-6.2`, which is what nixpkgs installs. Checked offscreen in aurynna's own wrapped `sddm-greeter-qt6 --test-mode`: unpatched, it reproduces the error and falls back to the embedded theme; patched, it loads. Two `TypeError`s left in test mode (Caps Lock via the keystate engine, `keyboard.layouts`) are in lines the patch doesn't touch, with no keyboard backend in that harness.
