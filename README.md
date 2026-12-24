# Liftoff

Every workspace at a glance: a live window overview for [Omarchy](https://omarchy.org), drawn in your own theme.

Early work in progress.

- `native/`: an optional Hyprland plugin that lets the overview follow your fingers during a swipe. Without it, a swipe opens the overview in one quick motion.

## Trying it

```bash
tools/try.sh on    # three fingers up opens the overview
tools/try.sh off   # puts everything back
```

This edits none of your Hyprland config. Build the Hyprland plugin first if you want the overview to follow your fingers.

| In the overview | |
|---|---|
| Click a window | go to it |
| Drag a window | move it to another workspace |
| Type | find a window, Enter goes to it |
| Arrows, Enter | choose with the keyboard |
| `1` to `9` | go to that workspace |
| Swipe down, Esc | go back |

## Building the Hyprland plugin

```bash
cmake -S native -B build && cmake --build build
ctest --test-dir build
```

It must be rebuilt after every Hyprland update, and refuses to load into a version it was not built for.
