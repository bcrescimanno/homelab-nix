# wiim-vol up|down|mute — the keyboard's volume knob, sent to the WiiM Amp Pro
# instead of PipeWire. See liquidark-wiim-knob.nix. WIIM_HOST and WIIM_STEP come
# from the wrapper.
set -euo pipefail

api="https://$WIIM_HOST/httpapi.asp?command="
# The WiiM serves only HTTPS, with a self-signed certificate.
wiim() { curl -sk --max-time 2 "$api$1"; }

# A fast turn of the knob fires one process per detent, all at once. Without
# the lock each reads the same volume and most steps are lost.
state="${XDG_RUNTIME_DIR:-/tmp}/wiim-vol"
exec 9>"$state.lock"
flock 9

# Each request is a fresh TLS handshake (~70 ms; the request itself is ~5 ms),
# so a turn in progress trusts the volume it last set instead of reading it
# back. After a pause it reads again: the WiiM app or remote may have moved it.
vol="" mute=""
if [[ -f $state ]] && (($(date +%s) - $(stat -c %Y "$state") < 3)); then
  read -r vol mute <"$state"
fi
if [[ -z $vol ]]; then
  status=$(wiim getPlayerStatus)
  vol=$(jq -r .vol <<<"$status")
  mute=$(jq -r .mute <<<"$status")
fi

case "${1:-}" in
  up) vol=$((vol + WIIM_STEP > 100 ? 100 : vol + WIIM_STEP)) ;;
  down) vol=$((vol - WIIM_STEP < 0 ? 0 : vol - WIIM_STEP)) ;;
  mute) mute=$((1 - mute)) ;;
  *) echo "usage: wiim-vol up|down|mute" >&2; exit 2 ;;
esac

if [[ $1 == mute ]]; then
  wiim "setPlayerCmd:mute:$mute" >/dev/null
else
  wiim "setPlayerCmd:vol:$vol" >/dev/null
  # Turning the knob unmutes, as it does for PipeWire. The WiiM keeps the two
  # separate, so this is a second request, made only when needed.
  if ((mute)); then wiim "setPlayerCmd:mute:0" >/dev/null; mute=0; fi
fi
echo "$vol $mute" >"$state"

# Plasma's own volume pop-up, labelled with the amp. Muted shows as 0.
busctl --user call org.kde.plasmashell /org/kde/osdService org.kde.osdService \
  mediaPlayerVolumeChanged iss "$((mute ? 0 : vol))" "Office Music" audio-speakers >/dev/null || true
