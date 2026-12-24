.pragma library

// Critically damped spring towards 0: quick, never bounces, and exact at any
// refresh rate. Returns [position, velocity].
function spring(x, v, w, dt) {
  var e = Math.exp(-w * dt), c = v + w * x
  return [(x + c * dt) * e, (v - w * c * dt) * e]
}

// Past the end the overview gives a little instead of stopping dead.
var GIVE = 0.09
function rubber(raw) {
  if (raw <= 0) return 0
  return raw > 1 ? 1 + GIVE * (1 - 1 / ((raw - 1) * 0.55 / GIVE + 1)) : raw
}
function unrubber(p) {
  if (p <= 1) return Math.max(0, p)
  return 1 + (1 / (1 - Math.min(0.98, (p - 1) / GIVE)) - 1) * GIVE / 0.55
}

// How far fingers travel for the whole move, in trackpad pixels. Measured
// swipes run 200 to 460 px, slow ones shortest.
var TRAVEL = { short: 180, medium: 260, long: 380 }

// Where a release is heading decides, not where it happened.
function releaseOpens(p, v) { return p + clampSpeed(v) * 0.11 > 0.5 }
function clampSpeed(v) { return Math.max(-7, Math.min(7, v)) }

// A speed that cannot carry the spring past its target.
function landing(v, gap, w) {
  if (v * gap <= 0) return v
  return Math.sign(v) * Math.min(Math.abs(v), Math.abs(gap) * w)
}
