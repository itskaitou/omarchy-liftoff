import { readFileSync } from "node:fs"
import test from "node:test"
import assert from "node:assert/strict"
const load = (f, names) => new Function(readFileSync(new URL(`../lib/${f}`, import.meta.url), "utf8").replace(".pragma library", "") + `;return {${names}}`)()
const M = load("Motion.js", "spring,rubber,unrubber,releaseOpens,landing,stop,TRAVEL,MODES,mode")
const L = load("Layout.js", "compute,cut,seen,names,nearest,nest,without,insert,grid,stops,tiles,listed,capsule,rail,tray,bundle,slideTo,between")
const N = load("Names.js", "clean,parse,write,set,room,remember,renumber,swap,stale,same,LONGEST,RECENT")
const I = load("IconResolver.js", "normalize,buildIndex,findInIndex,findEntry,findAgentByTitle,iconCandidates")
const area = { x: 0, y: 35, w: 1600, h: 1005 }
const win = (id, ws, x, w) => ({ id, ws, x, y: 12, w, h: 981 })
const wins = [win("a", 1, 12, 781), win("b", 1, 807, 781), win("c", 2, 12, 1576), win("d", 5, 12, 781), win("e", 5, 807, 781), win("f", 6, 12, 1576)]
const at = (view, p, cur = 5, extra = {}) => L.compute({ view, p, cur, look: cur, area, ids: [1, 2, 5, 6], wins, ...extra })
const near = (a, b, m) => assert.ok(Math.abs(a - b) < 1e-6, `${m}: ${a} vs ${b}`)

for (const view of ["grid", "strip", "spread"]) {
  test(`${view}: at rest the desktop is exactly the desktop`, () => {
    const o = at(view, 0)
    for (const w of wins.filter(w => w.ws === 5)) {
      const r = o["w" + w.id]
      near(r.x, w.x, "x"); near(r.y, 35 + w.y, "y"); near(r.k, 1, "k"); near(r.o, 1, "o")
    }
  })
  test(`${view}: nothing overlaps or leaves the screen when open`, () => {
    const o = at(view, 1), rs = wins.map(w => o["w" + w.id])
    for (const r of rs) assert.ok(r.x >= 0 && r.y >= 35 && r.x + r.nw * r.k <= 1600 && r.y + r.nh * r.k <= 1040 - 60, JSON.stringify(r))
    rs.forEach((a, i) => rs.slice(i + 1).forEach(b => assert.ok(a.x + a.nw * a.k <= b.x + .01 || b.x + b.nw * b.k <= a.x + .01 || a.y + a.nh * a.k <= b.y + .01 || b.y + b.nh * b.k <= a.y + .01)))
  })
  test(`${view}: one workspace, many workspaces, no windows`, () => {
    for (const ids of [[5], [...Array(14)].map((_, i) => i + 1)]) for (const p of [0, .5, 1, 1.05]) {
      const o = L.compute({ view, p, cur: 5, look: 5, area, ids, wins: ids.length > 1 ? wins : [] })
      for (const k in o) for (const q in o[k]) assert.ok(Number.isFinite(o[k][q]), `${k}.${q}`)
    }
  })
}
test("grid: where you land does not change what is on screen", () => {
  const a = at("grid", 1, 5), b = at("grid", 1, 1)
  for (const k in a) for (const q in a[k]) near(a[k][q], b[k][q], k + q)
})
test("spring settles without overshooting, at any frame rate", () => {
  for (const dt of [1 / 60, 1 / 120, 1 / 240, .034]) {
    let x = -1, v = M.landing(40, 1, 18), t = 0
    while (Math.abs(x) > .001 && t < 2) { [x, v] = M.spring(x, v, 18, dt); t += dt; assert.ok(x <= 1e-9, `overshoot ${x}`) }
    assert.ok(t < .6, `slow ${t}`)
  }
})
test("the edge gives, and grabbing it again does not jump", () => {
  assert.ok(M.rubber(1.6) < 1.09 && M.rubber(1.2) > 1)
  for (const x of [0, .3, 1, 1.1, 1.5]) near(M.unrubber(M.rubber(x)), x, "round trip")
})
test("real swipes from the trackpad trial do what was meant", () => {
  // [px at release, px/ms at release, should open]
  for (const [y, v, open] of [[243, 5.93, 1], [462, 11.56, 1], [410, 4.75, 1], [192, 6, 1], [248, 4.54, 1], [201, 0, 1], [-27, 0, 0], [114, .2, 1]])
    assert.equal(M.releaseOpens(M.rubber(y / M.TRAVEL.medium), v * 1000 / M.TRAVEL.medium), !!open, `${y}px at ${v}`)
})
test("motion modes: normal preserves upstream defaults, snappy opts in, invalid falls back", () => {
  assert.deepEqual(M.TRAVEL, { short: 180, medium: 260, long: 380 })
  const normal = M.mode("normal"), snappy = M.mode("snappy")
  assert.deepEqual(normal, {
    open: 17, openKey: 29, close: 32,
    land: 41, landSpeed: -6, landSlow: -1.5,
    pan: 28, lag: 22, offset: 32,
    trayUp: 23, trayDown: 32,
    snap: 24, travel: { short: 180, medium: 260, long: 380 }
  })
  assert.deepEqual(snappy, {
    open: 26, openKey: 44, close: 48,
    land: 60, landSpeed: -9, landSlow: -2.2,
    pan: 42, lag: 33, offset: 48,
    trayUp: 35, trayDown: 48,
    snap: 16, travel: { short: 120, medium: 260, long: 380 }
  })
  for (const bad of [undefined, null, "", "fast", "SNAPPY", "toString", "constructor", 123, true, {}])
    assert.deepEqual(M.mode(bad), normal, `fallback for ${String(bad)}`)
  const settle = (w, v0, dt) => {
    let x = -1, v = M.landing(v0, 1, w), t = 0
    while (Math.abs(x) > .001 && t < 2) { [x, v] = M.spring(x, v, w, dt); t += dt; assert.ok(x <= 1e-9, `overshoot ${x}`) }
    return t
  }
  for (const dt of [1 / 60, 1 / 120, 1 / 240, .034]) {
    assert.ok(settle(snappy.openKey, 0, dt) < settle(normal.openKey, 0, dt), `open faster at dt=${dt}`)
    assert.ok(settle(snappy.close, 0, dt) < settle(normal.close, 0, dt), `close faster at dt=${dt}`)
    assert.ok(settle(snappy.land, -snappy.landSpeed, dt) < settle(normal.land, -normal.landSpeed, dt), `land faster at dt=${dt}`)
  }
})
test("names", () => {
  const n = L.names([{ id: 1, cls: "foot", title: "notes · One" }, { id: 2, cls: "foot", title: "notes · Two · B" }, { id: 3, cls: "foot", title: "vim - x.c" }, { id: 4, cls: "chrome", title: "Docs - Google Chrome" }, { id: 5, cls: "x", title: "" }])
  assert.deepEqual(n, { 1: "One", 2: "Two · B", 3: "vim - x.c", 4: "Docs", 5: "x" })
  const m = L.names([{ id: 1, cls: "x", title: "Notifications / X" }, { id: 2, cls: "c", title: "me/repo: What it is - Google Chrome" }, { id: 3, cls: "f", title: "ssh: a b" }])
  assert.deepEqual([m[1], m[2], m[3]], ["Notifications", "me/repo", "ssh: a b"])
})

