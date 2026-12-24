#!/bin/bash
# Loads the Hyprland plugin and hands it the swipe. Runs at login. A plugin only
# fits the Hyprland it was built for, so after an update it is built again.
#   load.sh swipe    only set the swipe, with whatever is loaded
#   load.sh unload   take the plugin out
# Hyprland can hold on to a plugin file after unloading it, and loading another
# under the same name then brings the old one back. So every build has a name of
# its own, and `loaded` says which one is in.
set -uo pipefail
cd "$(dirname "$(realpath "$0")")" || exit 1
exec 9>"${XDG_RUNTIME_DIR:-/tmp}/liftoff-load.lock"
flock 9
shopt -s nullglob

loaded() { hyprctl plugin list | grep -q "^Plugin liftoff "; }
load() {
  local so=(liftoff-*.so)
  ((${#so[@]})) && [[ $(hyprctl plugin load "$PWD/${so[-1]}") == ok ]] && echo "${so[-1]}" >loaded
}
build() {
  local out so
  so="liftoff-$(date +%s%N).so"
  out=$(mktemp -d "$PWD/build.XXXXXX") || return 1
  { cmake -S native -B "$out" && cmake --build "$out" --target liftoff; } >build.log 2>&1 &&
    rm -f liftoff-*.so && install -m755 "$out/liftoff.so" "$so"
  local ok=$?
  rm -rf "$out"
  return $ok
}
unload() {
  local so
  for so in $(cat loaded 2>/dev/null) liftoff-*.so liftoff.so; do
    loaded || break
    hyprctl plugin unload "$PWD/$so" >/dev/null
  done
  rm -f loaded
  ! loaded
}

# Without the plugin the swipe opens the overview in one motion.
plain() {
  hyprctl eval 'hl.gesture({ fingers = 3, direction = "up", action = "unset" })' >/dev/null # there may be none
  hyprctl eval 'hl.gesture({ fingers = 3, direction = "up", action = function() hl.dispatch(hl.dsp.global("liftoff:toggle")) end })' >/dev/null
}

if [[ ${1:-} == unload ]]; then unload; exit; fi
if ! loaded; then
  if [[ ${1:-} == swipe ]]; then plain; exit; fi # after a config reload: only the swipe
  load || { build && load; } || { plain; exit 1; }
fi
[[ $(hyprctl eval 'assert(hl.plugin.liftoff.bind(3))') == ok ]]
