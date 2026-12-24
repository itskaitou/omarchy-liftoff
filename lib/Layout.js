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

var MOST = 10 // workspaces on a monitor; after that there is no + to offer
function cells(n) { return n < MOST ? n + 1 : n }

// One long row, scrolled sideways by up to max.
function row(f, n) {
  var pad = Math.min(36, f.w * 0.035), g = Math.min(26, f.w * 0.025), lab = 30, m = cells(n), W = f.w - 2 * pad
  var s = Math.min(0.56, Math.max(0.36, (W - g * (m - 1)) / m / f.w)), w = f.w * s, h = f.h * s, total = m * w + (m - 1) * g
  return { s: s, w: w, h: h, step: w + g, x: f.x + pad + Math.max(0, (W - total) / 2), y: f.y + lab + (f.h - FOOT - lab - h) / 2, max: Math.max(0, total - W), view: W }
}

function compute(d) {
  var f = d.area, n = d.ids, p = d.p, cur = d.cur, out = {}, over = {}, home = {}, s = 1
  var pad = Math.min(36, f.w * 0.035)
  var A = { x: f.x + pad, y: f.y + pad * 0.7, w: f.w - 2 * pad, h: f.h - pad * 0.7 - FOOT }
  out.plus = { x: 0, y: 0, k: 1, nw: 0, nh: 0, o: 0 }
  out.ghost = { x: 0, y: 0, k: 1, nw: 0, nh: 0, o: 0 }

  if (d.view === "row") {
    var R = row(f, n.length), px = R.x - (d.pan || 0)
    s = R.s
    n.forEach(function(id, i) { over[id] = { x: px + i * R.step, y: R.y, k: s } })
    var c0 = over[cur]
    n.forEach(function(id) { home[id] = { x: f.x + (over[id].x - c0.x) / s, y: f.y, k: 1 } })
    if (n.length < MOST) out.plus = { x: px + n.length * R.step, y: R.y, k: 1, nw: R.w, nh: R.h, o: 1 }
  } else if (d.view === "grid") {
    var g = Math.min(26, f.w * 0.025), lab = 30, m = cells(n.length)
    var best = { s: 0, c: 1, r: 1 }
    for (var c = 1; c <= m; c++) {
      var r = Math.ceil(m / c)
      var z = Math.min((A.w - g * (c - 1)) / c / f.w, ((A.h - g * (r - 1)) / r - lab) / f.h)
      if (z > best.s) best = { s: z, c: c, r: r }
    }
    // One or two workspaces would barely shrink otherwise.
    s = Math.min(best.s, 0.62)
    var sw = f.w * s, sh = f.h * s, tw = best.c * sw + (best.c - 1) * g, th = best.r * (sh + lab) + (best.r - 1) * g
    var x0 = A.x + (A.w - tw) / 2, y0 = A.y + (A.h - th) / 2
    var cell = function(i) { return { x: x0 + (i % best.c) * (sw + g), y: y0 + lab + Math.floor(i / best.c) * (sh + lab + g), k: s } }
    n.forEach(function(id, i) { over[id] = cell(i) })
    var o = over[cur]
    n.forEach(function(id) { home[id] = { x: f.x + (over[id].x - o.x) / s, y: f.y + (over[id].y - o.y) / s, k: 1 } })
    if (n.length < MOST) { var e = cell(n.length); out.plus = { x: e.x, y: e.y, k: 1, nw: sw, nh: sh, o: 1 } }
  } else if (d.view === "strip") {
    var sg = Math.min(16, f.w * 0.02), slab = 28, m = n.length, more = cells(m) - m
    var w1 = Math.min(clamp(f.h * 0.15, 40, 140) * f.w / f.h, (A.w - sg * m) / (m + more)), k1 = w1 / f.w, h1 = f.h * k1, p1 = w1 * more
    var sx = A.x + (A.w - m * (w1 + sg) - p1) / 2, sy = f.y + 12 + slab, top = sy + h1 + 22 + slab, bh = f.y + f.h - FOOT - top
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

// Titles in a set often repeat a leading "app · ". Shown side by side that is
// noise, so a lead shared by two or more windows of one app is dropped, and so
// is a browser's name off the end.
function names(wins) {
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
    out[w.id] = t.trim() || w.cls
  })
  return out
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
