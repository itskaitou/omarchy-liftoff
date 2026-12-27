import { statSync } from "node:fs"
import { join } from "node:path"
import test from "node:test"
import assert from "node:assert/strict"
import { desk, W, WORK, calc, went, spots } from "./session-desk.mjs"

test("session save: every workspace, in one file to read", () => {
  const d = desk({ windows: [W("0xa1", 1), W("0xa2", 1), W("0xb1", 3, "omacalc"), W("0xc1", 4, "firefox")], monitors: [{ name: "eDP-1", active: 3, focused: true }] }, { 1: "Code", 3: "Sums" })
  assert.match(d.ok(["session", "save", "Deep Work", "--dry-run"]), /Would save Deep Work: 3 workspaces/); assert.equal(d.file("deep-work"), null)
  const r = d.json(["session", "save", "Deep Work"]), s = d.file("deep-work"); assert.equal(r.action, "created"); assert.deepEqual(r.session, s)
  assert.deepEqual(Object.keys(s), ["name", "slug", "version", "saved_at", "active_workspace", "workspaces"]); assert.deepEqual([s.name, s.slug, s.version, s.active_workspace], ["Deep Work", "deep-work", 1, 3])
  assert.deepEqual(s.workspaces.map(w => [w.id, w.monitor, w.slot, w.name]), [[1, "eDP-1", 1, "Code"], [3, "eDP-1", 3, "Sums"], [4, "eDP-1", 4, null]]); assert.equal(s.workspaces[0].layout.split, "h")
  assert.ok(r.notes.some(n => /opens empty/.test(n)), r.notes.join()); assert.equal(statSync(join(d.folder, "deep-work.json")).mode & 0o77, 0, "only for you to read")
  // An address filled in by hand stays, and saving again is an update.
  s.workspaces[2].layout.url = "https://example.org/"; d.put("deep-work", s); const again = d.json(["session", "save", "deep work"]); assert.equal(again.action, "updated"); assert.equal(d.file("deep-work").workspaces[2].layout.url, "https://example.org/")
  assert.match(d.run(["session", "save", "Deep-Work"]).err, /take the place of/); d.ok(["session", "save", "Deep-Work", "--force"])
  assert.equal(d.run(["session", "save"]).code, 2); d.set(q => { q.windows = [] }); assert.match(d.run(["session", "save", "X"]).err, /no windows to save/)
})
test("sessions: list, show, rm, and what is wrong", () => {
  const d = desk(); assert.match(d.ok(["sessions"]), /No saved sessions yet/); d.put("work", WORK); d.put("bad", { workspaces: [{ layout: { kind: "zzz" } }] }); d.put("torn", "{")
  assert.match(d.ok(["sessions"]), /Work\n    3 workspaces: Code, Web, no name/); assert.equal(d.ok(["session", "list"]), d.ok(["sessions"])); assert.equal(d.ok(["session"]), d.ok(["sessions"])); assert.equal(d.ok(["sessions", "show", "work"]), d.ok(["session", "show", "wor"]))
  const l = d.json(["sessions"]); assert.equal(l.last_session, null); assert.deepEqual(l.sessions.map(s => [s.slug, s.workspaces, s.windows, !!s.error]), [["bad", 0, 0, true], ["torn", 0, 0, true], ["work", 3, 4, false]])
  assert.match(l.sessions[0].error, /bad\.json: workspaces\[0\]\.layout\.kind is one of/); assert.match(d.run(["session", "open", "torn"]).err, /is not JSON/)
  for (const [data, says] of [[{ workspaces: [] }, /workspaces should be a list/], [{ workspaces: [{ name: "x" }] }, /workspaces\[0\] has no windows/], [{ workspaces: [{ id: 0, layout: calc }] }, /workspaces\[0\]\.id is a number/], [{ workspaces: [4] }, /workspaces\[0\] should be an object/], [[], /should be an object/]]) { d.put("odd", data); const r = d.run(["session", "show", "odd"]); assert.equal(r.code, 1, r.err); assert.match(r.err, says) }
  assert.match(d.run(["session", "open", "wrok"]).err, /Did you mean work\?/); assert.match(d.run(["open", "work"]).err, /liftoff session open work/); assert.match(d.run(["session", "opne", "work"]).err, /Did you mean `liftoff session open`/); assert.match(d.run(["session", "save", "x", "--replace"]).err, /has no --replace/)
  assert.match(d.ok(["sessions", "rm", "work"]), /Forgot Work/); assert.equal(d.file("work"), null); assert.match(d.ok(["help", "sessions"]), /^liftoff session save/)
})
test("session open: all of it, each where it was, and you on the one that was in front", () => {
  const d = desk(); d.put("work", WORK)
  const r = d.json(["session", "open", "work"]); assert.deepEqual([r.ok, r.action, r.workspace, r.in_front], [true, "opened", 3, true]); assert.deepEqual(spots(r), [["Code", 1, "opened"], ["Web", 3, "opened"], [null, 4, "opened"]])
  assert.deepEqual([1, 3, 4].map(n => d.on(n).length), [2, 1, 1]); assert.equal(d.now().windows.length, 4); assert.deepEqual(d.names(), { 1: "Code", 3: "Web" }); assert.equal(d.now().monitors[0].active, 3)
  assert.ok(r.workspaces.every(w => w.arranged)); assert.ok(Math.abs(d.on(1)[0].size[0] / 1590 - 0.62) < 0.01, "tiles as they were"); assert.ok(d.now().ran.some(c => c.includes("--working-directory=" + d.at("api"))))
  assert.equal(went(d).at(-1).includes('workspace = "3"'), true)
  // Once more: it is all there.
  const n = d.now().windows.length, a = d.json(["session", "open", "work", "-b"]); assert.deepEqual([a.action, d.now().windows.length], ["focused", n]); assert.ok(a.workspaces.every(w => w.action === "none"), JSON.stringify(spots(a)))
})
test("session open: what is open stays, and what is in the way is gone around", () => {
  const d = desk({ windows: [W("0xa1", 1, "editor"), W("0xb1", 5), W("0xb2", 5)] }, { 5: "code" }); d.put("work", WORK)
  const r = d.json(["session", "open", "work", "--background"]); assert.deepEqual(spots(r), [["Code", 5, "none"], ["Web", 3, "opened"], [null, 4, "opened"]]); assert.equal(r.in_front, false); assert.equal(d.now().monitors[0].active, 1); assert.deepEqual(went(d), [], "you stay"); assert.equal(d.on(5).length, 2); assert.equal(d.on(1).length, 1)
  const e = desk({ windows: [W("0xa1", 1, "editor"), W("0xb1", 3), W("0xb2", 2)] }); e.put("work", WORK); const s = e.json(["session", "open", "work", "-b"]); assert.deepEqual(spots(s), [["Code", 5, "opened"], ["Web", 6, "opened"], [null, 4, "opened"]], "the next free ones, but not one another of them had"); assert.equal(e.on(1).length, 1)
  const full = desk({ windows: Array.from({ length: 9 }, (_, i) => W("0xa" + i, i + 1)) }); full.put("work", WORK); const f = full.json(["session", "open", "work", "-b"]); assert.deepEqual(spots(f), [["Code", 10, "opened"], ["Web", null, "skipped"], [null, null, "skipped"]])
})
test("session open --replace: the others are asked to close, and one that will not is left", () => {
  const d = desk({ windows: [W("0xa1", 1, "omacalc"), W("0xb1", 3, "editor"), W("0xc1", 7)], stubborn: ["editor"] }, { 1: "Old", 3: "Draft", 7: "Code" }); d.put("work", WORK)
  const dry = d.json(["session", "open", "work", "--replace", "--dry-run"]); assert.equal(dry.closes.length, 3); assert.equal(d.now().windows.length, 3); assert.deepEqual(dry.workspaces.map(w => w.workspace), [1, 3, 4])
  const r = d.json(["session", "open", "work", "--replace", "--instant"]); assert.deepEqual(r.stayed_open.map(w => w.address), ["0xb1"]); assert.deepEqual(spots(r), [["Code", 1, "opened"], ["Web", 2, "opened"], [null, 4, "opened"]]); assert.deepEqual(d.on(3).map(w => w.id), ["0xb1"]); assert.deepEqual(d.names(), { 1: "Code", 2: "Web", 3: "Draft" })
  // The terminal it was typed in is not one of them.
  const e = desk({ windows: [W("0xa1", 2, "foot", { pid: process.pid }), W("0xb1", 3)] }); e.put("work", WORK); const o = e.json(["session", "open", "work", "--replace", "-b"]); assert.deepEqual(spots(o).map(s => s[1]), [1, 3, 4]); assert.deepEqual(e.on(2).map(w => w.id), ["0xa1"]); assert.ok(!e.now().windows.some(w => w.id === "0xb1"))
  // Something wrong with the file: nothing is closed for it.
  e.put("bad", { workspaces: [{ layout: { kind: "zzz" } }] }); const n = e.now().windows.length; assert.equal(e.run(["session", "open", "bad", "--replace"]).code, 1); assert.equal(e.now().windows.length, n)
})
test("session open: two monitors, and one that is not there", () => {
  const space = (id, monitor, name) => ({ id, slot: (id - 1) % 10 + 1, monitor, name, layout: calc }), S = { name: "Desk", active_workspace: 12, workspaces: [space(2, "eDP-1", "A"), space(12, "DP-1", "B"), space(13, "DP-1", "C")] }
  const d = desk({ monitors: [{ name: "eDP-1", active: 1, focused: true }, { name: "DP-1", active: 11 }] }); d.put("desk", S); const r = d.json(["session", "open", "desk"]); assert.deepEqual(spots(r).map(s => s[1]), [2, 12, 13]); assert.equal(d.now().homes[12], "DP-1"); assert.ok(d.now().log.some(l => l.includes('focus({ monitor = "DP-1" })')), "and there you are")
  const one = desk(); one.put("desk", S); assert.deepEqual(spots(one.json(["session", "open", "desk", "-b"])).map(s => s[1]), [2, 1, 3], "they come to the one there is")
})
test("session open: one of them cannot, the others come", () => {
  const d = desk(); d.put("mix", { name: "Mix", active_workspace: 1, workspaces: [{ id: 1, name: "Gone", layout: { exec: ["no-such-app"] } }, { id: 2, name: "Here", layout: calc }] })
  const r = d.json(["session", "open", "mix"]); assert.deepEqual([r.ok, spots(r)], [true, [["Gone", 1, "failed"], ["Here", 2, "opened"]]]); assert.match(r.workspaces[0].windows[0].note, /not installed/); assert.equal(d.now().monitors[0].active, 2, "to what there is")
  d.put("none", { workspaces: [{ id: 5, layout: { exec: ["no-such-app"] } }] }); assert.equal(d.run(["session", "open", "none"]).code, 1)
})

