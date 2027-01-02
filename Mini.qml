import QtQuick
import QtQuick.Effects
import Quickshell.Widgets
import qs.Commons
import qs.Commons as Commons
import "lib/Layout.js" as Layout

// A saved workspace, small: the wallpaper, and its windows where they were. There are no
// pictures of those, so each has its icon, and its name where that fits.
Item {
  id: root
  property var space: ({})
  property bool tagged: false
  property var iconFor
  property bool themed: false
  property url wallpaper
  property size decode
  readonly property var named: {
    var l = Layout.listed(space, root.themed), o = [], i = 0
    // one for every tile, past those behind it
    while (i < l.length) { o.push(l[i].name); i += 1 + l[i].more }
    return o
  }

  RectangularShadow { anchors.fill: parent; radius: Style.cornerRadius; blur: 14; offset.y: 3; color: Qt.rgba(0, 0, 0, 0.22) }
  Rectangle {
    anchors.fill: parent
    radius: Style.cornerRadius
    color: Qt.alpha(Commons.Color.foreground, 0.26)
  }
  ClippingRectangle {
    id: plate
    anchors { fill: parent; margins: 1 }
    radius: Math.max(0, Style.cornerRadius - 1)
    color: Commons.Color.background
    Image {
      anchors.fill: parent
      source: root.wallpaper
      sourceSize: root.decode
      retainWhileLoading: true
      fillMode: Image.PreserveAspectCrop
      asynchronous: true
      mipmap: true
    }
    Repeater {
      model: Layout.tiles(root.space, Math.floor(plate.width), Math.floor(plate.height), root.tagged ? 5 : 3)
      Item {
        id: tile
        required property var modelData
        required property int index
        readonly property bool says: root.tagged && width >= Style.space(64) && height >= Style.space(56)
        x: modelData.x; y: modelData.y; width: modelData.w; height: modelData.h
        RectangularShadow {
          anchors.fill: parent
          radius: Style.cornerRadius
          blur: tile.modelData.floating ? 14 : 5
          offset.y: tile.modelData.floating ? 4 : 0
          color: Qt.rgba(0, 0, 0, tile.modelData.floating ? 0.4 : 0.21)
        }
        Rectangle {
          anchors.fill: parent
          radius: Math.min(Style.cornerRadius, width / 4, height / 4)
          color: Commons.Color.background
          border { width: 1; color: Qt.alpha(Commons.Color.foreground, 0.3) }
        }
        Image {
          readonly property real room: Math.min(tile.width, tile.height - (tile.says ? Style.space(28) : 0))
          anchors { centerIn: parent; verticalCenterOffset: tile.says ? -Style.space(13) : 0 }
          width: Math.round(Math.max(8, Math.min(room * 0.5, Style.space(root.tagged ? 40 : 18)))); height: width
          source: root.iconFor(tile.modelData.leaf.class, tile.modelData.leaf.title)
          sourceSize: Qt.size(96, 96)
          asynchronous: true
          mipmap: true
        }
        Tag {
          visible: tile.says
          anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: Style.space(5) }
          name: root.named[tile.index] || ""
          icon: tile.width >= Style.space(120) ? root.iconFor(tile.modelData.leaf.class, tile.modelData.leaf.title) : ""
          room: Math.round(tile.width - Style.space(10))
        }
      }
    }
  }
}
