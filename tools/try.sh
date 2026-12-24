#!/bin/bash
# Try Liftoff on this desktop without editing any Hyprland config of yours.
#   tools/try.sh on    three fingers up opens the overview
#   tools/try.sh off   puts everything back
# The swipe is set in a file of its own among Omarchy's toggles, which every
# config reload reads again. After a new login it opens without following.
set -euo pipefail

id=itskaitou.liftoff
repo=$(dirname "$(dirname "$(realpath "$0")")")
target="$HOME/.config/omarchy/plugins/$id"
lib="${XDG_DATA_HOME:-$HOME/.local/share}/liftoff/liftoff.so"
mark=.liftoff-try

toggle="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/toggles/hypr/liftoff.lua"

unload() { if hyprctl plugin list | grep -q "^Plugin liftoff "; then hyprctl plugin unload "$lib" >/dev/null; fi; }
clear_copy() {
  [[ -e $target ]] || return 0
  [[ -f $target/$mark ]] || { echo "$target is not a trial copy, leaving it alone."; exit 1; }
  rm -rf "$target"
}

case "${1:-}" in
on)
  clear_copy
  # The shell caches code by path and has no working way to drop it, so every
  # trial gets a path of its own.
  run="run-$(date +%s)"
  mkdir -p "$target/$run" "$(dirname "$lib")"
  touch "$target/$mark"
  git -C "$repo" archive HEAD | tar -x -C "$target/$run"
  # LIFTOFF_TIMING=1 logs where each opening spends its time.
  [[ -z ${LIFTOFF_TIMING:-} ]] || sed -i 's/bool timing: false/bool timing: true/' "$target/$run/Liftoff.qml"
  jq --arg run "$run" '.entryPoints.overlay = $run + "/" + .entryPoints.overlay' "$repo/manifest.json" >"$target/manifest.json"
  omarchy-shell shell rescanPlugins >/dev/null
  sleep 1
  omarchy plugin enable "$id"

  unload
  if [[ -f $repo/build/liftoff.so ]]; then
    install -m755 "$repo/build/liftoff.so" "$lib" # a fresh file, never one in use
    loaded=$(hyprctl plugin load "$lib") || true
    [[ $loaded == ok ]] || echo "Finger tracking is not available: $loaded"
  fi
  mkdir -p "$(dirname "$toggle")"
  cp "$repo/tools/liftoff.lua" "$toggle"
  hyprctl reload >/dev/null
  sleep 0.5
  # Binding again works only while no other gesture has this swipe.
  if [[ $(hyprctl eval 'assert(hl.plugin.liftoff.bind(3))') == ok ]]; then follow=yes; else follow=no; fi
  echo "Ready. Swipe up with three fingers. Follows your fingers: $follow"
  ;;
off)
  omarchy-shell shell hide "$id" >/dev/null || true
  rm -f "$toggle"
  unload
  hyprctl reload >/dev/null
  omarchy plugin disable "$id" || true
  clear_copy
  omarchy-shell shell rescanPlugins >/dev/null
  echo "Liftoff is off and three fingers up opens the console again."
  ;;
*) echo "Usage: tools/try.sh on|off"; exit 1 ;;
esac
