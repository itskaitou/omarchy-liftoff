import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "lib/IconResolver.js" as IconResolver
import "lib/Layout.js" as Layout
import "lib/Motion.js" as Motion
import "lib/Names.js" as Names

// p runs from 0, the desktop, to 1, the overview. Fingers or a spring move it,
// and Layout says where everything is for any p. When something else changes
// (another view, a window moved), each item keeps the difference between where
// it was and where it now belongs as an offset that springs to nothing. So
// everything can be interrupted, and nothing ever jumps.
Item {
  id: root

  property var shell: null
  property var desktop: hypr.item
  readonly property bool opened: target === 1

  // ---- state
  property var snap: null       // what the desktop looked like, from desktop.snapshot()
  property int cur: 1           // the workspace we would land on
  property int look: 1          // the one shown large in the strip view
  property bool shown: false    // the window is mapped
  property bool revealed: false // its first pictures are in, so it may be seen
  property real p: 0
  property real vel: 0
  property int target: 0
  property string sel: ""
  property bool ring: false     // show the selection: only once it has been used
  property string query: ""
  property string pressed: ""
  property var held: null       // the window being dragged
  property bool prefsOpen: false
  property bool savedOpen: false
  readonly property bool cardOpen: prefsOpen || savedOpen
  function cardShut() { prefsOpen = false; savedOpen = false }

  property var raw: ({})
  property var disp: ({})
  property var off: ({})        // item -> its offset and that offset's speed
  property var ringOff: null
  property var titles: ({})
  readonly property var wins: snap ? snap.wins : []
  readonly property var tucked: snap ? snap.tucked : [] // those on the scratchpad, see below
  readonly property var all: wins.concat(tucked)
  readonly property var ids: snap ? snap.ids : []
  // Never quite zero, so names and icons load with that first drawing, not
  // halfway up.
  readonly property real labels: Math.max(0.002, Math.min(1, (p - 0.6) / 0.4))
  readonly property int big: prefs.view === "strip" ? look : cur

  readonly property var keys: ["x", "y", "k", "nw", "nh", "o"]
  readonly property bool still: Style.duration(100) === 0 // animations are off
  property real openW: motion.open // a flick opens a little quicker, see aim()
  property real closeW: motion.close // going to a window is quicker, see land()

  // ---- preferences
  FileView {
    id: prefsFile
    path: (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config") + "/omarchy/liftoff.json"
    printErrors: false
    watchChanges: true
    onFileChanged: reload()
    onAdapterUpdated: writeAdapter()
    JsonAdapter {
      id: stored
      property string view: "grid"
      property string swipe: "follow"
      property string travel: "medium"
      property string names: "show"
      property string icons: "normal"
      property string onLogin: "ask"
      property var standby: "auto"
      property string live: "auto"
      property string motion: "normal"
    }
  }
  // Hand-edited values that mean nothing fall back to the default.
  readonly property var prefs: ({
    view: ["grid", "strip", "spread"].indexOf(stored.view) !== -1 ? stored.view : "grid",
    swipe: stored.swipe === "snap" ? "snap" : "follow",
    travel: Motion.TRAVEL[stored.travel] ? stored.travel : "medium",
    names: stored.names === "hide" ? "hide" : "show",
    onLogin: ["ask", "auto", "off"].indexOf(stored.onLogin) !== -1 ? stored.onLogin : "ask",
    standby: stored.standby === "always" ? Infinity : typeof stored.standby === "number" && stored.standby >= 0 ? stored.standby : memory <= 6 ? 0 : memory <= 12 ? 1 : 5, // minutes
    live: ["all", "pointed"].indexOf(stored.live) !== -1 ? stored.live : memory <= 6 ? "pointed" : "all",
    motion: stored.motion === "snappy" ? "snappy" : "normal"
  })
  readonly property var motion: Motion.mode(prefs.motion)
  // How much this computer has, in GiB. With little, what is only there to be quick makes everything else slow.
  readonly property real memory: { var m = /MemTotal:\s*(\d+)/.exec(meminfo.text()); return m ? m[1] / 1048576 : 16 }
  FileView { id: meminfo; path: Quickshell.env("LIFTOFF_MEMINFO") || "/proc/meminfo"; blockLoading: true; printErrors: false }
  function choose(key, value) {
    if (key === "view") rebase(function() { stored.view = value; look = cur; pan = middle(cur); panStop() })
    else stored[key] = value
  }

  // ---- what workspaces are called
  // In a file of its own, which bin/liftoff writes too. Hyprland is not told: its
  // own names for them show up in the bar.
  property var called: ({})     // number -> name
  property var recent: []       // what was typed here lately
  property var peopled: ({})    // those that had windows, last we knew
  property real calledAt: 0
  readonly property string session: Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") || ""
  FileView {
    id: namesFile
    path: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/omarchy/liftoff-workspaces.json"
    printErrors: false
    watchChanges: true
    blockLoading: true
    property bool writing: false
    property bool behind: false // changed again while it was being written
    onFileChanged: if (!writing) reload()
    onLoaded: if (!writing) root.takeNames(Names.parse(text(), root.session))
    onLoadFailed: if (!writing) root.takeNames({ names: {}, recent: root.recent })
    onSaved: done()
    onSaveFailed: { console.warn("liftoff: could not write", path); done() }
    function done() { writing = false; if (behind) root.saveNames(); else reload(); root.keepNow() }
  }
  function takeNames(d) {
    recent = d.recent
    if (holding) { arranging.names = d; return } // they change along with the rest, see rearrange()
    if (Names.same(d.names, called)) return
    // A name that is new somewhere may be of an empty workspace: ask again.
    var had = Object.assign({}, peopled)
    for (var n in d.names) if (d.names[n] !== called[n]) delete had[n]
    peopled = had
    called = d.names
    calledAt = Date.now()
    keepSession()
    if (desktop) desktop.sweep()
  }
  function saveNames() {
    namesFile.behind = namesFile.writing
    if (namesFile.writing) return
    namesFile.writing = true
    namesFile.setText(Names.write({ names: called, recent: recent }, session))
  }
  // change gets the names as they are in the file by now, and returns what they become.
  function rename(change, typed) {
    if (!namesFile.writing) {
      namesFile.reload()
      namesFile.waitForJob()
    }
    var next = change(called), list = Names.remember(recent, typed || "")
    if (Names.same(next, called) && list.join("\n") === recent.join("\n")) return
    takeNames({ names: next, recent: list })
    saveNames()
  }
  // The name goes once a workspace has lost its last window, or is no more. Not
  // while one is on its way to another number, and not by an older answer.
  function counted(used, there, at) {
    if (swapped || dropped || holding || at <= calledAt) { countAgain.restart(); return }
    var gone = Names.stale(called, used, there, peopled)
    peopled = used
    if (gone.length) rename(function(names) { return Names.renumber(names, {}, gone) })
  }
  Timer { id: countAgain; interval: 250; onTriggered: if (root.desktop) root.desktop.sweep() }
  function number(ws) { return Commons.I18n.formatNumber((ws - 1) % 10 + 1) }
  // One that is being opened is called that already.
  function named(ws) {
    var m = bloom && bloom.made ? kin(ws) : null, name = called[ws] || ""
    return m && name.indexOf(m.name) !== 0 ? m.name : name // a long one may come shortened
  }

  // Typing one, right in the title bar. Enter or a click elsewhere keeps it, Esc does not.
  property int editing: 0
  property string draft: ""
  function edit(ws) {
    if (!ws || target !== 1 || held || swiping || dropped || swapped || cardOpen || prefs.view === "spread" || ids.indexOf(ws) === -1 || blooming(ws)) return
    if (editing) editDone(true)
    reveal(ws)
    draft = named(ws)
    editing = ws
  }
  function editDone(keep) {
    var ws = editing, name = draft, save = saving
    if (!ws) return
    editing = 0
    saving = false
    if (keep && Names.clean(name) !== named(ws)) rename(function(names) { return Names.set(names, ws, name) }, name)
    if (keep && save && named(ws)) keepOne(ws)
    scene.forceActiveFocus()
  }
  // ---- saving a workspace, to open it again another day
  // By the bookmark on its title bar. One without a name gets that first.
  property bool saving: false  // the name being typed is for that
  property int toKeep: 0       // waits for its name to be in the file
  property var kept: null      // { ws, done }: what the title bar shows for a moment
  readonly property var saved: desktop && desktop.saved || []
  function isSaved(ws) { var n = named(ws).toLowerCase(); return n !== "" && saved.some(function(s) { return s.name.toLowerCase() === n }) }
  function keepOne(ws) {
    if (kept || toKeep || !on(ws).length) return
    if (!named(ws)) { edit(ws); saving = editing === ws; return }
    toKeep = ws
    if (!namesFile.writing) keepNow()
  }
  function keepNow() {
    var ws = toKeep
    if (!ws || namesFile.writing) return
    toKeep = 0
    kept = { ws: ws, done: false }
    keptOver.interval = 8000
    keptOver.restart()
    desktop.saveWorkspace(ws, named(ws))
  }
  Timer { id: keptOver; onTriggered: root.kept = null }
  // While fingers or a click are opening it there is better to do than reading files.
  Timer { id: savedSoon; interval: 350; onTriggered: root.loadShelf() }
  function loadShelf() { savedSoon.stop(); if (desktop) { desktop.loadSaved(); desktop.loadSessions() } }
  onSessionsChanged: savedChanged()
  onSavedChanged: if (query && summon < 0 && !found()) summon = summons.length ? 0 : -1

  // ---- sessions: all workspaces at once
  // The command has them, and asks us to show what it opens, see wanted().
  readonly property var sessions: desktop && desktop.sessions || []
  readonly property var last: desktop && desktop.last || null // what was open before the last login
  property var asking: null    // { name, last, left }: asked for, and nothing to be seen of it yet
  function summonSession(s, replace) {
    if (!s || target !== 1 || held || dropped || swapped || bloom || asking) return
    editDone(true)
    cardShut()
    query = ""; summon = -1; ring = false
    asking = { name: s.name, last: s.kind === "last", left: false }
    if (asking.last) desktop.restoreSession(replace === true, false)
    else desktop.openSession(s.slug, replace === true)
  }
  function sessionOver(fine) {
    var a = asking
    asking = null
    if (a && fine && !a.left && target === 1 && !bloom && !summoned) leave() // all of it was here
  }
  // Kept a while after things changed, so that what closes on the way out is not what is kept.
  function keepSession() { if (prefs.onLogin !== "off") keepLater.restart() }
  Timer { id: keepLater; interval: 4000; onTriggered: if (root.prefs.onLogin !== "off") root.desktop.autosave() }
  // On an empty desktop it is offered, or comes back by itself: once, right after the login.
  readonly property bool offers: prefs.onLogin !== "off" && last !== null && !last.restored && snap !== null && wins.length === 0 && query === "" && !cardOpen && !bloom && !asking && !summoned
  property bool cameBack: false
  onLastChanged: if (last && !cameBack) { cameBack = true; comeBack.restart() }
  Timer {
    id: comeBack
    interval: 1500
    onTriggered: if (root.prefs.onLogin === "auto" && root.last && !root.last.restored && root.last.fresh && root.desktop.bare()) root.desktop.restoreSession(false, true)
  }

  // Saved ones that are not open turn up in the search, below what is.
  property int summon: -1      // which of those the keyboard is at
  readonly property var summons: {
    if (query === "") return []
    var open = Object.keys(called).map(function(k) { return called[k].toLowerCase() })
    var fits = function(s) { return s.name.toLowerCase().indexOf(query) !== -1 }
    return saved.filter(function(s) { return fits(s) && open.indexOf(s.name.toLowerCase()) === -1 }).slice(0, 3)
      .concat(sessions.map(function(s) { return Object.assign({ kind: "session" }, s) }).concat(last ? [Object.assign({}, last, { kind: "last", name: strings.t("session.last") })] : []).filter(fits).slice(0, 3))
  }
  function found() { return all.some(hit) || ids.some(meant) }
  function summonOne(s) {
    if (s && s.kind) { summonSession(s); return }
    if (!s || target !== 1 || held || dropped || swapped || bloom || asking) return
    editDone(true)
    cardShut()
    // Where you are will do, if there is nothing here.
    var n = cur === snap.cur && !on(cur).length && !named(cur) ? cur : nextFree(), token = "o" + Date.now()
    if (!desktop.openSaved(s.slug, n, token)) return
    sprout(token, n, s.name, true, false)
  }

  // ---- going to a workspace that is being opened, or that someone asked for
  // Up, if we are not there yet, and straight towards it. The workspace takes its place
  // among the others, which step back, with its name, empty until everything on it is
  // there and has been drawn. Once that is all to be seen, a moment to look at it, and
  // down into it. Unless you went somewhere else meanwhile: then it is finished all the
  // same, and you stay where you are.
  //
  // summoned is where we are to land, bloom the workspace as it is shown:
  // { token, ws, name, made: it is being opened, lifted: we came up for it, grown: it has
  //   its place, ready, landing, fading, last,
  //   all: [{ ws, name, fresh, ready, at }], for a session those of it, or just the one,
  //   gone: those that fade }
  property var summoned: null // { token, name, made, ws: once it can be gone to, first, tries, at }
  property var bloom: null
  property real unveil: 1     // its windows, once there are pictures of them
  function kin(ws) { for (var i = 0; bloom && i < bloom.all.length; i++) if (bloom.all[i].ws === ws) return bloom.all[i]; return null }
  // Those of a session each fill up on their own.
  property var veils: ({})
  function veil(ws) { return !kin(ws) || bloom.arranged ? 1 : bloom.all.length === 1 ? unveil : 1 - Math.pow(1 - (veils[ws] || 0), 3) }
  function pictured(ws) { for (var i = 0; i < thumbs.count; i++) { var t = thumbs.itemAt(i); if (t && t.w && t.w.ws === ws && !t.ready) return false } return true }
  // The ones all this is about, for as long as it is.
  readonly property var spots: bloom && bloom.grown && !bloom.fading && (summoned || bloom.landing) && (prefs.view !== "spread" || bloom.ready) ? bloom.all.map(function(m) { return m.ws }) : []
  readonly property int spot: spots.length ? bloom.ws : 0
  property var lits: []        // the last of those
  function lit(ws) { return lits.indexOf(ws) !== -1 }
  onSpotsChanged: { if (spots.length) lits = spots; tick.start() }
  property var glows: []       // and the ones with an outline, also while that fades
  onBloomChanged: if (bloom && bloom.grown) { var l = bloom.all.map(function(m) { return m.ws }); if (l.join() !== glows.join()) glows = l }
  // Springs, see step(): how far the others have stepped back, and how much of it is
  // there and how large. All of it goes with p, so that the desktop itself never shows any.
  property var hush: ({ x: 0, v: 0 })
  property var petal: ({ x: 1, v: 0 })
  property var swell: ({ x: 1, v: 0 })
  readonly property real quiet: 1 - 0.52 * hush.x * Math.max(0, Math.min(1, p * 1.6))
  readonly property real swellTo: spot && !bloom.landing && !(bloom.made && bloom.ready) ? 1.02 : 1
  onSwellToChanged: tick.start()
  // Its outline and its name are there sooner than what is written on the others.
  readonly property real early: Math.max(0.002, Math.min(1, (p - 0.3) / 0.35))
  function bloomStep(dt) {
    var go = function(s, to, w) {
      if (s.x === to && s.v === 0) return s
      var n = still ? [0, 0] : Motion.spring(s.x - to, s.v, w, dt)
      return Math.abs(n[0]) < 0.0004 && Math.abs(n[1]) < 0.004 ? { x: to, v: 0 } : { x: to + n[0], v: n[1] }
    }
    var a = go(hush, spot ? 1 : 0, spot ? 36 : 40), b = go(petal, p > 0.3 || petal.x > 0 ? 1 : 0, 24), c = go(swell, swellTo, 17)
    var busy = a !== hush || b !== petal || c !== swell
    if (a !== hush) hush = a
    if (b !== petal) petal = b
    if (c !== swell) swell = c
    if (bloom && bloom.made && bloom.all.length > 1) {
      var next = null
      bloom.all.forEach(function(m) {
        var x = veils[m.ws] || 0
        if (!(m.ready || bloom.ready) || x >= 1) return
        busy = true
        if (!pictured(m.ws) && Date.now() - (m.at || 0) < 500) return
        next = next || Object.assign({}, veils)
        next[m.ws] = still ? 1 : Math.min(1, x + dt / 0.22)
      })
      if (next) veils = next
    }
    return busy
  }
  function blooming(ws) { var m = kin(ws); return m !== null && bloom.made && !bloom.ready && !m.ready }
  function bloomed(change) { if (bloom) bloom = Object.assign({}, bloom, change) }
  function sprout(token, ws, name, made, lifted, all, last) {
    witherOver.stop(); goBack.stop(); unveiling.stop()
    veils = {}
    bloom = {
      all: (all || [[ws, name]]).map(function(a) { return { ws: Math.round(a[0]), name: String(a[1] || ""), fresh: false, ready: !made, at: 0 } }), last: last === true, gone: [],
      token: token, ws: ws, name: name, made: made, lifted: lifted, grown: false, ready: !made, landing: false, fading: false
    }
    summoned = { token: token, name: name, made: made, ws: made ? 0 : ws, first: "", tries: 0, at: 0 }
    unveil = made ? 0 : 1
    query = ""; summon = -1; ring = false
    plant()
    if (!made) descend.restart()
  }
  // `liftoff open` asks for it.
  function wanted(what, token, ws, name, wait, all, last) {
    if (what === "cancel") { if (bloom && bloom.token === token) wither(); else giveUp(token); return }
    var a = asking
    asking = null
    // You asked for it here, and left before it came: it is finished without you.
    if (a && a.left && what === "open") { desktop.answer(token, "coming"); desktop.build(token, wait); return }
    var up = target === 1, there = what === "focus"
    if (!(ws > 0) || swiping || (!shown && desktop.fullscreen) || desktop.elsewhere(ws) || (!there && what !== "open") || !begin()) { desktop.answer(token, "no"); return }
    desktop.answer(token, "coming")
    editDone(true)
    cardShut()
    handsOn() // this goes before what was being arranged
    if (!there) desktop.build(token, wait)
    sprout(token, ws, name, !there, !up, all, last)
    if (!up) { aim(1); openW = 23 } // nobody's hand is waiting for this one
  }
  // It has its place from the start, and that is where the way up leads: one movement.
  function plant() {
    var ws = bloom.ws, up = p > 0.02, fresh = bloom.all.filter(function(m) { return ids.indexOf(m.ws) === -1 }).map(function(m) { return m.ws })
    var change = function() {
      snap = withBloom(Object.assign({}, snap, { ids: ids.slice() }))
      if (prefs.view === "strip") look = ws
      if (!up) { pan = middle(ws); panStop() } // on the desktop nothing shows of that
    }
    bloomed({ grown: true, all: bloom.all.map(function(m) { return Object.assign({}, m, { fresh: fresh.indexOf(m.ws) !== -1 }) }) })
    petal = { x: fresh.length ? 0 : 1, v: 0 }
    swell = { x: fresh.length ? 0.94 : 1, v: 0 }
    if (!up) { change(); compose(); return }
    // Where the + was, if they come after all others.
    var d = disp.plus, w = snap.area.w, from = {}, end = ids[ids.length - 1]
    if (prefs.view === "grid" && d && d.o) fresh.forEach(function(n) { if (n > end) from["p" + n] = { x: d.x, y: d.y, k: d.nw / w, nw: w, nh: snap.area.h, o: 0.01 } })
    rebase(change, from)
    reveal(ws)
    slowly(18)
  }
  // One after the other, if there are several.
  function petalOf(m) {
    var n = bloom.all.length
    return !m.fresh ? 1 : n === 1 ? petal.x : Math.max(0, Math.min(1, petal.x * 1.6 - 0.6 * bloom.all.indexOf(m) / (n - 1)))
  }
  function slowly(pace) { for (var k in off) { off[k].pace = pace; off[k].calm = true } }
  function shrunk(r) { var z = 0.8; return { x: r.x + r.nw * r.k * (1 - z) / 2, y: r.y + r.nh * r.k * (1 - z) / 2, k: r.k * z, nw: r.nw, nh: r.nh, o: 0 } }
  function withBloom(s) {
    if (bloom && bloom.grown && !bloom.fading) bloom.all.forEach(function(m) { if (s.ids.indexOf(m.ws) === -1) s.ids.push(m.ws) })
    s.ids.sort(function(a, b) { return a - b })
    return s
  }
  // It did not work out, or it is not coming.
  function wither() {
    var back = bloom.lifted && summoned !== null
    summoned = null
    giveUp(bloom.token)
    descend.stop(); unveiling.stop()
    var gone = shown && snap && bloom.grown ? bloom.all.map(function(m) { return m.ws }).filter(function(n) { return ids.indexOf(n) !== -1 && n !== cur && !on(n).length }) : []
    if (gone.length) {
      if (gone.indexOf(look) !== -1) rebase(function() { look = cur })
      var v = {}
      bloom.all.forEach(function(m) { v[m.ws] = gone.indexOf(m.ws) === -1 ? 1 : 0 })
      veils = v
      rebase(function() { bloomed({ fading: true, gone: gone }) })
      witherOver.restart()
    } else {
      rebase(function() { bloom = null })
      unveil = 1
    }
    if (back) goBack.restart()
  }
  Timer {
    id: witherOver
    interval: 170
    onTriggered: {
      var b = root.bloom
      if (!b || !b.fading) return
      if (!root.shown || !root.snap) { root.bloom = null; root.unveil = 1; return }
      root.unveil = 1
      root.rebase(function() { root.bloom = null; root.snap = Object.assign({}, root.snap, { ids: root.ids.filter(function(n) { return b.gone.indexOf(n) === -1 }) }) })
    }
  }
  Timer { id: goBack; interval: 420; onTriggered: if (root.target === 1 && !root.held && !root.bloom && !root.ring && !root.query) root.leave() }

  // ---- things being arranged, by `liftoff apply` and the like: seen from above
  // Up, a moment to see how it was, and then all of it at once: every window on its way to
  // where it goes, workspaces with their new numbers and names, new ones growing and those
  // left empty shrinking away. A moment to see how it is now, and down into the window you
  // were in, wherever that is. Until the command says it is done nothing moves here, or
  // you would see it come about in bits.
  //
  // { token, went: old number -> new, tiles: it lays some out, hold: it is at work, names: those it has given, until we show them, first, ws, tries }
  property var arranging: null
  readonly property bool holding: arranging !== null && arranging.hold
  property var flying: ({})    // windows on their way to another workspace
  property var coming: ({})    // windows new here, of which there is no picture yet
  property var ghosts: ({})    // workspaces that are no more, on their way out: number -> where to
  readonly property var ghostly: Object.keys(ghosts).map(Number).filter(function(n) { return ids.indexOf(n) === -1 })
  readonly property int glidePace: 13
  function arrange(token, ws, name, all, went, tiles) {
    var up = target === 1, busy = swiping || held || dropped || swapped || editing || cardOpen || query !== "" || bloom || summoned || asking || arranging || stays
    if (!(ws > 0) || (up && busy) || (!up && (swiping || (!shown && desktop.fullscreen))) || desktop.elsewhere(ws) || !begin()) { desktop.answer(token, "no"); return }
    desktop.answer(token, "coming")
    witherOver.stop(); goBack.stop(); unveiling.stop(); descend.stop()
    veils = {}; unveil = 1; ghosts = {}; flying = {}
    arranging = { token: token, went: went, tiles: tiles, hold: false, names: null, first: "", ws: 0, tries: 0 }
    bloom = {
      all: all.map(function(a) { return { ws: Math.round(a[0]), name: "", fresh: false, ready: true, at: 0 } }), last: false, gone: [],
      token: token, ws: ws, name: name, made: false, arranged: true, lifted: !up, grown: false, ready: true, landing: false, fading: false
    }
    summoned = { token: token, name: name, made: false, arranged: true, ws: 0, first: "", tries: 0, at: 0 }
    ring = false
    if (up && p > 0.985) { atWork(); return }
    if (!up) { aim(1); openW = 23 }
    upSince = 0
    upSoon.restart()
  }
  property real upSince: 0
  Timer {
    id: upSoon
    interval: 16; repeat: true
    onTriggered: {
      if (!root.arranging || root.target !== 1) { stop(); return } // down again: hide() says so
      if (root.swiping || root.p < 0.985 || !root.onScreen) return
      if (!root.upSince) root.upSince = Date.now()
      if (Date.now() - root.upSince < 190) return
      stop()
      root.atWork()
    }
  }
  function atWork() {
    arranging = Object.assign({}, arranging, { hold: true })
    // Where windows go, Hyprland would go too when the overview is left.
    var to = Object.assign({}, sent)
    bloom.all.forEach(function(m) { if (m.ws !== cur) to[m.ws] = true })
    sent = to
    desktop.stopped = true
    desktop.keeping = true
    workOver.restart()
    workNow.restart()
  }
  Timer { id: workNow; interval: 50; onTriggered: if (root.holding) root.desktop.answer(root.arranging.token, "up") } // the pictures have been kept by then
  Timer { id: workOver; interval: 3000; onTriggered: if (root.holding) { if (root.bloom && root.bloom.token === root.arranging.token) root.wither(); else root.giveUp(root.arranging.token) } } // it was stopped halfway
  // Nothing comes of showing it, so things are again as they are.
  function giveUp(token) {
    var a = arranging
    if (!a || a.token !== token) return
    arranging = null
    upSoon.stop(); workOver.stop(); workDone.stop(); workNow.stop()
    desktop.keeping = desktop.stopped = false
    if (!a.hold) return
    if (a.names) takeNames(a.names)
    follow()
  }
  // It is done.
  function arranged(token, ws, first) {
    var s = summoned && summoned.token === token
    desktop.answer(token, s ? "here" : "stayed")
    if (!holding || arranging.token !== token) return
    arranging = Object.assign({}, arranging, { ws: ws, first: first })
    desktop.refresh()
    workDone.restart()
  }
  Timer {
    id: workDone // Hyprland has said by now where everything is
    interval: 70
    onTriggered: {
      var a = root.arranging, s = a && a.first && root.shown ? root.desktop.snapshot() : null
      if (!a) return
      // Or it has not after all.
      if (s && a.tries++ < 5 && s.wins.concat(s.tucked).some(function(w) { return w.id === a.first && w.ws !== a.ws && w.ws !== tray })) { root.desktop.refresh(); interval = 40; restart(); return }
      interval = 70
      root.rearrange()
    }
  }
  function rearrange() {
    var a = arranging, now = function(n) { return a.went[n] || n }, had = ids, before = disp, at = {}, from = {}
    workOver.stop()
    arranging = null
    desktop.stopped = false
    if (a.names) takeNames(a.names)
    if (!shown || !snap) return
    all.forEach(function(w) { at[w.id] = now(w.ws) })
    var mine = bloom && bloom.token === a.token
    follow(from, function() {
      var gone = {}, fly = {}
      had.forEach(function(n) {
        var d = before["p" + n], to = now(n)
        if (!d) return
        if (to !== n) from["p" + to] = d
        if (ids.indexOf(to) === -1) gone[to] = shrunk(d)
      })
      ghosts = gone
      all.forEach(function(w) { if (at[w.id] && at[w.id] !== w.ws) fly[w.id] = true })
      flying = fly
      var fresh = {}
      all.forEach(function(w) { if (!at[w.id]) fresh[w.id] = true })
      coming = Object.assign({}, coming, fresh)
      if (mine) bloomed({ grown: true, all: bloom.all.filter(function(m) { return ids.indexOf(m.ws) !== -1 }) })
      var out = place(p)
      ids.forEach(function(n) { if (!had.some(function(o) { return now(o) === n })) from["p" + n] = shrunk(out["p" + n]) })
    })
    if (mine && !bloom.grown) bloomed({ grown: true })
    for (var k in off) { off[k].pace = glidePace; off[k].calm = true }
    // Those that go elsewhere set off one after the other, in the order they are on the screen.
    var l = Object.keys(flying).filter(function(id) { return off["w" + id] }).sort(function(x, y) { var c = before["w" + x], d = before["w" + y]; return c.x - d.x || c.y - d.y })
    l.forEach(function(id, i) { off["w" + id].wait = l.length < 2 ? 0 : Math.min(0.045 * i, 0.27 * i / (l.length - 1)) })
    var s = summoned
    if (!s || s.token !== a.token) return
    s.ws = a.ws; s.first = a.first
    descend.restart()
  }
  function atRest() {
    for (var k in off) { var o = off[k]; if (o.wait > 0 || Math.abs(o.x) > 3 || Math.abs(o.y) > 3 || Math.abs(o.k) > 0.003 || Math.abs(o.nw) > 6 || Math.abs(o.nh) > 6) return false }
    return true
  }
  Timer { id: forget; interval: 1500; onTriggered: if (!root.arranging && !(root.bloom && root.bloom.arranged)) root.desktop.keeping = false }
  // You have taken something in hand: then you stay.
  function handsOn() {
    if (!summoned || !summoned.arranged || !summoned.ws) return
    descend.stop()
    desktop.answer(summoned.token, "stayed")
    summoned = null
    flying = {}
    rebase(function() { bloom = null })
    forget.restart()
  }

  // One workspace of a session is done.
  function filled(token, was, ws) {
    if (!bloom || bloom.token !== token) return
    bloomed({ ws: bloom.ws === was ? ws : bloom.ws, all: bloom.all.map(function(m) { return m.ws === was ? Object.assign({}, m, { ws: ws, ready: true, at: Date.now() }) : m }) })
    follow()
    tick.start()
  }
  // It is all there, or it never will be.
  function arrived(token, ws, first, fine) {
    var b = bloom && bloom.token === token ? bloom : null, s = summoned && summoned.token === token ? summoned : null
    if (!fine) { if (b) wither(); return }
    desktop.answer(token, s ? "here" : "stayed")
    if (b && b.all.length === 1) bloomed({ ws: ws, ready: true, all: [Object.assign({}, b.all[0], { ws: ws })] })
    else if (b) bloomed({ ws: ws, ready: true })
    if (!s) unveil = 1
    if (!shown || !snap) { if (b) bloom = null; return }
    var from = {}
    if (!b && ids.indexOf(ws) === -1) from["p" + ws] = cellOf(ws)
    follow(from)
    if (!s) { if (b) bloom = null; return }
    // Those of which nothing came.
    var none = b && b.all.length > 1 ? b.all.map(function(m) { return m.ws }).filter(function(n) { return n !== cur && n !== ws && !on(n).length }) : []
    if (none.length) rebase(function() {
      bloomed({ all: bloom.all.filter(function(m) { return none.indexOf(m.ws) === -1 }) })
      if (bloom.all.length === 1) unveil = veils[bloom.all[0].ws] || 0
      snap = Object.assign({}, snap, { ids: ids.filter(function(n) { return none.indexOf(n) === -1 }) })
    })
    s.ws = ws; s.first = first
    descend.restart()
  }
  Timer {
    id: descend
    interval: 16
    repeat: true
    onTriggered: {
      var s = root.summoned, b = root.bloom
      if (!s || !s.ws || !b) { stop(); return }
      if (s.arranged && root.held && root.held.moved) { root.handsOn(); return }
      // With something in hand it can wait.
      if (root.swiping || root.held || root.dropped || root.swapped || root.editing || root.cardOpen) return
      if (!s.at) {
        if (!b.grown || root.p < 0.985) return
        // Pictures first, and it is in its place, but not at any price.
        var o = root.off["p" + s.ws], ready = !o || (Math.abs(o.x) < 3 && Math.abs(o.y) < 3 && Math.abs(o.k) < 0.003)
        ready = ready && root.pictured(s.ws) && b.all.every(function(m) { return root.pictured(m.ws) })
        if (s.arranged) ready = ready && root.atRest()
        if (!ready && s.tries++ < (s.arranged ? 110 : 28)) return
        if (s.arranged) { s.at = Date.now(); root.flying = {}; return }
        // And all of it to be seen: we never go down into something half there.
        if (b.all.length > 1 && b.made) { if (b.all.some(function(m) { return !(root.veils[m.ws] >= 1) })) { tick.start(); return } }
        else if (root.unveil < 1) { if (!unveiling.running) unveiling.restart(); return }
        s.at = Date.now()
        return
      }
      if (Date.now() - s.at < (s.arranged ? 480 : b.all.length > 1 ? 380 : s.made ? 200 : 260)) return
      stop()
      root.touchdown(s)
    }
  }
  NumberAnimation { id: unveiling; target: root; property: "unveil"; to: 1; duration: Style.duration(170); easing.type: Easing.OutCubic }
  function touchdown(s) {
    var w = s.arranged ? win(s.first) : null
    if (w) s.ws = w.ws // should it have gone on meanwhile
    if (s.ws === tray) s.ws = cur
    if (ids.indexOf(s.ws) === -1) { // on another monitor after all
      bloom = null
      summoned = null
      sent = {}
      leave()
      if (s.arranged && s.first) { desktop.land(s.first, 900); desktop.focusWindow(s.first) }
      else desktop.focusWorkspace(s.ws)
      // As the overview lets go of the keyboard, Hyprland gives it to a window on this monitor again.
      if (s.arranged && s.first) chosen = { id: s.first, until: Date.now() + 900, tries: 0 }
      far = { token: s.token, ws: s.ws, first: s.arranged ? s.first : "" }
    } else {
      bloomed({ landing: true })
      jump(s.ws, win(s.first) ? s.first : favourite(s.ws), 25)
      // Whoever asked may go on to somewhere else as soon as we are down.
      if (chosen) chosen.until = Date.now() + 350
    }
  }
  property var far: null // where to, on another monitor
  function down() {
    if (far) {
      var f = far
      far = null
      if (target === 0) { if (f.first) desktop.focusWindow(f.first); else desktop.focusWorkspace(f.ws) }
      desktop.answer(f.token, target === 0 ? "landed" : "stayed")
    }
    if (!bloom || !bloom.landing) return
    var token = bloom.token
    bloom = null
    desktop.answer(token, "landed")
  }

  onIdsChanged: if (editing && ids.indexOf(editing) === -1) editDone(false)

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Loader {
    id: hypr
    active: root.desktop === null || root.desktop === hypr.item
    source: "HyprDesktop.qml"
  }

  // ---- what is on the desktop
  readonly property bool themed: stored.icons === "themed"
  onThemedChanged: if (snap) names()
  function names() { titles = Layout.names(all, themed) }
  function win(id) { for (var i = 0; i < all.length; i++) if (all[i].id === id) return all[i]; return null }
  function on(ws) { return wins.filter(function(w) { return w.ws === ws }) }
  function hit(w) { return query === "" || (titles[w.id] + " " + w.title + " " + w.cls).toLowerCase().indexOf(query) !== -1 || meant(w.ws) }
  // Is it this workspace by name that is looked for?
  function meant(ws) { return ws === tray ? query.length > 2 && strings.t("scratchpad").toLowerCase().indexOf(query) === 0 : query !== "" && named(ws).toLowerCase().indexOf(query) !== -1 }
  // The one you were in, when the scratchpad is what you came from.
  function front() { return snap.tuckedUp ? tucked.slice().sort(function(a, b) { return a.order - b.order })[0].id : favourite(cur) }
  function favourite(ws) {
    var l = on(ws).sort(function(a, b) { return a.order - b.order })
    return l.length ? l[0].id : ""
  }

  function follow(grown, then) {
    if (!shown || !desktop || holding) return
    var s = desktop.snapshot()
    if (!s || (snap && s.monitor !== snap.monitor)) return
    if (swapped) {
      if (s.wins.concat(s.tucked).some(function(w) { return swapped[w.id] && swapped[w.id] !== w.ws })) return // not come through yet
      swapped = null
      swapGiveUp.stop()
    }
    if (going && target === 0 && s.cur !== going.ws && (s.cur === going.from || sent[s.cur])) goAgain()
    // Until it is dropped, a held window stays where it was picked up.
    var from = grown || {}
    if (shows && Date.now() < shows.until) s.tuckedUp = shows.up && s.tucked.length > 0
    if (dropped) {
      var l = s.wins.concat(s.tucked).filter(function(v) { return dropped.at[v.id] !== undefined }), o = dropped.was
      if (l.some(function(w) { return w.ws !== dropped.ws || (o && w.x === o.x && w.y === o.y && w.w === o.w && w.h === o.h) })) return // the move has not come through yet
      l.forEach(function(w) { from["w" + w.id] = dropped.at[w.id] })
      dropped = null
      dropGiveUp.stop()
    }
    // Mid-landing the real workspace is already the new one; otherwise it only
    // changes under us if a shortcut did it, and then we follow.
    rebase(function() {
      if (s.ids.indexOf(cur) === -1) { s.ids.push(cur); s.ids.sort(function(a, b) { return a - b }) }
      withBloom(s)
      if (target === 1 && s.cur !== snap.cur) { cur = s.cur; look = s.cur }
      var was = all
      snap = s
      loft(was)
      if (ids.indexOf(look) === -1) look = cur
      if (sel && !win(sel)) sel = trayUp && tucked.length ? tucked[Math.min(trayAt, tucked.length - 1)].id : favourite(look)
      names()
      if (then) then()
    }, from)
    if (closing && !win(closing)) closing = ""
    if (held && held.all && !tucked.length) cancelDrag() // all of it closed meanwhile
    flingOver()
  }
  Connections {
    target: root.desktop
    ignoreUnknownSignals: true
    function onChanged() { root.follow() }
    function onToggled() { root.toggle() }
    function onStayed(list, front) { root.stayed(list, front) }
    function onKept(ws, fine) { if (root.kept && root.kept.ws === ws) { root.kept = fine ? { ws: ws, done: true } : null; keptOver.interval = 1300; keptOver.restart() } }
    function onOpened(token, ws, first, fine) { root.arrived(token, ws, first, fine) }
    function onWanted(what, token, ws, name, wait, all, last) { root.wanted(what, token, ws, name, wait, all, last) }
    function onArranging(token, ws, name, all, went, tiles) { root.arrange(token, ws, name, all, went, tiles) }
    function onArranged(token, ws, first) { root.arranged(token, ws, first) }
    function onPartly(token, was, ws) { root.filled(token, was, ws) }
    function onSessionOver(fine) { root.sessionOver(fine) }
    function onSessionKept(name, fine) { savedCard.kept(name, fine) }
    function onCounted(used, there, at) { root.counted(used, there, at) }
    function onRested() { root.prepare(); root.keepSession() }
    function onWent(n) { root.went(n) }
    function onCloseKey() { root.closeOne() }
    function onMoveKey(slot) { root.sendOne(slot) }
    function onFocused(id) { root.keep(id) }
    function onGrab(down) { if (!down) root.lift(pointer.mouseX, pointer.mouseY); else if (pointer.containsMouse) root.press(pointer.mouseX, pointer.mouseY) }
    function onSwipe(kind, a, b) {
      if (kind === "begin") root.swipeBegin()
      else if (kind === "update") root.swipeMove(a, b)
      else if (kind === "end") root.swipeEnd(a !== 0)
    }
  }

  // ---- geometry
  function layout(at, wins) { return Layout.compute({ view: prefs.view, p: at, cur: cur, look: look, area: snap.area, ids: ids, wins: wins, pan: pan }) }

  // ---- the grid, when it is wider than the screen: scrolled sideways, along with two fingers. Let go, and it goes to the next column
  property real pan: 0
  property real panVel: 0      // px per second
  property real panStamp: 0
  property bool panHeld: false // fingers are on it
  property var panGoal: null   // where it is going by itself
  property real notches: 0     // of a mouse wheel, until there is a whole one
  function panStop() { panVel = 0; panHeld = false; panGoal = null }
  readonly property bool wide: prefs.view === "grid" && snap !== null
  function gridOf() { return Layout.grid(snap.area, ids.length) }
  function middle(ws) {
    if (!snap) return 0
    var R = gridOf()
    return Math.max(0, Math.min(R.max, Layout.spot(R, Math.max(0, ids.indexOf(ws))).c * R.step + R.w / 2 - R.view / 2))
  }
  // Brings a workspace chosen with the keyboard into sight.
  function reveal(ws) {
    if (!wide || !(ws > 0)) return
    var R = gridOf(), x = Layout.spot(R, Math.max(0, ids.indexOf(ws))).c * R.step
    if (x < pan || x + R.w > pan + R.view) { panStop(); rebase(function() { pan = Math.max(0, Math.min(R.max, x < pan ? x : x + R.w - R.view)) }) }
  }
  function scroll(dx, dy, fingers) {
    if (!wide || target !== 1 || swiping || cardOpen || editing) return
    var R = gridOf(), by = -(Math.abs(dx) >= Math.abs(dy) ? dx : dy), now = Date.now()
    if (!by || !R.max) return
    if (!fingers) {
      // A notch of a wheel is a column. Fine wheels send parts of one.
      if (now - panStamp > 300 || notches * by < 0) notches = 0
      panStamp = now; notches += by
      if (Math.abs(notches) < 120) return
      var from = panGoal === null ? pan : panGoal
      panHeld = false; panGoal = Motion.stop(Layout.stops(R), from, Math.sign(notches) * 400, 0); notches %= 120
      tick.start(); return
    }
    // As far as the swipe up takes, one column.
    var edge = (pan < 0 && by < 0) || (pan > R.max && by > 0)
    if (!edge) by *= Math.max(1, R.step / travel)
    panHeld = true; panGoal = null
    var dt = Math.max(6, Math.min(40, now - panStamp)) / 1000
    panVel = now - panStamp > 80 ? by / 0.016 * 0.5 : panVel + (by / dt - panVel) * 0.4
    panStamp = now
    // The ends give a little, and pull back.
    if (edge) by *= 0.35
    pan += by
    if (held && held.moved) retarget(held, held.x, held.y)
    compose()
    tick.start()
  }
  function panLetGo(v) {
    if (!panHeld) return
    var R = gridOf()
    panHeld = false
    panGoal = Motion.stop(Layout.stops(R), pan, v, 0.12)
    panVel = Motion.landing(v, panGoal - pan, motion.pan)
    tick.start()
  }
  function panStep(dt) {
    if (!wide) return false
    var R = gridOf(), end = Math.max(0, Math.min(R.max, pan))
    if (held && held.moved && R.max) {
      // Holding something at the edge scrolls on.
      var l = held.x - snap.area.x, r = snap.area.x + snap.area.w - held.x, near = 80
      var push = l < near ? -(near - Math.max(0, l)) / near : r < near ? (near - Math.max(0, r)) / near : 0
      panStop()
      if (!push || (push < 0 && pan <= 0) || (push > 0 && pan >= R.max)) return false
      pan = Math.max(0, Math.min(R.max, pan + push * 1500 * dt))
      retarget(held, held.x, held.y)
      return true
    }
    // Fingers that rest do not say so.
    if (panHeld && Date.now() - panStamp > 140) panLetGo(0)
    if (panHeld) return true
    if (panGoal === null) { if (end === pan) return false; panGoal = end }
    var goal = Math.max(0, Math.min(R.max, panGoal)), s = still ? [0, 0] : Motion.spring(pan - goal, panVel, motion.pan, dt)
    pan = goal + s[0]; panVel = s[1]
    if (Math.abs(s[0]) > 0.3 || Math.abs(panVel) > 5) return true
    pan = goal; panStop()
    return false
  }

  function nearer(out, ws, z, up) {
    var q = out["p" + ws], mx = q.x + q.nw * q.k / 2, my = q.y + q.nh * q.k / 2
    var grow = function(o) { o.x = mx + (o.x - mx) * z; o.y = my + (o.y - my) * z - up; o.k *= z }
    if (prefs.view !== "spread") on(ws).forEach(function(w) { if (out["w" + w.id]) grow(out["w" + w.id]) })
    grow(q)
    return q
  }
  function place(at) {
    var out = layout(at, wins)
    var q = risen ? out["p" + risen] : null
    // Towards you by a few px, whatever its size.
    if (q) nearer(out, risen, 1 + 7 / Math.max(120, q.nw * q.k), 2)
    if (bloom && bloom.grown && !bloom.fading) bloom.all.forEach(function(m) { if (out["p" + m.ws]) nearer(out, m.ws, 1 + (swell.x - 1) * Math.max(0, Math.min(1, at)), 0).o *= petalOf(m) })
    for (var g in ghosts) if (!out["p" + g]) out["p" + g] = ghosts[g]
    if (bloom && bloom.fading) bloom.gone.forEach(function(n) { if (out["p" + n]) out["p" + n] = shrunk(out["p" + n]) })
    part(out)
    trayPlace(out, at)
    return out
  }
  // Where each workspace is in reading order; in the strip the large one counts
  // where its gap is.
  function slots(out) {
    return ids.map(function(n) {
      var r = prefs.view === "strip" && n === look ? out.ghost : out["p" + n]
      return { x: r.x, y: r.y, w: r.nw * r.k, h: r.nh * r.k }
    })
  }
  // A window held between two workspaces: they move apart, and a slot opens for
  // the new one. gap is { at: place in the order, by: the neighbour, after }.
  property var gap: null
  property var slotWas: null
  function part(out) {
    out.slot = slotWas ? Object.assign({}, slotWas, { o: 0 }) : { x: 0, y: 0, k: 1, nw: 0, nh: 0, o: 0 }
    if (!gap || gap.at === ids.length) return // at the end there is the + already
    var R = slots(out), n = R[gap.by], strip = prefs.view === "strip", g = strip ? 16 : 26, w = strip ? 62 : 84, edge = gap.after ? n.x + n.w : n.x
    var x = Math.max(snap.area.x + 8, Math.min(snap.area.x + snap.area.w - w - 8, edge + (gap.after ? g : -g) / 2 - w / 2))
    var right = Infinity, left = -Infinity, row = function(r) { return Math.abs(r.y - n.y) < 4 }
    R.forEach(function(r) { if (row(r)) { if (r.x >= edge - 1) right = Math.min(right, r.x); else left = Math.max(left, r.x + r.w) } })
    var dr = Math.max(0, x + w + 8 - right), dl = Math.min(0, x - 8 - left)
    ids.forEach(function(id, i) {
      if (!row(R[i])) return
      var d = R[i].x >= edge - 1 ? dr : dl
      if (prefs.view === "strip" && id === look) { out.ghost.x += d; return }
      out["p" + id].x += d
      on(id).forEach(function(v) { out["w" + v.id].x += d })
    })
    if (row({ y: out.plus.y }) && out.plus.x >= edge) out.plus.x += dr
    out.slot = { x: x, y: n.y, k: 1, nw: w, nh: n.h, o: 1 }
  }
  function openGap(to) {
    var same = to && gap ? to.at === gap.at && to.by === gap.by : !to && !gap
    if (same) return
    if (gap) slotWas = place(p).slot
    var from = {}
    if (to) {
      var keep = gap
      gap = to
      var s = place(p).slot
      gap = keep
      from.slot = { x: s.x + s.nw / 2, y: s.y, k: 1, nw: 0, nh: s.nh, o: 0 }
    }
    rebase(function() { gap = to }, from)
    for (var k in off) off[k].pace = 42
  }
  // Which workspace a held window is over, or else the gap it would open. Asked of
  // the layout before anything moved apart, or the answer would chase itself.
  function aimAt(x, y, own) {
    var out = layout(p, []), R = slots(out), n = -1
    if (prefs.view === "strip") { var b = out["p" + look]; if (inside({ x: b.x, y: b.y - headH, w: b.nw * b.k, h: b.nh * b.k + headH }, x, y)) return { over: look } }
    var end = { over: -1, gap: { at: ids.length, by: ids.length - 1, after: true } }, q = out.plus
    if (q.o && inside({ x: q.x, y: q.y - headH, w: q.nw, h: q.nh + headH }, x, y)) return end
    for (var i = 0; i < R.length; i++) {
      var r = R[i], e = ids[i] === own ? 0 : Math.min(18, r.w * 0.1)
      if (y < r.y - headH || y > r.y + r.h) continue
      if (x >= r.x + e && x <= r.x + r.w - e) return { over: ids[i] }
      if (n < 0 || x > r.x + r.w / 2) n = i
    }
    if (n < 0) return end
    var after = x > R[n].x + R[n].w / 2
    if (after && x > R[n].x + R[n].w + 60) return end // that is no longer between anything
    if (after) {
      // Beside a new column the next one along is not the next in number: go by
      // the one to the right, so it ends up where the gap opened.
      var next = -1
      for (var j = 0; j < R.length; j++) if (Math.abs(R[j].y - R[n].y) < 4 && R[j].x > R[n].x && (next < 0 || R[j].x < R[next].x)) next = j
      if (next > n + 1) { n = next; after = false }
      else if (next < 0 && q.o && Math.abs(q.y - R[n].y) < 4) return end
    }
    return { over: -1, gap: { at: after ? n + 1 : n, by: n, after: after } }
  }
  // What dropping there would do. Nothing, for a window already alone right there.
  function roomFor(h, g) {
    var i = ids.indexOf(h.from)
    if (i >= 0 && h.from !== cur && on(h.from).length === 1 && (g.at === i || g.at === i + 1)) return null
    var plan = Layout.insert(desktop.used().concat(ids), g.at ? ids[g.at - 1] : 0, g.at < ids.length ? ids[g.at] : Infinity, cur)
    return plan && plan.moves.every(function(m) { return ids.indexOf(m[0]) !== -1 }) ? plan : null
  }
  function slope(a) {
    if (vel === 0 || still) return {}
    var b = place(p + vel * 0.001), v = {}
    for (var k in a) if (b[k]) { v[k] = {}; for (var i = 0; i < keys.length; i++) v[k][keys[i]] = (b[k][keys[i]] - a[k][keys[i]]) / 0.001 }
    return v
  }
  // Change anything, and every item carries on from where it is at the speed it had.
  function rebase(change, from) {
    if (!snap || !shown) { change(); return }
    var before = disp, va = slope(place(p)), old = off, next = {}
    change()
    raw = place(p)
    var vb = slope(raw)
    for (var k in raw) {
      var given = from && from[k], o = given || before[k]
      if (!o || still || (raw[k].o === 0 && o.o === 0)) continue
      var q = { v: {} }
      for (var i = 0; i < keys.length; i++) {
        var a = keys[i]
        q[a] = o[a] - raw[k][a]
        q.v[a] = (given ? (given.v && given.v[a]) || 0 : (old[k] ? old[k].v[a] : 0) + (va[k] ? va[k][a] : 0)) - (vb[k] ? vb[k][a] : 0)
      }
      if (old[k] && old[k].calm) { q.pace = old[k].pace; q.calm = true; q.wait = old[k].wait }
      next[k] = q
    }
    off = next
    compose()
    tick.start()
  }
  function compose() {
    if (!snap) return
    raw = place(p)
    var d = {}
    for (var k in raw) {
      var r = raw[k], f = off[k]
      d[k] = f ? { x: r.x + f.x, y: r.y + f.y, k: r.k + f.k, nw: r.nw + f.nw, nh: r.nh + f.nh, o: Math.max(0, Math.min(1, r.o + f.o)) } : r
    }
    if (held && held.moved && held.ws) {
      var spot = heldAt(held), at = d["p" + held.ws] = { x: spot.x, y: spot.y, k: held.k, nw: held.nw, nh: held.nh, o: 1 }
      on(held.ws).forEach(function(w) { d["w" + w.id] = { x: at.x + w.x * at.k, y: at.y + w.y * at.k, k: at.k, nw: w.w, nh: w.h, o: 1 } })
    }
    else if (held && held.moved && held.all) bundled(d)
    else if (held && held.moved) { var free = heldAt(held); d["w" + held.id] = { x: free.x, y: free.y, k: held.k, nw: held.nw, nh: held.nh, o: 1 } }
    else if (dropped) for (var id in dropped.at) d["w" + id] = dropped.at[id]
    if (flung && d["p" + flung.ws]) {
      // Never quite gone: what is asked to close from up there keeps its last picture.
      var lift = function(k) { if (d[k]) d[k] = Object.assign({}, d[k], { y: d[k].y + flung.y, o: d[k].o * Math.max(0.005, Math.min(1, 1.3 + 1.3 * flung.y / flung.h)) }) }
      lift("p" + flung.ws)
      on(flung.ws).forEach(function(w) { lift("w" + w.id) })
    }
    disp = d
  }
  function box(k) { var d = disp[k]; return d ? { x: d.x, y: d.y, w: d.nw * d.k, h: d.nh * d.k, o: d.o } : { x: 0, y: 0, w: 0, h: 0, o: 0 } }

  // A window as far as it is to be seen on its workspace, or all of it where it is by itself.
  function single(w) { return prefs.view === "spread" || w.ws === tray || inHand(w.id) || aloft[w.id] === true }
  function cutOf(w) { return !w || !snap || w.ws === tray ? null : Layout.cut(w, snap.area) }
  function sight(id) { var d = disp["w" + id], w = win(id); return d ? Layout.seen(d, w && !single(w) ? cutOf(w) : null) : box("w" + id) }

  FrameAnimation {
    id: tick
    running: false
    onTriggered: {
      if (root.timing && root.onScreen) { root.frames++; if (frameTime > 0.025) root.slow++; root.worst = Math.max(root.worst, frameTime) }
      root.step(Math.max(0.001, Math.min(0.034, frameTime)))
    }
  }
  // The first drawing of every window is the slowest frame there is. It looks
  // exactly like the desktop, so nothing moves until it is on the screen.
  // Fingers do not wait, so a swipe then glides from the desktop to where they
  // have got to: `lag` is what is still missing.
  property int drawn: 0
  readonly property bool onScreen: drawn >= 2
  property real lag: 0
  property real lagVel: 0
  function step(dt) {
    var busy = false, s
    if (!onScreen) {
      if (revealed && panel.contentRevealed) drawn++
      if (!onScreen && (swiping || target === 1)) return
      if (swiping) { lag = p - Motion.rubber(pull); lagVel = 0 }
      mark("moving")
    }
    if (swiping) {
      if (lag !== 0) {
        s = still ? [0, 0] : Motion.spring(lag, lagVel, motion.lag, dt)
        lag = s[0]; lagVel = s[1]
        if (Math.abs(lag) > 0.0005 || Math.abs(lagVel) > 0.005) busy = true
        else lag = lagVel = 0
        p = Math.max(0, Motion.rubber(pull) + lag)
      }
    } else {
      if (still) { p = target; vel = 0 }
      else {
        s = Motion.spring(p - target, vel, target ? openW : closeW, dt)
        if (Math.abs(s[0]) > 0.0004 || Math.abs(s[1]) > 0.004) { p = target + s[0]; vel = s[1]; busy = true }
        else { p = target; vel = 0 }
      }
    }
    if (target === 1 && panStep(dt)) busy = true
    if (flingStep(dt)) busy = true
    if (trayStep(dt)) busy = true
    if (bloomStep(dt)) busy = true
    for (var k in off) {
      var f = off[k], alive = false
      if (f.wait > 0) { f.wait -= dt; busy = true; continue }
      for (var i = 0; i < keys.length; i++) {
        var a = keys[i], eps = a === "k" || a === "o" ? 0.0004 : 0.12
        s = Motion.spring(f[a], f.v[a], f.pace || motion.offset, dt)
        f[a] = s[0]; f.v[a] = s[1]
        if (Math.abs(s[0]) > eps || Math.abs(s[1]) > eps * 20) alive = true
      }
      if (alive) busy = true
      else delete off[k]
    }
    landed()
    if (held && held.moved) {
      s = Motion.spring(held.k - held.want, held.vk, 38, dt)
      held.k = held.want + s[0]; held.vk = s[1]
      if (Math.abs(s[0]) > 0.0005) busy = true
      s = still ? [0, 0] : Motion.spring(held.dock - (held.rail ? 1 : 0), held.vd, 38, dt)
      held.dock = (held.rail ? 1 : 0) + s[0]; held.vd = s[1]
      if (Math.abs(s[0]) > 0.002) busy = true
      if (held.all) {
        s = still ? [0, 0] : Motion.spring(held.form - 1, held.vf, 24, dt)
        held.form = 1 + s[0]; held.vf = s[1]
        if (Math.abs(s[0]) > 0.001) busy = true
      }
    }
    if (ringOff) {
      var on = false
      for (var j = 0; j < 4; j++) { var e = "xywh"[j]; s = Motion.spring(ringOff[e], ringOff.v[e], 52, dt); ringOff[e] = s[0]; ringOff.v[e] = s[1]; if (Math.abs(s[0]) > 0.2) on = true }
      if (on) { busy = true; ringOff = ringOff } else ringOff = null
      ringMoved()
    }
    compose()
    if (!busy) {
      tick.stop()
      if (shown && p === 0 && target === 0 && !swiping) hide()
    }
  }
  signal ringMoved()

  // ---- opening and closing
  // Making the window, picturing every app and drawing it all for the first time
  // takes far longer than a flick. So it is all kept standing by, unseen, and
  // brought up to date whenever windows come, go or move. Nothing is drawn or
  // captured in between.
  property bool standby: false
  // It takes hundreds of MB of graphics memory though, so unused for a while it lets
  // go of all that. The next opening is a little later, and then it stands by again.
  property bool asleep: false
  function rest() {
    if (shown || asleep || !desktop) return
    asleep = true
    clear()
    restEnd.restart()
  }
  function clear() { snap = null; disp = {}; raw = {}; off = {} }
  Timer { id: unused; interval: Math.min(root.prefs.standby * 60000, 2e9); running: !root.shown && !root.asleep && root.prefs.standby !== Infinity; onTriggered: root.rest() }
  // Only a frame gives back what was drawn, and without a window there is none: so the window goes after it.
  Timer { id: restEnd; interval: 250; onTriggered: { root.standby = false; sweepSoon.restart() } }
  // And the graphics driver keeps what it was given back, to use again. It looks through that for what is
  // older than 2 seconds only when something else is freed, and in a shell where nothing moves that may
  // take hours. So then a window of one clear pixel comes and goes, under everything.
  Timer { id: sweepSoon; interval: 3500; onTriggered: { broom.visible = true; swept.restart() } }
  Timer { id: swept; interval: 200; onTriggered: broom.visible = false }
  PanelWindow {
    id: broom
    visible: false
    implicitWidth: 1; implicitHeight: 1
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    mask: Region {}
    WlrLayershell.namespace: "liftoff-rest"
    WlrLayershell.layer: WlrLayer.Background
  }
  function prepare() {
    if (shown || asleep || !desktop) return
    var s = desktop.fullscreen ? null : desktop.snapshot()
    if (!s) { standby = false; return }
    snap = s; cur = s.cur; look = s.cur; p = 0; vel = 0; off = {}; pan = middle(cur); panStop(); trayReset()
    names()
    compose()
    // Wait on the screen in use, so it is ready there and in nobody's way elsewhere.
    if (standby && panel.screen && panel.screen.name !== s.monitor) panel.remap()
    standby = true
  }
  function begin() {
    if (shown && (p > 0.02 || target === 1)) return true
    if (!desktop) return false
    var s = desktop.snapshot()
    if (!s) return false
    down()
    if (bloom && bloom.ready) bloom = null
    snap = withBloom(s); cur = s.cur; look = s.cur
    pan = middle(cur); panStop()
    editing = 0; saving = false; toKeep = 0; kept = null; summon = -1; tapped = 0; query = ""; ring = false; cardShut(); asking = null; held = null; dropped = null; swapped = null; going = null; off = {}; ringOff = null
    superDown = false; clearing = 0; closing = ""; closedAt = null; stays = null; leftAt = Date.now(); flung = null; spent = null; risen = 0; gap = null; slotWas = null; sent = {}; ghosts = {}; flying = {}
    trayReset()
    names()
    sel = front()
    revealed = false
    hush = { x: 0, v: 0 }
    drawn = 0; lag = 0; lagVel = 0
    turns = 0
    marks = []; frames = 0; slow = 0; worst = 0; mark(asleep ? "begin rested" : "begin")
    var woken = asleep
    asleep = false; restEnd.stop(); sweepSoon.stop()
    if (desktop.waking !== undefined) desktop.waking = woken
    shown = true
    desktop.watching = true
    if (standby && panel.screen && panel.screen.name !== s.monitor) panel.remap()
    // Only what is in front of you has to be of this very moment. Woken, all of it is: asking again only takes longer.
    if (!woken) for (var i = 0; i < thumbs.count; i++) { var t = thumbs.itemAt(i); if (t && t.w && (t.w.ws === cur || (snap.tuckedUp && t.w.ws === tray))) t.renew(); else if (t && prefs.live !== "all") t.stale = true }
    desktop.refresh()
    revealLate.again = false; revealLate.restart()
    compose()
    tick.start()
    maybeReveal()
    return true
  }
  // Set `timing` to see in the shell's log where an opening spends its time.
  readonly property bool timing: false
  property var marks: []
  property int frames: 0
  property int slow: 0
  property real worst: 0
  function mark(what) { if (timing) marks.push(what + " " + (marks.length ? Date.now() - marks.t0 : (marks.t0 = Date.now(), 0))) }
  Component.onCompleted: { if (prefs.standby === 0) asleep = true; if (timing) console.info("liftoff timing: loaded", Qt.resolvedUrl(".")) }
  onRevealedChanged: { if (revealed && desktop && desktop.waking) desktop.waking = false; if (revealed) mark("pictures") }
  function hide() {
    editDone(true)
    mark("closed")
    if (timing) console.info("liftoff timing:", marks.join(", "), "| frames", frames, "slow", slow, "worst", Math.round(worst * 1000))
    shown = false; revealed = false; revealLate.stop()
    if (chosen && !chosen.id && target === 0) desktop.dropFocus()
    down()
    if (bloom && (bloom.ready || bloom.fading)) bloom = null
    // Down before it had begun: then it is done without us.
    if (arranging && !arranging.hold) desktop.answer(arranging.token, "stayed")
    if (arranging) giveUp(arranging.token)
    ghosts = {}; flying = {}; coming = {}
    if (desktop && desktop.keeping) desktop.keeping = desktop.stopped = false
    flung = null; stays = null; fingersGone.stop(); going = null; again.stop(); risen = 0; gap = null; slotWas = null
    held = null; dropped = null; cardShut()
    if (desktop) desktop.watching = false
    prepare()
    if (!standby) clear()
    sweepSoon.restart()
  }
  function aim(to, speed, pace) {
    target = to
    if (!to) { leftAt = Date.now(); if (stays && !stays.landing) stays = null }
    if (to && stays && stays.landing) stays = null
    if (to) down() // turned round halfway
    if (!to) {
      // Of one that is not all there yet we say so when it is.
      if (summoned && summoned.ws && !(bloom && bloom.landing)) desktop.answer(summoned.token, "stayed")
      summoned = null
      if (asking) asking = Object.assign({}, asking, { left: true })
    }
    // Letting go of a slow swipe settles gently; 2 is a brisk drag, 4 a flick, and a
    // key press (no speed at all) wants to be there.
    closeW = pace || motion.close
    if (to) { going = null; savedSoon.restart() }
    else savedSoon.stop()
    var flick = to && speed !== undefined ? Math.max(0, Math.min(1, (speed - 1.2) / 2.2)) : 0
    if (to) openW = speed === undefined ? motion.openKey : motion.open + motion.openKey * flick
    vel = Motion.landing(speed === undefined ? vel : speed * (1 + 0.6 * flick), to - p, to ? openW : closeW)
    if (to === 0 && p <= 0 && vel < 0) vel = 0 // already home
    if (desktop) desktop.setOpen(to === 1, snap)
    tick.start()
  }
  // Picking somewhere to go is a decision: set off at once and arrive fast.
  // Taken somewhere, you had better see it happen.
  function land(pace) {
    mark("picked")
    aim(0, pace ? motion.landSlow : motion.landSpeed, pace || motion.land)
  }
  function open(payload) { if (begin()) aim(1) }
  function close() { if (shown) leave() }
  function toggle() { if (target === 1) leave(); else open() }
  function leave(speed) {
    editDone(true)
    cancelDrag()
    query = ""; ring = false; cardShut()
    if (look !== cur) rebase(function() { look = cur })
    aim(0, speed)
    if (snap && Object.keys(sent).length) {
      var id = holding ? "" : front() // it may be on its way out
      if (!snap.tuckedUp) show(false) // the last one may have been taken from there
      going = { ws: cur, id: id, from: 0, tries: 0 }
      landOn(id, cur)
      if (id) desktop.focusWindow(id)
      again.restart()
    }
  }
  // Where we are landing. Letting go of the keyboard can make Hyprland focus the
  // window we came from, and take its workspace back with it, most of all after
  // a quick tap. So say it again once the keyboard is free, and if it happens.
  property var going: null
  function send(to) {
    going = to
    if (to.id) desktop.focusWindow(to.id)
    else if (to.tries || to.ws !== snap.cur) desktop.focusWorkspace(to.ws)
    if (to.tries) return
    landOn(to.id, to.ws)
    again.restart()
  }
  // Where windows went from here. If the one with the keyboard was among them, or
  // nothing is left here, Hyprland would go after it when the overview is left.
  property var sent: ({})
  // The pointer stays where it is, and Hyprland focuses what is under it once the
  // overview lets go. For that moment the window that was picked goes first.
  // Without one, on an empty workspace, nothing may have the keyboard.
  property var chosen: null
  function keep(id) {
    if (!chosen || !id || id === chosen.id.replace(/^0x/, "")) return
    if (target === 1 || swiping || Date.now() > chosen.until || chosen.tries++ > 5) { chosen = null; return }
    var c = chosen
    Qt.callLater(function() { if (chosen === c) { if (c.id) desktop.focusWindow(c.id); else desktop.dropFocus() } })
  }
  function landOn(id, ws) {
    chosen = id || !on(ws).length ? { id: id, until: Date.now() + 700, tries: 0 } : null
    if (id) desktop.land(id, 700)
  }
  function goAgain() {
    if (!going || target !== 0 || swiping || going.tries++ >= 4) return
    send(going)
    if (chosen && !chosen.id) desktop.dropFocus()
  }
  Timer { id: again; interval: 60; onTriggered: root.goAgain() }
  function jump(ws, id, pace) {
    if (!snap || ids.indexOf(ws) === -1) return
    editDone(true)
    cancelDrag()
    var w = id ? win(id) : null
    show(w !== null && w.ws === tray)
    // Switch underneath straight away, so the desktop is ready when we land.
    send({ ws: ws, id: id || "", from: snap.cur, tries: 0 })
    rebase(function() { cur = ws; look = ws; if (id) sel = id })
    query = ""; ring = false; cardShut()
    land(pace)
  }
  // Any number, also one with nothing on it: that one grows out of the rail.
  function goTo(n) {
    if (!snap || !(n > 0)) return
    if (n === cur) { leave(); return }
    if (ids.indexOf(n) === -1) {
      var from = {}
      from["p" + n] = cellOf(n)
      rebase(function() { snap = Object.assign({}, snap, { ids: ids.concat([n]).sort(function(x, y) { return x - y }) }) }, from)
      sel = ""
    }
    jump(n)
  }
  // Something else changed the workspace, such as a click in the bar: go along.
  function went(n) {
    // Hyprland goes to what wants attention by itself. We go there once it is to be seen.
    if (target === 1 && shown && n !== cur && (stays || (desktop.doubting && (n === clearing || (win(closing) || { ws: 0 }).ws === n)))) return
    if (target !== 1 || !shown || !snap || !(n > 0) || n === cur || swapped || dropped || holding) return
    if (ids.indexOf(n) === -1 && Math.floor((n - 1) / 10) !== Math.floor((cur - 1) / 10)) { if (n < 9000) leave(); return } // on another monitor
    goTo(n)
  }
  function pick(id, pace) { var w = win(id); if (w) jump(w.ws === tray ? cur : w.ws, id, pace) }
  function nextFree() {
    var plan = Layout.insert(desktop.used().concat(ids), ids[ids.length - 1], Infinity, cur)
    return plan && !plan.moves.length ? plan.at : desktop.freeWorkspace(cur)
  }
  function fresh() {
    editDone(true)
    var n = nextFree()
    if (!n) return 0
    var a = snap.area, d = disp.plus, from = {}
    from["p" + n] = { x: d.x, y: d.y, k: d.nw / a.w, nw: a.w, nh: a.h, o: 1 }
    show(false)
    send({ ws: n, id: "", from: snap.cur, tries: 0 })
    rebase(function() {
      snap = Object.assign({}, snap, { ids: ids.concat([n]).sort(function(x, y) { return x - y }) })
      cur = n; look = n; sel = ""
    }, from)
    query = ""; ring = false; summon = -1
    land()
    return n
  }

  Timer {
    // While the overview is up the native plugin has to keep hearing so.
    interval: 2000; repeat: true
    running: root.shown && root.target === 1
    onTriggered: root.desktop.setOpen(true, root.snap)
  }

  // The first frames wait for the pictures of the current workspace, so the
  // desktop never flashes; but never for long.
  function maybeReveal() {
    if (!shown || revealed) return
    var l = snap.tuckedUp ? on(cur).concat(tucked) : on(cur)
    if (thumbs.count >= l.length && !unseen(l).length && backdrop.status !== Image.Loading) uncover()
  }
  // Those without a picture come in as they get one.
  function uncover() {
    var c = Object.assign({}, coming)
    unseen(all, true).forEach(function(id) { c[id] = true })
    coming = c
    revealed = true
  }
  // Where you are, all windows get their picture at once. The others take turns: a few at a time, or there would be
  // a copy of every window in full, all in the same frame.
  property int turns: 0
  Timer {
    interval: 16
    repeat: true
    running: root.snap !== null && root.turns < thumbs.count
    onTriggered: {
      var n = 0, now = Date.now()
      for (var i = 0; i < thumbs.count; i++) { var t = thumbs.itemAt(i); if (t && t.waits && now - t.since < 400) n++ }
      if (n < 6) root.turns += 2 // with 23 windows all are there by the time you are up
      if (root.turns >= thumbs.count && root.memory <= 12) sweepSoon.restart() // what they needed for a moment
    }
  }
  // The workspace that is pointed at, or gone to.
  readonly property int pointed: { var w = sel ? win(sel) : null; return w ? w.ws : look }
  function came(id) { if (coming[id]) { var c = Object.assign({}, coming); delete c[id]; coming = c } }
  // Those of these windows of which there is no picture, or not even an old one.
  function unseen(l, ever) {
    var ids = []
    for (var i = 0; i < thumbs.count; i++) { var t = thumbs.itemAt(i); if (t && !(ever ? t.pictured : t.ready) && l.some(function(w) { return w.id === t.windowId })) ids.push(t.windowId) }
    return ids
  }
  // There is none while a window changes size, as one does when the one beside it has just closed. That takes a
  // moment longer. What never had one then comes in once it does, rather than be a blank card.
  Timer {
    id: revealLate
    property bool again: false
    interval: again ? 250 : root.desktop && root.desktop.waking ? 220 : 150 // woken, the wallpaper has to be read again
    onTriggered: {
      if (root.revealed || !root.shown) return
      if (!again && root.unseen(root.on(root.cur)).some(function(id) { return root.desktop.toplevelFor(id) !== null })) { again = true; restart(); return }
      root.mark("gave up waiting, wallpaper " + backdrop.status)
      root.uncover()
    }
  }
  onOpenedChanged: if (opened) Qt.callLater(function() { scene.forceActiveFocus() })

  // ---- the swipe
  property bool swiping: false
  property bool coasted: false // let go already, though the trackpad has not said so
  property real pull: 0
  property real speed: 0       // trackpad px per ms, up is positive
  property real stamp: 0
  property real back: 0
  readonly property real travel: motion.travel[prefs.travel]

  function swipeBegin() {
    if (held) return
    coasted = false; speed = 0; stamp = 0; back = 0
    if (prefs.swipe === "snap") { pull = 0; swiping = false; snapping = true; return }
    snapping = false
    if (!begin()) return
    grab()
  }
  function grab() {
    pull = Motion.unrubber(p)
    lag = 0; lagVel = 0
    swiping = true
    coasted = false
    vel = 0
  }
  property bool snapping: false
  function swipeMove(up, ms) {
    var dt = stamp ? Math.max(4, Math.min(40, ms - stamp)) : 8
    stamp = ms
    if (snapping) {
      pull += up
      if (Math.abs(pull) > motion.snap) { snapping = false; if (pull > 0) { if (target === 0) open() } else if (target === 1) leave() }
      return
    }
    if (coasted) {
      // Fingers lift one by one and drag a few px doing it. Only a clear turn
      // back means they are still in charge.
      back += up * (target ? -1 : 1)
      if (back < 14) return
      back = 0
      grab()
    }
    if (!swiping) return
    speed += (up / dt - speed) * 0.45
    pull = Math.max(0, Math.min(1.6, pull + up / travel))
    vel = speed * 1000 / travel
    if (onScreen) {
      p = Math.max(0, Motion.rubber(pull) + lag)
      compose()
    }
    if (speed > 1 || speed < -1) flick.restart()
    else flick.stop()
  }
  // A quick swipe that goes quiet has been let go: carry it on rather than
  // hang for the 20 to 70 ms the trackpad takes to be sure.
  Timer { id: flick; interval: 20; onTriggered: if (root.swiping) { root.release(); root.coasted = true; root.back = 0 } }
  function swipeEnd(cancelled) {
    flick.stop()
    snapping = false
    coasted = false
    if (!swiping) return
    if (cancelled) speed = 0
    release()
  }
  function release() {
    swiping = false
    var v = Motion.clampSpeed(speed * 1000 / travel), reached = Motion.rubber(pull), late = !onScreen
    lag = 0; lagVel = 0
    mark("release")
    if (Motion.releaseOpens(reached, v)) {
      aim(1, p > 1 ? 0 : v)
      // Nothing seen yet: keep the push, but not so much that it is a blur.
      if (late) vel = Math.min(vel, 9)
    }
    else leave(late ? 0 : v)
  }

  // ---- selection
  function select(id) {
    if (!superDown) closedAt = null
    var there = win(id), here = win(sel)
    if (there && there.ws === tray) trayAt = tucked.indexOf(there)
    if (!ring || (there && here && (there.ws === tray) !== (here.ws === tray))) { ring = true; ringOff = null }
    else if (id !== sel && sel && !still) {
      var a = sight(sel), b = sight(id), z = ringOff, n = { v: {} }
      for (var i = 0; i < 4; i++) { var e = "xywh"[i]; n[e] = a[e] + (z ? z[e] : 0) - b[e]; n.v[e] = z ? z.v[e] : 0 }
      ringOff = n
    }
    sel = id
    var w = win(id)
    if (w && hit(w)) summon = -1
    ringMoved()
    tick.start()
  }
  function preview(ws) { rebase(function() { look = ws }); sel = favourite(ws); ringOff = null; ringMoved() }
  // Whether there was anywhere to go.
  function arrow(dx, dy) {
    var at = win(sel)
    if (trayUp && at && at.ws === tray) return trayArrow(dx, dy)
    if (prefs.view === "strip" && dx) {
      var n = ids[ids.indexOf(look) + dx]
      if (n !== undefined) { preview(n); ring = true }
      return true
    }
    if (at && at.ws === tray) { sel = favourite(look); at = null } // that is folded away
    if (!ring && sel) { select(sel); return true }
    var r = {}
    // By what is to be seen of them: one scrolled out of sight is not there to go to.
    wins.forEach(function(w) {
      var q = raw["w" + w.id]
      if (!q || !(hit(w) || w.id === sel)) return
      var s = Layout.seen(q, single(w) ? null : cutOf(w))
      if (w.id === sel || (s.w > 0 && s.h > 0)) r[w.id] = { x: s.x, y: s.y, k: 1, nw: s.w, nh: s.h }
    })
    if (!sel) { for (var first in r) { select(first); return true } return dy < 0 && trayInto() }
    var to = Layout.nearest(r, sel, dx, dy)
    if (to) { select(to); reveal(win(to).ws) }
    else if (dy < 0) return trayInto()
    return !!to
  }
  // Those saved are below everything else.
  function upDown(d) {
    if (summon < 0) { if (!(d > 0 && !found()) && arrow(0, d)) return; if (d > 0 && summons.length) summon = 0; return }
    if (summon + d >= 0) summon = Math.min(summons.length - 1, summon + d)
    else if (found()) summon = -1
  }
  function search(text) {
    query = text
    summon = -1
    if (!text) return
    savedOpen = false
    if (savedSoon.running) loadShelf()
    if (!found()) { if (summons.length) summon = 0; return }
    var w = win(sel)
    if (!(ring && w && hit(w))) { w = win(favourite(ids.filter(meant)[0])); for (var i = 0; i < all.length && !w; i++) if (hit(all[i])) w = all[i] }
    if (!w) {
      // By its name, one with nothing on it.
      var ws = ids.filter(meant)[0]
      if (ws) { if (prefs.view === "strip" && look !== ws) preview(ws); reveal(ws) }
      return
    }
    goSee(w)
  }
  function goSee(w) {
    if (w.ws === tray) { select(w.id); traySee(w.id); return }
    if (prefs.view === "strip" && look !== w.ws) preview(w.ws)
    select(w.id)
    reveal(w.ws)
  }
  function key(event) {
    var k = event.key, text = event.text
    event.accepted = true
    tapped = 0
    if (editing) return // what the name itself had no use for
    if (k === Qt.Key_Meta || k === Qt.Key_Super_L || k === Qt.Key_Super_R) { superDown = true; return }
    if (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) { event.accepted = false; return }
    if (k === Qt.Key_Escape) {
      if (cardOpen) cardShut()
      else if (held && held.moved) cancelDrag()
      else if (query) query = ""
      else if (trayPinned) trayShut()
      else leave()
      return
    }
    if (target !== 1 || held || summoned || asking) return
    if ((k === Qt.Key_Return || k === Qt.Key_Enter) && summon >= 0) summonOne(summons[summon])
    else if (k === Qt.Key_Return || k === Qt.Key_Enter) { var w = win(sel); if (w && hit(w)) pick(sel); else if (!query) jump(look); else { var by = ids.filter(meant)[0]; if (by) jump(by) } }
    else if (k === Qt.Key_Left) arrow(-1, 0)
    else if (k === Qt.Key_Right) arrow(1, 0)
    else if (k === Qt.Key_Up) upDown(-1)
    else if (k === Qt.Key_Down) upDown(1)
    else if (k === Qt.Key_F2) edit(toName())
    else if (k === Qt.Key_Backspace) search(query.slice(0, -1))
    else if (!query && text === ",") { savedOpen = false; prefsOpen = !prefsOpen }
    else if (!query && /^[0-9]$/.test(text)) {
      var slot = Number(text) || 10
      var to = Math.floor((snap.cur - 1) / 10) * 10 + slot
      if (!desktop.elsewhere(to)) goTo(to)
    }
    else if (text.length === 1 && text.charCodeAt(0) >= 32 && text.charCodeAt(0) !== 127 && (query || text !== " ")) search(query + text.toLowerCase())
    else event.accepted = false
  }

  // F2 is about what the keyboard chose, or else what you point at.
  function toName() {
    var w = ring ? win(sel) : null
    if (w) return w.ws
    return pointer.containsMouse && (headAt(pointer.mouseX, pointer.mouseY) || workspaceAt(pointer.mouseX, pointer.mouseY)) || big
  }

  // ---- pointer
  function inside(r, x, y) { return x >= r.x && x <= r.x + r.w && y >= r.y && y <= r.y + r.h }
  function windowAt(x, y) {
    if (covers(x, y)) return trayWindowAt(x, y)
    var best = null
    wins.forEach(function(w) {
      var b = sight(w.id)
      if (b.o < 0.5 || !(b.w > 0 && b.h > 0) || !inside(b, x, y)) return
      // Floating windows, then the most recently used, are on top.
      if (!best || (w.floating && !best.floating) || (w.floating === best.floating && w.order < best.order)) best = w
    })
    return best
  }
  function workspaceAt(x, y) {
    if (prefs.view === "spread" || covers(x, y)) return 0
    if (inside(box("p" + big), x, y)) return big
    for (var i = 0; i < ids.length; i++) if (inside(box("p" + ids[i]), x, y)) return ids[i]
    return 0
  }
  // The strip above a workspace, with its number: take the whole thing by that.
  readonly property int headH: 26
  function headAt(x, y) {
    if (prefs.view === "spread" || covers(x, y)) return 0
    for (var i = 0; i < ids.length; i++) {
      // The risen one reaches a little lower, or its own edge would let go of it.
      var b = raw["p" + ids[i]]
      if (b && b.o > 0.5 && inside({ x: b.x, y: b.y - headH, w: b.nw * b.k, h: headH + (ids[i] === risen ? 6 : 0) }, x, y)) return ids[i]
    }
    return 0
  }
  // Pointing at that strip, a title bar comes up out of the workspace: drag it by
  // that, or close everything on it.
  readonly property int gripped: {
    if (editing) return editing
    if (target !== 1 || p < 0.6 || held || cardOpen || !pointer.containsMouse) return 0
    var x = pointer.mouseX, y = pointer.mouseY
    return spent && Math.hypot(x - spent.x, y - spent.y) < 8 ? 0 : headAt(x, y)
  }
  function onClose(ws, x, y) {
    var b = raw["p" + ws]
    return !!b && !editing && on(ws).length > 0 && inside({ x: b.x + b.nw * b.k - headH - 5, y: b.y - headH, w: headH + 5, h: headH }, x, y)
  }
  // The bookmark beside it, on a title bar with room for both.
  function canKeep(ws) { var b = raw["p" + ws]; return !!b && !editing && on(ws).length > 0 && b.nw * b.k >= Style.space(110) }
  function onKeep(ws, x, y) {
    var b = raw["p" + ws]
    return canKeep(ws) && inside({ x: b.x + b.nw * b.k - 2 * headH - 3, y: b.y - headH, w: headH - 3, h: headH }, x, y)
  }
  readonly property bool keepHot: gripped > 0 && onKeep(gripped, pointer.mouseX, pointer.mouseY)
  readonly property bool closeHot: gripped > 0 && onClose(gripped, pointer.mouseX, pointer.mouseY)
  property int risen: 0
  onGrippedChanged: Qt.callLater(rise)
  onHeldChanged: { if (held) packed = held.all === true && held.moved === true; else Qt.callLater(rise) }
  function rise() {
    if (held || !shown || risen === gripped) return
    var quiet = Object.keys(off).length === 0
    rebase(function() { risen = gripped })
    if (quiet) for (var k in off) off[k].pace = 55 // as quick as the bar, unless things are on their way elsewhere
  }
  // Where a held workspace would go: by the places themselves, as it is over them.
  function slotAt(x, y) {
    for (var i = 0; i < ids.length; i++) { var r = raw["p" + ids[i]]; if (inside({ x: r.x, y: r.y - headH, w: r.nw * r.k, h: r.nh * r.k + headH }, x, y)) return ids[i] }
    return 0
  }
  function atPlus(x, y) { return !covers(x, y) && disp.plus && disp.plus.o > 0.5 && inside(box("plus"), x, y) }

  // Super + W closes the window you point at, or the one the arrow keys chose.
  property bool superDown: false
  onSuperDownChanged: if (superDown && !ring && target === 1 && !held) { var w = toClose(); if (w) select(w.id) }
  property string closing: ""
  property var closedAt: null
  function toClose() {
    if (target !== 1 || p < 0.6 || swiping || held || dropped || swapped || cardOpen || editing) return null
    if (ring && win(sel) && !closedAt) return win(sel)
    var x = pointer.mouseX, y = pointer.mouseY, w = pointer.containsMouse ? windowAt(x, y) : null
    // Pressed again without moving, it goes on in that workspace, never in another
    // that slid under the pointer.
    if (closedAt && closedAt.key) return null
    if (w && closedAt && Math.hypot(x - closedAt.x, y - closedAt.y) < 8 && w.ws !== closedAt.ws) return null
    return w
  }
  function closeOne() {
    var w = toClose()
    if (!w || w.id === closing || (stays && stays.ids.indexOf(w.id) !== -1)) return
    closing = w.id
    var seen = pointer.containsMouse ? windowAt(pointer.mouseX, pointer.mouseY) : null
    closedAt = { x: pointer.mouseX, y: pointer.mouseY, ws: w.ws, key: !seen || seen.id !== w.id }
    ring = false
    closeGiveUp.restart()
    desktop.closeWindow(w.id)
    desktop.refresh()
  }
  // Super + Shift + a number takes the same window to that workspace, from where it is.
  function sendOne(slot) {
    var w = toClose(), n = rail.base + slot, d = w ? disp["w" + w.id] : null
    if (!d || !(slot > 0 && slot <= 10) || n === w.ws || w.id === closing || desktop.elsewhere(n)) return
    var seen = pointer.containsMouse ? windowAt(pointer.mouseX, pointer.mouseY) : null
    if (seen && seen.id === w.id) {
      // Pressed again, it is the turn of the next one there.
      closedAt = { x: pointer.mouseX, y: pointer.mouseY, ws: w.ws, key: false }
      ring = false
    }
    var at = { x: d.x, y: d.y, k: d.k, nw: d.nw, nh: d.nh, o: 1 }
    if (ids.indexOf(n) === -1) insert({ id: w.id, from: w.ws }, null, at, n)
    else put(w.id, n, at)
  }
  Timer { id: closeGiveUp; interval: 1500; onTriggered: root.closing = "" } // see stayed()

  // Two fingers up on a workspace throw it away. It goes along with them, and comes
  // back if they let go too soon, or if something on it has to ask first.
  property var flung: null     // { ws, y, v, h, to: "" while held, "back" or "away" }
  property int clearing: 0
  property string axis: ""     // what this movement of two fingers is about
  property real axisX: 0
  property real axisY: 0
  property real fingerAt: 0
  function fingers(dx, dy, ended) {
    var now = Date.now(), dt = Math.max(6, Math.min(40, now - fingerAt)) / 1000
    if (now - fingerAt > 150) { axis = ""; axisX = 0; axisY = 0 }
    if (ended && axis === "tray") { slideLetGo(now - fingerAt > 90 ? 0 : slideVel); axis = ""; fingerAt = 0; return }
    if (ended) { letGo(); panLetGo(now - fingerAt > 90 ? 0 : panVel); axis = ""; axisX = 0; axisY = 0; fingerAt = 0; return }
    fingerAt = now
    if (target !== 1 || p < 0.6 || swiping || held || dropped || swapped || cardOpen || editing) return
    if (axis === "" && pointer.containsMouse && covers(pointer.mouseX, pointer.mouseY)) axis = "tray"
    // Up and down it goes the way a page would, whichever way that is set to be.
    if (axis === "tray") { slideBy(-(Math.abs(dx) >= Math.abs(dy) ? dx : dy * (desktop.naturalScroll === false ? -1 : 1)), dt); return }
    if (axis === "") {
      axisX += dx; axisY += dy
      if (Math.hypot(axisX, axisY) < 5) return
      dx = axisX; dy = axisY
      axis = Math.abs(dx) >= Math.abs(dy) ? "x" : "y"
      if (axis === "y") {
        var ws = pointer.containsMouse ? workspaceAt(pointer.mouseX, pointer.mouseY) || headAt(pointer.mouseX, pointer.mouseY) : 0
        if (!ws || !on(ws).length || (flung && flung.to === "away")) axis = "none"
        else flung = { ws: ws, y: flung && flung.ws === ws ? flung.y : 0, v: 0, h: raw["p" + ws].nh * raw["p" + ws].k, to: "" }
      }
    }
    if (axis === "x") scroll(dx, 0, true)
    if (axis !== "y" || !flung || flung.to) return
    flung.v += (dy / dt - flung.v) * 0.45
    // Down there is nothing to do: it only gives a little.
    flung.y += flung.y > 0 || (flung.y === 0 && dy > 0) ? dy * 0.2 : dy
    fingersGone.restart()
    compose()
  }
  Timer { id: fingersGone; interval: 110; onTriggered: root.letGo() }
  // In your hand, one way or the other: in front of everything else.
  function carrying(ws) { return (held !== null && held.moved === true && held.ws === ws) || (flung !== null && flung.ws === ws) }
  function letGo() {
    fingersGone.stop()
    if (!flung || flung.to) return
    if (Date.now() - fingerAt > 90) flung.v = 0
    var away = flung.y < -flung.h * 0.4 || (flung.y < -24 && flung.v < -600)
    flung.to = away && flung.v < 300 ? "away" : "back"
    axis = "none"
    tick.start()
  }
  function flingStep(dt) {
    var f = flung
    if (!f || !f.to) return false
    var end = f.to === "away" ? -f.h * 1.2 : 0, s = still ? [0, 0] : Motion.spring(f.y - end, f.v, f.to === "away" ? 34 : 32, dt)
    f.y = end + s[0]; f.v = s[1]
    var there = Math.abs(s[0]) < 1 && Math.abs(s[1]) < 20
    if (f.to === "back") { if (there) flung = null; return !there }
    if (!f.sent && f.y < -f.h) { f.sent = true; clearOne(f.ws) }
    return !there
  }
  function flingOver() {
    var f = flung
    if (!f || !f.sent || on(f.ws).length) return
    // Gone, or still here because it is the one you are on: then it is there, empty.
    var from = {}
    if (raw["p" + f.ws]) from["p" + f.ws] = Object.assign({}, raw["p" + f.ws], { o: 0 })
    rebase(function() { flung = null }, from)
  }

  function clearOne(ws) {
    if (!ws || swiping || dropped || swapped || !on(ws).length) return
    clearing = ws
    spent = { x: pointer.mouseX, y: pointer.mouseY, t: Date.now() }
    clearGiveUp.restart()
    desktop.clearWorkspace(ws)
    desktop.refresh()
  }
  // Whatever is still there wants an answer first. The desktop says so, see stayed(); this
  // is for when it could not.
  Timer { id: clearGiveUp; interval: 1500; onTriggered: { if (root.on(root.clearing).length) { root.spent = null; if (root.flung) { root.flung.to = "back"; root.flung.sent = false; tick.start() } } root.clearing = 0 } }

  // What asks something before it closes does that behind the overview. So once we know:
  // it comes back with a new picture, says so, and a moment later we are down there, with
  // the question in front of you. Unless you are doing something else by then.
  property var stays: null    // { ids, spaces, front, by: the one that asks, go: the one shown for it, query, back: it is to be seen again, until, landing }
  property real leftAt: 0     // before this it was another time, or you left
  function stayed(list, front) {
    var l = list.filter(function(s) { return s.at > leftAt })
    if (!l.length || target !== 1 || !shown || (stays && stays.landing)) return
    var had = stays ? stays.ids : [], spaces = stays ? stays.spaces : []
    stays = {
      ids: had.concat(l.map(function(s) { return s.id }).filter(function(id) { return had.indexOf(id) === -1 })), spaces: spaces.concat(l.map(function(s) { return s.ws })),
      front: front || (stays ? stays.front : ""), by: (l.filter(function(s) { return s.asks })[0] || { id: stays ? stays.by : "" }).id, go: "", query: query, back: false, until: Date.now() + 450, landing: false
    }
    face.restart()
  }
  function backAgain() {
    var s = stays, l = s.ids.map(win).filter(function(w) { return w }).sort(function(a, b) { return a.order - b.order })
    if (s.ids.indexOf(closing) !== -1) closing = ""
    if (s.spaces.indexOf(clearing) !== -1) clearing = 0
    if (flung && flung.to === "away" && s.spaces.indexOf(flung.ws) !== -1) { flung.to = "back"; flung.sent = false }
    spent = null
    tick.start()
    if (!l.length) { stays = null; return }
    var w = win(s.by) || l[0], asks = win(s.front)
    // A dialog comes up on the workspace you were on, away from what it is about.
    if (asks && s.ids.indexOf(asks.id) === -1 && asks.ws !== w.ws) desktop.moveWindow(asks.id, w.ws)
    if (query === s.query && !editing && !held) { if (w.ws === tray) trayPinned = true; goSee(w) }
    stays = Object.assign({}, s, { back: true, go: w.id, until: Date.now() + 280 })
  }
  Timer {
    id: face
    interval: 16
    repeat: true
    onTriggered: {
      var s = root.stays
      if (!s || s.landing || root.target !== 1) { stop(); return }
      var there = s.ids.filter(root.win)
      if (!s.back) {
        // The picture first: it has another size by now.
        for (var i = 0; i < thumbs.count; i++) { var t = thumbs.itemAt(i); if (t && !t.ready && there.indexOf(t.windowId) !== -1 && Date.now() < s.until) return }
        root.backAgain()
        return
      }
      // It was only slow.
      if (!there.length) { root.stays = null; return }
      if (there.length < s.ids.length) root.stays = s = Object.assign({}, s, { ids: there })
      if (root.swiping || root.held || root.dropped || root.swapped || root.editing || root.cardOpen || root.query !== s.query || root.bloom || root.asking || (root.flung && !root.flung.to) || (root.ring && root.sel !== s.go && root.win(s.go))) { root.stays = null; return }
      if (Date.now() < s.until || root.flung || root.desktop.doubting) return
      var own = root.win(s.go) || root.win(there[0]), w = root.win(s.front) || own
      if (w.ws !== own.ws) { if (Date.now() < s.until + 300) return; w = own } // on its way
      root.stays = Object.assign({}, s, { landing: true })
      root.pick(w.id, 25)
    }
  }
  // Where the last one was closed. The next one slides under the pointer, and is not
  // a choice until that moves, so pressing twice never closes two.
  property var spent: null

  property var dropped: null // { ws: where to, at: { window: where it is until then }, was: the window, if it only moves on its workspace }
  property bool packed: false // it is all of the scratchpad
  onDroppedChanged: if (!dropped && !(held && held.all)) packed = false
  Timer { id: dropGiveUp; interval: 400; onTriggered: { root.dropped = null; root.follow(); root.compose() } }

  // A click on a title bar goes there, once it is sure not to be half of two: those
  // are for the name.
  property int tapped: 0
  property var aside: null // the click that ended typing a name
  Timer { id: tapOver; interval: 300; onTriggered: { var ws = root.tapped; root.tapped = 0; if (ws && root.target === 1 && !root.held && !root.editing) root.jump(ws) } }
  function press(x, y) {
    var again = tapped, before = aside && Date.now() - aside.t < 400 && Math.hypot(x - aside.x, y - aside.y) < 8 ? aside : null
    tapped = 0
    aside = null
    if (target !== 1 || p < 0.35 || swiping || dropped || swapped || held) return
    // A click next to a name being typed is only about that.
    if (editing) {
      aside = { head: headAt(x, y), x: x, y: y, t: Date.now() }
      editDone(true)
      held = { none: true, dead: true, sx: x, sy: y }
      return
    }
    // Clicked twice, it is still only about that, or else about the next name.
    if (before) {
      if (!before.head) { held = { none: true, dead: true, sx: x, sy: y }; return }
      again = before.head
    }
    if (cardOpen) { cardShut(); return }
    // The second half of a double click on a close button is not about what came after.
    if (spent && Date.now() - spent.t < 700 && Math.hypot(x - spent.x, y - spent.y) < 8) return
    if (railHot) { held = { none: true, go: railHot, sx: x, sy: y }; return }
    if (trayPress(x, y)) return
    if (cellAt(x, y)) { held = { none: true, dead: true, sx: x, sy: y }; return } // not ours to go to
    if (gripped && onClose(gripped, x, y)) { held = { none: true, close: gripped, sx: x, sy: y }; return }
    if (gripped && onKeep(gripped, x, y)) { held = { none: true, keep: gripped, sx: x, sy: y }; return }
    if (blooming(headAt(x, y) || workspaceAt(x, y))) { held = { none: true, dead: true, sx: x, sy: y }; return } // nothing to see there yet
    var head = headAt(x, y), w = head ? null : windowAt(x, y)
    var ws = head || (w ? 0 : workspaceAt(x, y))
    if (!w && !ws) { held = { none: true, sx: x, sy: y }; return }
    var d = disp[w ? "w" + w.id : "p" + ws]
    held = {
      id: w ? w.id : "", ws: ws, head: head > 0, twice: head > 0 && head === again, from: w ? w.ws : ws, sx: x, sy: y, x: x, y: y, moved: false, over: 0,
      gx: (x - d.x) / (d.nw * d.k), gy: (y - d.y) / (d.nh * d.k),
      k: d.k, want: d.k, vk: 0, rail: 0, dock: 0, vd: 0, size: d.k, spot: null, snug: Infinity, nw: d.nw, nh: d.nh, vx: 0, vy: 0, t: Date.now()
    }
    pressed = held.id
  }
  function drag(x, y) {
    var h = held
    if (!h) {
      if (target !== 1 || p < 0.9 || editing) return
      var w = windowAt(x, y)
      if (closedAt && Math.hypot(x - closedAt.x, y - closedAt.y) < 8) return
      closedAt = null
      if (w) { if (sel !== w.id || !ring) select(w.id) }
      else if (ring && !query) ring = false
      return
    }
    if (h.none) return
    if (!h.moved) {
      if (Math.hypot(x - h.sx, y - h.sy) < 6 || (prefs.view === "spread" && h.ws)) return
      if (h.all) bundle(h)
      h.moved = true
      pressed = ""
      trayMuted = false
      handsOn()
    }
    var now = Date.now(), dt = Math.max(4, now - h.t) / 1000
    h.vx += ((x - h.x) / dt - h.vx) * 0.5
    h.vy += ((y - h.y) / dt - h.vy) * 0.5
    h.t = now; h.x = x; h.y = y
    retarget(h, x, y)
    compose()
    tick.start()
  }
  // Every number there is, along the top. Click one to go there; drop a workspace on
  // one to give it that number, or a window to put it there. One on another monitor
  // is not on offer.
  readonly property var rail: {
    var a = snap ? snap.area : { x: 0, y: 0, w: 1, h: 1 }
    return Object.assign({ base: Math.floor((cur - 1) / 10) * 10 }, Layout.rail(a, 2 * Math.round(sWide / 2), Style.space))
  }
  // S is the scratchpad, at the left end of them; it takes windows, or a whole workspace, from a little further around.
  function cellAt(x, y) {
    var r = rail, takes = held && held.moved
    if (x < r.line && x >= r.sx - (takes ? Style.space(14) : 4)) return y <= r.y + r.h + (takes ? Style.space(28) : 4) ? tray : 0
    var i = Math.floor((x - r.x + r.gap / 2) / (r.w + r.gap)), n = r.base + i + 1
    return y <= r.y + r.h + (held && held.moved ? 10 : 4) && i >= 0 && i < 10 ? n : 0
  }
  function railAt(x, y) { var n = cellAt(x, y); return n === tray ? held && held.ws && !on(held.ws).length ? 0 : n : n && !desktop.elsewhere(n) ? n : 0 }
  readonly property int railHot: target === 1 && p > 0.6 && !held && !cardOpen && !editing && pointer.containsMouse ? railAt(pointer.mouseX, pointer.mouseY) : 0
  function cellOf(n) {
    var r = rail, a = snap.area
    return { x: r.x + (n - r.base - 1) * (r.w + r.gap), y: r.y, k: r.w / a.w, nw: a.w, nh: a.h, o: 0 }
  }
  // What is held never covers the numbers: nearing them it gets smaller, and it
  // stops just below them.
  function under(h) { return rail.y + rail.h + 4 + (h.ws || h.all ? headH + 4 : 8) }
  function least(h) { return Math.min(scaleOf(h, 0), Style.space(h.rail === tray ? 110 : 190) / h.nw) }
  // How large it is on a workspace. One off the scratchpad, or in the spread, is as large as it was taken up.
  function scaleOf(h, over) { return over > 0 ? raw["p" + over].k : h.from > 0 && prefs.view !== "spread" ? raw["p" + h.from].k : h.size }
  function heldAt(h) {
    var low = under(h), x = h.x - h.gx * h.nw * h.k, y = Math.max(low, h.y - h.gy * h.nh * h.k)
    return { x: x + (h.x - h.nw * h.k / 2 - x) * h.dock, y: y + (low - y) * h.dock }
  }
  // Over other tiles, there or on its own workspace: which one makes room, and on
  // which side. Over the place it came from, none does.
  function spotFor(h, x, y) {
    var w = h.id && h.over > 0 ? win(h.id) : null, any = w && !w.floating ? desktop.halves(h.over) : ""
    if (!any || on(h.over).some(function(t) { return t.full })) return null
    var d = raw["p" + h.over], tiles = on(h.over).filter(function(t) { return !t.floating }), after = null
    x = (x - d.x) / d.k; y = (y - d.y) / d.k
    if (h.over === h.from) {
      if (inside(w, x, y)) return null
      if (h.left !== snap) { h.left = snap; h.after = Layout.without(tiles, h.id) }
      after = h.after
      tiles = tiles.filter(function(t) { return t.id !== h.id })
    }
    return Layout.nest(tiles, x, y, any === "any", h.spot, after)
  }
  function retarget(h, x, y) {
    h.rail = railAt(x, y)
    if (h.rail) h.spot = null
    if (h.rail) {
      openGap(null)
      h.over = ids.indexOf(h.rail) === -1 ? 0 : h.rail
      h.want = Math.min(least(h), h.snug)
      held = h
      heldChanged()
      return
    }
    // Taken up by its header, and still there: that is not to anywhere yet.
    if (h.all && !h.out) h.out = !inside(h.head, x, y)
    var aim = h.all && !h.out ? { over: 0 } : h.ws ? { over: slotAt(x, y) } : prefs.view === "spread" ? { over: 0 } : aimAt(x, y, h.from)
    if (cellAt(x, y) || (aim.gap && !roomFor(h, aim.gap))) aim = { over: 0 }
    h.over = aim.over
    var small = scaleOf(h, h.over)
    h.want = prefs.view === "strip" && (h.over < 0 || (h.over !== look && y < raw["p" + look].y)) ? raw.ghost.nw / snap.area.w * (h.ws ? 1.04 : 1.35) : small * 1.04
    h.spot = spotFor(h, x, y)
    // Small enough to leave the half it would take in sight, and no larger again
    // on the way elsewhere, or it would swell and shrink with all it passes.
    if (h.spot) { var t = win(h.spot.onto); h.snug = raw["p" + h.over].k * 0.35 * Math.min(t.w / h.nw, t.h / h.nh) }
    else if (h.over === h.from && !h.all) h.snug = Infinity
    openGap(aim.gap || null)
    // Small enough to sit in the slot, so you see where it is going.
    if (gap && gap.at < ids.length && inside({ x: raw.slot.x - 40, y: raw.slot.y - headH, w: raw.slot.nw + 80, h: raw.slot.nh + headH }, x, y)) h.want = Math.min(small, raw.slot.nw * 0.74 / h.nw, raw.slot.nh * 0.62 / h.nh)
    // The last stretch, but never so much of the way that picking it up is enough.
    var end = rail.y + rail.h + 10, zone = Math.min(120, (h.sy - end) * 0.8)
    if (zone > 8) h.want = Math.min(h.want, least(h) + Math.max(0, small * 1.04 - least(h)) * Math.max(0, Math.min(1, (y - end) / zone)))
    if (h.gy > 0) h.want = Math.min(h.want, Math.max(least(h), (y - under(h)) / (h.gy * h.nh)))
    h.want = Math.min(h.want, h.snug)
    held = h
    heldChanged()
  }
  function lift(x, y) {
    var h = held
    held = null; pressed = ""
    if (!h) return
    if (h.none) {
      if (Math.hypot(x - h.sx, y - h.sy) > 12) return
      if (h.dead) return
      if (h.go === tray) { if (railAt(x, y) === tray) trayTap() }
      else if (h.go) { if (railAt(x, y) === h.go) goTo(h.go) }
      else if (h.keep) { if (onKeep(h.keep, x, y)) keepOne(h.keep) }
      else if (h.close) { if (onClose(h.close, x, y)) clearOne(h.close) }
      else if (atPlus(x, y)) fresh()
      else leave()
      return
    }
    if (h.ws) {
      if (!h.moved && h.twice) edit(h.ws)
      else if (!h.moved && h.head) { tapped = h.ws; tapOver.restart() }
      else if (!h.moved) jump(h.ws)
      else if (h.rail === tray) tuck(h)
      else if (h.rail && h.rail !== h.ws) swap(h.ws, h.rail)
      else if (h.over > 0 && h.over !== h.ws) swap(h.ws, h.over)
      else settle(h)
      return
    }
    if (!h.moved) {
      if (h.id && inside(sight(h.id), x, y)) pick(h.id)
      return
    }
    var at = resting(h), to = h.over
    if (h.all) {
      if (h.rail === tray) trayMuted = true
      if (h.rail === tray || (!h.rail && !(to > 0) && !(to === -1 && gap))) putBack(h)
      else if (to > 0) putAll(h, to)
      else insert(h, to ? gap : null, at, to ? 0 : h.rail)
      return
    }
    if (h.rail === tray && h.from !== tray) { trayMuted = true; put(h.id, tray, at); return }
    if (h.rail === tray) trayMuted = true
    else if (h.rail && !to) { insert(h, null, at, h.rail); return }
    if (to === -1 && gap) { insert(h, gap, at); return }
    // Beside one on its own workspace, unless that is where it is already.
    var s = h.spot, w = win(h.id), same = s && w && Math.max(Math.abs(s.x - w.x), Math.abs(s.y - w.y), Math.abs(s.w - w.w), Math.abs(s.h - w.h)) < 24
    if (to > 0 && (to !== h.from || (s && !same))) {
      put(h.id, to, at, h.spot)
      return
    }
    putBack(h)
  }
  // To where it was, and nothing has moved.
  function putBack(h) {
    var f = placed(h)
    if (h.from === tray) aloftNow(Object.keys(f))
    var from = {}
    for (var id in f) from["w" + id] = f[id]
    rebase(function() { gap = null }, from)
  }
  // Where what is held is let go: one window, or each of all those on the scratchpad.
  function placed(h) {
    var f = {}, at = resting(h)
    if (h.all) tucked.forEach(function(w) { var d = disp["w" + w.id]; f[w.id] = { x: d.x, y: d.y, k: d.k, nw: d.nw, nh: d.nh, o: 1, v: at.v } })
    else f[h.id] = at
    return f
  }
  // Hold it where it was let go until Hyprland says where it landed.
  function put(id, to, at, spot) {
    var w = win(id)
    if (!w || w.ws !== to) sent[to] = true
    var there = {}
    there[id] = at
    dropped = { ws: to, at: there, was: w && w.ws === to ? w : null }
    dropGiveUp.restart()
    desktop.moveWindow(id, to, spot || null)
    desktop.refresh()
    compose()
  }
  // All of the scratchpad, onto a workspace there is.
  function putAll(h, to) {
    sent[to] = true
    dropped = { ws: to, at: placed(h), was: null }
    dropGiveUp.restart()
    desktop.moveAll(tray, to)
    desktop.refresh()
    compose()
  }
  // And all of a workspace into the scratchpad, beside what is there: they fly into S at once, and
  // the workspace is gone, with its name. The one you are on stays, empty.
  function tuck(h) {
    var from = {}, want = {}, at = resting(h), was = all, ws = h.ws, l = on(ws)
    l.forEach(function(w) { var d = disp["w" + w.id]; want[w.id] = tray; from["w" + w.id] = { x: d.x, y: d.y, k: d.k, nw: d.nw, nh: d.nh, o: 1, v: at.v } })
    from["p" + ws] = at
    sent[tray] = true
    trayMuted = true
    rebase(function() {
      snap = Object.assign({}, snap, {
        ids: ids.filter(function(n) { return n !== ws || n === cur }),
        wins: wins.filter(function(w) { return w.ws !== ws }),
        tucked: tucked.concat(l.map(function(w) { return Object.assign({}, w, { ws: tray }) }))
      })
      loft(was)
      if (look === ws) look = cur
    }, from)
    renumbered(function(names) { return Names.renumber(names, {}, [ws], []) })
    swapped = want
    swapGiveUp.restart()
    desktop.moveAll(ws, tray)
    desktop.refresh()
  }
  // The new workspace grows out of the slot, its neighbours take their new
  // numbers, and the window stays put until Hyprland says how it fits there.
  function insert(h, g, at, n) {
    var plan = n ? { at: n, moves: [] } : roomFor(h, g)
    if (!plan) { putBack(h); return }
    var goes = placed(h)
    var map = {}, from = {}, want = {}, a = snap.area, d = disp.slot
    plan.moves.forEach(function(m) { map[m[0]] = m[1] })
    var now = function(n) { return map[n] || n }
    var gone = h.from !== cur && on(h.from).length === 1 ? now(h.from) : 0
    var emptied = on(h.from).length === 1
    ids.forEach(function(n) { if (map[n]) { from["p" + map[n]] = disp["p" + n] } })
    if (n) { d = cellOf(n); d = { x: d.x, y: d.y, nw: d.nw * d.k, nh: d.nh * d.k } }
    else if (g.at === ids.length) d = disp.plus
    from["p" + plan.at] = { x: d.x, y: d.y, k: Math.max(d.nw, 8) / a.w, nw: a.w, nh: a.h, o: 1 }
    var moved = {}
    for (var k in sent) moved[now(Number(k))] = true
    moved[plan.at] = true
    sent = moved
    dropped = { ws: plan.at, at: goes, was: null }
    dropGiveUp.restart()
    var was = all
    rebase(function() {
      gap = null; slotWas = null
      snap = Object.assign({}, snap, {
        cur: now(snap.cur),
        ids: ids.map(now).filter(function(n) { return n !== gone }).concat([plan.at]).sort(function(x, y) { return x - y }),
        wins: wins.concat(tucked.filter(function(w) { return goes[w.id] })).map(function(w) { return Object.assign({}, w, { ws: goes[w.id] ? plan.at : now(w.ws) }) }),
        tucked: tucked.filter(function(w) { return !goes[w.id] })
      })
      if (!tucked.length && snap.tuckedUp) snap.tuckedUp = false
      loft(was)
      cur = now(cur); look = look === h.from && gone ? cur : now(look)
    }, from)
    wins.forEach(function(w) { if (goes[w.id] || plan.moves.some(function(m) { return m[1] === w.ws })) want[w.id] = w.ws })
    renumbered(function(names) { return Names.renumber(names, map, emptied ? [h.from] : [], [plan.at]) })
    swapped = want
    swapGiveUp.restart()
    desktop.insertWorkspace(plan.moves, h.all ? tray : h.id, plan.at)
    desktop.refresh()
  }
  // ---- the scratchpad: S beside the numbers, with the icons of what is on it
  // Point at S and a tray unfolds under it, with its windows; click S and it stays. It is
  // always in the middle of the screen, and scrolls sideways when there are more than fit.
  // Windows are taken there and from there like anywhere else. Folded, they are still drawn,
  // too faint to see, so that it can unfold at once.
  readonly property int tray: Layout.TUCKED
  readonly property bool selAway: tucked.some(function(w) { return w.id === sel })
  readonly property int trayAll: tucked.length
  readonly property var sFit: Layout.capsule(trayAll, Style.space)
  property real sWide: sFit.w
  Behavior on sWide { enabled: root.shown; NumberAnimation { duration: Style.duration(190); easing.type: Easing.OutCubic } }
  onSWideChanged: if (shown) tick.start()
  property var trayBox: ({ x: 0, y: 0, w: 0, h: 0, view: { x: 0, y: 0, w: 0, h: 0 }, cells: {}, max: 0, slide: 0 })
  property bool trayPinned: false  // it stays, until a click elsewhere
  property bool trayNear: false    // the pointer is at it, or on its way there
  property bool trayMuted: false   // not again before the pointer has been away
  property int trayAt: 0           // where in it the keyboard is
  property var trayFold: ({ x: 0, v: 0 }) // 0 folded, 1 all there
  property bool trayOut: false     // its windows are in it, not in S
  property var aloft: ({})         // windows on their way there or from there
  readonly property bool trayFree: target === 1 && p > 0.6 && !swiping && !cardOpen && !editing && !(held && held.moved) && !bloom && !summoned && !arranging && !asking
  // Looked for and found there, it shows them, unless that would hide the one that is chosen.
  readonly property bool traySought: {
    if (query === "" || summon >= 0 || !tucked.some(hit)) return false
    var w = win(sel), b = w && w.ws !== tray && hit(w) ? raw["w" + w.id] : null, T = trayBox
    return !b || b.y >= T.y + T.h || b.y + b.nh * b.k <= T.y || b.x >= T.x + T.w || b.x + b.nw * b.k <= T.x
  }
  // Its header is what all of it is taken by.
  function onHeader(x, y) { return trayAll > 0 && covers(x, y) && y < trayBox.view.y - 4 }
  readonly property bool trayGrip: !held && pointer.containsMouse && onHeader(pointer.mouseX, pointer.mouseY)
  // Then it is a card like a workspace, with all of its windows, small enough to see what is below it.
  function bundle(h) {
    var T = box("tray"), a = snap.area
    h.was = {}
    tucked.forEach(function(w) { h.was[w.id] = disp["w" + w.id] })
    h.tray = T
    h.head = { x: T.x, y: T.y, w: T.w, h: trayBox.view.y - trayBox.y }
    h.nw = a.w; h.nh = a.h
    h.k = h.want = h.size = h.snug = Math.min(Style.space(250) / a.w, Style.space(170) / a.h)
    h.gx = (h.sx - T.x) / T.w
    h.gy = -headH / 2 / (h.nh * h.k)
  }
  // Out of the tray and into the card, as far as it has got.
  function bundled(d) {
    var h = held, spot = heldAt(h), f = Math.max(0, Math.min(1, h.form)), B = Layout.bundle(tucked, h.nw, h.nh, h.nw * 0.025), T = h.tray, far = function(a, b) { return a + (b - a) * f }
    d.tray = Object.assign({}, d.tray, { o: 0 })
    d.pack = { x: far(T.x, spot.x), y: far(T.y, spot.y - headH), k: 1, nw: far(T.w, h.nw * h.k), nh: far(T.h, h.nh * h.k + headH), o: 1 }
    tucked.forEach(function(w) {
      var c = B[w.id], to = { x: spot.x + c.x * h.k, y: spot.y + c.y * h.k, k: c.k * h.k }, was = h.was[w.id] || to
      d["w" + w.id] = { x: far(was.x, to.x), y: far(was.y, to.y), k: far(was.k, to.k), nw: w.w, nh: w.h, o: far(was.o === undefined ? 1 : was.o, 1) }
    })
  }
  readonly property bool trayUp: trayFree && (trayPinned || trayNear || traySought)
  onTrayUpChanged: Qt.callLater(trayTurned) // what follows moves things, which trayUp itself looks at
  function trayTurned() {
    if (!shown || !snap) return
    if (trayUp && !trayOut) { slideStop(); slide = 0; rebase(function() { trayOut = true }) }
    if (trayUp && win(sel) && win(sel).ws === tray && ring) traySee(sel)
    tick.start()
  }
  onTrayFreeChanged: if (!trayFree && target === 1) trayPinned = trayNear = false
  function trayReset() { trayPinned = trayNear = trayMuted = trayOut = false; trayFold = { x: 0, v: 0 }; aloft = {}; slide = 0; slideStop(); shows = null; openSoon.stop(); closeLate.stop() }
  function trayShut() {
    trayPinned = trayNear = false
    trayMuted = true
    openSoon.stop(); closeLate.stop()
    var w = win(sel)
    if (w && w.ws === tray) { sel = favourite(look); ring = false; ringOff = null }
  }
  function trayTap() { if (trayPinned) trayShut(); else { trayMuted = false; trayPinned = true } }

  // Where all of that is, for any p. Coming from the scratchpad, its windows go up from where
  // they are on the desktop, and down there again.
  function trayPlace(out, at) {
    var a = snap.area, r = rail, up = Style.space(8), drop = -up * (1 - trayFold.x)
    var T = trayBox = Layout.tray({ area: a, top: r.y + r.h + 4 + up, wins: tucked, slide: slide, unit: Style.space, none: nothing.implicitWidth })
    var fold = Math.min(1, trayFold.x), see = fold * Math.max(0, Math.min(1, (at - 0.6) / 0.4))
    out.tray = { x: T.x, y: T.y + drop, k: 1, nw: T.w, nh: T.h, o: see }
    tucked.forEach(function(w, i) {
      var c = T.cells[w.id], up = aloft[w.id] === true, to
      if (trayOut) to = { x: c.x, y: c.y + drop, k: c.k, o: up ? 1 : c.seen ? fold : 0 }
      else {
        var k = sFit.side * 1.2 / Math.max(w.w, w.h), n = Math.min(i, Math.max(0, sFit.icons - 1))
        to = { x: r.sx + (trayAll > 0 ? sFit.left + n * sFit.step + sFit.side / 2 : r.sw / 2) - w.w * k / 2, y: r.y + r.h / 2 - w.h * k / 2, k: k, o: up ? 1 : 0 }
      }
      var q = snap.tuckedUp ? Layout.mix({ x: a.x + w.x, y: a.y + w.y, k: 1, o: 1 }, to, Layout.zoom(at, to.k)) : to
      if (!snap.tuckedUp) q.o *= Math.max(0, Math.min(1, (at - 0.6) / 0.4))
      q.nw = w.w; q.nh = w.h
      out["w" + w.id] = q
    })
  }
  function trayStep(dt) {
    if (target !== 1) return false // on the way down it stays as it is
    var to = trayUp ? 1 : 0, f = trayFold, s, busy = false
    if (f.x !== to || f.v !== 0) {
      s = still ? [0, 0] : Motion.spring(f.x - to, f.v, trayUp ? motion.trayUp : motion.trayDown, dt)
      busy = Math.abs(s[0]) > 0.002 || Math.abs(s[1]) > 0.02
      trayFold = busy ? { x: to + s[0], v: s[1] } : { x: to, v: 0 }
    }
    if (!to && !busy && trayOut) rebase(function() { trayOut = false })
    if (slideHeld && Date.now() - slideStamp > 140) slideLetGo(0)
    if (slideHeld) return true
    var end = Math.max(0, Math.min(trayBox.max, slide))
    if (slideGoal === null) { if (end === slide) return busy; slideGoal = end }
    slideGoal = Math.max(0, Math.min(trayBox.max, slideGoal))
    s = still ? [0, 0] : Motion.spring(slide - slideGoal, slideVel, slidePace, dt)
    slide = slideGoal + s[0]; slideVel = s[1]
    if (Math.abs(s[0]) > 0.3 || Math.abs(slideVel) > 5) return true
    slide = slideGoal; slideStop()
    return busy
  }
  // Whether this point is on the tray: what is under it is not to be had.
  function covers(x, y) { return trayUp && trayFold.x > 0.3 && inside(box("tray"), x, y) }
  function trayWindowAt(x, y) {
    var v = trayBox.view
    if (x < v.x || x > v.x + v.w) return null
    return tucked.filter(function(w) { return inside(box("w" + w.id), x, y) })[0] || null
  }

  // Only a pointer that moves unfolds it or lets it go: not what moves under it. On its way
  // over from S there is time, also across the numbers in between.
  Timer { id: openSoon; interval: 50; onTriggered: root.trayNear = root.trayFree }
  Timer { id: closeLate; interval: 220; onTriggered: root.trayNear = false }
  function trayPoint(x, y, there) {
    var r = rail, n = there ? cellAt(x, y) : 0, s = { x: r.sx, y: r.y, w: r.sw, h: r.h }, b = box("tray")
    if (n !== tray) trayMuted = false
    var on = n === tray && !trayMuted, way = there && trayUp && Layout.between(s, b, x, y)
    if (on || (there && trayUp && inside(b, x, y)) || (way && n === 0)) {
      closeLate.stop()
      if (trayUp) trayNear = true
      else if (trayFree && !openSoon.running) openSoon.restart()
      return
    }
    openSoon.stop()
    if (trayNear && (way || !closeLate.running)) { closeLate.interval = way ? 450 : 220; closeLate.restart() }
  }
  // A click on it, or while it is there.
  function trayPress(x, y) {
    if (covers(x, y)) {
      var v = trayBox.view, edge = Style.space(28)
      // Half in sight at an end, one comes into sight first.
      var by = trayBox.max && inside({ x: trayBox.x, y: v.y, w: trayBox.w, h: v.h }, x, y) ? x < v.x + edge && slide > 1 ? -1 : x > v.x + v.w - edge && slide < trayBox.max - 1 ? 1 : 0 : 0
      if (by) slideTo(slide + by * v.w * 0.7)
      else if (trayWindowAt(x, y)) return false
      else if (onHeader(x, y)) {
        held = {
          all: true, id: "", ws: 0, from: tray, sx: x, sy: y, x: x, y: y, moved: false, over: 0, form: 0, vf: 0, out: false,
          gx: 0, gy: 0, k: 1, want: 1, vk: 0, rail: 0, dock: 0, vd: 0, size: 1, spot: null, snug: 1, nw: 1, nh: 1, vx: 0, vy: 0, t: Date.now()
        }
        return true
      }
      held = { none: true, dead: true, sx: x, sy: y }
      return true
    }
    if (!trayPinned) return false
    trayShut()
    if (windowAt(x, y) || workspaceAt(x, y) || headAt(x, y) || atPlus(x, y)) return false
    held = { none: true, dead: true, sx: x, sy: y }
    return true
  }
  function trayInto() {
    if (!trayAll || !trayFree || (query && !tucked.some(hit))) return false
    trayPinned = true
    var w = tucked[Math.min(trayAt, trayAll - 1)]
    if (!hit(w)) w = tucked.filter(hit)[0]
    select(w.id); traySee(w.id)
    return true
  }
  function trayArrow(dx, dy) {
    var l = tucked.filter(function(w) { return hit(w) || w.id === sel }), i = l.indexOf(win(sel))
    if (!ring) { select(sel); return true }
    if (dx) { if (l[i + dx]) { select(l[i + dx].id); traySee(sel) } return true }
    if (dy < 0) return true
    if (query && !wins.some(hit)) return false
    // Back down, to what is below.
    trayShut()
    var w = win(favourite(look))
    if (!w || !hit(w)) w = wins.filter(hit)[0]
    if (w) goSee(w)
    return true
  }

  // Its scrolling: along with the fingers, further with a push, a wheel a notch at a time.
  property real slide: 0
  property real slideVel: 0
  property real slideStamp: 0
  property bool slideHeld: false
  property var slideGoal: null
  property real slidePace: 18
  function slideStop() { slideVel = 0; slideHeld = false; slideGoal = null }
  function slideTo(x) { slideHeld = false; slideGoal = Math.max(0, Math.min(trayBox.max, x)); slidePace = 18; tick.start() }
  function traySee(id) { var T = trayBox; if (T.max) slideTo(Layout.slideTo(Object.assign({}, T, { slide: slideGoal === null ? slide : slideGoal }), id, Style.space(44))) }
  function slideBy(by, dt) {
    if (!by || !trayBox.max) return
    var edge = (slide < 0 && by < 0) || (slide > trayBox.max && by > 0)
    by *= edge ? 0.35 : 1.6
    slideHeld = true; slideGoal = null
    slideVel += (by / dt - slideVel) * 0.4
    slideStamp = Date.now()
    slide += by
    compose()
    tick.start()
  }
  function slideLetGo(v) {
    if (!slideHeld) return
    slideHeld = false
    slidePace = 9
    slideGoal = Math.max(0, Math.min(trayBox.max, slide + v / slidePace))
    slideVel = Motion.landing(v, slideGoal - slide, slidePace)
    tick.start()
  }

  // The windows that went there, or came from there, since it was like this. They fly over
  // everything, and those that go into S are gone once they are there.
  function loft(was) {
    var before = {}, up = null
    was.forEach(function(w) { before[w.id] = w.ws })
    all.forEach(function(w) { if (before[w.id] && before[w.id] !== w.ws && (w.ws === tray || before[w.id] === tray)) { up = up || Object.assign({}, aloft); up[w.id] = true } })
    if (up) aloft = up
  }
  function inTray(id) { return !aloft[id] && !inHand(id) && !(snap.tuckedUp && p < 0.999) }
  // Held, or let go of and not there yet.
  function inHand(id) { return (held !== null && held.moved === true && (held.all ? tucked.some(function(w) { return w.id === id }) : held.id === id)) || (dropped !== null && dropped.at[id] !== undefined) }
  function aloftNow(list) { var up = Object.assign({}, aloft); list.forEach(function(id) { up[id] = true }); aloft = up }
  function landed() {
    var left = null
    for (var id in aloft) if (!off["w" + id] && !(dropped && dropped.at[id])) { left = left || Object.assign({}, aloft); delete left[id] }
    if (left) aloft = left
  }
  // It is to come down with us, or not to be there. Until Hyprland says so itself.
  property var shows: null
  function show(up) {
    if (up || (snap.tuckedUp && !up) || (Object.keys(sent).length && !trayAll)) { if (!up) desktop.hideScratchpad(); shows = { up: up, until: Date.now() + 900 } }
    if (snap.tuckedUp !== up) rebase(function() { snap = Object.assign({}, snap, { tuckedUp: up }) })
  }

  // Back to its own place, at the speed it was let go.
  function settle(h) {
    var f = {}, at = resting(h)
    f["p" + h.ws] = at
    on(h.ws).forEach(function(w) { var d = disp["w" + w.id]; f["w" + w.id] = { x: d.x, y: d.y, k: d.k, nw: d.nw, nh: d.nh, o: 1, v: at.v } })
    rebase(function() {}, f)
  }
  // The two trade places here at once, or the one takes a number nothing had; Hyprland follows, and is not asked where
  // anything is until it has.
  property var swapped: null
  Timer { id: swapGiveUp; interval: 600; onTriggered: root.swapOver() }
  function swapOver() {
    var s = desktop.snapshot(), was = calledWas
    calledWas = null
    // It never came through: the names go back as well.
    if (was && swapped && s && s.wins.concat(s.tucked).some(function(w) { return swapped[w.id] && swapped[w.id] !== w.ws })) rename(function() { return was })
    swapped = null
    follow()
  }
  // The names move along at once, in the same go as the numbers.
  property var calledWas: null
  function renumbered(change) {
    rename(function(names) { calledWas = names; return change(names) })
  }
  function swap(a, b) {
    var other = function(n) { return n === a ? b : n === b ? a : n }
    var from = {}, want = {}
    from["p" + b] = disp["p" + a]
    if (disp["p" + b]) from["p" + a] = disp["p" + b]
    rebase(function() {
      snap = Object.assign({}, snap, { cur: other(snap.cur), ids: ids.map(other).sort(function(x, y) { return x - y }), wins: wins.map(function(w) { return Object.assign({}, w, { ws: other(w.ws) }) }) })
      cur = other(cur); look = other(look)
    }, from)
    wins.forEach(function(w) { if (w.ws === a || w.ws === b) want[w.id] = w.ws })
    renumbered(function(names) { return Names.swap(names, a, b) })
    swapped = want
    swapGiveUp.restart()
    desktop.swapWorkspaces(a, b)
    desktop.refresh()
  }
  function resting(h) {
    var quiet = Date.now() - h.t > 80, spot = heldAt(h)
    return {
      x: spot.x, y: spot.y, k: h.k, nw: h.nw, nh: h.nh, o: 1,
      v: quiet ? {} : { x: Math.max(-2500, Math.min(2500, h.vx)), y: Math.max(-2500, Math.min(2500, h.vy)) }
    }
  }
  function cancelDrag() {
    var h = held
    held = null; pressed = ""
    if (!h || !h.moved) return
    if (h.ws) settle(h)
    else putBack(h)
  }

  Loader {
    id: themedIcons
    active: root.themed
    sourceComponent: ThemedIcons {}
  }
  property int desktopEntriesRevision: 0
  property var desktopEntryCache: ({ index: null })
  Connections {
    target: DesktopEntries.applications
    function onValuesChanged() {
      root.desktopEntryCache.index = null
      root.desktopEntriesRevision++
    }
  }
  function desktopEntriesIndex() {
    var _rev = root.desktopEntriesRevision
    if (!root.desktopEntryCache.index) {
      var entries = DesktopEntries.applications ? DesktopEntries.applications.values : []
      root.desktopEntryCache.index = IconResolver.buildIndex(entries)
    }
    return root.desktopEntryCache.index
  }

  function normalIconFor(cls) {
    var entry = cls ? DesktopEntries.heuristicLookup(cls) : null, names = []
    if (entry && entry.icon) names.push(entry.icon)
    if (cls) names.push(cls, cls.toLowerCase())
    var lib = shell ? shell.appLibrary : null
    if (lib) return lib.iconSource(names)
    for (var i = 0; i < names.length; i++) { var f = Quickshell.iconPath(names[i], true); if (f) return f }
    return Quickshell.iconPath("application-x-executable", true)
  }

  function iconFor(cls, title, initialClass, appId) {
    if (!root.themed || !themedIcons.item) return normalIconFor(cls)
    var names = IconResolver.iconCandidates(root.desktopEntriesIndex(), cls, title, initialClass, appId)
    if (cls) {
      var entry = DesktopEntries.heuristicLookup(cls)
      if (entry && entry.icon && names.indexOf(entry.icon) === -1) {
        var rawIdx = names.indexOf(cls)
        if (rawIdx >= 0) names.splice(rawIdx, 0, entry.icon)
        else names.push(entry.icon)
      }
    }
    for (var i = 0; i < names.length; i++) {
      var name = String(names[i] || "").trim()
      if (!name) continue
      if (name.indexOf("file://") === 0 || name.indexOf("image://") === 0) return name
      if (name.charAt(0) === "/") return "file://" + name.split("/").map(encodeURIComponent).join("/")
      var themed = themedIcons.item.source(name)
      if (themed) return themed
    }
    var lib = shell && shell.appLibrary && typeof shell.appLibrary.iconSource === "function" ? shell.appLibrary : null
    if (lib) {
      var libUrl = lib.iconSource(names)
      if (libUrl) return libUrl
    }
    for (var j = 0; j < names.length; j++) {
      var f = Quickshell.iconPath(names[j], true)
      if (f) return f
    }
    return themedIcons.item.source("application-x-executable") || Quickshell.iconPath("application-x-executable", true)
  }

  // ---- what it looks like
  property alias paper: paper
  Wallpaper { id: paper }
  BarLook {
    id: bar
    config: root.shell ? root.shell.barConfig : null
    wallpaper: paper.source
    screen: root.snap ? Qt.size(panel.width, panel.height) : Qt.size(1, 1)
    spot: Qt.rect(root.rail.sx - 4, root.rail.y - 4, root.rail.total + 8, root.rail.h + 8)
  }
  OverlayWindow {
    id: panel
    shown: root.shown || root.standby
    WlrLayershell.namespace: "liftoff"
    // Tiles are split where the focus is, and as long as it is ours alone Hyprland gives it to none of them.
    shownKeyboardFocus: root.target !== 1 ? WlrKeyboardFocus.None : root.holding && root.arranging.tiles ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.Exclusive

    readonly property var area: root.snap ? root.snap.area : ({ x: 0, y: 0, w: 1, h: 1 })
    // Of the largest screen, not of this window: it has to stay the same while
    // unmapped, or the wallpaper would be decoded again at every opening.
    readonly property size decode: {
      var w = 1, h = 1
      Quickshell.screens.forEach(function(s) { w = Math.max(w, Math.ceil(s.width * s.devicePixelRatio)); h = Math.max(h, Math.ceil(s.height * s.devicePixelRatio)) })
      return Qt.size(w, h)
    }
    readonly property url wallpaper: paper.source
    // OverlayWindow says this itself, in the middle of working out what depends on it, which is a binding loop.
    onTargetMonitorChanged: if (targetMonitor && targetMonitor === Hyprland.focusedMonitor) focusConfirmed = true
    onBackingWindowVisibleChanged: if (backingWindowVisible) root.mark("window")
    onStrictReadyChanged: if (strictReady) root.mark("screen")
    onContentRevealedChanged: if (contentRevealed) root.mark("shown")

    // The bar stays the real one: never covered, still clickable.
    mask: Region { x: panel.area.x; y: panel.area.y; width: root.target === 1 ? panel.area.w : 0; height: root.target === 1 ? panel.area.h : 0 }

    Item {
      id: scene
      x: panel.area.x; y: panel.area.y
      width: panel.area.w; height: panel.area.h
      clip: true
      // Standing by it is still drawn, once, too faint to change a single
      // pixel: that is what gets everything loaded.
      opacity: root.revealed ? 1 : 0.0015
      focus: true
      Keys.onPressed: function(event) { root.key(event) }
      Keys.onReleased: function(event) { if (event.key === Qt.Key_Meta || event.key === Qt.Key_Super_L || event.key === Qt.Key_Super_R) root.superDown = false }

      Item {
        // Everything inside is placed in screen coordinates.
        id: world
        x: -scene.x; y: -scene.y
        width: panel.width; height: panel.height

        Rectangle { anchors.fill: parent; color: Commons.Color.background }
        Image {
          // Small, so it can be there all the time: for when the real one, let go of at rest, takes long to come.
          anchors.fill: parent
          visible: backdrop.status !== Image.Ready
          source: panel.wallpaper
          sourceSize: Qt.size(Math.ceil(panel.decode.width / 4), Math.ceil(panel.decode.height / 4))
          fillMode: Image.PreserveAspectCrop
          asynchronous: true
          retainWhileLoading: true
        }
        Image {
          id: backdrop
          anchors.fill: parent
          retainWhileLoading: !root.asleep
          source: root.asleep ? "" : panel.wallpaper // kept decoded while standing by: a large one takes longer than a swipe
          sourceSize: panel.decode
          fillMode: Image.PreserveAspectCrop
          asynchronous: true
          mipmap: true
          onStatusChanged: root.maybeReveal()
        }

        Repeater {
          model: ScriptModel { values: root.prefs.view === "spread" ? root.ids.filter(function(n) { return n === root.cur }) : root.ids.concat(root.ghostly) }
          Plate {
            required property int modelData
            readonly property bool blooms: root.kin(modelData) !== null
            z: root.carrying(modelData) ? 700 : modelData === root.big ? 20 : root.lit(modelData) && root.hush.x > 0 ? 15 : 10
            quiet: root.lit(modelData) ? 1 : root.quiet
            raised: root.lit(modelData) ? root.hush.x : 0
            cover: blooms && root.bloom.made ? (1 - root.veil(modelData)) * Math.max(0, Math.min(1, root.p)) : 0
            r: root.disp["p" + modelData] || null
            area: panel.area
            screen: Qt.size(panel.width, panel.height)
            wallpaper: panel.wallpaper
            decode: panel.decode
            dimmed: root.query !== "" && !root.meant(modelData) && !root.on(modelData).some(root.hit)
          }
        }

        // The new-workspace slot, and in the strip the gap the large one left.
        Rectangle {
          readonly property var b: root.box("plus")
          readonly property bool hot: (root.held && root.held.over === -1 && root.gap && root.gap.at === root.ids.length) || (!root.held && pointer.containsMouse && root.atPlus(pointer.mouseX, pointer.mouseY))
          z: 12
          x: b.x; y: b.y; width: b.w; height: b.h
          visible: opacity > 0
          opacity: b.o * root.labels * root.quiet
          radius: Style.cornerRadius
          color: Qt.alpha(Commons.Color.background, hot ? 0.8 : 0.4)
          border.width: hot ? 2 : 1
          border.color: hot ? Commons.Color.accent : Qt.alpha(Commons.Color.foreground, 0.4)
          Text {
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: "+"
            color: parent.hot ? Commons.Color.accent : Commons.Color.foreground
            font { family: Style.font.family; pixelSize: Style.font.iconLarge }
          }
        }
        Rectangle {
          // where a held window would get a workspace of its own
          readonly property var b: root.box("slot")
          z: 13
          x: b.x; y: b.y; width: Math.max(0, b.w); height: b.h
          visible: opacity > 0 && root.prefs.view !== "spread"
          opacity: b.o
          radius: Style.cornerRadius
          color: Qt.alpha(Commons.Color.accent, 0.16)
          border.width: 2
          border.color: Commons.Color.accent
          clip: true
          Text {
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: "+"
            color: Commons.Color.accent
            font { family: Style.font.family; pixelSize: Style.font.iconLarge }
          }
        }
        Rectangle {
          readonly property var b: root.box("ghost")
          z: 12
          x: b.x; y: b.y; width: b.w; height: b.h
          visible: opacity > 0
          opacity: b.o * root.labels * root.quiet
          radius: Style.cornerRadius
          color: Qt.alpha(Commons.Color.background, 0.3)
          border.width: 1
          border.color: Qt.alpha(Commons.Color.foreground, 0.25)
          Text {
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: Commons.I18n.formatNumber((root.look - 1) % 10 + 1)
            color: Qt.alpha(Commons.Color.foreground, 0.65)
            font { family: Style.font.family; pixelSize: Style.font.iconLarge }
          }
        }

        Repeater {
          id: thumbs
          model: ScriptModel { values: root.all.map(function(w) { return w.id }) }
          onCountChanged: root.maybeReveal()
          Thumb {
            required property string modelData
            required property int index
            readonly property var w: root.win(modelData)
            windowId: modelData
            // In the tray, and cut off where that ends, unless it is on its way.
            readonly property bool away: w !== null && w.ws === root.tray
            readonly property Item place: away && root.inTray(modelData) ? trayWorld : world
            onPlaceChanged: parent = place
            onParentChanged: if (parent && parent !== place) parent = place
            kept: away
            picture: root.desktop ? root.desktop.picture : null
            r: root.disp["w" + modelData] || null
            lifted: root.inHand(modelData) && !several
            readonly property bool several: root.inHand(modelData) && root.packed
            readonly property bool carried: w !== null && root.carrying(w.ws)
            pressed: root.pressed === modelData
            quiet: w !== null && root.lit(w.ws) ? 1 : root.quiet
            veil: (w !== null ? root.veil(w.ws) : 1) * come
            // Never an empty tile: it is there as soon as its picture is.
            property real come: root.coming[modelData] ? 0 : 1
            Behavior on come { enabled: come === 0; NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }
            dpr: panel.devicePixelRatio
            watched: root.shown
            // Before you go up the others are as large as the desktop too, but not to be seen.
            near: root.p > 0.98 || lifted || several || (w !== null && w.ws === (root.target === 0 && root.shown ? root.pointed : root.cur))
            turn: root.turns > index || (root.shown && w !== null && (w.ws === root.cur || (away && root.snap.tuckedUp)))
            cut: root.cutOf(w)
            whole: w !== null && root.single(w)
            within: r !== null && (!cut || whole || (cut.r > cut.l && cut.b > cut.t)) && r.o > 0.004 && r.x < panel.width && r.y < panel.height && r.x + r.nw * r.k > 0 && r.y + r.nh * r.k > 0
            live: root.shown && root.revealed && (root.prefs.live === "all" || (w !== null && w.ws === root.pointed) || lifted || several) && (!away || root.trayUp || root.snap.tuckedUp || lifted || several || root.aloft[modelData] === true) && !(root.desktop && root.desktop.parting[modelData])
            dimmed: w !== null && ((w.ws === root.clearing && !root.flung) || w.id === root.closing || (root.query !== "" && !root.hit(w)))
            lineWidth: root.desktop ? root.desktop.borderSize : 2
            // On the desktop the focused window has the accent border; as the
            // overview opens that hands over to the selection.
            readonly property bool flies: root.flying[modelData] === true
            line: lifted || flies || (root.p < 0.02 && w && w.ws === root.cur && !root.snap.tuckedUp && (root.target === 0 ? root.sel : root.favourite(root.cur)) === modelData)
              || (root.p < 0.02 && away && root.snap.tuckedUp && (root.target === 0 ? root.sel : root.front()) === modelData)
              ? Commons.Color.accent : Qt.rgba(0.35, 0.35, 0.35, 0.67)
            z: lifted ? 800 : several || root.aloft[modelData] ? 790 : away ? 620 + (w.floating ? 10 : 0) + Math.max(0, 9 - w.order) : flies ? 331 + (w && w.floating ? 4 : 0) + (w ? Math.max(0, 4 - w.order) : 0) : (carried ? 600 : 0) + (w && w.ws === root.big ? 200 : 100) + (w && w.floating ? 50 : 0) + (w ? Math.max(0, 40 - w.order) : 0)
            onReadyChanged: {
              root.maybeReveal()
              if (ready) root.came(modelData)
            }
            // One that opens while all is up.
            Component.onCompleted: { parent = place; var n = root.win(modelData); if (root.revealed && !ready && n && !root.kin(n.ws) && (n.ws !== root.tray || root.trayUp)) { var c = Object.assign({}, root.coming); c[modelData] = true; root.coming = c } }
            // Should there never be one, it is there without.
            Timer { interval: 1200; running: root.coming[modelData] === true; onTriggered: root.came(modelData) }
          }
        }

        Rectangle {
          // where you are
          readonly property var b: root.box("p" + root.cur)
          z: root.carrying(root.cur) ? 780 : 310
          x: b.x - 2; y: b.y - 2; width: b.w + 4; height: b.h + 4
          visible: opacity > 0
          opacity: root.prefs.view === "spread" || root.spots.indexOf(root.cur) !== -1 ? 0 : root.labels * b.o * root.quiet
          color: "transparent"
          border.width: 2
          border.color: Commons.Color.foreground
        }
        Repeater {
          model: root.glows
          Rectangle {
            // one that is being opened, or gone to
            required property int modelData
            readonly property bool on: root.kin(modelData) !== null && root.bloom.grown && !root.bloom.fading && root.prefs.view !== "spread"
            readonly property var b: root.box("p" + modelData)
            z: 311
            x: b.x - 3; y: b.y - 3; width: b.w + 6; height: b.h + 6
            visible: opacity > 0
            opacity: root.early * b.o * shows
            property real shows: 0
            Component.onCompleted: shows = Qt.binding(function() { return on ? 1 : 0 })
            Behavior on shows { NumberAnimation { duration: Style.duration(120) } }
            color: "transparent"
            border.width: 3
            border.color: Commons.Color.accent
          }
        }
        Repeater {
          model: root.glows
          Column {
            // Its name, in the middle of it for as long as there is nothing else, over a
            // line that breathes until it is all there.
            id: sign
            required property int modelData
            readonly property var m: root.kin(modelData)
            readonly property bool waits: m !== null && root.bloom.made && root.bloom.grown && !root.bloom.fading && root.prefs.view !== "spread"
            readonly property var b: root.box("p" + modelData)
            z: 99 // the windows come over it
            x: b.x + (b.w - width) / 2; y: b.y + (b.h - height) / 2
            width: Math.max(0, b.w - 2 * Style.space(14))
            spacing: Style.space(12)
            visible: waits && opacity > 0
            opacity: waits ? root.early * b.o * Math.max(0, 1 - 2 * root.veil(modelData)) : 0
            Text {
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              textFormat: Text.PlainText
              text: sign.waits ? root.named(sign.modelData) || strings.t("workspace").arg(root.number(sign.modelData)) : ""
              elide: Text.ElideRight
              maximumLineCount: 1
              color: Commons.Color.foreground
              font { family: Style.font.family; pixelSize: Math.round(Style.font.title * 1.4); bold: true }
            }
            Rectangle {
              id: breath
              property real air: 1
              anchors.horizontalCenter: parent.horizontalCenter
              width: Style.space(56); height: 3
              color: Qt.alpha(Commons.Color.accent, 0.22)
              Rectangle {
                anchors.centerIn: parent
                width: Math.round(parent.width * breath.air / 2) * 2; height: parent.height
                color: Commons.Color.accent
              }
              SequentialAnimation on air {
                running: root.shown && !root.still && sign.waits && !root.bloom.ready && !sign.m.ready
                loops: Animation.Infinite
                NumberAnimation { to: 0.25; duration: 620; easing.type: Easing.InOutSine }
                NumberAnimation { to: 1; duration: 620; easing.type: Easing.InOutSine }
              }
            }
          }
        }
        Rectangle {
          // the workspace you are about to pick up, or have
          readonly property int ws: root.held && root.held.ws ? root.held.ws : root.risen
          property int last: 0
          onWsChanged: if (ws) last = ws
          readonly property var b: root.box("p" + last)
          z: root.held && root.held.moved ? 781 : 312
          x: b.x - 2; y: b.y - 2; width: b.w + 4; height: b.h + 4
          visible: opacity > 0
          opacity: ws ? 1 : 0
          Behavior on opacity { NumberAnimation { duration: Style.duration(60) } }
          color: "transparent"
          border.width: 2
          border.color: Commons.Color.accent
        }
        Rectangle {
          // where a dragged window would go
          readonly property int over: root.held && root.held.moved && root.held.over > 0 && (root.held.over !== root.held.from || root.held.spot) ? root.held.over : 0
          readonly property var b: root.box("p" + over)
          z: 311
          visible: over > 0
          x: b.x - 3; y: b.y - 3; width: b.w + 6; height: b.h + 6
          color: Qt.alpha(Commons.Color.accent, spot ? 0 : 0.12)
          border.width: 3
          border.color: Commons.Color.accent
          readonly property var spot: over ? root.held.spot || null : null
          Rectangle {
            // and the half of a tile it would get there
            id: half
            readonly property var to: parent.spot
            readonly property real k: root.disp["p" + parent.over] ? root.disp["p" + parent.over].k : 0
            property var was: ({ x: 0, y: 0, w: 0, h: 0 })
            property bool glides: false
            property int last: 0
            onToChanged: {
              var over = to ? root.held.over : 0
              if (over !== last) glides = false
              if (to) was = to
              glides = to !== null
              last = over
            }
            component Glide: Behavior { enabled: half.glides; NumberAnimation { duration: Style.duration(90); easing.type: Easing.OutCubic } }
            property real ax: was.x
            property real ay: was.y
            property real aw: was.w
            property real ah: was.h
            Glide on ax {}
            Glide on ay {}
            Glide on aw {}
            Glide on ah {}
            visible: to !== null
            x: 3 + ax * k; y: 3 + ay * k; width: aw * k; height: ah * k
            color: Qt.alpha(Commons.Color.accent, 0.35)
            border.width: 2
            border.color: Commons.Color.accent
          }
        }
        Rectangle {
          // behind the scratchpad it is a little darker
          anchors.fill: parent
          z: 610
          visible: opacity > 0
          opacity: root.snap !== null && root.snap.tuckedUp && root.desktop && root.desktop.dim ? root.desktop.dim * Math.max(0, 1 - 1.6 * root.p) : 0
          color: "black"
        }
        Rectangle {
          // the scratchpad, all of it in hand
          id: pack
          property var b: ({ x: 0, y: 0, w: 0, h: 0 })
          readonly property var now: root.disp.pack || null
          onNowChanged: if (now) b = root.box("pack")
          readonly property bool up: now !== null
          z: 785
          x: b.x - 2; y: b.y; width: b.w + 4; height: b.h + 2
          visible: opacity > 0
          opacity: up ? 1 : 0
          Behavior on opacity { enabled: !pack.up; NumberAnimation { duration: Style.duration(110) } }
          color: Qt.alpha(Commons.Color.background, 0.94)
          border.width: 2
          border.color: Commons.Color.accent
          Rectangle {
            width: parent.width; height: root.headH
            color: Commons.Color.accent
            Text {
              id: packMany
              anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
              textFormat: Text.PlainText
              text: Commons.I18n.formatNumber(root.trayAll)
              visible: parent.width > Style.space(90)
              color: Qt.alpha(Commons.Color.background, 0.7)
              font { family: Style.font.family; pixelSize: Style.font.body; bold: true }
            }
            Text {
              anchors { left: parent.left; leftMargin: 10; right: packMany.visible ? packMany.left : parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
              textFormat: Text.PlainText
              text: strings.t("scratchpad")
              elide: Text.ElideRight
              maximumLineCount: 1
              color: Commons.Color.background
              font { family: Style.font.family; pixelSize: Style.font.body; bold: true }
            }
          }
        }
        Item {
          // the scratchpad, unfolded
          id: trayCard
          readonly property var b: root.box("tray")
          readonly property var v: root.trayBox.view
          readonly property color ink: Commons.Color.foreground
          readonly property int pad: 4 // the outline of the chosen one goes around it
          z: 640
          x: b.x; y: b.y; width: b.w; height: b.h
          RectangularShadow { anchors.fill: parent; radius: Style.cornerRadius; blur: 34; offset.y: 10; color: Qt.rgba(0, 0, 0, 0.45); opacity: trayCard.b.o; visible: opacity > 0 }
          Rectangle {
            anchors.fill: parent
            visible: opacity > 0
            opacity: trayCard.b.o
            radius: Style.cornerRadius
            color: Commons.Color.background
            border.width: Math.max(1, Style.space(2))
            border.color: root.trayGrip ? Commons.Color.accent : trayCard.ink
            Text {
              id: trayName
              x: Style.space(16)
              height: Style.space(38)
              verticalAlignment: Text.AlignVCenter
              textFormat: Text.PlainText
              text: strings.t("scratchpad")
              color: root.trayGrip ? Commons.Color.accent : trayCard.ink
              font { family: Style.font.family; pixelSize: Style.font.title; bold: true }
            }
            Text {
              anchors { right: parent.right; rightMargin: Style.space(16) }
              height: Style.space(38)
              visible: root.trayAll > 0
              verticalAlignment: Text.AlignVCenter
              textFormat: Text.PlainText
              text: root.trayAll === 1 ? strings.t("saved.window") : strings.t("saved.windows").arg(Commons.I18n.formatNumber(root.trayAll))
              color: Qt.alpha(trayCard.ink, 0.65)
              font { family: Style.font.family; pixelSize: Style.font.bodySmall }
            }
            Text {
              id: nothing
              x: (parent.width - width) / 2
              y: Style.space(38)
              visible: root.trayAll === 0
              textFormat: Text.PlainText
              text: strings.t("scratchpad.empty")
              color: Qt.alpha(trayCard.ink, 0.7)
              font { family: Style.font.family; pixelSize: Style.font.body }
            }
          }
          Item {
            id: trayView
            clip: true
            x: Style.space(16) - trayCard.pad; y: Style.space(38) - trayCard.pad
            width: Math.max(0, trayCard.width - 2 * x); height: trayCard.v.h + 2 * trayCard.pad
            Item {
              id: trayWorld // in screen coordinates, like everything
              x: -trayView.x - trayCard.x; y: -trayView.y - trayCard.y
              Rectangle {
                readonly property var b: root.box("w" + root.sel)
                z: 700
                visible: root.selAway && root.ring && root.summon < 0 && root.trayUp
                x: b.x + (ringBox.o ? ringBox.o.x : 0) - 3; y: b.y + (ringBox.o ? ringBox.o.y : 0) - 3
                width: b.w + (ringBox.o ? ringBox.o.w : 0) + 6; height: b.h + (ringBox.o ? ringBox.o.h : 0) + 6
                color: "transparent"
                border.width: 3
                border.color: Commons.Color.accent
                radius: Style.cornerRadius
              }
            }
          }
          Repeater {
            // There is more that way.
            model: 2
            Rectangle {
              id: more
              required property int index
              readonly property real hidden: index ? root.trayBox.max - root.slide : root.slide
              x: index ? trayView.x + trayView.width - width : trayView.x
              y: trayView.y
              width: Style.space(44); height: trayView.height
              opacity: trayCard.b.o * Math.max(0, Math.min(1, hidden / 40))
              visible: opacity > 0
              gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: more.index ? 1 : 0; color: Commons.Color.background }
                GradientStop { position: more.index ? 0.55 : 0.45; color: Qt.alpha(Commons.Color.background, 0.8) }
                GradientStop { position: more.index ? 0 : 1; color: Qt.alpha(Commons.Color.background, 0) }
              }
              Item {
                x: more.index ? parent.width - width - 3 : 3
                anchors.verticalCenter: parent.verticalCenter
                width: 8; height: 14
                Repeater {
                  model: [-1, 1]
                  Rectangle {
                    required property int modelData
                    x: -1; y: 6 + modelData * 3.2
                    width: 10; height: 2; antialiasing: true
                    rotation: (more.index ? 45 : -45) * modelData * -1
                    color: trayCard.ink
                  }
                }
              }
            }
          }
        }
        Rectangle {
          id: ringBox
          z: root.flung ? 807 : 320
          visible: opacity > 0
          opacity: root.ring && root.sel !== "" && !root.selAway && root.summon < 0 && root.target === 1 && root.p > 0.5 && !(root.held && root.held.moved) ? 1 : 0
          Behavior on opacity { NumberAnimation { duration: Style.duration(70) } }
          color: "transparent"
          border.width: 3
          border.color: Commons.Color.accent
          radius: Style.cornerRadius
          readonly property var b: root.sight(root.sel)
          property var o: null
          Connections { target: root; function onRingMoved() { ringBox.o = root.ringOff ? { x: root.ringOff.x, y: root.ringOff.y, w: root.ringOff.w, h: root.ringOff.h } : null } }
          x: b.x + (o ? o.x : 0) - 3; y: b.y + (o ? o.y : 0) - 3
          width: b.w + (o ? o.w : 0) + 6; height: b.h + (o ? o.h : 0) + 6
        }

        Repeater {
          model: ScriptModel { values: root.prefs.view === "spread" ? [] : root.ids.concat(root.ghostly) }
          Item {
            id: head
            required property int modelData
            readonly property var b: root.box("p" + modelData)
            readonly property bool here: modelData === root.cur
            readonly property bool typing: root.editing === modelData
            readonly property string title: root.named(modelData)
            readonly property bool hot: typing ? true : root.held ? root.held.ws === modelData || root.held.close === modelData || root.held.keep === modelData : root.gripped === modelData || (root.kept !== null && root.kept.ws === modelData)
            z: root.carrying(modelData) ? 805 : typing ? 812 : 330
            x: b.x; y: b.y - root.headH
            visible: opacity > 0
            readonly property bool lit: root.spots.indexOf(modelData) !== -1
            opacity: b.o * (lit ? root.early : root.labels * (root.lit(modelData) ? 1 : root.quiet))
            width: b.w; height: root.headH
            property real up: hot ? 1 : 0
            Behavior on up { NumberAnimation { duration: Style.duration(head.hot ? 80 : 60); easing.type: Easing.OutCubic } }

            Rectangle {
              // The number, and beside it the name, as far as there is room.
              readonly property real badge: Math.max(Style.space(19), num.implicitWidth + 8)
              readonly property real room: head.width - badge - 8
              readonly property bool says: head.title !== "" && room >= Style.space(24)
              width: badge + (says ? name.width + 8 : 0); height: Style.space(19)
              radius: head.here && !head.lit ? 0 : Style.cornerRadius
              color: head.lit ? Commons.Color.accent : head.here ? Commons.Color.foreground : Qt.alpha(Commons.Color.background, 0.86) // it lies on the wallpaper
              opacity: 1 - head.up
              Text {
                id: num
                x: (parent.badge - width) / 2
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: root.number(head.modelData)
                color: head.here || head.lit ? Commons.Color.background : Commons.Color.foreground
                font { family: Style.font.family; pixelSize: Style.font.body; bold: true }
              }
              Text {
                id: name
                visible: parent.says
                x: parent.badge
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, Math.max(0, parent.room))
                textFormat: Text.PlainText
                text: head.title
                elide: Text.ElideRight
                maximumLineCount: 1
                color: num.color
                font { family: Style.font.family; pixelSize: Style.font.body; bold: head.lit }
              }
            }
            // The title bar, drawn up out of the workspace's top edge.
            Item {
              // As wide as the outline, or as a name needs while it is typed.
              width: Math.max(head.width + 4, head.typing ? Style.space(220) : 0)
              x: head.typing ? Math.max(panel.area.x + 4 - head.x, Math.min(panel.area.x + panel.area.w - 4 - width - head.x, -2)) : -2
              anchors.bottom: parent.bottom
              height: parent.height * head.up
              visible: head.up > 0
              clip: true
              Rectangle {
                width: parent.width; height: head.height
                color: Commons.Color.accent
                Text {
                  id: digit
                  visible: head.typing || head.title !== ""
                  x: 10
                  anchors.verticalCenter: parent.verticalCenter
                  textFormat: Text.PlainText
                  text: root.number(head.modelData)
                  color: Qt.alpha(Commons.Color.background, 0.7)
                  font { family: Style.font.family; pixelSize: Style.font.body; bold: true }
                }
                Loader {
                  active: head.typing
                  anchors { left: digit.right; right: parent.right; leftMargin: 8; rightMargin: 10; top: parent.top; bottom: parent.bottom }
                  sourceComponent: TextInput {
                    id: field
                    verticalAlignment: TextInput.AlignVCenter
                    clip: true
                    selectByMouse: true
                    maximumLength: Names.room(root.draft)
                    color: Commons.Color.background
                    selectionColor: Commons.Color.background
                    selectedTextColor: Commons.Color.accent
                    font { family: Style.font.family; pixelSize: Style.font.body; bold: true }
                    onTextChanged: root.draft = text
                    Component.onCompleted: { text = root.draft; forceActiveFocus(); selectAll() }
                    Keys.onPressed: function(event) {
                      if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) { event.accepted = true; root.editDone(true) }
                      else if (event.key === Qt.Key_Escape) { event.accepted = true; root.editDone(false) }
                    }
                    Text {
                      visible: field.text === "" && field.preeditText === ""
                      anchors { fill: parent; leftMargin: 3 }
                      verticalAlignment: Text.AlignVCenter
                      textFormat: Text.PlainText
                      text: strings.t(root.saving ? "name.save" : "name.hint")
                      elide: Text.ElideRight
                      color: Qt.alpha(Commons.Color.background, 0.6)
                      font: field.font
                    }
                  }
                }
                Text {
                  visible: !head.typing
                  anchors { left: digit.visible ? digit.right : parent.left; right: parent.right; leftMargin: digit.visible ? 8 : 10; rightMargin: (keep.visible ? 2 : 1) * root.headH + 4; verticalCenter: parent.verticalCenter }
                  horizontalAlignment: Text.AlignLeft
                  textFormat: Text.PlainText
                  text: head.title || strings.t("workspace").arg(root.number(head.modelData))
                  elide: Text.ElideRight
                  color: Commons.Color.background
                  font { family: Style.font.family; pixelSize: Style.font.body; bold: true }
                }
                Rectangle {
                  // Saves it. Filled once it has been, and a tick right after.
                  id: keep
                  readonly property bool hot: head.hot && (root.keepHot || (root.held !== null && root.held.keep === head.modelData))
                  readonly property bool ticked: root.kept !== null && root.kept.ws === head.modelData && root.kept.done
                  visible: !head.typing && root.canKeep(head.modelData)
                  anchors { right: shut.left; rightMargin: 3; verticalCenter: parent.verticalCenter }
                  width: root.headH - 6; height: width
                  radius: Math.min(Style.cornerRadius, width / 2)
                  color: hot ? Commons.Color.background : "transparent"
                  Bookmark {
                    anchors.centerIn: parent
                    ticked: keep.ticked
                    full: root.isSaved(head.modelData)
                    ink: keep.hot ? Commons.Color.accent : Commons.Color.background
                  }
                }
                Rectangle {
                  id: shut
                  readonly property bool hot: head.hot && (root.closeHot || (root.held !== null && root.held.close === head.modelData))
                  visible: !head.typing && root.on(head.modelData).length > 0
                  anchors { right: parent.right; rightMargin: 3; verticalCenter: parent.verticalCenter }
                  width: root.headH - 6; height: width
                  radius: Math.min(Style.cornerRadius, width / 2)
                  color: hot ? Commons.Color.background : "transparent"
                  Repeater {
                    model: [45, -45]
                    Rectangle {
                      required property int modelData
                      anchors.centerIn: parent
                      width: 11; height: 1.6; rotation: modelData; antialiasing: true
                      color: shut.hot ? Commons.Color.accent : Commons.Color.background
                    }
                  }
                }
              }
            }
          }
        }
        Repeater {
          model: ScriptModel { values: root.prefs.names === "show" ? root.all.map(function(w) { return w.id }) : [] }
          Tag {
            required property string modelData
            readonly property var w: root.win(modelData)
            readonly property var b: root.sight(modelData)
            readonly property bool away: w !== null && w.ws === root.tray
            readonly property Item place: away && root.inTray(modelData) ? trayWorld : world
            onPlaceChanged: parent = place
            onParentChanged: if (parent && parent !== place) parent = place
            Component.onCompleted: parent = place
            readonly property bool below: root.prefs.view === "spread" && !away
            readonly property bool up: root.held !== null && root.held.moved === true && root.held.id === modelData
            z: up ? 810 : away || root.inHand(modelData) || root.aloft[modelData] ? 791 : w && root.carrying(w.ws) ? 806 : w && w.ws === root.big ? 345 : 340
            name: root.titles[modelData] || ""
            number: below && w ? Commons.I18n.formatNumber((w.ws - 1) % 10 + 1) : ""
            icon: w ? root.iconFor(w.cls, w.title, w.initialClass, w.appId) : ""
            selected: root.ring && root.summon < 0 && root.sel === modelData
            room: Math.max(0, Math.round((away && root.trayOut && root.trayBox.cells[modelData] ? Math.max(b.w, root.trayBox.cells[modelData].w) : b.w) - (below ? 0 : 10)))
            // Not of one that is cut off to less than its name is high: that would stick out of the workspace.
            visible: opacity > 0 && room >= 60 && (below || b.h >= height + 12 || b.h >= root.box("w" + modelData).h - 1)
            opacity: root.labels * b.o * (w !== null && root.lit(w.ws) ? 1 : root.quiet) * (w !== null ? root.coming[modelData] ? 0 : root.veil(w.ws) : 1) * (root.query !== "" && w !== null && !root.hit(w) ? 0.14 : 1)
            x: Math.round(b.x + (b.w - width) / 2)
            y: Math.round(below ? b.y + b.h + 6 : b.y + b.h - height - 6)
          }
        }

        Rectangle {
          // on what stayed open: why we are going there
          id: why
          readonly property var s: root.stays
          readonly property bool up: s !== null && s.back
          property string whom: ""
          property int many: 1
          onSChanged: if (s && s.back) { whom = s.go; many = s.ids.length }
          readonly property var b: root.sight(whom)
          readonly property var a: panel.area
          z: 948
          width: whyText.implicitWidth + Style.space(32); height: Style.space(42)
          x: Math.round(Math.max(a.x + 8, Math.min(a.x + a.w - width - 8, b.x + (b.w - width) / 2)))
          y: Math.round(Math.max(a.y + 8, Math.min(a.y + a.h - height - Style.space(76), b.y + b.h - height - Style.space(44))))
          visible: opacity > 0
          opacity: root.early * shows
          property real shows: up ? 1 : 0
          Behavior on shows { NumberAnimation { duration: Style.duration(80); easing.type: Easing.OutCubic } }
          radius: Style.cornerRadius
          color: Commons.Color.menu.background
          border.width: Math.max(1, Style.space(2))
          border.color: Commons.Color.accent
          TextMetrics { id: whose; font: whyText.font; text: root.titles[why.whom] || ""; elide: Text.ElideRight; elideWidth: Style.space(260) }
          Text {
            id: whyText
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: why.many > 1 ? strings.t("stays.many").arg(Commons.I18n.formatNumber(why.many)) : strings.t("stays").arg(whose.elidedText)
            color: Commons.Color.menu.text
            font { family: Style.font.family; pixelSize: Style.font.title }
          }
        }

        MouseArea {
          id: pointer
          anchors.fill: parent
          hoverEnabled: true
          onContainsMouseChanged: root.trayPoint(mouseX, mouseY, containsMouse)
          acceptedButtons: Qt.LeftButton
          // Windows sliding under a resting pointer are not a choice.
          property real lx: -1
          property real ly: -1
          cursorShape: root.held && root.held.moved ? Qt.ClosedHandCursor : root.editing ? Qt.ArrowCursor : root.closeHot || root.keepHot || root.railHot ? Qt.PointingHandCursor : root.gripped || root.trayGrip ? Qt.OpenHandCursor : root.target === 1 && containsMouse && (root.windowAt(mouseX, mouseY) || root.workspaceAt(mouseX, mouseY)) ? Qt.PointingHandCursor : Qt.ArrowCursor
          onPressed: function(m) { root.panStop(); root.press(m.x, m.y) }
          onWheel: function(e) {
            // Qt rounds a finger's small steps to 0 px, but not in angleDelta,
            // which is 12 to a px. Fingers begin and end, a wheel does not. Nor does
            // a pointing stick, but like fingers it has those 12, and a wheel has less.
            var x = e.angleDelta.x, y = e.angleDelta.y
            var m = Math.max(Math.abs(x), Math.abs(y)), px = Math.max(Math.abs(e.pixelDelta.x), Math.abs(e.pixelDelta.y))
            var f = e.phase !== Qt.NoScrollPhase || m < 14 || (px > 0 && m >= 12 * (px - 0.6))
            var z = f ? 12 * (root.desktop && root.desktop.scrollFactor || 1) : 1
            if (!f && root.covers(e.x, e.y)) root.slideTo((root.slideGoal === null ? root.slide : root.slideGoal) - (Math.abs(x) >= Math.abs(y) ? x : y) * 2)
            else if (!f) root.scroll(x, y, false)
            else root.fingers(x / z, y / z * (root.desktop && root.desktop.naturalScroll === false ? -1 : 1), e.phase === Qt.ScrollEnd)
          }
          onPositionChanged: function(m) {
            if (m.x === lx && m.y === ly) return
            var first = lx < 0
            lx = m.x; ly = m.y
            if (root.spent && Math.hypot(m.x - root.spent.x, m.y - root.spent.y) >= 8) root.spent = null
            if (!first) root.drag(m.x, m.y)
            if (!first) root.trayPoint(m.x, m.y, true)
          }
          onReleased: function(m) { root.lift(m.x, m.y) }
          onCanceled: root.cancelDrag()
        }

        Item {
          // the rail: every number there is. Bright is in use, with a tick for each
          // window; faint is free, and gets an outline while there is something to drop.
          id: railBox
          // (above what is held, in any case)
          readonly property var r: root.rail
          readonly property bool taking: root.held !== null && root.held.moved === true
          readonly property int aimed: root.held && root.held.rail ? root.held.rail : root.railHot
          readonly property real first: r.x - r.sx // where the numbers begin
          z: 815
          x: r.sx; y: r.y - 10 * (1 - root.labels)
          width: r.total; height: r.h
          opacity: root.labels
          visible: opacity > 0.01
          // It looks like the bar: solid, glass or clear, whichever that is.
          readonly property bool solid: bar.look === "opaque"
          readonly property color ink: bar.ink
          readonly property color faint: Qt.alpha(ink, solid ? 0.45 : 0.65)
          readonly property color marked: solid ? Commons.Color.accent : ink // an accent is made for the theme's background
          RectangularShadow { visible: bar.look !== "none"; anchors { fill: parent; margins: -4 } blur: 18; offset.y: 4; color: Qt.rgba(0, 0, 0, 0.16) }
          RectangularShadow { visible: bar.mist; anchors { fill: parent; margins: -4 } blur: 22; spread: 10; color: Qt.alpha(Commons.Color.bar.background, 0.62) }
          Loader {
            anchors { fill: parent; margins: -4 }
            active: bar.look === "glassy" && !root.asleep
            sourceComponent: Glass {
              wallpaper: panel.wallpaper
              decode: panel.decode
              screen: Qt.size(panel.width, panel.height)
              at: Qt.point(railBox.r.sx - 4, railBox.r.y - 4)
              dpr: panel.devicePixelRatio
              blur: bar.blur
              radius: Style.cornerRadius
            }
          }
          Rectangle {
            anchors { fill: parent; margins: -4 }
            radius: Style.cornerRadius
            color: bar.fill
            border.width: railBox.solid ? 1 : 0
            border.color: Qt.alpha(railBox.ink, 0.18)
          }
          Rectangle {
            // glides along to the number you are at
            property int last: 1
            readonly property int n: Math.max(0, railBox.aimed)
            onNChanged: if (n) last = n
            x: railBox.first + (last - railBox.r.base - 1) * (railBox.r.w + railBox.r.gap)
            Behavior on x { enabled: railBox.aimed > 0; NumberAnimation { duration: Style.duration(80); easing.type: Easing.OutCubic } }
            width: railBox.r.w; height: railBox.r.h
            radius: Style.cornerRadius
            color: railBox.taking ? Commons.Color.accent : Qt.alpha(railBox.ink, 0.12)
            opacity: n ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Style.duration(70) } }
          }
          Rectangle { x: railBox.r.line - railBox.r.sx; y: (parent.height - height) / 2; width: 1; height: Style.space(22); color: Qt.alpha(railBox.ink, 0.22) }
          Rectangle {
            // S, the scratchpad: with what is on it, and lit up for as long as there is something to drop
            id: pad
            readonly property var fit: root.sFit
            readonly property bool taking: railBox.taking && (!root.held.ws || root.on(root.held.ws).length > 0)
            readonly property bool own: taking && root.held.from === root.tray
            readonly property bool hot: taking && railBox.aimed === root.tray
            readonly property bool open: root.trayUp || (!railBox.taking && railBox.aimed === root.tray)
            readonly property bool sought: root.query !== "" && root.tucked.some(root.hit)
            readonly property bool used: root.trayAll > 0 || open || taking
            readonly property color ink: hot ? Commons.Color.background : taking || sought ? railBox.marked : used ? railBox.ink : railBox.faint
            width: railBox.r.sw; height: railBox.r.h
            radius: Style.cornerRadius
            scale: hot ? 1.1 : taking && !own ? 1.04 : 1
            Behavior on scale { NumberAnimation { duration: Style.duration(110); easing.type: Easing.OutCubic } }
            color: hot ? Commons.Color.accent : taking ? Qt.alpha(Commons.Color.accent, 0.14) : open ? Qt.alpha(railBox.ink, 0.14) : "transparent"
            Behavior on color { ColorAnimation { duration: Style.duration(70) } }
            border.width: taking || sought ? 2 : 1
            border.color: taking || sought ? Commons.Color.accent : root.snap !== null && root.snap.tuckedUp ? railBox.ink : "transparent"
            Text {
              x: root.trayAll > 0 ? Style.space(9) : (parent.width - width) / 2
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: "S"
              color: pad.ink
              font { family: Style.font.family; pixelSize: Style.font.body; bold: pad.used }
            }
            Repeater {
              model: ScriptModel { values: root.tucked.slice(0, pad.fit.icons).map(function(w) { return w.id }) }
              Image {
                required property string modelData
                required property int index
                readonly property var w: root.win(modelData)
                property string cls: ""
                onWChanged: if (w) cls = w.cls
                x: pad.fit.left + index * pad.fit.step
                Behavior on x { NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }
                anchors.verticalCenter: parent.verticalCenter
                width: pad.fit.side; height: width
                source: w ? root.iconFor(w.cls, w.title, w.initialClass, w.appId) : (cls ? root.iconFor(cls) : "")
                sourceSize: Qt.size(48, 48)
                asynchronous: true
                mipmap: true
                opacity: root.query !== "" && w && !root.hit(w) ? 0.3 : 1
              }
            }
            Text {
              visible: pad.fit.more > 0
              x: pad.fit.left + pad.fit.icons * pad.fit.step
              width: Style.space(24)
              horizontalAlignment: Text.AlignHCenter
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: "+" + Commons.I18n.formatNumber(pad.fit.more)
              color: pad.ink
              font { family: Style.font.family; pixelSize: Style.font.bodySmall; bold: true }
            }
          }
          Repeater {
            model: 10
            Item {
              id: cell
              required property int index
              readonly property int n: railBox.r.base + index + 1
              readonly property int count: root.on(n).length
              readonly property bool here: n === root.cur
              readonly property bool used: here || count > 0
              readonly property bool own: railBox.taking && root.held.ws === n
              readonly property bool hot: railBox.taking && railBox.aimed === n
              readonly property bool lit: root.spots.indexOf(n) !== -1
              readonly property color ink: hot || lit ? Commons.Color.background : here && !own ? bar.paper : own ? railBox.marked : used ? railBox.ink : railBox.faint
              x: railBox.first + index * (railBox.r.w + railBox.r.gap)
              width: railBox.r.w; height: railBox.r.h
              opacity: root.snap !== null && root.desktop && root.desktop.elsewhere(n) ? 0.3 : 1
              Rectangle {
                anchors.fill: parent
                radius: Style.cornerRadius
                color: cell.lit ? Commons.Color.accent : cell.here && !cell.hot && !cell.own ? railBox.ink : "transparent"
                border.width: cell.own ? 2 : 1
                border.color: cell.own ? Commons.Color.accent : railBox.taking && !cell.used && !cell.hot ? Qt.alpha(railBox.ink, 0.3) : "transparent"
              }
              Text {
                anchors { horizontalCenter: parent.horizontalCenter; verticalCenter: parent.verticalCenter; verticalCenterOffset: cell.count ? -3 : 0 }
                textFormat: Text.PlainText
                text: Commons.I18n.formatNumber(cell.index + 1)
                color: cell.ink
                font { family: Style.font.family; pixelSize: Style.font.body; bold: cell.used || cell.hot || cell.lit }
              }
              Row {
                anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 5 }
                spacing: 2
                Repeater {
                  model: Math.min(4, cell.count)
                  Rectangle { width: 5; height: 2; color: cell.ink; opacity: 0.75 }
                }
              }
            }
          }
        }

        Column {
          // saved workspaces by that name, which are not open, and sessions
          z: 950
          x: searchBox.x
          y: searchBox.y - height - 6
          width: searchBox.width
          spacing: 6
          opacity: root.labels
          visible: opacity > 0 && root.target === 1
          Repeater {
            model: root.summons
            Rectangle {
              id: row
              required property var modelData
              required property int index
              readonly property bool at: root.summon === index
              readonly property color ink: at || over.containsMouse ? Commons.Color.accent : Commons.Color.menu.text
              width: parent.width; height: Style.space(42)
              radius: Style.cornerRadius
              color: Commons.Color.menu.background
              border.width: Math.max(1, Style.space(at ? 2 : 1))
              border.color: at ? Commons.Color.accent : Qt.alpha(Commons.Color.menu.border, 0.4)
              Bookmark { id: mark; x: 16; anchors.verticalCenter: parent.verticalCenter; full: true; many: row.modelData.kind !== undefined; ink: row.ink }
              Text {
                id: label
                anchors { left: mark.right; leftMargin: 10; verticalCenter: parent.verticalCenter }
                width: Math.min(implicitWidth, row.width - 36 - mark.width - does.width - 20)
                textFormat: Text.PlainText
                text: row.modelData.kind === "session" ? strings.t("session.tag").arg(row.modelData.name) : row.modelData.name
                elide: Text.ElideRight
                color: row.ink
                font { family: Style.font.family; pixelSize: Style.font.title }
              }
              Text {
                id: does
                anchors { right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
                textFormat: Text.PlainText
                text: row.at ? strings.t("find.open") : row.modelData.kind ? savedCard.spaces(row.modelData.workspaces) : row.modelData.windows === 1 ? strings.t("saved.window") : strings.t("saved.windows").arg(Commons.I18n.formatNumber(row.modelData.windows))
                color: Qt.alpha(Commons.Color.menu.text, 0.7)
                font { family: Style.font.family; pixelSize: Style.font.body }
              }
              MouseArea { id: over; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.summonOne(row.modelData) }
            }
          }
        }
        BorderSurface {
          id: searchBox
          z: 950
          readonly property var goal: root.asking || (root.bloom && (root.summoned || root.bloom.landing) ? root.bloom : root.summoned)
          readonly property bool busy: goal !== null
          readonly property bool asked: busy || root.query !== ""
          readonly property bool found: root.found()
          x: panel.area.x + (panel.area.w - width) / 2
          y: panel.area.y + panel.area.h - height - 18
          width: Style.space(340)
          height: Style.space(42)
          opacity: root.labels
          visible: opacity > 0
          radius: Style.cornerRadius
          color: asked ? Commons.Color.menu.background : "transparent"
          borderSpec: asked ? Border.surfaceSpec("menu", "border", Commons.Color.menu.border, Math.max(1, Style.space(2))) : Border.none()
          Rectangle {
            visible: !searchBox.asked
            anchors.centerIn: parent
            width: hint.implicitWidth + 20; height: Style.space(26)
            radius: Style.cornerRadius
            color: Qt.alpha(Commons.Color.background, 0.86)
          }
          Text {
            id: hint
            visible: !searchBox.asked
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: strings.t("find.hint")
            color: Qt.alpha(Commons.Color.foreground, 0.78)
            font { family: Style.font.family; pixelSize: Style.font.body }
          }
          Text {
            visible: searchBox.asked
            x: 16
            width: parent.width - (searchBox.busy ? 32 : go.width + 44)
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: searchBox.busy ? searchBox.goal.arranged ? strings.t(searchBox.goal.name ? "arrange.undo" : "arrange") : searchBox.goal.last ? strings.t("session.restoring") : strings.t(searchBox.goal.made === false ? "find.going" : "find.opening").arg(searchBox.goal.name) : root.query + "▏"
            elide: searchBox.busy ? Text.ElideRight : Text.ElideLeft
            color: Commons.Color.menu.text
            font { family: Style.font.family; pixelSize: Style.font.title }
          }
          Text {
            id: go
            visible: root.query !== "" && !searchBox.busy
            anchors { right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
            textFormat: Text.PlainText
            text: root.summon >= 0 ? "" : strings.t(!parent.found ? "find.none" : root.selAway ? "find.scratchpad" : "find.go")
            color: Qt.alpha(Commons.Color.menu.text, 0.7)
            font { family: Style.font.family; pixelSize: Style.font.body }
          }
        }
        Button {
          id: prefsButton
          z: 950
          x: panel.area.x + panel.area.w - width - 26
          y: panel.area.y + panel.area.h - height - 24
          opacity: root.labels
          visible: opacity > 0
          bordered: true
          focusable: false
          background: Commons.Color.background
          text: strings.t("prefs")
          onClicked: { root.savedOpen = false; root.prefsOpen = !root.prefsOpen }
        }
        Button {
          id: savedButton
          z: 950
          x: prefsButton.x - width - Style.space(8)
          y: prefsButton.y
          opacity: root.labels
          visible: opacity > 0
          bordered: true
          focusable: false
          background: Commons.Color.background
          text: strings.t("saved")
          onClicked: { root.prefsOpen = false; root.savedOpen = !root.savedOpen; if (root.savedOpen) root.loadShelf() }
        }
        Rectangle {
          // On an empty desktop: what was there before the login.
          id: offer
          readonly property bool up: root.offers && root.target === 1
          z: 950
          x: panel.area.x + (panel.area.w - width) / 2
          y: searchBox.y - height - Style.space(8)
          width: offerText.implicitWidth + Style.space(18) + offerShut.width + Style.space(12); height: Style.space(40)
          visible: opacity > 0
          opacity: root.labels * shows
          property real shows: up ? 1 : 0
          Behavior on shows { NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }
          radius: Style.cornerRadius
          color: Commons.Color.menu.background
          border.width: Math.max(1, Style.space(2))
          border.color: offerOver.containsMouse ? Commons.Color.accent : Commons.Color.menu.border
          property string says: ""
          Binding on says { when: root.last !== null; value: root.last ? strings.t("session.offer").arg(savedCard.spaces(root.last.workspaces)) : ""; restoreMode: Binding.RestoreNone }
          MouseArea { id: offerOver; anchors.fill: parent; enabled: offer.up; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.summonSession({ kind: "last", name: strings.t("session.last") }) }
          Text {
            id: offerText
            x: Style.space(18)
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: offer.says
            color: offerOver.containsMouse ? Commons.Color.accent : Commons.Color.menu.text
            font { family: Style.font.family; pixelSize: Style.font.title }
          }
          Item {
            id: offerShut
            anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
            width: Style.space(36)
            Cross { anchors.centerIn: parent; ink: shutOver.containsMouse ? Commons.Color.accent : Qt.alpha(Commons.Color.menu.text, 0.55) }
            MouseArea { id: shutOver; anchors.fill: parent; enabled: offer.up; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.desktop.dismissLast() }
          }
        }
        Saved {
          id: savedCard
          z: 960
          strings: strings
          open: root.savedOpen
          most: savedButton.y - root.rail.y - root.rail.h - Style.space(30)
          last: root.last
          sessions: root.sessions
          workspaces: root.saved
          names: root.called
          iconFor: root.iconFor
          themed: root.themed
          wallpaper: panel.wallpaper
          decode: panel.decode
          empty: root.desktop ? root.snap !== null && root.wins.length === 0 && root.desktop.bare() : true
          x: panel.area.x + panel.area.w - width - 26
          y: savedButton.y - height - 10 - lift + (root.savedOpen ? 0 : 6)
          opacity: root.savedOpen ? 1 : 0
          visible: opacity > 0
          Behavior on opacity { NumberAnimation { duration: Style.duration(root.savedOpen ? 110 : 80); easing.type: Easing.OutCubic } }
          onSummoned: function(s, replace) { root.summonSession(s, replace) }
          onPicked: function(s, ws) { if (ws) root.jump(ws); else root.summonOne(s) }
          onKeep: function(name) { root.desktop.saveSession(name) }
          onForget: function(kind, slug) { if (kind === "session") root.desktop.forgetSession(slug); else root.desktop.forgetWorkspace(slug) }
          onFinished: scene.forceActiveFocus()
        }
        Preferences {
          z: 960
          prefs: root.prefs
          strings: strings
          x: panel.area.x + panel.area.w - width - 26
          y: prefsButton.y - height - 10 + (root.prefsOpen ? 0 : 6)
          opacity: root.prefsOpen ? 1 : 0
          visible: opacity > 0
          Behavior on opacity { NumberAnimation { duration: Style.duration(root.prefsOpen ? 110 : 80); easing.type: Easing.OutCubic } }
          Behavior on y { NumberAnimation { duration: Style.duration(110); easing.type: Easing.OutCubic } }
          onPicked: function(key, value) { root.choose(key, value) }
        }
      }
    }
  }
}