test("icons: normal keeps agent diamonds by default, themed removes them", () => {
  const qml = readFileSync(new URL("../Liftoff.qml", import.meta.url), "utf8")
  assert.match(qml, /property string icons: "normal"/)
  const agents = [{ id: 1, cls: "org.omarchy.agent", title: "◆ Antigravity" }, { id: 2, cls: "org.omarchy.agent", title: "◇ Codex" }]
  assert.deepEqual(L.names(agents), { 1: "◆ Antigravity", 2: "◇ Codex" })
  assert.deepEqual(L.names(agents, true), { 1: "Antigravity", 2: "Codex" })
  const space = { layout: { class: agents[0].cls, title: agents[0].title } }
  assert.equal(L.listed(space)[0].name, "◆ Antigravity")
  assert.equal(L.listed(space, true)[0].name, "Antigravity")
})

test("icons: resolves Omarchy agents, terminals, web apps, TUI entries, and fallbacks", () => {
  const entries = [
    { id: "omarchy-agent-agy", name: "Antigravity", startupClass: "org.omarchy.agy", execString: "omarchy-agent --agent agy --app-id=org.omarchy.agy", icon: "omarchy-agent-agy" },
    { id: "antigravity", name: "Antigravity", startupClass: "Antigravity", execString: "/home/user/.local/bin/antigravity %U", icon: "" },
    { id: "omarchy-terminal", name: "Terminal", startupClass: "", execString: "omarchy-launch-terminal", icon: "omarchy-terminal" },
    { id: "org.telegram.desktop", name: "Telegram", startupClass: "TelegramDesktop", execString: "Telegram -- %U", icon: "org.telegram.desktop" },
    { id: "WhatsApp", name: "WhatsApp", startupClass: "chrome-web.whatsapp.com__-Default", execString: "omarchy-launch-webapp https://web.whatsapp.com/", icon: "whatsapp" },
    { id: "custom-tui", name: "Lazygit", startupClass: "", execString: "xdg-terminal-exec --app-id=org.custom.lazygit -e lazygit", command: ["/usr/bin/lazygit"], runInTerminal: true, icon: "lazygit" },
    { id: "hidden-app", name: "Hidden", startupClass: "hidden", icon: "hidden", noDisplay: true },
    { id: "chat-a", name: "Chat", startupClass: "", icon: "chat-a" },
    { id: "chat-b", name: "Chat", startupClass: "", icon: "chat-b" },
  ]
  const index = I.buildIndex(entries)
  assert.deepEqual(I.iconCandidates(index, "org.omarchy.agent", "◆ Antigravity"), ["omarchy-agent-agy", "omarchy-agent", "agent", "omarchy", "org.omarchy.agent"])
  assert.deepEqual(I.iconCandidates(index, "org.omarchy.agent", ""), ["omarchy-agent", "agent", "omarchy", "org.omarchy.agent"])
  assert.deepEqual(I.iconCandidates(index, "org.omarchy.terminal", "Omarchy"), ["omarchy-terminal", "terminal", "omarchy", "org.omarchy.terminal"])
  assert.deepEqual(I.iconCandidates(index, "org.telegram.desktop", "Comms team – (979)"), ["org.telegram.desktop"])
  assert.deepEqual(I.iconCandidates(index, "chrome-web.whatsapp.com__chat-Default", "WhatsApp"), ["whatsapp", "chrome-web.whatsapp.com__chat-Default", "chrome-web.whatsapp.com__chat-default"])
  assert.deepEqual(I.iconCandidates(index, "org.custom.lazygit", "lazygit"), ["lazygit", "org.custom.lazygit"])
  assert.deepEqual(I.iconCandidates(index, "org.omarchy.lazygit", "lazygit"), ["lazygit", "omarchy-lazygit", "omarchy", "org.omarchy.lazygit"])
  assert.equal(I.findInIndex(index, ["hidden-app"]), null)
  assert.equal(I.findInIndex(index, ["chat"]), null)
  assert.deepEqual(I.iconCandidates(index, "unknown.app", "Unknown"), ["unknown.app"])
})
test("window tags and scratchpad keep the Claude icon when display titles are shortened", () => {
  const windows = ["one", "two"].map((title, id) => ({ id, cls: "org.omarchy.agent", title: `◆ Claude - ${title}` }))
  const index = I.buildIndex([{ id: "omarchy-agent-claude", name: "Claude", icon: "omarchy-agent-claude" }])
  const titles = L.names(windows, true)
  assert.deepEqual(titles, { 0: "one", 1: "two" })
  const root = { titles, iconFor: (...args) => I.iconCandidates(index, ...args)[0] }
  const qml = readFileSync(new URL("../Liftoff.qml", import.meta.url), "utf8")
  const bindings = [...qml.matchAll(/\b(icon|source): w \? (root\.iconFor\(w\.cls, [^\n]+?\)) :/g)]
  assert.deepEqual(bindings.map(([, property]) => property), ["icon", "source"])
  for (const [, , expression] of bindings) {
    const icon = new Function("root", "w", "modelData", `return ${expression}`)
    for (const w of windows) assert.equal(icon(root, w, w.id), "omarchy-agent-claude")
  }
})