test("sessions --json: what each of its workspaces looks like", () => {
  const d = desk({ windows: [W("0xa1", 1), W("0xa2", 1), W("0xb1", 3, "omacalc")], monitors: [{ name: "eDP-1", active: 3, focused: true }] }, { 1: "Code" })
  d.ok(["session", "save", "Work"]); d.ok(["session", "autosave"])
  const [s] = d.json(["sessions"]).sessions; assert.equal(s.workspaces, 2, "still how many")
  assert.deepEqual(s.spaces.map(w => [w.id, w.slot, w.name]), [[1, 1, "Code"], [3, 3, null]]); const { split, ratio, a, b } = s.spaces[0].layout
  assert.deepEqual([split, ratio > 0.4 && ratio < 0.6], ["h", true]); for (const w of [a, b, s.spaces[1].layout]) assert.deepEqual(Object.keys(w), ["class", "title", "hint"])
  assert.deepEqual(s.spaces.map(w => w.floating), [[], []]); d.login("two"); assert.deepEqual(d.json(["sessions"]).last_session.spaces, s.spaces, "of the last session too")
})

const S = (id, cls = "foot", more = {}) => W(id, 0, cls, { special: true, ...more }), pad = d => d.now().windows.filter(w => w.special === true)
test("scratchpad: a session has it, and it comes back there", () => {
  const d = desk({ windows: [W("0xa1", 1), S("0xd1", "omacalc", { floating: true, at: [400, 280], size: [640, 480] }), S("0xd2", "foot"), S("0xd3", "foot"), { ...S("0xe1", "foot"), special: "qconsole" }] }, { 1: "Code" })
  assert.match(d.ok(["session", "save", "Work"]), /1 workspace,[\s\S]*Scratchpad: /); const s = d.file("work")
  assert.deepEqual(Object.keys(s), ["name", "slug", "version", "saved_at", "active_workspace", "workspaces", "scratchpad"]); assert.equal(s.workspaces.length, 1); assert.equal(s.scratchpad.layout.split, "h"); assert.deepEqual(s.scratchpad.floating.map(f => [f.kind, f.x, f.y, f.w, f.h]), [["app", 0.25, 0.25, 0.4, 0.5]], "without the Quake console")
  assert.match(d.ok(["session", "show", "work"]), /\n  Scratchpad\n/); const l = d.json(["sessions"]).sessions[0]; assert.deepEqual([l.workspaces, l.windows, l.spaces.length, l.scratchpad.floating.length], [1, 4, 1, 1])
  // All of it is there: nothing opens.
  let r = d.json(["session", "open", "work", "-b"]); assert.deepEqual([r.action, r.scratchpad.action, d.now().windows.length], ["focused", "none", 5])
  // One is gone: only that one.
  d.set(q => { q.windows = q.windows.filter(w => w.id !== "0xd2") }); r = d.json(["session", "open", "work", "-b", "--dry-run"]); assert.deepEqual([r.scratchpad.action, r.scratchpad.windows.length], ["open", 1]); r = d.json(["session", "open", "work", "-b"]); assert.deepEqual([r.ok, r.action, r.scratchpad.action, r.scratchpad.windows.length, pad(d).length], [true, "opened", "opened", 1, 3])
  // Nothing is left.
  d.login("two"); r = d.json(["session", "open", "work"]); assert.deepEqual(spots(r), [["Code", 1, "opened"]]); assert.equal(r.scratchpad.windows.length, 3); assert.equal(d.on(1).length, 1); assert.equal(pad(d).length, 3); const c = pad(d).find(w => w.cls === "omacalc"); assert.deepEqual([c.floating, c.size], [true, [640, 480]]); assert.deepEqual(d.names(), { 1: "Code" }); assert.ok(!d.now().monitors[0].special, "it is not in your way")
})
test("scratchpad: --replace, one with nothing else, and one that cannot", () => {
  const d = desk({ windows: [W("0xa1", 1, "omacalc"), S("0xd1", "omacalc")] }); d.put("work", WORK); assert.deepEqual(d.json(["session", "open", "work", "--replace", "--dry-run"]).closes.map(w => w.address), ["0xa1"], "a session without one leaves it alone"); d.ok(["session", "open", "work", "--replace", "-b"]); assert.deepEqual(pad(d).map(w => w.id), ["0xd1"])
  d.put("pad", { name: "Pad", workspaces: [], scratchpad: { layout: { ...calc, exec: ["firefox"], class: "firefox", kind: "browser", app: "firefox" } } }); const r = d.json(["session", "open", "pad"]); assert.deepEqual([r.ok, r.workspace, r.scratchpad.action, pad(d).length], [true, null, "opened", 2]); assert.match(d.ok(["session", "open", "pad"]), /All of Pad is open already[\s\S]*all of it was there already/)
  d.put("pad", { name: "Pad", workspaces: [], scratchpad: { floating: [{ ...calc, x: 0.1, y: 0.1, w: 0.3, h: 0.3 }] } }); d.ok(["session", "open", "pad", "--replace"]); assert.deepEqual(d.now().windows.map(w => [w.cls, w.special]), [["omacalc", true]]); assert.notEqual(pad(d)[0].id, "0xd1", "a new one in its place")
  d.put("odd", { workspaces: [{ id: 2, layout: calc }], scratchpad: { layout: { exec: ["no-such-app"] } } }); const o = d.json(["session", "open", "odd", "-b"]); assert.deepEqual([o.ok, o.scratchpad.action], [true, "failed"]); assert.match(o.scratchpad.windows[0].note, /not installed/)
  d.put("odd", { workspaces: [], scratchpad: { layout: { kind: "zzz" } } }); assert.match(d.run(["session", "show", "odd"]).err, /scratchpad\.layout\.kind is one of/)
})
test("scratchpad: autosave and restore after a login", () => {
  const d = desk({ windows: [W("0xa1", 1), S("0xd1", "omacalc")] }, { 1: "Code" }); d.ok(["session", "autosave"]); assert.equal(d.last().current.scratchpad.layout.class, "omacalc"); assert.equal(d.json(["session", "autosave"]).saved, false)
  d.login("two"); const r = d.json(["session", "restore"]); assert.deepEqual([spots(r), r.scratchpad.action, pad(d).length], [[["Code", 1, "opened"]], "opened", 1])
  // Only the scratchpad was in use.
  d.set(q => { q.windows = q.windows.filter(w => w.special) }); d.ok(["session", "autosave"]); d.login("three"); const s = d.json(["sessions"]).last_session; assert.deepEqual([s.workspaces, s.windows], [0, 1]); d.ok(["session", "restore"]); assert.equal(pad(d).length, 1)
})
