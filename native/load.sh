#!/bin/bash
# Loads the Hyprland plugin and hands it the swipe. Runs at login. A plugin only
# fits the Hyprland it was built for, so after an update it is built again.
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

if ! hyprctl plugin list | grep -q "^Plugin liftoff "; then
  load || { build && load; } || exit 1
fi
[[ $(hyprctl eval 'pcall(hl.gesture, { fingers = 3, direction = "up", action = "unset" }); assert(hl.plugin.liftoff.bind(3))') == ok ]]