test("Saved: Mini and Peek resolve agent icons from original titles, not shortened labels", () => {
  const leaf = { class: "org.omarchy.agent", title: "◆ Claude - one" }
  const space = { layout: { ...leaf, tabs: [{ ...leaf, title: "◆ Claude - two" }] } }
  const rows = L.listed(space, true)
  assert.deepEqual(rows.map(w => w.name), ["one", "two"])
  const index = I.buildIndex([{ id: "omarchy-agent-claude", name: "Claude", icon: "omarchy-agent-claude" }])
  const root = { iconFor: (...args) => I.iconCandidates(index, ...args)[0] }
  for (const [file, count] of [["Mini", 2], ["Peek", 1]]) {
    const qml = readFileSync(new URL(`../${file}.qml`, import.meta.url), "utf8")
    const calls = qml.match(/root\.iconFor\([^)]+\)/g)
    assert.equal(calls.length, count)
    for (const call of calls) {
      const icon = new Function("root", "tile", "line", `return ${call}`)
      assert.equal(icon(root, { modelData: { leaf } }, { modelData: rows[1] }), "omarchy-agent-claude")
    }
  }
})

test("arrow keys", () => {
  const o = at("grid", 1), r = Object.fromEntries(wins.map(w => [w.id, o["w" + w.id]]))
  assert.equal(L.nearest(r, "a", 1, 0), "b"); assert.equal(L.nearest(r, "a", -1, 0), null)
})

