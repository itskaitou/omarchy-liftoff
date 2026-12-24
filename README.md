# Liftoff

Every workspace at a glance: a live window overview for [Omarchy](https://omarchy.org), drawn in your own theme and font.

Swipe up with three fingers. The overview follows your fingers, shows every window on every workspace live, and takes you to the one you click.

## Install

```bash
omarchy plugin add https://github.com/itskaitou/omarchy-liftoff.git --enable
~/.config/omarchy/plugins/itskaitou.liftoff/setup.sh on
```

`setup.sh` builds a small Hyprland plugin (it needs `cmake` and a C++ compiler) and gives it the three-finger swipe up. That swipe normally opens Omarchy's console, which stays on `Super + backtick`. None of your own config files are edited. If the plugin cannot be built, the swipe still opens the overview, in one motion.

## Use

| In the overview | |
|---|---|
| Click a window | go to it |
| Drag a window | move it to another workspace, or onto + for a new one |
| Type | find a window, Enter goes to it |
| Arrows, Enter | choose with the keyboard |
| `1` to `9` | go to that workspace |
| Swipe down, Esc | go back |

**Preferences**, bottom right: grid, strip or spread; follow the fingers or snap; how far the fingers travel; window names.

To open it with a key instead, bind `hl.dsp.global("liftoff:toggle")`.

## Good to know

- Pictures of your windows stay in memory and are never saved or sent anywhere.
- It stands by, unseen, so a swipe starts at once. That costs some memory and no CPU, and it steps aside for fullscreen windows.
- The Hyprland plugin only fits the Hyprland it was built for. After an update it is built again at the next login.
- After `omarchy plugin update`, log out and in to get the new version.
- Tested on Hyprland 0.57.2 with one screen. Several screens are untested.

## Remove

```bash
~/.config/omarchy/plugins/itskaitou.liftoff/setup.sh off
omarchy plugin remove itskaitou.liftoff
```

## Work on it

`tools/try.sh on` puts the last commit on your desktop, `off` takes it away.

```bash
node --test tests/lib.test.mjs
cmake -S native -B build && cmake --build build && ctest --test-dir build
```

MIT licensed.
