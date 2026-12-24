import QtQuick
import qs.Commons
import qs.Commons as Commons

// A window's name, always at reading size.
Rectangle {
  id: root
  property string name: ""
  property string number: ""
  property url icon
  property bool selected: false
  property real room: 200

  implicitWidth: Math.min(room, row.implicitWidth + 20)
  implicitHeight: Style.space(26)
  width: implicitWidth
  height: implicitHeight
  color: Commons.Color.background
  border.width: 1
  border.color: selected ? Commons.Color.accent : Qt.alpha(Commons.Color.foreground, 0.4)
  radius: Style.cornerRadius

  Row {
    id: row
    anchors.verticalCenter: parent.verticalCenter
    x: 10
    spacing: 7
    Text {
      visible: root.number !== ""
      textFormat: Text.PlainText
      text: root.number
      color: Qt.alpha(Commons.Color.foreground, 0.65)
      font { family: Style.font.family; pixelSize: Style.font.body; bold: true }
    }
    Image {
      id: pic
      visible: String(root.icon) !== ""
      source: root.icon
      width: visible ? Style.space(15) : 0
      height: Style.space(15)
      sourceSize: Qt.size(48, 48)
      anchors.verticalCenter: parent.verticalCenter
      asynchronous: true
      mipmap: true
    }
    Text {
      textFormat: Text.PlainText
      text: root.name
      color: root.selected ? Commons.Color.accent : Commons.Color.foreground
      elide: Text.ElideRight
      maximumLineCount: 1
      width: Math.min(implicitWidth, Math.max(0, root.room - 20 - (pic.visible ? pic.width + 7 : 0) - (root.number !== "" ? Style.space(16) : 0)))
      font { family: Style.font.family; pixelSize: Style.font.body }
    }
  }
}
