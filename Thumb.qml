import QtQuick
import QtQuick.Effects
import qs.Commons
import qs.Commons as Commons
import "lib/Layout.js" as Layout

// One window: its live picture and border. Placed frame by frame by Liftoff.
Item {
  id: root
  property var r: null
  property Component picture: null
  property string windowId: ""
  property color line: Commons.Color.foreground
  property int lineWidth: 2
  property bool dimmed: false
  property real quiet: 1 // less, when it is about another workspace
  property bool pressed: false
  property bool lifted: false
  property bool live: false
  property real veil: 1 // 0 until it may be seen; it is drawn all the same, or there would be no picture
  property bool kept: false // drawn even where nothing is to be seen of it, so that it is there at once
  readonly property bool ready: taken || (view.item ? view.item.ready === true : false)
  // There is one to show: of now, or the last there was.
  readonly property bool pictured: ready || had
  property bool had: false
  onReadyChanged: if (ready) had = true
  onWindowIdChanged: { taken = false; had = ready; decide() }

  // What is off the side of its workspace is cut off there: see Layout.cut. Not in hand, or where each is shown by itself.
  property var cut: null
  property bool whole: false
  property real uncut: whole ? 1 : 0
  Behavior on uncut { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }

  // What Hyprland gives is as large as the window, and live there are two of it. So that is there only while it is
  // live, or for as long as it takes to make the picture here, which stays.
  property bool turn: true    // it may ask for one now: not all do at once
  property bool within: true  // it is on the screen, not scrolled off it
  property bool watched: false // the overview is up
  property bool on: false
  property real since: 0
  property bool taken: false  // the picture here is of after the last renew()
  property bool stale: false  // it is not of the right size any more
  readonly property bool waits: on && (!taken || stale)
  property size of            // the window's size on that picture
  function decide() {
    // Never of one that may be closing just now: see HyprDesktop's parting.
    if (turn && ((live && within) || !taken || stale)) { if (!on && !hush) { since = Date.now(); on = true } }
    else if (on && taken && !stale && !(view.item && view.item.busy)) on = false
  }
  readonly property bool busy: view.item ? view.item.busy === true : false
  readonly property bool hush: view.item ? view.item.hush === true : false
  onHushChanged: { if (!hush) taken = false; decide() } // it stayed, and may look different now
  onBusyChanged: decide()
  onTurnChanged: decide()
  onLiveChanged: decide()
  onWithinChanged: decide()
  onTakenChanged: decide()
  onStaleChanged: decide()
  Component.onCompleted: { measure(); decide() }
  // `ready` again once there is one from after this call.
  function renew() {
    taken = false
    if (view.item && view.item.renew) view.item.renew()
    decide()
  }

  // Half as large in each direction is what the first mipmap would be: as long as it is shown no larger than
  // that, it is the same picture for a quarter of the memory.
  property real dpr: 1
  property bool fine: false
  property bool near: false // it is coming at you, or stays as large as it is
  function measure() { if (r) { if (near && r.k > 0.5) fine = true; else if (!near || r.k < 0.45) fine = false } }
  onRChanged: measure()
  onNearChanged: measure()
  onFineChanged: if (taken) stale = true
  onWidthChanged: if (taken && watched) resized.restart()
  onHeightChanged: if (taken && watched) resized.restart()
  Timer { id: resized; interval: 120; onTriggered: if (root.taken && (Math.abs(root.width - root.of.width) > 1 || Math.abs(root.height - root.of.height) > 1)) root.stale = true }

  visible: r !== null && (r.o > 0.004 || kept || waits)
  x: r ? r.x : 0
  y: r ? r.y : 0
  width: r ? r.nw : 0
  height: r ? r.nh : 0
  scale: r ? r.k : 1
  transformOrigin: Item.TopLeft
  opacity: r ? Math.max(kept || waits ? 0.0015 : 0, r.o * fade * quiet * Math.max(0.0015, veil)) : 0

  property real fade: dimmed ? 0.14 : 1
  Behavior on fade { NumberAnimation { duration: Style.duration(90); easing.type: Easing.OutCubic } }

  Item {
    id: frame
    readonly property var c: root.uncut < 1 ? root.cut : null
    function edge(at, far) { return at + (far - at) * root.uncut }
    clip: c !== null
    x: c ? edge(c.l, -Layout.ROOM) : 0
    y: c ? edge(c.t, -Layout.ROOM) : 0
    width: c ? Math.max(0, edge(c.r, root.width + Layout.ROOM) - x) : root.width
    height: c ? Math.max(0, edge(c.b, root.height + Layout.ROOM) - y) : root.height
    Item {
      x: -frame.x; y: -frame.y
      width: root.width; height: root.height
      scale: root.pressed ? 0.97 : 1
      Behavior on scale { NumberAnimation { duration: Style.duration(80); easing.type: Easing.OutCubic } }

      RectangularShadow {
        anchors.fill: parent
        radius: Style.cornerRadius
        blur: root.lifted ? 90 : 16
        offset.y: root.lifted ? 36 : 0
        color: Qt.rgba(0, 0, 0, root.lifted ? 0.4 : 0.21)
      }
      Rectangle {
        anchors.fill: parent
        anchors.margins: -root.lineWidth
        radius: Style.cornerRadius > 0 ? Style.cornerRadius + root.lineWidth : 0
        color: root.line
      }
      Rectangle {
        anchors.fill: parent
        radius: Style.cornerRadius
        color: Commons.Color.background
        Loader {
          id: view
          anchors.fill: parent
          sourceComponent: root.picture
          onLoaded: {
            item.windowId = Qt.binding(function() { return root.windowId })
            if (item.on !== undefined) item.on = Qt.binding(function() { return root.on })
            if (item.live !== undefined) item.live = Qt.binding(function() { return root.live && root.within })
          }
        }
        // Hyprland gives no picture of a window that is changing size, and with that the one there was is gone too.
        // The last one stays here until there is another.
        ShaderEffectSource {
          id: shot
          readonly property bool fills: root.waits && view.item !== null && view.item.ready === true && !root.hush
          onFillsChanged: if (fills) scheduleUpdate()
          onScheduledUpdateCompleted: if (fills) { root.of = Qt.size(root.width, root.height); root.stale = false; root.taken = true }
          readonly property bool stands: view.item ? view.item.stands === true : false
          width: stands ? view.item.was.width : parent.width
          height: stands ? view.item.was.height : parent.height
          visible: false
          sourceItem: view
          hideSource: true
          live: !stands && (!view.item || view.item.shows !== false)
          textureSize: root.fine ? Qt.size(0, 0) : Qt.size(Math.max(1, Math.floor(root.width * root.dpr / 2)), Math.max(1, Math.floor(root.height * root.dpr / 2)))
          // Shrunk to a quarter, text needs mipmaps or it shimmers.
          smooth: true
          mipmap: true
        }
        // Only this, for round corners: anything that clips takes a copy of all of it first.
        ShaderEffect {
          width: shot.width; height: shot.height
          visible: root.pictured
          property var source: shot
          property size size: Qt.size(width, height)
          property real radius: Style.cornerRadius
          fragmentShader: Qt.resolvedUrl("shaders/picture.frag.qsb")
        }
      }
    }
  }
}
