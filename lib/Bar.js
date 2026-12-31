.pragma library
// How Omarchy's bar is drawn, so the numbers along the top can look the same.

// "opaque", "glassy" (see-through, over a blur) or "none", as the bar itself reads its
// config. Without one there is nothing to go by, and a solid one can always be read.
function look(config) {
  if (!config || typeof config !== "object" || Array.isArray(config)) return "opaque"
  var says = config.background || (config.transparent === false ? "opaque" : "none")
  return says === "none" || says === "glassy" ? says : "opaque"
}

// Colors are { r, g, b, a }, each from 0 to 1.
// What the bar lays over what is behind it.
function fill(look, c) {
  return { r: c.r, g: c.g, b: c.b, a: look === "none" ? 0 : look === "glassy" ? Math.min(c.a, 0.35) : c.a }
}
function over(top, under) {
  function mix(k) { return top[k] * top.a + under[k] * (1 - top.a) }
  return { r: mix("r"), g: mix("g"), b: mix("b"), a: 1 }
}
function luminance(c) {
  function lin(v) { return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4) }
  return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
}
function contrast(a, b) {
  var x = luminance(a), y = luminance(b)
  return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05)
}
// The bar's text color, unless that can hardly be read there and the other one is better.
function flips(text, other, ground) {
  var c = contrast(text, ground)
  return c < 3 && contrast(other, ground) > c
}

function hex(text) {
  var m = /^\s*#?([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})(?:[0-9a-f]{2})?\s*$/i.exec(text || "")
  return m ? { r: parseInt(m[1], 16) / 255, g: parseInt(m[2], 16) / 255, b: parseInt(m[3], 16) / 255, a: 1 } : null
}

// Hyprland's blur, out of what `hyprctl -j` says about several options in a row.
// What it does not say stays as Omarchy's glass has it.
function blur(text) {
  var b = { enabled: true, size: 4, passes: 2, brightness: 0.75, vibrancy: 0.35, vibrancy_darkness: 0.35, noise: 0.01 }, m
  var each = /"option":\s*"decoration:blur:(\w+)"[^}]*?"(?:bool|int|float)":\s*(true|false|-?[\d.]+)/g
  while ((m = each.exec(text || ""))) {
    if (m[1] === "enabled") b.enabled = m[2] === "true" || m[2] === "1"
    else if (m[1] in b && isFinite(Number(m[2]))) b[m[1]] = Math.max(0, Number(m[2]))
  }
  return b
}