test("a new workspace between others renumbers as few as it can", () => {
  const at = (used, prev, next, cur = 1) => L.insert(used, prev, next, cur)
  assert.deepEqual(at([1, 2, 3], 3, Infinity), { at: 4, moves: [] })
  assert.deepEqual(at([1, 2, 5], 2, 5), { at: 3, moves: [] })
  assert.deepEqual(at([1, 2, 3, 6], 1, 2), { at: 2, moves: [[3, 4], [2, 3]] })
  assert.deepEqual(at([1, 2], 0, 1), { at: 1, moves: [[2, 3], [1, 2]] })
  assert.deepEqual(at([2, 9, 10], 10, Infinity), { at: 10, moves: [[9, 8], [10, 9]] })
  assert.deepEqual(at([11, 12, 1], 11, 12, 12), { at: 12, moves: [[12, 13]] })
  assert.equal(at([1, 2, 3, 4, 5, 6, 7, 8, 9, 10], 3, 4), null)
  for (const used of [[1, 3, 4, 7, 10], [2, 3, 8, 9, 10], [4, 5, 6, 7, 8, 9, 10]]) for (let i = 0; i <= used.length; i++) {
    const r = at(used, used[i - 1] ?? 0, used[i] ?? Infinity), now = new Set(used)
    for (const [a, b] of r.moves) { assert.ok(now.delete(a)); assert.ok(!now.has(b)); now.add(b) }
    assert.ok(!now.has(r.at) && r.at >= 1 && r.at <= 10); assert.equal([...now].filter(n => n < r.at).length, i)
  }
})

