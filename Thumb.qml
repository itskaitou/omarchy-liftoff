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
  readonly property bool ready: view.item ? view.item.ready === true : false

  function renew() { if (view.item && view.item.renew) view.item.renew() }

  visible: r !== null && r.o > 0.004
  x: r ? r.x : 0
  y: r ? r.y : 0
  width: r ? r.nw : 0
  height: r ? r.nh : 0
  scale: r ? r.k : 1
  transformOrigin: Item.TopLeft
  opacity: r ? r.o * fade * quiet * Math.max(0.0015, veil) : 0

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
        // Shrunk to a quarter, text needs mipmaps or it shimmers.
        layer.enabled: true
        layer.smooth: true
        layer.mipmap: true
      }
    }
  }
}
