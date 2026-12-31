import QtQuick
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons as Commons
import "lib/Bar.js" as Bar

// How Omarchy's bar looks at the moment, for something else that lies on the wallpaper:
// solid, glass or clear, and in which colors it can be read there.
Item {
  id: root
  property var config: null          // the shell's, of the bar
  property url wallpaper
  property size screen: Qt.size(1, 1)
  property rect spot                 // where on that screen it lies

  readonly property string wanted: Bar.look(config)
  // A clear one stays solid until it is known what can be read on the wallpaper.
  readonly property string look: wanted === "none" && clear === "" ? "opaque" : wanted
  readonly property color fill: { var c = Bar.fill(look, Commons.Color.bar.background); return Qt.rgba(c.r, c.g, c.b, c.a) }
  readonly property bool mist: look === "none" && clear === "mist"
  readonly property color ink: flipped ? other : text
  readonly property color paper: flipped ? text : other // on something that is filled with ink

  readonly property color text: Commons.Color.bar.text
  readonly property color other: Commons.Color.background
  readonly property bool flipped: {
    if (look === "none") return !mist && Bar.hex(clear) !== null && Bar.contrast(Bar.hex(clear), text) > Bar.contrast(Bar.hex(clear), other)
    if (look !== "glassy" || !behind) return false
    var b = blur.enabled ? Math.min(1, blur.brightness) : 1
    return Bar.flips(text, other, Bar.over(fill, { r: behind.r * b, g: behind.g * b, b: behind.b * b, a: 1 }))
  }
  property var blur: Bar.blur("")
  property string clear: ""          // for a clear one: a color, or "mist" if none will do
  property var behind: null          // for glass: the wallpaper there, on average

  // Only asked when it matters.
  readonly property string asks: wanted === "opaque" || String(wallpaper) === "" || spot.width < 2 || screen.width < 2 ? "" :
    [wanted, wallpaper, screen.width, screen.height, Math.round(spot.x), Math.round(spot.y), Math.round(spot.width), Math.round(spot.height), text, other].join("\n")
  onAsksChanged: if (asks) soon.restart()
  Timer { id: soon; interval: 40; onTriggered: if (ask.running) ask.again = true; else ask.go() }
  Process {
    id: ask
    property bool again: false
    property string kind: ""
    function solid(c) { return "#" + [c.r, c.g, c.b].map(function(v) { return ("0" + Math.round(v * 255).toString(16)).slice(-2) }).join("") }
    function go() {
      if (!root.asks) return
      again = false
      kind = root.wanted
      var w = Math.round(root.screen.width), h = Math.round(root.screen.height), s = root.spot
      var file = decodeURIComponent(String(root.wallpaper).replace(/\?liftoff=.*$/, "").replace(/^file:\/\//, ""))
      command = kind === "none"
        // what the bar asks as well
        ? ["omarchy-bar-text-color", "top", String(Math.ceil(s.y + s.height)), solid(root.text), solid(root.other), "--background", file, "--screen", w + "x" + h,
           "--spans", (s.x / w).toFixed(2) + "-" + ((s.x + s.width) / w).toFixed(2)]
        : ["timeout", "5", "magick", "-limit", "memory", "512MiB", "-limit", "disk", "0", "-define", "jpeg:size=" + w + "x" + h, file + "[0]", "-auto-orient", "-scale", w + "x" + h + "^",
           "-gravity", "center", "-extent", w + "x" + h, "-gravity", "NorthWest", "-crop", Math.round(s.width) + "x" + Math.round(s.height) + "+" + Math.round(s.x) + "+" + Math.round(s.y), "+repage",
           "-alpha", "off", "-colorspace", "sRGB", "-scale", "1x1!", "-depth", "8", "-format", "%[hex:p{0,0}]", "info:"]
      running = true
    }
    stdout: StdioCollector { id: said }
    onExited: function(code) {
      var c = code === 0 ? said.text.trim() : ""
      if (kind === "none") root.clear = c === "mist" || Bar.hex(c) ? c : "mist"
      else root.behind = Bar.hex(c)
      if (again) Qt.callLater(go)
    }
    // Not there at all: then it never exits either.
    onRunningChanged: if (!running && root.wanted === "none" && root.clear === "") unknown.restart()
  }
  Timer { id: unknown; interval: 200; onTriggered: if (root.wanted === "none" && root.clear === "" && !ask.running) root.clear = "mist" }

  // Hyprland blurs behind the bar, but a layer can not have it blur its own wallpaper.
  function reread() { options.running = true }
  Process {
    id: options
    running: true
    command: ["hyprctl", "--batch", ["enabled", "size", "passes", "brightness", "vibrancy", "vibrancy_darkness", "noise"].map(function(o) { return "j/getoption decoration:blur:" + o }).join(" ; ")]
    stdout: StdioCollector { onStreamFinished: root.blur = Bar.blur(text) }
  }
  // The toggle that turns it on comes with a reload.
  Connections {
    target: Hyprland
    function onRawEvent(event) { if (event.name === "configreloaded") root.reread() }
  }
}
