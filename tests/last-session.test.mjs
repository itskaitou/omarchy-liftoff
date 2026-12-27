import { writeFileSync, readdirSync, mkdirSync } from "node:fs"
import { join } from "node:path"
import test from "node:test"
import assert from "node:assert/strict"
import { desk, overview, W, WORK, calc, went, spots } from "./session-desk.mjs"

const boot = W("0xf1", 1, "omacalc")
test("autosave: a login keeps what was there before, whatever is opened since", () => {
  const d = desk({ windows: [W("0xa1", 1), W("0xa2", 1), W("0xb1", 2), W("0xc1", 3, "omacalc")], monitors: [{ name: "eDP-1", active: 2, focused: true }] }, { 1: "Code", 2: "Docs" })
  assert.equal(d.ok(["session", "autosave", "--quiet"]), "", "says nothing"); let l = d.last(); assert.deepEqual([l.current.instance, l.current.active_workspace, l.current.workspaces.length, l.previous, l.restored_instance], ["one", 2, 3, null, null])
  assert.equal(d.json(["session", "autosave"]).saved, false, "nothing changed"); assert.equal(d.json(["sessions"]).last_session, null, "this is not the last one yet")
  // Everything is closed on the way out.
  d.set(q => { q.windows = [] }); d.ok(["session", "autosave"]); assert.equal(d.last().current.workspaces.length, 3)
  // The next login, with nothing open.
  d.login("two"); d.ok(["session", "autosave"]); let s = d.json(["sessions"]).last_session; assert.deepEqual([s.workspaces, s.windows, s.names, s.restored, s.fresh], [3, 4, ["Code", "Docs", null], false, true]); assert.ok(s.age < 60)
  // One window, saved, moved about, saved again: what was there before is not touched.
  d.set(q => { q.windows = [boot] }); d.ok(["session", "autosave"]); d.set(q => { q.windows.push(W("0xf2", 4)) }); d.ok(["session", "autosave"]); l = d.last()
  assert.deepEqual([l.current.instance, l.current.workspaces.length, l.previous.instance, l.previous.workspaces.length], ["two", 2, "one", 3]); s = d.json(["sessions"]).last_session; assert.deepEqual([s.workspaces, s.restored, s.fresh], [3, false, false])
  // A login where nothing was opened at all takes nothing away either.
  d.login("three"); d.login("four"); assert.equal(d.json(["sessions"]).last_session.workspaces, 2)
})
test("session restore: once, unless you ask", () => {
  const d = desk({ windows: [W("0xa1", 1), W("0xa2", 1), W("0xc1", 3, "omacalc")], monitors: [{ name: "eDP-1", active: 3, focused: true }] }, { 1: "Code", 3: "Sums" })
  assert.match(d.run(["session", "restore"]).err, /no last session/); d.ok(["session", "autosave"]); assert.match(d.run(["session", "restore"]).err, /no last session/, "what is open now is not it")
  d.login("two"); d.set(q => { q.windows = [boot] }); d.ok(["session", "autosave"])
  const r = d.json(["session", "restore"]); assert.deepEqual([r.name, r.workspace, r.in_front, spots(r)], ["Last session", 3, true, [["Code", 2, "opened"], ["Sums", 3, "opened"]]]); assert.deepEqual(d.names(), { 2: "Code", 3: "Sums" })
  let l = d.last(); assert.deepEqual([l.restored_instance, l.previous.workspaces.length], ["two", 2]); assert.equal(d.json(["sessions"]).last_session.restored, true)
  assert.equal(d.json(["session", "open", "last", "-b"]).action, "focused", "asked again it is all there")
  // Straight from an empty desktop, before anything was kept of this login.
  d.ok(["session", "autosave"]); d.login("three"); const again = d.json(["session", "restore", "--background"]); assert.deepEqual([again.ok, again.in_front, again.workspaces.length], [true, false, 3]); l = d.last(); assert.deepEqual([l.restored_instance, l.previous.instance, l.current], ["three", "two", null]); assert.equal(d.now().monitors[0].active, 1)
  d.ok(["session", "autosave"]); d.login("four"); assert.equal(d.json(["sessions"]).last_session.restored, false, "offered again at the next login"); d.ok(["session", "dismiss"]); assert.equal(d.json(["sessions"]).last_session.restored, true); assert.equal(d.json(["session", "restore", "--dry-run"]).workspaces.length, 3)
})
test("autosave: a file that makes no sense, and one being opened", () => {
  const d = desk({ windows: [boot] }), f = d.at("state/omarchy/liftoff-last-session.json")
  for (const text of ["{", "[]", '{"current": 4, "previous": "x"}', '{"current": {"instance": "zero", "workspaces": [{"layout": 3}]}}']) { writeFileSync(f, text); assert.equal(d.json(["sessions"]).last_session, null, text); assert.match(d.run(["session", "restore"]).err, /no last session/); d.ok(["session", "autosave"]); assert.equal(d.last().current.workspaces.length, 1, text) }
  assert.deepEqual(readdirSync(d.at("state/omarchy")), ["liftoff-last-session.json"], "no scraps")
})
test("open: --background and --go", () => {
  const d = desk({ windows: [boot] }), dir = d.at("config/omarchy/liftoff/workspaces"); mkdirSync(dir, { recursive: true }); writeFileSync(join(dir, "sums.json"), JSON.stringify({ name: "Sums", layout: calc }))
  assert.equal(d.run(["open", "sums", "--go", "-b"]).code, 2); assert.equal(d.run(["session", "open", "x", "--go", "--background"]).code, 2)
  let r = d.json(["open", "sums", "--background"]); assert.deepEqual([r.action, r.workspace, r.in_front, d.now().monitors[0].active], ["opened", 2, false, 1]); assert.deepEqual(went(d), []); r = d.json(["open", "sums", "-b"]); assert.deepEqual([r.action, r.in_front], ["focused", false]); r = d.json(["open", "sums", "--go"]); assert.deepEqual([r.in_front, d.now().monitors[0].active], [true, 2])
})

