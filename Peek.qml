import QtQuick
import qs.Commons
import qs.Commons as Commons
import "lib/Layout.js" as Layout

// What is in something saved: a workspace large, with every window by name below it, or
// the workspaces of a session side by side, as the overview would have them.
Column {
  id: root
  property var spaces: []
  property bool many: false
  property var strings
  property var iconFor
  property bool themed: false
  property url wallpaper
  property size decode
  property color ink
  property color faint
  readonly property var windows: spaces.reduce(function(l, s) { return l.concat(Layout.listed(s, root.themed)) }, [])
  readonly property int most: 8 // rows; the rest are counted
  readonly property int columns: spaces.length === 1 ? 1 : spaces.length === 2 || spaces.length === 4 ? 2 : 3
  spacing: Style.space(8)

  component Words: Text {
    textFormat: Text.PlainText
    color: root.faint
    elide: Text.ElideRight
    maximumLineCount: 1
    font { family: Style.font.family; pixelSize: Style.font.bodySmall }
  }

  Loader {
    active: !root.many && root.spaces.length > 0
    visible: active
    width: parent.width; height: Math.round(width / 1.6)
    sourceComponent: Mini { space: root.spaces[0]; tagged: true; iconFor: root.iconFor; themed: root.themed; wallpaper: root.wallpaper; decode: root.decode }
  }
  Column {
    visible: !root.many
    width: parent.width
    Repeater {
      model: root.many ? [] : root.windows.length > root.most ? root.windows.slice(0, root.most - 1) : root.windows
      Item {
        id: line
        required property var modelData
        width: parent.width; height: Style.space(22)
        Image {
          id: icon
          anchors.verticalCenter: parent.verticalCenter
          width: Style.space(15); height: width
          source: root.iconFor(line.modelData.cls, line.modelData.title)
          sourceSize: Qt.size(48, 48)
          asynchronous: true
          mipmap: true
        }
        Words {
          id: name
          anchors { left: icon.right; leftMargin: Style.space(8); verticalCenter: parent.verticalCenter }
          // The name first; where it is gets what is left.
          width: Math.min(implicitWidth, line.width - x)
          text: line.modelData.name
          color: root.ink
        }
        Words {
          anchors { left: name.right; leftMargin: Style.space(12); right: parent.right; verticalCenter: parent.verticalCenter }
          visible: width >= Style.space(40)
          horizontalAlignment: Text.AlignRight
          elide: Text.ElideMiddle
          text: line.modelData.more ? root.strings.t("saved.tabs").arg(Commons.I18n.formatNumber(line.modelData.more + 1)) : line.modelData.hint
        }
      }
    }
    Words {
      visible: root.windows.length > root.most
      height: Style.space(22)
      verticalAlignment: Text.AlignVCenter
      text: root.strings.t("saved.more").arg(Commons.I18n.formatNumber(root.windows.length - root.most + 1))
    }
  }

  Grid {
    id: grid
    visible: root.many
    columns: root.columns
    columnSpacing: Style.space(10); rowSpacing: Style.space(8)
    Repeater {
      model: root.many ? root.spaces : []
      Column {
        id: cell
        required property var modelData
        width: Math.floor((root.width - (root.columns - 1) * grid.columnSpacing) / root.columns)
        spacing: Style.space(4)
        Row {
          width: parent.width
          spacing: Style.space(5)
          Words { id: digit; text: Commons.I18n.formatNumber(cell.modelData.slot); font.bold: true }
          Words { width: parent.width - digit.width - parent.spacing; text: cell.modelData.name || ""; color: root.ink; font.bold: true }
        }
        Mini { width: parent.width; height: Math.round(width / 1.6); space: cell.modelData; tagged: root.columns === 1; iconFor: root.iconFor; themed: root.themed; wallpaper: root.wallpaper; decode: root.decode }
      }
    }
  }
  Words {
    visible: root.many
    width: parent.width
    wrapMode: Text.WordWrap
    maximumLineCount: 2
    text: (root.windows.length === 1 ? root.strings.t("saved.window") : root.strings.t("saved.windows").arg(Commons.I18n.formatNumber(root.windows.length)))
      + " · " + root.windows.map(function(w) { return w.name }).filter(function(n, i, l) { return l.indexOf(n) === i }).join(", ")
  }
}
