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

// Motion presets for "motion" in liftoff.json: "normal" keeps the default feel,
// "snappy" uses faster springs, a tighter snap threshold and shorter short travel.
var MODES = {
  normal: {
    open: 17, openKey: 29, close: 32,
    land: 41, landSpeed: -6, landSlow: -1.5,
    pan: 28, lag: 22, offset: 32,
    trayUp: 23, trayDown: 32,
    snap: 24, travel: TRAVEL
  },
  snappy: {
    open: 26, openKey: 44, close: 48,
    land: 60, landSpeed: -9, landSlow: -2.2,
    pan: 42, lag: 33, offset: 48,
    trayUp: 35, trayDown: 48,
    snap: 16, travel: { short: 120, medium: 260, long: 380 }
  }
}
function mode(name) { return name === "snappy" ? MODES.snappy : MODES.normal }

// Where a release is heading decides, not where it happened.
function releaseOpens(p, v) { return p + clampSpeed(v) * 0.11 > 0.5 }
function clampSpeed(v) { return Math.max(-7, Math.min(7, v)) }

// A speed that cannot carry the spring past its target.
function landing(v, gap, w) {
  if (v * gap <= 0) return v
  return Math.sign(v) * Math.min(Math.abs(v), Math.abs(gap) * w)
}

// Which of these places something goes to when it is let go at `at` with speed v:
// the nearest to where it was heading. Thrown, it always goes on to the next one.
function stop(places, at, v, ahead) {
  var on = Math.abs(v) < 150 ? [] : places.filter(function(x) { return (x - at) * v > Math.abs(v) }), aim = at + v * ahead
  return (on.length ? on : places).reduce(function(a, b) { return Math.abs(b - aim) < Math.abs(a - aim) ? b : a })
}