const many = n => [...Array(n)].map((_, i) => i + 1)
test("grid: at rest the desktop is the desktop, however far it was scrolled", () => {
  for (const pan of [0, 300]) {
    const o = L.compute({ view: "grid", p: 0, cur: 5, look: 5, area, ids: many(9), wins, pan })
    for (const w of wins.filter(w => w.ws === 5)) { near(o["w" + w.id].x, w.x, "x"); near(o["w" + w.id].y, 35 + w.y, "y"); near(o["w" + w.id].k, 1, "k") }
  }
})
test("grid: two rows at most, scrolled only when it does not fit, and every end in reach", () => {
  for (const area of [{ x: 0, y: 35, w: 1600, h: 1005 }, { x: 0, y: 26, w: 3440, h: 1414 }, { x: 0, y: 26, w: 1080, h: 1894 }]) for (let n = 1; n <= 10; n++) {
    const G = L.grid(area, n), at = pan => L.compute({ view: "grid", p: 1, cur: 1, look: 1, area, ids: many(n), wins: [], pan }), a = at(0), b = at(G.max)
    const all = o => Object.entries(o).filter(([k, r]) => k !== "ghost" && r.o).map(([, r]) => r)
    assert.ok(new Set(all(a).map(r => Math.round(r.y))).size <= 2, "rows"); assert.equal(G.max > 0, G.cols > 3, `${n} scroll`)
    assert.ok(Math.min(...all(a).map(r => r.x)) >= area.x); assert.ok(Math.max(...all(b).map(r => r.x + r.nw * r.k)) <= area.x + area.w + .01)
    for (const r of all(a)) assert.ok(r.y >= area.y + 25 && r.y + r.nh * r.k <= area.y + area.h - 60, `${n} height`)
    if (n < 10) { near(a.plus.nw, a.p1.nw * a.p1.k, "width"); near(a.plus.nh, a.p1.nh * a.p1.k, "height") }
  }
})
test("grid: the first six are all in sight, and stay put as more come", () => {
  const at = n => L.compute({ view: "grid", p: 1, cur: 1, look: 1, area, ids: many(n), wins: [], pan: 0 })
  const six = at(6), ten = at(10)
  for (let i = 1; i <= 6; i++) { near(six["p" + i].x, ten["p" + i].x, "x"); near(six["p" + i].y, ten["p" + i].y, "y"); assert.ok(six["p" + i].x + six["p" + i].nw * six["p" + i].k < 1600) }
  assert.ok(six.plus.x < 1600 && six.plus.x + six.plus.nw > 1600, "the + peeks in")
  near(ten.p7.y, ten.p1.y, "7 is top"); near(ten.p8.y, ten.p4.y, "8 is under it"); near(ten.p8.x, ten.p7.x, "8 is under it")
  const seven = at(7); near(seven.plus.x, seven.p7.x, "the + is under 7"); near(seven.plus.y, seven.p4.y, "the + is under 7")
})
test("ten workspaces leave no room for a +", () => {
  for (const view of ["grid", "strip"]) assert.equal(L.compute({ view, p: 1, cur: 1, look: 1, area, ids: [...Array(10)].map((_, i) => i + 1), wins: [] }).plus.o, 0)
})
test("nest: the side of the tile you are nearest to", () => {
  const a = { id: "a", x: 12, y: 10, w: 1000, h: 500 }, b = { id: "b", x: 1026, y: 10, w: 500, h: 900 }
  const at = (x, y, any = true, was) => { const s = L.nest([a, b], x, y, any, was); return s && s.onto + s.side }
  assert.equal(at(100, 260), "al"); assert.equal(at(900, 260), "ar"); assert.equal(at(512, 40), "au"); assert.equal(at(512, 480), "ad")
  assert.equal(at(1040, 460), "bl"); assert.equal(at(1276, 880), "bd")
  assert.equal(at(-50, 260), "al", "outside: the nearest"); assert.equal(at(1500, 1000).slice(0, 1), "b")
  assert.equal(at(500, 20, false), "al", "wide: only left and right"); assert.equal(at(1030, 800, false), "bd", "tall: only up and down")
  assert.equal(at(502, 262), "al"); assert.equal(at(502, 262, true, { onto: "a", side: "d" }), "ad", "holds on in the middle"); assert.equal(at(100, 260, true, { onto: "a", side: "r" }), "al")
  assert.deepEqual({ ...L.nest([a], 900, 260, true) }, { onto: "a", side: "r", x: 512, y: 10, w: 500, h: 500 })
  assert.deepEqual({ ...L.nest([a], 512, 480, true) }, { onto: "a", side: "d", x: 12, y: 260, w: 1000, h: 250 })
  assert.equal(L.nest([], 5, 5, true), null)
})
test("without: what it was split from gets the room", () => {
  const T = (id, x, y, w, h) => ({ id, x, y, w, h }), go = (l, id) => Object.fromEntries(Object.entries(L.without(l, id)).map(([k, r]) => [k, [r.x, r.y, r.w, r.h].map(Math.round)]))
  assert.deepEqual(go([T("a", 0, 0, 495, 600), T("b", 505, 0, 495, 600)], "a"), { b: [0, 0, 1000, 600] })
  const three = [T("a", 0, 0, 495, 600), T("b", 505, 0, 495, 295), T("c", 505, 305, 495, 295)]
  assert.deepEqual(go(three, "a"), { b: [0, 0, 1000, 295], c: [0, 305, 1000, 295] })
  assert.deepEqual(go(three, "b"), { a: [0, 0, 495, 600], c: [505, 0, 495, 600] })
  const row = [T("a", 0, 0, 500, 300), T("b", 500, 0, 250, 300), T("c", 750, 0, 250, 300)]
  assert.deepEqual(go(row, "c"), { a: [0, 0, 500, 300], b: [500, 0, 500, 300] }); assert.deepEqual(go(row, "a"), { b: [0, 0, 500, 300], c: [500, 0, 500, 300] })
  const four = [T("a", 0, 0, 500, 300), T("b", 500, 0, 500, 300), T("c", 0, 300, 500, 300), T("d", 500, 300, 500, 300)]
  assert.deepEqual(go(four, "a"), { b: [500, 0, 500, 300], c: [0, 0, 500, 600], d: [500, 300, 500, 300] })
  assert.deepEqual(go([T("a", 0, 0, 500, 300)], "a"), {})
  const s = L.nest([three[1], three[2]], 980, 150, true, null, L.without(three, "a")); assert.deepEqual([s.onto, s.side, ...[s.x, s.y, s.w, s.h].map(Math.round)], ["b", "r", 500, 0, 500, 295])
  assert.equal(L.nest([T("b", 0, 0, 200, 600)], 190, 300, false, null, { b: T("b", 0, 0, 1000, 600) }).side, "r", "the long side is that of then")
})
test("sideways: let go, it stops at a column; thrown, at the next one", () => {
  for (const f of [area, { x: 0, y: 26, w: 3440, h: 1414 }, { x: 0, y: 26, w: 1080, h: 1894 }]) for (const n of [6, 7, 9]) {
    const R = L.grid(f, n), s = L.stops(R)
    assert.equal(s[0], 0); assert.equal(s.at(-1), R.max)
    s.slice(1).forEach((x, i) => { if (s.length > 2) assert.ok(x - s[i] >= R.step * 0.29 && x - s[i] <= R.step * 1.31, `gaps ${s} of ${R.step}`) })
  }
  const s = [0, 400, 800, 1200]
  assert.equal(M.stop(s, 150, 0, 0.12), 0); assert.equal(M.stop(s, 250, 0, 0.12), 400)
  assert.equal(M.stop(s, 20, 500, 0.12), 400); assert.equal(M.stop(s, 790, -500, 0.12), 400); assert.equal(M.stop(s, 400, 400, 0), 800)
  assert.equal(M.stop(s, 100, 6000, 0.12), 800, "a hard one goes further"); assert.equal(M.stop(s, 1230, 900, 0.12), 1200); assert.equal(M.stop(s, -30, -900, 0.12), 0)
})

