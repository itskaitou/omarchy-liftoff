.pragma library

// Where everything goes. Pure geometry: no QML, no Hyprland.
//
// in:  { view, p, cur, look, pan, area: {x,y,w,h}, ids: [workspace ids],
//        wins: [{ id, ws, x, y, w, h }] }   window rects are relative to area
// out: { "p<ws>", "w<win>", plus, ghost } -> { x, y, k, nw, nh, o }
//      x,y on screen, k scale, nw,nh unscaled size, o opacity
//
// p is 0 on the desktop and 1 in the overview.

function lerp(a, b, t) { return a + (b - a) * t }
function clamp(x, a, b) { return Math.min(b, Math.max(a, x)) }
function mix(a, b, t) {
  var ao = a.o === undefined ? 1 : a.o, bo = b.o === undefined ? 1 : b.o
  return { x: lerp(a.x, b.x, t), y: lerp(a.y, b.y, t), k: lerp(a.k, b.k, t), o: clamp(lerp(ao, bo, t), 0, 1) }
}

// Equal travel gives equal relative zoom, so pulling back has an even speed.
function zoom(p, s) { return Math.abs(s - 1) < 0.001 ? p : (Math.pow(s, p) - 1) / (s - 1) }

var FOOT = 66 // room for the search line
var TOP = 42  // and for the row of numbers

var MOST = 10 // workspaces on a monitor; after that there is no + to offer
function cells(n) { return n < MOST ? n + 1 : n }

// At most two rows, so everything stays large enough to tell apart. After three
// over three it goes on to the right, filling one column after the other, so the
// first six stay where they are and no hole is left; it is scrolled sideways, by up
// to max, with what follows peeking in.
function spot(G, i) {
  var c = Math.min(3, G.cols)
  return i < 6 ? { c: i % c, r: Math.floor(i / c) } : { c: 3 + Math.floor((i - 6) / 2), r: i % 2 }
}
function grid(f, n) {
  var pad = Math.min(36, f.w * 0.035), g = Math.min(26, f.w * 0.025), lab = 30, m = cells(n), W = f.w - 2 * pad, H = f.h - TOP - pad * 0.7 - FOOT
  var fit = function(c, r) { return Math.min((W - g * (c - 1)) / c / f.w, ((H - g * (r - 1)) / r - lab) / f.h) }
  var c = m > 6 ? Math.ceil(m / 2) : Math.ceil(m / 2), r = m > 1 ? 2 : 1
  if (m <= 3 && fit(m, 1) >= fit(c, r)) { c = m; r = 1 }
  // One or two workspaces would barely shrink otherwise.
  var s = Math.min(fit(c, r), 0.62)
  if (c > 3) s = Math.max(s, Math.min((W - g * 3) / 3.3 / f.w, fit(1, 2)))
  var w = f.w * s, h = f.h * s, tw = c * w + (c - 1) * g, th = r * (h + lab) + (r - 1) * g
  return { s: s, w: w, h: h, cols: c, step: w + g, down: h + lab + g, view: W, max: Math.max(0, tw - W),
    x: f.x + pad + Math.max(0, (W - tw) / 2), y: f.y + TOP + pad * 0.7 + (H - th) / 2 + lab }
}
// Where a grid wider than the screen comes to rest: with a column in the middle, or at an end.
function stops(R) {
  var o = [0]
  for (var c = 0; c < R.cols; c++) {
    var x = c * R.step + R.w / 2 - R.view / 2
    if (x > R.step * 0.3 && x < R.max - R.step * 0.3) o.push(x)
  }
  if (R.max > 0) o.push(R.max)
  return o
}

