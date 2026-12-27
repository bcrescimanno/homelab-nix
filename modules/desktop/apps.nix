# modules/desktop/apps.nix — apps, fonts, Steam.
{ config, lib, pkgs, ... }:

{
  # NVIDIA, Steam and others are unfree; scoped to the hosts importing this.
  nixpkgs.config.allowUnfree = true;

  # The password manager holds the SSH key and signs git commits, through its
  # agent socket (dotfiles home/ssh-agent.nix, dotfiles.sshAgent = "bitwarden").
  # Lutris lives here rather than in dotfiles because it pulls in unfree Steam
  # runtime pieces, and only the desktop hosts allow unfree.
  environment.systemPackages = [
    pkgs.bitwarden-desktop
    pkgs.lutris
  ];

  programs.firefox.enable = true;
  # Tridactyl reads its rc and theme (dotfiles) only through a native messenger.
  # Without one it runs with defaults and says nothing. Toolbar layout is
  # shared through Firefox Sync: dotfiles home/firefox.nix.
  programs.firefox.nativeMessagingHosts.packages = [ pkgs.tridactyl-native ];
  programs.gamemode.enable = true;

  # Steam itself, the native module (FHS runtime, 32-bit libs, controller udev
  # rules via hardware.steam-hardware). Remote Play and LAN game transfers stay
  # closed in the firewall: celes is often on someone else's network. Which GPU
  # games use on celes: hosts/celes-graphics.nix.
  programs.steam.enable = true;

  # GE-Proton, listed in Steam as "GE-Proton" and updated with nixpkgs, which can
  # trail upstream by a release or two (11-14 against 11-16, 2026-12-03). The fixed name is nixpkgs' choice and
  # the reason to use it: a game set to it keeps working across updates, where a
  # versioned name would vanish and Steam would quietly fall back to its default.
  # A game that must stay on one version: pkgs/proton-ge-pinned.nix.
  programs.steam.extraCompatPackages = [ pkgs.proton-ge-bin ];

  # Gamescope's WSI layer, on any host that enables gamescope. Vulkan apps
  # under gamescope then present to it directly over Wayland instead of
  # through its Xwayland, as on Arch, whose gamescope package ships the layer;
  # nixpkgs splits it into gamescope-wsi and programs.gamescope does not
  # install it. Without it the MapleStory launcher on liquidark (Chromium on
  # DXVK) ran a 58.8 fps fallback clock against Arch's 165, and its in-page
  # cursor trailed the real one (2026-12-08). Installed through
  # hardware.graphics, as Jovian does on terra, so Steam's runtime finds it
  # for 32-bit games too (programs.steam.extraPackages reaches only 64-bit).
  # It switches on only under gamescope, which sets ENABLE_GAMESCOPE_WSI=1.
  hardware.graphics = lib.mkIf config.programs.gamescope.enable {
    extraPackages = [ pkgs.gamescope-wsi ];
    extraPackages32 = [ pkgs.pkgsi686Linux.gamescope-wsi ];
  };

  # The terminal font dotfiles' Ghostty config names (home/terminal.nix).
  fonts.packages = [ pkgs.nerd-fonts.jetbrains-mono ];

  # Home Manager's .zshrc runs compinit. With /etc/zshrc running it too, the two
  # see different fpaths and each rewrites the other's ~/.zcompdump, in every
  # shell: about 3 s to a login prompt, 0.1 s without (2026-11-29).
  programs.zsh.enableGlobalCompInit = false;

  home-manager.users.brian = { lib, ... }: {
    # Bitwarden rewrites this entry on every start with the store path it is
    # running from, so autostart pinned whichever version first created it (2026.10.4
    # was still starting with 2026.11.0 installed) until GC would have removed it.
    # It writes in place (fs::write), which follows this link into the read-only
    # store and fails harmlessly. Turning "start automatically on login" off in the
    # app deletes the link, and on again writes a plain file; the activation step
    # removes that file first. It must not survive as `bitwarden.desktop.backup`
    # (home-manager.backupFileExtension): systemd starts that as a second autostart
    # entry, and a second instance raises the window and asks to unlock.
    xdg.configFile."autostart/bitwarden.desktop" = {
      force = true;
      text = ''
        [Desktop Entry]
        Type=Application
        Name=Bitwarden
        Comment=Bitwarden startup script
        Exec=/run/current-system/sw/bin/bitwarden --autostart
        StartupNotify=false
        Terminal=false
      '';
    };

    home.activation.bitwardenAutostart = lib.hm.dag.entryBefore [ "checkLinkTargets" ] ''
      f="$HOME/.config/autostart/bitwarden.desktop"
      if [[ -e $f && ! -L $f ]]; then run rm -f "$f"; fi
      run rm -f "$f.backup"
    '';
  };
}