test("names of workspaces: the file, there and back", () => {
  const d = { names: { 1: "Trading", 12: "Comms" }, recent: ["Comms"] }
  assert.deepEqual(N.parse(N.write(d, "s"), "s"), d)
  assert.deepEqual(N.parse(N.write(d, "s"), "other"), { names: {}, recent: ["Comms"] }, "windows are gone after a login, what was typed is not")
  for (const bad of ["", "{", "null", "[]", '{"names":5,"recent":{}}', '{"session":"s","names":{"0":"a","x":"b","2":3,"3":"  "}}']) assert.deepEqual(N.parse(bad, "s"), { names: {}, recent: [] }, bad)
  const rockets = "🚀".repeat(N.LONGEST)
  assert.equal(N.clean(rockets + "🚀"), rockets, "as many as the command allows, none cut in half"); assert.equal(N.clean("a\ud83d"), "a"); assert.equal(N.room(rockets), rockets.length); assert.equal(N.room("abc"), N.LONGEST)
  assert.equal(N.clean("  a\n\t b  "), "a b"); assert.equal(N.clean(null), ""); assert.equal(N.clean("x".repeat(99)).length, N.LONGEST)
  assert.deepEqual(N.set({ 1: "a" }, 2, " b "), { 1: "a", 2: "b" }); assert.deepEqual(N.set({ 1: "a" }, 1, "  "), {})
  assert.deepEqual(N.remember(["a", "b"], "b"), ["b", "a"]); assert.deepEqual(N.remember(["a"], " "), ["a"]); assert.equal(N.remember([...Array(20)].map((_, i) => "n" + i), "new").length, N.RECENT)
})
test("names go where their workspace goes", () => {
  const was = { 2: "Trading", 5: "Comms" }
  assert.deepEqual(N.swap(was, 2, 5), { 2: "Comms", 5: "Trading" }); assert.deepEqual(N.swap(was, 2, 7), { 5: "Comms", 7: "Trading" }); assert.deepEqual(N.swap(was, 7, 2), { 5: "Comms", 7: "Trading" })
  assert.deepEqual(N.swap(N.swap(was, 2, 5), 2, 5), was); assert.deepEqual(was, { 2: "Trading", 5: "Comms" })
  // a new 3 between 2 and 3: 3 -> 4, 4 -> 5
  const plan = L.insert([2, 3, 4], 2, 3, 2), map = Object.fromEntries(plan.moves)
  assert.deepEqual(N.renumber({ 2: "two", 3: "three", 4: "four" }, map, [], [plan.at]), { 2: "two", 4: "three", 5: "four" })
  assert.deepEqual(N.renumber({ 2: "two", 3: "three", 4: "four" }, map, [4], [plan.at]), { 2: "two", 4: "three" }, "its only window went to the new one")
  assert.deepEqual(N.renumber({ 3: "old" }, {}, [], [3]), {}, "a new one starts without")
})
test("a name goes with the last window", () => {
  const names = { 1: "a", 2: "b", 3: "c" }
  assert.deepEqual(N.stale(names, { 1: true, 2: true, 3: true }, { 1: true, 2: true, 3: true }, {}), [])
  assert.deepEqual(N.stale(names, { 1: true }, { 1: true, 2: true }, { 2: true }), [2, 3], "cleared though you are on it, and gone")
  assert.deepEqual(N.stale(names, { 1: true, 3: true }, { 1: true, 2: true, 3: true }, { 1: true }), [], "named while empty")
})

test("a saved workspace, small: where its windows are, and what they are called", () => {
  const w = (title, more = {}) => ({ class: "foot", title, hint: "~", ...more }), box = r => [r.x, r.y, r.w, r.h]
  const two = L.tiles({ layout: { split: "h", ratio: 0.5, a: w("a"), b: w("b") }, floating: [] }, 336, 210, 4)
  assert.deepEqual(two.map(box), [[4, 4, 162, 202], [170, 4, 162, 202]])
  const s = { layout: { split: "h", ratio: 0.6, a: w("app · one"), b: { split: "v", ratio: 0.25, a: w("app · two", { tabs: [w("behind")] }), b: w("c") } }, floating: [w("over", { x: 0.9, y: 0.5, w: 0.3, h: 0.4 }), w("anywhere")] }
  const t = L.tiles(s, 336, 210, 4)
  assert.deepEqual(t.map(r => [r.leaf.title, r.floating]), [["app · one", false], ["app · two", false], ["c", false], ["over", true], ["anywhere", true]])
  for (const r of t) assert.ok(r.x >= 0 && r.y >= 0 && r.w > 0 && r.h > 0 && r.x + r.w <= 336 && r.y + r.h <= 210 && box(r).every(Number.isInteger), JSON.stringify(r))
  assert.ok(Math.abs((t[0].x + t[0].w + 2 - 4) / 328 - 0.6) < 0.01 && Math.abs((t[1].y + t[1].h + 2 - 4) / 202 - 0.25) < 0.01, "in the same proportions")
  assert.deepEqual(L.listed(s).map(x => [x.name, x.more]), [["one", 0], ["two", 1], ["behind", 0], ["c", 0], ["over", 0], ["anywhere", 0]])
  assert.deepEqual([L.tiles({ layout: null }, 100, 60, 4), L.listed({})], [[], []])
  let deep = w("x"); for (let i = 0; i < 12; i++) deep = { split: "h", ratio: 0.5, a: w("y"), b: deep }
  for (const r of L.tiles({ layout: deep }, 100, 60, 3)) assert.ok(r.w >= 1 && r.h >= 1)
})