function compute(d) {
  var f = d.area, n = d.ids, p = d.p, cur = d.cur, out = {}, over = {}, home = {}, s = 1
  var pad = Math.min(36, f.w * 0.035)
  var A = { x: f.x + pad, y: f.y + TOP + pad * 0.7, w: f.w - 2 * pad, h: f.h - TOP - pad * 0.7 - FOOT }
  out.plus = { x: 0, y: 0, k: 1, nw: 0, nh: 0, o: 0 }
  out.ghost = { x: 0, y: 0, k: 1, nw: 0, nh: 0, o: 0 }

  if (d.view === "grid") {
    var G = grid(f, n.length)
    var cell = function(i) { return { x: G.x - (d.pan || 0) + spot(G, i).c * G.step, y: G.y + spot(G, i).r * G.down, k: G.s } }
    s = G.s
    n.forEach(function(id, i) { over[id] = cell(i) })
    var o = over[cur]
    n.forEach(function(id) { home[id] = { x: f.x + (over[id].x - o.x) / s, y: f.y + (over[id].y - o.y) / s, k: 1 } })
    if (n.length < MOST) { var e = cell(n.length); out.plus = { x: e.x, y: e.y, k: 1, nw: G.w, nh: G.h, o: 1 } }
  } else if (d.view === "strip") {
    var sg = Math.min(16, f.w * 0.02), slab = 28, m = n.length, more = cells(m) - m
    var w1 = Math.min(clamp(f.h * 0.15, 40, 140) * f.w / f.h, (A.w - sg * m) / (m + more)), k1 = w1 / f.w, h1 = f.h * k1, p1 = w1 * more
    var sx = A.x + (A.w - m * (w1 + sg) - p1) / 2, sy = f.y + TOP + 12 + slab, top = sy + h1 + 22 + slab, bh = f.y + f.h - FOOT - top
    s = Math.min(bh / f.h, A.w / f.w)
    var big = { x: f.x + (f.w - f.w * s) / 2, y: top + (bh - f.h * s) / 2, k: s }
    n.forEach(function(id, i) {
      var t = { x: sx + i * (w1 + sg), y: sy, k: k1 }
      if (id === d.look) {
        over[id] = big
        out.ghost = { x: t.x, y: t.y, k: 1, nw: w1, nh: h1, o: 1 }
      } else over[id] = t
      home[id] = id === cur ? { x: f.x, y: f.y, k: 1 }
        : id === d.look ? { x: big.x, y: big.y, k: big.k, o: 0 }
        : { x: t.x, y: t.y - (top - f.y) * 0.6, k: t.k, o: 0 }
    })
    out.plus = { x: sx + m * (w1 + sg), y: sy, k: 1, nw: p1, nh: h1, o: more }
  } else {
    n.forEach(function(id) {
      home[id] = { x: f.x, y: f.y, k: 1, o: id === cur ? 1 : 0 }
      over[id] = { x: f.x, y: f.y, k: 1, o: 0 }
    })
  }

  var u = zoom(p, s)
  n.forEach(function(id) {
    var q = mix(home[id], over[id], u)
    q.nw = f.w; q.nh = f.h
    out["p" + id] = q
  })

  var S = d.view === "spread" ? spread(d, A) : null
  d.wins.forEach(function(w) {
    var q = out["p" + w.ws], r
    if (!q) return
    if (S) {
      var to = S[w.id], mine = w.ws === cur, cx = f.x + f.w / 2, cy = f.y + f.h / 2
      var from = mine ? { x: f.x + w.x, y: f.y + w.y, k: 1 }
        : { x: cx + (to.x - cx) * 1.18, y: cy + (to.y - cy) * 1.18, k: to.k * 1.18 }
      r = mix(from, to, mine ? zoom(p, to.k) : p)
      r.o = mine ? 1 : clamp((p - 0.25) / 0.5, 0, 1)
    } else r = { x: q.x + w.x * q.k, y: q.y + w.y * q.k, k: q.k, o: q.o }
    r.nw = w.w; r.nh = w.h
    out["w" + w.id] = r
  })
  return out
}

