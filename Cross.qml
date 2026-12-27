import QtQuick

// ×, drawn, so it is the same in every font.
Item {
  id: root
  property color ink: "white"
  width: 11; height: 11
  Repeater {
    model: [45, -45]
    Rectangle {
      required property int modelData
      anchors.centerIn: parent
      width: 11; height: 1.6; rotation: modelData; antialiasing: true
      color: root.ink
    }
  }
}
