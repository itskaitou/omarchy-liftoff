import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BorderSurface {
  id: root
  property var prefs
  property var strings
  signal picked(string key, string value)

  width: Style.space(380)
  height: column.implicitHeight + 2 * padding
  padding: Style.spacing.panelPadding
  color: Commons.Color.menu.background
  radius: Style.cornerRadius
  borderSpec: Border.surfaceSpec("menu", "border", Commons.Color.menu.border, Math.max(1, Style.space(2)))

  // Clicks on the card are not clicks on the overview behind it.
  MouseArea { anchors.fill: parent; hoverEnabled: true; onWheel: function(w) { w.accepted = true } }

  Column {
    id: column
    x: root.padding; y: root.padding
    width: root.width - 2 * root.padding
    spacing: Style.spacing.panelGap
    Text {
      textFormat: Text.PlainText
      text: root.strings.t("name")
      color: Commons.Color.menu.text
      font { family: Style.font.family; pixelSize: Style.font.title; bold: true }
    }
    Repeater {
      model: [
        { key: "view", values: ["grid", "strip", "spread"] },
        { key: "swipe", values: ["follow", "snap"] },
        { key: "travel", values: ["short", "medium", "long"] },
        { key: "names", values: ["show", "hide"] },
        { key: "onLogin", values: ["ask", "auto", "off"] }
      ]
      Column {
        id: group
        required property var modelData
        spacing: Style.spacing.md
        Text {
          textFormat: Text.PlainText
          text: root.strings.t("pref." + group.modelData.key)
          color: Qt.alpha(Commons.Color.menu.text, 0.7)
          font { family: Style.font.family; pixelSize: Style.font.bodySmall }
        }
        ButtonGroup {
          focusable: false
          options: group.modelData.values.map(function(v) { return { value: v, label: root.strings.t("pref." + group.modelData.key + "." + v) } })
          value: root.prefs[group.modelData.key]
          onChanged: function(v) { root.picked(group.modelData.key, v) }
        }
      }
    }
  }
}
