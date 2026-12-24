#!/bin/bash
# For working on Liftoff: puts the last commit on this desktop, or takes it off.
# LIFTOFF_TIMING=1 logs where each opening spends its time.
set -euo pipefail

id=itskaitou.liftoff
repo=$(dirname "$(dirname "$(realpath "$0")")")
target="$HOME/.config/omarchy/plugins/$id"
mark=.liftoff-try

clear_copy() {
  [[ -e $target ]] || return 0
  [[ -f $target/$mark ]] || { echo "$target is not a trial copy, leaving it alone."; exit 1; }
  rm -rf "$target"
}

case "${1:-}" in
on)
  clear_copy
  # The shell caches code by path and has no working way to drop it, so every
  # copy gets a path of its own.
  run="run-$(date +%s)"
  mkdir -p "$target/$run"
  touch "$target/$mark"
  git -C "$repo" archive HEAD | tar -x -C "$target/$run"
  [[ -z ${LIFTOFF_TIMING:-} ]] || sed -i 's/bool timing: false/bool timing: true/' "$target/$run/Liftoff.qml"
  jq --arg run "$run" '.entryPoints.overlay = $run + "/" + .entryPoints.overlay' "$repo/manifest.json" >"$target/manifest.json"
  omarchy-shell shell rescanPlugins >/dev/null
  sleep 1
  omarchy plugin enable "$id"
  "$target/$run/setup.sh" on
  ;;
off)
  omarchy-shell shell hide "$id" >/dev/null || true
  "$repo/setup.sh" off
  omarchy plugin disable "$id" || true
  clear_copy
  omarchy-shell shell rescanPlugins >/dev/null
  echo "Liftoff is off."
  ;;
*) echo "Usage: tools/try.sh on|off"; exit 1 ;;
esac
