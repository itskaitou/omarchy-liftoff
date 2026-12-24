#!/bin/bash
# Loads the Hyprland plugin and hands it the swipe. Runs at login. A plugin only
# fits the Hyprland it was built for, so after an update it is built again.
#   load.sh swipe   only set the swipe, with whatever is loaded
set -uo pipefail
cd "$(dirname "$(realpath "$0")")" || exit 1
exec 9>"${XDG_RUNTIME_DIR:-/tmp}/liftoff-load.lock"
flock 9

load() { [[ -f liftoff.so ]] && [[ $(hyprctl plugin load "$PWD/liftoff.so") == ok ]]; }
build() {
  local out
  out=$(mktemp -d "$PWD/build.XXXXXX") || return 1
  { cmake -S native -B "$out" && cmake --build "$out" --target liftoff; } >build.log 2>&1 &&
    install -m755 "$out/liftoff.so" liftoff.so # a fresh file, never one in use
  local ok=$?
  rm -rf "$out"
  return $ok
}

loaded() { hyprctl plugin list | grep -q "^Plugin liftoff "; }

# Without the plugin the swipe opens the overview in one motion.
plain() {
  hyprctl eval 'hl.gesture({ fingers = 3, direction = "up", action = "unset" })' >/dev/null # there may be none
  hyprctl eval 'hl.gesture({ fingers = 3, direction = "up", action = function() hl.dispatch(hl.dsp.global("liftoff:toggle")) end })' >/dev/null
}

if ! loaded; then
  if [[ ${1:-} == swipe ]]; then plain; exit; fi # after a config reload: only the swipe
  load || { build && load; } || { plain; exit 1; }
fi
[[ $(hyprctl eval 'assert(hl.plugin.liftoff.bind(3))') == ok ]]
