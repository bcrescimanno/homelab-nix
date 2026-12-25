"""Hold off Plasma's idle suspend while the machine is in use remotely.

PowerDevil suspends after N idle minutes, where idle means no keyboard or
mouse input at the seat. It cannot see an SSH session or a Claude Code agent
working in tmux, so a desktop used from another machine went to sleep under
its user (liquidark, 2026-12-25, with an SSH session from celes open and an
agent mid-task).

Every POLL seconds this checks two things, and while either has been true in
the last HOLD seconds it keeps a `kde-inhibit --power` child running, which
is an inhibition on PowerDevil's own session-bus API. A logind inhibitor does
not work here: PowerDevil does not take logind's into account for its idle
timer, and logind lets a user override inhibitors held by their own UID.

- A remote logind session (sshd's sessions carry Remote=yes).
- A Claude Code agent doing work. Claude Code keeps processes alive while
  idle (a daemon, pre-spawned spares, pty hosts, sessions waiting at their
  prompt), so the existence of a process means nothing. What counts is CPU:
  each agent process (the interactive `claude` and every `--session-id`
  session) is summed with its descendants, so a tool call running a long
  build counts too. The walk stops at any other Claude process: the daemon
  and every session descend from the interactive `claude`, and summing them
  into it would add up the idle spares. Measured 2026-12-25: an idle Claude
  process uses at most 0.73 s of CPU a minute, a working session 1.9-10 s.
  ACTIVE_TICKS sits just above the idle figure; a quiet stretch inside a
  turn (a long wait on the API or on a silent tool call) is bridged by HOLD.

Only the inhibition changes. The screen still dims and locks as usual.
"""

import os
import subprocess
import sys
import time

POLL = 60
HOLD = 10 * 60
ACTIVE_TICKS = 100  # hundredths of a second of CPU per POLL
TICK = os.sysconf("SC_CLK_TCK")

# The children of the daemon that sit idle by design.
IDLE_ROLES = ("daemon", "bg-spare", "bg-pty-host")


def log(msg):
    print(msg, file=sys.stderr, flush=True)


def remote_sessions():
    """Users and hosts of open remote logind sessions."""
    out = subprocess.run(
        ["loginctl", "list-sessions", "--no-legend"],
        capture_output=True, text=True,
    ).stdout
    found = []
    for line in out.splitlines():
        sid = line.split()[0]
        props = subprocess.run(
            ["loginctl", "show-session", sid,
             "-p", "Remote", "-p", "Name", "-p", "RemoteHost", "-p", "State"],
            capture_output=True, text=True,
        ).stdout
        p = dict(kv.split("=", 1) for kv in props.splitlines() if "=" in kv)
        if p.get("Remote") == "yes" and p.get("State") != "closing":
            found.append(f"{p.get('Name')}@{p.get('RemoteHost') or '?'}")
    return found


def processes():
    """pid -> (ppid, cumulative CPU ticks incl. reaped children, argv)."""
    procs = {}
    for entry in os.listdir("/proc"):
        if not entry.isdigit():
            continue
        try:
            with open(f"/proc/{entry}/stat") as f:
                stat = f.read()
            with open(f"/proc/{entry}/cmdline", "rb") as f:
                argv = f.read().split(b"\0")
        except OSError:
            continue  # exited, or not ours to read
        # comm may contain spaces and parentheses; the fields after it do not.
        fields = stat[stat.rindex(")") + 2:].split()
        ppid = int(fields[1])
        ticks = sum(int(x) for x in fields[11:15])  # utime stime cutime cstime
        procs[int(entry)] = (ppid, ticks, [a.decode(errors="replace") for a in argv if a])
    return procs


def is_claude(argv):
    return bool(argv) and os.path.basename(argv[0].split()[0]).lstrip(".").startswith("claude")


def is_agent(argv):
    # The helpers rewrite their title into one space-joined argv[0].
    words = " ".join(argv).split()
    return is_claude(argv) and not any(role in words for role in IDLE_ROLES)


def agent_ticks(procs):
    """Agent pid -> CPU ticks of it and its live non-Claude descendants."""
    children = {}
    for pid, (ppid, _, _) in procs.items():
        children.setdefault(ppid, []).append(pid)
    totals = {}
    for pid, (_, _, argv) in procs.items():
        if not is_agent(argv):
            continue
        total, stack = 0, [pid]
        while stack:
            p = stack.pop()
            total += procs[p][1]
            stack.extend(c for c in children.get(p, []) if not is_claude(procs[c][2]))
        totals[pid] = total
    return totals


def main():
    holder = None
    last_active = None
    previous = {}
    while True:
        reasons = [f"ssh {s}" for s in remote_sessions()]
        current = agent_ticks(processes())
        for pid, ticks in current.items():
            # A pid seen for the first time has no baseline; skip one round.
            if pid in previous and ticks - previous[pid] >= ACTIVE_TICKS * TICK // 100:
                reasons.append(f"claude pid {pid}")
        previous = current

        now = time.monotonic()
        if reasons:
            last_active = now
        wanted = last_active is not None and now - last_active < HOLD

        if holder is not None and holder.poll() is not None:
            log(f"kde-inhibit exited ({holder.returncode}); retrying")
            holder = None
        if wanted and holder is None:
            log(f"holding off idle suspend: {', '.join(reasons) or 'recent activity'}")
            # The inhibition is named after the command kde-inhibit runs, so
            # that name is what Plasma's power applet shows.
            holder = subprocess.Popen(["kde-inhibit", "--power", "awake-for-ssh-or-claude"])
        elif not wanted and holder is not None:
            log("nothing active for 10 minutes; idle suspend allowed again")
            holder.terminate()
            holder.wait()
            holder = None

        time.sleep(POLL)


if __name__ == "__main__":
    main()
