import QtQuick
import QtQuick.Effects
import qs.Commons
import qs.Commons as Commons

// One workspace: the wallpaper as it shows behind its windows.
Item {
  id: root
  property var r: null
  property var area: ({ x: 0, y: 0, w: 1, h: 1 })
  property size screen: Qt.size(1, 1)
  property url wallpaper
  property size decode
  property bool dimmed: false
  property real quiet: 1  // less, when it is about another one
  property real raised: 0 // it is about this one
  property real cover: 0  // a plain surface, for as long as there is nothing on it

  visible: r !== null && r.o > 0.004
  x: r ? r.x : 0
  y: r ? r.y : 0
  width: area.w
  height: area.h
  scale: r ? r.k : 1
  transformOrigin: Item.TopLeft
  opacity: r ? r.o * fade * quiet : 0
  property real fade: dimmed ? 0.22 : 1
  Behavior on fade { NumberAnimation { duration: Style.duration(90); easing.type: Easing.OutCubic } }

  RectangularShadow { anchors.fill: parent; blur: 60 + 40 * root.raised; offset.y: 12 + 16 * root.raised; color: Qt.rgba(0, 0, 0, 0.22 + 0.2 * root.raised) }
  Rectangle { anchors.fill: parent; anchors.margins: -3; color: Qt.alpha(Commons.Color.foreground, 0.26) }
  Rectangle {
    anchors.fill: parent
    color: Commons.Color.background
    clip: true
    Image {
      x: -root.area.x; y: -root.area.y
      width: root.screen.width; height: root.screen.height
      source: root.wallpaper
      retainWhileLoading: true
      sourceSize: root.decode
      fillMode: Image.PreserveAspectCrop
      asynchronous: true
      mipmap: true
    }
    Rectangle { anchors.fill: parent; visible: root.cover > 0; color: Qt.alpha(Commons.Color.background, 0.78 * root.cover) }
  }
}
