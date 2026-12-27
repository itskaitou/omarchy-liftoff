import { readFileSync } from "node:fs"
import test from "node:test"
import assert from "node:assert/strict"
const load = (f, names) => new Function(readFileSync(new URL(`../lib/${f}`, import.meta.url), "utf8").replace(".pragma library", "") + `;return {${names}}`)()
const M = load("Motion.js", "spring,rubber,unrubber,releaseOpens,landing,stop,TRAVEL")
const L = load("Layout.js", "compute,names,nearest,nest,without,insert,grid,stops,tiles,listed")
const N = load("Names.js", "clean,parse,write,set,room,remember,renumber,swap,stale,same,LONGEST,RECENT")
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
test("names", () => {
  const n = L.names([{ id: 1, cls: "foot", title: "notes · One" }, { id: 2, cls: "foot", title: "notes · Two · B" }, { id: 3, cls: "foot", title: "vim - x.c" }, { id: 4, cls: "chrome", title: "Docs - Google Chrome" }, { id: 5, cls: "x", title: "" }])
  assert.deepEqual(n, { 1: "One", 2: "Two · B", 3: "vim - x.c", 4: "Docs", 5: "x" })
  const m = L.names([{ id: 1, cls: "x", title: "Notifications / X" }, { id: 2, cls: "c", title: "me/repo: What it is - Google Chrome" }, { id: 3, cls: "f", title: "ssh: a b" }])
  assert.deepEqual([m[1], m[2], m[3]], ["Notifications", "me/repo", "ssh: a b"])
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
