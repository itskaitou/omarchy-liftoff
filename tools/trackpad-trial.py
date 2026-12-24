#!/usr/bin/env python3
"""Try finger tracking on a real trackpad for a few seconds.

Loads the plugin, listens to four-finger swipes up, prints what arrived, and
unloads it again. Nothing is installed and no existing gesture changes.
"""
import os, socket, subprocess, sys, time

SECONDS = int(sys.argv[1]) if len(sys.argv) > 1 else 20
SO = os.path.join(os.path.dirname(os.path.realpath(__file__)), "..", "build", "liftoff.so")
SO = os.path.realpath(SO)


def ctl(*args):
    r = subprocess.run(["hyprctl", *args], capture_output=True, text=True, timeout=5)
    return (r.stdout + r.stderr).strip()


def main():
    sock = socket.socket(socket.AF_UNIX)
    sock.connect(f"{os.environ['XDG_RUNTIME_DIR']}/hypr/{os.environ['HYPRLAND_INSTANCE_SIGNATURE']}/.socket2.sock")
    loaded = ctl("plugin", "load", SO)
    if loaded != "ok":
        sys.exit(f"The plugin did not load: {loaded}")
    try:
        bound = ctl("eval", "assert(hl.plugin.liftoff.bind(4))")
        if bound != "ok":
            sys.exit(f"Could not listen for four fingers: {bound}")
        print(f"Swipe UP with FOUR fingers a few times in the next {SECONDS} seconds.")
        print("Try a slow one, a fast flick, and one where you change your mind.\n", flush=True)
        swipes, cur, buf, stop = [], None, b"", time.monotonic() + SECONDS
        while (left := stop - time.monotonic()) > 0:
            sock.settimeout(left)
            try:
                data = sock.recv(65536)
            except TimeoutError:
                break
            if not data:
                break
            buf += data
            *lines, buf = buf.split(b"\n")
            for line in lines:
                name, _, value = line.decode(errors="replace").partition(">>")
                if name != "liftoffswipe":
                    continue
                kind, *rest = value.split(",")
                if kind == "begin":
                    cur = []
                elif kind == "update" and cur is not None:
                    cur.append((float(rest[0]), int(rest[1]), time.monotonic()))
                elif kind == "end" and cur is not None:
                    swipes.append(cur)
                    report(len(swipes), cur, rest)
                    cur = None
        print(f"\nDone: {len(swipes)} swipes seen.")
    finally:
        print("Plugin unloaded:", ctl("plugin", "unload", SO))


def report(n, moves, end):
    if not moves:
        print(f"{n}. no movement")
        return
    y = peak = 0.0
    for dy, _, _ in moves:
        y += dy
        peak = max(peak, y)
    ms = moves[-1][1] - moves[0][1]
    gaps = sorted(b[1] - a[1] for a, b in zip(moves, moves[1:])) or [0]
    last = [m for m in moves if moves[-1][1] - m[1] <= 50]
    speed = sum(m[0] for m in last) / max(8, last[-1][1] - last[0][1])
    lift = int(end[1]) - moves[-1][1]
    bar = "#" * min(40, int(peak / 12))
    print(f"{n}. {bar:<40} top {peak:4.0f}px  ended {y:4.0f}px  {ms:4d}ms  {len(moves):3d} updates, every {gaps[len(gaps) // 2]}ms (worst {gaps[-1]})  "
          f"let go at {speed:+.2f}px/ms, seen {lift}ms later{'  cancelled' if end[0] == '1' else ''}", flush=True)


main()
