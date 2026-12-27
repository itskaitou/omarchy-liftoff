import { mkdtempSync, mkdirSync, copyFileSync, chmodSync, readFileSync, writeFileSync, existsSync, readdirSync, rmSync, statSync } from "node:fs"
import { spawnSync, spawn } from "node:child_process"
import { createServer } from "node:net"
import { fileURLToPath } from "node:url"
import { tmpdir } from "node:os"
import { join, delimiter } from "node:path"
import test, { after } from "node:test"
import assert from "node:assert/strict"

const here = p => fileURLToPath(new URL(p, import.meta.url)), cli = here("../bin/liftoff"), made = [], procs = []
after(() => { procs.forEach(p => { try { process.kill(p) } catch {} }); made.forEach(d => rmSync(d, { recursive: true, force: true })) })

// A desktop with tiles, and programs that can be "installed": what is started is only written down.
function desk(change = {}, names = {}) {
  const dir = mkdtempSync(join(tmpdir(), "liftoff-saved-")), at = (...p) => join(dir, ...p)
  made.push(dir)
  for (const d of ["bin", "state/omarchy", "config/omarchy", "run", "share/applications", "api", "web app"]) mkdirSync(at(d), { recursive: true })
  copyFileSync(here("fake-hyprctl"), at("bin/hyprctl")); chmodSync(at("bin/hyprctl"), 0o755)
  for (const a of ["foot", "brave", "chromium", "google-chrome-stable", "spotify", "omacalc", "nvim", "firefox", "slowpoke"]) { writeFileSync(at("bin", a), "#!/bin/sh\n"); chmodSync(at("bin", a), 0o755) }
  writeFileSync(at("desk.json"), JSON.stringify({ log: [], homes: {}, dwindle: true, monitors: [{ name: "eDP-1", active: 1, focused: true }], windows: [], ...change }))
  const file = at("state/omarchy/liftoff-workspaces.json"), saved = at("config/omarchy/liftoff/workspaces")
  if (Object.keys(names).length) writeFileSync(file, JSON.stringify({ version: 1, session: "one", names, recent: [] }))
  const env = { ...process.env, PATH: at("bin") + delimiter + "/usr/bin:/bin" + delimiter + process.env.PATH, FAKE_DESK: at("desk.json"), HOME: dir, SHELL: "/bin/bash", XDG_STATE_HOME: at("state"), XDG_CONFIG_HOME: at("config"), XDG_DATA_HOME: at("share"), XDG_DATA_DIRS: at("none"), XDG_RUNTIME_DIR: at("run"), HYPRLAND_INSTANCE_SIGNATURE: "one" }
  const run = args => { const r = spawnSync(cli, args, { env, encoding: "utf8" }); for (const w of now().windows) if (w.pid && !procs.includes(w.pid)) procs.push(w.pid); return { code: r.status, out: r.stdout, err: r.stderr } }
  const now = () => JSON.parse(readFileSync(at("desk.json"), "utf8"))
  const ok = args => { const r = run(args); assert.equal(r.code, 0, args.join(" ") + ": " + r.err + r.out); return r.out }
  return {
    at, run, ok, now, saved, env, json: args => JSON.parse(ok([...args, "--json"])), names: () => existsSync(file) ? JSON.parse(readFileSync(file, "utf8")).names : {},
    set: f => { const q = now(); f(q); writeFileSync(at("desk.json"), JSON.stringify(q)) },
    put: (slug, data) => { mkdirSync(saved, { recursive: true }); writeFileSync(join(saved, slug + ".json"), typeof data === "string" ? data : JSON.stringify(data)) },
    read: slug => JSON.parse(readFileSync(join(saved, slug + ".json"), "utf8")),
    on: ws => now().windows.filter(w => w.ws === ws)
  }
}
// A process with this command line, in this folder, that a window can be of.
function proc(args, cwd = "/") {
  const p = spawn("bash", ["-c", 'exec -a "$0" python3 - "$@" <<<"import time; time.sleep(30)"', ...args], { cwd, stdio: "ignore" })
  procs.push(p.pid)
  return p.pid
}
const ready = () => new Promise(r => setTimeout(r, 350))
const T = (cwd, more = {}) => ({ kind: "terminal", app: "foot", cwd, ...more })
const rects = l => l.map(w => [...w.at, ...w.size])

