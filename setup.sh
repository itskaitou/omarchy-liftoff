#!/bin/bash
# Gives three fingers up to Liftoff.
#   ./setup.sh on    build the Hyprland plugin and set the swipe
#   ./setup.sh off   give the swipe back to Omarchy
# None of your own config files are edited: the swipe lives in a file of its own
# among Omarchy's toggles, which Hyprland reads at login and at every reload.
set -euo pipefail

here=$(dirname "$(realpath "$0")")
data="${XDG_DATA_HOME:-$HOME/.local/share}/liftoff"
toggle="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/toggles/hypr/liftoff.lua"

unload() { if hyprctl plugin list | grep -q "^Plugin liftoff "; then hyprctl plugin unload "$data/liftoff.so" >/dev/null; fi; }

case "${1:-}" in
on)
  mkdir -p "$data" "$(dirname "$toggle")"
  rm -rf "$data/native"
  cp -r "$here/native" "$data/native" # to build again after a Hyprland update
  install -m755 "$here/native/load.sh" "$data/load.sh"
  unload
  rm -f "$data/liftoff.so"
  cp "$here/native/liftoff.lua" "$toggle"
  hyprctl reload >/dev/null
  if "$data/load.sh"; then echo "Ready. Swipe up with three fingers; the overview follows them."
  else echo "Ready. Swipe up with three fingers. It opens in one motion: the Hyprland plugin did not build, see $data/build.log"; fi
  ;;
off)
  rm -f "$toggle"
  unload
  hyprctl reload >/dev/null
  rm -rf "$data/native"
  rm -f "$data/liftoff.so" "$data/load.sh" "$data/build.log"
  rmdir "$data" 2>/dev/null || true
  echo "Three fingers up opens the console again."
  ;;
*) echo "Usage: ./setup.sh on|off"; exit 1 ;;
esac
