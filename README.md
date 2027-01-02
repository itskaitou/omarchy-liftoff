<p align="center">
  <img src="assets/hero.webp" alt="Liftoff: every window on every workspace, one swipe away">
</p>

A live window overview for [Omarchy](https://omarchy.org). Swipe up with three fingers and your desktop lifts away under them, to show every window on every workspace. Click one and you are there.

It is drawn in your own theme, font and wallpaper, and works with the keyboard too.

<p align="center">
  <img src="assets/demo.webp" alt="The trackpad gestures as they happen: three fingers up to see every window, a click to go to one, a drag to put a window beside another, three fingers down to go back">
</p>

## Install

```bash
omarchy plugin add https://github.com/itskaitou/omarchy-liftoff.git --enable
~/.config/omarchy/plugins/itskaitou.liftoff/setup.sh on
```

`setup.sh` builds a small Hyprland plugin (it needs `cmake` and a C++ compiler) and gives it the three-finger swipe up. On a stock Omarchy that swipe opens the console, which stays on `Super + backtick`. None of your Hyprland config is edited, and `setup.sh off` gives the swipe back to whatever had it. If the plugin cannot be built, the swipe still opens the overview, in one motion.

### No trackpad?

Open it with a key or a mouse button instead. Put either line, or both, in `~/.config/hypr/bindings.lua`:

```lua
o.bind("SUPER + D", "Liftoff", hl.dsp.global("liftoff:toggle"))
o.bind("SUPER + mouse:274", "Liftoff", hl.dsp.global("liftoff:toggle"))
```

The first is `Super + D`, the second is `Super` and a middle click. Do the same again to close it. With it open, the mouse wheel moves sideways a column at a time.

## Use

| In the overview | |
|---|---|
| Click a window | go to it |
| Drag a window | move it to another workspace, onto the side of a tile you drop it on, or beside another tile on its own. Between two, it gets a new one there; on the + or anywhere else, one at the end; on a number along the top, that one |
| Drag a workspace | by the title bar that comes up when you point above it, or its wallpaper: swap it with another, or drop it on a number along the top to give it that one. On the **S** before the numbers, all its windows go to the scratchpad |
| Two fingers up on a workspace | close everything on it, as does × on its title bar |
| `Super + W` | close the window you point at |
| `Super + Shift + 1` to `0` | move the window you point at to that workspace |
| Two fingers sideways | go along a column at a time, with more workspaces than fit |
| Double-click a title bar, or `F2` | name the workspace. Enter keeps it, Esc does not |
| The bookmark on a title bar | save the workspace, to open it again another day |
| **S**, before the numbers | your scratchpad. Point at it to see what is in it, and click a window to have it in front of you. Drag a window onto it to put it away, and out of it to have it back on a workspace |
| Type | find a window, or a workspace by its name; Enter goes there. A saved one that is not open turns up too, and so do your sessions. Enter opens it: it takes its place among the others, its windows appear once they are all there, and you land on it. Esc meanwhile, and you stay where you are |
| **Saved**, bottom right | what you have saved: your last session, your sessions, and single workspaces. Point at one to see what is in it, click it to open it |
| Arrows, Enter | choose with the keyboard |
| Click a number along the top, or `1` to `9` | go to that workspace, empty or not |
| Swipe down, Esc | go back |

### Scratchpad

What is in Omarchy's scratchpad (`Super + S`) lives at the top, in the **S** before the numbers, with the icons of its windows. Point at it and they come down, live like all the others; click it and they stay down until you click elsewhere. With more than fit, scroll sideways. It is there when it is empty too: take hold of a window and it lights up for you to drop it in.

A whole workspace goes in the same way: drop it on the **S**, and its windows join what is there. To take everything out again, drag the bar that says Scratchpad onto a workspace, between two, onto the + or a number.

A click on a window in it opens the scratchpad over the workspace you are on, with that window in focus. Typing finds what is in there as well. The scratchpad never counts as a workspace: it has no number or name, and swapping and closing gaps go past it. Omarchy's console, on `Super + backtick`, is left out.

### Workspace names

A name stands beside the number in Grid and Strip; in Spread you can still search for it. It goes along when you rearrange workspaces, and goes away once the last window on it does. Hyprland's own workspace names, and your bar, are left as they are.

### Saved workspaces

Point above a workspace and click the bookmark. Its apps, the folders your terminals are in and the way it is all laid out are saved under its name. Close everything, log out, and when you need it again, swipe up, type the name and press Enter.

```bash
liftoff save 3 --as "Trading"          # or `liftoff save`, for the one in front
liftoff open trading                   # opens all of it, or goes there if it is open
liftoff saved                          # what you have; `liftoff saved rm trading` forgets one
```

`liftoff open` shows you where it goes: the overview comes up, the workspace appears in it, and you land on it. Esc or a click elsewhere, and it is finished without you. `--background` leaves you where you are, and shows nothing of it. `--instant` leaves only the overview out. With something fullscreen in front, the overview stays out of the way.

Each is a small file in `~/.config/omarchy/liftoff/workspaces/` that you, or your agent, can edit or write from nothing: `liftoff help save` has the format. A few things to know:

- A browser window is saved without its address, which cannot be seen from outside. Fill in `"url"` once and it opens right there. Web apps have theirs already.
- Terminals open in their folder. An editor comes back with its files, and so do the likes of lazygit and chats with coding agents (below); other commands are not run again.
- What was in a window, such as unsaved text or a shell's history, is not saved. Nor is anything that looks like a password or a token.
- Putting windows in their places needs the Hyprland plugin and the dwindle layout.

### Sessions

A session is all your workspaces at once: names, windows, folders and layout, and what is in the scratchpad.

**After a restart**, open the overview on the empty desktop and click *Restore last session*. Everything takes its place again. Liftoff keeps your last session by itself while you work. *On login* in Preferences says what to do with it: **Ask** offers it, **Auto** brings it back by itself, **Off** does not keep it at all.

**To switch between setups**, open *Saved*, bottom right, and click *Save all*. Give it a name, such as "Work", and it is in the list. Click it to open it beside what is open now; workspaces of it that are open already stay as they are. *Replace*, when you point at it, closes everything else first.

```bash
liftoff session restore                    # what was open before the last logout
liftoff session save "Work"                # every workspace, as it is now
liftoff session open work --background     # you stay where you are
liftoff session open work --replace        # closes everything else first
liftoff sessions                           # all of them
```

Sessions are files as well, in `~/.config/omarchy/liftoff/sessions/`. What is and is not saved of a window is the same as above.

### Chats in terminals

A terminal with `claude`, `codex`, `omp`, `pi`, `opencode`, `gemini` or `aider` in it opens on its chat again. Which chat that is, is known if it was started with its id or has its session file open. Otherwise the last one in that folder opens, and `liftoff save` tells you so. Two of the same in one folder then open the same chat.

For any other program, put a file in `~/.config/omarchy/liftoff/tuis.d/`, such as `my-tui.json`. It goes before what is built in, so you can change that too:

```json
{
  "match": "my-tui",
  "id_flags": ["--resume", "-r"],
  "fd_regex": "/sessions/([A-Za-z0-9_-]+)\\.jsonl$",
  "resume": ["my-tui", "--resume", "{id}"],
  "continue": ["my-tui", "--continue"]
}
```

**If you make one of these programs**, it can say itself where it is, and is then right after a change of chat as well. While it runs, keep the command that comes back to this chat in `$XDG_RUNTIME_DIR/liftoff/resume/<pid>`. In a shell:

```bash
d="$XDG_RUNTIME_DIR/liftoff/resume"; mkdir -p "$d"
echo '{"cmd": ["my-tui", "--resume", "42"], "cwd": "/home/me/project"}' > "$d/.$$" && mv "$d/.$$" "$d/$$"
trap 'rm -f "$d/$$"' EXIT
```

Write it again when the chat changes. `cwd` can be left out. Liftoff only reads the file, takes out what looks like a secret, and runs the command when you open the workspace.

## From the command line

`setup.sh on` also adds a `liftoff` command. `liftoff help` has all of it on one screen, `liftoff help apply` and so on the rest.

```bash
liftoff state                          # every workspace and window
liftoff name 1 "Trading"               # shows in the overview at once
liftoff focus trading
liftoff move spotify 4                 # see it go, and land where you were
liftoff move spotify scratchpad        # put away; `liftoff focus scratchpad` opens it
liftoff swap 2 5                       # names go along
liftoff compact                        # 1, 4, 7 become 1, 2, 3
liftoff undo                           # the last swap, compact or apply
liftoff open trading                   # a saved workspace, windows and all
liftoff session restore                # all of what was open before the last logout
```

What moves, swaps, names or takes back shows itself: the overview comes up, every window glides to its new place, and you land in the window you were in, wherever that went. Esc or a click elsewhere, and you go there instead. `--background` or `--instant` does it without any of that, and so does something fullscreen in front.

Everything takes `--json`. It needs Python 3, and nothing beyond that.

## Tidy up with your agent

Ask a coding agent to tidy your workspaces, and it can sort the windows and name the workspaces the way you like it. [`skill/SKILL.md`](skill/SKILL.md) tells it how. For Claude Code:

```bash
mkdir -p ~/.claude/skills && ln -s ~/.config/omarchy/plugins/itskaitou.liftoff/skill ~/.claude/skills/liftoff
```

Other agents have a skills folder of their own, or just tell yours to run `liftoff help`. The first time it asks you a few questions and writes down your rules in `~/.config/omarchy/liftoff-tidy/default.md`, which you can edit. You see it happen from above, and `liftoff undo` puts everything back, the same way.

Liftoff needs nothing else for this. If you have [oma-use](https://github.com/itskaitou/oma-use) as well, Liftoff finds it by itself, and your agent can also say how the tiles of a workspace are laid out: columns, stacks, groups, and how much room each gets. `"0xA:2 | 0xB/0xC"` is one window on two thirds and two above each other on the rest. It is part of the same `liftoff apply`, falls into place in a single frame, and you see it in the same show. `liftoff undo` brings windows back to their workspaces, but not to how the tiles were split.

An agent that tidies gets to see your window titles and the folders your terminals are in.

### Tidy templates

One set of rules does not fit every day. A template is a short file for one way of working: "tidy up for writing". Three come with Liftoff:

| | |
|---|---|
| `by-project` | a workspace for each project, with its terminals, editor and browser windows |
| `by-app` | code, web, comms and media each have their own |
| `focus` | what you are working on in front, chat and media at the far end |

Your own go next to your rules, as `~/.config/omarchy/liftoff-tidy/writing.md` and so on, in plain words. Or arrange your desktop the way you like it and tell your agent to save that as a template. One with the name of a built-in takes its place. `liftoff tidy templates` lists them all, and your rules in `default.md` hold with any of them. Rules in the older `~/.config/omarchy/liftoff-tidy.md` still work.

## Make it yours

**Preferences**, bottom right, has three views, following your fingers or snapping open, how far your fingers travel, window names on or off, and what to do with your last session on login.

| Grid | Strip | Spread |
|---|---|---|
| ![Grid](assets/grid.webp) | ![Strip](assets/strip.webp) | ![Spread](assets/spread.webp) |
| Every workspace, side by side | This workspace large, the rest above | Every window on its own |

## Good to know

- Pictures of your windows stay in memory and are never saved or sent anywhere. What *Saved* shows of a workspace is drawn from its file: the layout, icons and titles.
- Workspace names, and the last 20 you typed, are in `~/.local/state/omarchy/liftoff-workspaces.json`. They last until you log out, like the windows.
- Your last session, with the apps, folders and window titles in it, is in `~/.local/state/omarchy/liftoff-last-session.json`, for you alone to read. With *On login* on Off it is not kept.
- A click on a title bar goes to that workspace after a short moment, in case it is half of a double click. A click below it goes at once.
- It stands by, unseen, so a swipe starts at once. That costs graphics memory and no CPU, and it steps aside while something is fullscreen.
- Not used for five minutes, it gives that memory back, and the next swipe starts a little later. With 12 GB of memory or less that is after one minute, with 6 GB or less right away. `"standby"` in `~/.config/omarchy/liftoff.json` is after how many minutes: `0` for right away, `"always"` for never.
- `"icons": "normal"` (the default) keeps the standard icons and agent title diamonds. Set `"icons": "themed"` in the same file for Omarchy icons and titles without `◆` or `◇`. Changes take effect without restarting the shell.
- With 6 GB of memory or less, only the workspace you point at is live, and the others show how they were when you swiped up. `"live"` in the same file decides it for any computer: `"all"` or `"pointed"`.
- `"motion"` in the same file is `"normal"` by default; `"snappy"` uses faster springs, a shorter snap threshold and a shorter *Short* finger travel.
- The Hyprland plugin only fits the Hyprland it was built for. After an update it is built again at the next login.
- After `omarchy plugin update`, log out and in to get the new version.
- Windows are asked to close, so one with unsaved work can still ask you first. Then it comes back, says that it asked to stay open, and you land right on its question. Not if you went elsewhere meanwhile.
- `Super + W` and `Super + Shift +` a number are whatever keys do that for you. In the overview they need the Hyprland plugin.
- Dropping a window on a certain side of a tile is for the dwindle layout, and needs the Hyprland plugin. Without it the window goes wherever Hyprland puts it.
- `Super` + drag works too, the way it does on the desktop. That also needs the Hyprland plugin.
- Without the Hyprland plugin, a window that closes by itself at the wrong moment while the overview is up can take the shell down with it, because of a fault in Hyprland. And what you type the moment you land can go to the window under the pointer first. The plugin mends both.
- It opens on the screen in use and shows that screen's workspaces.
- The numbers along the top look like your bar: solid, glassy or clear, whichever `omarchy bar background` says. Their text changes color where it could not be read otherwise.
- Tested on Hyprland 0.57.2.

## Remove

```bash
~/.config/omarchy/plugins/itskaitou.liftoff/setup.sh off
omarchy plugin remove itskaitou.liftoff
```

## Work on it

`tools/try.sh on` puts the last commit on your desktop, `off` takes it away.

```bash
node --test tests/*.test.mjs
cmake -S native -B build && cmake --build build && ctest --test-dir build
```

MIT licensed. The pictures show the Pistachio theme, and a wallpaper from Omarchy's Tokyo Night.
