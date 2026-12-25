# Plasma's idle suspend counts only input at the seat, so it put liquidark to
# sleep under an open SSH session and a working Claude Code agent. This user
# service holds a PowerDevil inhibition while either is active, and for ten
# minutes after; stay-awake.py has the detection and why it is CPU-based.
#
# A user service, not a system one: PowerDevil honours only inhibitions on its
# session-bus API. NixOS-level systemd.user, so every account's Plasma session
# runs it — on aurynna, Heather's session at the seat is the one that must
# stay awake when Brian is in over SSH. It looks at every user's sessions and
# processes, not only its own.
#
# Check what it is holding:  journalctl --user -u stay-awake
# or the power applet, which lists "awake-for-ssh-or-claude".
{ pkgs, ... }:

let
  # kde-inhibit names the inhibition after the command it runs.
  holder = pkgs.writeShellScriptBin "awake-for-ssh-or-claude" ''
    exec ${pkgs.coreutils}/bin/sleep infinity
  '';
in
{
  systemd.user.services.stay-awake = {
    description = "Hold off idle suspend during SSH sessions and Claude Code work";
    wantedBy = [ "plasma-workspace.target" ];
    partOf = [ "graphical-session.target" ];
    after = [ "plasma-powerdevil.service" ];
    path = [ pkgs.systemd pkgs.kdePackages.kde-cli-tools holder ];
    serviceConfig = {
      ExecStart = "${pkgs.python3}/bin/python3 -I ${./stay-awake.py}";
      Restart = "always";
      RestartSec = 30;
    };
  };
}
