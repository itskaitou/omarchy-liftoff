#!/usr/bin/env python3
"""liftoff: see, name and arrange Omarchy workspaces from the command line.

Python's standard library and Hyprland, nothing else. With oma-use there as well, a plan can
also say how the tiles of a workspace are laid out. Workspace names live in the
file the overview watches (lib/Names.js has the same rules), so what is named here
shows there at once, and Hyprland's own workspace names are left alone.
"""
import contextlib
import datetime
import difflib
import fcntl
import json
import os
import queue
import re
import shlex
import shutil
import signal
import socket
import stat
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse

HOME = os.path.expanduser("~")
STATE = os.path.join(os.environ.get("XDG_STATE_HOME") or HOME + "/.local/state", "omarchy")
CONFIG = os.path.join(os.environ.get("XDG_CONFIG_HOME") or HOME + "/.config", "omarchy")
NAMES = os.path.join(STATE, "liftoff-workspaces.json")
UNDO = os.path.join(STATE, "liftoff-undo.json")
TIDY = os.path.join(CONFIG, "liftoff-tidy")
RULES = os.path.join(TIDY, "default.md")
OLD_RULES = os.path.join(CONFIG, "liftoff-tidy.md")
SAVED = os.path.join(CONFIG, "liftoff", "workspaces")
SESSIONS = os.path.join(CONFIG, "liftoff", "sessions")
LAST = os.path.join(STATE, "liftoff-last-session.json")
CHATS = os.path.join(CONFIG, "liftoff", "tuis.d")
LONGEST = 40
OMA_USE = "https://github.com/itskaitou/oma-use"
SIDES = {"left": "l", "right": "r", "top": "u", "bottom": "d", "l": "l", "r": "r", "u": "u", "d": "d", "up": "u", "down": "d"}
PAD, SPECIAL = 0, "special:scratchpad"  # the scratchpad among the numbers of workspaces, and what Hyprland calls it
SAID = {"l": "left", "r": "right", "u": "top", "d": "bottom"}


class Oops(Exception):
    """Something to tell the user; code 2 is a mistake in the command itself."""

    def __init__(self, text, code=1):
        super().__init__(text)
        self.code = code


class Failed(Exception):
    """It has been said already."""


# ---- help

HELP = """liftoff: see, name and arrange your workspaces

Observe
  liftoff state [--json]                  every monitor, workspace and window
  liftoff focus <ws|name|window>          go there: Trading, or scratchpad
  liftoff toggle                          open or close the overview

Name
  liftoff name 1 "Trading"                name a workspace
  liftoff name --current "Trading"        the one in front
  liftoff name 1 --clear                  take the name away
  liftoff name --batch 1=Trading 2=Comms  several at once

Arrange
  liftoff move <window> <ws>              move a window, or put it on the scratchpad
  liftoff move <window> <ws> --beside <window> --side left
  liftoff swap 2 5                        two workspaces trade numbers, names too
  liftoff compact [--dry-run]             close the gaps: 1, 4, 7 become 1, 2, 3

Save
  liftoff save [ws] [--as "Trading"]      keep its apps, folders and layout
  liftoff open trading [--background]     all of it again; you go along, or stay put
  liftoff saved [show|rm <name>]          what you have saved
  liftoff session save "Work"             all workspaces at once
  liftoff session open work [--replace]   they join what is open, or take its place
  liftoff session restore                 what was open before the last logout
  liftoff sessions [show|rm <name>]       the sessions you have

Tidy & Undo
  liftoff tidy context [--template focus] --json   all an agent needs to plan a tidy
  liftoff tidy templates                  ways to arrange: by-project, by-app, focus
  liftoff tidy rules [template]           how you like things arranged
  liftoff apply [--dry-run] plan.json     a whole plan in one go (- is stdin)
  liftoff undo [--dry-run]                take back the last apply, compact or swap

The overview shows what is moved, named or taken back, and you land in the window
you were in. With --background nothing of that is seen.

<ws> is a number or a name, or scratchpad for a window. <window> is an address from
`liftoff state`, or part of a title or app only one has. All take --json.
More, with examples: liftoff help <command>"""

SCHEMA = {
    "type": "object",
    "additionalProperties": False,
    "properties": {
        "swaps": {
            "description": "Done first. Pairs of workspaces that trade numbers, windows, layout and names included. A free number is fine.",
            "type": "array",
            "items": {"type": "array", "items": {"type": "integer", "minimum": 1}, "minItems": 2, "maxItems": 2},
        },
        "moves": {
            "description": "Done next, in order. Workspace numbers are those after the swaps.",
            "type": "array",
            "items": {
                "type": "object",
                "additionalProperties": False,
                "required": ["window", "workspace"],
                "properties": {
                    "window": {"type": "string", "description": "address from `liftoff state --json`"},
                    "workspace": {"description": "a number, or \"scratchpad\", from which windows are moved like from any other", "oneOf": [{"type": "integer", "minimum": 1}, {"const": "scratchpad"}]},
                    "beside": {"type": "string", "description": "address of a tile on that workspace to share the space of"},
                    "side": {"enum": ["left", "right", "top", "bottom"], "description": "of that tile; right if left out"},
                },
            },
        },
        "layouts": {
            "description": "Done after the moves; needs oma-use (`oma_use` in `liftoff tidy context --json`). Workspace number to how its tiles are laid out: | puts columns side by side, / stacks, ( ) groups, :2 is a weight. All tiles that will be on that workspace have to be in it, or `rest` for those not named. A window that is elsewhere is moved there, a floating one becomes a tile.",
            "type": "object",
            "additionalProperties": {"type": "string", "minLength": 1, "description": "like \"0x55d0c0ffee10:2 | 0x55d0c0ffee20/0x55d0c0ffee30\""},
        },
        "names": {
            "description": "Done last. Workspace number to name (40 characters at most), or null to clear. Those left out keep theirs. A workspace that ends up empty loses its name.",
            "type": "object",
            "additionalProperties": {"type": ["string", "null"], "maxLength": LONGEST},
        },
    },
}
EXAMPLE = {
    "moves": [
        {"window": "0x55d0c0ffee10", "workspace": 1},
        {"window": "0x55d0c0ffee20", "workspace": 1, "beside": "0x55d0c0ffee10", "side": "right"},
    ],
    "names": {"1": "Trading", "2": None},
}
LAID_OUT = {"moves": [{"window": "0x55d0c0ffee10", "workspace": 1}], "layouts": {"1": "0x55d0c0ffee10:2 | 0x55d0c0ffee20/0x55d0c0ffee30"}}
LAYOUTS_HINT = ("oma-use is installed: put \"layouts\" in the plan to say how the tiles of a workspace are laid out, {\"<ws>\": \"<layout>\"}. "
                "| puts columns side by side, / stacks, ( ) groups, :2 is a weight: \"0xA:2 | 0xB/0xC\" is A on two thirds, B above C on the rest. "
                "Name every tile that will be there, or use `rest`.")

TOPICS = {
    "help": "liftoff help [command]\n\nThe overview of commands, or all about one of them.",
    "state": """liftoff state [--json]

Every monitor, workspace and window, and what is on the scratchpad.

  liftoff state
  liftoff state --json | jq '.workspaces[] | {id, name, windows}'

JSON:
  monitors[]    name, focused, active_workspace, width, height, scale
  workspaces[]  id, monitor, slot (1 to 10 on its monitor), name or null, active, windows (how many)
  windows[]     address, class, title, workspace (or "scratchpad"), monitor, x, y, width, height, floating, fullscreen,
                focused, pid, cwd (where a terminal is, when that can be told, or null),
                group (addresses of the tabs it shares a place with; they move together)
  scratchpad    windows (how many), monitor (where it is, or was last), open (it is in front there).
                It is not among the workspaces: it has no number
  tiles_beside  whether --beside can work: the Hyprland plugin is loaded""",
    "name": """liftoff name <ws> "<name>"
liftoff name <ws> --clear
liftoff name <ws>                       print it
liftoff name --current "<name>"
liftoff name --batch 1=Trading 2=Comms  an empty value clears
liftoff name --stdin                    JSON: {"1": "Trading", "2": null}

A name shows in the overview at once. It stays with its workspace when that is
moved, and goes when its last window does. 40 characters at most.
The overview comes up to show a new one, unless you say --background (-b) or --instant.

  liftoff name 3 "Client work"
  liftoff name --batch 1=Trading "2=Client work" 3=""
  echo '{"1": "Trading"}' | liftoff name --stdin""",
    "move": """liftoff move <window> <ws> [--beside <window> [--side left|right|top|bottom]]
                           [--background] [--dry-run]

Moves a window. The overview comes up to show it, and you land in the window you were in,
also if that is the one that moved. With --background (-b, or --instant) nothing is shown, and
you, the keyboard and the pointer stay where you are. With --beside it takes that half of the
other tile (right, unless you say): that needs Liftoff's Hyprland plugin and the dwindle
layout, and otherwise the window goes where Hyprland puts it.

The scratchpad takes windows too: they wait there, over any workspace, until you press
Super + S. From there a window is moved to a workspace like any other.

  liftoff move 0x55d0c0ffee10 3
  liftoff move spotify scratchpad
  liftoff move active 3                 the window with the keyboard
  liftoff move spotify Music
  liftoff move 0x55d0c0ffee10 3 --beside 0x55d0c0ffee20 --side left""",
    "swap": """liftoff swap <ws> <ws> [--background] [--dry-run]

Two workspaces trade numbers, with all that is on them, as it was arranged, and their
names. If one number is free, the other simply takes it. `liftoff undo` takes it back.
The overview comes up to show it, unless you say --background (-b) or --instant.

  liftoff swap 2 5
  liftoff swap Trading 1""",
    "focus": """liftoff focus <ws|name|window>
liftoff focus scratchpad [<window>]

Goes to a workspace by number or name, whole or in part, or to a window. The pointer stays.
The scratchpad comes up over where you are, on the window last used there or the one you say.
If it is up already it stays: this never puts it away.

  liftoff focus 3
  liftoff focus trad
  liftoff focus 0x55d0c0ffee10""",
    "compact": """liftoff compact [--monitor NAME] [--background] [--dry-run]

Closes the gaps in the numbers: 1, 4, 7 become 1, 2, 3, in the same order and with their
names, on every monitor or just one. `liftoff undo` takes it back.
The overview comes up to show it, unless you say --background (-b) or --instant.

  liftoff compact --dry-run
  liftoff compact --monitor eDP-1""",
    "apply": """liftoff apply [--background | --instant] [--dry-run] [plan.json | -]

Does a whole plan in one go: swaps, moves, layouts, then names. Without a file it is read from
stdin. The plan is checked before anything happens, and what was where is kept first, so
`liftoff undo` can bring it back. --dry-run only says what would change.

The overview comes up to show it: how things are, every window on its way to its new place,
how they are now, and down into the window you were in, wherever that went. Esc, or a click
on something else, and you go there instead; the plan is carried out all the same.

  --background  nothing of it is seen, and you stay where you are. Also -b, or --instant

"workspace": "scratchpad" in a move puts the window there. The scratchpad has no number, so
it is not swapped, named or laid out.

Layouts say how the tiles of a workspace are laid out. They need oma-use:
""" + OMA_USE + """
  0xA:2 | 0xB/0xC    columns: A on two thirds, B above C on the rest
  (0xA | 0xB) / 0xC  A and B side by side, C below both
  0xA | rest         A, and all others there in a stack
`liftoff undo` brings windows back to their workspaces, and floating ones to where they were, but not to
how the tiles were split. Windows that share a place as tabs are one tile: name one of them, or `rest`.

With something fullscreen in front the overview stays away. JSON: changed, swaps[], moves[],
layouts[] (arranged is false, with error, if one could not be), names[], shown (the overview
showed it), in_front (and you landed in your window; false if you went elsewhere, or nothing
was shown)

  liftoff apply --dry-run plan.json
  echo '{"names": {"1": "Trading"}}' | liftoff apply

Example:
""" + json.dumps(EXAMPLE, indent=2) + """

With a layout:
""" + json.dumps(LAID_OUT, indent=2) + """

JSON Schema:
""" + json.dumps(SCHEMA, indent=2),
    "undo": """liftoff undo [--background | --instant] [--dry-run]

Puts every window back on the workspace it was on before the last apply, compact or swap,
and the names back as they were. Windows opened since stay where they are. Where tiles sat
within a workspace is not kept. It goes back one step, and not across a logout.
The overview comes up to show it, unless you say --background (-b) or --instant.""",
    "save": """liftoff save [ws] [--as "<name>"] [--force] [--dry-run]

Keeps a workspace, the one in front unless you say, to open again another day: which apps,
the folders of terminals, the addresses of web apps, and where each window sits. Under its
name, or the one you give with --as, which an unnamed workspace then gets too. Saving the
same name again replaces it. Two names that come to the same file need --force.

  liftoff save
  liftoff save 3 --as "Morning trading"

It goes in """ + SAVED.replace(HOME, "~") + """/<slug>.json, which you can
edit or write yourself:

  {
    "name": "Trading",
    "layout": {
      "split": "h", "ratio": 0.6,
      "a": {"kind": "webapp", "url": "https://example.com/charts"},
      "b": {"split": "v", "ratio": 0.5,
            "a": {"kind": "terminal", "cwd": "~/Projects/bot", "cmd": ["nvim", "main.py"]},
            "b": {"kind": "browser", "url": "https://news.ycombinator.com"}}
    },
    "floating": [{"kind": "app", "exec": ["omacalc"], "x": 0.7, "y": 0.6, "w": 0.2, "h": 0.3}]
  }

  split   "h" is a left of b, "v" is a above b; ratio is the share of a
  kind    terminal: cwd, cmd, app      webapp: url, app      browser: url, app
          app: exec, cwd
  x y w h shares of the screen, for floating windows
  class   of the window, if it cannot be guessed; title is only for you to read

A browser window is saved without its address, which cannot be seen from outside: fill in
"url". Of what runs in a terminal only editors, with their files, the likes of lazygit, and
chats are kept. Nothing from the environment is saved, nor options that look like a secret.

Chats: claude, codex, omp, pi, opencode, gemini and aider open again on the chat they were on
where that can be told, and otherwise on the last one in their folder; save says which.

  Any other: a file in """ + CHATS.replace(HOME, "~") + """/, like my-tui.json, which
  also goes before what is built in. Every key but match, and one of resume and continue, can
  be left out:

  {
    "match": "my-tui",
    "id_flags": ["--resume", "-r"],
    "fd_regex": "/sessions/([A-Za-z0-9_-]+)\\\\.jsonl$",
    "resume": ["my-tui", "--resume", "{id}"],
    "continue": ["my-tui", "--continue"]
  }

  id_flags  what the id follows on its command line
  fd_regex  finds the id in the path of a file it holds open

  Or the program says so itself, which goes before all else and is right after a change of chat
  too: while it runs it keeps a file $XDG_RUNTIME_DIR/liftoff/resume/<its pid>, with
  {"cmd": ["my-tui", "--resume", "42"], "cwd": "/home/me/project"}, or only the list. Write it
  anew when the chat changes (to another file, then rename), and remove it at the end.""",
    "open": """liftoff open <name> [--ws N] [--new] [--background | --instant] [--wait SECONDS] [--dry-run]

Opens a saved workspace: starts its apps on a free workspace, puts each where it was, and
names it. The overview comes up, the workspace takes its place in it, and once all of it is
there you land on it. If it is open already, the overview shows where, and goes there. Esc or
a click elsewhere meanwhile, and you stay out of it. The pointer stays.

  liftoff open trading
  liftoff open trading --ws 4
  liftoff open trading --background     you stay where you are
  liftoff open trading --dry-run        the commands it would run

  --new         one more, also if it is open; it is called "Trading 2"
  --background  you stay where you are, and see nothing of it. Also -b, or --no-focus
  --go          you go there, which is what happens anyway
  --instant     without the overview: it is put together out of sight, and then you are there
  --wait        how long to give a window that is slow to come, 15 seconds unless you say

An agent opens in the background, unless it is asked to take someone there.

Places need Liftoff's Hyprland plugin and the dwindle layout. Without them the windows come
to the workspace all the same, where Hyprland puts them.

JSON: action (opened or focused), workspace, in_front, arranged, windows[] with address and note""",
    "saved": """liftoff saved                    all of them, and which are open
liftoff saved show <name>        what is in it, and its file
liftoff saved rm <name>          forget it; open windows stay

  liftoff saved --json | jq -r '.saved[].slug'

JSON: saved[] with name, slug, windows, apps[], open, path, and what it looks like: layout and
floating as in the file, but of each window only class, title, hint (its folder or site) and tabs[]""",
    "session": """liftoff session save "<name>" [--force] [--dry-run]
liftoff session open <name> [--replace] [--background | --instant] [--wait SECONDS] [--dry-run]
liftoff session restore                 the same, for what was open before the last logout
liftoff session dismiss                 the overview need not offer that again until the next login
liftoff sessions                        all of them, and the last one
liftoff session show|rm <name>

A session is every workspace at once: their names and numbers, and on each what `liftoff save`
keeps of one. Saving the same name again replaces it.

  liftoff session save "Work"
  liftoff session open work               its workspaces take their places, and you land on one
  liftoff session open work --background  you stay where you are

What is open stays open. Workspaces of the session that are open already are left as they are,
and the rest get the number they had, or the next free one.

  --replace     first asks every other window to close, as × in the overview does: one with
                something unsaved can ask you, and stay. The terminal this runs in stays too.
  --background  you stay where you are, and see nothing of it. Also -b, or --no-focus
  --go          you go there, which is what happens anyway
  --instant     without the overview
  --wait        how long to give a window that is slow to come, 15 seconds unless you say

The last session is kept by the overview, a few seconds after something changes, in
""" + LAST.replace(HOME, "~") + """. "On login" in its preferences says
whether it is offered, comes back by itself, or is not kept at all.

Sessions are in """ + SESSIONS.replace(HOME, "~") + """/<slug>.json:

  {
    "name": "Work",
    "active_workspace": 1,
    "workspaces": [
      {"id": 1, "monitor": "eDP-1", "slot": 1, "name": "Code",
       "layout": {"kind": "terminal", "cwd": "~/Projects/bot"}, "floating": []}
    ]
  }

  layout, floating  as in `liftoff help save`
  slot              1 to 10 on its monitor; without that monitor it goes to the one in use

What is on the scratchpad is in "scratchpad": {"layout": ..., "floating": []}, if there is
anything. It goes back there. What is on it already is not opened a second time.

JSON of open and restore: action (opened or focused), workspace, in_front, stayed_open[],
workspaces[] with workspace, action (opened, none, failed or skipped), windows[], and
scratchpad with action and windows[] if the session has one
JSON of sessions: last_session or null, sessions[] with name, slug, workspaces, windows, age, and
spaces[] with id, slot, name, layout and floating, as `liftoff saved` has them""",
    "tidy": """liftoff tidy context [--template NAME] [--json]   the desktop, your rules and the plan format
liftoff tidy templates                            ways to arrange things, yours and three to start with
liftoff tidy rules [NAME]                         your rules, or a template

Tidying is for an agent to do: it reads the context, plans, and runs `liftoff apply`.
Your rules hold in any case: """ + RULES.replace(HOME, "~") + """
A template is for one way of working, and goes before them. by-project, by-app and focus are
there. Your own is a file next to the rules, like coding.md, with what it is for on the first
line. One called by-app.md takes the place of that one.

JSON of `tidy context`:
  state             as `liftoff state --json`
  base_rules        path, exists, text or null (also as rules)
  template          name, source, path, text of the one asked for, or null
  templates         name, source, description, path of all
  saved_workspaces  name, slug, windows, apps, open (on which workspace, or null)
  recent_names      names typed in the overview lately, newest first
  oma_use           whether oma-use is there, so a plan can have layouts
  layouts_hint      and if so, how to write one
  plan_schema, plan_example  what `liftoff apply` takes""",
    "toggle": """liftoff toggle

Opens or closes the overview. For a key of your own, in ~/.config/hypr/bindings.lua:
  o.bind("SUPER + D", "Liftoff", hl.dsp.global("liftoff:toggle"))""",
}
ALIASES = {
    "rename": "name", "title": "name", "label": "name", "ls": "state", "list": "state", "status": "state", "windows": "state",
    "workspaces": "state", "go": "focus", "goto": "focus", "jump": "focus", "mv": "move", "pack": "compact",
    "close": "toggle", "show": "toggle", "context": "tidy", "rules": "tidy", "revert": "undo", "rm-name": "name", "unname": "name",
    "clear-name": "name",
    "launch": "open", "restore": "open", "load": "open", "summon": "open", "store": "save", "bookmark": "save", "ls-saved": "saved", "list-saved": "saved",
    "rm-saved": "saved", "templates": "tidy", "modes": "tidy", "template": "tidy", "sessions": "session",
}
# What else some of those stand for.
MORE = {"context": ["context"], "rules": ["rules"], "templates": ["templates"], "modes": ["templates"], "template": ["templates"], "rm-saved": ["rm"],
        "rm-name": ["--clear"], "unname": ["--clear"], "clear-name": ["--clear"]}
NO_RULES = "No tidy rules yet: {}\nAn agent can draft them with you, from `liftoff tidy context`. Things to say there: which\napp or project belongs where, how many windows per workspace, how to name, what to leave alone."


# ---- Hyprland

def hypr_socket():
    """Where Hyprland listens: what hyprctl would say there we say ourselves, which is a process less every time.
    Not if hyprctl is somebody's own: then that is meant to be asked."""
    sig = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE")
    if not sig or os.path.dirname(shutil.which("hyprctl") or "") not in ("/usr/bin", "/bin"):
        return None
    return os.path.join(os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}", "hypr", sig, ".socket.sock")


