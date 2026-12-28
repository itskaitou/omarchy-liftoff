import { mkdtempSync, mkdirSync, copyFileSync, chmodSync, readFileSync, writeFileSync, existsSync, readdirSync, rmSync } from "node:fs"
import { spawnSync, spawn } from "node:child_process"
import { fileURLToPath } from "node:url"
import { tmpdir } from "node:os"
import { createServer } from "node:net"
import { join, delimiter, dirname } from "node:path"
import test, { after } from "node:test"
import assert from "node:assert/strict"

const here = p => fileURLToPath(new URL(p, import.meta.url)), cli = here("../bin/liftoff"), made = []
after(() => made.forEach(d => rmSync(d, { recursive: true, force: true })))
const A = "0xaaaa01", B = "0xaaaa02", C = "0xaaaa03", D = "0xaaaa04", E = "0xaaaa05"

// Whoever runs these may have oma-use. The command is to have it only when a test says so.
const plain = [dirname(process.execPath), ...process.env.PATH.split(delimiter)].filter(p => !existsSync(join(p, "oma-use")))
// One monitor in use with 1, 2, 5 and 7, another with 11.
function desk(names = {}, change = {}) {
  const dir = mkdtempSync(join(tmpdir(), "liftoff-cli-")), at = (...p) => join(dir, ...p)
  made.push(dir)
  for (const d of ["bin", "state/omarchy", "config/omarchy", "run"]) mkdirSync(at(d), { recursive: true })
  copyFileSync(here("fake-hyprctl"), at("bin/hyprctl")); chmodSync(at("bin/hyprctl"), 0o755)
  writeFileSync(at("desk.json"), JSON.stringify({
    log: [], homes: { 1: "eDP-1", 2: "eDP-1", 5: "eDP-1", 7: "eDP-1", 11: "HDMI-1" },
    monitors: [{ name: "eDP-1", active: 1, focused: true }, { name: "HDMI-1", active: 11 }],
    windows: [{ id: A, ws: 1, cls: "foot", title: "shell one" }, { id: B, ws: 2, cls: "foot", title: "shell two" }, { id: C, ws: 5, cls: "chromium", title: "Charts" }, { id: D, ws: 5, cls: "spotify", title: "Song" }, { id: E, ws: 7, cls: "slack", title: "Talk" }, { id: "0xaaaa06", ws: 11, cls: "mpv", title: "Film" }],
    ...change
  }))
  const file = at("state/omarchy/liftoff-workspaces.json")
  if (Object.keys(names).length) writeFileSync(file, JSON.stringify({ version: 1, session: "one", names, recent: ["Deep Work"] }))
  const env = { ...process.env, PATH: [at("bin"), ...plain].join(delimiter), FAKE_DESK: at("desk.json"), HOME: dir, XDG_STATE_HOME: at("state"), XDG_CONFIG_HOME: at("config"), XDG_RUNTIME_DIR: at("run"), HYPRLAND_INSTANCE_SIGNATURE: "one" }
  const run = (args, input = "", more = {}) => { const r = spawnSync(cli, args, { env: { ...env, ...more }, input, encoding: "utf8" }); return { code: r.status, out: r.stdout, err: r.stderr } }
  const ok = (args, input) => { const r = run(args, input); assert.equal(r.code, 0, args.join(" ") + ": " + r.err); return r.out }
  return {
    at, env, run, ok, json: (args, input) => JSON.parse(ok([...args, "--json"], input)),
    names: () => existsSync(file) ? JSON.parse(readFileSync(file, "utf8")).names : {},
    file, set: f => { const d = JSON.parse(readFileSync(at("desk.json"), "utf8")); f(d); writeFileSync(at("desk.json"), JSON.stringify(d)) },
    where: () => Object.fromEntries(JSON.parse(readFileSync(at("desk.json"), "utf8")).windows.map(w => [w.id, w.ws])),
    now: () => JSON.parse(readFileSync(at("desk.json"), "utf8"))
  }
}