test("session open: the overview shows them all, fills them one by one, and takes you there", async () => {
  const d = desk({ windows: [W("0xa1", 2)] }), o = await overview(d, { open: ["coming"], ready: ["here", "landed"], focus: ["coming", "landed"] }); d.put("work", WORK)
  try {
    const r = await o.run(["session", "open", "work"]); assert.deepEqual([r.ok, r.workspace, r.in_front], [true, 3, true]); assert.deepEqual(went(d).filter(l => l.includes('workspace = "3"')), [], "it goes there, not the command")
    assert.deepEqual([o.does().slice(0, 1), o.does().slice(1, -1).sort(), o.does().at(-1)], [["open"], ["part", "part", "part"], "ready"]); const up = o.heard[0]; assert.deepEqual([up.ws, up.name, up.last, up.all], [3, "Work", false, [[1, "Code"], [3, "Web"], [4, ""]]]); assert.deepEqual(o.heard.slice(1, -1).map(p => p.ws).sort(), [1, 3, 4])
    assert.ok(o.heard.at(-1).first === d.on(3)[0].id); d.set(q => { q.monitors[0].active = 3 }); const f = await o.run(["session", "open", "work"]); assert.deepEqual([f.action, f.in_front, o.does().at(-1)], ["focused", true, "ready"], "in front already")
    d.set(q => { q.monitors[0].active = 1 }); await o.run(["session", "open", "work"]); assert.equal(o.does().at(-1), "focus"); const n = o.heard.length; await o.run(["session", "open", "work", "-b"]); assert.equal(o.heard.length, n, "nothing to see")
  } finally { o.end() }
})
test("session open: long names fit in an event, and going elsewhere is respected", async () => {
  const d = desk(), o = await overview(d, { open: ["coming"], ready: ["stayed"] }); d.put("long", { name: "Long", workspaces: Array.from({ length: 10 }, (_, i) => ({ id: i + 1, name: String(i) + "日本語".repeat(13), layout: calc })) })
  try { const r = await o.run(["session", "open", "long"]); assert.deepEqual([r.ok, r.in_front, r.workspaces.filter(w => w.action === "opened").length], [true, false, 10]); assert.ok(o.heard[0].bytes < 1000, o.heard[0].bytes); assert.equal(o.heard[0].all.length, 10) } finally { o.end() }
})