// Every window as large as it can be, in rows, in workspace order.
function spread(d, A) {
  var S = {}, g = Math.min(28, d.area.w * 0.025), lab = 34
  var order = d.wins.filter(function(w) { return d.ids.indexOf(w.ws) !== -1 })
    .slice().sort(function(a, b) { return a.ws - b.ws || a.x - b.x || a.y - b.y })
  if (!order.length) return S
  var asp = order.map(function(w) { return w.w / w.h }), total = asp.reduce(function(a, b) { return a + b }, 0)
  var best = { h: 0, rows: [] }
  for (var r = 1; r <= order.length; r++) {
    var rows = [], i = 0, rem = total
    for (var k = 0; k < r && i < asp.length; k++) {
      var goal = rem / (r - k), row = [], z = 0
      while (i < asp.length && (!row.length || k === r - 1 || z + asp[i] / 2 <= goal)) { z += asp[i]; row.push(i++) }
      rows.push({ row: row, s: z })
      rem -= z
    }
    var h = Math.min.apply(null, [(A.h - g * (rows.length - 1)) / rows.length - lab]
      .concat(rows.map(function(x) { return (A.w - g * (x.row.length - 1)) / x.s })))
    if (h > best.h) best = { h: h, rows: rows }
  }
  best.h = Math.min(best.h, A.h * 0.62)
  var y = A.y + (A.h - best.rows.length * (best.h + lab) - (best.rows.length - 1) * g) / 2
  best.rows.forEach(function(q) {
    var x = A.x + (A.w - q.s * best.h - g * (q.row.length - 1)) / 2
    q.row.forEach(function(j) {
      S[order[j].id] = { x: x, y: y, k: best.h / order[j].h }
      x += asp[j] * best.h + g
    })
    y += best.h + lab + g
  })
  return S
}

// What is to be seen of a window on a workspace of f.w by f.h. In a scrolling layout most of them can
// be off its side, and small they would lie on the workspaces beside it. Null for one that is all there,
// or else the edges it is cut off at, in its own pixels: { l, t, r, b }. Where it is not cut, its outline
// and shadow have room. Out of sight altogether, l is r or t is b.
var ROOM = 200
function cut(w, f) {
  var l = w.x < -1, t = w.y < -1, r = w.x + w.w > f.w + 1, b = w.y + w.h > f.h + 1
  if (!l && !t && !r && !b) return null
  var c = { l: l ? -w.x : -ROOM, t: t ? -w.y : -ROOM, r: r ? f.w - w.x : w.w + ROOM, b: b ? f.h - w.y : w.h + ROOM }
  if (l) c.r = Math.max(c.l, c.r); else c.l = Math.min(c.l, c.r)
  if (t) c.b = Math.max(c.t, c.b); else c.t = Math.min(c.t, c.b)
  return c
}
// That part of it, where it is shown as r. Of one out of sight that is a line, on the edge it is behind.
function seen(r, c) {
  var x = 0, y = 0, X = r.nw, Y = r.nh
  if (c) { x = clamp(0, c.l, c.r); X = clamp(r.nw, c.l, c.r); y = clamp(0, c.t, c.b); Y = clamp(r.nh, c.t, c.b) }
  return { x: r.x + x * r.k, y: r.y + y * r.k, w: (X - x) * r.k, h: (Y - y) * r.k, o: r.o }
}

// A number for a new workspace between two others (0 and Infinity at the ends),
// and which ones have to make room: as few as possible, and in an order in which
// every number is free by the time it is needed. Omarchy gives a monitor ten.
function insert(used, prev, next, cur) {
  var lo = Math.floor((cur - 1) / 10) * 10 + 1, hi = lo + 9, n, moves = []
  var free = function(i) { return used.indexOf(i) === -1 }
  for (n = Math.max(prev + 1, lo); n < next && n <= hi; n++) if (free(n)) return { at: n, moves: moves }
  for (n = next; n <= hi; n++) if (free(n)) {
    for (; n > next; n--) moves.push([n - 1, n])
    return { at: next, moves: moves }
  }
  for (n = prev; n >= lo; n--) if (free(n)) {
    for (; n < prev; n++) moves.push([n + 1, n])
    return { at: prev, moves: moves }
  }
  return null
}

// Dropped at x, y among these tiles: which one it shares with, the side of it that
// it takes, and that half. The nearest edge decides, as a share of the tile, so the
// diagonals divide it in four; was, the answer before, holds on a little longer.
// Unless any, a tile is only ever split across its longer side. after has the tiles
// as they will be by then, if that is not where they are.
function nest(tiles, x, y, any, was, after) {
  var best = null, bd = Infinity
  tiles.forEach(function(t) {
    var dx = Math.max(t.x - x, 0, x - t.x - t.w), dy = Math.max(t.y - y, 0, y - t.y - t.h), d = dx * dx + dy * dy
    if (d < bd) { bd = d; best = t }
  })
  if (!best) return null
  var t = best, u = clamp((x - t.x) / t.w, 0, 1), v = clamp((y - t.y) / t.h, 0, 1), far = { l: u, r: 1 - u, u: v, d: 1 - v }, side = ""
  if (was && was.onto === t.id) far[was.side] -= 0.05
  t = after && after[t.id] || t
  ;(any ? ["l", "r", "u", "d"] : t.w > t.h ? ["l", "r"] : ["u", "d"]).forEach(function(s) { if (!side || far[s] < far[side]) side = s })
  var across = side === "l" || side === "r", w = across ? t.w / 2 : t.w, h = across ? t.h : t.h / 2
  return { onto: best.id, side: side, x: t.x + (side === "r" ? w : 0), y: t.y + (side === "d" ? h : 0), w: w, h: h }
}