test("help: one screen, and all about each command", () => {
  const d = desk(), h = d.ok(["help"])
  for (const a of [[], ["--help"], ["-h"]]) assert.equal(d.ok(a), h)
  for (const part of ["Observe", "Name", "Arrange", "Tidy & Undo"]) assert.match(h, new RegExp("^" + part + "$", "m"))
  assert.ok(h.split("\n").length <= 44 && h.split("\n").every(l => l.length <= 84), "fits a screen")
  for (const c of ["state", "name", "move", "swap", "focus", "compact", "apply", "undo", "tidy", "toggle", "save", "open", "saved"]) {
    assert.match(h, new RegExp("liftoff " + c)); assert.match(d.ok(["help", c]), new RegExp("^liftoff " + c)); assert.equal(d.ok([c, "--help"]), d.ok(["help", c]))
  }
  assert.match(d.ok(["help", "apply"]), /"swaps"[\s\S]*"beside"/)
  assert.deepEqual(Object.keys(d.json(["help", "apply"]).plan_schema.properties), ["swaps", "moves", "layouts", "names"])
  assert.match(d.ok(["help", "apply"]), /0xA:2 \| 0xB\/0xC[\s\S]*github\.com\/itskaitou\/oma-use|github\.com\/itskaitou\/oma-use[\s\S]*0xA:2 \| 0xB\/0xC/)
})
test("other words for it, and the nearest one when there is none", () => {
  const d = desk({ 1: "Trading" })
  assert.equal(d.ok(["ls"]), d.ok(["state"])); assert.equal(d.ok(["help", "rename"]), d.ok(["help", "name"]))
  d.ok(["rename", "2", "Comms"]); assert.deepEqual(d.names(), { 1: "Trading", 2: "Comms" })
  d.ok(["unname", "1"]); d.ok(["rm-name", "2"]); assert.deepEqual(d.names(), {})
  const r = d.run(["sawp", "1", "2"]); assert.equal(r.code, 2); assert.match(r.err, /Did you mean `liftoff swap`\?\nRun: liftoff help/)
  assert.match(d.run(["zzzzzz"]).err, /There is no `liftoff zzzzzz`\.\nRun: liftoff help/)
  assert.match(d.run(["apply", "--dryrun"]).err, /Did you mean --dry-run\?/)
  assert.match(d.run(["swap", "1"]).err, /^liftoff swap <ws> <ws>/)
  assert.equal(JSON.parse(d.run(["sawp", "--json"]).out).ok, false)
})
test("state", () => {
  const s = desk({ 1: "Trading", 9: "Gone" }).json(["state"])
  assert.deepEqual(s.workspaces.map(w => [w.id, w.monitor, w.slot, w.name, w.active, w.windows]), [[1, "eDP-1", 1, "Trading", true, 1], [2, "eDP-1", 2, null, false, 1], [5, "eDP-1", 5, null, false, 2], [7, "eDP-1", 7, null, false, 1], [11, "HDMI-1", 1, null, true, 1]])
  assert.deepEqual(Object.keys(s.windows[0]), ["address", "class", "title", "workspace", "monitor", "x", "y", "width", "height", "floating", "fullscreen", "focused", "pid", "cwd", "group"])
  assert.equal(s.windows.length, 6); assert.equal(s.tiles_beside, false)
})
test("state: a terminal is where its shell is", async () => {
  const d = desk(), dir = d.at("project"); mkdirSync(dir)
  const p = spawn("env", ["python3", "-c", "import subprocess,sys;subprocess.run(['bash','-c','cd \"$1\"; echo up; read x; true','bash',sys.argv[1]])", dir], { stdio: ["pipe", "pipe", "ignore"] })
  await new Promise(r => p.stdout.once("data", r))
  d.set(q => { q.windows[0].pid = p.pid; q.windows[1].pid = q.windows[2].pid = process.pid })
  const w = d.json(["state"]).windows
  p.stdin.end("\n")
  assert.equal(w.find(x => x.address === A).cwd, dir)
})
test("name: set, print, clear, by name, the one in front", () => {
  const d = desk()
  d.ok(["name", "1", "  Client \n work "]); assert.deepEqual(d.names(), { 1: "Client work" }); assert.equal(d.ok(["name", "1"]), "Client work\n")
  d.ok(["name", "client", "Trading", "Desk"]); assert.deepEqual(d.names(), { 1: "Trading Desk" })
  d.ok(["name", "--current", "Trading"]); d.ok(["name", "--batch", "2=Comms", "5=Two words"]); assert.deepEqual(d.names(), { 1: "Trading", 2: "Comms", 5: "Two words" })
  d.ok(["name", "--stdin"], '{"2": null, "5": "Music"}'); assert.deepEqual(d.names(), { 1: "Trading", 5: "Music" })
  d.ok(["name", "5", "--clear"]); d.ok(["name", "--batch", "1="]); assert.deepEqual(d.names(), {})
  d.ok(["name", "2", "Seen", "--dry-run"]); assert.deepEqual(d.names(), {})
  assert.deepEqual(readdirSync(d.at("state/omarchy")), ["liftoff-workspaces.json"], "nothing half written is left")
  assert.deepEqual(d.now().log, [], "Hyprland is not told")
})
test("name: what it says no to, and then nothing changes", () => {
  const d = desk({ 1: "Trading" })
  for (const [args, why] of [[["name", "9", "X"], /9 is empty/], [["name", "--batch", "2=Ok", "9=X"], /9 is empty/], [["name", "1", "x".repeat(41)], /41 characters/], [["name", "nope", "X"], /1 Trading/], [["name"], /Which one/], [["name", "0", "X"], /no workspace 0/], [["name", "--batch", "Trading"], /--batch takes/], [["name", "1", "X", "--clear"], /not both/]]) {
    const r = d.run(args); assert.notEqual(r.code, 0); assert.match(r.err, why)
  }
  assert.notEqual(d.run(["name", "--stdin"], "[1]").code, 0); assert.notEqual(d.run(["name", "--stdin"], '{"1": 5}').code, 0)
  assert.deepEqual(d.names(), { 1: "Trading" })
})
test("names of another session are gone, what was typed lately is not", () => {
  const d = desk({ 1: "Trading" })
  assert.equal(d.run(["name", "1"], "", { HYPRLAND_INSTANCE_SIGNATURE: "two" }).out, "\n")
  assert.deepEqual(d.json(["tidy", "context"]).recent_names, ["Deep Work"])
  assert.equal(d.run(["name", "1"], "", { HYPRLAND_INSTANCE_SIGNATURE: "" }).out, "Trading\n", "without the variable: the one that runs")
  d.set(q => q.instances = []); assert.match(d.run(["state"], "", { HYPRLAND_INSTANCE_SIGNATURE: "" }).err, /not running/)
})
test("move: by address, title, app or workspace name; an emptied workspace loses its name", () => {
  const d = desk({ 2: "Comms", 5: "Music" })
  d.ok(["move", B, "5"]); assert.equal(d.where()[B], 5); assert.deepEqual(d.names(), { 5: "Music" })
  d.ok(["move", "slack", "music"]); assert.equal(d.where()[E], 5)
  assert.match(d.run(["move", "foot", "1"]).err, /fits 2 windows[\s\S]*0xaaaa01[\s\S]*0xaaaa02/)
  assert.match(d.run(["move", "0xdeadbeef", "1"]).err, /No window/); assert.match(d.run(["move", "facade", "1"]).err, /No window/)
  d.set(q => q.windows[2].title = "Facade plans"); d.ok(["move", "facade", "1"]); assert.equal(d.where()[C], 1, "a word that could be an address")
  assert.match(d.run(["move", A, "5", "--side", "left"]).err, /--beside/); assert.match(d.run(["move", A, "5", "--beside", "0xaaaa06"]).err, /is on workspace 11/)
  assert.ok(d.now().log.every(l => l.includes("follow = false") && l.includes("no_warps = true")), "the pointer and you stay")
})
test("move: beside a tile", () => {
  const d = desk(), r = d.json(["move", A, "5", "--beside", C, "--side", "left"])
  assert.match(d.now().log[0], /p\.place, "aaaa01", "aaaa03", "l"/); assert.deepEqual([r.moves[0].beside, r.moves[0].side], [C, "left"])
  assert.equal(typeof r.moves[0].placed, "boolean")
})
test("move: a new workspace comes to be on the monitor it belongs to", () => {
  const d = desk(); d.ok(["move", D, "13"]); assert.equal(d.now().homes[13], "HDMI-1"); d.ok(["move", D, "3"]); assert.equal(d.now().homes[3], "eDP-1")
})
test("swap: names go along, also to a free number", () => {
  const d = desk({ 2: "Trading", 5: "Comms" })
  d.ok(["swap", "2", "5"]); assert.deepEqual(d.names(), { 2: "Comms", 5: "Trading" }); assert.deepEqual([d.where()[B], d.where()[C], d.where()[D]], [5, 2, 2])
  d.ok(["swap", "trading", "8"]); assert.deepEqual(d.names(), { 2: "Comms", 8: "Trading" }); assert.equal(d.where()[B], 8)
  d.ok(["swap", "9", "8"]); assert.deepEqual(d.names(), { 2: "Comms", 9: "Trading" }, "the free one first")
  d.ok(["undo"]); assert.deepEqual(d.names(), { 2: "Comms", 8: "Trading" }); assert.equal(d.where()[B], 8)
  assert.match(d.run(["swap", "2", "11"]).err, /different monitors/); assert.match(d.run(["swap", "2", "12"]).err, /different monitors/)
  assert.match(d.ok(["swap", "3", "4"]), /Nothing to change/)
})
test("compact: no gaps, in order, names and all; undo brings it back", () => {
  const d = desk({ 1: "One", 5: "Five", 7: "Seven" }), was = d.where()
  assert.match(d.ok(["compact", "--dry-run"]), /workspace 5 Five becomes 3\n.*7 Seven becomes 4/); assert.deepEqual(d.where(), was); assert.ok(!existsSync(d.at("state/omarchy/liftoff-undo.json")))
  d.ok(["compact"]); assert.deepEqual(d.names(), { 1: "One", 3: "Five", 4: "Seven" }); assert.deepEqual(d.where(), { ...was, [C]: 3, [D]: 3, [E]: 4 })
  assert.match(d.ok(["compact"]), /Nothing to change/)
  d.ok(["undo"]); assert.deepEqual(d.where(), was); assert.deepEqual(d.names(), { 1: "One", 5: "Five", 7: "Seven" })
  d.set(q => q.monitors[0].active = 3); d.ok(["name", "3", "Bare"]); d.ok(["compact", "--monitor", "eDP-1"])
  assert.deepEqual(d.where(), { ...was, [C]: 3, [D]: 3, [E]: 4 }); assert.equal(d.now().monitors[0].active, 5, "you stay on the empty one"); assert.deepEqual(d.names(), { 1: "One", 3: "Five", 4: "Seven", 5: "Bare" })
  assert.match(d.run(["compact", "--monitor", "DP-9"]).err, /eDP-1, HDMI-1/)
})
const plan = { swaps: [[5, 3]], moves: [{ window: B, workspace: 1 }, { window: E, workspace: 3, beside: C, side: "top" }], names: { 1: "Code", 3: "Media" } }
test("apply: a dry run changes nothing, and says what the real one does", () => {
  const d = desk({ 2: "Old", 5: "Five" }), before = [d.where(), d.names()]
  const dry = d.json(["apply", "--dry-run"], JSON.stringify(plan))
  assert.deepEqual([d.where(), d.names()], before); assert.deepEqual(d.now().log, []); assert.ok(!existsSync(d.at("state/omarchy/liftoff-undo.json")))
  assert.deepEqual(dry.names, [{ workspace: 1, from: null, to: "Code" }, { workspace: 2, from: "Old", to: null }, { workspace: 3, from: "Five", to: "Media" }])
  writeFileSync(d.at("plan.json"), JSON.stringify(plan)); const real = d.json(["apply", d.at("plan.json")])
  assert.deepEqual([real.swaps, real.names, real.moves.map(m => [m.window, m.from, m.to])], [dry.swaps, dry.names, dry.moves.map(m => [m.window, m.from, m.to])])
  assert.equal(d.now().log.length, 1, "in one go"); assert.deepEqual(d.where(), { [A]: 1, [B]: 1, [C]: 3, [D]: 3, [E]: 3, "0xaaaa06": 11 }); assert.deepEqual(d.names(), { 1: "Code", 3: "Media" })
  assert.match(d.ok(["undo", "--dry-run"]), /Would change/)
  d.ok(["undo"]); assert.deepEqual([d.where(), d.names()], before); assert.match(d.run(["undo"]).err, /Nothing to undo/)
})
// With oma-use there. asked: what it was, in turn, and how the desktop was then.
function laid(...a) {
  const d = desk(...a), file = d.at("desk.json.oma")
  copyFileSync(here("fake-oma-use"), d.at("bin/oma-use")); chmodSync(d.at("bin/oma-use"), 0o755)
  return Object.assign(d, { asked: () => existsSync(file) ? readFileSync(file, "utf8").trim().split("\n").map(l => JSON.parse(l)).map(q => ({ ...q, ws: q.args[q.args.indexOf("--workspace") + 1], spec: q.args.at(-1), clean: q.args.includes("--no-restore") && !q.args.includes("--append-rest") })) : [], forget: () => rmSync(file, { force: true }) })
}
const nothing = d => { assert.equal(d.now().log.length, 0); assert.ok(!existsSync(d.at("state/omarchy/liftoff-undo.json"))) }
test("oma-use: an agent is told whether it is there", () => {
  const d = laid(), c = d.json(["tidy", "context"]); assert.equal(c.oma_use, true); assert.match(c.layouts_hint, /"0xA:2 \| 0xB\/0xC"/); assert.match(d.ok(["tidy", "context"]), /oma-use is installed/)
  rmSync(d.at("bin/oma-use")); assert.equal(d.json(["tidy", "context"]).oma_use, false)
  mkdirSync(d.at(".local/bin"), { recursive: true }); copyFileSync(here("fake-oma-use"), d.at(".local/bin/oma-use")); chmodSync(d.at(".local/bin/oma-use"), 0o644); assert.equal(d.json(["tidy", "context"]).oma_use, false, "not one that cannot be run")
  chmodSync(d.at(".local/bin/oma-use"), 0o755); assert.equal(d.json(["tidy", "context"]).oma_use, true, "where its installer puts it")
})
test("layouts: after the moves, all in one go, and names last", () => {
  const d = laid({ 5: "Media" }), p = JSON.stringify({ swaps: [[5, 3]], moves: [{ window: B, workspace: 3 }], layouts: { 3: `${B}:2 | ${C}/spotify` }, names: { 3: "Desk" } }), was = d.where()
  const dry = d.json(["apply", "--dry-run"], p); nothing(d); assert.deepEqual(d.where(), was); assert.equal(dry.dry_run, true)
  assert.deepEqual(d.asked().map(q => [q.ws, q.spec, q.clean]), [["9000", `${B}:2 | ${C}/${D}`, true]], "read, by address, for a workspace there is not, and that is all"); d.forget()
  const r = d.json(["apply"], p), q = d.asked(); assert.equal(q.length, 1); assert.deepEqual(q[0].where, was, "all is worked out before anything moves"); assert.doesNotMatch(d.now().log.join(), /9000/)
  assert.deepEqual(r.layouts, [{ workspace: 3, layout: `${B}:2 | ${C}/${D}`, windows: [B, C, D], arranged: true }]); assert.equal(r.changed, true); assert.deepEqual(d.names(), { 3: "Desk" })
  const [first, then, ...more] = d.now().log; assert.equal(more.length, 0); assert.ok(first.includes("change_id") && then.includes("special:oma-arrange") && then.includes("no_warps = true"), "one step more, and the pointer stays")
  assert.match(d.ok(["undo"]), /How the tiles were split before is not kept/); assert.deepEqual(d.where(), was); assert.deepEqual(d.names(), { 5: "Media" })
})
test("layouts: nothing else in the plan", () => {
  const d = laid(), p = JSON.stringify({ layouts: { 5: `${D} | ${C}` } }), r = d.json(["apply"], p)
  assert.deepEqual([r.changed, r.swaps, r.moves, r.names, r.layouts[0].arranged], [true, [], [], [], true]); assert.equal(d.now().log.length, 1)
  assert.match(d.ok(["undo"]), /Nothing to change[\s\S]*stays as it is/); assert.doesNotMatch(d.ok(["apply"], p), /undo/, "no more is promised")
  assert.equal(d.json(["move", B, "1"]).layouts.length, 0)
})
test("layouts: rest, and those that are elsewhere come along", () => {
  const d = laid({ 7: "Talk" }), spec = p => { d.forget(); d.ok(["apply", "--dry-run"], JSON.stringify(p)); return d.asked()[0].spec }
  d.set(q => q.windows.push({ id: "0xaaaa07", ws: 5, cls: "calc", title: "Calc", floating: true }))
  assert.equal(spec({ layouts: { 5: `${C} | rest:2` } }), `${C} | (${D}):2`, "a floating one is no tile"); assert.equal(spec({ moves: [{ window: B, workspace: 5 }], layouts: { 5: `${C} / *` } }), `${C} / (${B}/${D})`)
  assert.equal(spec({ layouts: { 5: `${C} | ${D} | rest` } }), `${C} | ${D} | rest`, "of which there are none")
  const r = d.json(["apply"], JSON.stringify({ layouts: { 5: `${C} | ${D}/slack` } })); assert.deepEqual(r.moves.map(m => [m.window, m.from, m.to]), [[E, 7, 5]]); assert.deepEqual(d.names(), {}); d.ok(["undo"]); assert.equal(d.where()[E], 7)
})
test("layouts: one that is wrong, and nothing has happened", () => {
  const d = laid(), move = { window: B, workspace: 5 }
  for (const [layouts, why] of [[[1], /layouts should be an object/], [{ zero: C }, /not a workspace number/], [{ 0: C }, /not a workspace number/], [{ 9500: C }, /workspace number/], [{ 5: "" }, /should be a layout/], [{ 5: 3 }, /should be a layout/], [{ 5: `${C} | ${D}` }, /leaves out tiles[\s\S]*0xaaaa02/],
    [{ 5: `${C} | ${D} | ${B} |` }, /layout of workspace 5: Unexpected end/], [{ 5: "0xdeadbeef | rest" }, /No window/], [{ 5: `${C} | ${C} | rest` }, /twice/], [{ 5: `${A} | rest`, 1: `${A}` }, /two workspaces/], [{ 9: "rest" }, /9 is empty/]]) {
    const r = d.run(["apply"], JSON.stringify({ moves: [move], layouts })); assert.notEqual(r.code, 0, JSON.stringify(layouts)); assert.match(r.err, why); nothing(d)
  }
  d.set(q => q.tiling = { 5: "scrolling" }); assert.match(d.run(["apply"], JSON.stringify({ layouts: { 5: "rest" } })).err, /tiled as scrolling/); nothing(d)
  assert.match(d.run(["apply"], JSON.stringify({ layouts: { 7: "rest" } }), { FAKE_OMA: "old" }).err, /a newer one may/); nothing(d)
  rmSync(d.at("bin/oma-use")); const r = d.run(["apply"], JSON.stringify({ moves: [move], layouts: { 5: "rest" } })); assert.equal(r.code, 1); assert.match(r.err, /github\.com\/itskaitou\/oma-use[\s\S]*beside/); nothing(d); assert.equal(d.where()[B], 2)
  d.ok(["apply"], JSON.stringify({ moves: [move], layouts: {} })); assert.equal(d.where()[B], 5, "none is fine without it")
})
test("layouts: when it does not work out after all, the rest is done and it says so", () => {
  const p = JSON.stringify({ moves: [{ window: B, workspace: 5 }], layouts: { 5: "rest" }, names: { 5: "All" } })
  let d = laid({}, { held: 2 }); assert.equal(d.json(["apply"], p).layouts[0].arranged, true, "the keyboard was free again in time")
  d = laid({}, { held: 999 }); let l = d.json(["apply"], p).layouts[0]; assert.equal(l.arranged, false); assert.match(l.error, /has the keyboard/); assert.equal(d.where()[B], 5); assert.deepEqual(d.names(), { 5: "All" })
})
test("layouts: a window that closes meanwhile makes room for the others", async () => {
  const p = JSON.stringify({ moves: [{ window: B, workspace: 5 }], layouts: { 5: `${B}:2 | ${C}/${D}` } })
  let d = laid({}, { dying: C }), l = d.json(["apply"], p).layouts[0]; assert.equal(l.arranged, true, l.error); assert.deepEqual(d.asked().map(q => q.spec), [`${B}:2 | ${C}/${D}`, `${B}:2 | rest/${D}`]); assert.ok(!d.now().log.at(-1).includes(C)); assert.equal(d.where()[D], 5)
  d = laid(); await seenBy(d, SHOW, async o => { const r = await o.run(["apply"], p); assert.ok(r.ok, r.error); assert.deepEqual([r.ok, r.layouts[0].arranged, r.shown], [true, true, true]) }, { up: () => d.set(q => q.windows = q.windows.filter(w => w.id !== B)) }); assert.equal(d.asked().at(-1).spec, `rest:2 | ${C}/${D}`)
  d = laid(); await seenBy(d, SHOW, async o => { const r = await o.run(["apply"], JSON.stringify({ layouts: { 7: E } })); assert.ok(r.ok, r.error); l = r.layouts[0]; assert.deepEqual([l.arranged, l.error], [false, "its windows have closed"]) }, { up: () => d.set(q => q.windows = q.windows.filter(w => w.id !== E)) })
})
test("layouts: of a group only the tab in front is a tile, also since Hyprland no longer calls the others hidden", () => {
  const d = laid(), spec = l => { d.forget(); d.ok(["apply", "--dry-run"], JSON.stringify({ layouts: { 5: l } })); return d.asked()[0].spec }
  d.set(q => { q.windows.push({ id: "0xaaaa07", ws: 5, cls: "calc", title: "Calc" }); q.windows[2].grouped = q.windows[3].grouped = [C, D] })
  assert.equal(spec("rest"), `(${C}/0xaaaa07)`, "the last one used"); assert.equal(spec(`calc:2 | rest`), `0xaaaa07:2 | (${C})`); assert.equal(spec(`${D} | calc`), `${C} | 0xaaaa07`, "it stays the one in front")
  d.set(q => q.windows[3].visible = true); assert.ok(spec("rest").includes(D) && !spec("rest").includes(C), "the one that is to be seen")
  assert.match(d.run(["apply"], JSON.stringify({ layouts: { 5: `${C} | ${D} | calc` } })).err, /twice/)
})
test("layouts: what fills the screen does so again", () => { const d = laid(); d.set(q => q.windows[3].full = 2); d.ok(["apply"], JSON.stringify({ layouts: { 5: `${C} | ${D}` } })); assert.match(d.now().log.at(-1), /full\[a\] = .*fullscreen_state\(\{ internal = f\[1\]/) })
test("undo: what a layout made a tile floats again, where it did", () => {
  const d = laid(); d.set(q => Object.assign(q.windows[3], { floating: true, at: [300, 200], size: [620, 380], pinned: true })); d.ok(["apply"], JSON.stringify({ layouts: { 5: `${C} | ${D}` } })); d.set(q => { q.windows[3].floating = false; q.windows[3].at = [0, 0] })
  assert.match(d.ok(["undo", "-n"]), /Song" floats again/); d.ok(["undo"]); const w = d.now().windows[3]; assert.deepEqual([w.floating, w.at, w.size], [true, [300, 200], [620, 380]]); assert.match(d.now().log.at(-1), /window\.pin/)
  d.ok(["apply"], JSON.stringify({ layouts: { 5: `${C} | ${D}` } })); assert.equal(d.json(["undo"]).changed, false, "it floats already")
})
// B on the scratchpad, and something on the Quake console, which is nobody's business.
const PAD = "0xaaaa08", tucked = (names = {}, up) => { const d = laid(names); d.set(q => { q.windows.push({ id: PAD, special: true, cls: "music", title: "Pad" }, { id: "0xaaaa09", special: "qconsole", cls: "foot", title: "Quake" }); if (up) q.monitors[0].special = "scratchpad" }); return d }
const pads = d => d.now().windows.filter(w => w.special === true).map(w => w.id)
test("scratchpad: in state apart from the workspaces, and the Quake console is not", () => {
  const d = tucked({ 2: "Two" }), s = d.json(["state"]), p = s.windows.at(-1)
  assert.equal(s.windows.length, 7); assert.deepEqual([p.address, p.workspace, p.monitor], [PAD, "scratchpad", "eDP-1"]); assert.ok(s.workspaces.every(w => w.id > 0)); assert.deepEqual(s.scratchpad, { windows: 1, monitor: "eDP-1", open: false })
  assert.match(d.ok(["state"]), /\nScratchpad\n +0xaaaa08/); assert.ok(!d.ok(["state"]).includes("Quake")); assert.match(d.run(["move", "Quake", "1"]).err, /No window/)
  assert.deepEqual(desk().json(["state"]).scratchpad, { windows: 0, monitor: null, open: false }); assert.equal(tucked({}, true).json(["state"]).scratchpad.open, true)
  assert.equal(d.json(["apply"], JSON.stringify({ moves: [{ window: B, workspace: 5 }], layouts: { 5: "rest" } })).layouts[0].arranged, true); d.ok(["undo"]); assert.deepEqual(d.json(["compact"]).swaps.map(x => [x.from, x.to]), [[5, 3], [7, 4]]); assert.deepEqual(pads(d), [PAD])
})
test("scratchpad: windows go there and from there, by move and by plan, and undo knows", () => {
  const d = tucked({ 2: "Two" })
  let r = d.json(["move", B, "scratchpad"]); assert.deepEqual([r.moves[0].from, r.moves[0].to], [2, "scratchpad"]); assert.deepEqual(pads(d), [B, PAD]); assert.deepEqual(d.names(), {}, "what was left empty has no name")
  assert.equal(d.json(["move", B, "Scratchpad"]).changed, false); assert.match(d.ok(["move", B, "9", "--dry-run"]), /scratchpad -> 9/)
  r = d.json(["move", PAD, "9"]); assert.deepEqual([r.moves[0].from, r.moves[0].to], ["scratchpad", 9]); assert.equal(d.where()[PAD], 9); assert.equal(d.now().homes[9], "eDP-1")
  d.ok(["move", PAD, "special:scratchpad"]); d.ok(["move", B, "2"]); d.ok(["name", "2", "Two"])
  r = d.json(["apply"], JSON.stringify({ swaps: [[1, 5]], moves: [{ window: PAD, workspace: 2 }, { window: C, workspace: "scratchpad" }, { window: E, workspace: "scratchpad" }], names: { 5: "Shell" } }))
  assert.deepEqual(r.moves.map(m => [m.from, m.to]), [["scratchpad", 2], [1, "scratchpad"], [7, "scratchpad"]]); assert.deepEqual(pads(d), [C, E]); assert.equal(d.where()[A], 5); assert.deepEqual(d.names(), { 2: "Two", 5: "Shell" })
  assert.equal(JSON.parse(readFileSync(d.at("state/omarchy/liftoff-undo.json"), "utf8")).windows[PAD], "scratchpad")
  r = d.json(["undo"]); assert.deepEqual(pads(d), [PAD]); assert.deepEqual([d.where()[A], d.where()[C], d.where()[E], d.where()[B]], [1, 5, 7, 2]); assert.deepEqual(d.names(), { 2: "Two" })
})
test("scratchpad: what it is not good for is said, and nothing changes", () => {
  const d = tucked({ 2: "Two" }), at = JSON.stringify(d.where())
  for (const a of [["swap", "1", "scratchpad"], ["name", "scratchpad", "X"], ["open", "x", "--ws", "scratchpad"]]) { const r = d.run(a); assert.notEqual(r.code, 0, a.join(" ")); if (a[0] !== "open") assert.match(r.err, /scratchpad is no workspace with a number/) }
  assert.match(d.run(["move", B, "scratchpad", "--beside", PAD]).err, /--beside is for workspaces/); assert.match(d.run(["move", B, "1", "--beside", PAD]).err, /is on the scratchpad, not 1/)
  for (const [p, why] of [[{ swaps: [[1, "scratchpad"]] }, /no number to swap/], [{ names: { scratchpad: "X" } }, /has no name/], [{ layouts: { scratchpad: "rest" } }, /has no layout/], [{ moves: [{ window: B, workspace: "scratchpad", beside: PAD }] }, /nothing is beside/], [{ moves: [{ window: B, workspace: "elsewhere" }] }, /should be a workspace number/]]) {
    const r = d.run(["apply"], JSON.stringify(p)); assert.equal(r.code, 2); assert.match(r.err, why)
  }
  assert.equal(JSON.stringify(d.where()), at); assert.deepEqual(d.names(), { 2: "Two" })
  const own = tucked({ 2: "Scratchpad" }); own.ok(["move", A, "scratchpad"]); assert.equal(own.where()[A], 2, "a workspace called that goes first"); own.ok(["move", A, "special:scratchpad"]); assert.deepEqual(pads(own), [A, PAD])
})
test("scratchpad: focus brings it up, and never puts it away", () => {
  const d = tucked(), up = () => d.now().monitors[0].special || ""
  let r = d.json(["focus", "scratchpad"]); assert.deepEqual([r.window, r.workspace, up()], [PAD, "scratchpad", "scratchpad"])
  d.ok(["focus", "scratchpad"]); d.ok(["focus", PAD]); d.ok(["focus", "scratchpad", "pad"]); assert.equal(up(), "scratchpad"); assert.ok(d.now().log.every(l => l.includes('"special:scratchpad") ~= true')), "asked for only if it is not up")
  assert.match(d.run(["focus", "scratchpad", "slack"]).err, /not on the scratchpad/)
  d.ok(["focus", "slack"]); assert.equal(up(), "", "it would hide what you go to"); d.ok(["focus", "Pad"]); assert.equal(up(), "scratchpad"); d.ok(["focus", "2"]); assert.equal(up(), "")
  assert.match(desk().run(["focus", "scratchpad"]).err, /nothing on the scratchpad/)
})
test("undo: windows that closed or came since are no trouble, nor is another session", () => {
  const d = desk({ 2: "Old" }); d.ok(["apply"], JSON.stringify({ moves: [{ window: B, workspace: 1 }, { window: E, workspace: 1 }] }))
  assert.deepEqual(d.names(), {})
  d.set(q => { q.windows = q.windows.filter(w => w.id !== E); q.windows.push({ id: "0xaaaa09", ws: 1, cls: "new", title: "New" }) })
  assert.match(d.run(["undo"], "", { HYPRLAND_INSTANCE_SIGNATURE: "two" }).err, /Nothing to undo/)
  assert.match(d.ok(["undo"]), /1 window has closed since/); assert.equal(d.where()[B], 2); assert.equal(d.where()["0xaaaa09"], 1); assert.deepEqual(d.names(), { 2: "Old" })
})
test("a group of tabs moves as one, there and back", () => {
  const d = desk(); d.set(q => { q.windows[2].grouped = q.windows[3].grouped = [C, D] })
  d.ok(["apply"], JSON.stringify({ moves: [{ window: C, workspace: 1 }] })); assert.deepEqual([d.where()[C], d.where()[D]], [1, 1])
  d.ok(["undo"]); assert.deepEqual([d.where()[C], d.where()[D]], [5, 5])
})
test("apply: a plan that is wrong does nothing at all", () => {
  const d = desk({ 1: "Trading" }), good = { window: B, workspace: 1 }
  for (const [p, why] of [["{", /not JSON/], [[], /an object/], [{ move: [] }, /"move" means nothing/], [{ moves: [good, { window: "0xdeadbeef", workspace: 1 }] }, /No window/], [{ moves: [{ window: B }] }, /moves\[0\]\.workspace/], [{ moves: [{ window: B, workspace: "1" }] }, /workspace number/],
    [{ moves: [{ ...good, side: "left" }] }, /no beside/], [{ moves: [{ ...good, beside: A, side: "north" }] }, /left, right, top or bottom/], [{ moves: [good], names: { 2: "Empty by then" } }, /2 is empty/], [{ names: { one: "X" } }, /not a workspace number/], [{ names: { 1: "x".repeat(50) } }, /50 characters/], [{ swaps: [[1]] }, /pairs/]]) {
    const r = d.run(["apply"], typeof p === "string" ? p : JSON.stringify(p)); assert.notEqual(r.code, 0); assert.match(r.err, why)
  }
  assert.deepEqual(d.now().log, []); assert.deepEqual(d.names(), { 1: "Trading" }); assert.ok(!existsSync(d.at("state/omarchy/liftoff-undo.json")))
  assert.match(d.run(["apply", "nowhere.json"]).err, /Could not read/); assert.match(d.ok(["apply"], "{}"), /Nothing to change/)
})
test("when Hyprland does not go along, it says so, and names stay with their windows", () => {
  const d = desk({ 2: "Comms" }, { deaf: true }), r = d.run(["swap", "2", "8"])
  assert.equal(r.code, 1); assert.match(r.err, /did not move everything[\s\S]*0xaaaa02/); assert.deepEqual(d.names(), { 2: "Comms" })
})
test("focus: by number, name, window", () => {
  const d = desk({ 5: "Trading" })
  d.ok(["focus", "trad"]); assert.equal(d.now().monitors[0].active, 5); d.ok(["go", "7"]); assert.equal(d.now().monitors[0].active, 7)
  d.ok(["focus", D]); assert.match(d.now().log.at(-1), /focus\(\{ window = "address:0xaaaa04"/); assert.equal(d.json(["focus", "spotify"]).window, D)
  assert.match(d.run(["focus", "nothing"]).err, /No workspace is called/)
})
test("tidy: everything an agent needs, with and without rules", () => {
  const d = desk({ 1: "Trading" }), c = d.json(["tidy", "context"]), mine = d.at("config/omarchy/liftoff-tidy/default.md"), old = d.at("config/omarchy/liftoff-tidy.md")
  assert.deepEqual(Object.keys(c), ["state", "rules", "base_rules", "template", "templates", "saved_workspaces", "recent_names", "oma_use", "plan_schema", "plan_example"]); assert.equal(c.oma_use, false); assert.doesNotMatch(d.ok(["tidy", "context"]), /oma-use/)
  assert.deepEqual(c.rules, { path: mine, exists: false, text: null }); assert.deepEqual(c.base_rules, c.rules); assert.equal(c.state.workspaces[0].name, "Trading"); assert.equal(c.template, null); assert.deepEqual(c.saved_workspaces, [])
  assert.match(d.ok(["tidy", "rules"]), /No tidy rules yet/); writeFileSync(old, "# Mine\n")
  assert.deepEqual(d.json(["tidy", "context"]).rules, { path: old, exists: true, text: "# Mine\n" }, "the older place"); assert.equal(d.ok(["tidy", "rules"]), "# Mine\n"); assert.equal(d.ok(["rules"]), "# Mine\n")
  mkdirSync(d.at("config/omarchy/liftoff-tidy")); writeFileSync(mine, "# Newer\n"); assert.deepEqual(d.json(["tidy", "rules"]), { path: mine, exists: true, text: "# Newer\n" }); assert.ok(d.run(["tidy", "rules", "default"]).err.includes("liftoff-tidy/default.md"))
  assert.equal(d.ok(["tidy"]), d.ok(["help", "tidy"])); assert.match(d.run(["tidy", "up"]).err, /tidy context/)
})
test("tidy templates: three to start with, and your own, which go first", () => {
  const d = desk(), dir = d.at("config/omarchy/liftoff-tidy"), l = () => d.json(["tidy", "templates"]).templates.map(t => [t.name, t.source])
  assert.deepEqual(l(), [["by-app", "builtin"], ["by-project", "builtin"], ["focus", "builtin"]]); assert.ok(!existsSync(dir), "looking makes nothing")
  mkdirSync(dir); writeFileSync(join(dir, "default.md"), "# Base\n"); writeFileSync(join(dir, "coding.md"), "# Coding\n\n- Editor left, tests right.\n"); writeFileSync(join(dir, "focus.md"), "My focus.\n"); writeFileSync(join(dir, "notes.txt"), "x")
  assert.deepEqual(l(), [["coding", "user"], ["focus", "user"], ["by-app", "builtin"], ["by-project", "builtin"]])
  assert.equal(d.json(["tidy", "templates"]).templates[0].description, "Editor left, tests right."); assert.equal(d.ok(["modes"]), d.ok(["tidy", "templates"]))
  const c = d.json(["tidy", "context", "--template", "Focus"]); assert.deepEqual(c.template, { name: "focus", source: "user", path: join(dir, "focus.md"), text: "My focus.\n" }); assert.equal(c.base_rules.text, "# Base\n"); assert.equal(c.templates.length, 4)
  assert.equal(d.json(["tidy", "context", "--template=by-project"]).template.source, "builtin"); assert.equal(d.json(["tidy", "context", "--template", "default"]).template, null)
  assert.equal(d.ok(["tidy", "rules", "coding"]), "# Coding\n\n- Editor left, tests right.\n"); assert.ok(d.run(["tidy", "rules", "coding"]).err.includes("coding.md")); assert.match(d.ok(["tidy", "rules", "by app"]), /^# By app/)
  const r = d.run(["tidy", "context", "--template", "codign"]); assert.equal(r.code, 2); assert.match(r.err, /Did you mean coding\? There are: coding, focus, by-app, by-project/)
  assert.match(d.run(["tidy", "context", "--template", "../../x"]).err, /no template/); assert.match(d.run(["tidy", "templates", "--template", "focus"]).err, /goes with/)
})
// The overview, as far as the command can tell: it hears what is sent through Hyprland, and answers on its socket.
// says: what it answers to each, and act: something that happens on the desktop when it has said so.
async function overview(d, says, act = {}) {
  const dir = d.at("run/hypr/one"), heard = [], all = []
  mkdirSync(dir, { recursive: true })
  const server = createServer(s => { all.push(s); s.on("error", () => {}) })
  await new Promise(r => server.listen(join(dir, ".socket2.sock"), r))
  let seen = d.now().log.length
  const timer = setInterval(() => {
    let log; try { log = d.now().log } catch { return } // it is being written
    for (; seen < log.length; seen++) {
      const m = /^hl\.dsp\.event\("liftoff (.*)"\)$/.exec(log[seen]); if (!m) continue
      const e = JSON.parse(m[1].replace(/\\(\d{3})/g, (_, n) => String.fromCharCode(+n))); heard.push(e); heard.where = heard.where || d.where()
      for (const is of says[e.do] || []) { act[is]?.(); all.forEach(s => s.write(`workspacev2>>1,1\ncustom>>liftoff ${JSON.stringify({ re: e.token, is })}\n`)) }
    }
  }, 4)
  const run = (args, input = "") => new Promise(r => { const p = spawn(cli, [...args, "--json"], { env: d.env }); let out = ""; p.stdout.on("data", x => out += x); p.on("exit", () => setTimeout(() => r(JSON.parse(out)), 12)); p.stdin.end(input) })
  return { heard, run, close: () => { clearInterval(timer); all.forEach(s => s.destroy()); server.close() } }
}
const SHOW = { arrange: ["coming", "up"], ready: ["here", "landed"] }
const seenBy = async (d, says, f, act) => { const o = await overview(d, says, act); try { return await f(o) } finally { o.close() } }
test("arranging is shown: first how it was, then you land in your window, wherever it went", async () => {
  const d = desk({ 2: "Old" }), was = d.where()
  await seenBy(d, SHOW, async o => {
    let r = await o.run(["apply"], JSON.stringify({ swaps: [[5, 2]], moves: [{ window: A, workspace: 3 }, { window: B, workspace: 3 }], names: { 3: "Code" } }))
    assert.deepEqual(o.heard.map(e => e.do), ["arrange", "ready"]); assert.deepEqual(o.heard.where, was, "nothing has moved before it is up")
    assert.equal(o.heard[0].ws, 1); assert.deepEqual(o.heard[0].all.map(a => a[0]), [2, 3]); assert.deepEqual(o.heard[0].went, { 2: 5, 5: 2 })
    assert.deepEqual([o.heard[1].ws, o.heard[1].first], [3, A]); assert.deepEqual([r.shown, r.in_front, d.where()[A]], [true, true, 3])
    d.set(q => q.monitors[0].active = 3); o.heard.length = 0
    r = await o.run(["undo"]); assert.deepEqual(o.heard.map(e => [e.do, e.ws, e.first || ""]), [["arrange", 3, ""], ["ready", 1, A]]); assert.deepEqual(d.where(), was); assert.deepEqual(d.names(), { 2: "Old" }); assert.equal(r.shown, true)
  })
})
test("arranging is shown: each command that does, and where it lands", async () => {
  const d = desk({ 1: "One" })
  await seenBy(d, SHOW, async o => {
    const ready = async (...args) => { o.heard.length = 0; await o.run(args); const e = o.heard.at(-1); return [o.heard.length, e?.ws, e?.first] }
    assert.deepEqual(await ready("name", "2", "Two"), [2, 1, A]); assert.deepEqual(await ready("move", E, "2"), [2, 1, A])
    assert.deepEqual(await ready("swap", "1", "5"), [2, 5, A], "along with what you were on"); assert.deepEqual(await ready("undo"), [2, 1, A]); assert.deepEqual(await ready("compact"), [2, 1, A])
    d.set(q => q.monitors[0].active = 9); assert.deepEqual(await ready("name", "1", "Uno"), [2, 9, ""], "on an empty one you are in no window")
  })
})
test("layouts are shown, on their own too, and the overview is told to let go of the keyboard", async () => {
  const d = laid()
  await seenBy(d, SHOW, async o => {
    const r = await o.run(["apply"], JSON.stringify({ layouts: { 5: `${D}:2 | ${C}` } }))
    assert.deepEqual(o.heard.map(e => e.do), ["arrange", "ready"]); assert.deepEqual([o.heard[0].all, o.heard[0].tiles, o.heard[1].ws, o.heard[1].first], [[[5, ""]], true, 1, A]); assert.deepEqual([r.shown, r.in_front], [true, true])
    assert.ok(d.now().log.some(l => l.includes('"liftoff-awake", window = "address:" .. "0xaaaa03"') || l.includes('all["0xaaaa03"]')), "they draw themselves at their new size")
    o.heard.length = 0; await o.run(["move", B, "5"]); assert.equal(o.heard[0].tiles, undefined); o.heard.length = 0
    const b = await o.run(["apply", "-b"], JSON.stringify({ layouts: { 5: "rest" } })); assert.deepEqual([b.shown, b.layouts[0].arranged, o.heard.length], [false, true, 0])
  })
})
test("arranging much: it hears all of it, however much Hyprland has to say meanwhile", async () => {
  const d = laid(), dir = d.at("run/hypr/one"); mkdirSync(dir, { recursive: true }); const all = []
  // As Hyprland does: whoever does not read what is said is cut off once there is no more room for it.
  let cut = 0; const server = createServer(s => { all.push(s); s.on("error", () => {}) }); await new Promise(r => server.listen(join(dir, ".socket2.sock"), r))
  const say = l => all.forEach(s => { if (s.writableLength > 300000) { cut++; s.destroy() } else s.write(l + "\n") })
  let seen = 0; const timer = setInterval(() => {
    let log; try { log = d.now().log } catch { return }
    for (; seen < log.length; seen++) {
      const m = /^hl\.dsp\.event\("liftoff (.*)"\)$/.exec(log[seen]), e = m && JSON.parse(m[1].replace(/\\(\d{3})/g, (_, n) => String.fromCharCode(+n)))
      if (!e) for (let i = 0; i < 40; i++) setTimeout(() => say(("movewindowv2>>aaaa01,5,5 " + "x".repeat(400) + "\n").repeat(200)), i)
      else for (const is of { arrange: ["coming", "up"], ready: ["here"] }[e.do] || []) say(`custom>>liftoff ${JSON.stringify({ re: e.token, is })}`)
      if (e?.do === "ready") setTimeout(() => say(`custom>>liftoff ${JSON.stringify({ re: e.token, is: "landed" })}`), 400)
    }
  }, 4)
  const r = await new Promise(r => { const p = spawn(cli, ["apply", "--json"], { env: d.env }); let out = ""; p.stdout.on("data", x => out += x); p.on("exit", () => r(JSON.parse(out))); p.stdin.end(JSON.stringify({ moves: [{ window: B, workspace: 5 }], layouts: { 5: "rest" } })) })
  clearInterval(timer); all.forEach(s => s.destroy()); server.close(); assert.deepEqual([cut, r.shown, r.in_front], [0, true, true])
})
test("arranging is not shown when told so, when nothing changes, or out of sight", async () => {
  const d = desk({ 1: "One" }), p = JSON.stringify({ moves: [{ window: B, workspace: 5 }] })
  await seenBy(d, SHOW, async o => {
    for (const flag of ["--background", "-b", "--instant"]) {
      const r = await o.run(["apply", flag], p); assert.deepEqual([r.changed, r.shown, r.in_front, d.where()[B]], [true, false, false, 5]); assert.equal((await o.run(["undo", flag])).shown, false); assert.equal(d.where()[B], 2)
      for (const args of [["name", "1", "X" + flag], ["move", B, "5"], ["swap", "1", "2"], ["swap", "1", "2"], ["move", B, "2"], ["compact"]]) assert.equal((await o.run([...args, flag])).changed, true, args.join(" "))
      await o.run(["undo", flag])
    }
    await o.run(["apply", "--dry-run"], p); await o.run(["apply"], "{}"); await o.run(["compact", "-n"]); await o.run(["name", "1"]); await o.run(["state"]); await o.run(["tidy", "context"])
    assert.equal((await o.run(["name", "11", "Films"])).shown, false, "on the other monitor"); assert.deepEqual(o.heard, [])
  })
})
test("arranging when the overview will not, or you go elsewhere: done all the same", async () => {
  const p = JSON.stringify({ moves: [{ window: A, workspace: 5 }] }), go = says => { const d = desk(); return seenBy(d, says, async o => { const t = Date.now(), r = await o.run(["apply"], p); assert.equal(d.where()[A], 5); return [o.heard.map(e => e.do).join(" "), r.shown, r.in_front, Date.now() - t < 1500] }) }
  assert.deepEqual(await go({ arrange: ["no"] }), ["arrange", false, false, true]); assert.deepEqual(await go({}), ["arrange cancel", false, false, true])
  assert.deepEqual(await go({ arrange: ["coming", "stayed"] }), ["arrange", false, false, true]); assert.deepEqual(await go({ ...SHOW, ready: ["here", "stayed"] }), ["arrange ready", true, false, true])
  const d = desk({}, { deaf: true }); await seenBy(d, SHOW, async o => { const r = await o.run(["apply"], p); assert.equal(r.ok, false); assert.deepEqual(o.heard.map(e => e.do), ["arrange", "cancel"], "it does not stay up") })
})
test("landing when your window closed meanwhile: where you were, or on what was arranged if that is empty now", async () => {
  const shut = id => d => d.set(q => q.windows = q.windows.filter(w => w.id !== id)), go = async (p, act, more) => { const d = desk({}, more); return seenBy(d, SHOW, async o => { await o.run(["apply"], JSON.stringify(p)); const e = o.heard.at(-1); return [e.do, e.ws, e.first] }, { up: () => act(d) }) }
  assert.deepEqual(await go({ moves: [{ window: B, workspace: 5 }] }, shut(A)), ["ready", 5, ""])
  assert.deepEqual(await go({ moves: [{ window: B, workspace: 1 }] }, shut(A)), ["ready", 1, ""])
})
test("landing when the last window used of all is somewhere else: in the last one used here", async () => {
  const d = desk(); d.set(q => q.windows.forEach((w, i) => w.order = { [A]: 1, [E]: 0 }[w.id] ?? (i === 1 ? -1 : i + 2)))
  await seenBy(d, SHOW, async o => { await o.run(["apply"], JSON.stringify({ moves: [{ window: A, workspace: 5 }] })); const e = o.heard.at(-1); assert.deepEqual([e.do, e.ws, e.first], ["ready", 5, A]) })
})
test("toggle", () => { const d = desk(); d.ok(["toggle"]); assert.deepEqual(d.now().log, ['hl.dsp.global("liftoff:toggle")']) })
test("stopped right after the moves: the names went along with them, and undo takes both back", () => {
  const d = desk({ 1: "One", 2: "Two", 5: "Five" }), was = d.where(); d.set(q => q.fatal = true); d.run(["swap", "1", "2"]); assert.deepEqual(d.names(), { 1: "Two", 2: "One", 5: "Five" })
  d.set(q => q.fatal = false); d.ok(["undo"]); assert.deepEqual([d.names(), d.where()], [{ 1: "One", 2: "Two", 5: "Five" }, was])
})
test("many at once: no name is lost", async () => {
  const d = desk()
  await Promise.all([1, 2, 5, 7, 11].map(n => new Promise(r => spawn(cli, ["name", String(n), "N" + n], { env: d.env }).on("exit", r))))
  assert.deepEqual(d.names(), { 1: "N1", 2: "N2", 5: "N5", 7: "N7", 11: "N11" })
})
test("special workspaces without id (Hyprland 0.57+) do not crash Desk", () => {
  const d = desk()
  d.set(q => {
    q.windows.push(
      { id: "0xaaaa08", special: "minimized", cls: "chromium", title: "Minimized" },
      { id: "0xaaaa09", special: true, cls: "foot", title: "Scratch" }
    )
  })
  const s = d.json(["state"])
  assert.equal(s.windows.length, 7)
  assert.equal(s.windows.filter(w => w.workspace !== "scratchpad").length, 6)
  assert.ok(s.windows.every(w => w.address !== "0xaaaa08"))
  assert.ok(s.workspaces.every(w => w.id > 0))
  d.ok(["move", A, "2"])
  assert.equal(d.where()[A], 2)
})