const SIZES = [[1100, 500], [400, 900], [1576, 981], [900, 600], [300, 200], [1576, 260], [180, 700], [781, 981], [1000, 700], [640, 480], [420, 981], [1200, 675]]
const some = n => SIZES.slice(0, n).map(([w, h], i) => ({ id: "s" + i, w, h }))
const SCREENS = [[1600, 1005, 1], [1920, 1050, 1], [1366, 740, 1], [3440, 1405, 1], [2560, 1410, 1.25], [1281, 777, 1], [900, 1500, 1]]
test("scratchpad: the rail and the tray are in the middle to the pixel, whatever is in them", () => {
  for (const [w, h, z] of SCREENS) for (let n = 0; n <= 12; n++) {
    const a = { x: 0, y: 35, w, h }, unit = v => Math.max(1, Math.round(v * z)), s = L.capsule(n, unit), r = L.rail(a, s.w, unit), t = L.tray({ area: a, top: 90, wins: some(n), slide: 0, unit, none: 420 }), at = `${w}x${h} with ${n}`
    assert.equal(s.icons + s.more, n, at); assert.ok(s.icons <= 4 && s.w <= unit(116) + 2, at)
    assert.ok(Math.abs(r.sx + r.total / 2 - w / 2) <= (w % 2 ? .5 : 0), `rail ${at}: ${r.sx + r.total / 2}`); near(r.x + 10 * r.w + 9 * r.gap, r.sx + r.total, "it ends with the 10"); assert.ok(Number.isInteger(r.sx * 2) && r.line > r.sx + s.w && r.line < r.x)
    assert.ok(Math.abs(t.x + t.w / 2 - w / 2) <= (w % 2 ? .5 : 0), `tray ${at}: ${t.x + t.w / 2}`); assert.ok(t.w <= t.most && t.most <= w * 0.84 + 1 && t.x >= 0, at)
    const l = some(n).map(q => ({ ...q, ...t.cells[q.id] }))
    l.forEach((c, i) => {
      assert.ok(c.k <= 1 && c.h * c.k <= t.view.h + .5 && c.y >= t.view.y - .5 && c.y + c.h * c.k <= t.view.y + t.view.h + .5, `${at}: all of it, and never blown up`)
      if (i) assert.ok(c.x >= l[i - 1].x + l[i - 1].w * l[i - 1].k + unit(12) - .01, `${at}: none over another`)
    })
    if (n && !t.max) near((l[0].left + l[n - 1].left + t.cells["s" + (n - 1)].w) / 2, t.x + t.w / 2, "what is in it is in the middle too")
    if (t.max) assert.ok(Math.abs(t.cells["s" + (n - 1)].at + t.cells["s" + (n - 1)].w - t.view.w - t.max) <= 1, "to the last one, and no further")
  }
})
test("scratchpad: more than fit are scrolled, each of them into sight", () => {
  const unit = v => v, at = slide => L.tray({ area, top: 90, wins: some(12), slide, unit, none: 420 }), t = at(0), seen = (t, id) => { const c = t.cells[id], w = SIZES[+id.slice(1)][0] * c.k; return c.x >= t.view.x - .01 && c.x + w <= t.view.x + t.view.w + .01 }
  assert.equal(t.w, t.most); assert.ok(t.max > 0 && seen(t, "s0") && !seen(t, "s11") && !t.cells.s11.seen)
  for (let i = 0; i < 12; i++) for (const from of [0, t.max / 2, t.max]) { const to = L.slideTo(at(from), "s" + i, 44); assert.ok(to >= 0 && to <= t.max && seen(at(to), "s" + i), `s${i} from ${from}`) }
  assert.equal(L.slideTo(t, "s0", 44), 0); assert.equal(L.slideTo(at(t.max), "s11", 44), t.max); assert.equal(L.slideTo(at(0), "nope", 44), 0)
  assert.equal(L.tray({ area, top: 90, wins: some(1), slide: 300, unit, none: 420 }).slide, 0)
})
test("scratchpad: all of it on one card, none over another", () => {
  for (const [w, h] of SCREENS) for (const n of [0, 1, 2, 3, 5, 8, 12, 40]) {
    const wins = Array.from({ length: n }, (_, i) => ({ id: "s" + i, w: SIZES[i % 12][0], h: SIZES[i % 12][1] })), g = w * .025, b = L.bundle(wins, w, h, g), at = `${w}x${h} with ${n}`
    assert.equal(Object.keys(b).length, n)
    const l = wins.map(q => ({ x: b[q.id].x, y: b[q.id].y, w: q.w * b[q.id].k, h: q.h * b[q.id].k }))
    l.forEach((r, i) => {
      assert.ok(r.w > 0 && r.h > 0 && r.x >= g - .01 && r.y >= g - .01 && r.x + r.w <= w - g + .01 && r.y + r.h <= h - g + .01, `${at}: inside`)
      l.slice(0, i).forEach(o => assert.ok(r.x >= o.x + o.w + g - .01 || o.x >= r.x + r.w + g - .01 || r.y >= o.y + o.h + g - .01 || o.y >= r.y + r.h + g - .01, `${at}: apart`))
    })
  }
})
test("scratchpad: from S to the tray there is a way", () => {
  const s = { x: 500, y: 40, w: 44, h: 32 }, t = { x: 679, y: 84, w: 242, h: 200 }
  for (let i = 0; i <= 20; i++) assert.ok(L.between(s, t, 522 + (800 - 522) * i / 20, 56 + (120 - 56) * i / 20), "straight across")
  for (const [x, y] of [[480, 56], [1000, 50], [522, 200], [800, 300]]) assert.ok(!L.between(s, t, x, y), `${x},${y}`)
})