// The tiles once one of them is taken out: what it was split from gets the room.
// Hyprland does not say how it split them, so that is worked out from where they
// are: halved again and again, at the gap nearest the middle.
function without(tiles, id) {
  var out = {}
  var hull = function(l) {
    var x = Math.min.apply(null, l.map(function(t) { return t.x })), y = Math.min.apply(null, l.map(function(t) { return t.y }))
    return { x: x, y: y, w: Math.max.apply(null, l.map(function(t) { return t.x + t.w })) - x, h: Math.max.apply(null, l.map(function(t) { return t.y + t.h })) - y }
  }
  var halves = function(l, b) {
    var best = null
    ;[["x", "w"], ["y", "h"]].forEach(function(a) {
      l.forEach(function(t) {
        var at = t[a[0]], first = l.filter(function(q) { return q[a[0]] + q[a[1]] <= at + 1 }), rest = l.filter(function(q) { return q[a[0]] >= at - 1 })
        if (!first.length || first.length + rest.length !== l.length) return
        // Of two just as good, the one across the longer side.
        var off = Math.abs((at - b[a[0]]) / b[a[1]] - 0.5) + (b[a[1]] < Math.max(b.w, b.h) ? 0.02 : 0)
        if (!best || off < best.off) best = { off: off, parts: [first, rest] }
      })
    })
    return best && best.parts
  }
  tiles.forEach(function(t) { if (t.id !== id) out[t.id] = { x: t.x, y: t.y, w: t.w, h: t.h } })
  for (var l = tiles; l.length > 1;) {
    var b = hull(l), two = halves(l, b)
    if (!two) return out
    var has = two[0].some(function(t) { return t.id === id }) ? 0 : 1, other = two[1 - has]
    if (two[has].length === 1) {
      var o = hull(other), kx = b.w / o.w, ky = b.h / o.h
      other.forEach(function(t) { out[t.id] = { x: b.x + (t.x - o.x) * kx, y: b.y + (t.y - o.y) * ky, w: t.w * kx, h: t.h * ky } })
      return out
    }
    l = two[has]
  }
  return out
}

// Titles in a set often repeat a leading "app · ". Shown side by side that is
// noise, so a lead shared by two or more windows of one app is dropped, and so
// is a browser's name off the end.
function names(wins, themed) {
  var leads = {}
  wins.forEach(function(w) {
    var m = /^(.{1,24}?) [·|—–-] ./.exec(w.title)
    if (m) { var k = w.cls + "\n" + m[1]; leads[k] = (leads[k] || 0) + 1 }
  })
  var out = {}
  wins.forEach(function(w) {
    var t = w.title, m = /^(.{1,24}?) [·|—–-] (?=.)/.exec(t)
    if (m && leads[w.cls + "\n" + m[1]] > 1) t = t.slice(m[0].length)
    t = t.replace(/ [—–-] (Google Chrome|Chromium|Brave|Mozilla Firefox|Firefox|Vivaldi|Microsoft Edge)$/, "")
    t = t.replace(/ \/ X$/, "").replace(/^([\w.-]+\/[\w.-]+): .+$/, "$1")
    if (themed) t = t.replace(/^[◆◇]\s+/, "")
    out[w.id] = t.trim() || w.cls
  })
  return out
}