def hypr(*args):
    path = hypr_socket() if args != ("-j", "instances") else None
    if path:
        json_, words = args[0] == "-j", args[1:] if args[0] == "-j" else args
        sent = False
        try:
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
                s.settimeout(10)
                s.connect(path)
                sent = True
                s.sendall((("j" if json_ else "") + "/" + " ".join(words)).encode())
                said = bytearray()
                while part := s.recv(65536):
                    said += part
            return said.decode(errors="replace").strip()
        except TimeoutError:
            raise Oops("Hyprland did not answer.") from None
        except OSError:
            if sent:  # it may have done it already
                raise Oops("Hyprland did not answer.") from None
    try:
        r = subprocess.run(["hyprctl", *args], capture_output=True, text=True, timeout=10)
    except FileNotFoundError:
        raise Oops("hyprctl is not here: this needs Hyprland.") from None
    except subprocess.TimeoutExpired:
        raise Oops("Hyprland did not answer.") from None
    return r.stdout.strip() or r.stderr.strip()


def ask(what):
    out = hypr("-j", what)
    try:
        said = json.loads(out)
    except ValueError:
        raise Oops("Hyprland did not answer: " + (out.splitlines() or ["nothing"])[0]) from None
    # A special workspace, like the scratchpad, had a number below 0. Since Hyprland 0.57 it has none.
    if what in ("clients", "workspaces"):
        for w in said:
            (w["workspace"] if what == "clients" else w).setdefault("id", -1)
    return said


def ask_option(name):
    """A word from Hyprland's config, or None."""
    try:
        return json.loads(hypr("-j", "getoption", name)).get("str")
    except (ValueError, AttributeError):
        return None


def session():
    """Which Hyprland this is about. Without the variable, as in an agent's shell, the only one there is."""
    if not os.environ.get("HYPRLAND_INSTANCE_SIGNATURE"):
        running = ask("instances")
        if len(running) != 1:
            raise Oops("Hyprland is not running." if not running else "More than one Hyprland is running: set HYPRLAND_INSTANCE_SIGNATURE.")
        os.environ["HYPRLAND_INSTANCE_SIGNATURE"] = running[0]["instance"]
    return os.environ["HYPRLAND_INSTANCE_SIGNATURE"]


def dispatch(lua):
    out = hypr("dispatch", lua)
    if out != "ok":
        raise Oops("Hyprland refused: " + out)


def still(body):
    """As the overview does it: the pointer is not taken along."""
    return ("function() local at, no, ws, mr = hl.get_cursor_pos(), hl.get_config(\"cursor.no_warps\"), hl.get_config(\"cursor.warp_on_change_workspace\"), hl.get_config(\"input.mouse_refocus\") "
            "hl.config({ input = { mouse_refocus = false }, cursor = { no_warps = true, warp_on_change_workspace = 0 } }) "
            "local fine, why = pcall(function() " + body + " end) "
            "hl.config({ input = { mouse_refocus = mr }, cursor = { no_warps = no, warp_on_change_workspace = ws } }) "
            "local now = hl.get_cursor_pos() if at and now and (math.abs(at.x - now.x) > 1 or math.abs(at.y - now.y) > 1) then hl.dispatch(hl.dsp.cursor.move({ x = at.x, y = at.y })) end "
            "if not fine then error(why) end end")


def in_lua(ws):
    return SPECIAL if ws == PAD else str(ws)


def label(ws):
    """As it is written: a number, or the word."""
    return "scratchpad" if ws == PAD else ws


def is_pad(spec):
    return isinstance(spec, str) and clean(spec).lower() in ("scratchpad", "scratch pad", SPECIAL)


def pad_lua(up):
    """Puts the scratchpad in front on the monitor in use, or away, if it is not so already."""
    return (f'do local m = hl.get_active_monitor() local s = m and hl.get_active_special_workspace(m) '
            f'if (s ~= nil and s.name == "{SPECIAL}") ~= {"true" if up else "false"} then hl.dispatch(hl.dsp.workspace.toggle_special("scratchpad")) end end ')


def renumber_lua(a, b):
    return f'hl.dispatch(hl.dsp.workspace.change_id({{ workspace = "{a}", id = {b} }})) '


def move_lua(window, ws, beside=None, side=None):
    s = f'hl.dispatch(hl.dsp.window.move({{ workspace = "{in_lua(ws)}", follow = false, window = "address:{window}" }})) '
    return s + (place_lua(window, beside, side) if beside else "")


def place_lua(window, beside, side):
    return ('do local p, key = hl.plugin and hl.plugin.liftoff, "dwindle.use_active_for_splits" local off = hl.get_config(key) == false '
            "if off then hl.config({ dwindle = { use_active_for_splits = true } }) end "
            f'if p and p.place then pcall(p.place, "{window[2:]}", "{beside[2:]}", "{side}") end '
            "if off then hl.config({ dwindle = { use_active_for_splits = false } }) end end ")


def used(c):
    """How long ago a window had the keyboard, in windows. One that never had it is -1 to Hyprland."""
    n = c.get("focusHistoryID", -1)
    return n if n >= 0 else 9999


