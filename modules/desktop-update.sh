# Nightly update for a desktop someone may be using. The why: desktop-update.nix.
# Run as root. HOST and REMOTE come from there; ROOT is only set by the tests.
#
#   desktop-update           update, then switch, reboot, or leave a note
#   desktop-update needs S   print what moving to system S needs
#   desktop-update sessions  print what counts as an open session

ROOT=${ROOT:-}
run=$ROOT/run/desktop-update
state=$ROOT/var/lib/desktop-update
booted=$ROOT/run/booted-system
current=$ROOT/run/current-system
ntfy=http://10.0.1.9:2586/homelab

same() { [[ $(readlink -f "$1") == "$(readlink -f "$2")" ]]; }

push() { # priority, title, text
  curl -s --connect-timeout 5 --max-time 30 --retry 5 --retry-delay 15 --retry-all-errors \
    -H "Priority: $1" -H "Title: $2" -d "$HOST: $3" "$ntfy" >/dev/null || true
}

nixpkgs_rev() { "$1/sw/bin/nixos-version" --json | jq -r '.nixpkgsRevision // empty'; }
nvidia() { nix-store -qR "$(readlink -f "$1")" | { grep -E -- '-nvidia-(x11|open)-' || true; } | sort; }

# none | live | relogin | reboot, for moving to system $1
needs() {
  local new=$1 part a b

  # Compared with what BOOTED, because that is what is running.
  a=$(nixpkgs_rev "$booted")
  b=$(nixpkgs_rev "$new")
  if [[ -z $b || $a != "$b" ]]; then echo reboot; return; fi
  for part in kernel kernel-modules initrd systemd firmware; do
    if ! same "$booted/$part" "$new/$part"; then echo reboot; return; fi
  done
  if ! cmp -s "$booted/kernel-params" "$new/kernel-params"; then echo reboot; return; fi
  a=$(nvidia "$booted")
  b=$(nvidia "$new")
  if [[ $a != "$b" ]]; then echo reboot; return; fi

  if same "$current" "$new"; then echo none; return; fi

  # Read once, when a session starts: KDE's defaults, the environment, KWin
  # plugins, and each account's Home Manager session variables.
  local hm=() u
  for u in $USERS; do hm+=("etc/profiles/per-user/$u/etc/profile.d/hm-session-vars.sh"); done
  for part in etc/xdg etc/set-environment etc/pam/environment "${hm[@]}" \
    sw/lib/qt-6/plugins/kwin; do
    if [[ ! -e $current/$part && ! -e $new/$part ]]; then continue; fi
    if ! diff -rq "$current/$part" "$new/$part" >/dev/null 2>&1; then
      echo relogin
      return
    fi
  done
  echo live
}

# One line per thing that a reboot would interrupt. A locked desktop counts;
# the login screen does not.
sessions() {
  local id class u
  loginctl list-sessions --no-legend | while read -r id _; do
    class=$(loginctl show-session "$id" -p Class --value) || continue
    if [[ $class == user* ]]; then echo "session $id"; fi
  done
  # These outlive the session they were started from.
  for u in $USERS; do pgrep -u "$u" -l 'tmux|claude' || true; done
}

# True if nobody is at the desk: no desktop, or every desktop is locked.
away() {
  local id
  while read -r id _; do
    if [[ $(loginctl show-session "$id" -p Class --value) != user ]]; then continue; fi
    case $(loginctl show-session "$id" -p Type --value) in
      wayland | x11) [[ $(loginctl show-session "$id" -p LockedHint --value) == yes ]] || return 1 ;;
      *) return 1 ;;
    esac
  done < <(loginctl list-sessions --no-legend)
}

note() { # what the desktop notifier should ask for
  echo "$1" > "$run/.pending"
  mv "$run/.pending" "$run/pending"
}

# A switch that asks nothing of you is still announced, once, by the notifier.
applied() { # rev
  echo "main ${1:0:7}, applied live at $(date +%H:%M). Nothing to restart." > "$run/.applied"
  mv "$run/.applied" "$run/applied"
}

# A logout asked for earlier is still needed; a reboot may no longer be.
forget_reboot() {
  if [[ -e $run/pending && $(< "$run/pending") == reboot ]]; then rm -f "$run/pending"; fi
}

sleep_again() {
  if away; then
    echo "woken for this; going back to sleep"
    systemctl suspend
  fi
}

# Did a resume happen just before this run? Then the timer woke the machine.
woken() { [[ -e $run/resumed ]] && (( $(date +%s) - $(stat -c %Y "$run/resumed") < 180 )); }

update() {
  local rev new what open profile=$ROOT/nix/var/nix/profiles/system
  # The timer and the resume marker fire together. Also when the update fails.
  sleep 10
  if woken; then trap sleep_again EXIT; fi

  for _ in {1..10}; do
    rev=$(timeout 20 git ls-remote "https://github.com/$REMOTE" refs/heads/main | cut -f1) || rev=""
    if [[ $rev =~ ^[0-9a-f]{40}$ ]]; then break; fi
    sleep 15
  done
  if [[ ! $rev =~ ^[0-9a-f]{40}$ ]]; then
    echo "GitHub unreachable"
    return 1
  fi

  new=$(nix build --no-link --print-out-paths \
    "github:$REMOTE/$rev#nixosConfigurations.$HOST.config.system.build.toplevel")
  what=$(needs "$new")
  open=$(sessions)
  echo "$rev needs: $what; open: ${open:-nothing}"

  case $what in
    none)
      # Something staged earlier may have been reverted since.
      if ! same "$profile" "$new"; then
        nix-env -p "$profile" --set "$new"
        "$new/bin/switch-to-configuration" boot
      fi
      forget_reboot
      ;;
    live | relogin)
      nix-env -p "$profile" --set "$new"
      "$new/bin/switch-to-configuration" switch
      # An earlier update that wanted a logout still does.
      if [[ $what == relogin && -n $open ]]; then
        note relogin
      else
        forget_reboot
        applied "$rev"
      fi
      ;;
    reboot)
      nix-env -p "$profile" --set "$new"
      "$new/bin/switch-to-configuration" boot
      reboot_or_ask "$new" "$open"
      ;;
  esac
}

reboot_or_ask() {
  local new=$1 open=$2 hour
  hour=$(date +%-H)
  if [[ -n $open || $AUTO_REBOOT != yes ]] || (( hour < 3 || hour >= 7 )); then
    note reboot
    return
  fi
  # Never twice for the same system: it did not come up the first time.
  if [[ -e $state/attempted && $(< "$state/attempted") == "$new" ]]; then
    push 5 "Reboot did not take" "already rebooted once for $(basename "$new"). Not retrying."
    note reboot
    return
  fi
  echo "$new" > "$state/attempted"
  push 2 "Rebooting for an update" "nobody is logged in."
  trap - EXIT # nothing may put it to sleep first
  systemctl reboot
}

mkdir -p "$run" "$state"
case ${1:-update} in
  update) update ;;
  needs) needs "$2" ;;
  sessions) sessions ;;
  *) echo "usage: desktop-update [needs SYSTEM | sessions]" >&2; exit 2 ;;
esac
