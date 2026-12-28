import QtQuick
import QtQuick.Effects
import Quickshell.Widgets
import qs.Commons
import qs.Commons as Commons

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
  readonly property bool ready: view.item ? view.item.ready === true : false
  // There is one to show: of now, or the last there was.
  readonly property bool pictured: ready || had
  property bool had: false
  onReadyChanged: if (ready) had = true
  onWindowIdChanged: had = ready

  function renew() { if (view.item && view.item.renew) view.item.renew() }

  visible: r !== null && (r.o > 0.004 || kept)
  x: r ? r.x : 0
  y: r ? r.y : 0
  width: r ? r.nw : 0
  height: r ? r.nh : 0
  scale: r ? r.k : 1
  transformOrigin: Item.TopLeft
  opacity: r ? Math.max(kept ? 0.0015 : 0, r.o * fade * quiet * Math.max(0.0015, veil)) : 0

  property real fade: dimmed ? 0.14 : 1
  Behavior on fade { NumberAnimation { duration: Style.duration(90); easing.type: Easing.OutCubic } }

  Item {
    anchors.fill: parent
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
    ClippingRectangle {
      anchors.fill: parent
      radius: Style.cornerRadius
      color: Commons.Color.background
      Loader {
        id: view
        anchors.fill: parent
        sourceComponent: root.picture
        onLoaded: {
          item.windowId = Qt.binding(function() { return root.windowId })
          if (item.live !== undefined) item.live = Qt.binding(function() { return root.live })
        }
      }
      // Hyprland gives no picture of a window that is changing size, and with that the one there was is gone too.
      // The last one stays here until there is another.
      ShaderEffectSource {
        readonly property bool stands: view.item ? view.item.stands === true : false
        width: stands ? view.item.was.width : parent.width
        height: stands ? view.item.was.height : parent.height
        sourceItem: view
        hideSource: true
        live: !stands && (!view.item || view.item.shows !== false)
        // Shrunk to a quarter, text needs mipmaps or it shimmers.
        smooth: true
        mipmap: true
      }
    }
  }
}
