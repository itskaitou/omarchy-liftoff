import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland

// Everything Liftoff knows about, and does to, the real desktop.
Item {
  id: root

  // Set while the overview is up: only then is it worth following changes.
  property bool watching: false
  property bool waking: false // nothing was standing by, all pictures are new
  property int borderSize: 2

  signal changed()
  signal swipe(string kind, real a, real b)
  signal toggled()
  signal closeKey()  // Super + W while the overview is up
  signal grab(bool down) // Super + left button, over the overview
  signal focused(string id)
  signal moveKey(int slot) // a key that moves a window to that one of the ten
  signal went(int n) // another workspace is in front now
  signal rested() // something about the windows changed a moment ago
  // Which workspaces have windows, and which there are, as of a moment in ms.
  signal counted(var used, var there, real at)

  // Something fullscreen gets the screen to itself while the overview is closed.
  readonly property bool fullscreen: covered(Hyprland.focusedMonitor)
  function covered(m) { return !!m && !!m.activeWorkspace && m.activeWorkspace.hasFullscreen }

  // A live picture of one window, at whatever size it is given.
  readonly property Component picture: Component {
    Item {
      id: photo
      property string windowId: ""
      property bool live: false
      property bool on: true // there is a capture, which is as large as the window, and two of them while it is live
      readonly property bool ready: on && (hush || view.hasContent)
      readonly property bool shows: on && (ready || keeps || root.awake[windowId] === true) // or it would be drawn empty
      readonly property bool busy: hush || keeps || root.keeping || root.awake[windowId] === true // not the moment to let go of it
      // `ready` again once there is a picture from after this call.
      function renew() { if (!hush) { view.tries = 0; view.renew() } }

      // Asked to close, it keeps the picture it had, as large as it was: the window may
      // get another size, or lose its picture, while there cannot be a new one.
      readonly property bool hush: root.hushed[windowId] === true
      // That is the one its card has already. One made for it here, at the same moment as that of the
      // window beside it, could come out as the picture of that window.
      readonly property bool stands: hush || (root.awake[windowId] === true && !view.hasContent)
      property size was
      onHushChanged: { if (hush) was = Qt.size(width, height); else if (view.toplevel) view.renew() }

      ScreencopyView {
        id: view
        // A new picture can be there while its place still has the old shape, and would lie in it
        // with bare sides. On the way it fills that instead, as the one before it does.
        readonly property real cover: root.keeping && !photo.hush && hasContent && sourceSize.width > 0 && sourceSize.height > 0 ? Math.max(photo.width / sourceSize.width, photo.height / sourceSize.height) : 0
        width: cover > 0 ? sourceSize.width * cover : photo.width
        height: cover > 0 ? sourceSize.height * cover : photo.height
        readonly property var toplevel: root.toplevelFor(photo.windowId)
        property bool dropped: false
        captureSource: toplevel && photo.on && !dropped ? toplevel.wayland : null
        live: photo.live
        function renew() { dropped = true; dropped = false; renewed = Date.now() }
        property real renewed: 0

        // Hyprland refuses a picture when the window is resized while it is being
        // taken, and then nothing asks for another. So ask again: at once when a
        // picture is lost, and now and then while one is overdue.
        property bool lost: false
        property int tries: 0
        onHasContentChanged: {
          lost = !hasContent && !dropped && photo.on
          if (hasContent) tries = 0
        }
        onToplevelChanged: tries = 0
        Connections {
          target: root
          function onAgain(ids) { if (photo.on && ids[photo.windowId] && !view.live && !view.hasContent && (view.lost || Date.now() - view.renewed > 90)) { view.lost = false; view.renew() } }
        }
        Timer {
          // The first may be refused as well, and nobody says so: while a window closes, the one beside it grows.
          // With everything to be made at once it takes longer, and asking again would start it over.
          interval: view.lost ? 30 : root.waking && !view.tries ? 130 : view.tries < 6 ? 50 : 400
          repeat: true
          running: photo.on && view.toplevel !== null && !photo.hush && !root.awake[photo.windowId] && !view.hasContent && view.tries < 14
          onTriggered: { view.tries++; view.lost = false; view.renew() }
        }
        paintCursor: false
      }

      // While things are arranged, Hyprland gives no picture of a window until it has its
      // new size. Until there has been one for a moment, the last one before that fills
      // its place, and then makes way for it.
      property bool keeps: false
      property bool fresh: false
      property size had
      function follow() { fresh = false; had = Qt.size(width, height); keeps = root.keeping && !hush && view.hasContent }
      Component.onCompleted: follow()
      Connections {
        target: root
        function onKeepingChanged() { photo.follow() }
      }
      Connections {
        target: view
        enabled: photo.keeps
        function onHasContentChanged() { if (view.hasContent) thaw.restart(); else photo.fresh = false }
      }
      Timer { id: thaw; interval: 90; repeat: true; running: photo.keeps && !photo.fresh && !root.stopped; onTriggered: photo.fresh = view.hasContent }
      Loader {
        active: photo.keeps
        opacity: photo.fresh ? 0 : 1
        Behavior on opacity { enabled: photo.fresh; NumberAnimation { duration: 140 } }
        transformOrigin: Item.TopLeft
        // All of its place, and never out of shape.
        scale: photo.had.width > 0 && photo.had.height > 0 ? Math.max(photo.width / photo.had.width, photo.height / photo.had.height) : 1
        sourceComponent: ShaderEffectSource { width: photo.had.width; height: photo.had.height; sourceItem: view; live: false }
      }
    }
  }
  property bool keeping: false // the pictures there are now, until there are new ones
  property bool stopped: false // and nothing new is worth showing yet

  // An answer from Hyprland that was on its way while a window closed makes
  // Quickshell list that window again, for good. So keep count of what is gone:
  // as it closes, and by asking what there really is once things are quiet.
  property var gone: ({})
  function plain(address) { return String(address).replace(/^0x/, "") }
  function windows() { return Hyprland.toplevels.values.filter(function(t) { return !root.gone[plain(t.address)] }) }
  property var asked: []
  property real askedAt: 0
  property bool askAgain: false
  function sweep() {
    if (census.running) { askAgain = true; return }
    askAgain = false
    askedAt = Date.now()
    asked = windows().map(function(t) { return plain(t.address) })
    census.running = true
  }
  Process {
    id: census
    command: ["hyprctl", "-j", "clients"]
    stdout: StdioCollector {
      onStreamFinished: {
        var there = {}, lost = false, used = {}, are = {}
        try { JSON.parse(text).forEach(function(c) { there[root.plain(c.address)] = true; if (c.workspace && c.workspace.id > 0) used[c.workspace.id] = true }) } catch (e) { return }
        Hyprland.workspaces.values.forEach(function(w) { are[w.id] = true })
        Hyprland.monitors.values.forEach(function(m) { if (m.activeWorkspace) are[m.activeWorkspace.id] = true })
        // Only those known before asking: a newer one is not in the answer yet.
        root.asked.forEach(function(id) { if (!there[id]) { root.gone[id] = true; lost = true } })
        root.asked = []
        if (lost) { settle.restart(); if (!root.watching) root.rested() }
        root.counted(used, are, root.askedAt)
      }
    }
    onExited: if (root.askAgain) Qt.callLater(root.sweep)
  }

  function toplevelFor(id) {
    var all = root.windows()
    for (var i = 0; i < all.length; i++) if (String(all[i].address) === id) return all[i]
    return null
  }

  function refresh() {
    Hyprland.refreshMonitors()
    Hyprland.refreshWorkspaces()
    Hyprland.refreshToplevels()
  }

  // The focused monitor's workspaces and windows. Window rects are relative to
  // the area left over by the bar; hidden group tabs are left out. The scratchpad is no
  // workspace with a number, so its windows are in a list of their own, wherever it was last
  // open: it comes to the monitor in use. Other special workspaces, like the Quake console,
  // are nobody's business here. Hyprland has a name for those, and since 0.57 no number.
  function snapshot() {
    var m = Hyprland.focusedMonitor
    if (!m || !m.activeWorkspace || !(m.scale > 0)) return null
    var ipc = m.lastIpcObject || {}, turned = (ipc.transform || 0) % 2 === 1
    var w = (turned ? m.height : m.width) / m.scale, h = (turned ? m.width : m.height) / m.scale
    var r = !covered(m) && ipc.reserved || [0, 0, 0, 0] // fullscreen, there is no bar to leave alone
    var area = { x: r[0], y: r[1], w: w - r[0] - r[2], h: h - r[1] - r[3] }
    var cur = m.activeWorkspace.id, wins = [], tucked = [], ids = [cur], all = root.windows(), tabs = behind(all)
    for (var i = 0; i < all.length; i++) {
      var t = all[i], o = t.lastIpcObject, ws = o && o.workspace
      var away = !!ws && ws.name === scratchpad
      if (!o || !o.size || !ws || !(away || (ws.id > 0 && o.monitor === m.id)) || (building && !building[plain(t.address)] && !filled[ws.id])) continue
      if (o.hidden || tabs[plain(t.address)] || o.mapped === false || !(o.size[0] > 0) || !(o.size[1] > 0)) continue
      if (!away && ids.indexOf(ws.id) === -1) ids.push(ws.id)
      var on = away && Hyprland.monitors.values.filter(function(q) { return q.id === o.monitor })[0] || m
      ;(away ? tucked : wins).push({
        id: String(t.address), ws: away ? -1 : ws.id, title: String(t.title || ""), cls: String(o.class || o.initialClass || ""),
        initialClass: String(o.initialClass || ""), appId: String(t.wayland && t.wayland.appId || ""),
        x: o.at[0] - on.x - area.x, y: o.at[1] - on.y - area.y, w: o.size[0], h: o.size[1],
        floating: o.floating === true, full: o.fullscreen > 0, order: o.focusHistoryID === undefined ? 999 : o.focusHistoryID
      })
    }
    ids.sort(function(a, b) { return a - b })
    return { monitor: m.name, at: { x: m.x, y: m.y }, w: w, h: h, area: area, cur: cur, ids: ids, wins: wins, tucked: tucked, tuckedUp: tucked.length > 0 && !!ipc.specialWorkspace && ipc.specialWorkspace.name === scratchpad }
  }
  readonly property string scratchpad: "special:scratchpad"

  // The tabs of groups that are not in front. Hyprland 0.57 no longer calls those hidden, so it is
  // the one that is to be seen, or on a workspace out of sight the last one used.
  function behind(all) {
    var by = {}, out = {}
    all.forEach(function(t) { if (t.lastIpcObject) by[plain(t.address)] = t.lastIpcObject })
    for (var id in by) {
      var l = (by[id].grouped || []).map(plain).filter(function(a) { return by[a] })
      if (l.length < 2 || l.some(function(a) { return by[a].hidden })) continue
      var rank = function(a) { var n = by[a].focusHistoryID; return (by[a].visible ? 0 : 10000) + (n >= 0 ? n : 999) }
      if (l.some(function(a) { return a !== id && rank(a) < rank(id) })) out[id] = true
    }
    return out
  }

  // Omarchy gives each monitor its own ten workspaces: stay inside them.
  function freeWorkspace(cur) {
    var used = {}, all = root.used()
    for (var i = 0; i < all.length; i++) used[all[i]] = true
    var base = Math.floor((cur - 1) / 10) * 10
    for (var n = base + 1; n <= base + 10; n++) if (!used[n]) return n
    return 0
  }

  function target(id) {
    return /^(0x)?[0-9a-f]+$/i.test(id) ? "window = \"address:" + (id.indexOf("0x") === 0 ? id : "0x" + id) + "\"" : ""
  }
  // On an empty workspace no window has the keyboard, least of all a hidden one.
  function dropFocus() {
    Hyprland.dispatch("function() local p, w, a = hl.plugin and hl.plugin.liftoff, hl.get_active_window(), hl.get_active_workspace() "
      + "if p and p.no_focus and w and w.workspace and a and w.workspace.id ~= a.id then "
      // One on a special workspace may have it as long as that is in front.
      + "local m = hl.get_active_monitor() local s = m and hl.get_active_special_workspace(m) if not (s and w.workspace.name == s.name) then p.no_focus() end end end")
  }
  // Going somewhere here must not take the pointer along: it stays where it is.
  function still(what) {
    Hyprland.dispatch("function() local at, no, ws = hl.get_cursor_pos(), hl.get_config(\"cursor.no_warps\"), hl.get_config(\"cursor.warp_on_change_workspace\") "
      + "local mr = hl.get_config(\"input.mouse_refocus\") hl.config({ input = { mouse_refocus = false }, cursor = { no_warps = true, warp_on_change_workspace = 0 } }) "
      + "pcall(function() " + what.map(function(w) { return "hl.dispatch(" + w + ") " }).join("") + "end) "
      + "hl.config({ input = { mouse_refocus = mr }, cursor = { no_warps = no, warp_on_change_workspace = ws } }) "
      + "local now = hl.get_cursor_pos() if at and now and (math.abs(at.x - now.x) > 1 or math.abs(at.y - now.y) > 1) then hl.dispatch(hl.dsp.cursor.move({ x = at.x, y = at.y })) end end")
  }
  // The scratchpad comes down, or goes away, on the monitor in use, if it has not already: Super + S goes
  // back and forth, and this never does. It is not to be seen sliding in under the overview.
  function scratchLua(up) {
    return "function() local m = hl.get_active_monitor() local s = m and hl.get_active_special_workspace(m) local open = s ~= nil and s.name == \"" + scratchpad + "\" "
      + "if open == " + up + " then return end "
      + "if hl.get_config(\"animations.enabled\") then hl.config({ animations = { enabled = false } }) liftoff_calm = 0 end "
      + "if liftoff_calm then liftoff_calm = liftoff_calm + 1 local n = liftoff_calm hl.timer(function() if liftoff_calm == n then "
      + "liftoff_calm = nil hl.config({ animations = { enabled = true } }) end end, { timeout = 80, type = \"oneshot\" }) end "
      + "hl.dispatch(hl.dsp.workspace.toggle_special(\"scratchpad\")) end"
  }
  function isTucked(id) { var t = toplevelFor(id), o = t && t.lastIpcObject; return !!o && !!o.workspace && o.workspace.name === scratchpad }
  function hideScratchpad() { still([scratchLua(false)]) }
  function focusWindow(id) {
    var t = target(id)
    if (!t) return
    if (isTucked(id)) { still([scratchLua(true), "hl.dsp.window.alter_zorder({ mode = \"top\", " + t + " })", "hl.dsp.focus({ " + t + " })"]); return }
    // Focus last: raising a window focuses whatever is under the pointer.
    still(["hl.dsp.window.alter_zorder({ mode = \"top\", " + t + " })", "hl.dsp.focus({ " + t + " })"])
  }
  // It is where the user goes: for so long it does not lose the keyboard to what is under the pointer.
  function land(id, ms) {
    var a = plain(id)
    if (/^[0-9a-f]+$/i.test(a)) Hyprland.dispatch("function() local p = hl.plugin and hl.plugin.liftoff if p and p.land then p.land(\"" + a + "\", " + ms + ") end end")
  }
  function focusWorkspace(n) {
    if (n > 0) still(["hl.dsp.focus({ workspace = \"" + Math.round(n) + "\" })"])
  }
  // Beside a certain tile there, if spot says which and on what side of it.
  function moveWindow(id, n, spot) {
    if (n === -1 && target(id)) Hyprland.dispatch("hl.dsp.window.move({ workspace = \"" + scratchpad + "\", follow = false, " + target(id) + " })")
    var t = target(id), move = "hl.dsp.window.move({ workspace = \"" + Math.round(n) + "\", follow = false, " + t + " })"
    if (!t || !(n > 0)) return
    if (!spot || !target(spot.onto)) { Hyprland.dispatch(move); return }
    Hyprland.dispatch("function() hl.dispatch(" + move + ") local p = hl.plugin and hl.plugin.liftoff "
      // Otherwise the tile is looked for by what is on the screen there, and
      // that can still be the window itself.
      + "local key = \"dwindle.use_active_for_splits\" local off = hl.get_config(key) == false "
      + "if off then hl.config({ dwindle = { use_active_for_splits = true } }) end "
      + "if p and p.place then pcall(p.place, \"" + plain(id) + "\", \"" + plain(spot.onto) + "\", \"" + spot.side + "\") end "
      + "if off then hl.config({ dwindle = { use_active_for_splits = false } }) end end")
  }
  // Every window there is on one of them, all in one go; -1 is the scratchpad. Hyprland says which those are, so none
  // is left behind that is not shown here, like a tab in the back. A group goes as one: with its first the others are there.
  function everyLua(from, to) {
    var called = function(n) { return n === -1 ? scratchpad : String(Math.round(n)) }
    return "local all = hl.get_workspace_windows(\"" + called(from) + "\") or {} local ids = {} for _, w in ipairs(all) do ids[#ids + 1] = w.address end "
      + "for _, a in ipairs(ids) do local w = hl.get_window(\"address:\" .. a) if w and w.workspace and w.workspace.name ~= \"" + called(to) + "\" and tostring(w.workspace.id) ~= \"" + called(to) + "\" then "
      + "hl.dispatch(hl.dsp.window.move({ workspace = \"" + called(to) + "\", follow = false, window = \"address:\" .. a })) end end"
  }
  function moveAll(from, to) { if ((from > 0 || from === -1) && (to > 0 || to === -1) && from !== to) Hyprland.dispatch("function() " + everyLua(from, to) + " end") }
  // Which halves of a tile a window can be given: "any", only those across its
  // "long" side, or none, without the native plugin or in another layout.
  property string places: ""
  function halves(n) {
    var w = Hyprland.workspaces.values.filter(function(w) { return w.id === n })[0], o = w && w.lastIpcObject
    return o && o.tiledLayout && o.tiledLayout !== "dwindle" ? "" : places
  }

  // Two workspaces trade numbers, so everything on them stays just as it was
  // arranged. All in one go, by way of a number nothing uses. Or one takes a
  // number that is free.
  function swapWorkspaces(a, b) {
    if (!(a > 0) || !(b > 0) || a === b) return
    var spare = 9000, all = Hyprland.workspaces.values
    while (all.some(function(w) { return w.id === spare })) spare++
    var step = function(from, to) { return "hl.dispatch(hl.dsp.workspace.change_id({ workspace = \"" + Math.round(from) + "\", id = " + Math.round(to) + " })) " }
    var free = root.used().indexOf(b) === -1
    Hyprland.dispatch("function() " + (free ? step(a, b) : step(a, spare) + step(b, a) + step(spare, b)) + "end")
  }
  function elsewhere(n) {
    var m = Hyprland.focusedMonitor
    return Hyprland.workspaces.values.some(function(w) { return w.id === n && w.monitor && m && w.monitor.name !== m.name })
  }

  // By what Hyprland says of each window: Quickshell can lose track of a workspace
  // that changed its number.
  function workspaceOf(t) { var o = t.lastIpcObject; return o && o.workspace ? o.workspace.id : 0 }
  function used() { return Hyprland.workspaces.values.map(function(w) { return w.id }).concat(root.windows().map(workspaceOf)) }
  // Renumbers workspaces to make room, then gives a window the new one.
  // Or all of the scratchpad, with -1 for the window.
  function insertWorkspace(moves, id, n) {
    var t = id === -1 ? "" : target(id)
    if ((!t && id !== -1) || !(n > 0)) return
    var s = moves.map(function(m) { return "hl.dispatch(hl.dsp.workspace.change_id({ workspace = \"" + Math.round(m[0]) + "\", id = " + Math.round(m[1]) + " })) " }).join("")
    Hyprland.dispatch("function() " + s + (t ? "hl.dispatch(hl.dsp.window.move({ workspace = \"" + Math.round(n) + "\", follow = false, " + t + " }))" : everyLua(-1, n)) + " end")
  }

  // A window's picture stops before the window goes: asking Hyprland (0.57) for a
  // picture of one that closed a moment ago ends the connection, and with it the
  // whole shell. So there are no more of it until Hyprland itself says it is still open,
  // and it either asks something or had time enough: one that is only slow can go just then.
  property var parting: ({})  // no live picture
  property var hushed: ({})   // none at all
  property var leaving: []
  function hushAll(ids, ours) {
    var p = Object.assign({}, parting), h = Object.assign({}, hushed), d = Object.assign({}, doubts), a = Object.assign({}, awake), l = Object.assign({}, later), now = Date.now()
    ids.forEach(function(id) { p[id] = h[id] = true; delete a[id]; delete l[id]; d[plain(id)] = { id: id, at: now, due: now + 500, ours: ours === true, sure: false } })
    parting = p; hushed = h; doubts = d; awake = a; later = l
    partEnd = now + 5000
    lookNext()
  }
  function part(ids) {
    hushAll(ids, true)
    leaving = leaving.concat(ids)
    partNow.restart()
  }
  Timer {
    id: partNow
    interval: 50
    onTriggered: {
      var ids = root.leaving
      root.leaving = []
      ids.forEach(function(id) { var t = root.target(id); if (t) Hyprland.dispatch("hl.dsp.window.close({ " + t + " })") })
    }
  }

  // One with something unsaved asks first, and what it asks is behind the overview. So
  // half a second later we look what is still open, or sooner if one wants attention or
  // a dialog comes up. Such a one gets a new picture then, any other a second later.
  // front is the window to go to, if it is clear which: one of them, or a dialog.
  signal stayed(var list, string front) // [{ id, ws, at: when it was asked, asks: front is about this one }]
  signal again(var ids)
  property var doubts: ({})   // address -> { id, at, due, ours, sure: it is asking something }
  property var popped: ({})   // windows that came up meanwhile
  property var awake: ({})    // those that stayed and have a new picture, until it is live again
  property var later: ({})    // and when the others get one
  property real soon: 0       // something was said, so look before that
  property real nextPicture: 0
  property real lastTry: 0    // until then a picture that was refused is asked for again
  property real partEnd: 0
  readonly property bool doubting: Object.keys(doubts).some(function(k) { return doubts[k].ours })
  function lookNext(failed) {
    var next = soon || Infinity, k
    for (k in doubts) next = Math.min(next, doubts[k].due)
    for (k in awake) { if (watching && nextPicture < lastTry) next = Math.min(next, nextPicture); break }
    for (k in later) next = Math.min(next, later[k])
    for (k in parting) { next = Math.min(next, partEnd); break }
    if (next === Infinity) { look.stop(); return }
    look.interval = Math.max(failed ? 250 : 10, next - Date.now())
    look.restart()
  }
  function hint(id, came) {
    if (!Object.keys(doubts).length) return
    if (came) { var p = Object.assign({}, popped); p[id] = true; popped = p }
    else if (!doubts[id]) return
    else doubts[id].sure = true
    if (!soon) soon = Date.now() + 80
    lookNext()
  }
  function forgotten(id) { // a new window can have the address of one that closed
    if (!parting[id] && !parting["0x" + id] && !doubts[id]) return
    var not = function(o) { o = Object.assign({}, o); delete o[id]; delete o["0x" + id]; return o }
    doubts = not(doubts); awake = not(awake); later = not(later); hushed = not(hushed); parting = not(parting)
  }
  Timer { id: look; onTriggered: if (!roll.running && !roll.reading) { roll.at = Date.now(); roll.reading = true; roll.running = true } }
  Process {
    id: roll
    property real at: 0
    property bool reading: false
    property bool failed: false
    command: ["hyprctl", "-j", "clients"]
    stdout: StdioCollector {
      onStreamFinished: {
        var there = null
        try { there = {}; JSON.parse(text).forEach(function(c) { there[root.plain(c.address)] = c }) } catch (e) { there = null }
        roll.failed = there === null
        if (there) root.looked(there, roll.at)
        roll.reading = false
        roll.over()
      }
    }
    onExited: over()
    function over() { if (!running && !reading) root.lookNext(failed) }
  }
  function looked(there, at) {
    var k, d = Object.assign({}, doubts), open = [], front = "", asker = "", lost = false
    var not = function(o, id) { o = Object.assign({}, o); delete o[id]; return o }
    var went = function(k) { if (!root.gone[k]) { root.gone[k] = true; lost = true } }
    for (k in d) if (d[k].at <= at) { if (there[k]) open.push(k); else { went(k); delete d[k] } }
    // A dialog is of the same app, or floats on the same workspace.
    for (var q in popped) {
      var w = there[q]
      if (w) open.forEach(function(k) {
        var o = there[k]
        if (o.pid !== w.pid && !(w.floating && o.workspace.id === w.workspace.id)) return
        d[k].sure = true
        front = w.address
        asker = k
      })
    }
    // Before its time only if all that are left are asking.
    soon = 0
    var early = open.length > 0 && open.every(function(k) { return d[k].sure }), some = open.some(function(k) { return d[k].sure }), list = [], up = {}, wait = Object.assign({}, later)
    open.forEach(function(k) {
      if (!early && d[k].due > at) { if (some) soon = at + 80; return }
      var o = d[k]
      if (!front && o.sure) { front = o.id; asker = k }
      if (o.ours) list.push({ id: o.id, ws: there[k].workspace.id, at: o.at, asks: asker === k })
      delete d[k]
      if (o.sure) up[o.id] = true
      else wait[o.id] = o.at + 1500
    })
    for (k in wait) if (at >= wait[k]) { if (there[plain(k)]) up[k] = true; else went(plain(k)); delete wait[k] }
    later = wait
    if (Object.keys(up).length) {
      awake = Object.assign({}, awake, up)
      var h = Object.assign({}, hushed)
      for (k in up) delete h[k]
      hushed = h // and with that they get a new picture
      nextPicture = at + 50
      lastTry = at + 450
    }
    doubts = d
    if (!Object.keys(d).length) popped = {}
    if (at >= lastTry) nextPicture = lastTry
    else if (at >= nextPicture) {
      var ask = {}, any = false
      for (k in awake) if (there[plain(k)]) ask[k] = any = true; else { went(plain(k)); awake = not(awake, k) }
      nextPicture = at + 50
      if (any) again(ask)
    }
    if (at >= partEnd) {
      for (k in parting) if (!there[plain(k)]) went(plain(k))
      awake = {}; later = {}; hushed = {}; parting = {}
    }
    if (lost) settle.restart()
    if (!list.length) return
    refresh()
    var name = plain(front), all = root.windows()
    front = ""
    for (var i = 0; i < all.length; i++) if (plain(all[i].address) === name) front = String(all[i].address)
    stayed(list, front)
  }
  function closeWindow(id) { part([id]) }
  // Asks every window there to close, the tabs hidden in a group too. One with
  // something unsaved may ask first, and stay.
  function clearWorkspace(n) {
    part(root.windows().filter(function(t) { return workspaceOf(t) === n }).map(function(t) { return String(t.address) }))
  }

  // Lets the native plugin claim swipes and Super + W while the overview is up. It forgets
  // after five seconds, so this is repeated for as long as that is true.
  function setOpen(open, snap) {
    var a = open === true && snap ? [snap.at.x + snap.area.x, snap.at.y + snap.area.y, snap.area.w, snap.area.h].map(Number) : [0, 0, 0, 0]
    Hyprland.dispatch("function() local p = hl.plugin and hl.plugin.liftoff; if p then p.set_open(" + (open === true) + ", " + a.join(", ") + ") end end")
  }

  // Saved workspaces are the command's to read and write. It runs only when asked.
  readonly property string command: decodeURIComponent(String(Qt.resolvedUrl("bin/liftoff")).replace(/^file:\/\//, ""))
  property var saved: []       // { name, slug, windows, apps, layout, floating }
  signal kept(int ws, bool fine) // a workspace was saved, or could not be
  function loadSaved() { if (!listing.running) listing.running = true }
  Process {
    id: listing
    command: [root.command, "saved", "--json"]
    stdout: StdioCollector { onStreamFinished: { try { root.saved = JSON.parse(text).saved.filter(function(s) { return !s.error }) } catch (e) {} } }
  }
  // Sessions, of several workspaces, and what was open before the last login.
  property var sessions: []    // { name, slug, workspaces, windows, age, spaces }
  property var last: null      // the same without a name, and whether it is dealt with: restored; fresh: nothing was open since
  signal sessionKept(string name, bool fine)
  signal sessionOver(bool fine) // one that was to be opened has been, or could not be
  Component {
    id: job
    Process {
      id: one
      property var then: null
      stdout: StdioCollector { id: said }
      onExited: function(code) { if (one.then) one.then(code, said.text); one.destroy() }
    }
  }
  function run(args, then) { job.createObject(root, { command: [root.command].concat(args.slice(0, 2), ["--json"], args.slice(2)), then: then || null }).running = true }
  function loadSessions() {
    run(["sessions"], function(code, text) { try { var d = JSON.parse(text); root.sessions = d.sessions.filter(function(s) { return !s.error }); root.last = d.last_session } catch (e) {} })
  }
  function saveSession(name) { run(["session", "save", "--", name], function(code, text) { if (code) root.complain(text); root.sessionKept(name, code === 0); root.loadSessions() }) }
  // The command asks the overview to show it, as it does when someone types it.
  function openSession(slug, replace) { summonSession(["session", "open"].concat(replace ? ["--replace"] : [], ["--", slug])) }
  function restoreSession(replace, quietly) { summonSession(["session", "restore"].concat(replace ? ["--replace"] : [], quietly ? ["--background"] : [])) }
  function summonSession(args) { run(args, function(code, text) { root.complain(text); root.sessionOver(code === 0); root.loadSessions() }) }
  function dismissLast() { if (last) last = Object.assign({}, last, { restored: true }); run(["session", "dismiss"], loadSessions) }
  function forgetSession(slug) { run(["session", "rm", "--", slug], loadSessions) }
  function forgetWorkspace(slug) { run(["saved", "rm", "--", slug], loadSaved) }
  function autosave() { run(["session", "autosave", "--quiet"]) }
  function bare() { return root.windows().every(function(t) { return !(workspaceOf(t) > 0) }) }
  function saveWorkspace(n, name) {
    if (keeping.running) return
    keeping.ws = n
    keeping.command = [root.command, "save", String(Math.round(n)), "--as=" + name, "--json"]
    keeping.running = true
  }
  Process {
    id: keeping
    property int ws: 0
    stdout: StdioCollector { id: keptText }
    onExited: function(code) { if (code) root.complain(keptText.text); root.kept(ws, code === 0); root.loadSaved() }
  }
  // On workspace n, which nothing is on, or one that is free. The command puts it
  // together out of sight and goes nowhere: until it says that is done, what is new
  // is left out here too. Says `opened` when there is something to go to. The token
  // is what both sides call this one time.
  signal opened(string token, int ws, string first, bool fine)
  property var building: null // the windows there were before
  property var filled: ({})   // of a session: the workspaces that are done already
  signal partly(string token, int was, int ws)
  property var parts: []
  function fill(token, was, ws) {
    if (!building || arriving.token !== token) return
    parts = parts.concat([{ token: token, was: was, ws: ws }])
    refresh()
    if (!partShow.running) partShow.start()
  }
  Timer {
    id: partShow // see openShow
    interval: 90
    onTriggered: {
      var l = root.parts, f = Object.assign({}, root.filled)
      root.parts = []
      l.forEach(function(d) { f[d.ws] = true })
      if (root.building) root.filled = f
      l.forEach(function(d) { root.partly(d.token, d.was, d.ws) })
    }
  }
  property var arriving: null // { token, ws, first }
  function build(token, wait) {
    var had = {}
    windows().forEach(function(t) { had[plain(t.address)] = true })
    building = had
    filled = {}
    parts = []
    arriving = { token: token, ws: 0, first: "" }
    openShow.stop()
    openGiveUp.interval = (Math.max(1, Math.min(300, wait || 0)) + 12) * 1000
    openGiveUp.restart()
  }
  function built(token, ws, first) {
    if (!building || arriving.token !== token) return
    arriving = { token: token, ws: ws, first: plain(first || "") }
    refresh()
    openShow.restart()
  }
  function unbuilt(token) {
    if (!building || arriving.token !== token) return
    openShow.stop(); openGiveUp.stop()
    building = null
    opened(token, 0, "", false)
  }
  function openSaved(slug, n, token) {
    if (opening.running || building) return false
    build(token, 15)
    opening.token = token
    opening.environment = { LIFTOFF_TOKEN: token }
    opening.command = [root.command, "open", "--no-focus", "--json"].concat(n > 0 ? ["--ws=" + Math.round(n)] : [], ["--", slug])
    opening.running = true
    return true
  }
  // `liftoff open`, run by someone or their agent, asks to be shown, in an event of
  // Hyprland's own: { do: "open", "focus", "ready" or "cancel", token, ... }.
  // Of a session too, which has all: [[number, name]], and says "part" for each that is done.
  // `liftoff apply` and all else that arranges things: "arrange", with went, { old number: new }, and once
  // that is done "ready", with ws and first, where to land. With tiles it is about to lay some out, see Liftoff.
  signal wanted(string what, string token, int ws, string name, real wait, var all, bool last)
  signal arranging(string token, int ws, string name, var all, var went, bool tiles)
  signal arranged(string token, int ws, string first)
  function hear(text) {
    var d = null
    try { d = JSON.parse(text) } catch (e) {}
    if (!d || !d.do || typeof d.token !== "string") return
    // Windows are about to be closed from there: no pictures of those.
    if (d.do === "closing") hushAll(windows().map(function(t) { return String(t.address) }))
    else if (d.do === "part") fill(d.token, Math.round(d.was) || 0, Math.round(d.ws) || 0)
    else if (d.do === "arrange") arranging(d.token, Math.round(d.ws) || 0, String(d.name || ""), Array.isArray(d.all) ? d.all : [], d.went || {}, d.tiles === true)
    else if (d.do === "ready" && !(arriving && arriving.token === d.token)) arranged(d.token, Math.round(d.ws) || 0, plain(d.first || ""))
    else if (d.do === "ready") built(d.token, Math.round(d.ws) || 0, String(d.first || ""))
    else {
      if (d.do === "cancel" && d.error) note(String(d.error))
      if (d.do === "cancel") unbuilt(d.token)
      wanted(d.do, d.token, Math.round(d.ws) || 0, String(d.name || ""), Number(d.wait) || 0, Array.isArray(d.all) ? d.all : null, d.last === true)
    }
  }
  function answer(token, is) {
    if (/^[\w-]+$/.test(token)) Hyprland.dispatch("hl.dsp.event('liftoff {\"re\": \"" + token + "\", \"is\": \"" + is + "\"}')")
  }
  Process {
    id: opening
    property string token: ""
    stdout: StdioCollector { id: openText }
    onExited: {
      var d = null
      try { d = JSON.parse(openText.text) } catch (e) {}
      root.complain(openText.text)
      // It has said so itself, as soon as there was something to show.
      if (!root.building || root.arriving.token !== token || openShow.running) return
      if (!d || !d.ok) { root.unbuilt(token); return }
      var w = (d.windows || []).filter(function(w) { return w.address })[0]
      root.built(token, d.workspace, w ? w.address : "")
    }
  }
  Timer { id: openGiveUp; onTriggered: if (root.building) root.unbuilt(root.arriving.token) } // it was stopped halfway
  Timer {
    id: openShow // Hyprland has said by now where everything is
    interval: 90
    onTriggered: {
      var a = root.arriving
      openGiveUp.stop()
      root.building = null
      root.opened(a.token, a.ws, a.first, true)
      if (!root.watching) root.rested()
    }
  }
  // The overview is gone by the time something turns out not to open.
  function complain(text) {
    var d = null
    try { d = JSON.parse(text) } catch (e) {}
    var all = d && (d.workspaces || []).reduce(function(l, w) { return l.concat(w.windows || [], w.note ? [{ window: w.name || "Workspace " + (w.workspace || ""), note: w.note }] : []) }, d.windows || [])
    var why = !d ? "The liftoff command did not run." : d.error || all.filter(function(w) { return !w.address && w.note }).map(function(w) { return w.window + ": " + w.note }).join("\n")
    if (why) note(why)
  }
  function note(why) {
    Quickshell.execDetached(["notify-send", "-a", "Liftoff", "Liftoff", why])
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var name = String(event.name)
      if (name === "openwindow") {
        // Quickshell can list a window before it is up, when Hyprland does not
        // yet: an answer still on its way must not count this one as gone.
        var id = root.plain(String(event.data).split(",")[0])
        delete root.gone[id]
        root.asked = root.asked.filter(function(a) { return a !== id })
        root.forgotten(id)
        root.hint(id, true)
      }
      if (name === "urgent") root.hint(root.plain(event.data), false)
      if (name === "closewindow") { root.gone[root.plain(event.data)] = true; settle.restart() }
      if (name === "configreloaded") { scrollSpeed.running = true; scrollWay.running = true; dimming.running = true }
      if (name === "custom") { if (String(event.data).indexOf("liftoff ") === 0) root.hear(String(event.data).slice(8)); return }
      if (name === "liftoffswipe") {
        var p = String(event.data).split(",")
        root.swipe(p[0], Number(p[1]) || 0, Number(p[2]) || 0)
        return
      }
      if (name === "workspacev2") root.went(parseInt(event.data) || 0)
      if (name === "activewindowv2") root.focused(String(event.data).replace(/^0x/, ""))
      if (name === "liftoffplaces") { root.places = String(event.data); return }
      if (name === "liftoffclear") { root.closeKey(); return }
      if (name === "liftoffmove") { root.moveKey(Number(event.data) || 0); return }
      if (name === "liftoffgrab") { root.grab(String(event.data) === "1"); return }
      if (/^(openwindow|closewindow|movewindowv2|changefloatingmode|fullscreen|workspacev2|focusedmonv2|changeworkspaceid|activespecial|activespecialv2|liftoffplaced|configreloaded)$/.test(name)) { refreshSoon.restart(); rest.restart() }
    }
  }
  Timer { id: rest; interval: 500; onTriggered: { root.sweep(); root.rested() } }
  Timer { id: refreshSoon; interval: 8; onTriggered: root.refresh() }

  Instantiator {
    model: root.watching ? Hyprland.toplevels : null
    delegate: Connections {
      required property var modelData
      target: modelData
      function onLastIpcObjectChanged() { settle.restart() }
      function onWorkspaceChanged() { settle.restart() }
      function onTitleChanged() { settle.restart() }
    }
    onObjectAdded: settle.restart()
    onObjectRemoved: settle.restart()
  }
  Timer { id: settle; interval: 0; onTriggered: if (root.watching) root.changed() }

  Process {
    running: true
    command: ["hyprctl", "-j", "getoption", "general:border_size"]
    stdout: StdioCollector {
      onStreamFinished: {
        try { var n = JSON.parse(text).int; if (n >= 0 && n < 50) root.borderSize = n } catch (e) {}
      }
    }
  }

  // The grid should go along with the fingers, however slow scrolling is set.
  property real scrollFactor: 1
  Process {
    id: scrollSpeed
    running: true
    command: ["hyprctl", "-j", "getoption", "input:touchpad:scroll_factor"]
    stdout: StdioCollector {
      onStreamFinished: {
        try { var n = JSON.parse(text).float; if (n >= 0.1 && n <= 5) root.scrollFactor = n } catch (e) {}
      }
    }
  }

  // How dark it gets behind the scratchpad.
  property real dim: 0
  Process {
    id: dimming
    running: true
    command: ["hyprctl", "-j", "getoption", "decoration:dim_special"]
    stdout: StdioCollector { onStreamFinished: { try { var n = JSON.parse(text).float; if (n >= 0 && n <= 1) root.dim = n } catch (e) {} } }
  }

  // Which way up is, for fingers.
  property bool naturalScroll: true
  Process {
    id: scrollWay
    running: true
    command: ["hyprctl", "-j", "getoption", "input:touchpad:natural_scroll"]
    stdout: StdioCollector { onStreamFinished: { try { root.naturalScroll = JSON.parse(text).bool === true } catch (e) {} } }
  }

  // hl.dsp.global("liftoff:toggle"), for a key or a plain gesture.
  GlobalShortcut {
    appid: "liftoff"
    name: "toggle"
    description: "Show or hide the window overview"
    onPressed: root.toggled()
  }

  Component.onCompleted: { refresh(); rest.start(); loadSessions() }
}