// A saved workspace in w by h: where its windows are, { x, y, w, h, floating, leaf }, the
// tiles first. In whole pixels, with a gap between them and around.
function tiles(space, w, h, gap) {
  var out = []
  var put = function(n, x, y, W, H) {
    if (!n) return
    if (!n.split) { out.push({ x: x, y: y, w: W, h: H, floating: false, leaf: n }); return }
    var across = n.split === "h", all = across ? W : H, a = clamp(Math.round(all * n.ratio - gap / 2), 1, Math.max(1, all - gap - 1)), b = Math.max(1, all - gap - a)
    put(n.a, x, y, across ? a : W, across ? H : a)
    put(n.b, across ? x + a + gap : x, across ? y : y + a + gap, across ? b : W, across ? H : b)
  }
  put(space.layout, gap, gap, w - 2 * gap, h - 2 * gap)
  ;(space.floating || []).forEach(function(f) {
    var share = function(v, other) { return typeof v === "number" ? v : other }
    var W = Math.round(clamp(share(f.w, 0.5), 0.08, 1) * w), H = Math.round(clamp(share(f.h, 0.5), 0.08, 1) * h)
    out.push({ x: clamp(Math.round(share(f.x, 0.25) * w), 0, w - W), y: clamp(Math.round(share(f.y, 0.25) * h), 0, h - H), w: W, h: H, floating: true, leaf: f })
  })
  return out
}
// Every window in it, those behind others in a group too, named as in the overview:
// { cls, name, hint, more: how many are behind it }
function listed(space, themed) {
  var l = []
  tiles(space, 100, 100, 0).forEach(function(t) {
    var behind = t.leaf.tabs || []
    ;[t.leaf].concat(behind).forEach(function(w, i) { l.push({ id: l.length, cls: w.class, title: w.title, hint: w.hint || "", more: i ? 0 : behind.length }) })
  })
  var called = names(l, themed)
  return l.map(function(w) { return { cls: w.cls, title: w.title, name: called[w.id], hint: w.hint, more: w.more } })
}

// The nearest item in a direction, for the arrow keys.
function nearest(rects, from, dx, dy) {
  var c = rects[from], best = null, bd = Infinity
  if (!c) return null
  var mx = c.x + c.nw * c.k / 2, my = c.y + c.nh * c.k / 2
  for (var id in rects) {
    if (id === from) continue
    var r = rects[id], x = r.x + r.nw * r.k / 2 - mx, y = r.y + r.nh * r.k / 2 - my
    var along = x * dx + y * dy, across = Math.abs(x * dy) + Math.abs(y * dx)
    if (along < 8 || (dx && across > along)) continue
    if (along + across * 2 < bd) { bd = along + across * 2; best = id }
  }
  return best
}

// ---- the scratchpad: S at the left end of the numbers, and the tray that unfolds under them
var TUCKED = -1 // what its windows have for a workspace: it has no number

// S with the icons of what is in it: up to four, or three and how many more there are, so
// that it never gets wider than that. unit scales a length. Widths are even, see rail().
var ICONS = 4
function capsule(n, unit) {
  var icons = n > ICONS ? ICONS - 1 : n, more = n - icons, side = 15, left = 26, step = 20
  var w = !n ? 44 : left + icons * step + (more ? 26 : 0) + (more ? 2 : 4)
  return { w: 2 * Math.round(unit(w) / 2), h: unit(32), icons: icons, more: more, side: unit(side), left: unit(left), step: unit(step) }
}
// All of it together is in the middle, whatever is in S: sx is where S begins, x the first number.
function rail(area, s, unit) {
  var w = unit(44), g = unit(3), numbers = 10 * w + 9 * g, apart = unit(13), total = s + apart + numbers
  if (Math.round(area.w - total) % 2) { apart++; total++ } // on whole pixels
  var sx = area.x + (area.w - total) / 2
  return { sx: sx, sw: s, total: total, x: sx + s + apart, line: sx + s + Math.floor(apart / 2), y: area.y + 14, w: w, h: unit(32), gap: g }
}