class Desk:
    """What is where, right now."""

    def __init__(self):
        self.session = session()
        self.monitors = ask("monitors")
        spaces = [w for w in ask("workspaces") if w["id"] > 0]
        self.exist, self.tiling = {w["id"]: w["monitor"] for w in spaces}, {w["id"]: w.get("tiledLayout") for w in spaces}
        self.windows = {}
        self.look()
        self.active = {m["name"]: m["activeWorkspace"]["id"] for m in self.monitors}
        for m, n in self.active.items():
            if n > 0:
                self.exist.setdefault(n, m)
        self.current = next((m["activeWorkspace"]["id"] for m in self.monitors if m["focused"]), 0)
        self.pad_on = [m["name"] for m in self.monitors if (m.get("specialWorkspace") or {}).get("name") == SPECIAL]  # where the scratchpad is in front
        self.in_pad = any(m["focused"] and m["name"] in self.pad_on for m in self.monitors)

    def look(self):
        self.windows = {}
        for c in ask("clients"):
            # Of what has no number the scratchpad counts, and not the likes of the Quake console.
            pad = c["workspace"].get("name") == SPECIAL
            if c.get("mapped", True) and (pad or c["workspace"]["id"] > 0):
                self.windows[c["address"]] = {**c, "workspace": {**c["workspace"], "id": PAD}} if pad else c
        # Of a group only one tab is to be seen: the one that is, or else the last one used. Hyprland 0.57 no
        # longer calls the others hidden.
        for a, c in self.windows.items():
            tabs = [self.windows[t] for t in c.get("grouped", []) if t in self.windows]
            if len(tabs) > 1 and not any(t.get("hidden") for t in tabs):
                front = min(tabs, key=lambda t: (not t.get("visible"), used(t)))
                for t in tabs:
                    t["hidden"] = t is not front
        return {a: c["workspace"]["id"] for a, c in self.windows.items()}

    def monitor_of(self, address):
        c = self.windows.get(address)
        return next((m["name"] for m in self.monitors if c and m["id"] == c.get("monitor")), None)

    def on_pad(self):
        return [a for a, c in self.windows.items() if c["workspace"]["id"] == PAD]

    def owner(self, n):
        """The monitor a number belongs to: Omarchy gives each its own ten."""
        if n in self.exist:
            return self.exist[n]
        return next((m for m, a in self.active.items() if a > 0 and (a - 1) // 10 == (n - 1) // 10), None)

    def window(self, spec):
        """By address, or by part of a title or class that fits just one."""
        found = []
        if spec == "active":
            found = [a for a, c in self.windows.items() if c.get("focusHistoryID") == 0]
        elif re.fullmatch(r"(0x)?[0-9a-fA-F]{6,}", spec):  # or a word like "facade"
            address = "0x" + spec.lower().removeprefix("0x")
            found = [address] if address in self.windows else []
        if not found and spec != "active" and not spec.startswith("0x"):
            low = spec.lower()
            found = [a for a, c in self.windows.items() if low == c["class"].lower()] or [a for a, c in self.windows.items() if low in (c["class"] + "\n" + c["title"]).lower()]
        if not found:
            raise Oops(f"No window is \"{spec}\". `liftoff state` lists them.")
        if len(found) > 1:
            raise Oops(f"\"{spec}\" fits {len(found)} windows, use an address:\n" + "\n".join("  " + self.say(a) for a in found))
        return found[0]

    def say(self, address):
        c = self.windows.get(address)
        return f"{address}  {c['class'] or '?'}  {short(c['title'])}" if c else address


def workspace(spec, names, need=True):
    """A number, or a name, whole or in part."""
    s = str(spec).strip()
    if re.fullmatch(r"[0-9]+", s):
        if not 0 < int(s) < 9000:
            raise Oops(f"There is no workspace {s}.", 2)
        return int(s)
    low = clean(s).lower()
    found = [n for n, name in names.items() if name.lower() == low] or [n for n, name in names.items() if low and low in name.lower()]
    if len(found) == 1:
        return found[0]
    if len(found) > 1:
        raise Oops(f"\"{s}\" fits more than one workspace: " + ", ".join(f"{n} {names[n]}" for n in sorted(found)))
    if is_pad(s):
        raise Oops("The scratchpad is no workspace with a number: windows can go there, and no more. liftoff move <window> scratchpad", 2)
    if not need:
        return None
    raise Oops(f"No workspace is called \"{s}\"." + (" There are: " + ", ".join(f"{n} {name}" for n, name in sorted(names.items())) if names else " None has a name yet."))


def place(spec, names):
    """Where a window can go: a workspace, or the scratchpad, unless one is called just that."""
    if is_pad(spec) and clean(spec).lower() not in [n.lower() for n in names.values()]:
        return PAD
    return workspace(spec, names)


# ---- names and files

def clean(name):
    return re.sub(r"[\s\x00-\x1f\x7f]+", " ", str(name or "")).strip()


def check_name(name):
    if name is not None and not isinstance(name, str):
        raise Oops(f"A name is text, not {json.dumps(name)}.", 2)
    n = clean(name)
    if len(n) > LONGEST:
        raise Oops(f"\"{n}\" is {len(n)} characters long, a name can be {LONGEST}.", 2)
    return n


def read(path):
    try:
        with open(path, encoding="utf-8") as f:
            d = json.load(f)
        return d if isinstance(d, dict) else {}
    except (OSError, ValueError):
        return {}


def write(path, data):
    """Whole or not at all: the overview is watching."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=".liftoff-", dir=os.path.dirname(path))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=2, ensure_ascii=False)
            f.write("\n")
        os.replace(tmp, path)
    except BaseException:
        with contextlib.suppress(OSError):
            os.unlink(tmp)
        raise


def read_names(desk):
    """Those of workspaces there are: a name does not outlive its workspace, nor a session."""
    d = read(NAMES)
    if d.get("session") != desk.session or not isinstance(d.get("names"), dict):
        return {}
    named = {int(k): clean(v)[:LONGEST] for k, v in d["names"].items() if re.fullmatch(r"[1-9][0-9]*", k) and isinstance(v, str) and clean(v)}
    return {n: v for n, v in named.items() if n in desk.exist}


def recent_names():
    r = read(NAMES).get("recent")
    return [n for n in r if isinstance(n, str)] if isinstance(r, list) else []


def write_names(desk, names, to=NAMES):
    write(to, {"version": 1, "session": desk.session, "names": {str(n): names[n] for n in sorted(names)}, "recent": recent_names()})


@contextlib.contextmanager
def alone(what="cli", wait=True):
    """One liftoff at a time changes things. Without wait it is BlockingIOError if another does."""
    with open(os.path.join(os.environ.get("XDG_RUNTIME_DIR") or tempfile.gettempdir(), f"liftoff-{what}-{os.getuid()}.lock"), "w") as f:
        fcntl.flock(f, fcntl.LOCK_EX if wait else fcntl.LOCK_EX | fcntl.LOCK_NB)
        yield


# ---- layouts, with oma-use

def oma_use():
    """Where it is, or None. Its installer puts it in ~/.local/bin, which not every shell looks in."""
    return shutil.which("oma-use") or shutil.which("oma-use", path=os.path.join(HOME, ".local/bin"))


# As oma-use reads one: what is quoted, or a word. A word after a colon is a weight, but for address:0x...
WORDS = re.compile(r""":\s*[^\s()|/:'"]+|"((?:\\.|[^"\\])*)"|'((?:\\.|[^'\\])*)'|((?:address:)?[^\s()|/:'"]+)""", re.I)


def in_layout(spec, each):
    """The layout with each(word) in the place of every window in it."""
    def one(m):
        word = next((g for g in m.groups() if g is not None), None)
        return m[0] if word is None else each(re.sub(r"\\(.)", r"\1", word) if m[3] is None else re.sub(r"^address:", "", word, flags=re.I))
    return WORDS.sub(one, spec)


def steps(ws, spec, nowhere):
    """What oma-use would have Hyprland do for this layout. It only plans here: by itself it goes to the workspace,
    and from under the overview it cannot. See lay_lua(). It plans for a workspace there is not, so that what is on
    this one now does not matter: it takes the tabs of a group for tiles that were left out."""
    try:
        r = subprocess.run([oma_use() or "oma-use", "arrange", "--workspace", str(nowhere), "--no-restore", "--dry-run", "--json", "--", spec], capture_output=True, text=True, timeout=10)
    except (OSError, subprocess.TimeoutExpired) as e:
        raise Oops(f"oma-use did not answer: {getattr(e, 'strerror', None) or 'it took too long'}") from None
    with contextlib.suppress(ValueError, AttributeError):
        ops = json.loads(r.stdout).get("ops") if r.returncode == 0 else None
        if isinstance(ops, list) and ops and all(isinstance(s, str) for s in ops):
            return [s.replace(f'workspace = "{nowhere}"', f'workspace = "{ws}"') for s in ops]
    why = re.sub(r"^oma-use arrange: ", "", r.stderr.strip())
    raise Oops(why.splitlines()[-1] if why else "this oma-use does not say what it would do, a newer one may")


def at_once(f, items):
    """f of each, or the Oops that came of it. It takes a moment, and someone may be looking on."""
    from concurrent.futures import ThreadPoolExecutor  # slow to load, and few plans get here

    def one(item):
        try:
            return f(item)
        except Oops as e:
            return e
    with ThreadPoolExecutor(8) as pool:
        return list(pool.map(one, items))


def lay_lua(ws, monitor, windows, ops):
    """All of a layout in one frame, and everyone is where they were after it. To split a tile it has to have the focus,
    so its workspace comes to the front meanwhile. Whoever keeps the keyboard to themselves, like a menu, is in the
    way of that: then it is HELD, and nothing has happened. (A lock screen is no layer, and shows once we try.)"""
    home = f'do local w = hl.get_workspace("{ws}") if w and w.monitor and w.monitor.name ~= "{monitor}" then hl.dispatch(hl.dsp.workspace.move({{ workspace = "{ws}", monitor = "{monitor}" }})) end end '
    return ("for _, l in ipairs(hl.get_layers()) do if l.mapped and l.keyboard_interactivity == 1 then error('HELD', 0) end end "
            "local mine, on, was, full = hl.get_active_window(), hl.get_active_monitor(), {}, {} "
            "for _, m in ipairs(hl.get_monitors()) do local w = hl.get_active_workspace(m) if w then was[#was + 1] = { m.name, w.id } end end "
            "local function op(d) local r = hl.dispatch(d) if type(r) == 'table' and r.ok == false then error(tostring(r.error), 0) end end "
            "local all = { " + ", ".join(f'"{w}"' for w in windows) + " } "
            "for _, a in ipairs(all) do local w = hl.get_window('address:' .. a) if w and (w.fullscreen or 0) > 0 then full[a] = { w.fullscreen, w.fullscreen_client or w.fullscreen } end end "
            "local fine, why = pcall(function() "
            "for _, a in ipairs(all) do if #all > 1 and not (mine and mine.address == a) then op(hl.dsp.focus({ window = 'address:' .. a })) "
            "local now = hl.get_active_window() if not now or now.address ~= a then error('HELD', 0) end break end end "
            + "".join(f"op({s}) " for s in ops) + "end) "
            # None of them is left where nobody sees it.
            f"if not fine then for _, a in ipairs(all) do local w = hl.get_window('address:' .. a) if w and w.workspace and w.workspace.special then hl.dispatch(hl.dsp.window.move({{ workspace = '{ws}', follow = false, window = 'address:' .. a }})) end end end "
            + (home if monitor else "") +
            "for _, m in ipairs(was) do local w = hl.get_active_workspace(m[1]) if not w or w.id ~= m[2] then "
            "hl.dispatch(hl.dsp.focus({ monitor = m[1] })) hl.dispatch(hl.dsp.focus({ workspace = tostring(m[2]) })) end end "
            "if on then local now = hl.get_active_monitor() if not now or now.name ~= on.name then hl.dispatch(hl.dsp.focus({ monitor = on.name })) end end "
            "if mine then local w, now, at = hl.get_window('address:' .. mine.address), hl.get_active_window(), hl.get_active_workspace() "
            "if w and w.workspace and at and w.workspace.id == at.id and not (now and now.address == mine.address) then hl.dispatch(hl.dsp.focus({ window = 'address:' .. mine.address })) end end "
            # What filled the screen does so again, with its place among the tiles for when it no longer does.
            "for a, f in pairs(full) do local w = hl.get_window('address:' .. a) if w and w.fullscreen ~= f[1] then hl.dispatch(hl.dsp.window.fullscreen_state({ internal = f[1], client = f[2], action = 'set', window = 'address:' .. a })) end end "
            "if not fine then error(why, 0) end ")


def slides():
    """Whether going to another workspace is animated. Omarchy has it off."""
    try:
        all_ = {a["name"]: a for a in ask("animations")[0]}
        told = lambda *names: next(all_[n]["enabled"] for n in names if n == "global" or all_[n]["overridden"])
        return bool(told("workspacesIn", "workspaces", "global") or told("workspacesOut", "workspaces", "global"))
    except (Oops, LookupError, TypeError, StopIteration):
        return False


# There and back within a frame would then still slide in. So for a moment nothing is animated, and Hyprland ends that itself.
CALM = ("if hl.get_config('animations.enabled') then hl.config({ animations = { enabled = false } }) liftoff_calm = 0 end "
        "if liftoff_calm then liftoff_calm = liftoff_calm + 1 local n = liftoff_calm hl.timer(function() if liftoff_calm == n then "
        "liftoff_calm = nil hl.config({ animations = { enabled = true } }) end end, { timeout = 80, type = 'oneshot' }) end ")


# ---- changing things

class Change:
    """Works out all that a set of changes comes to, before any of it happens."""

    def __init__(self, desk, names, swaps=(), moves=(), layouts=None, rename=None, restore=None, floats=None):
        self.desk, self.old = desk, names
        self.swaps, self.moves, self.layouts, self.lua, self.ops = [], [], [], [], {}
        here = [a for a, c in desk.windows.items() if c["workspace"]["id"] == desk.current]
        if desk.in_pad:  # over it, and in front
            here = desk.on_pad() or here
        self.bare = not here
        # On an empty workspace the last one used is somewhere else, and nobody is in it.
        # The one last used here. That need not be the last one used of all: a window elsewhere that closes, or that
        # some app opened for a moment, can be that for a while.
        self.front = min(here, key=lambda a: used(desk.windows[a]), default=None)
        at = {a: c["workspace"]["id"] for a, c in desk.windows.items()}
        exist, active, named = dict(desk.exist), set(desk.active.values()), dict(names)
        self.went = {n: n for n in exist}  # workspace -> its number after the swaps

        for a, b in swaps:
            if a == b or (a not in exist and b not in exist):
                continue
            if a not in exist:
                a, b = b, a
            if desk.owner(b) not in (None, desk.owner(a)):
                raise Oops(f"Workspaces {a} and {b} are on different monitors.")
            if b in exist:
                spare = 9000
                while spare in exist:
                    spare += 1
                self.lua += [renumber_lua(a, spare), renumber_lua(b, a), renumber_lua(spare, b)]
            else:
                self.lua.append(renumber_lua(a, b))
            self.swaps.append({"from": a, "to": b, "traded": b in exist, "name": named.get(a), "other_name": named.get(b)})
            other = {a: b, b: a}
            at = {w: other.get(n, n) for w, n in at.items()}
            exist = {other.get(n, n): m for n, m in exist.items()}
            active = {other.get(n, n) for n in active}
            named = {other.get(n, n): v for n, v in named.items()}
            self.went = {was: other.get(n, n) for was, n in self.went.items()}

        had = set(at.values())
        def going():
            yield from moves
            for n, spec in (layouts or {}).items():
                for w in self.placed(n, spec):  # one that is elsewhere by then comes along
                    if at[w] != n:
                        yield {"window": w, "workspace": n}

        for m in going():
            w, n, beside, side = m["window"], m["workspace"], m.get("beside"), m.get("side")
            if beside:
                if beside == w:
                    raise Oops(f"A window cannot go beside itself: {w}", 2)
                if at[beside] != n:
                    raise Oops(f"{beside} is on {'the scratchpad' if at[beside] == PAD else f'workspace {at[beside]}'}, not {n}, so nothing can go beside it there.")
            if at[w] == n and not beside:
                continue
            self.moves.append({"window": w, "title": desk.windows[w]["title"], "class": desk.windows[w]["class"], "from": at[w], "to": n, "beside": beside, "side": SAID[side] if beside else None})
            self.lua.append(move_lua(w, n, beside, side))
            if n != PAD and n not in exist:  # it comes to be where the window was, which may not be the monitor it belongs to
                here = desk.monitor_of(w) if at[w] == PAD else exist.get(at[w])
                exist[n] = desk.owner(n) or here
                if exist[n] != here or at[w] == PAD:
                    self.lua.append(f'hl.dispatch(hl.dsp.workspace.move({{ workspace = "{n}", monitor = "{exist[n]}" }})) ')
            for tab in {w, *desk.windows[w].get("grouped", [])}:  # a group stays together
                at[tab] = n
        for n, spec in (layouts or {}).items():
            self.layouts.append(self.layout(n, spec, at))
        # What a layout made a tile of floats again, where and as large as it did.
        self.floats = [a for a in floats or {} if a in desk.windows and not desk.windows[a].get("floating")]
        for a in self.floats:
            x, y, w, h, pinned = floats[a]
            self.lua += [f'hl.dispatch(hl.dsp.window.{what}, window = "address:{a}" }})) ' for what in ('float({ action = "set"', f"resize({{ x = {w}, y = {h}", f"move({{ x = {x}, y = {y}")]
            if pinned:
                self.lua.append(f'hl.dispatch(hl.dsp.window.pin({{ window = "address:{a}" }})) ')
        now = set(at.values())
        kept = {n: v for n, v in named.items() if n in now or n not in had}

        if restore is not None:
            kept = {n: v for n, v in restore.items() if n in now or n in active}
        for n, name in (rename or {}).items():
            if not name:
                kept.pop(n, None)
            elif n in now or n in active:
                kept[n] = name
            else:
                raise Oops(f"Workspace {n} is empty. A name lasts as long as the windows there: move one first.")
        self.at, self.names, self.exist = at, kept, exist
        self.renames = [{"workspace": n, "from": named.get(n), "to": kept.get(n)} for n in sorted({*named, *kept}) if named.get(n) != kept.get(n)]

    def placed(self, n, spec):
        """The windows a layout names."""
        found = []
        in_layout(spec, lambda word: word if word.lower() in ("rest", "*") else found.append(self.tab(word)) or "")
        return found

    def tab(self, word):
        """The window it means. For one in a group that is the tab in front, or it would be another one afterwards."""
        a = self.desk.window(word)
        return next((t for t in self.desk.windows[a].get("grouped", []) if t in self.desk.windows and not self.desk.windows[t].get("hidden")), a)

    def layout(self, n, spec, at):
        """One layout, checked against what will be on that workspace by then."""
        desk, named = self.desk, self.placed(n, spec)
        tabs = lambda a: {a, *desk.windows[a].get("grouped", [])}
        for i, a in enumerate(named):
            if at[a] != n:
                raise Oops(f"{a} is in the layouts of two workspaces.", 2)
            if any(b in tabs(a) for b in named[:i]):
                raise Oops(f"{desk.say(a)}\nis in the layout of workspace {n} twice.", 2)
        known = set().union(*map(tabs, named))
        others = sorted((a for a, c in desk.windows.items() if at[a] == n and a not in known and not c.get("floating") and not c.get("hidden")), key=lambda a: (desk.windows[a]["at"], a))
        rest = False

        def each(word):
            nonlocal rest
            if word.lower() not in ("rest", "*"):
                return self.tab(word)
            rest = True
            return "(" + "/".join(others) + ")" if others else word
        said = in_layout(spec, each)
        if others and not rest:
            raise Oops(f"The layout of workspace {n} leaves out tiles that will be there. Name them, or put `rest` where they go:\n" + "\n".join("  " + desk.say(a) for a in others), 2)
        if not named and not others:
            raise Oops(f"Workspace {n} is empty, there is nothing to lay out.")
        was = next((o for o, now in self.went.items() if now == n), None)
        tiling = desk.tiling.get(was) or ask_option("general:layout")
        if tiling not in (None, "dwindle"):
            raise Oops(f"Workspace {n} is tiled as {tiling}. Layouts are for dwindle.")
        return {"workspace": n, "layout": said, "windows": named + (others if rest else [])}

    def check_layouts(self):
        """Has oma-use read each of them, while nothing has happened yet."""
        for l, ops in zip(self.layouts, at_once(self.steps, self.layouts)):
            if isinstance(ops, Oops):
                raise Oops(f"The layout of workspace {l['workspace']}: {ops}", 2)
            self.ops[l["workspace"]] = ops

    def steps(self, l):
        """For what is still there of it: one that closed makes room for the others."""
        there = self.desk.windows
        nowhere = next(n for n in range(9000, 9999) if n not in self.exist and n not in self.desk.exist)
        return steps(l["workspace"], in_layout(l["layout"], lambda w: w if w in there else "rest"), nowhere)  # which is none

    def lay_out(self, seen):
        """One that does not work out leaves the tiles as Hyprland put them. seen: it is, from the overview."""
        calm = "" if seen or not slides() else CALM
        self.desk.look()
        for l in self.layouts:
            why, until, all_ = None, time.monotonic() + 0.6, None
            while not why:
                left = [a for a in l["windows"] if a in self.desk.windows]
                if not left:
                    why = "its windows have closed"
                    break
                if left != l["windows"] and left != all_:
                    try:
                        self.ops[l["workspace"]] = self.steps(l)
                    except Oops as e:
                        why = str(e)
                        break
                all_ = left
                out = hypr("dispatch", still(calm + lay_lua(l["workspace"], self.exist.get(l["workspace"]), left, self.ops[l["workspace"]])))
                if out == "ok":
                    break
                self.desk.look()
                if any(a not in self.desk.windows for a in left):
                    continue  # that one closed just now: without it
                if not out.endswith("HELD"):  # it may quote all of what it was sent
                    why = "Hyprland refused: " + short(re.sub(r"^.*\]:\d+: ", "", out, flags=re.S), 200)
                elif time.monotonic() > until:
                    why = "something else has the keyboard, like a menu"
                time.sleep(0.03)
            l["arranged"] = not why
            if why:
                l["error"] = why
        self.desk.look()

    def __bool__(self):
        return bool(self.lua or self.layouts or self.renames)

    def result(self, **more):
        return {"ok": True, "changed": bool(self), "swaps": self.swaps, "moves": [{**m, "from": label(m["from"]), "to": label(m["to"])} for m in self.moves], "layouts": self.layouts, **({"floats": self.floats} if self.floats else {}), "names": self.renames, **more}

    def lines(self):
        out = []
        called_ = lambda n, name: f"{n} {name}" if name else str(n)
        for s in self.swaps:
            out.append(f"  workspace {called_(s['from'], s['name'])} " + (f"trades places with {called_(s['to'], s['other_name'])}" if s["traded"] else f"becomes {s['to']}"))
        for m in self.moves:
            beside = f", {m['side']} of {m['beside']}" if m["beside"] else ""
            missed = " (not beside it: needs the Hyprland plugin and tiles)" if m.get("placed") is False else ""
            out.append(f"  {m['class'] or '?'} \"{short(m['title'])}\"  {label(m['from'])} -> {label(m['to'])}{beside}{missed}")
        for l in self.layouts:
            out.append(f"  workspace {called_(l['workspace'], self.names.get(l['workspace']))} is laid out: {l['layout']}" + (f" (it was not: {l['error']})" if l.get("error") else ""))
        for r in self.renames:
            out.append(f"  workspace {r['workspace']} " + (f"is called {r['to']}" if r["to"] else "loses its name") + (f" (was {r['from']})" if r["from"] else ""))
        return out + [f"  {self.desk.windows[a]['class'] or '?'} \"{short(self.desk.windows[a]['title'])}\" floats again" for a in self.floats if a in self.desk.windows]

    def do(self, keep=None, seen=False):
        """keep: what to call it in the undo file, or None to leave that alone."""
        if keep:
            write(UNDO, {"version": 1, "session": self.desk.session, "what": keep, "time": int(time.time()),
                         "windows": {a: label(c["workspace"]["id"]) for a, c in self.desk.windows.items()},
                         "names": {str(n): v for n, v in self.old.items()}, "swaps": [[s["from"], s["to"]] for s in self.swaps], "layouts": [l["workspace"] for l in self.layouts],
                         "floats": {a: [*c["at"], *c["size"], c.get("pinned", False)] for l in self.layouts for a in l["windows"] for c in [self.desk.windows[a]] if c.get("floating")}})
        if self.lua:
            named, soon = self.names != self.old, NAMES + ".new"
            if named:  # names go by number: they change in the same moment, or a stop in between would leave them on the wrong ones
                write_names(self.desk, self.names, soon)
            try:
                dispatch(still("".join(self.lua) + (f"os.rename({lua_text(soon)}, {lua_text(NAMES)}) " if named else "")))
            finally:
                with contextlib.suppress(OSError):
                    os.unlink(soon)
            until = time.monotonic() + 0.4
            while True:
                there = self.desk.look()
                astray = [a for a, n in self.at.items() if there.get(a, n) != n]  # one that closed meanwhile is not
                if not astray or time.monotonic() > until:
                    break
                time.sleep(0.02)
            for m in self.moves:
                if m["beside"]:
                    m["placed"] = self.beside(m)
            if named:
                write_names(self.desk, self.old if astray and self.swaps else self.names)
            if astray:
                raise Oops("Hyprland did not move everything. Still elsewhere:\n" + "\n".join("  " + self.desk.say(a) for a in astray)
                           + ("\nThe names were left as they were." if self.swaps else "") + ("\n`liftoff undo` goes back." if keep else ""))
        elif self.names != self.old:
            write_names(self.desk, self.names)
        if self.layouts:
            self.lay_out(seen)

    def touched(self):
        """The workspaces it is about, by their numbers afterwards: those that get a window, another number or another
        name. One that is only left by windows is not among them, nor one that is no more."""
        there = {*self.at.values(), *(self.went.get(n, n) for n in self.desk.active.values())}
        return sorted(({n for was, n in self.went.items() if n != was} | {m["to"] for m in self.moves} | {l["workspace"] for l in self.layouts} | {r["workspace"] for r in self.renames}) & there - {PAD})

    def seen_from(self, monitor):
        """Whether any of it shows on this monitor."""
        return any(m["to"] == PAD or self.desk.exist.get(m["from"]) == monitor for m in self.moves) or any(self.exist.get(n) == monitor for n in self.touched())

    def landing(self):
        """(workspace, window) to come down on: the window the user was in, wherever it is by now. Without one, the
        workspace they were on, or the first of those it was about if that has just lost all it had."""
        now, was = self.desk.windows, self.desk.current
        # On the scratchpad you are in it only if it is in front: a window put away is gone from under you.
        if self.front in now and (now[self.front]["workspace"]["id"] != PAD or self.desk.in_pad):
            if now[self.front]["workspace"]["id"] == PAD:
                return self.went.get(was, was), self.front
            return now[self.front]["workspace"]["id"], self.front
        ws = self.went.get(was, was)
        full = {c["workspace"]["id"] for c in now.values()}
        if self.bare or ws in full:
            return ws, None
        return next((n for n in self.touched() if n in full), ws), None

    def beside(self, m):
        w, o = self.desk.windows.get(m["window"]), self.desk.windows.get(m["beside"])
        if not w or not o or w["floating"] or o["floating"]:
            return False
        i = 0 if m["side"] in ("left", "right") else 1
        first, then = (w, o) if m["side"] in ("left", "top") else (o, w)
        return first["at"][i] + first["size"][i] <= then["at"][i] + 1 and abs(w["at"][1 - i] - o["at"][1 - i]) < 4


def show_off(change, o):
    """The overview, up and showing how things are, if it comes up to show this. It does not over something fullscreen,
    nor while the user is busy in it."""
    front = next((m["name"] for m in change.desk.monitors if m["focused"]), None)
    if o["background"] or o["instant"] or not change.seen_from(front):
        return None
    overview = Overview()
    went = {str(a): b for a, b in change.went.items() if a != b}
    if not overview.lift("arrange", change.desk.current, "undo" if o.get("undoing") else "", all=[[n, ""] for n in change.touched()], went=went, **({"tiles": True} if change.layouts else {})):
        return None
    said = overview.hear(3, "up", "stayed")
    if not said:
        overview.tell(do="cancel")
    return overview if said == "up" else None  # they went down again already: then it is done without


def carry_out(change, o, keep=None, what="Done."):
    """Does it, for the user to see. Returns what is left: to wait until they are down, and to say what was done.
    Until then nobody else changes anything: they would do it unseen, with the user on the way to a window that
    goes somewhere else, and the overview still has the keyboard, so nothing could be laid out."""
    guide = there = None
    if not o["dry-run"] and change:
        guide = show_off(change, o)
        try:
            change.do(keep, guide is not None)
            if guide:
                about = {*change.touched(), *(m["to"] for m in change.moves), *(change.went.get(m["from"], m["from"]) for m in change.moves)}
                wake([a for a, c in change.desk.windows.items() if c["workspace"]["id"] in about])
                there = change.landing()
        finally:
            if guide and not there:
                guide.tell(do="cancel")

    def finish():
        landed = guide.ready(*there) if guide else None
        if o["json"]:
            show(change.result(dry_run=o["dry-run"], shown=guide is not None, in_front=landed is True))
        elif not change:
            print("Nothing to change.")
        else:
            print("\n".join([("Would change:" if o["dry-run"] else what), *change.lines()]))
            if keep and not o["dry-run"] and (change.lua or change.renames):
                print("`liftoff undo` takes it back.")
    return finish


# ---- commands

def short(title, n=60):
    t = clean(title)
    return t if len(t) <= n else t[:n - 1] + "…"


def show(data):
    print(json.dumps(data, indent=2, ensure_ascii=False))


def processes():
    """pid -> (parent, name, the process group in front on its terminal)"""
    out = {}
    for d in os.listdir("/proc"):
        if d.isdigit():
            try:
                with open(f"/proc/{d}/stat", encoding="utf-8", errors="replace") as f:
                    s = f.read()
            except OSError:
                continue
            name, rest = s[s.index("(") + 1:s.rindex(")")], s[s.rindex(")") + 2:].split()
            out[int(d)] = (int(rest[1]), name, int(rest[5]))
    return out


def children(table):
    kids = {}
    for p, (parent, _, _) in table.items():
        kids.setdefault(parent, []).append(p)
    return kids


def is_shell(name):
    return name.lstrip("-") in ("bash", "zsh", "fish", "sh", "dash", "nu", "ksh", "elvish", "xonsh")


def place_of(pid):
    try:
        return os.readlink(f"/proc/{pid}/cwd")
    except OSError:
        return None


def shells(pid, table, kids):
    found, queue = [], [pid]
    while queue:
        for c in kids.get(queue.pop(0), []):
            (found if is_shell(table[c][1]) else queue).append(c)
    return found


def front(pid, table, kids):
    """What runs in the shell of a terminal, or None if that is only waiting for you."""
    root = next(iter(shells(pid, table, kids)), None)
    p = target = table[root][2] if root else 0
    while p > 0 and p in table and p != root:
        p = table[p][0]
    return target if root and p == root and target != root else None


def cwd(pid, table, kids, shared):
    """Where a window is working: for a terminal, where the shell in it is, or what runs in that."""
    found = shells(pid, table, kids)
    if shared or len(found) > 1:
        return None  # one process for several windows or tabs: no telling which
    if found:
        inner = front(pid, table, kids)
        return (place_of(inner) if inner else None) or place_of(found[0])
    return place_of(pid)


def state(desk, names):
    table = processes()
    kids = children(table)
    pids = [c["pid"] for c in desk.windows.values()]
    where = {m["id"]: m["name"] for m in desk.monitors}
    count = {}
    for c in desk.windows.values():
        count[c["workspace"]["id"]] = count.get(c["workspace"]["id"], 0) + 1
    return {
        "monitors": [{"name": m["name"], "focused": m["focused"], "active_workspace": m["activeWorkspace"]["id"], "width": m["width"], "height": m["height"], "scale": m["scale"]} for m in desk.monitors],
        "workspaces": [{"id": n, "monitor": desk.exist[n], "slot": (n - 1) % 10 + 1, "name": names.get(n), "active": n in desk.active.values(), "windows": count.get(n, 0)} for n in sorted(desk.exist)],
        "windows": [{
            "address": a, "class": c["class"], "title": c["title"], "workspace": label(c["workspace"]["id"]), "monitor": where.get(c["monitor"]),
            "x": c["at"][0], "y": c["at"][1], "width": c["size"][0], "height": c["size"][1], "floating": c["floating"], "fullscreen": bool(c["fullscreen"]),
            "focused": c.get("focusHistoryID") == 0, "pid": c["pid"], "cwd": cwd(c["pid"], table, kids, pids.count(c["pid"]) > 1), "group": c.get("grouped", []),
        } for a, c in sorted(desk.windows.items(), key=lambda w: (w[1]["workspace"]["id"] == PAD, w[1]["workspace"]["id"], w[1]["at"]))],
        "scratchpad": {"windows": count.get(PAD, 0), "monitor": next(iter(desk.pad_on or [desk.monitor_of(a) for a in desk.on_pad()]), None), "open": bool(desk.pad_on)},
        "tiles_beside": "Plugin liftoff " in hypr("plugin", "list"),
    }


def state_text(s):
    out = []
    def line(c):
        where = "  " + c["cwd"].replace(HOME, "~", 1) if c["cwd"] and c["cwd"] != HOME else ""
        return f"      {c['address']}  {c['class'] or '?'}  {short(c['title'])}{where}" + ("  floating" if c["floating"] else "")
    for m in s["monitors"]:
        out.append(m["name"] + (" (in use)" if m["focused"] else ""))
        for w in s["workspaces"]:
            if w["monitor"] != m["name"]:
                continue
            out.append(f"  {w['id']}" + (f" · {w['name']}" if w["name"] else "") + (" *" if w["active"] else "") + ("" if w["windows"] else "  (empty)"))
            out += [line(c) for c in s["windows"] if c["workspace"] == w["id"]]
    if s["scratchpad"]["windows"]:
        out += ["Scratchpad" + (" *" if s["scratchpad"]["open"] else ""), *(line(c) for c in s["windows"] if c["workspace"] == "scratchpad")]
    return "\n".join(out)


def do_state(args, o):
    few(args, 0, "state")
    desk = Desk()
    s = state(desk, read_names(desk))
    show(s) if o["json"] else print(state_text(s))


def do_name(args, o):
    if o["batch"] + o["stdin"] + o["current"] > 1:
        raise Oops("Use one of --batch, --stdin and --current.", 2)
    with alone():
        desk = Desk()
        names = read_names(desk)
        if o["stdin"]:
            few(args, 0, "name")
            given = from_json(sys.stdin.read())
            if not isinstance(given, dict):
                raise Oops('--stdin takes an object: {"1": "Trading", "2": null}', 2)
            wanted = list(given.items())
        elif o["batch"]:
            if not args or any("=" not in a for a in args):
                raise Oops("--batch takes 1=Trading 2=Comms", 2)
            wanted = [a.split("=", 1) for a in args]
        else:
            if not o["current"] and not args:
                raise Oops('Which one? liftoff name 1 "Trading"', 2)
            ws = desk.current if o["current"] else workspace(args.pop(0), names)
            if o["clear"] and args:
                raise Oops("A name or --clear, not both.", 2)
            if not o["clear"] and not args:
                show({"workspace": ws, "name": names.get(ws)}) if o["json"] else print(names.get(ws, ""))
                return
            wanted = [(ws, " ".join(args))]
        finish = carry_out(Change(desk, names, rename={workspace(k, names): check_name(v) for k, v in wanted}), o)
        finish()


def do_move(args, o):
    few(args, 2, "move", 2)
    if o["side"] and not o["beside"]:
        raise Oops("--side goes with --beside.", 2)
    with alone():
        desk = Desk()
        names = read_names(desk)
        move = {"window": desk.window(args[0]), "workspace": place(args[1], names)}
        if o["beside"]:
            if move["workspace"] == PAD:
                raise Oops("--beside is for workspaces. On the scratchpad Hyprland places windows.", 2)
            move.update(beside=desk.window(o["beside"]), side=side(o["side"]))
        finish = carry_out(Change(desk, names, moves=[move]), o)
        finish()


def do_swap(args, o):
    few(args, 2, "swap", 2)
    with alone():
        desk = Desk()
        names = read_names(desk)
        finish = carry_out(Change(desk, names, swaps=[[workspace(a, names) for a in args]]), o, "swap")
        finish()


def do_focus(args, o):
    if not args:
        raise Oops("Go where? liftoff focus 3", 2)
    desk = Desk()
    names, spec = read_names(desk), " ".join(args)
    pad = is_pad(args[0]) and len(args) > 1 or place(spec, names) == PAD if is_pad(args[0]) or is_pad(spec) else False
    ws = None if pad or spec.startswith("0x") else workspace(spec, names, need=False)
    away = pad_lua(False) if desk.in_pad else ""  # or it would stay in front of that
    if ws:
        lua, found = away + f'hl.dispatch(hl.dsp.focus({{ workspace = "{ws}" }})) ', {"workspace": ws, "name": names.get(ws)}
    else:
        try:
            if pad and is_pad(spec):
                w = min(desk.on_pad(), key=lambda a: used(desk.windows[a]), default=None)
                if not w:
                    raise Oops("There is nothing on the scratchpad.")
            else:
                w = desk.window(" ".join(args[1:]) if pad else spec)
                if pad and w not in desk.on_pad():
                    raise Oops(f"That one is not on the scratchpad:\n  {desk.say(w)}")
        except Oops as e:
            raise Oops(f"No workspace is called \"{spec}\", and no window either. `liftoff state` lists them.") if "No window" in str(e) else e
        lua = (pad_lua(True) if w in desk.on_pad() else away) + "".join(f"hl.dispatch(hl.dsp.{what}) " for what in (f'window.alter_zorder({{ mode = "top", window = "address:{w}" }})', f'focus({{ window = "address:{w}" }})'))
        found = {"window": w, "workspace": label(desk.windows[w]["workspace"]["id"])}
    dispatch(still(lua))
    if o["json"]:
        show({"ok": True, **found})


def packed(desk, monitor=None):
    """Pairs that close the gaps, on each monitor within its own ten."""
    tens = {}
    for n in sorted({c["workspace"]["id"] for c in desk.windows.values()} - {PAD}):
        if monitor in (None, desk.exist.get(n)):
            tens.setdefault((desk.exist.get(n), (n - 1) // 10), []).append(n)
    pairs = []
    for (_, ten), used in tens.items():
        for i, n in enumerate(used):
            if n != ten * 10 + i + 1:
                pairs.append([n, ten * 10 + i + 1])
    return pairs


def do_compact(args, o):
    few(args, 0, "compact")
    with alone():
        desk = Desk()
        if o["monitor"] and o["monitor"] not in desk.active:
            raise Oops(f"No monitor is called {o['monitor']}. There are: " + ", ".join(desk.active))
        finish = carry_out(Change(desk, read_names(desk), swaps=packed(desk, o["monitor"])), o, "compact")
        finish()


def from_json(text):
    try:
        return json.loads(text)
    except ValueError as e:
        raise Oops(f"That is not JSON: {e}", 2) from None


def side(s):
    if s is not None and (not isinstance(s, str) or s.lower() not in SIDES):
        raise Oops(f"A side is left, right, top or bottom, not {json.dumps(s)}.", 2)
    return SIDES[s.lower()] if s else "r"


def plan(desk, p):
    """Checks a plan and says what is wrong in terms of the plan."""
    def bad(what):
        raise Oops(f"The plan: {what}. `liftoff help apply` has the format.", 2)

    def number(n, what):
        if not isinstance(n, int) or isinstance(n, bool) or not 0 < n < 9000:
            bad(f"{what} should be a workspace number, not {json.dumps(n)}")
        return n

    if not isinstance(p, dict):
        bad("it should be an object")
    for k in p:
        if k not in SCHEMA["properties"]:
            bad(f"\"{k}\" means nothing, there are swaps, moves, layouts and names")
    swaps, moves, names = p.get("swaps") or [], p.get("moves") or [], p.get("names") or {}
    if not isinstance(swaps, list) or any(not isinstance(s, list) or len(s) != 2 for s in swaps):
        bad("swaps should be a list of pairs, [[2, 5]]")
    if not isinstance(moves, list) or any(not isinstance(m, dict) for m in moves):
        bad("moves should be a list of objects")
    if not isinstance(names, dict):
        bad('names should be an object, {"1": "Trading"}')
    layouts = p.get("layouts") or {}
    if not isinstance(layouts, dict):
        bad('layouts should be an object, {"1": "0xA:2 | 0xB/0xC"}')
    for k in (*layouts, *names):
        if is_pad(k):
            bad(f"the scratchpad has no {'layout' if k in layouts else 'name'}: windows can be moved there, and no more")
    if any(is_pad(n) for s in swaps for n in s):
        bad("the scratchpad has no number to swap: windows can be moved there, and no more")
    for k, v in layouts.items():
        if not re.fullmatch(r"[1-9][0-9]{0,3}", k):
            bad(f"\"{k}\" in layouts is not a workspace number")
        if not isinstance(v, str) or not v.strip():
            bad(f"layouts[\"{k}\"] should be a layout, like \"0xA:2 | 0xB/0xC\", not {json.dumps(v)}")
    if layouts and not oma_use():
        raise Oops(f"Layouts need oma-use, which is not installed: {OMA_USE}\nWithout it, use moves with beside and side. Nothing was changed.")
    out = []
    for i, m in enumerate(moves):
        for k in m:
            if k not in ("window", "workspace", "beside", "side"):
                bad(f"\"{k}\" in moves[{i}] means nothing")
        if not isinstance(m.get("window"), str) or not isinstance(m.get("beside") or "", str):
            bad(f"moves[{i}] needs a window, by its address")
        if m.get("side") and not m.get("beside"):
            bad(f"moves[{i}] has a side but no beside")
        move = {"window": desk.window(m["window"]), "workspace": PAD if is_pad(m.get("workspace")) else number(m.get("workspace"), f"moves[{i}].workspace")}
        if move["workspace"] == PAD and m.get("beside"):
            bad(f"moves[{i}] goes to the scratchpad, where nothing is beside anything")
        if m.get("beside"):
            move.update(beside=desk.window(m["beside"]), side=side(m.get("side")))
        out.append(move)
    for k in names:
        if not re.fullmatch(r"[1-9][0-9]{0,3}", k):
            bad(f"\"{k}\" in names is not a workspace number")
    return {"swaps": [[number(n, f"swaps[{i}]") for n in s] for i, s in enumerate(swaps)], "moves": out, "layouts": {number(int(k), "a workspace in layouts"): v for k, v in layouts.items()}, "rename": {int(k): check_name(v) for k, v in names.items()}}


def do_apply(args, o):
    few(args, 1, "apply")
    if args and args[0] != "-":
        try:
            with open(args[0], encoding="utf-8") as f:
                text = f.read()
        except (OSError, UnicodeDecodeError) as e:
            raise Oops(f"Could not read {args[0]}: {getattr(e, 'strerror', None) or e}") from None
    elif not args and sys.stdin.isatty():
        raise Oops("Which plan? liftoff apply plan.json, or pipe one in. `liftoff help apply` has the format.", 2)
    else:
        text = sys.stdin.read()
    p = from_json(text)
    with alone():
        desk = Desk()
        change = Change(desk, read_names(desk), **plan(desk, p))
        change.check_layouts()
        finish = carry_out(change, o, "apply")
        finish()


def do_undo(args, o):
    few(args, 0, "undo")
    with alone():
        desk, was = Desk(), read(UNDO)
        if not was or was.get("session") != desk.session:
            raise Oops("Nothing to undo.")
        names = read_names(desk)
        swaps = [s for s in reversed(was["swaps"])]
        # First the numbers go back, so whole workspaces return as they are; then any window still out of place.
        back = Change(desk, names, swaps=swaps)
        moves, done = [], set()
        for a, n in was["windows"].items():
            n = PAD if is_pad(n) else n
            if a in back.at and back.at[a] != n and a not in done:
                moves.append({"window": a, "workspace": n})
                done.update(desk.windows[a].get("grouped", []))
        change = Change(desk, names, swaps=swaps, moves=moves, restore={int(n): v for n, v in was["names"].items()}, floats=was.get("floats"))
        gone = [a for a in was["windows"] if a not in desk.windows]
        finish = carry_out(change, {**o, "undoing": True}, what=f"Took back the last {was['what']}.")
        if not o["dry-run"]:
            os.unlink(UNDO)
        finish()
    if was.get("layouts") and not o["json"]:
        print("How the tiles were split before is not kept, so that stays as it is.")
    if gone and not o["json"]:
        print(f"{len(gone)} window{'s have' if len(gone) > 1 else ' has'} closed since.")


# ---- saved workspaces
#
# One JSON file each, made to be read and edited by hand. The layout is a tree: a split
# has a side "a" and a side "b", a leaf is a window and how to start it.

TERMINALS = {"foot": "foot", "footclient": "foot", "alacritty": "alacritty", "kitty": "kitty", "ghostty": "ghostty", "wezterm": "wezterm",
             "wezterm-gui": "wezterm", "st": "st", "xterm": "xterm"}
# Part of the path of its program -> what starts it.
CHROMIUMS = {"brave": ("brave", "brave-browser"), "google/chrome": ("google-chrome-stable", "google-chrome"), "chromium": ("chromium", "chromium-browser"),
             "msedge": ("microsoft-edge-stable", "microsoft-edge"), "vivaldi": ("vivaldi", "vivaldi-stable"), "helium": ("helium", "helium-browser")}
FIREFOXES = ("firefox", "librewolf", "zen-browser", "zen", "waterfox")
EDITORS = ("nvim", "vim", "vi", "hx", "helix", "nano", "micro", "emacs", "kak")
TUIS = ("lazygit", "lazydocker", "gitui", "tig", "btop", "htop", "top", "nvtop", "yazi", "ranger", "nnn", "lf", "k9s", "ncdu", "bluetui", "impala", "wiremix", "cava", "ncspot", "spotify_player")
KINDS = ("terminal", "webapp", "browser", "app")
SECRET = re.compile(r"token|secret|passw|passphrase|\bpwd\b|api[-_]?key|access[-_]?key|private[-_]?key|\bauth\b|authoriz|oauth|bearer|credential|cookie|signature|\bsig\b", re.I)
LOOKS_SECRET = re.compile(r"\b(sk|pk|rk)[-_][\w-]{12,}|\bgh[a-z]_\w{16,}|github_pat_\w+|\bglpat-|\bxox[a-z]-|\bA[KS]IA[A-Z0-9]{12,}|\beyJ[\w-]{10,}\.|(?<![\w/.-])(?=[\w+-]*\d)(?=[\w+-]*[a-z])(?=[\w+-]*[A-Z])[\w+-]{32,}={0,2}(?![\w/.-])")


def slug(name):
    n = clean(name)
    return re.sub(r"[\W_]+", "-", n.lower()).strip("-") or "-".join(f"{ord(c):x}" for c in n[:12])


def tilde(path):
    return "~" + path[len(HOME):] if path == HOME or path.startswith(HOME + "/") else path


def secret(text):
    return bool(SECRET.search(text) or LOOKS_SECRET.search(text))


def clean_url(url):
    """Without a login in it, and without parameters that look like a key."""
    try:
        u = urllib.parse.urlsplit(url)
        host = u.netloc.rpartition("@")[2]
        query = "&".join(p for p in u.query.split("&") if p and not secret(urllib.parse.unquote(p)))
        return urllib.parse.urlunsplit((u.scheme, host, u.path, query, "" if secret(urllib.parse.unquote(u.fragment)) else u.fragment))
    except ValueError:
        return None


def clean_args(args):
    """What a program was started with, less anything that looks like a secret; and whether there was any."""
    out, skip, found = [], False, False
    for a in args:
        if skip and not a.startswith("-"):
            skip = False
            continue
        skip = False
        flag, eq, value = a.partition("=")
        if a.startswith("--password-store="):  # which keyring, not a password
            out.append(a)
        elif re.match(r"[a-z][a-z0-9+.-]*://", value if eq and a.startswith("-") else a, re.I):
            url = clean_url(value if eq and a.startswith("-") else a)
            if url and not LOOKS_SECRET.search(url):
                out.append(flag + "=" + url if eq and a.startswith("-") else url)
            else:
                found = True
        elif secret(a) and not (a.startswith("/") and not LOOKS_SECRET.search(a)):
            found = True
            skip = a.startswith("-") and not eq
        else:
            out.append(a)
    return out, found


def argv(pid):
    try:
        with open(f"/proc/{pid}/cmdline", encoding="utf-8", errors="replace") as f:
            a = f.read().rstrip("\0").split("\0")
    except OSError:
        return []
    # Chromium writes its own over it, as one long line.
    return a[0].split(" ") if len(a) == 1 and " " in a[0] and not os.path.exists(a[0]) else a if a[0] else []


_entries = None


def entries():
    """The apps there are, by their .desktop files: id, class, command."""
    global _entries
    if _entries is None:
        _entries = []
        share = [os.environ.get("XDG_DATA_HOME") or HOME + "/.local/share", *(os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share").split(":"), "/var/lib/flatpak/exports/share"]
        for d in dict.fromkeys(share):
            with contextlib.suppress(OSError):
                for f in sorted(os.listdir(d + "/applications")):
                    if not f.endswith(".desktop"):
                        continue
                    with contextlib.suppress(OSError, ValueError, IndexError):
                        with open(f"{d}/applications/{f}", encoding="utf-8", errors="replace") as h:
                            main = h.read().split("[Desktop Entry]", 1)[1].split("\n[", 1)[0]
                        keys = dict(re.findall(r"^(\w+)\s*=\s*(.*?)\s*$", main, re.M))
                        run = [a for a in shlex.split(keys.get("Exec", "")) if not re.fullmatch(r"%[a-zA-Z]", a) and not a.startswith("@@")]
                        if run:
                            _entries.append({"id": f[:-8], "class": keys.get("StartupWMClass", ""), "exec": run})
    return _entries


def by_class(cls):
    low = cls.lower()
    if not low:
        return None
    for fits in (lambda e: e["class"].lower() == low, lambda e: e["id"].lower() == low, lambda e: e["id"].lower().rpartition(".")[2] == low):
        for e in entries():
            if fits(e):
                return e["exec"]
    return None


def first(names):
    return next((n for n in names if shutil.which(n)), names[0])


def page(url):
    """How Chromium puts the address of a web app in the class of its window."""
    u = urllib.parse.urlsplit(url)
    return ((u.hostname or "") + "_" + (u.path or "/")).replace("/", "_")


def web(c, args, shared, app, before):
    """A web app's window, or None if this is a browser's own."""
    m = re.fullmatch(r"[A-Za-z]+-(.+)-(Default|Guest_Profile|Profile_[0-9]+)", c["class"])
    own = [a[6:] for a in args if a.startswith("--app=")]
    if not m and not own:
        return None
    at, profile = m.groups() if m else ("", "Default")
    where = [a for a in args if a.startswith("--user-data-dir=")] if own else []  # a browser of its own
    if profile != "Default":
        where.append("--profile-directory=" + profile.replace("_", " "))
    spec = {"kind": "webapp", "app": app}
    if re.fullmatch(r"[a-p]{32}", at):
        return {**spec, "url": None, "args": [*where, "--app-id=" + at]}, None
    known = own[-1:] if own and (page(own[-1]) == at or not shared) else []
    known = known or [u for u in before if page(u) == at]
    known = known or [a for e in entries() for a in (x.removeprefix("--app=") for x in e["exec"][1:]) if re.match(r"https?://", a) and page(a) == at]
    note = None
    if known:
        url = clean_url(known[0])
    elif "_" in at:
        host, _, path = at.partition("_")
        local = re.fullmatch(r"localhost|[\d.]+", host)
        url = ("http://" if local else "https://") + host + re.sub("^_", "/", path).replace("_", "/")
        note = f"The address {url} is read off the window" + (", without its port" if local else "") + ": check it."
    else:
        return None
    return {**spec, "url": url, **({"args": where} if where else {})}, note


def running(pid, table, kids):
    """The program in a terminal, if it is one to start again: an editor with its files, or the likes of lazygit."""
    root, found = pid, front(pid, table, kids)
    if not found:
        direct = kids.get(root, [])
        found = direct[0] if len(direct) == 1 and not is_shell(table[direct[0]][1]) else None
    args = argv(found) if found else []
    if args and os.path.basename(args[0]).startswith("python") and len(args) > 1:
        args = args[1:]
    name = os.path.basename(args[0]) if args else ""
    if name in EDITORS:
        at = place_of(found) or "/"
        return [name, *(a for a in args[1:] if not a.startswith(("-", "+")) and not LOOKS_SECRET.search(a) and os.path.exists(os.path.join(at, a)))]
    return [name] if name in TUIS else None


# ---- chats in terminals
#
# Which chat a coding agent in a terminal is on, and the command that goes back to it. Asked in this
# order: the program itself, by a file it keeps while it runs; the user's own adapters; those here.

_ID = r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"
# id_flags come before the id on a command line, fd_regex finds it in the path of a file held open. With
# path, a session may be named by its file too; with id, only an id like that will do. once: what runs and
# ends, which is no chat.
ADAPTERS = [
    {"match": ["claude"], "id_flags": ["--resume", "-r", "--session-id"], "fd_regex": rf"/projects/[^/]+/({_ID})\.jsonl$",
     "resume": ["claude", "--resume", "{id}"], "continue": ["claude", "--continue"],
     "once": ["-p", "--print", "mcp", "config", "doctor", "update", "install", "plugin", "auth", "setup-token", "agents"]},
    {"match": ["codex"], "id_flags": ["resume"], "fd_regex": rf"/sessions/(?:\d+/)*rollout-[^/]*?({_ID})\.jsonl$",
     "resume": ["codex", "resume", "{id}"], "continue": ["codex", "resume", "--last"],
     "once": ["exec", "e", "review", "login", "logout", "mcp", "mcp-server", "app-server", "apply", "completion", "sandbox", "cloud"]},
    {"match": ["omp"], "id_flags": ["--resume", "-r", "--session", "--restore", "--session-id"], "fd_regex": r"/sessions/[^/]+/[^/]*_([A-Za-z0-9-]+)\.jsonl$", "path": True,
     "resume": ["omp", "--resume", "{id}"], "continue": ["omp", "--continue"], "once": ["-p", "--print", "--export"]},
    # Its --resume takes no id, that only opens a list.
    {"match": ["pi"], "id_flags": ["--session", "--session-id"], "fd_regex": r"/sessions/[^/]+/[^/]*_([A-Za-z0-9-]+)\.jsonl$", "path": True,
     "resume": ["pi", "--session", "{id}"], "continue": ["pi", "--continue"],
     "once": ["-p", "--print", "--export", "--list-models", "--no-session", "install", "remove", "uninstall", "update", "list", "config", "auth", "mcp"]},
    {"match": ["opencode"], "id_flags": ["-s", "--session"], "fd_regex": r"/(ses_[A-Za-z0-9]+)(?:\.json)?$",
     "resume": ["opencode", "-s", "{id}"], "continue": ["opencode", "-c"],
     "once": ["run", "serve", "web", "acp", "mcp", "debug", "providers", "auth", "agent", "upgrade", "uninstall", "models", "stats", "export", "import", "github", "session", "plugin", "plug", "db"]},
    # A number here is a place in a list, which is another chat tomorrow.
    {"match": ["gemini"], "id_flags": ["--resume", "-r"], "id": _ID, "resume": ["gemini", "--resume", "{id}"], "continue": ["gemini", "--resume", "latest"],
     "once": ["-p", "--prompt", "--list-sessions", "--delete-session", "mcp", "extensions", "skills", "hooks"]},
    {"match": ["aider"], "continue": ["aider", "--restore-chat-history"], "files": True, "once": ["-m", "--message", "--msg", "-f", "--message-file"]},
]
RUNTIMES = re.compile(r"node|nodejs|bun|bunx|deno|npx|npm|pnpm|yarn|tsx|uv|uvx|pipx|python[\d.]*")
# Packages whose script is only called cli.js or so.
PACKAGES = {"@oh-my-pi/pi-coding-agent": "omp", "@earendil-works/pi-coding-agent": "pi", "@mariozechner/pi-coding-agent": "pi", "@anthropic-ai/claude-code": "claude",
            "@openai/codex": "codex", "@google/gemini-cli": "gemini", "opencode-ai": "opencode", "aider-chat": "aider"}


def adapters():
    """The user's own, by file name, then those here; and what is wrong with the user's."""
    own, notes = [], []
    try:
        files = sorted(f for f in os.listdir(CHATS) if f.endswith(".json") and not f.startswith("."))
    except OSError:
        files = []

    def texts(v):
        return isinstance(v, list) and bool(v) and all(isinstance(a, str) and a for a in v)
    for f in files:
        try:
            with open(os.path.join(CHATS, f), encoding="utf-8") as h:
                found = json.load(h)
            for e in found if isinstance(found, list) else [found]:
                if not isinstance(e, dict):
                    raise ValueError("it should be an object, or a list of them")
                e = {k: v for k, v in e.items() if k in ("match", "id_flags", "fd_regex", "resume", "continue") and v is not None}
                if isinstance(e.get("match"), str):
                    e["match"] = [e["match"]]
                for k in ("match", "id_flags", "resume", "continue"):
                    if k in e and not texts(e[k]):
                        raise ValueError(f"{k} should be a list of text")
                if "match" not in e or not ("resume" in e or "continue" in e):
                    raise ValueError("it needs match, and resume or continue")
                if "resume" in e and not any("{id}" in a for a in e["resume"]):
                    raise ValueError('resume has no "{id}" in it')
                if "fd_regex" in e and (not isinstance(e["fd_regex"], str) or re.compile(e["fd_regex"]).groups < 1):
                    raise ValueError("fd_regex should be a pattern with the id in (brackets)")
                own.append(e)
        except (OSError, ValueError, RecursionError, re.error) as e:
            notes.append(f"{tilde(os.path.join(CHATS, f))} is left out: {e}.")
    return own + ADAPTERS, notes


def programs(args):
    """What a command line may be called, the likeliest first, and what follows that: for node and
    the like it is the script that counts."""
    if not args:
        return [], []
    base = os.path.basename(args[0]).removesuffix(".exe")
    if not RUNTIMES.fullmatch(base):
        return [base.lstrip("-")], args[1:]
    i = 1
    while i < len(args):
        a = args[i]
        if a in ("-e", "--eval", "-c", "-p", "--print"):
            return [], []  # code, not a script
        if a in ("-r", "--require", "--import", "--loader", "--experimental-loader", "--env-file", "--from", "--with", "--python", "-X", "-W", "--package"):
            i += 2
        elif a.startswith("-") or i <= 2 and a in ("run", "x", "exec", "dlx", "tool"):
            i += 1
        else:
            break
    if i >= len(args):
        return [], []
    script = args[i]
    base = os.path.basename(script)
    called = [base, re.sub(r"(?<=\w)@[^/@]*$", "", base)]  # npx omp@latest
    bare = re.sub(r"\.([cm]?[jt]s|exe)$", "", base)
    if bare != "pi":  # pi.js is anybody's
        called.append(bare)
    called += [name for package, name in PACKAGES.items() if re.search(rf"(^|/){re.escape(package)}(@[^/]*)?(/|$)", script)]
    return list(dict.fromkeys(called)), args[i + 1:]


def below(pid, kids):
    """A process and all under it, level by level."""
    out = [pid]
    for p in out:
        out += [k for k in sorted(kids.get(p, [])) if k not in out]
    return out


def stat_of(pid):
    try:
        with open(f"/proc/{pid}/stat", encoding="utf-8", errors="replace") as f:
            return f.read().rpartition(")")[2].split()
    except OSError:
        return []


def terminal_of(pid):
    return (stat_of(pid) + ["0"] * 5)[4]


def began(pid):
    """When a process started, in seconds since 1970, or 0."""
    try:
        ticks = int(stat_of(pid)[19])
        with open("/proc/stat", encoding="utf-8") as f:
            return int(re.search(r"^btime (\d+)", f.read(), re.M)[1]) + ticks / os.sysconf("SC_CLK_TCK")
    except (OSError, ValueError, IndexError, TypeError):
        return 0


def told(pid):
    """What a program says itself about how to come back to where it is: command, folder, and whether
    something secret was left out. None if it says nothing, or nothing of use."""
    path = os.path.join(os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}", "liftoff", "resume", str(pid))
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC)
        with os.fdopen(fd, "rb") as f:
            s = os.fstat(fd)
            # One from before the process is of another that had its number.
            if not stat.S_ISREG(s.st_mode) or s.st_uid != os.getuid() or s.st_size > 65536 or s.st_mtime < began(pid) - 10:
                return None
            d = json.loads(f.read(65537))
    except (OSError, ValueError, RecursionError):
        return None
    d = {"cmd": d} if isinstance(d, list) else d if isinstance(d, dict) else {}
    cmd, at = d.get("cmd"), d.get("cwd")
    if not isinstance(cmd, list) or not cmd or not all(isinstance(a, str) and len(a) < 4096 and a.isprintable() for a in cmd) or not cmd[0] or cmd[0].startswith("-") or LOOKS_SECRET.search(cmd[0]) or "=" in cmd[0]:
        return None
    rest, lost = clean_args(cmd[1:])
    at = os.path.expanduser(at) if isinstance(at, str) and "\0" not in at else ""
    return [cmd[0], *rest], at if os.path.isabs(at) and os.path.isdir(at) else None, lost


def chat_id(e, args, pids, at):
    """The id of the chat, if it is certain: one session file is open, or it is on the command line."""
    def fits(v):
        if e.get("path") and ("/" in v or v.endswith(".jsonl")):
            v = os.path.normpath(os.path.join(at, os.path.expanduser(v)))
            return v if os.path.isfile(v) and v.isprintable() and not LOOKS_SECRET.search(v) else None
        return v if re.fullmatch(e.get("id") or r"[A-Za-z0-9][\w.:@+-]{0,199}", v) and not secret(v) else None
    # An open file is of now, the command line of when it started.
    for p in pids if e.get("fd_regex") else ():
        found = set()
        with contextlib.suppress(OSError):
            for fd in os.listdir(f"/proc/{p}/fd"):
                with contextlib.suppress(OSError):
                    m = re.search(e["fd_regex"], os.readlink(f"/proc/{p}/fd/{fd}"))
                    if m and m[1]:
                        found.add(m[1])
        if found:
            one = fits(found.pop()) if len(found) == 1 else None
            if one:
                return one
            break
    if "--" in args:
        args = args[:args.index("--")]
    # A fork gets an id of its own, and the one it is of is not it.
    flags = [f for f in e.get("id_flags", []) if f == "--session-id" or not any(a.startswith("--fork") for a in args)]
    out = None
    for i, a in enumerate(args):
        flag, eq, value = a.partition("=")
        if a in flags and i + 1 < len(args):
            out = fits(args[i + 1]) or out
        elif eq and flag in flags:
            out = fits(value) or out
    return out


def chat(pid, table, kids, known):
    """The chat in a terminal: the command that goes back to it, its folder, and what to know about that.
    None if there is none."""
    inner = front(pid, table, kids)
    if not inner:  # one that was started without a shell
        direct = kids.get(pid, [])
        inner = direct[0] if len(direct) == 1 and not is_shell(table[direct[0]][1]) else None
    if not inner:
        return None
    # What an editor has in a terminal of its own is not what the window is, nor what a program runs out of sight.
    editor = any(c in EDITORS + TUIS for c in programs(argv(inner))[0])
    line = [inner] if editor else [p for p in below(inner, kids) if terminal_of(p) == terminal_of(inner)]
    for p in reversed(line):
        said = told(p)
        if said:
            cmd, at, lost = said
            return cmd, at or place_of(p), f"{os.path.basename(cmd[0])}: left out something that looks like a secret." if lost else None
    for p in line:
        called, args = programs(argv(p))
        e = next((e for e in known if any(c in e["match"] for c in called)), None)
        if not e:
            continue
        once = e.get("once", [])
        if any(a.partition("=")[0] in once for a in args if a.startswith("-")) or args and args[0] in once:
            return None
        at, name = place_of(p), e["match"][0]
        found = chat_id(e, args, [q for q in below(p, kids) if q in line], at or "/") if e.get("resume") else None
        if found:
            cmd, lost = clean_args([a.replace("{id}", found) for a in e["resume"]])
            if not lost:
                return cmd, at, None
        if not e.get("continue"):
            return None
        cmd, _ = clean_args(e["continue"])
        if e.get("files"):  # only where it is plain that it is a file: --env-file is one too
            for i, a in enumerate(args):
                before = args[i - 1] if i else ""
                if not a.startswith("-") and (before in ("--file", "--read") or not before.startswith("-")) and not LOOKS_SECRET.search(a) and a.isprintable() and os.path.isfile(os.path.join(at or "/", a)):
                    cmd += [before, a] if before == "--read" else [a]
        return (cmd, at, f"Which chat {name} is on cannot be told: it will open the last one in {tilde(at) if at else 'its folder'}.") if cmd else None
    return None


def describe_window(c, table, kids, shared, before, known=()):
    """How to start a window like this one again, and what to know about that. before: the addresses
    of web apps in what was saved last."""
    args, cls = argv(c["pid"]), c["class"]
    program = args[0] if args else ""
    base, name = {"class": cls, "title": "" if secret(c["title"]) else short(c["title"], 80)}, os.path.basename(program)
    term = TERMINALS.get(name) or TERMINALS.get(table.get(c["pid"], (0, "", 0))[1]) or TERMINALS.get(cls.lower())
    if term:
        at = cwd(c["pid"], table, kids, shared)
        talk = None if shared else chat(c["pid"], table, kids, known)
        cmd, at, note = (talk[0], talk[1] or at, talk[2]) if talk else (None if shared else running(c["pid"], table, kids), at, None)
        return {"kind": "terminal", "app": term, "cwd": tilde(at) if at else "~", **({"cmd": cmd} if cmd else {}), **base}, \
            note if at else f"Which folder {cls} \"{short(c['title'], 30)}\" is in cannot be told: it will open at home."
    low = program.lower()
    family = next((names for part, names in CHROMIUMS.items() if part in low), None) if "electron" not in low else None
    if family:
        found = web(c, args, shared, first(family), before)
        if found:
            return {**found[0], **base}, found[1]
        keep = [a for a in args if a.startswith("--user-data-dir=")]
        return {"kind": "browser", "app": first(family), "url": None, **({"args": keep} if keep else {}), **base}, None
    if name.removesuffix("-bin") in FIREFOXES or cls.lower() in FIREFOXES:
        return {"kind": "browser", "app": name.removesuffix("-bin") if shutil.which(name.removesuffix("-bin")) else first(FIREFOXES), "url": None, **base}, None

    run, lost, note = None, False, None
    code = any(re.fullmatch(r"-(c|e|lc|ic)|--eval|--command", a) for a in args[1:]) or any("\n" in a or len(a) > 1000 for a in args)
    if program and not code and "/.mount_" not in program and not program.startswith("/app/") and shutil.which(program):
        rest, lost = clean_args(args[1:])
        rest = [a for a in rest if a not in ("--gapplication-service", "--no-startup-window", "--background", "--hidden", "--daemon")]
        run = [name if os.path.dirname(shutil.which(name) or "") in ("/usr/bin", "/bin", "/usr/local/bin") and os.path.realpath(shutil.which(name)) == os.path.realpath(program) else program, *rest]
    elif by_class(cls):
        run, lost = clean_args(by_class(cls))
    if lost:
        note = f"{cls}: left out something that looks like a secret."
    if not run:
        note = f"How to start {cls or 'a window'} cannot be told: put it in \"exec\"."
    at = place_of(c["pid"]) if run else None
    return {"kind": "app", "exec": run, **({"cwd": tilde(at)} if at and at not in (HOME, "/") and os.path.isdir(at) else {}), **base}, note


def area_of(m):
    """The part of a monitor windows can have."""
    turned, r, k = m.get("transform", 0) % 2, m.get("reserved") or [0, 0, 0, 0], m.get("scale") or 1
    w, h = (m["height"], m["width"]) if turned else (m["width"], m["height"])
    return m.get("x", 0) + r[0], m.get("y", 0) + r[1], w / k - r[0] - r[2], h / k - r[1] - r[3]


def hole(area, rects):
    """What is left of it: where the tile of a fullscreen window is."""
    x, y, w, h = area
    xs = sorted({x, x + w, *(v for r in rects for v in (r[0], r[0] + r[2]))})
    ys = sorted({y, y + h, *(v for r in rects for v in (r[1], r[1] + r[3]))})
    free = [(a, c, b, d) for a, b in zip(xs, xs[1:]) for c, d in zip(ys, ys[1:]) if b - a > 40 and d - c > 40
            and not any(r[0] < (a + b) / 2 < r[0] + r[2] and r[1] < (c + d) / 2 < r[1] + r[3] for r in rects)]
    if not free:
        return area
    a, c, b, d = min(f[0] for f in free), min(f[1] for f in free), max(f[2] for f in free), max(f[3] for f in free)
    return a, c, b - a, d - c


def tree(tiles):
    """[(rectangle, leaf)] -> the splits that make it. Of columns side by side the outer one is split
    off first, so that every split can be set by a window right next to it."""
    if len(tiles) == 1:
        return tiles[0][1]
    for i, split in enumerate("hv"):
        row = sorted(tiles, key=lambda t: t[0][i])
        lo, hi = row[0][0][i], max(r[i] + r[i + 2] for r, _ in row)
        for n in range(1, len(row)):
            end, start = max(r[i] + r[i + 2] for r, _ in row[:n]), row[n][0][i]
            if end <= start + 2 and hi > lo:
                return {"split": split, "ratio": round(((end + start) / 2 - lo) / (hi - lo), 4), "a": tree(row[:n]), "b": tree(row[n:])}
    row = sorted(tiles, key=lambda t: t[0][:2])  # they overlap: not tiles as we know them
    return {"split": "h", "ratio": round(1 / len(row), 4), "a": tree(row[:1]), "b": tree(row[1:])}


def leaves(node):
    if not node:
        return []
    return [*leaves(node["a"]), *leaves(node["b"])] if "split" in node else [node]


def every(saved):
    """All its windows, tabs behind others too, in the order they are started."""
    return [w for leaf in [*leaves(saved.get("layout")), *(saved.get("floating") or [])] for w in (leaf, *(leaf.get("tabs") or []))]


def capture(desk, ws, before=(), table=None):
    """The layout and the floating windows of a workspace, and what to say about them."""
    table = table or processes()
    kids = children(table)
    pids = [c["pid"] for c in desk.windows.values()]
    here = {a: c for a, c in desk.windows.items() if c["workspace"]["id"] == ws}
    on = desk.exist.get(ws) if ws != PAD else next(iter(desk.pad_on or [desk.monitor_of(a) for a in here]), None)
    monitor = next((m for m in desk.monitors if m["name"] == on), desk.monitors[0])
    known, notes = adapters()
    area, specs, behind = area_of(monitor), {}, set()
    for a, c in here.items():
        specs[a], note = describe_window(c, table, kids, pids.count(c["pid"]) > 1, before, known)
        if note and note not in notes:
            notes.append(note)
    for a, c in here.items():
        group = [t for t in c.get("grouped", []) if t in here]
        if len(group) > 1 and a == next((t for t in group if not here[t].get("hidden")), group[0]):
            specs[a]["tabs"] = [specs[t] for t in group if t != a]
            behind.update(t for t in group if t != a)
    front_ = {a: c for a, c in here.items() if a not in behind}
    rects = {a: (*c["at"], *c["size"]) for a, c in front_.items() if not c["floating"] and not c["fullscreen"]}
    for a, c in front_.items():
        if not c["floating"] and c["fullscreen"]:
            rects[a] = hole(area, list(rects.values()))
    floating = [{**specs[a], "x": round((c["at"][0] - area[0]) / area[2], 4), "y": round((c["at"][1] - area[1]) / area[3], 4), "w": round(c["size"][0] / area[2], 4), "h": round(c["size"][1] / area[3], 4)}
                for a, c in front_.items() if c["floating"]]
    return tree([(rects[a], specs[a]) for a in rects]) if rects else None, floating, notes


def say_window(w):
    if w["kind"] == "terminal":
        cmd = w.get("cmd")
        return " ".join(p for p in (w.get("app") or "terminal", w.get("cwd") or "", "(" + (cmd if isinstance(cmd, str) else shlex.join(cmd)) + ")" if cmd else "") if p)
    if w["kind"] in ("webapp", "browser") and w.get("url"):
        return re.sub(r"^https?://(www\.)?|/$", "", w["url"])
    if w["kind"] == "webapp":
        return w.get("title") or "web app"
    if w["kind"] == "browser":
        return (w.get("app") or "browser") + " (new window)"
    run = w.get("exec")
    return os.path.basename((shlex.split(run) if isinstance(run, str) else run)[0]) if run else (w.get("class") or "?") + " (no command)"


def glance(w):
    """What a picture of a saved window needs: whose it is, its title, and where. Never how it is started."""
    url, run = urllib.parse.urlsplit(clean_url(w.get("url") or "") or ""), w.get("cmd") if w["kind"] == "terminal" else w.get("exec")
    run = shlex.split(run) if isinstance(run, str) else run
    program = os.path.basename(run[0]) if run else ""
    site, title, folder = url.netloc.removeprefix("www.") or os.path.basename(url.path), short(w.get("title") or "", 80), w.get("cwd") or ""
    other = {"terminal": "utilities-terminal", "app": ""}.get(w["kind"], "web-browser")  # these are icons as well
    title = title if title and not secret(title) else site or program or w.get("app") or w.get("class") or w["kind"]
    # Of an app it is only where that was started from.
    hint = site if w["kind"] in ("webapp", "browser") else tilde(folder) if w["kind"] == "terminal" and not LOOKS_SECRET.search(folder) else ""
    out = {"class": w.get("class") or w.get("app") or program or other, "title": title, "hint": "" if hint in title else hint}
    return {**out, "tabs": [glance(t) for t in w["tabs"]]} if w.get("tabs") else out


def picture(saved):
    """A saved workspace as it is drawn: the splits, and what is in them."""
    def node(n):
        return {**n, "a": node(n["a"]), "b": node(n["b"])} if "split" in n else glance(n)
    return {"layout": node(saved["layout"]) if saved["layout"] else None, "floating": [{**glance(w), **{k: w[k] for k in "xywh" if k in w}} for w in saved["floating"]]}


def check_saved(d, stem, inside=""):
    """What a file says, made whole, or what is wrong with it: these are written by hand too.
    inside: where in the file this workspace is, in one with several."""
    def bad(where, what):
        where = inside.rstrip(".") if inside and where == "it" else inside + where
        raise Oops(f"{stem}.json: {where} {what}. `liftoff help {'session' if inside else 'save'}` has the format.")

    def window(w, where):
        if not isinstance(w, dict):
            bad(where, "should be a window or a split")
        w = dict(w)
        w.setdefault("kind", "app" if w.get("exec") else "webapp" if w.get("url") else "terminal")
        if w["kind"] not in KINDS:
            bad(where + ".kind", "is one of " + ", ".join(KINDS))
        for k in ("app", "cwd", "url", "class", "title"):
            if w.get(k) is not None and not isinstance(w[k], str):
                bad(f"{where}.{k}", "should be text")
        for k in ("exec", "cmd", "args"):
            v = w.get(k)
            if v is not None and not (isinstance(v, str) and k != "args") and not (isinstance(v, list) and all(isinstance(a, str) for a in v)):
                bad(f"{where}.{k}", "should be a list of text")
            if isinstance(v, str):
                try:
                    shlex.split(v)
                except ValueError:
                    bad(f"{where}.{k}", "has a quote that is not closed")
        if w.get("url") and not re.match(r"(https?|file)://|about:", w["url"], re.I):
            bad(where + ".url", "should start with https://")
        if w.get("tabs") is not None:
            if not isinstance(w["tabs"], list):
                bad(where + ".tabs", "should be a list of windows")
            w["tabs"] = [window(t, f"{where}.tabs[{i}]") for i, t in enumerate(w["tabs"])]
        return w

    def node(n, where):
        if not isinstance(n, dict) or "split" not in n:
            return window(n, where)
        split = {"h": "h", "v": "v", "horizontal": "h", "vertical": "v"}.get(n["split"]) if isinstance(n["split"], str) else None
        ratio = n.get("ratio", 0.5)
        if not split:
            bad(where + ".split", 'is "h", side by side, or "v", one above the other')
        if not isinstance(ratio, (int, float)) or isinstance(ratio, bool) or not 0 < ratio < 1:
            bad(where + ".ratio", "is the share of a, between 0 and 1")
        return {"split": split, "ratio": ratio, "a": node(n.get("a"), where + ".a"), "b": node(n.get("b"), where + ".b")}

    if not isinstance(d, dict):
        bad("it", "should be an object")
    floating = d.get("floating") or []
    if not isinstance(floating, list):
        bad("floating", "should be a list of windows")
    out = {**d, "name": check_name(d.get("name")) or stem, "slug": stem, "layout": node(d["layout"], "layout") if d.get("layout") else None, "floating": []}
    for i, w in enumerate(floating):
        w = window(w, f"floating[{i}]")
        for k in "xywh":
            if k in w and (not isinstance(w[k], (int, float)) or isinstance(w[k], bool)):
                bad(f"floating[{i}].{k}", "is a share of the screen, like 0.25")
        out["floating"].append(w)
    if not every(out):
        bad("it", "has no windows")
    return out


def saved_path(s, at=SAVED):
    return os.path.join(at, s + ".json")


def load_saved(stem):
    try:
        with open(saved_path(stem), encoding="utf-8") as f:
            return check_saved(json.load(f), stem)
    except ValueError as e:
        raise Oops(f"{saved_path(stem)} is not JSON: {e}") from None
    except OSError as e:
        raise Oops(f"Could not read {saved_path(stem)}: {e.strerror}") from None


def saved_stems(at=SAVED):
    try:
        return sorted(f[:-5] for f in os.listdir(at) if f.endswith(".json") and not f.startswith("."))
    except OSError:
        return []


def live(names, name):
    """The workspace that has this name now."""
    return next((n for n, v in sorted(names.items()) if v.lower() == name.lower()), None)


def saved_list(names):
    out = []
    for s in saved_stems():
        try:
            d = load_saved(s)
            out.append({"name": d["name"], "slug": s, "windows": len(every(d)), "apps": [say_window(w) for w in every(d)], "open": live(names, d["name"]), "path": saved_path(s), **picture(d)})
        except Oops as e:
            out.append({"name": s, "slug": s, "windows": 0, "apps": [], "open": None, "path": saved_path(s), "error": str(e)})
    return out


def find_saved(spec, at=SAVED):
    """Its file, by name, whole or in part. The same goes for sessions, which have a folder of their own."""
    stems, low = saved_stems(at), clean(spec).lower()
    what, lists, makes = ("session", "liftoff sessions", 'liftoff session save "Work"') if at == SESSIONS else ("workspace", "liftoff saved", "liftoff save")
    if not low:
        raise Oops(f"Which one? `{lists}` lists them.", 2)
    name = {}
    for s in stems:
        name[s] = clean(read(saved_path(s, at)).get("name")).lower() or s
    found = [s for s in stems if name[s] == low] or [s for s in stems if s in (low, slug(spec))] or [s for s in stems if low in name[s] or low in s]
    if len(found) == 1:
        return found[0]
    if found:
        raise Oops(f"\"{clean(spec)}\" fits more than one saved {what}: " + ", ".join(found))
    near = difflib.get_close_matches(slug(spec), stems, 1, 0.5)
    if at == SAVED and slug(spec) in saved_stems(SESSIONS):
        raise Oops(f"\"{clean(spec)}\" is a session, of several workspaces: liftoff session open {slug(spec)}")
    raise Oops(f"No saved {what} is called \"{clean(spec)}\"." + (f" Did you mean {near[0]}?" if near else "") + (" There are: " + ", ".join(stems) if stems else f" `{makes}` makes one."))


def fill_in(windows, had):
    """Addresses of browser windows that were filled in by hand stay. had: the windows as saved before."""
    given = [w for w in had if w["kind"] == "browser" and w.get("url")]
    for w in windows:
        again = next((g for g in given if g.get("app") == w.get("app")), None) if w["kind"] == "browser" else None
        if again:
            w["url"] = again["url"]
            given.remove(again)
    n = len([w for w in windows if w["kind"] == "browser" and not w["url"]])
    return [f"{'A browser window opens' if n == 1 else 'Browser windows open'} empty. Fill in \"url\" in the file to go straight to a site."] if n else []


def now_text():
    return time.strftime("%Y-%m-%dT%H:%M:%S%z")


def do_save(args, o):
    with alone():
        desk = Desk()
        names = read_names(desk)
        ws = workspace(" ".join(args), names) if args else desk.current
        called = names.get(ws)
        name = check_name(o["as"]) if o["as"] is not None else called
        if not any(c["workspace"]["id"] == ws for c in desk.windows.values()):
            raise Oops(f"Workspace {ws} has no windows to save.")
        if not name:
            raise Oops(f"Workspace {ws} has no name yet. Give it one: liftoff save {ws} --as \"Trading\"", 2)
        stem = slug(name)
        path, old = saved_path(stem), read(saved_path(stem))
        if old and clean(old.get("name") or name).lower() != name.lower() and not o["force"]:
            raise Oops(f"\"{name}\" would take the place of \"{clean(old['name'])}\", both are {stem}.json. Use another name, or --force.")
        # Addresses in the file already, filled in by someone or known from then, are worth keeping.
        had = []
        with contextlib.suppress(Oops):
            had = [w for w in every(check_saved(old, stem)) if w.get("url")] if old else []
        layout, floating, notes = capture(desk, ws, [w["url"] for w in had if w["kind"] == "webapp"])
        data = {"name": name, "slug": stem, "version": 1, "saved_at": now_text(), "layout": layout, "floating": floating}
        notes += fill_in(every(data), had)
        if not o["dry-run"]:
            write(path, data)
            if not called and o["as"] is not None:
                write_names(desk, {**names, ws: name})
    if o["json"]:
        show({"ok": True, "action": "updated" if old else "created", "dry_run": o["dry-run"], "workspace": ws, "path": path, "notes": notes, "saved": data})
        return
    n = len(every(data))
    print(f"{'Would save' if o['dry-run'] else 'Saved again,' if old else 'Saved'} {name}: {n} window{'s' if n > 1 else ''}, in {tilde(path)}")
    print("\n".join(["  " + say_window(w) for w in every(data)] + notes + ([] if o["dry-run"] else [f"Next time: liftoff open {stem}"])))


def do_saved(args, o):
    what = args.pop(0).lower() if args else "list"
    if what not in ("list", "ls", "show", "rm", "remove", "delete"):
        args, what = [what, *args], "show"
    if what in ("list", "ls"):
        few(args, 0, "saved")
        names = {}
        with contextlib.suppress(Oops):  # the files are there without Hyprland too
            names = read_names(Desk())
        found = saved_list(names)
        if o["json"]:
            show({"path": SAVED, "saved": found})
        elif not found:
            print('No saved workspaces yet. Save this one: liftoff save --as "Trading"')
        for s in found if not o["json"] else ():
            n = s["windows"]
            print(f"{s['name']}" + (f"  ({s['slug']})" if s["slug"] != s["name"].lower() else "") + (f"  open on {s['open']}" if s["open"] else ""))
            print("    " + (s["error"] if s.get("error") else f"{n} window{'s' if n > 1 else ''}: " + short(", ".join(s["apps"]), 100)))
        return
    if not args:
        raise Oops(f"Which one? liftoff saved {what} trading", 2)
    stem = find_saved(" ".join(args))
    path = saved_path(stem)
    if what == "show":
        d = load_saved(stem)
        if o["json"]:
            show({"path": path, "saved": d})
        else:
            print(d["name"], tilde(path), *("  " + say_window(w) for w in every(d)), sep="\n")
        return
    name = clean(read(path).get("name")) or stem
    os.unlink(path)
    if o["json"]:
        show({"ok": True, "action": "removed", "name": name, "slug": stem, "path": path})
    else:
        print(f"Forgot {name}. Windows that are open stay.")


# ---- opening one

def starting(w):
    """The command for a window, the folder to do it in, and what is in the way of that."""
    kind, at = w["kind"], os.path.expanduser(w.get("cwd") or "~")
    note = None
    if not os.path.isdir(at):
        at, note = HOME, f"{w['cwd']} is not there any more: at home instead."
    if kind == "terminal":
        app, cls, cmd = w.get("app") or "xdg-terminal-exec", w.get("class") or "", w.get("cmd")
        named = cls if cls and app.lower() not in cls.lower() else None  # a class of its own may have window rules
        shell = os.environ.get("SHELL") or "bash"
        # In a shell, as it was, which is still there when the program ends.
        run = [shell, "-ic", (cmd if isinstance(cmd, str) else shlex.join(cmd)) + "; exec " + shlex.quote(shell)] if cmd else []
        how = {"foot": ["--working-directory=" + at, *(["--app-id=" + named] if named else [])],
               "alacritty": ["--working-directory", at, *(["--class", named] if named else []), *(["-e"] if run else [])],
               "kitty": ["--directory", at, *(["--class", named] if named else [])],
               "ghostty": ["--working-directory=" + at, *(["--class=" + named] if named else []), *(["-e"] if run else [])],
               "wezterm": ["start", "--cwd", at, *(["--class", named] if named else []), *(["--"] if run else [])],
               "st": [*(["-c", named] if named else []), *(["-e"] if run else [])], "xterm": [*(["-class", named] if named else []), *(["-e"] if run else [])],
               "xdg-terminal-exec": ["--dir=" + at, *(["--app-id=" + named] if named else []), *(["-e"] if run else [])]}
        args = [app, *how.get(app, []), *run]
    elif kind in ("webapp", "browser"):
        app, url, more = w.get("app"), w.get("url"), w.get("args") or []
        if kind == "webapp":
            if not url and not more:
                return None, at, "It has no url."
            if not app and shutil.which("omarchy-launch-webapp") and url:
                args = ["omarchy-launch-webapp", url, *more]
            else:
                args = [app or first([n for names in CHROMIUMS.values() for n in names]), *more, *(["--app=" + url] if url else [])]
        else:
            app = app or first([*(n for names in CHROMIUMS.values() for n in names), *FIREFOXES])
            args = [app, *more, *(["--new-window", *([url] if url else [])] if url or os.path.basename(app) not in FIREFOXES else ["--browser"])]
    else:
        run = w.get("exec")
        args = shlex.split(run) if isinstance(run, str) else list(run or [])
        if not args:
            return None, at, "It has no command: put one in \"exec\"."
    if not shutil.which(os.path.expanduser(args[0]), path=os.environ.get("PATH", "") + ":" + HOME + "/.local/bin"):
        return None, at, f"{args[0]} is not installed."
    return [os.path.expanduser(args[0]), *args[1:]], at, note


def lua_text(s):
    return '"' + "".join(f"\\{ord(c):03d}" if ord(c) < 32 or c in '"\\' or ord(c) == 127 else c for c in s) + '"'


def classes(w):
    """What the class of its window may be, as a pattern for the whole of it. None if there is no telling."""
    if w.get("class"):
        return re.escape(w["class"])
    if w["kind"] == "webapp" and w.get("url"):
        return ".*-" + re.escape(page(w["url"])) + "-.*"
    name = os.path.basename(w.get("app") or (starting(w)[0] or [""])[0]).lower().removesuffix("-stable")
    return "(?i).*" + re.escape(name) + ".*" if name else None


def bounds(rects):
    return min(r[0] for r in rects), min(r[1] for r in rects), max(r[0] + r[2] for r in rects), max(r[1] + r[3] for r in rects)


PATIENCE = 4  # seconds: what is there by then is shown, if nothing else came just now
PAINT = 0.3  # and what a window needs to draw itself at its new size
AWAKE = 10  # and how long it goes on drawing unseen after that: a picture or a long list takes a while to load
OWN = ("foot", "alacritty", "st", "xterm")  # every window is a process of its own, which goes where it is told to


class Overview:
    """The overview, which takes the user along: up, to the workspace among the others, and down into it.
    Both sides talk in custom events of Hyprland's, so nothing else has to run or be built for it. Without
    an answer it is not there, or something fullscreen has the screen: then the command does it alone."""

    def __init__(self, token=None):
        self.token, self.link, self.said = token or f"{os.getpid()}-{time.time_ns()}", None, queue.Queue()

    def tell(self, **what):
        dispatch(f'hl.dsp.event({lua_text("liftoff " + json.dumps({**what, "token": self.token}))})')

    def hear(self, wait, *words):
        """The first of these words it says about this, or None."""
        end = time.monotonic() + wait
        while self.link:
            try:
                said = self.said.get(timeout=max(0, end - time.monotonic()))
            except queue.Empty:
                break
            if said in words:
                return said
            if said is None:
                break  # Hyprland is gone
        return None

    def listen(self):
        """All the time, also while we are at something else: whoever leaves some 300 events unread is cut off by
        Hyprland, and arranging a full desktop makes more than that."""
        with contextlib.suppress(OSError):
            for line in self.link.makefile("rb"):
                if line.startswith(b"custom>>liftoff "):
                    with contextlib.suppress(ValueError, AttributeError):
                        said = json.loads(line[16:])
                        if said.get("re") == self.token:
                            self.said.put(said.get("is") or "")
        self.said.put(None)

    def lift(self, do, ws, name, wait=0, **more):
        """Whether it comes up for this."""
        self.link = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        try:
            self.link.connect(os.path.join(os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}", "hypr", session(), ".socket2.sock"))
        except OSError:
            self.link = None
            return False
        threading.Thread(target=self.listen, daemon=True).start()
        self.tell(do=do, ws=ws, name=name, wait=wait, **more)
        said = self.hear(0.4, "coming", "no")
        if not said:
            self.tell(do="cancel")  # should it have been about to
        return said == "coming"

    def ready(self, ws, first):
        """It is all there. True if the user is on it now, False if they went elsewhere, None if nobody listens."""
        self.tell(do="ready", ws=ws, first=first or "")
        said = self.hear(0.6, "here", "stayed", "landed")
        return None if not said else self.landed() if said == "here" else said == "landed"

    def landed(self):
        return self.hear(5, "landed", "stayed") == "landed"


def wake(windows):
    """Has these draw for a while though nobody sees them, or the overview would show them half loaded until
    someone goes there. That takes two things. Hyprland sends a window out of sight no frames, unless there is
    a rule. And whenever any workspace comes to the front it tells all those out of sight that they are
    suspended, rule or no rule, on which most stop drawing where they are. Resizing one, even by nothing,
    takes that back. Hyprland does this by itself from here on, and ends it by itself: this command need not live.
    Asked again for the same window, its time starts anew."""
    if not windows:
        return
    def tag(sign, a):
        return f'pcall(hl.dispatch, hl.dsp.window.tag({{ tag = "{sign}liftoff-awake", window = "address:" .. {a} }})) '
    dispatch('function() local all = liftoff_awake if not all then all = {} liftoff_awake = all '
             'hl.window_rule({ name = "liftoff-awake", enabled = true, match = { tag = "liftoff-awake" }, render_unfocused = true }) '
             'local function look() for a, left in pairs(all) do local w = hl.get_window("address:" .. a) '
             'if w and left > 0 then all[a] = left - 1 '
             'if w.workspace and not w.workspace.visible then pcall(hl.dispatch, hl.dsp.window.resize({ x = 0, y = 0, relative = true, window = "address:" .. a })) end '
             'else all[a] = nil if w then ' + tag("-", "a") + 'end end end '
             'if next(all) then hl.timer(look, { timeout = 200, type = "oneshot" }) return end '
             'liftoff_awake = nil hl.window_rule({ name = "liftoff-awake", enabled = false }) '
             # Those still out of sight are told so again. Without the plugin that is when a workspace next comes to the front.
             'local p = hl.plugin and hl.plugin.liftoff if p and p.rest then p.rest() end end '
             'hl.timer(look, { timeout = 200, type = "oneshot" }) end '
             + "".join(f'all["{a}"] = {AWAKE * 5} ' + tag("+", f'"{a}"') for a in windows) + "end")


class Opening:
    """Windows on their way to a workspace, and to their places there. All of that happens out of
    sight. A workspace that is in front already is put together on another one, which then takes its number."""

    def __init__(self, desk, saved, ws, name, focus, avoid=()):
        self.desk, self.saved, self.ws, self.name, self.focus = desk, saved, ws, name, focus
        self.guide, self.front = None, False  # who takes the user there, and whether they are there now
        self.windows = every(saved)
        self.before = set(desk.windows)
        self.key, self.peers, self.base = f"{os.getpid()}-{int(time.time())}", [self], 0  # those under way with it
        self.avoid, self.waiting = set(avoid), []
        self.at, self.trouble = {}, {}  # which of the windows -> its address, or what was wrong
        self.owner = desk.owner(ws)
        self.on = self.spare(desk) if ws in desk.active.values() else ws
        self.shown = self.placed = self.done = False
        self.error = None
        self.classes = [c for c in dict.fromkeys(classes(w) for w in self.windows if not (w["kind"] == "terminal" and w.get("app") in OWN)) if c]

    def spare(self, desk):
        """A number nothing uses, of the same ten if there is one: others stand out in the bar."""
        ten = (self.ws - 1) // 10 * 10
        return next(n for n in (*range(ten + 1, ten + 11), *range(9000, 9999)) if n not in desk.exist and n != self.ws and n not in self.avoid)

    def start(self):
        """Starts them all. Those that could be are waited for."""
        for i, w in enumerate(self.windows):
            args, at, note = starting(w)
            if note:
                self.trouble[i] = note
            if args:
                # By Hyprland, so that it is no child of this command, and has none of what is set in the shell here.
                line = f"cd {shlex.quote(at)}; exec env LIFTOFF_OPEN={self.key}.{self.base + i} {shlex.join(args)}"
                dispatch(f'hl.dsp.exec_cmd({lua_text(line)}, {{ workspace = "{in_lua(self.on)} silent" }})')
                self.waiting.append(i)

    def run(self, wait):
        together([self], wait)

    def whose(self, address):
        """Which of those still to come this new window is: it was started by us, or it has the right class,
        as with a browser that was running and only opened one more. None if it is not of this workspace."""
        c = self.desk.windows[address]
        try:
            with open(f"/proc/{c['pid']}/environ", "rb") as f:
                m = re.search(rf"(?:^|\0)LIFTOFF_OPEN={self.key}\.(\d+)\0".encode(), f.read())
        except OSError:
            m = None
        for p in self.peers if m else ():
            if int(m[1]) - p.base in p.waiting:
                return int(m[1]) - p.base if p is self else None
        alike = [(p, i) for p in self.peers for i in p.waiting if re.fullmatch(classes(p.windows[i]) or "", c["class"])]
        p, i = next(((p, i) for p, i in alike if p.windows[i].get("title") == c["title"]), alike[0] if alike else (None, None))
        return i if p is self else None

    def follow(self, wait):
        """Until all are there, or nothing has come for a while. It yields whenever it has to wait."""
        waiting, began = self.waiting, time.monotonic()
        last, settled = began, True
        while waiting:
            for a in [a for a in self.desk.windows if a not in self.before and not any(a in p.at.values() for p in self.peers)]:
                i = self.whose(a)
                if i is None:
                    continue
                self.at[i] = a
                waiting.remove(i)
                if self.desk.windows[a]["workspace"]["id"] != self.on:
                    dispatch(still(move_lua(a, self.on)))
                wake([a])
                if len(self.at) == 1:
                    self.home()
                last, settled = time.monotonic(), False
            now = time.monotonic()
            if waiting and self.at and not self.shown and now - began > PATIENCE and now - last > 1:
                yield from self.finish()  # what is there need not wait for a slow one
                settled = True
            elif waiting and self.shown and not settled and now - last > 0.3:
                self.arrange()
                settled = True
            if now - last > wait:
                break
            yield
        for i in waiting:
            self.trouble[i] = f"It did not open within {wait:g} seconds."
        if self.at:
            yield from self.finish()

    def finish(self):
        """Everything in its place, and then to be seen, once."""
        if not self.shown:
            self.group()
            self.home()
        self.placed = self.arrange()
        wake([a for a in self.at.values() if a in self.desk.windows])
        if not self.shown:
            until = time.monotonic() + PAINT
            while time.monotonic() < until:
                yield
            self.reveal()
        self.group()  # tabs that came late
        self.desk.look()

    def home(self):
        """On the monitor it belongs to, with its name if that is its number already."""
        with alone():
            now = Desk()
            if self.on not in now.exist:
                return
            if self.owner and now.exist[self.on] != self.owner:
                dispatch(still(f'hl.dispatch(hl.dsp.workspace.move({{ workspace = "{self.on}", monitor = "{self.owner}" }})) '))
            have = read_names(now)
            if self.name and self.on == self.ws and not have.get(self.ws):
                write_names(now, {**have, self.ws: self.name})

    def reveal(self):
        """All in one go, so there is nothing to see in between."""
        self.settle(self.focus and not self.guide)
        if not self.guide:
            return
        first = next((a for _, a in sorted(self.at.items()) if a in Desk().windows), None)
        if not first:  # closed again already
            self.guide.tell(do="cancel")
            return
        self.front = self.guide.ready(self.ws, first)
        if self.front is None and self.focus:
            self.settle(True)

    def settle(self, go):
        """Gives the workspace its number and name, and goes there."""
        with alone():
            now, lua = Desk(), ""
            self.shown = True
            if self.on not in now.exist:
                return
            seen = self.on != self.ws and self.ws in now.active.values()
            if self.on != self.ws:
                if any(c["workspace"]["id"] == self.ws for c in now.windows.values()):
                    self.ws, seen = self.on, False  # something else was opened there meanwhile
                else:
                    lua = (renumber_lua(self.ws, self.spare(now)) if self.ws in now.exist else "") + renumber_lua(self.on, self.ws)
                    self.on = self.ws
            if go or seen:
                front = next((m["name"] for m in now.monitors if m["focused"]), None)
                away = self.owner and self.owner != front
                first_ = next((a for _, a in sorted(self.at.items()) if a in now.windows), None)
                lua += f'hl.dispatch(hl.dsp.focus({{ monitor = "{self.owner}" }})) ' if away else ""
                lua += f'hl.dispatch(hl.dsp.focus({{ workspace = "{self.ws}" }})) '
                if go and first_:
                    lua += f'hl.dispatch(hl.dsp.focus({{ window = "address:{first_}" }})) '
                elif away and not go:
                    lua += f'hl.dispatch(hl.dsp.focus({{ monitor = "{front}" }})) '
            if lua:
                dispatch(still(lua))
            self.front = go
            now = Desk()
            have = read_names(now)
            if self.name and self.ws in now.exist and not have.get(self.ws):
                write_names(now, {**have, self.ws: self.name})

    def rect(self, a):
        c = self.desk.windows[a]
        return (*c["at"], *c["size"])

    def there(self, node):
        """The tree with the addresses of what has come, without what has not."""
        if not node:
            return None
        if "split" in node:
            a, b = self.there(node["a"]), self.there(node["b"])
            return {**node, "a": a, "b": b} if a and b else a or b
        i = next(i for i, w in enumerate(self.windows) if w is node)
        return {"address": self.at[i]} if self.at.get(i) in self.desk.windows else None

    def off(self, node):
        """How far a split is from where it should be, in pixels, and along which way."""
        i = "hv".index(node["split"])
        a, b = (bounds([self.rect(l["address"]) for l in leaves(node[k])]) for k in "ab")
        return i, a[i] + node["ratio"] * (b[i + 2] - a[i]) - (a[i + 2] + b[i]) / 2

    def nudge(self, node, by):
        """Hyprland moves the nearest split that goes the same way, so by a window with no other in between."""
        def near(n):
            return n["address"] if "address" in n else None if n["split"] == node["split"] else near(n["a"]) or near(n["b"])
        w = near(node["a"]) or near(node["b"])
        if w and abs(by) >= 1:
            i = "hv".index(node["split"])
            dispatch(still(f'hl.dispatch(hl.dsp.window.resize({{ x = {0 if i else round(by)}, y = {round(by) if i else 0}, relative = true, window = "address:{w}" }})) '))
            self.desk.look()

    def right(self, node):
        if "address" in node:
            return True
        i, by = self.off(node)
        a, b = (bounds([self.rect(l["address"]) for l in leaves(node[k])]) for k in "ab")
        return abs(by) < 6 and a[i + 2] <= b[i] + 2 and self.right(node["a"]) and self.right(node["b"])

    def arrange(self):
        """Gives every window its place. False if the tiles could not be, which takes the plugin and the dwindle layout."""
        self.desk.look()
        on = next((w["monitor"] for w in ask("workspaces") if (w["name"] == SPECIAL if self.on == PAD else w["id"] == self.on)), None)
        area = area_of(next((m for m in self.desk.monitors if m["name"] == on), self.desk.monitors[0]))
        lua = ""
        for i, w in enumerate(self.windows):
            a = self.at.get(i)
            if a not in self.desk.windows:
                continue
            free = any(w is f for f in self.saved["floating"])
            if self.desk.windows[a]["floating"] != free:
                lua += f'hl.dispatch(hl.dsp.window.float({{ action = "{"set" if free else "unset"}", window = "address:{a}" }})) '
            if free and all(k in w for k in "wh"):
                lua += f'hl.dispatch(hl.dsp.window.resize({{ x = {max(40, round(w["w"] * area[2]))}, y = {max(40, round(w["h"] * area[3]))}, window = "address:{a}" }})) '
            if free and all(k in w for k in "xy"):
                lua += f'hl.dispatch(hl.dsp.window.move({{ x = {round(area[0] + w["x"] * area[2])}, y = {round(area[1] + w["y"] * area[3])}, window = "address:{a}" }})) '
        if lua:
            dispatch(still(lua))
            self.desk.look()
        root = self.there(self.saved["layout"])
        if not root:
            return True
        fine = self.right(root)
        if not fine and "Plugin liftoff " in hypr("plugin", "list"):
            def put(node):
                if "address" in node:
                    return
                dispatch(still(place_lua(leaves(node["b"])[0]["address"], leaves(node["a"])[0]["address"], "r" if node["split"] == "h" else "d")))
                self.desk.look()
                # Roughly, while the rest is still elsewhere.
                alone_ = {**node, "a": leaves(node["a"])[0], "b": leaves(node["b"])[0]}
                self.nudge(alone_, self.off(alone_)[1])
                put(node["a"])
                put(node["b"])

            def tune(node):
                if "split" in node:
                    self.nudge(node, self.off(node)[1])
                    tune(node["a"])
                    tune(node["b"])
            put(root)
            tune(root)
            fine = self.right(root)
        return fine

    def group(self):
        """Tabs go behind the window they were behind. Out of sight Hyprland does that only for a window coming
        to a workspace with one other on it, so they meet on one of their own."""
        self.desk.look()
        for i, w in enumerate(self.windows):
            a = self.at.get(i)
            tabs = [self.at.get(next(k for k, v in enumerate(self.windows) if v is t)) for t in w.get("tabs") or []]
            have = self.desk.windows.get(a)
            tabs = [t for t in tabs if t in self.desk.windows and have and t not in have.get("grouped", [])]
            if not tabs or have["floating"]:
                continue
            open_ = "" if have.get("grouped") else f'hl.dispatch(hl.dsp.group.toggle({{ window = "address:{a}" }})) '
            if not self.shown:
                aside = next(n for n in range(9000, 9999) if n not in Desk().exist)
                dispatch(still('local key = "group.group_on_movetoworkspace" local was = hl.get_config(key) hl.config({ group = { group_on_movetoworkspace = true } }) pcall(function() '
                               + move_lua(a, aside) + open_ + "".join(move_lua(t, aside) for t in tabs) + "end) hl.config({ group = { group_on_movetoworkspace = was } }) "
                               + "".join(move_lua(t, self.on) for t in (a, *tabs)) + f'hl.dispatch(hl.dsp.group.active({{ index = 1, window = "address:{a}" }})) '))
            else:
                dispatch(still(open_ + "".join(place_lua(t, a, "r") + f'hl.dispatch(hl.dsp.window.move({{ into_group = "l", window = "address:{t}" }})) ' for t in tabs)))
            self.desk.look()


def together(openings, wait, seen=lambda: None):
    """Puts workspaces together, all at once. seen: called after every step."""
    lead, base, rules = openings[0], 0, {}
    for o in openings:
        o.key, o.peers, o.base = lead.key, openings, base
        base += len(o.windows)
        for c in o.classes:
            rules.setdefault(c, o.on)  # one of the same class for another of them is moved there when it comes

    def rule(on):
        """A program that runs already opens its window itself, wherever the user is. While we wait for one,
        windows of its class go to the workspace, and do not come forward."""
        lua = ""
        for i, (c, ws) in enumerate(rules.items()):
            for name, does in (("open", f'workspace = "{in_lua(ws)} silent", no_initial_focus = true'), ("calm", "focus_on_activate = false")):
                lua += f'hl.window_rule({{ name = "liftoff-{name}-{i}", ' + (f'enabled = true, match = {{ class = {lua_text(c)} }}, {does}' if on else "enabled = false") + " }) "
        return lua
    try:
        if rules:
            # Hyprland ends them itself, should this command not live to do it.
            late = int((float(wait) * (base + 1) + PATIENCE) * 1000)
            dispatch(f'function() liftoff_opening = "{lead.key}" {rule(True)}'
                     f'hl.timer(function() if liftoff_opening == "{lead.key}" then {rule(False)}end end, {{ timeout = {late}, type = "oneshot" }}) end')
        for o in openings:
            o.start()
        steps = {id(o): (o, o.follow(wait)) for o in openings}
        while steps:
            lead.desk.look()
            for k, (o, step) in list(steps.items()):
                try:
                    next(step)
                except StopIteration:
                    del steps[k]
                except Oops as e:
                    if len(openings) == 1:
                        raise
                    o.error = str(e)  # the others need not suffer
                    del steps[k]
                o.done = k not in steps
            seen()
            if steps:
                time.sleep(0.03)
    finally:
        if rules:
            dispatch(f'function() if liftoff_opening == "{lead.key}" then liftoff_opening = nil {rule(False)}end end')
        for o in openings:
            if o.at and not o.shown:  # something went wrong: what did come is not left behind
                o.reveal()


def room_for(desk, names, wanted):
    """A workspace with nothing on it: the one asked for, the one in front, or the next free one of its monitor."""
    used = {c["workspace"]["id"] for c in desk.windows.values()}
    if wanted is not None:
        n = workspace(wanted, names)
        if n in used:
            raise Oops(f"Workspace {n} has windows on it. Leave out --ws for a free one.")
        return n
    if desk.current > 0 and desk.current not in used and not names.get(desk.current):
        return desk.current
    here = desk.exist.get(desk.current)
    ten = (max(desk.current, 1) - 1) // 10 * 10
    free = [n for n in range(ten + 1, ten + 11) if n not in used and not names.get(n) and desk.exist.get(n, here) == here]
    if not free:
        raise Oops("All ten workspaces here are in use.")
    return free[0]


def settle_options(o):
    """How long to wait for a window; and one word for the two there are for staying where you are."""
    o["no-focus"] = o["no-focus"] or o["background"]
    if o["go"] and o["no-focus"]:
        raise Oops("--go or --background, not both.", 2)
    try:
        wait = float(o["wait"] or 15)
        if not 0 < wait <= 300:
            raise ValueError
    except ValueError:
        raise Oops("--wait takes seconds, up to 300.", 2) from None
    return wait


def do_open(args, o):
    if not args:
        raise Oops("Open which one? `liftoff saved` lists them. (The overview: liftoff toggle)", 2)
    wait = settle_options(o)
    saved = load_saved(find_saved(" ".join(args)))
    windows, name = every(saved), saved["name"]
    # The overview that asked for this knows already, and goes there itself.
    asked = os.environ.pop("LIFTOFF_TOKEN", None)

    def lifts(do, ws):
        """The overview, if it comes up to take the user to that workspace."""
        front = next((m["name"] for m in desk.monitors if m["focused"]), None)
        if o["no-focus"] or o["instant"] or desk.owner(ws) not in (front, None):
            return None
        overview = Overview()
        return overview if overview.lift(do, ws, name, wait) else None

    with alone("open"):  # the same one asked for twice is opened once
        with alone():
            desk = Desk()
            names = read_names(desk)
            ws = None if o["new"] else live(names, name)
            if ws and any(c["workspace"]["id"] == ws for c in desk.windows.values()):
                front = ws == desk.current
                if not o["dry-run"] and not o["no-focus"] and not front:
                    guide = lifts("focus", ws)
                    if guide:
                        front = guide.landed()
                    else:
                        dispatch(still(f'hl.dispatch(hl.dsp.focus({{ workspace = "{ws}" }})) '))
                        front = True
                if o["json"]:
                    show({"ok": True, "action": "focused", "dry_run": o["dry-run"], "name": name, "slug": saved["slug"], "workspace": ws, "in_front": front})
                else:
                    print(f"{name} is open already, on workspace {ws}.")
                return
            ws = ws if ws and o["ws"] is None else room_for(desk, names, o["ws"])
            if o["new"] and live(names, name):  # two of a name could not be told apart
                name = next(f"{name[:LONGEST - 4]} {k}" for k in range(2, 99) if not live(names, f"{name[:LONGEST - 4]} {k}"))
            if o["dry-run"]:
                plans = [(w, *starting(w)) for w in windows]
                if o["json"]:
                    show({"ok": True, "action": "open", "dry_run": True, "name": name, "slug": saved["slug"], "workspace": ws,
                          "windows": [{"window": say_window(w), "run": run, "cwd": at, "note": note} for w, run, at, note in plans], "layout": saved["layout"], "floating": saved["floating"]})
                else:
                    print(f"Would open {name} on workspace {ws}:", *(f"  {say_window(w)}" + (f"\n      {shlex.join(run)}" if run else "") + (f"\n      {note}" if note else "") for w, run, _, note in plans), sep="\n")
                return
        signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))  # and still tidy up
        opening = Opening(desk, saved, ws, name, not o["no-focus"])
        try:
            opening.guide = Overview(asked) if asked else lifts("open", ws)
            opening.run(wait)
        finally:
            if opening.guide and not opening.shown:
                why = "; ".join(f"{say_window(windows[i])}: {t}" for i, t in sorted(opening.trouble.items()))
                opening.guide.tell(do="cancel", error=short(why, 300) if why and not asked else "")

        now = Desk()
        ws, placed = opening.ws, opening.placed
        mine = [a for _, a in sorted(opening.at.items()) if a in now.windows]

    missing = [i for i in range(len(windows)) if i not in opening.at]
    if o["json"]:
        show({"ok": bool(mine), "action": "opened", "dry_run": False, "name": name, "slug": saved["slug"], "workspace": ws, "arranged": placed, "in_front": opening.front is True,
              "windows": [{"window": say_window(w), "address": opening.at.get(i), "note": opening.trouble.get(i)} for i, w in enumerate(windows)]})
    else:
        print(f"Opened {name} on workspace {ws}: {len(mine)} of {len(windows)} windows." if missing else f"Opened {name} on workspace {ws}.")
        for i, why in sorted(opening.trouble.items()):
            print(f"  {say_window(windows[i])}: {why}")
        if not placed:
            print("  The tiles are where Hyprland put them: their places need the Hyprland plugin and the dwindle layout.")
    if not mine:
        raise Failed


# ---- sessions
#
# Several workspaces in one file: all that is open, by a name of its own, or what was there before
# the last logout, which is kept without asking. Each workspace in it is as in a file of its own.

def occupied(desk):
    return sorted({c["workspace"]["id"] for c in desk.windows.values() if 0 < c["workspace"]["id"] < 9000})


def capture_pad(desk, *before):
    """What is on the scratchpad, or None. before: sessions it was in earlier."""
    if not desk.on_pad():
        return None, []
    had = next((every(s["scratchpad"]) for s in before if s and isinstance(s.get("scratchpad"), dict)), []) if before else []
    layout, floating, notes = capture(desk, PAD, [w["url"] for w in had if w.get("kind") == "webapp" and w.get("url")])
    pad = {"layout": layout, "floating": floating}
    return pad, notes + fill_in(every(pad), had)


def some(d):
    """Whether there is anything in this session."""
    return bool(d.get("workspaces") or d.get("scratchpad"))


def capture_all(desk, names, before):
    """Every workspace with something on it. before: how they were saved earlier, for the addresses in that."""
    table, spaces, notes = processes(), [], []
    urls = [w["url"] for s in before for w in every(s) if w["kind"] == "webapp" and w.get("url")]
    for n in occupied(desk):
        name = names.get(n)
        layout, floating, said = capture(desk, n, urls, table)
        space = {"id": n, "monitor": desk.exist.get(n), "slot": (n - 1) % 10 + 1, "name": name, "layout": layout, "floating": floating}
        had = next((s for s in before if (s.get("name") == name if name else not s.get("name") and s.get("id") == n)), None)
        said += fill_in(every(space), every(had) if had else [])
        notes += [s for s in said if s not in notes]
        spaces.append(space)
    return spaces, notes


def saved_before(*sessions):
    """The workspaces in these, and those saved one by one, as far as they make sense."""
    out = []
    for s in sessions:
        with contextlib.suppress(Oops):
            out += check_session(s, "session")["workspaces"] if s else []
    for s in saved_stems():
        with contextlib.suppress(Oops):
            out.append(load_saved(s))
    return out


def check_session(d, stem):
    def bad(where, what):
        raise Oops(f"{stem}.json: {where} {what}. `liftoff help session` has the format.")
    if not isinstance(d, dict):
        bad("it", "should be an object")
    spaces, out, pad = d.get("workspaces"), [], d.get("scratchpad")
    if pad:
        pad = check_saved(pad, stem, "scratchpad.")
    if not isinstance(spaces, list) or not (spaces or pad):
        bad("workspaces", "should be a list, with at least one in it")
    for i, s in enumerate(spaces):
        s, name = check_saved(s, stem, f"workspaces[{i}]."), check_name(s.get("name"))
        for k, most in (("id", 8999), ("slot", 10)):
            if s.get(k) is not None and (not isinstance(s[k], int) or isinstance(s[k], bool) or not 0 < s[k] <= most):
                bad(f"workspaces[{i}].{k}", "is a number, from 1")
        n = s.get("id") or s.get("slot") or i + 1
        out.append({**s, "name": name or None, "id": n, "slot": s.get("slot") or (n - 1) % 10 + 1, "monitor": s["monitor"] if isinstance(s.get("monitor"), str) else None})
    return {**d, "name": check_name(d.get("name")) or stem, "slug": stem, "workspaces": out, **({"scratchpad": {k: pad[k] for k in ("layout", "floating")}} if pad else {})}


def load_session(stem):
    path = saved_path(stem, SESSIONS)
    try:
        with open(path, encoding="utf-8") as f:
            return check_session(json.load(f), stem)
    except ValueError as e:
        raise Oops(f"{path} is not JSON: {e}") from None
    except OSError as e:
        raise Oops(f"Could not read {path}: {e.strerror}") from None


def last_session(sig):
    """What was open before this login: (the session or None, whether that is dealt with, whether
    nothing has been open since)."""
    d = read(LAST)
    cur = d.get("current") if isinstance(d.get("current"), dict) else {}
    fresh = cur.get("instance") != sig
    was = cur if fresh and some(cur) else d.get("previous")
    try:
        was = check_session({**was, "name": "Last session"}, "liftoff-last-session") if was else None
    except (Oops, TypeError):
        was = None
    return was, bool(was) and d.get("restored_instance") == sig, fresh


def turn_over(d, sig):
    """At a new login what was there becomes the previous one, unless that was nothing."""
    cur = d.get("current") if isinstance(d.get("current"), dict) else {}
    if cur.get("instance") != sig:
        d = {**d, "previous": cur if some(cur) else d.get("previous"), "current": None}
    return {"version": 1, "current": d.get("current"), "previous": d.get("previous"), "restored_instance": d.get("restored_instance")}


def deal_with_last(sig):
    with alone("last"):
        write(LAST, {**turn_over(read(LAST), sig), "restored_instance": sig})


def old(saved_at):
    """How many seconds ago, or None."""
    try:
        return max(0, int(time.time() - datetime.datetime.strptime(saved_at, "%Y-%m-%dT%H:%M:%S%z").timestamp()))
    except (TypeError, ValueError):
        return None


def ago(s):
    return "" if s is None else "just now" if s < 90 else f"{s // 60} min ago" if s < 5400 else f"{round(s / 3600)} h ago" if s < 129600 else f"{round(s / 86400)} days ago"


def many(n, what):
    return f"{n} {what}{'' if n == 1 else 's'}"


def summary(s):
    pad = s.get("scratchpad")
    return {"workspaces": len(s["workspaces"]), "windows": sum(len(every(w)) for w in [*s["workspaces"], *([pad] if pad else [])]), "names": [w["name"] for w in s["workspaces"]], "saved_at": s.get("saved_at"), "age": old(s.get("saved_at")),
            "spaces": [{"id": w["id"], "slot": w["slot"], "name": w["name"], **picture(w)} for w in s["workspaces"]], **({"scratchpad": picture(pad)} if pad else {})}


def session_list():
    out = []
    for s in saved_stems(SESSIONS):
        path = saved_path(s, SESSIONS)
        try:
            d = load_session(s)
            out.append({"name": d["name"], "slug": s, **summary(d), "path": path})
        except Oops as e:
            out.append({"name": s, "slug": s, "workspaces": 0, "windows": 0, "names": [], "saved_at": None, "age": None, "path": path, "error": str(e)})
    return out


def called(space):
    return space["name"] or f"Workspace {space['id']}"


def session_save(args, o):
    name = check_name(" ".join(args))
    if not name:
        raise Oops('Under which name? liftoff session save "Work"', 2)
    stem = slug(name)
    path = saved_path(stem, SESSIONS)
    with alone():
        desk = Desk()
        was = read(path)
        if was and clean(was.get("name") or name).lower() != name.lower() and not o["force"]:
            raise Oops(f"\"{name}\" would take the place of \"{clean(was['name'])}\", both are {stem}.json. Use another name, or --force.")
        spaces, notes = capture_all(desk, read_names(desk), saved_before(was, read(LAST).get("current")))
        pad, said = capture_pad(desk, was, read(LAST).get("current"))
        notes += [s for s in said if s not in notes]
        if not spaces and not pad:
            raise Oops("There are no windows to save.")
        data = {"name": name, "slug": stem, "version": 1, "saved_at": now_text(), "active_workspace": desk.current, "workspaces": spaces, **({"scratchpad": pad} if pad else {})}
        if not o["dry-run"]:
            write(path, data)
    if o["json"]:
        show({"ok": True, "action": "updated" if was else "created", "dry_run": o["dry-run"], "path": path, "notes": notes, "session": data})
        return
    print(f"{'Would save' if o['dry-run'] else 'Saved again,' if was else 'Saved'} {name}: {many(len(spaces), 'workspace')}, in {tilde(path)}")
    print("\n".join([f"  {called(s)}: " + short(", ".join(say_window(w) for w in every(s)), 90) for s in [*spaces, *([{**pad, "name": "Scratchpad"}] if pad else [])]] + notes + ([] if o["dry-run"] else [f"Next time: liftoff session open {stem}"])))


def session_autosave(args, o):
    """What is open now, for after the next login. It says nothing, and does nothing while there is nothing
    or a workspace is being put together."""
    few(args, 0, "session")
    saved = False
    with contextlib.suppress(BlockingIOError, *([Oops] if o["quiet"] else [])), alone("open", wait=False), alone("last"):
        desk, d = Desk(), read(LAST)
        if occupied(desk) or desk.on_pad():
            turned = turn_over(d, desk.session)
            was = turned["current"] or {}
            spaces, _ = capture_all(desk, read_names(desk), saved_before(was or turned["previous"]))
            pad, _ = capture_pad(desk, was or turned["previous"])
            now = {"instance": desk.session, "saved_at": now_text(), "active_workspace": desk.current, "workspaces": spaces, **({"scratchpad": pad} if pad else {})}
            if {**was, "saved_at": 0} != {**now, "saved_at": 0} or (old(was.get("saved_at")) or 0) > 300:
                write(LAST, {**turned, "current": now})
                saved = True
    if o["json"]:
        show({"ok": True, "saved": saved})


def session_list_all(args, o):
    few(args, 0, "session")
    was, dealt, fresh = None, False, False
    with contextlib.suppress(Oops):  # the files are there without Hyprland too
        was, dealt, fresh = last_session(session())
    found = session_list()
    if o["json"]:
        show({"path": SESSIONS, "last_session": {**summary(was), "restored": dealt, "fresh": fresh} if was else None, "sessions": found})
        return
    if was:
        s = summary(was)
        print(f"Last session  {ago(s['age'])}\n    {many(s['workspaces'], 'workspace')}: " + short(", ".join(called(w) for w in was["workspaces"]), 90) + "\n    liftoff session restore")
    for s in found:
        print(s["name"] + (f"  ({s['slug']})" if s["slug"] != s["name"].lower() else ""))
        print("    " + (s["error"] if s.get("error") else f"{many(s['workspaces'], 'workspace')}: " + short(", ".join(n or "no name" for n in s["names"]), 90)))
    if not found:
        print('No saved sessions yet. Save all that is open: liftoff session save "Work"')


def is_last(spec):
    return clean(spec).lower() in ("last", "last session", "previous") and slug(spec) not in saved_stems(SESSIONS)


def session_show(args, o):
    if not args:
        raise Oops("Which one? liftoff session show work", 2)
    if is_last(" ".join(args)):
        d, path = last_session(session())[0], LAST
        if not d:
            raise Oops("There is no last session.")
    else:
        stem = find_saved(" ".join(args), SESSIONS)
        d, path = load_session(stem), saved_path(stem, SESSIONS)
    if o["json"]:
        show({"path": path, "session": d})
        return
    print(d["name"], tilde(path))
    for s in [*d["workspaces"], *([{**d["scratchpad"], "name": "Scratchpad"}] if d.get("scratchpad") else [])]:
        print(f"  {called(s)}", *("    " + say_window(w) for w in every(s)), sep="\n")


def session_rm(args, o):
    if not args:
        raise Oops("Which one? liftoff session rm work", 2)
    stem = find_saved(" ".join(args), SESSIONS)
    path = saved_path(stem, SESSIONS)
    name = clean(read(path).get("name")) or stem
    os.unlink(path)
    if o["json"]:
        show({"ok": True, "action": "removed", "name": name, "slug": stem, "path": path})
    else:
        print(f"Forgot {name}. Windows that are open stay.")


def session_dismiss(args, o):
    few(args, 0, "session")
    deal_with_last(session())
    show({"ok": True}) if o["json"] else print("The overview will not offer it again until the next login. `liftoff session restore` still can.")


def session_open(args, o):
    if not args:
        raise Oops("Open which one? `liftoff sessions` lists them.", 2)
    if is_last(" ".join(args)):
        return session_restore([], o)
    wait = settle_options(o)
    open_session(load_session(find_saved(" ".join(args), SESSIONS)), o, wait)


def session_restore(args, o):
    few(args, 0, "session")
    wait, sig = settle_options(o), session()
    was, _, fresh = last_session(sig)
    if not was:
        raise Oops("There is no last session to restore. The overview keeps one while it runs, to be had after the next login.\n`liftoff sessions` lists those you saved.")
    # Right after a login the plugin that puts tiles in their places may still be on its way.
    until = time.monotonic() + (5 if fresh and os.path.exists(os.path.join(os.environ.get("XDG_DATA_HOME") or HOME + "/.local/share", "liftoff", "load.sh")) else 0)
    while time.monotonic() < until and "Plugin liftoff " not in hypr("plugin", "list"):
        time.sleep(0.2)
    open_session(was, o, wait, sig)


def own_windows(desk):
    """The terminal this runs in, which had better stay."""
    table, p, line = processes(), os.getpid(), set()
    while p > 1 and p in table and p not in line:
        line.add(p)
        p = table[p][0]
    return {a for a, c in desk.windows.items() if c["pid"] in line}


def alike(windows):
    """What it takes for two workspaces without a name to be the same one."""
    return sorted((w["kind"], w.get("class") or "", (w.get("cwd") if w["kind"] == "terminal" else w.get("url")) or "") for w in windows)


def seats(desk, names, session_, gone=()):
    """Where each of its workspaces goes: [{space, ws, open, monitor}]. One that is open already, by its
    name or by what is on it, stays where it is. The others get the number they had if that is free, or
    else the next free one of their monitor. ws is None if there is none. gone: windows not to count."""
    front = next((m["name"] for m in desk.monitors if m["focused"]), desk.monitors[0]["name"])
    first_of = {m: (max(n, 1) - 1) // 10 * 10 for m, n in desk.active.items()}
    windows = {a: c for a, c in desk.windows.items() if a not in gone}
    used, table = {c["workspace"]["id"] for c in windows.values()} - {PAD}, None
    names = {n: v for n, v in names.items() if n in used or n not in {desk.windows[a]["workspace"]["id"] for a in gone}}
    out, taken = [], set()
    for s in session_["workspaces"]:
        n = next((n for n, v in sorted(names.items()) if s["name"] and v.lower() == s["name"].lower() and n not in taken), None)
        there = n in used
        if not n and not s["name"]:
            table = table or processes()
            n = next((n for n in sorted(used - taken - set(names)) if n < 9000 and alike(every(dict(zip(("layout", "floating"), capture(desk, n, (), table))))) == alike(every(s))), None)
            there = n is not None
        if n:
            taken.add(n)
        out.append({"space": s, "ws": n, "open": there, "monitor": desk.exist.get(n) if n else s["monitor"] if s["monitor"] in first_of else front})
    free = lambda n, m: n not in used and n not in taken and not names.get(n) and desk.exist.get(n, m) == m
    for again in (False, True):  # first those who can have their own number
        for e in out:
            if e["ws"]:
                continue
            ten = first_of[e["monitor"]]
            e["ws"] = next((n for n in (range(ten + 1, ten + 11) if again else [ten + e["space"]["slot"]]) if free(n, e["monitor"])), None)
            if e["ws"]:
                taken.add(e["ws"])
    return out


def missing(desk, pad):
    """What of a saved scratchpad is not on it now, or None if all of it is."""
    kind = lambda w: tuple(alike([w])[0])
    have = [kind(w) for w in every(dict(zip(("layout", "floating"), capture(desk, PAD))))] if desk.on_pad() else []

    def left(w):
        if kind(w) in have:
            have.remove(kind(w))
            tabs = [t for t in map(left, w.get("tabs") or []) if t]
            return {**tabs[0], "tabs": tabs[1:]} if tabs else None
        return {**w, "tabs": [t for t in map(left, w["tabs"]) if t]} if w.get("tabs") else w

    def node(n):
        if not n or "split" not in n:
            return left(n) if n else None
        a, b = node(n["a"]), node(n["b"])
        return {**n, "a": a, "b": b} if a and b else a or b
    out = {"layout": node(pad["layout"]), "floating": [f for f in map(left, pad["floating"]) if f]}
    return out if every(out) else None


def make_room(desk, asked):
    """Asks windows to close, as the overview does, and gives them a moment. Those with something unsaved may stay."""
    Overview().tell(do="closing")  # a picture taken of one that is closing is the end of the shell
    time.sleep(0.08)
    dispatch("function() " + "".join(f'hl.dispatch(hl.dsp.window.close({{ window = "address:{a}" }})) ' for a in asked) + "end")
    until = time.monotonic() + 4
    while time.monotonic() < until and any(a in desk.windows for a in asked):
        time.sleep(0.05)
        desk.look()
    with alone():
        now = Desk()
        names = read_names(now)
        full = {c["workspace"]["id"] for c in now.windows.values()}
        write_names(now, {n: v for n, v in names.items() if n in full})
    return now


def go_there(ws, first=None):
    desk = Desk()
    front = next((m["name"] for m in desk.monitors if m["focused"]), None)
    owner = desk.exist.get(ws) or desk.owner(ws)
    lua = f'hl.dispatch(hl.dsp.focus({{ monitor = "{owner}" }})) ' if owner and owner != front else ""
    lua += f'hl.dispatch(hl.dsp.focus({{ workspace = "{ws}" }})) '
    if first in desk.windows:
        lua += f'hl.dispatch(hl.dsp.focus({{ window = "address:{first}" }})) '
    dispatch(still(lua))


def in_event(spaces):
    """[[number, name]] for an event, which Hyprland cuts off at 1024 characters."""
    for most in (LONGEST, 24, 12, 4, 0):
        out = [[n, (name or "")[:most]] for n, name in spaces]
        if len(json.dumps(out)) < 700:
            break
    return out


def open_session(saved, o, wait, sig=None):
    """sig: it is the last session, and once it is back that is dealt with."""
    stay = o["no-focus"]
    with alone("open"):
        with alone():
            desk = Desk()
            names = read_names(desk)
        pad = saved.get("scratchpad")
        # What is on the scratchpad stays, unless the session has one to take its place.
        closing = sorted(set(desk.windows) - own_windows(desk) - (set() if pad else set(desk.on_pad()))) if o["replace"] else []
        plan_ = seats(desk, names, saved, closing)
        to_pad = pad and (pad if closing and set(desk.on_pad()) <= set(closing) else missing(desk, pad))
        if o["dry-run"]:
            would = lambda s: [{"window": say_window(w), "run": run, "cwd": at, "note": note} for w in every(s) for run, at, note in [starting(w)]]
            if o["json"]:
                show({"ok": True, "action": "open", "dry_run": True, "name": saved["name"], "slug": saved["slug"], "closes": [{"address": a, "class": desk.windows[a]["class"], "title": desk.windows[a]["title"]} for a in closing],
                      "workspaces": [{"name": e["space"]["name"], "workspace": e["ws"], "action": "none" if e["open"] else "open" if e["ws"] else "skip",
                                      "windows": would(e["space"])} for e in plan_],
                      **({"scratchpad": {"action": "open" if to_pad else "none", "windows": would(to_pad) if to_pad else []}} if pad else {})})
                return
            print(f"Would open {saved['name']}:" if to_pad or any(not e["open"] for e in plan_) else f"All of {saved['name']} is open already.")
            if closing:
                print(f"  First {many(len(closing), 'window')} would be asked to close:", *("    " + desk.say(a) for a in closing), sep="\n")
            rows = [(called(e["space"]), f"open already, on {e['ws']}" if e["open"] else f"on {e['ws']}" if e["ws"] else "no room, all ten numbers there are in use", None if e["open"] or not e["ws"] else e["space"]) for e in plan_]
            for name, what, space in [*rows, *([("Scratchpad", "on the scratchpad" if to_pad else "all of it is there already", to_pad)] if pad else [])]:
                print(f"  {name}: {what}")
                if space:
                    for w in every(space):
                        run, _, note = starting(w)
                        print(f"    {say_window(w)}", *([f"        {shlex.join(run)}"] if run else []), *([f"        {note}"] if note else []), sep="\n")
            return

        signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))  # and still tidy up
        if closing:
            desk = make_room(desk, closing)
            plan_ = seats(desk, read_names(desk), saved)
            to_pad = pad and missing(desk, pad)
        stayed = [a for a in closing if a in desk.windows]
        seated = [e for e in plan_ if e["ws"]]
        # Where to land: on what was in front then.
        main = next((e for e in seated if e["space"]["id"] == saved.get("active_workspace")), seated[0] if seated else None)
        if not main and saved["workspaces"]:
            raise Oops("There is no room for it: all ten workspaces are in use.")
        new, avoid = [e for e in seated if not e["open"]], {e["ws"] for e in seated}
        for e in new:
            e["opening"] = Opening(desk, e["space"], e["ws"], e["space"]["name"], False, avoid)
            avoid.add(e["opening"].on)
        tucked = Opening(desk, {"name": None, **to_pad}, PAD, None, False, avoid) if to_pad else None
        front = next((m["name"] for m in desk.monitors if m["focused"]), None)
        shown = [e for e in new if e["monitor"] == front]
        guide, landed = None, False
        if not stay and not o["instant"]:
            guide, up = Overview(), False
            if shown:
                lead = main if main in shown else shown[0]
                up = guide.lift("open", lead["ws"], "" if sig else saved["name"], wait, last=bool(sig), all=in_event([(e["ws"], e["space"]["name"]) for e in shown]))
            elif not new and main and main["monitor"] == front and main["ws"] != desk.current:
                up = guide.lift("focus", main["ws"], main["space"]["name"] or "")
            guide = guide if up else None
        told, arrived = set(), [False]

        def spot():
            """The one to land on: what was in front, or the first that came if nothing did there."""
            e = main if not main or main["open"] or main["opening"].at else next((e for e in new if e["opening"].at), None)
            return (None, None) if not e else (e["ws"], None) if e["open"] else (e["opening"].ws, next((a for _, a in sorted(e["opening"].at.items()) if a in desk.windows), None))

        def seen():
            nonlocal landed
            for e in new:
                if e["opening"].shown and id(e) not in told:
                    told.add(id(e))
                    if guide:  # it fills up there while the others are still under way
                        guide.tell(do="part", ws=e["opening"].ws, was=e["ws"])
            if not new or arrived[0] or stay or not all(e["opening"].shown or e["opening"].done for e in new):
                return  # what goes on the scratchpad is out of sight: nobody waits for that
            ws, first = spot()
            if ws:
                arrived[0] = True
                landed = guide.ready(ws, first) if guide else None
                if landed is None:
                    go_there(ws, first)
                    landed = True
        try:
            if new or tucked:
                together([*(e["opening"] for e in new), *([tucked] if tucked else [])], wait, seen)
            if new or not main:
                pass
            elif guide:
                arrived[0], landed = True, guide.landed()
            elif not stay:
                arrived[0], landed = True, True
                go_there(main["ws"])
        finally:
            if guide and not arrived[0]:
                guide.tell(do="cancel")
        now = Desk()

    came = [e for e in new if any(a in now.windows for a in e["opening"].at.values())]
    padded = [a for a in tucked.at.values() if a in now.windows] if tucked else []
    ok = bool(came or padded) or not (new or tucked)
    if sig and ok:
        deal_with_last(sig)
    where = lambda e: e["opening"].ws if e in new else e["ws"]
    if o["json"]:
        show({"ok": ok, "action": "opened" if new or tucked else "focused", "dry_run": False, "name": saved["name"], "slug": saved["slug"], "workspace": where(main) if main else None, "in_front": landed is True,
              "stayed_open": [{"address": a, "class": now.windows[a]["class"], "title": now.windows[a]["title"]} for a in stayed if a in now.windows],
              "workspaces": [{"name": e["space"]["name"], "workspace": where(e), "action": "none" if e["open"] else "skipped" if not e["ws"] else "opened" if e in came else "failed", "arranged": e["opening"].placed if e in new else None,
                              "note": e["opening"].error if e in new else None if e["ws"] else "All ten workspaces there are in use.",
                              "windows": [{"window": say_window(w), "address": e["opening"].at.get(i), "note": e["opening"].trouble.get(i)} for i, w in enumerate(e["opening"].windows)] if e in new else []} for e in plan_],
              **({"scratchpad": {"action": "none" if not tucked else "opened" if padded else "failed", "note": tucked.error if tucked else None,
                                 "windows": [{"window": say_window(w), "address": tucked.at.get(i), "note": tucked.trouble.get(i)} for i, w in enumerate(tucked.windows)] if tucked else []}} if pad else {})})
    else:
        print(f"Opened {saved['name']}: {len(came)} of {many(len(new), 'workspace')}." if len(came) < len(new) else f"Opened {saved['name']}." if new or tucked else f"All of {saved['name']} is open already.")
        for e in plan_:
            print(f"  {called(e['space'])}: " + (f"was open already, on {e['ws']}" if e["open"] else f"on {where(e)}" if e in came else "nothing of it opened" if e["ws"] else "left out, all ten workspaces there are in use"))
            if e in new:
                for i, why in sorted(e["opening"].trouble.items()):
                    print(f"    {say_window(e['opening'].windows[i])}: {why}")
                if e["opening"].error:
                    print("    " + e["opening"].error)
        if pad:
            print("  Scratchpad: " + ("all of it was there already" if not tucked else f"{len(padded)} of {many(len(tucked.windows), 'window')}" if len(padded) < len(tucked.windows) else many(len(padded), "window")))
            for i, why in sorted(tucked.trouble.items()) if tucked else ():
                print(f"    {say_window(tucked.windows[i])}: {why}")
        for a in stayed:
            if a in now.windows:
                print("  Still open, it may be asking something: " + now.say(a))
        if any(e in came and not e["opening"].placed for e in new):
            print("  The tiles are where Hyprland put them: their places need the Hyprland plugin and the dwindle layout.")
    if not ok:
        raise Failed


def do_session(args, o):
    what = args.pop(0).lower() if args else "list"
    what = {"ls": "list", "remove": "rm", "delete": "rm", "load": "open", "launch": "open", "switch": "open"}.get(what, what)
    if what not in SESSION:
        near = difflib.get_close_matches(what, SESSION, 1, 0.6)
        raise Oops(f"There is no `liftoff session {what}`." + (f" Did you mean `liftoff session {near[0]}`?" if near else " To open one: liftoff session open " + slug(what)) + "\nRun: liftoff help session", 2)
    does, takes = SESSION[what]
    for k in OPTIONS["session"]:
        if o[k] and k not in takes:
            raise Oops(f"`liftoff session {what}` has no --{k}.\nRun: liftoff help session", 2)
    does(args, o)


OPENING = ("replace", "background", "no-focus", "go", "instant", "wait", "dry-run")
SESSION = {"save": (session_save, ("force", "dry-run")), "open": (session_open, OPENING), "restore": (session_restore, OPENING), "list": (session_list_all, ()),
           "show": (session_show, ()), "rm": (session_rm, ()), "dismiss": (session_dismiss, ()), "autosave": (session_autosave, ("quiet",))}


# ---- tidying

BUILTIN = {
    "by-project": """# By project

One workspace per project, with everything for it together.

- A terminal belongs to the project its folder (`cwd`) is in: the top folder of the repository, not a folder within it.
- An editor, and a browser window whose title is about that project, go with its terminals.
- Name each workspace after its project, in a word or two.
- What belongs to no project (mail, chat, music) goes together on workspaces after the projects.
- Projects with the most windows, or in use now, come first.
""",
    "by-app": """# By app

One workspace per kind of app.

- Code: terminals and editors. Web: browsers and web apps. Comms: mail, chat and calls. Media: music, video and pictures.
- In that order, and no workspace for a kind there is nothing of.
- More than 4 windows of a kind: split them in two, terminals by the folder they are in.
- Name each workspace after its kind.
""",
    "focus": """# Focus

What is being worked on in front, everything else out of the way.

- The project of the focused window goes on workspace 1: its terminals and editor, 3 windows at most, the main one large.
- What goes with it (its browser windows, documents, logs) goes on workspace 2.
- Chat, mail, social and media go on the last workspaces in use, together. Never close them.
- Other projects stay as they are, in between.
- Name 1 after the project, and 2 after what is on it.
""",
}


def rules():
    """How the user likes things in any case. The older place for it still counts."""
    path = next((p for p in (RULES, OLD_RULES) if os.path.exists(p)), RULES)
    text = text_of(path)
    return {"path": path, "exists": text is not None, "text": text}


def text_of(path):
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except (OSError, UnicodeDecodeError):
        return None


def templates():
    """name -> the user's own, or else one that comes with Liftoff"""
    out = {n: {"name": n, "source": "builtin", "path": None, "text": t} for n, t in BUILTIN.items()}
    with contextlib.suppress(OSError):
        for f in os.listdir(TIDY):
            if f.endswith(".md") and not f.startswith(".") and f != "default.md" and text_of(os.path.join(TIDY, f)) is not None:
                out[f[:-3]] = {"name": f[:-3], "source": "user", "path": os.path.join(TIDY, f), "text": text_of(os.path.join(TIDY, f))}
    return dict(sorted(out.items(), key=lambda t: (t[1]["source"] == "builtin", t[0])))


def about(text):
    """The first line that says something."""
    lines = [l.strip() for l in re.sub(r"\A---\n.*?\n---\n", "", text, flags=re.S).splitlines() if l.strip()]
    return short(next((l for l in lines if not l.startswith("#")), lines[0] if lines else "").lstrip("#-* "), 100)


def brief():
    return [{"name": t["name"], "source": t["source"], "description": about(t["text"]), "path": t["path"]} for t in templates().values()]


def template(name):
    all_, low = templates(), clean(name).lower().removesuffix(".md")
    found = next((t for n, t in all_.items() if n.lower() in (low, slug(low))), None)
    if not found:
        near = difflib.get_close_matches(low, all_, 1, 0.5)
        raise Oops(f"There is no template \"{clean(name)}\"." + (f" Did you mean {near[0]}?" if near else "") + " There are: " + ", ".join(all_)
                   + f"\nA new one is a file: {tilde(TIDY)}/{slug(name) or 'name'}.md", 2)
    return found


def do_tidy(args, o):
    few(args, 2, "tidy")
    what = args.pop(0) if args else "help"
    if args and what != "rules":
        few(args, 0, "tidy")
    if o["template"] is not None and what != "context":
        raise Oops("--template goes with `liftoff tidy context`.", 2)
    base = rules()

    def tell(t, where):
        if o["json"]:
            show(t)
        else:
            print(t["text"].rstrip(), flush=True)
            print(f"\n({tilde(where)})", file=sys.stderr)  # apart, so the text can go in a file

    if what == "help":
        do_help(["tidy"], o)
    elif what == "rules":
        if args and args[0].lower() != "default":
            t = template(args[0])
            tell(t, t["path"] or f"comes with Liftoff, your own would be {tilde(TIDY)}/{t['name']}.md")
        elif base["exists"] or o["json"]:
            tell(base, base["path"])
        else:
            print(NO_RULES.format(base["path"]))
    elif what == "templates":
        if o["json"]:
            show({"path": TIDY, "templates": brief()})
        else:
            for t in brief():
                print(f"{t['name']}  ({tilde(t['path']) if t['path'] else 'comes with Liftoff'})\n    {t['description']}")
            print("\nUse one: liftoff tidy context --template NAME --json")
    elif what == "context":
        chosen = template(o["template"]) if o["template"] is not None and clean(o["template"]).lower() != "default" else None
        desk = Desk()
        names = read_names(desk)
        s, kept = state(desk, names), [{k: w[k] for k in ("name", "slug", "windows", "apps", "open")} for w in saved_list(names) if not w.get("error")]
        if o["json"]:
            show({"state": s, "rules": base, "base_rules": base, "template": chosen, "templates": brief(), "saved_workspaces": kept, "recent_names": recent_names(),
                  "oma_use": bool(oma_use()), **({"layouts_hint": LAYOUTS_HINT} if oma_use() else {}), "plan_schema": SCHEMA, "plan_example": EXAMPLE})
        else:
            print(state_text(s), "", "Rules (" + base["path"] + "):", (base["text"] or "none yet").rstrip(), "",
                  *([f"Template {chosen['name']}, which goes before the rules:", chosen["text"].rstrip(), ""] if chosen else []),
                  "Templates: " + ", ".join(templates()), "Saved workspaces: " + (", ".join(w["name"] for w in kept) or "none"),
                  "Names typed lately: " + (", ".join(recent_names()) or "none"), *(["", LAYOUTS_HINT] if oma_use() else []), "", "Then: liftoff apply (format: liftoff help apply)", sep="\n")
    else:
        raise Oops(f"liftoff tidy {what}? There is `liftoff tidy context`, `liftoff tidy templates` and `liftoff tidy rules`.", 2)


def do_toggle(args, o):
    few(args, 0, "toggle")
    session()
    dispatch('hl.dsp.global("liftoff:toggle")')
    if o["json"]:
        show({"ok": True})


def do_help(args, o):
    topic = command(args[0])[0] if args else None
    if o["json"]:
        show({"help": TOPICS[topic] if topic else HELP, **({"plan_schema": SCHEMA, "plan_example": EXAMPLE} if topic in ("apply", "tidy") else {})})
    else:
        print(TOPICS[topic] if topic else HELP)


COMMANDS = {"help": do_help, "state": do_state, "name": do_name, "move": do_move, "swap": do_swap, "focus": do_focus, "compact": do_compact,
            "save": do_save, "open": do_open, "saved": do_saved, "apply": do_apply, "undo": do_undo, "tidy": do_tidy, "toggle": do_toggle, "session": do_session}
# Which options each takes; True for one with a value.
UNSEEN = {"background": 0, "instant": 0, "dry-run": 0}  # those that arrange things show it, unless told not to
OPTIONS = {"name": {"clear": 0, "current": 0, "batch": 0, "stdin": 0, **UNSEEN}, "move": {"beside": 1, "side": 1, **UNSEEN}, "swap": UNSEEN,
           "compact": {"monitor": 1, **UNSEEN}, "apply": UNSEEN, "undo": UNSEEN, "tidy": {"template": 1},
           "save": {"as": 1, "force": 0, "dry-run": 0}, "open": {"ws": 1, "new": 0, "background": 0, "no-focus": 0, "go": 0, "instant": 0, "wait": 1, "dry-run": 0},
           "session": {"replace": 0, "background": 0, "no-focus": 0, "go": 0, "instant": 0, "wait": 1, "force": 0, "quiet": 0, "dry-run": 0}}


def few(args, most, name, least=0):
    if len(args) > most or len(args) < least:
        raise Oops(TOPICS[name].split("\n\n")[0] + f"\nRun: liftoff help {name}", 2)


def command(word):
    """The command meant, and any arguments an alias stands for."""
    w = word.lower()
    if w in COMMANDS:
        return w, []
    if w in ALIASES:
        return ALIASES[w], MORE.get(w, [])
    near = difflib.get_close_matches(w, [*COMMANDS, *ALIASES], 1, 0.5)
    raise Oops(f"There is no `liftoff {word}`." + (f" Did you mean `liftoff {ALIASES.get(near[0], near[0])}`?" if near else "") + "\nRun: liftoff help", 2)


def parse(argv):
    o = {"json": False, **{k: None if value else False for known in OPTIONS.values() for k, value in known.items()}}
    first = next((a for a in argv if not a.startswith("-")), None)
    if first is None:
        for a in argv:
            if a not in ("--json", "--help", "-h"):
                raise Oops(f"What does {a} go with?\nRun: liftoff help", 2)
        o["json"] = "--json" in argv
        return "help", [], o
    name, extra = command(first)
    argv = argv[:]
    argv.remove(first)
    argv = extra + argv
    known, args, asked = OPTIONS.get(name, {}), [], False
    while argv:
        a = argv.pop(0)
        if a == "--":
            args += argv
            break
        key, eq, value = a[2:].partition("=")
        if a in ("--help", "-h"):
            asked = True
        elif a == "--json":
            o["json"] = True
        elif a == "-n" and "dry-run" in known:
            o["dry-run"] = True
        elif a == "-b" and "background" in known:
            o["background"] = True
        elif a.startswith("--") and key in known and bool(eq) <= bool(known[key]):
            if known[key] and not eq:
                if not argv:
                    raise Oops(f"--{key} needs a value.\nRun: liftoff help {name}", 2)
                value = argv.pop(0)
            o[key] = value if known[key] else True
        elif a.startswith("-") and a != "-":
            near = difflib.get_close_matches(key, [*known, "json"], 1, 0.5)
            raise Oops(f"`liftoff {name}` has no {a}." + (f" Did you mean --{near[0]}?" if near else "") + f"\nRun: liftoff help {name}", 2)
        else:
            args.append(a)
    if asked and name != "help":
        return "help", [name], o
    return name, args, o


def main(argv):
    try:
        name, args, o = parse(argv)
        COMMANDS[name](args, o)
        sys.stdout.flush()
    except Oops as e:
        if "--json" in argv:
            show({"ok": False, "error": str(e)})
        else:
            print(e, file=sys.stderr)
        return e.code
    except Failed:
        return 1
    except BrokenPipeError:
        os.dup2(os.open(os.devnull, os.O_WRONLY), 1)
    except KeyboardInterrupt:
        return 130
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
