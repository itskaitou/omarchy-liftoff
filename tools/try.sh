#!/bin/bash
# Try Liftoff on this desktop without touching any Hyprland config.
#   tools/try.sh on    three fingers up opens the overview
#   tools/try.sh off   puts everything back
# A Hyprland config reload also gives the swipe back to Omarchy.
set -euo pipefail

id=itskaitou.liftoff
repo=$(dirname "$(dirname "$(realpath "$0")")")
target="$HOME/.config/omarchy/plugins/$id"
lib="${XDG_DATA_HOME:-$HOME/.local/share}/liftoff/liftoff.so"
mark=.liftoff-try

lua() { hyprctl eval "$1"; }
unset_up='pcall(hl.gesture, { fingers = 3, direction = "up", action = "unset" })'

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
  # The overview starts out looking like the desktop, so a fade would only
  # hide the first part of the motion.
  lua 'hl.layer_rule({ match = { namespace = "^liftoff$" }, no_anim = true, animation = "none" })' >/dev/null

  unload
  follow=no
  if [[ -f $repo/build/liftoff.so ]]; then
    install -m755 "$repo/build/liftoff.so" "$lib" # a fresh file, never one in use
    loaded=$(hyprctl plugin load "$lib") || true
    if [[ $loaded == ok && $(lua "$unset_up; assert(hl.plugin.liftoff.bind(3))") == ok ]]; then follow=yes
    else echo "Finger tracking is not available: $loaded"; unload; fi
  fi
  if [[ $follow == no ]]; then
    lua "$unset_up; hl.gesture({ fingers = 3, direction = \"up\", action = function() hl.dispatch(hl.dsp.global(\"liftoff:toggle\")) end })"
  fi
  echo "Ready. Swipe up with three fingers. Follows your fingers: $follow"
  ;;
off)
  omarchy-shell shell hide "$id" >/dev/null || true
  unload
  lua "$unset_up; hl.gesture({ fingers = 3, direction = \"up\", action = \"special\", workspace_name = \"qconsole\" })"
  omarchy plugin disable "$id" || true
  clear_copy
  omarchy-shell shell rescanPlugins >/dev/null
  echo "Liftoff is off and three fingers up opens the console again."
  ;;
*) echo "Usage: tools/try.sh on|off"; exit 1 ;;
esac