test("scrolled off its workspace: cut off there, wherever that is shown", () => {
  // ten columns, scrolled to each of them in turn, with workspaces on both sides
  for (const view of ["grid", "strip"]) for (const ids of [[4, 5, 6], [1, 2, 3, 4, 5, 6, 7, 8]]) for (let at = 0; at < 10; at++) for (const p of [0, .3, 1]) {
    const row = [...Array(10)].map((_, i) => ({ id: "s" + i, ws: 5, x: (i - at) * 794 + 12, y: 12, w: 782, h: 981 }))
    const o = L.compute({ view, p, cur: 5, look: 5, area, ids, wins: row }), q = o.p5
    let some = 0
    for (const w of row) {
      const s = L.seen(o["w" + w.id], L.cut(w, area))
      assert.ok(s.x >= q.x - .01 && s.y >= q.y - .01 && s.x + s.w <= q.x + q.nw * q.k + .01 && s.y + s.h <= q.y + q.nh * q.k + .01, JSON.stringify({ view, at, p, s, q }))
      assert.ok(s.w >= 0 && s.h >= 0)
      const there = Math.max(0, Math.min(area.w, w.x + w.w) - Math.max(0, w.x))
      near(s.w, there * q.k, "as wide as on the desktop"); if (there) some++
    }
    assert.ok(some >= 1 && some <= 3)
  }
})
test("cut off on every side, and not at all when it is all there", () => {
  const f = { w: 1600, h: 1000 }, r = { x: 100, y: 50, k: .5, nw: 400, nh: 300, o: 1 }, c = (x, y, w = 400, h = 300) => L.cut({ x, y, w, h }, f)
  assert.equal(c(0, 0), null); assert.equal(c(1200, 700), null); assert.equal(c(-1, -1), null)
  const box = (x, y) => { const s = L.seen({ ...r, x: x * .5, y: y * .5 }, c(x, y)); return [s.x, s.y, s.w, s.h] }
  assert.deepEqual(box(-100, 10), [0, 5, 150, 150]); assert.deepEqual(box(1500, 10), [750, 5, 50, 150])
  assert.deepEqual(box(10, -100), [5, 0, 200, 100]); assert.deepEqual(box(10, 900), [5, 450, 200, 50])
  // out of sight, however far: a line on that edge
  for (const far of [400, 500, 9000]) { assert.deepEqual(box(-far, 10), [0, 5, 0, 150]); assert.deepEqual(box(1200 + far, 10), [800, 5, 0, 150]) }
  for (const [x, y] of [[-9000, 10], [9000, 10], [10, 9000], [10, -9000]]) { const q = c(x, y); assert.ok(q.r - q.l === 0 || q.b - q.t === 0) }
  // wider than the screen: both sides
  const q = L.cut({ x: -200, y: 0, w: 2400, h: 1000 }, f); assert.deepEqual([q.l, q.r], [200, 1800])
})
