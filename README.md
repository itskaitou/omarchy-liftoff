# Liftoff

Every workspace at a glance: a live window overview for [Omarchy](https://omarchy.org), drawn in your own theme.

Early work in progress.

- `native/`: an optional Hyprland plugin that lets the overview follow your fingers during a swipe. Without it, a swipe opens the overview in one quick motion.

## Building the Hyprland plugin

```bash
cmake -S native -B build && cmake --build build
ctest --test-dir build
```

It must be rebuilt after every Hyprland update, and refuses to load into a version it was not built for.
