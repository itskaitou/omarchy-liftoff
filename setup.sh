#!/bin/bash
# Gives three fingers up to Liftoff.
#   ./setup.sh on    build the Hyprland plugin, set the swipe, add the `liftoff` command
#   ./setup.sh off   give the swipe back, and take the command away
# None of your own config files are edited: the swipe lives in a file of its own
# among Omarchy's toggles, which Hyprland reads at login and at every reload.
set -euo pipefail

here=$(dirname "$(realpath "$0")")
data="${XDG_DATA_HOME:-$HOME/.local/share}/liftoff"
toggle="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/toggles/hypr/liftoff.lua"
command="$HOME/.local/bin/liftoff"
# A link of ours, from this copy or an earlier one, and not a `liftoff` of someone else's.
ours() { [[ -L $command && $(readlink "$command") == *liftoff*/bin/liftoff ]]; }

case "${1:-}" in
on)
  mkdir -p "$data" "$(dirname "$toggle")"
  # The same plugin again can stay as it is.
  same=$([[ -f $data/loaded ]] && diff -rq "$here/native" "$data/native" >/dev/null 2>&1 && echo yes || true)
  install -m755 "$here/native/load.sh" "$data/load.sh"
  if [[ -z $same ]]; then
    rm -rf "$data/native"
    cp -r "$here/native" "$data/native" # to build again after a Hyprland update
    "$data/load.sh" unload || echo "The previous Liftoff plugin would not unload; log out and in to finish the update."
    rm -f "$data"/liftoff*.so
  fi
  if ours || [[ ! -e $command && ! -L $command ]]; then
    mkdir -p "$(dirname "$command")"
    ln -sfn "$here/bin/liftoff" "$command"
  else echo "$command is something else, leaving it alone. This one is $here/bin/liftoff"; fi
  cp "$here/native/liftoff.lua" "$toggle"
  hyprctl reload >/dev/null
  if "$data/load.sh"; then echo "Ready. Swipe up with three fingers; the overview follows them."
  else echo "Ready. Swipe up with three fingers. It opens in one motion: the Hyprland plugin did not load. $data/build.log says how building it went."; fi
  ;;
off)
  rm -f "$toggle"
  if ours; then rm -f "$command"; fi
  if [[ -d $data ]]; then install -m755 "$here/native/load.sh" "$data/load.sh"; "$data/load.sh" unload || true; fi
  hyprctl reload >/dev/null
  rm -rf "$data/native"
  rm -f "$data"/liftoff*.so "$data/load.sh" "$data/build.log" "$data/loaded"
  rmdir "$data" 2>/dev/null || true
  echo "Three fingers up is back to what it was."
  ;;
*) echo "Usage: ./setup.sh on|off"; exit 1 ;;
esac
