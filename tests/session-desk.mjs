import { mkdtempSync, mkdirSync, copyFileSync, chmodSync, readFileSync, writeFileSync, existsSync, rmSync } from "node:fs"
import { spawnSync, spawn } from "node:child_process"
import { createServer } from "node:net"
import { fileURLToPath } from "node:url"
import { tmpdir } from "node:os"
import { join, delimiter } from "node:path"
// What the tests of sessions share: a desktop in a file, and an overview that answers.
import { after } from "node:test"
import assert from "node:assert/strict"

const here = p => fileURLToPath(new URL(p, import.meta.url)), cli = here("../bin/liftoff"), made = [], procs = []
after(() => { procs.forEach(p => { try { process.kill(p) } catch {} }); made.forEach(d => rmSync(d, { recursive: true, force: true })) })

export function desk(change = {}, names = {}) {
  const dir = mkdtempSync(join(tmpdir(), "liftoff-sessions-")), at = (...p) => join(dir, ...p)
  made.push(dir)
  for (const d of ["bin", "state/omarchy", "config/omarchy", "run/hypr/one", "share/applications", "api", "web", "docs"]) mkdirSync(at(d), { recursive: true })
  copyFileSync(here("fake-hyprctl"), at("bin/hyprctl")); chmodSync(at("bin/hyprctl"), 0o755)
  for (const a of ["foot", "chromium", "omacalc", "firefox"]) { writeFileSync(at("bin", a), "#!/bin/sh\n"); chmodSync(at("bin", a), 0o755) }
  writeFileSync(at("desk.json"), JSON.stringify({ log: [], homes: {}, dwindle: true, monitors: [{ name: "eDP-1", active: 1, focused: true }], windows: [], ...change }))
  writeFileSync(at("share/applications/omacalc.desktop"), "[Desktop Entry]\nExec=omacalc %U\n")
  const namesFile = at("state/omarchy/liftoff-workspaces.json"), last = at("state/omarchy/liftoff-last-session.json"), folder = at("config/omarchy/liftoff/sessions")
  const env = { ...process.env, PATH: at("bin") + delimiter + "/usr/bin:/bin" + delimiter + process.env.PATH, FAKE_DESK: at("desk.json"), HOME: dir, SHELL: "/bin/bash", XDG_STATE_HOME: at("state"), XDG_CONFIG_HOME: at("config"), XDG_DATA_HOME: at("share"), XDG_DATA_DIRS: at("none"), XDG_RUNTIME_DIR: at("run"), HYPRLAND_INSTANCE_SIGNATURE: "one" }
  const now = () => JSON.parse(readFileSync(at("desk.json"), "utf8")), read = f => existsSync(f) ? JSON.parse(readFileSync(f, "utf8")) : null
  const run = args => { const r = spawnSync(cli, args, { env, encoding: "utf8" }); for (const w of now().windows) if (w.pid && w.pid !== process.pid && !procs.includes(w.pid)) procs.push(w.pid); return { code: r.status, out: r.stdout, err: r.stderr } }
  const ok = args => { const r = run(args); assert.equal(r.code, 0, args.join(" ") + ": " + r.err + r.out); return r.out }
  const name = n => writeFileSync(namesFile, JSON.stringify({ version: 1, session: env.HYPRLAND_INSTANCE_SIGNATURE, names: n, recent: [] }))
  if (Object.keys(names).length) name(names)
  const set = f => { const q = now(); f(q); writeFileSync(at("desk.json"), JSON.stringify(q)) }
  return {
    at, run, ok, now, env, set, name, folder, last: () => read(last), names: () => read(namesFile)?.names || {}, json: args => JSON.parse(ok([...args, "--json"])),
    file: s => read(join(folder, s + ".json")), put: (s, data) => { mkdirSync(folder, { recursive: true }); writeFileSync(join(folder, s + ".json"), typeof data === "string" ? data : JSON.stringify(data)) },
    on: ws => now().windows.filter(w => w.ws === ws),
    // Logged out and in again: other windows, another Hyprland, no names.
    login: (sig, windows = []) => { env.HYPRLAND_INSTANCE_SIGNATURE = sig; mkdirSync(at("run/hypr", sig), { recursive: true }); set(q => { q.windows = windows; q.trees = {}; q.homes = {}; q.monitors.forEach((m, i) => { m.active = i * 10 + 1 }) }) }
  }
}
export const W = (id, ws, cls = "foot", more = {}) => ({ id, ws, cls, title: cls, ...more })
const term = cwd => ({ kind: "terminal", app: "foot", cwd, class: "foot" })
export const calc = { kind: "app", exec: ["omacalc"], class: "omacalc" }
const two = (a, b, ratio = 0.5, split = "h") => ({ split, ratio, a, b })
// Three workspaces: 1 Code, 3 Web, and 4 without a name.
export const WORK = { name: "Work", active_workspace: 3, workspaces: [
  { id: 1, slot: 1, monitor: "eDP-1", name: "Code", layout: two(term("~/api"), term("~/web"), 0.62) },
  { id: 3, slot: 3, monitor: "eDP-1", name: "Web", layout: { kind: "webapp", app: "chromium", url: "https://example.com/charts" } },
  { id: 4, slot: 4, monitor: "eDP-1", name: null, layout: calc }
] }
export const went = d => d.now().log.filter(l => /dsp\.focus\(/.test(l))
export const spots = r => r.workspaces.map(w => [w.name, w.workspace, w.action])


// What the overview would say, on the socket of Hyprland's events.
export async function overview(d, says) {
  const heard = [], links = []; let seen = 0
  const server = createServer(l => { links.push(l); l.on("error", () => {}) }); await new Promise(r => server.listen(d.at("run/hypr/one/.socket2.sock"), r))
  const look = setInterval(() => {
    let log; try { log = d.now().log } catch { return }
    for (; seen < log.length; seen++) {
      const m = /^hl\.dsp\.event\("liftoff ((?:\\.|[^"\\])*)"\)$/.exec(log[seen]); if (!m) continue
      const e = JSON.parse(m[1].replace(/\\(\d{3})/g, (_, n) => String.fromCharCode(+n))); heard.push({ ...e, bytes: m[1].length })
      for (const is of says[e.do] || []) links.at(-1).write(`custom>>liftoff ${JSON.stringify({ re: e.token, is })}\n`)
    }
  }, 10)
  const run = args => new Promise(r => { let out = ""; const p = spawn(cli, [...args, "--json"], { env: d.env }); p.stdout.on("data", x => out += x); p.on("exit", code => { for (const w of d.now().windows) if (w.pid && w.pid !== process.pid) procs.push(w.pid); r({ code, ...JSON.parse(out) }) }) })
  return { run, heard, does: () => heard.map(h => h.do), end: () => { clearInterval(look); links.forEach(l => l.destroy()); server.close() } }
}
