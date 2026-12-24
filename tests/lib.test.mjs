import { readFileSync } from "node:fs"
import test from "node:test"
import assert from "node:assert/strict"
const load = (f, names) => new Function(readFileSync(new URL(`../lib/${f}`, import.meta.url), "utf8").replace(".pragma library", "") + `;return {${names}}`)()
const M = load("Motion.js", "spring,rubber,unrubber,releaseOpens,landing,TRAVEL")
const L = load("Layout.js", "compute,names,nearest,insert,row")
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
  const n = L.names([{ id: 1, cls: "foot", title: "soma · One" }, { id: 2, cls: "foot", title: "soma · Two · B" }, { id: 3, cls: "foot", title: "vim - x.c" }, { id: 4, cls: "chrome", title: "Docs - Google Chrome" }, { id: 5, cls: "x", title: "" }])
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

test("row: at rest the desktop is the desktop, however far it was scrolled", () => {
  for (const pan of [0, 300, 900]) {
    const o = at("row", 0, 5, { pan })
    for (const w of wins.filter(w => w.ws === 5)) { near(o["w" + w.id].x, w.x, "x"); near(o["w" + w.id].y, 35 + w.y, "y"); near(o["w" + w.id].k, 1, "k") }
  }
})
test("row: every end can be reached, and the + is as large as a workspace", () => {
  const R = L.row(area, 4), a = at("row", 1, 5, { pan: 0 }), b = at("row", 1, 5, { pan: R.max })
  assert.ok(R.max > 0 && a.p1.x >= 0); assert.ok(b.plus.x + b.plus.nw <= 1600)
  near(a.plus.nw, a.p1.nw * a.p1.k, "width"); near(a.plus.nh, a.p1.nh * a.p1.k, "height"); near(a.plus.y, a.p1.y, "level")
  assert.equal(L.row(area, 1).max, 0)
})
test("ten workspaces leave no room for a +", () => {
  for (const view of ["row", "grid", "strip"]) assert.equal(L.compute({ view, p: 1, cur: 1, look: 1, area, ids: [...Array(10)].map((_, i) => i + 1), wins: [] }).plus.o, 0)
})