// The tray: as wide as what is in it, in the middle of the screen, and never wider than `most`. After that
// its windows are scrolled sideways, by up to max. They all get one height; one that is very wide gets
// less of it, a small one is not blown up, and a narrow one keeps room for its name.
// d: { area, top, wins: [{ id, w, h }], slide, unit, none: how wide it is with nothing in it }
function tray(d) {
  var a = d.area, u = d.unit, pad = u(16), gap = u(12), head = u(38), foot = u(16), most = Math.round(a.w * 0.84)
  var H = Math.min(u(150), Math.round(a.h * 0.24)), W = Math.round(H * 2.4), narrow = u(88), n = d.wins.length, cells = {}, total = 0, high = 0
  var l = d.wins.map(function(w) {
    var k = Math.min(1, H / w.h, W / w.w), c = { id: w.id, k: k, w: Math.max(narrow, w.w * k), iw: w.w * k, ih: w.h * k, at: total }
    total += c.w + gap
    high = Math.max(high, c.ih)
    return c
  })
  total = Math.max(0, total - gap)
  high = Math.round(high)
  var inner = n ? Math.min(most - 2 * pad, Math.max(total, u(210))) : Math.min(most - 2 * pad, d.none), w = Math.ceil(inner + 2 * pad)
  if ((Math.round(a.w) - w) % 2) w += w < most ? 1 : -1
  inner = w - 2 * pad
  var x = a.x + (a.w - w) / 2, max = Math.max(0, Math.ceil(total - inner - 0.01)), slide = max ? d.slide : 0, from = x + pad + (max ? 0 : (inner - total) / 2) - slide
  var view = { x: x + pad, y: d.top + head, w: inner, h: high }
  l.forEach(function(c) {
    var left = from + c.at
    cells[c.id] = { x: left + (c.w - c.iw) / 2, y: view.y + (high - c.ih) / 2, k: c.k, left: left, w: c.w, at: c.at, seen: left + c.w > view.x && left < view.x + view.w }
  })
  return { x: x, y: d.top, w: w, h: n ? head + high + foot : u(74), view: view, cells: cells, total: total, max: max, slide: slide, most: most }
}
// All of them on one card of w by h, in as many columns as makes them largest.
function bundle(wins, w, h, gap) {
  var n = wins.length, best = null, out = {}
  for (var c = 1; c <= n; c++) {
    var rows = Math.ceil(n / c), cw = (w - (c + 1) * gap) / c, ch = (h - (rows + 1) * gap) / rows, size = 0
    if (cw <= 0 || ch <= 0) continue
    wins.forEach(function(v) { var k = Math.min(1, cw / v.w, ch / v.h); size += k * k * v.w * v.h })
    if (!best || size > best.size * 1.001) best = { size: size, c: c, cw: cw, ch: ch }
  }
  wins.forEach(function(v, i) {
    var b = best || { c: 1, cw: w, ch: h }, k = Math.min(1, b.cw / v.w, b.ch / v.h), row = Math.floor(i / b.c), last = Math.min(b.c, n - row * b.c)
    var left = (w - last * b.cw - (last - 1) * gap) / 2 + (i % b.c) * (b.cw + gap)
    out[v.id] = { x: left + (b.cw - v.w * k) / 2, y: gap + row * (b.ch + gap) + (b.ch - v.h * k) / 2, k: k }
  })
  return out
}
// How far to scroll for one of them to be in sight, with a bit of the next one.
function slideTo(T, id, room) {
  var c = T.cells[id]
  if (!c || !T.max) return 0
  return clamp(T.slide, clamp(c.at + c.w + room - T.view.w, 0, T.max), clamp(c.at - room, 0, T.max))
}

// Whether a point is on the way from one rectangle to the other: in the smallest convex shape around both.
function between(a, b, x, y) {
  var pts = []
  ;[a, b].forEach(function(r) { pts.push([r.x, r.y], [r.x + r.w, r.y], [r.x, r.y + r.h], [r.x + r.w, r.y + r.h]) })
  pts.sort(function(p, q) { return p[0] - q[0] || p[1] - q[1] })
  var turn = function(o, p, q) { return (p[0] - o[0]) * (q[1] - o[1]) - (p[1] - o[1]) * (q[0] - o[0]) }
  var half = function(l) { return l.reduce(function(h, p) { while (h.length > 1 && turn(h[h.length - 2], h[h.length - 1], p) <= 0) h.pop(); h.push(p); return h }, []).slice(0, -1) }
  var hull = half(pts).concat(half(pts.slice().reverse()))
  return hull.every(function(p, i) { return turn(p, hull[(i + 1) % hull.length], [x, y]) >= 0 })
}