test("save: apps, folders and the tree of tiles; open: the same again, to the pixel", () => {
  const w = (id, cls, at, size, more = {}) => ({ id, ws: 1, cls, title: cls, at, size, ...more })
  const d = desk({ dwindle: false, windows: [w("0xa1", "foot", [5, 45], [950, 950]), w("0xa2", "foot", [965, 45], [630, 400]), w("0xa3", "foot", [965, 455], [200, 540]), w("0xa4", "foot", [1175, 455], [420, 540]), w("0xa5", "omacalc", [400, 280], [480, 240], { floating: true })] })
  writeFileSync(d.at("share/applications/omacalc.desktop"), "[Desktop Entry]\nExec=omacalc %U\nName=Calc\n")
  const r = d.json(["save", "--as", "Morning Trading"]); assert.deepEqual([r.action, r.workspace], ["created", 1]); assert.deepEqual(d.names(), { 1: "Morning Trading" }, "it gets the name too")
  const s = d.read("morning-trading"); assert.deepEqual(Object.keys(s), ["name", "slug", "version", "saved_at", "layout", "floating"]); assert.deepEqual([s.name, s.version], ["Morning Trading", 1])
  const l = s.layout; assert.deepEqual([l.split, l.a.kind, l.b.split, l.b.b.split], ["h", "terminal", "v", "h"]); assert.equal(l.ratio, 0.6006)
  assert.deepEqual([s.floating[0].kind, s.floating[0].exec, s.floating[0].x, s.floating[0].y, s.floating[0].w, s.floating[0].h], ["app", ["omacalc"], 0.25, 0.25, 0.3, 0.25])
  assert.equal(statSync(join(d.saved, "morning-trading.json")).mode & 0o77, 0, "only for you to read"); assert.deepEqual(readdirSync(d.saved), ["morning-trading.json"])
  const before = rects(d.now().windows); d.set(q => { q.windows = []; q.dwindle = true })
  const o = d.json(["open", "trading"]); assert.deepEqual([o.action, o.workspace, o.arranged, o.windows.length], ["opened", 1, true, 5])
  const after = rects(d.on(1)); before.forEach((b, i) => b.forEach((v, k) => assert.ok(Math.abs(v - after[i][k]) <= 1, `window ${i}: ${after[i]} for ${b}`)))
  assert.equal(d.on(1)[4].floating, true); assert.deepEqual(d.names(), { 1: "Morning Trading" })
})
test("save: what it says no to", () => {
  const d = desk({ windows: [{ id: "0xa1", ws: 1, cls: "foot", title: "one" }] })
  let r = d.run(["save"]); assert.equal(r.code, 2); assert.match(r.err, /no name yet[\s\S]*--as/); assert.match(d.run(["save", "3", "--as", "X"]).err, /no windows/); assert.match(d.run(["save", "--as", ""]).err, /no name yet/)
  assert.match(d.run(["save", "--as", "x".repeat(41)]).err, /41 characters/); assert.ok(!existsSync(d.saved))
  assert.match(d.ok(["save", "--as", "Deep work", "--dry-run"]), /Would save Deep work: 1 window/); assert.ok(!existsSync(d.saved)); assert.deepEqual(d.names(), {})
  d.ok(["save", "--as", "Deep work"]); assert.equal(d.json(["save"]).action, "updated", "by its name now"); assert.equal(d.json(["save", "deep"]).action, "updated")
  r = d.run(["save", "--as", "Deep-Work"]); assert.equal(r.code, 1); assert.match(r.err, /would take the place of "Deep work"/); d.ok(["save", "--as", "Deep-Work", "--force"]); assert.equal(d.read("deep-work").name, "Deep-Work"); assert.deepEqual(d.names(), { 1: "Deep work" }, "a name it has stays")
  for (const [name, file] of [["../../etc/x", "etc-x"], ["日本 語", "日本-語"], ["🚀", "1f680"], [".hidden", "hidden"]]) { d.ok(["save", "--as", name]); assert.ok(existsSync(join(d.saved, file + ".json")), file) }
})
test("save: what is in a window, and nothing secret", async () => {
  const d = desk(), key = "sk-" + "a1B2c3D4e5F6g7H8", gh = "ghp_" + "Ab1".repeat(12)
  writeFileSync(d.at("share/applications/hey.desktop"), "[Desktop Entry]\nExec=omarchy-launch-webapp https://app.hey.com/calendar_view\n")
  writeFileSync(d.at("share/applications/flat.desktop"), "[Desktop Entry]\nStartupWMClass=org.flat.App\nExec=/usr/bin/flatpak run @@u %U @@ org.flat.App\n")
  const chrome = "/opt/google/chrome/chrome --ozone-platform=wayland --no-first-run"
  const all = {
    own: ["chrome-example.com__charts-Default", ["/usr/lib/chromium/chromium", "--api-key=" + key, `--app=https://me:hunter2@example.com/charts?tab=1&token=${gh}#access_token=zzz`]],
    share: ["chrome-x.com__-Default", [chrome]], desktop: ["chrome-app.hey.com__calendar_view-Profile_2", [chrome]], pwa: ["chrome-" + "abcdefgh".repeat(4) + "-Default", [chrome]], browser: ["google-chrome", [chrome]],
    fox: ["firefox", ["/usr/lib/firefox/firefox"]], native: ["spotify", ["spotify", "--token", gh, "--password=x", "--password-store=basic", "API_KEY=" + key, "--volume", "3"]],
    code: ["thing", ["python3", "-c", "print('" + key + "')"]], flat: ["org.flat.App", ["/app/bin/flat"]], none: ["mystery", ["/nowhere/mystery"]]
  }
  const pids = Object.values(all).map(([, a]) => proc(a, d.at("api"))); await ready()
  d.set(q => { q.windows = Object.values(all).map(([cls], i) => ({ id: "0xb" + i, ws: 1, cls, title: i ? cls : "Bearer " + key, pid: pids[i] })); q.windows.push({ ...q.windows[4], id: "0xbb" }) })
  const r = d.json(["save", "--as", "All"]), text = readFileSync(join(d.saved, "all.json"), "utf8"), of = c => { let f; const go = n => n.split ? (go(n.a), go(n.b)) : n.class === c && (f = f || n); go(r.saved.layout); return f }
  for (const s of [key, gh, "hunter2", "zzz", "--token", "--password=", "API_KEY", "Bearer"]) assert.ok(!text.includes(s), s)
  assert.equal(of(all.own[0]).url, "https://example.com/charts?tab=1"); assert.equal(of(all.own[0]).app, "chromium")
  assert.deepEqual([of(all.share[0]).kind, of(all.share[0]).app, of(all.share[0]).url], ["webapp", "google-chrome-stable", "https://x.com/"])
  assert.deepEqual([of(all.desktop[0]).url, of(all.desktop[0]).args], ["https://app.hey.com/calendar_view", ["--profile-directory=Profile 2"]]); assert.deepEqual(of(all.pwa[0]).args, ["--app-id=" + "abcdefgh".repeat(4)])
  assert.deepEqual([of("google-chrome").kind, of("google-chrome").url, of("firefox").kind, of("firefox").app], ["browser", null, "browser", "firefox"])
  assert.deepEqual(of("spotify").exec.filter(a => a !== "-"), ["spotify", "--password-store=basic", "--volume", "3"]); assert.equal(of("spotify").cwd, "~/api")
  assert.equal(of("thing").exec, null); assert.deepEqual(of("org.flat.App").exec, ["/usr/bin/flatpak", "run", "org.flat.App"]); assert.equal(of("mystery").exec, null)
  assert.ok(r.notes.some(n => /spotify: left out/.test(n)) && r.notes.some(n => /mystery cannot be told/.test(n)) && r.notes.some(n => /Browser windows open empty/.test(n)), r.notes.join("\n"))
  // an address filled in by hand is still there after saving again
  const s = d.read("all"), fill = n => n.split ? fill(n.a) || fill(n.b) : n.class === "firefox" ? n.url = "https://example.org/" : false; fill(s.layout); d.put("all", s)
  assert.ok(JSON.stringify(d.json(["save"]).saved).includes("https://example.org/"))
  // and so is that of a web app, of which the window tells only a part
  d.set(q => { q.windows = [{ id: "0xb1", ws: 1, cls: "chrome-127.0.0.1__board_-Default", title: "Board", pid: pids[1] }] }); let l = d.json(["save", "--as", "Local"]); assert.equal(l.saved.layout.url, "http://127.0.0.1/board/"); assert.match(l.notes[0], /without its port/)
  d.put("local", { ...l.saved, layout: { ...l.saved.layout, url: "http://127.0.0.1:8080/board/" } }); l = d.json(["save", "--as", "Local"]); assert.equal(l.saved.layout.url, "http://127.0.0.1:8080/board/"); assert.deepEqual(l.notes, [])
})
test("save: a terminal's folder, and an editor in it but not just anything", async () => {
  const d = desk(), term = (dir, run) => { const p = spawn("python3", ["-c", "import pty,sys; pty.spawn(sys.argv[1:])", "bash", "--norc", "-ic", run + "; true"], { cwd: d.at(dir), stdio: ["pipe", "ignore", "ignore"] }); procs.push(p.pid); return p.pid }
  writeFileSync(d.at("web app/a b.md"), ""); const nv = `bash -c 'exec -a nvim sleep 30' `
  const fake = (name, args) => `python3 -c 'import os,sys; os.execv("/usr/bin/python3", ["${name}","-c","import time; time.sleep(30)"${args.map(a => `,"${a}"`).join("")}])'`
  const pids = [term("api", "sleep 30"), term("web app", fake("nvim", ["a b.md", "gone.md", "--listen=token"])), term("api", fake("lazygit", ["--password", "x"])), term("api", fake("curl", ["-HAuthorization:x"]))]; await ready(); await ready()
  d.set(q => { q.windows = pids.map((pid, i) => ({ id: "0xc" + i, ws: 1, cls: i ? "foot" : "org.me.notes", title: "t" + i, pid })) })
  d.set(q => { q.windows[0].cls = "foot" })
  const go = n => n.split ? [...go(n.a), ...go(n.b)] : [n], l = go(d.json(["save", "--as", "T"]).saved.layout).sort((a, b) => a.title < b.title ? -1 : 1)
  assert.deepEqual(l.map(w => [w.kind, w.cwd, w.cmd]), [["terminal", "~/api", undefined], ["terminal", "~/web app", ["nvim", "a b.md"]], ["terminal", "~/api", ["lazygit"]], ["terminal", "~/api", undefined]])
})
test("save: fullscreen, tabs, and tiles that overlap", () => {
  const w = (id, at, size, more = {}) => ({ id, ws: 1, cls: "foot", title: id, at, size, ...more })
  const d = desk({ dwindle: false, windows: [w("0xa1", [5, 45], [790, 950]), w("0xa2", [0, 0], [1600, 1000], { full: 2 }), w("0xa3", [805, 505], [790, 490], { grouped: ["0xa3", "0xa4"], hidden: true }), w("0xa4", [805, 505], [790, 490], { grouped: ["0xa3", "0xa4"] })] })
  const l = d.json(["save", "--as", "F"]).saved.layout; assert.deepEqual([l.split, l.a.title, l.b.split, l.b.a.title, l.b.b.title, l.b.b.tabs[0].title], ["h", "0xa1", "v", "0xa2", "0xa4", "0xa3"]); assert.ok(Math.abs(l.ratio - 0.5) < 0.01 && Math.abs(l.b.ratio - 0.5) < 0.05)
  d.set(q => { q.windows = [w("0xa1", [0, 0], [900, 900]), w("0xa2", [100, 100], [900, 900])] }); assert.equal(d.json(["save", "f"]).saved.layout.split, "h")
})
const TRIO = { name: "Trading", layout: { split: "h", ratio: 0.3, a: { kind: "webapp", app: "brave", url: "https://example.com/charts" }, b: { split: "v", ratio: 0.7, a: T("~/api", { cmd: ["nvim", "a b.md"] }), b: T("~/web app") } } }
test("open: written by hand, on the next free one, where every split goes", () => {
  const d = desk({ windows: [{ id: "0xa1", ws: 1, cls: "foot", title: "busy" }, { id: "0xa2", ws: 3, cls: "foot", title: "busy" }], shy: ["brave"] }); d.put("trading", TRIO)
  const o = d.json(["open", "Trading"]); assert.deepEqual([o.action, o.workspace, o.arranged], ["opened", 2, true]); assert.deepEqual(d.names(), { 2: "Trading" }); assert.equal(d.now().monitors[0].active, 2); assert.equal(d.on(2).length, 3)
  const ran = d.now().ran; assert.equal(ran[0], "brave --app=https://example.com/charts"); assert.ok(ran[1].startsWith("foot --working-directory=" + d.at("api") + " /bin/bash -ic ") && ran[1].includes("nvim") && ran[1].includes("exec /bin/bash")); assert.equal(ran[2], `foot '--working-directory=${d.at("web app")}'`)
  const [web, a, b] = rects(d.on(2))
  assert.ok(Math.abs(web[2] - 470) < 3 && web[0] === 5 && Math.abs(a[3] - 662) < 3 && a[0] === b[0] && a[1] < b[1], JSON.stringify([web, a, b]))
  assert.ok(d.now().log.filter(l => !l.includes("exec_cmd") && !l.includes("window_rule")).every(l => l.includes("no_warps = true")), "the pointer stays")
  // again: only goes there
  d.set(q => { q.monitors[0].active = 1; q.log = [] }); const n = d.now().windows.length
  assert.deepEqual([d.json(["open", "trad"]).action, d.now().monitors[0].active, d.now().windows.length], ["focused", 2, n]); assert.ok(d.now().log.every(l => l.includes("no_warps = true")))
  d.set(q => { q.monitors[0].active = 1 }); assert.equal(d.json(["open", "trading", "--no-focus"]).action, "focused"); assert.equal(d.now().monitors[0].active, 1)
  const two = d.json(["open", "trading", "--new"]); assert.deepEqual([two.action, two.workspace, two.name], ["opened", 4, "Trading 2"]); assert.deepEqual(d.names(), { 2: "Trading", 4: "Trading 2" })
})
test("open: out of sight, and then all of it at once", () => {
  const goes = d => d.now().log.filter(l => /dsp\.focus\(\{ workspace/.test(l)), rules = (d, on) => d.now().log.filter(l => l.includes("window_rule") && l.includes("enabled = " + on))
  const d = desk({ windows: [{ id: "0xa1", ws: 1, cls: "foot", title: "busy" }], shy: ["brave"] }); d.put("trading", TRIO); d.json(["open", "trading"])
  const log = d.now().log; assert.equal(goes(d).length, 1); assert.equal(log.indexOf(goes(d)[0]), log.findLastIndex(l => l.includes("hl.dispatch(")), "going there is the last thing that happens")
  assert.match(rules(d, true)[0], /class = "\.\*-example\\092\.com__charts-\.\*" \}, workspace = "2 silent", no_initial_focus = true/); assert.ok(!/ enabled = true/.test(log.at(-1)) && / enabled = false/.test(log.at(-1)), "and the rules are gone after it")
  // The empty one in front: on another number until it is done, and with that one's number then.
  const e = desk({ monitors: [{ name: "eDP-1", active: 4, focused: true }] }); e.put("trading", TRIO); const o = e.json(["open", "trading"])
  assert.deepEqual([o.workspace, o.arranged, e.on(4).length, e.now().windows.length, e.now().monitors[0].active], [4, true, 3, 3, 4]); assert.deepEqual(e.names(), { 4: "Trading" })
  assert.ok(e.now().log.filter(l => l.includes("exec_cmd")).every(l => l.includes('"1 silent"'))); assert.equal(goes(e).length, 1); assert.match(goes(e)[0], /workspace = "4", id = 2 [\s\S]*workspace = "1", id = 4 [\s\S]*focus/)
  const n = desk({ monitors: [{ name: "eDP-1", active: 4, focused: true }] }); n.put("none", { layout: { exec: ["no-such-app"] } }); n.run(["open", "none", "--ws", "6"]); assert.equal(n.now().monitors[0].active, 4, "nothing came: you stay"); assert.deepEqual(n.names(), {})
})
test("open: what it opens draws unseen for a while, and only that", () => {
  const d = desk({ windows: [{ id: "0xa1", ws: 1, cls: "foot", title: "busy" }] }); d.put("trading", TRIO); d.json(["open", "trading", "--background"])
  const log = d.now().log, wakes = log.filter(l => l.includes("liftoff_awake")), ours = d.on(2).map(w => w.id).sort()
  assert.ok(log.filter(l => l.includes("render_unfocused")).every(l => l.includes('match = { tag = "liftoff-awake" }, render_unfocused = true')), "by window, not by class: others of the same app are left alone")
  const last = wakes.at(-1); assert.deepEqual([...last.matchAll(/all\["(0x\w+)"\] = \d+/g)].map(m => m[1]).sort(), ours, "all of them, once they are in their places"); assert.ok(!last.includes('"0xa1"'))
  assert.ok(last.includes('name = "liftoff-awake", enabled = false'), "Hyprland ends it, whether or not the command is still there")
})
// The overview, as far as the command can tell: it answers in events on Hyprland's socket. says: what to "open", "focus" and "ready".
async function overview(d, says) {
  mkdirSync(d.at("run/hypr/one"), { recursive: true })
  const heard = [], links = []; let seen = 0
  const server = createServer(l => { links.push(l); l.on("error", () => {}) }); await new Promise(r => server.listen(d.at("run/hypr/one/.socket2.sock"), r))
  const look = setInterval(() => {
    let log; try { log = d.now().log } catch { return } // being written
    for (; seen < log.length; seen++) {
      const m = /^hl\.dsp\.event\("liftoff ((?:\\.|[^"\\])*)"\)$/.exec(log[seen]); if (!m) continue
      const e = JSON.parse(m[1].replace(/\\(\d{3})/g, (_, n) => String.fromCharCode(+n))); heard.push({ ...e, after: seen })
      for (const is of says[e.do] || []) links.at(-1).write(`custom>>something else\ncustom>>liftoff {"re": "other", "is": "stayed"}\ncustom>>liftoff ${JSON.stringify({ re: e.token, is })}\n`)
    }
  }, 10)
  const run = args => new Promise(r => { let out = ""; const p = spawn(cli, [...args, "--json"], { env: d.env }); p.stdout.on("data", x => out += x); p.on("exit", code => { for (const w of d.now().windows) if (w.pid) procs.push(w.pid); r({ code, ...JSON.parse(out) }) }) })
  return { run, heard, does: () => heard.map(h => h.do), end: () => { clearInterval(look); links.forEach(l => l.destroy()); server.close() } }
}
const goes = d => d.now().log.filter(l => /dsp\.focus\(/.test(l))
const busy = { windows: [{ id: "0xa1", ws: 1, cls: "foot", title: "busy" }] }
test("open: the overview takes you there", async () => {
  const d = desk(busy), o = await overview(d, { open: ["coming"], ready: ["here", "landed"], focus: ["coming", "landed"] }); d.put("trading", TRIO)
  try {
    const r = await o.run(["open", "trading"]); assert.deepEqual([r.action, r.workspace, r.arranged, r.in_front], ["opened", 2, true, true]); assert.deepEqual(goes(d), [], "it goes there, not the command")
    const [up, there] = o.heard; assert.deepEqual([o.does(), up.ws, up.name, there.ws, up.token === there.token, there.first === d.on(2)[0].id], [["open", "ready"], 2, "Trading", 2, true, true])
    assert.ok(d.now().log.findIndex(l => l.includes("exec_cmd")) > up.after && d.now().log.findLastIndex(l => /window\.(move|resize)|p\.place/.test(l)) < there.after, "up before anything starts, ready after everything has its place")
    const f = await o.run(["open", "trading"]); assert.deepEqual([f.action, f.in_front, o.does().at(-1), goes(d)], ["focused", true, "focus", []])
    d.set(q => { q.monitors[0].active = 2 }); assert.equal((await o.run(["open", "trading"])).in_front, true); assert.equal(o.heard.length, 3, "in front already: nothing to show")
  } finally { o.end() }
})
test("open: you went elsewhere, it says no, it goes silent, and without it", async () => {
  const with_ = async (says, args, then) => { const d = desk(busy), o = await overview(d, says); d.put("trading", TRIO); d.put("none", { layout: { exec: ["no-such-app"] } }); try { then(await o.run(args), o, d) } finally { o.end() } }
  await with_({ open: ["coming"], ready: ["stayed"] }, ["open", "trading"], (r, o, d) => assert.deepEqual([r.ok, r.in_front, goes(d)], [true, false, []]))
  await with_({ open: ["no"] }, ["open", "trading"], (r, o, d) => assert.deepEqual([r.in_front, o.does(), goes(d).length], [true, ["open"], 1]))
  await with_({}, ["open", "trading"], (r, o, d) => assert.deepEqual([r.in_front, o.does(), goes(d).length], [true, ["open", "cancel"], 1]))
  await with_({ open: ["coming"] }, ["open", "trading"], (r, o, d) => assert.deepEqual([r.in_front, o.does(), goes(d).length], [true, ["open", "ready"], 1]))
  await with_({ open: ["coming"] }, ["open", "none"], (r, o, d) => assert.deepEqual([r.code, o.does(), /no-such-app is not installed/.test(o.heard[1].error), goes(d)], [1, ["open", "cancel"], true, []]))
  for (const [flag, front] of [["--instant", true], ["--no-focus", false]]) await with_({ open: ["coming"] }, ["open", "trading", flag], (r, o, d) => assert.deepEqual([r.in_front, o.does(), goes(d).length], [front, [], front ? 1 : 0]))
})
test("open: --ws, --no-focus, --dry-run", () => {
  const d = desk({ windows: [{ id: "0xa1", ws: 1, cls: "foot", title: "busy" }] }); d.put("trading", TRIO)
  const dry = d.json(["open", "trading", "--dry-run"]); assert.deepEqual([dry.dry_run, dry.workspace, dry.windows[0].run], [true, 2, ["brave", "--app=https://example.com/charts"]]); assert.deepEqual(d.now().log, []); assert.deepEqual(d.names(), {}); assert.match(d.ok(["open", "trading", "--dry-run"]), /Would open Trading on workspace 2:[\s\S]*example.com\/charts/)
  assert.match(d.run(["open", "trading", "--ws", "1"]).err, /has windows/); assert.match(d.run(["open", "trading", "--wait", "soon"]).err, /seconds/)
  const o = d.json(["open", "trading", "--ws", "5", "--no-focus"]); assert.deepEqual([o.workspace, o.arranged], [5, true]); assert.equal(d.now().monitors[0].active, 1, "you stay"); assert.deepEqual(d.names(), { 5: "Trading" })
})
test("open: one that is empty but has the name, or is empty and in front, is used", () => {
  const d = desk({ windows: [{ id: "0xa1", ws: 1, cls: "foot", title: "busy" }], monitors: [{ name: "eDP-1", active: 4, focused: true }] }, { 4: "Trading" }); d.put("trading", TRIO)
  assert.equal(d.json(["open", "trading"]).workspace, 4); d.set(q => { q.monitors[0].active = 7 }); d.put("one", { name: "One", layout: T("~") }); assert.equal(d.json(["open", "one"]).workspace, 7)
})
test("open: a missing app, one that never comes, a folder that is gone", () => {
  const d = desk({ broken: ["slowpoke"], floats: ["omacalc"] })
  d.put("odd", { layout: { split: "h", a: { split: "v", a: { exec: ["no-such-app"] }, b: { exec: ["slowpoke"] } }, b: { split: "v", ratio: 0.25, a: T("~/gone"), b: { exec: "omacalc --deg" } } } })
  const t = Date.now(), r = d.run(["open", "odd", "--wait", "0.6"]); assert.equal(r.code, 0, r.err); assert.ok(Date.now() - t < 6000); assert.match(r.out, /2 of 4 windows/); assert.match(r.out, /no-such-app is not installed/); assert.match(r.out, /slowpoke: It did not open within 0\.6 seconds/); assert.match(r.out, /gone is not there any more/)
  const [a, b] = rects(d.on(1)); assert.ok(a[2] === 1590 && b[2] === 1590 && Math.abs(a[3] - 230) < 4 && !d.on(1)[1].floating, "those there share the space as they would, and are tiled: " + [a, b])
  d.put("none", { layout: { exec: ["no-such-app"] } }); const n = d.run(["open", "none", "--json"]); assert.equal(n.code, 1); assert.equal(JSON.parse(n.out).ok, false)
})
test("open: without the plugin the windows come all the same", () => {
  const d = desk({ dwindle: false }); d.put("trading", TRIO); const r = d.run(["open", "trading"]); assert.equal(r.code, 0, r.err); assert.match(r.out, /where Hyprland put them/); assert.equal(d.on(1).length, 3)
})
test("open: twice at once is once", async () => {
  const d = desk(); d.put("trading", TRIO)
  const run = () => new Promise(r => { let o = ""; const p = spawn(cli, ["open", "trading", "--json"], { env: d.env }); p.stdout.on("data", x => o += x); p.on("exit", () => r(JSON.parse(o).action)) })
  assert.deepEqual((await Promise.all([run(), run()])).sort(), ["focused", "opened"]); assert.equal(d.now().windows.length, 3); d.run(["state"])
})
test("a file with a mistake in it: says where", () => {
  const d = desk(), w = T("~")
  for (const [data, why] of [["{", /not JSON/], [[], /object/], [{ name: "X" }, /no windows/], [{ layout: { split: "x", a: w, b: w } }, /layout\.split/], [{ layout: { split: "h", ratio: 60, a: w, b: w } }, /layout\.ratio/], [{ layout: { split: "h", a: w } }, /layout\.b/], [{ layout: { split: "h", a: w, b: { split: "v", a: w, b: { kind: "tab" } } } }, /layout\.b\.b\.kind/], [{ layout: { exec: 5 } }, /layout\.exec/], [{ layout: { kind: "webapp", url: "--flag" } }, /layout\.url/], [{ floating: [{ ...w, x: "left" }] }, /floating\[0\]\.x/], [{ name: 5, layout: w }, /name is text/]]) {
    d.put("bad", data); const r = d.run(["open", "bad"]); assert.equal(r.code !== 0, true); assert.match(r.err, why); assert.ok(!/Traceback/.test(r.err))
  }
  assert.deepEqual(d.now().log, []); assert.ok(d.json(["saved"]).saved[0].error); d.ok(["tidy", "context", "--json"])
})
test("saved: list, show, rm", () => {
  const d = desk({}, {}); assert.match(d.ok(["saved"]), /No saved workspaces yet/); assert.deepEqual(d.json(["saved"]).saved, []); assert.match(d.run(["open", "x"]).err, /liftoff save/); assert.match(d.run(["open"]).err, /liftoff saved/)
  d.put("trading", TRIO); d.put("trade-notes", { name: "Trade notes", layout: T("~/api") })
  assert.deepEqual(d.json(["saved"]).saved.map(s => [s.name, s.slug, s.windows, s.open]), [["Trade notes", "trade-notes", 1, null], ["Trading", "trading", 3, null]]); assert.deepEqual(d.json(["ls-saved"]).saved[1].apps, ["example.com/charts", "foot ~/api (nvim 'a b.md')", "foot ~/web app"])
  d.ok(["launch", "trading"]); assert.equal(d.json(["saved"]).saved[1].open, 1); assert.match(d.ok(["saved"]), /Trading  open on 1/); assert.deepEqual(d.json(["tidy", "context"]).saved_workspaces.map(s => [s.slug, s.open]), [["trade-notes", null], ["trading", 1]])
  assert.match(d.ok(["saved", "show", "trading"]), /trading\.json[\s\S]*example\.com/); assert.equal(d.ok(["saved", "trading"]), d.ok(["saved", "show", "trading"])); assert.equal(d.json(["saved", "show", "trading"]).saved.name, "Trading")
  assert.match(d.run(["saved", "rm", "trad"]).err, /more than one/); assert.match(d.run(["saved", "rm"]).err, /Which one/); assert.match(d.run(["open", "tradnig"]).err, /Did you mean trading\?/)
  assert.match(d.ok(["saved", "rm", "Trading"]), /Forgot Trading/); d.ok(["rm-saved", "trade notes"]); assert.deepEqual(readdirSync(d.saved), []); assert.equal(d.on(1).length, 3)
  assert.equal(spawnSync(cli, ["saved"], { env: { ...d.env, FAKE_DESK: "/nowhere" }, encoding: "utf8" }).status, 0, "without Hyprland too")
})

test("saved --json: what each looks like, and nothing of how it is started", () => {
  const key = "ghp_" + "a1B2".repeat(9), d = desk()
  d.put("trading", { name: "Trading", layout: { split: "h", ratio: 0.6, a: T("~/api", { class: "foot", title: "nvim notes.md", cmd: ["nvim", "notes.md", "--token", key], tabs: [T("~/web", { cmd: ["lazygit"] })] }),
    b: { split: "v", b: { url: `https://me:pw@www.example.com/a?token=${key}&b=1`, class: "brave-example", title: "Charts" }, a: { exec: ["omacalc", "--api-key=" + key], title: "password: hunter2" } } },
    floating: [{ kind: "browser", app: "brave", x: 0.7, y: 0.6, w: 0.2, h: 0.3, args: ["--user-data-dir=/p"] }, { url: "https://example.org/x?key=" + key, cwd: d.at("api") }] })
  const s = d.json(["saved"]).saved[0], { layout, floating } = s
  assert.deepEqual(layout, { split: "h", ratio: 0.6, a: { class: "foot", title: "nvim notes.md", hint: "~/api", tabs: [{ class: "foot", title: "lazygit", hint: "~/web" }] },
    b: { split: "v", ratio: 0.5, a: { class: "omacalc", title: "omacalc", hint: "" }, b: { class: "brave-example", title: "Charts", hint: "example.com" } } })
  assert.deepEqual(floating, [{ class: "brave", title: "brave", hint: "", x: 0.7, y: 0.6, w: 0.2, h: 0.3 }, { class: "web-browser", title: "example.org", hint: "" }])
  const told = JSON.stringify([layout, floating]); for (const no of [key, "hunter2", "me:pw", "--token", "user-data-dir", "exec", "cmd"]) assert.ok(!told.includes(no), no)
  // Whatever a file by hand leaves out, there is still something to say.
  d.put("odd", { layout: { split: "h", a: { cwd: "~" }, b: { class: "Thing", kind: "app" } } }); d.put("torn", { layout: { exec: "sh 'x" } })
  const all = d.json(["saved"]).saved, odd = all.find(q => q.slug === "odd"); assert.deepEqual([odd.layout.a.class, odd.layout.a.hint, odd.layout.b.title], ["utilities-terminal", "~", "Thing"])
  assert.match(all.find(q => q.slug === "torn").error, /exec has a quote that is not closed/); assert.equal(all.length, 3)
  assert.equal(d.json(["tidy", "context"]).saved_workspaces[0].layout, undefined, "an agent has no use for it")
})
