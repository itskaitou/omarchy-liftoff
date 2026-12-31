import { readFileSync } from "node:fs"
import test from "node:test"
import assert from "node:assert/strict"
const B = new Function(readFileSync(new URL("../lib/Bar.js", import.meta.url), "utf8").replace(".pragma library", "") + ";return {look,fill,over,luminance,contrast,flips,hex,blur}")()
const near = (a, b) => assert.ok(Math.abs(a - b) < 1e-3, `${a} vs ${b}`)

test("the bar's config: solid, glass or clear, as the bar itself reads it", () => {
  assert.equal(B.look({ background: "opaque" }), "opaque")
  assert.equal(B.look({ background: "glassy" }), "glassy")
  assert.equal(B.look({ background: "none" }), "none")
})
test("a config from before that had transparent, and nothing at all is clear", () => {
  assert.equal(B.look({ transparent: true }), "none")
  assert.equal(B.look({ transparent: false }), "opaque")
  assert.equal(B.look({ position: "top" }), "none")
  assert.equal(B.look({ background: "glassy", transparent: false }), "glassy")
})
test("no config, or one that means nothing: solid, which can always be read", () => {
  for (const c of [null, undefined, "glassy", 3, [], { background: "frosted" }, { background: 7 }]) assert.equal(B.look(c), "opaque")
})
test("what is laid over: all of it, a third, nothing", () => {
  const c = B.hex("#F6FAF6")
  assert.equal(B.fill("opaque", c).a, 1)
  assert.equal(B.fill("glassy", c).a, 0.35)
  assert.equal(B.fill("none", c).a, 0)
  assert.equal(B.fill("glassy", { ...c, a: 0.2 }).a, 0.2, "a theme's own bar can be fainter than glass")
  assert.equal(B.fill("opaque", { ...c, a: 0.8 }).a, 0.8)
  near(B.fill("glassy", c).r, 0xf6 / 255)
})
test("colors: read, mixed, compared", () => {
  assert.deepEqual(B.hex("#ff0000"), { r: 1, g: 0, b: 0, a: 1 })
  assert.deepEqual(B.hex(" 00FF00FF\n"), { r: 0, g: 1, b: 0, a: 1 })
  for (const t of ["", null, "mist", "#12345", "#12345g"]) assert.equal(B.hex(t), null)
  near(B.contrast(B.hex("#000000"), B.hex("#ffffff")), 21)
  near(B.over({ r: 1, g: 1, b: 1, a: 0.35 }, B.hex("#000000")).r, 0.35)
})
test("on glass it keeps the bar's text color for as long as that can be read", () => {
  const dark = B.hex("#1E2230"), light = B.hex("#F6FAF6")
  const on = (text, other, fill, wall) => B.flips(text, other, B.over(B.fill("glassy", fill), wall))
  assert.equal(on(dark, light, light, B.hex("#d8cbb4")), false, "a light theme on a light wallpaper")
  assert.equal(on(dark, light, light, B.hex("#05060a")), true, "a light theme on a black one")
  assert.equal(on(light, dark, dark, B.hex("#05060a")), false, "a dark theme on a dark wallpaper")
  assert.equal(on(light, dark, dark, B.hex("#ffffff")), true, "a dark theme on a white one")
  for (let v = 0; v <= 255; v += 5) for (const [text, other] of [[dark, light], [light, dark]]) {
    const wall = { r: v / 255, g: v / 255, b: v / 255, a: 1 }, ground = B.over(B.fill("glassy", other), wall)
    const ink = B.flips(text, other, ground) ? other : text
    assert.ok(B.contrast(ink, ground) >= 3, `${v}: ${B.contrast(ink, ground)}`)
  }
})
test("Hyprland's blur, and Omarchy's where it says nothing", () => {
  const glass = { enabled: true, size: 4, passes: 2, brightness: 0.75, vibrancy: 0.35, vibrancy_darkness: 0.35, noise: 0.01 }
  assert.deepEqual(B.blur(""), glass)
  assert.deepEqual(B.blur("no such option"), glass)
  assert.deepEqual(B.blur(`{"option": "decoration:blur:enabled", "bool": false, "set": true }\n\n\n{"option": "decoration:blur:size", "int": 8, "set": true }\n{"option": "decoration:blur:vibrancy", "float": 0.169600, "set": false }`),
    { ...glass, enabled: false, size: 8, vibrancy: 0.1696 })
  assert.equal(B.blur(`{"option": "decoration:blur:enabled", "int": 0, "set": true }`).enabled, false)
})
