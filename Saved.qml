import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// What can be opened again: the last session, sessions, and workspaces one by one.
BorderSurface {
  id: root
  property var strings
  property bool open: false
  property real most: 600      // how tall it may get
  property var last: null
  property var sessions: []
  property var workspaces: []
  property var names: ({})     // what the workspaces there are now are called
  property bool empty: false   // there is nothing to save
  property var iconFor: function(cls) { return "" }
  property bool themed: false
  property url wallpaper
  property size decode
  signal summoned(var session, bool replace)
  signal picked(var workspace, int ws)
  signal keep(string name)
  signal forget(string kind, string slug)
  signal finished()            // with typing

  property bool naming: false
  property string saving: ""   // on its way to its file
  property string sure: ""     // the row that wants to know, and what about: "session work delete"
  onOpenChanged: { naming = false; sure = ""; fold(); if (!open) finished() }
  function kept(name, fine) { if (saving === name) saving = "" }
  function start() { sure = ""; naming = true }
  function save(name) {
    var n = name.trim()
    if (!n) return
    saving = n
    naming = false
    finished()
    keep(n)
  }
  function number(n) { return Commons.I18n.formatNumber(n) }
  function spaces(n) { return n === 1 ? strings.t("session.space") : strings.t("session.spaces").arg(number(n)) }
  function windows(n) { return n === 1 ? strings.t("saved.window") : strings.t("saved.windows").arg(number(n)) }
  function age(s) {
    return s === null || s === undefined ? "" : s < 90 ? strings.t("session.now") : s < 5400 ? strings.t("session.minutes").arg(number(Math.round(s / 60)))
      : s < 129600 ? strings.t("session.hours").arg(number(Math.round(s / 3600))) : strings.t("session.days").arg(number(Math.round(s / 86400)))
  }
  function where(name) { for (var n in names) if (names[n].toLowerCase() === name.toLowerCase()) return Number(n); return 0 }

  // Pointed at for a moment, a row unfolds and shows what is in it; from then on the next
  // one does at once. The card stands on its lower edge and grows upwards, so a row would
  // slip away under the pointer. Its top never comes further down than it was, then: the
  // card is lifted by what is missing. And only a pointer that moves chooses another row.
  property string peek: ""     // the key of the row that is unfolded
  property Item peeked: null
  property real hold: 0        // how high above the lower edge its top was
  property real sag: 0
  readonly property real crest: peeked ? peeked.crest : 0
  readonly property real view: Math.min(most - 2 * padding, column.implicitHeight)
  readonly property real lift: sag + (peeked ? Math.max(0, Math.min(most - 2 * padding - view, hold - view + crest - shelf.contentY)) : 0)
  property point spot: Qt.point(-1, -1)
  property Item next: null
  function unfold(row) {
    soon.stop()
    hold = lift + view - row.crest + shelf.contentY
    sinking.stop(); sag = 0
    peeked = row
    peek = row.key
    settle()
  }
  function fold() {
    soon.stop()
    next = null
    if (peek === "") return
    var l = lift
    peek = ""; peeked = null; hold = 0
    sag = l
    if (l > 0) sinking.restart()
    settle()
  }
  function ask(row, what) { unfold(row); sure = row.key + what }
  function settle() {
    var y = shelf.contentY
    if (peeked) y = Math.min(crest, Math.max(crest - view + hold, crest + peeked.height - view))
    shelf.contentY = Math.max(0, Math.min(column.implicitHeight - view, y))
  }
  onCrestChanged: settle()
  onViewChanged: settle()
  function under(p) {
    if (!shelf.contains(shelf.mapFromItem(null, p))) return null
    var rows = [before]
    for (var i = 0; i < sessionRows.count; i++) rows.push(sessionRows.itemAt(i))
    for (i = 0; i < workspaceRows.count; i++) rows.push(workspaceRows.itemAt(i))
    return rows.find(function(r) { return r && r.visible && r.contains(r.mapFromItem(null, p)) }) || null
  }
  function look(p) {
    if (!open || sure !== "" || naming || (p.x === spot.x && p.y === spot.y)) return
    spot = Qt.point(p.x, p.y)
    var row = under(p), was = next
    next = row
    if (!row || row === peeked) { soon.stop(); return }
    // On its buttons: that is what you came for, and they stay where they are.
    var busy = row.busy(row.mapFromItem(null, p))
    if (peek !== "" && !busy) unfold(row)
    else if (row !== was || !soon.running || soon.busy !== busy) { soon.busy = busy; soon.restart() }
  }
  HoverHandler { onPointChanged: root.look(point.scenePosition); onHoveredChanged: if (!hovered) root.fold() }
  Timer { id: soon; property bool busy: false; interval: busy ? 700 : 140; onTriggered: if (root.next && root.sure === "" && !root.naming) root.unfold(root.next) }
  NumberAnimation { id: sinking; target: root; property: "sag"; to: 0; duration: Style.duration(160); easing.type: Easing.OutCubic }

  width: Style.space(380)
  height: Math.round(view) + 2 * padding
  padding: Style.spacing.panelPadding
  color: Commons.Color.menu.background
  radius: Style.cornerRadius
  borderSpec: Border.surfaceSpec("menu", "border", Commons.Color.menu.border, Math.max(1, Style.space(2)))
  readonly property color ink: Commons.Color.menu.text
  readonly property color faint: Qt.alpha(Commons.Color.menu.text, 0.7)

  // Clicks on the card are not clicks on the overview behind it.
  MouseArea { anchors.fill: parent; hoverEnabled: true; onClicked: root.sure = ""; onWheel: function(w) { w.accepted = true } }

  component Words: Text {
    textFormat: Text.PlainText
    color: root.ink
    elide: Text.ElideRight
    maximumLineCount: 1
    font { family: Style.font.family; pixelSize: Style.font.body }
  }
  component Header: Words { color: root.faint; font.pixelSize: Style.font.bodySmall }
  component Empty: Words { width: parent.width; color: root.faint; wrapMode: Text.WordWrap; maximumLineCount: 3; font.pixelSize: Style.font.bodySmall }

  // A row that unfolds: what it says, and below that its workspaces as they were saved.
  component Fold: Rectangle {
    id: fold
    property string key
    property var spaces: []
    property bool many: false
    property real head: Style.space(34)
    property real gap: Style.space(2)
    property real above: 0       // where what it is in is, in the card
    property real buttons: 0     // how much of it they take at the right
    readonly property real crest: y + above
    readonly property bool shown: root.peek === key && root.sure === "" && !root.naming && spaces.length > 0
    property real grown: shown && inside.item ? inside.item.implicitHeight + gap + Style.space(10) : 0
    Behavior on grown { NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }
    function busy(p) { return p.y < head && p.x > width - buttons }
    Component.onCompleted: if (key === root.peek) root.peeked = fold
    // Its fill reaches out, so that the names line up with what is above them.
    x: -Style.space(10)
    width: parent.width + 2 * Style.space(10); height: head + Math.round(grown)
    radius: Style.cornerRadius
    color: "transparent"
    clip: grown > 0
    Loader {
      id: inside
      active: fold.shown || fold.grown > 0
      x: Style.space(10); y: fold.head + fold.gap
      width: fold.width - 2 * x
      opacity: item ? Math.min(1, fold.grown / Math.max(1, item.implicitHeight)) : 0
      sourceComponent: Peek { spaces: fold.spaces; many: fold.many; strings: root.strings; iconFor: root.iconFor; themed: root.themed; wallpaper: root.wallpaper; decode: root.decode; ink: root.ink; faint: root.faint }
    }
  }

  // A name, and what it is at the right. Pointed at, what else can be done with it is there
  // instead; of what cannot be undone it asks first.
  component Entry: Fold {
    id: entry
    property string kind
    property string slug
    property string title
    property string detail
    property bool lit: false   // it is open now
    property bool replaces: false
    signal chosen(bool replace)
    key: kind + " " + slug + " "
    buttons: Style.space(replaces ? 96 : 32)
    readonly property bool asks: root.sure.indexOf(key) === 0
    readonly property bool replacing: root.sure === key + "replace"
    readonly property bool hot: over.hovered || asks
    color: hot ? Style.hoverFillFor(root.ink, Commons.Color.accent) : "transparent"
    HoverHandler { id: over; onHoveredChanged: if (!hovered && entry.asks) root.sure = "" }
    MouseArea { anchors.fill: parent; cursorShape: entry.asks ? Qt.ArrowCursor : Qt.PointingHandCursor; onClicked: if (entry.asks) root.sure = ""; else entry.chosen(false) }
    Rectangle {
      id: dot
      visible: entry.lit && !entry.asks
      x: Style.space(10); y: (entry.head - height) / 2
      width: Style.space(6); height: width; radius: width / 2
      color: Commons.Color.accent
    }
    Words {
      x: dot.visible ? dot.x + dot.width + Style.space(8) : Style.space(10)
      width: (entry.hot ? acts.x : detail.x) - x - Style.space(10)
      y: (entry.head - height) / 2
      text: entry.replacing ? root.strings.t("session.replace.ask") : entry.asks ? root.strings.t("saved.delete.ask").arg(entry.title) : entry.title
    }
    Words {
      id: detail
      visible: !entry.hot
      anchors { right: parent.right; rightMargin: Style.space(10) }
      y: (entry.head - height) / 2
      text: entry.detail
      color: root.faint
      font.pixelSize: Style.font.bodySmall
    }
    Row {
      id: acts
      visible: entry.hot
      anchors { right: parent.right; rightMargin: Style.space(4) }
      y: (entry.head - height) / 2
      Act { visible: entry.asks; text: root.strings.t(entry.replacing ? "session.replace" : "saved.delete"); strong: true
        onClicked: { var r = entry.replacing; root.sure = ""; if (r) entry.chosen(true); else root.forget(entry.kind, entry.slug) } }
      Act { visible: !entry.asks && entry.replaces; text: root.strings.t("session.replace"); onClicked: root.ask(entry, "replace") }
      Act { visible: !entry.asks; onClicked: root.ask(entry, "delete") }
    }
  }
  // A word to click, or × without one.
  component Act: Item {
    id: act
    property string text: ""
    property bool strong: false
    signal clicked()
    readonly property color tint: strong || press.containsMouse ? Commons.Color.accent : root.faint
    width: text ? word.implicitWidth + Style.space(16) : Style.space(26); height: Style.space(26)
    Words { id: word; anchors.centerIn: parent; text: act.text; color: act.tint; font { pixelSize: Style.font.bodySmall; bold: act.strong } }
    Cross { visible: act.text === ""; anchors.centerIn: parent; ink: act.tint }
    MouseArea { id: press; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: act.clicked() }
  }

  Flickable {
    id: shelf
    x: root.padding - Style.space(10); y: root.padding
    width: root.width - 2 * x; height: root.height - 2 * root.padding
    contentHeight: column.implicitHeight
    clip: contentHeight > height
    interactive: contentHeight > height
    boundsBehavior: Flickable.StopAtBounds
    Column {
      id: column
      x: Style.space(10)
      width: parent.width - 2 * x
      spacing: Style.spacing.panelGap
      Words { width: parent.width; text: root.strings.t("saved"); font { pixelSize: Style.font.title; bold: true } }

      Column {
        id: lastPart
        visible: root.last !== null
        width: parent.width
        spacing: Style.spacing.md
        Header { text: root.strings.t("session.last") }
        Fold {
          id: before
          key: "last"
          spaces: root.last && root.last.spaces || []
          many: true
          head: back.height; gap: Style.space(8)
          above: lastPart.y
          buttons: back.width + Style.space(10)
          Words {
            anchors { left: parent.left; leftMargin: Style.space(10); right: back.left; rightMargin: Style.space(10) }
            y: (before.head - height) / 2
            text: root.last ? root.spaces(root.last.workspaces) + (root.age(root.last.age) ? " · " + root.age(root.last.age) : "") : ""
          }
          Button {
            id: back
            anchors { right: parent.right; rightMargin: Style.space(10) }
            bordered: true
            focusable: false
            text: root.strings.t("session.restore")
            onClicked: root.summoned({ kind: "last", name: root.strings.t("session.last") }, false)
          }
        }
      }

      Column {
        id: sessionPart
        width: parent.width
        spacing: Style.spacing.md
        Item {
          width: parent.width; height: all.height
          Header { anchors.verticalCenter: parent.verticalCenter; text: root.strings.t("sessions") }
          Button {
            id: all
            anchors.right: parent.right
            bordered: true
            focusable: false
            opacity: root.empty || root.naming ? 0.45 : 1
            text: root.strings.t("saved.all")
            onClicked: if (!root.empty && !root.saving) root.start()
          }
        }
        Loader {
          active: root.naming
          visible: active
          width: parent.width
          sourceComponent: TextField {
            placeholderText: root.strings.t("session.name")
            placeholderTextColor: root.faint
            maximumLength: 40
            Component.onCompleted: forceActiveFocus()
            Keys.onPressed: function(event) {
              if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) { event.accepted = true; root.save(text) }
              else if (event.key === Qt.Key_Escape) { event.accepted = true; root.naming = false; root.finished() }
            }
          }
        }
        Column {
          id: sessionList
          width: parent.width
          Repeater {
            id: sessionRows
            model: root.sessions
            Entry {
              required property var modelData
              kind: "session"; slug: modelData.slug; title: modelData.name; replaces: true
              spaces: modelData.spaces || []; many: true; above: sessionPart.y + sessionList.y
              detail: root.spaces(modelData.workspaces)
              onChosen: function(replace) { root.summoned(modelData, replace) }
            }
          }
        }
        Empty { visible: !root.sessions.length && !root.naming; text: root.strings.t("session.none") }
      }

      Column {
        id: workspacePart
        width: parent.width
        spacing: Style.spacing.md
        Header { text: root.strings.t("saved.workspaces") }
        Column {
          id: workspaceList
          width: parent.width
          Repeater {
            id: workspaceRows
            model: root.workspaces
            Entry {
              required property var modelData
              kind: "workspace"; slug: modelData.slug; title: modelData.name
              spaces: modelData.layout || (modelData.floating || []).length ? [modelData] : []; above: workspacePart.y + workspaceList.y
              lit: root.where(modelData.name) > 0
              detail: root.windows(modelData.windows)
              onChosen: root.picked(modelData, root.where(modelData.name))
            }
          }
        }
        Empty { visible: !root.workspaces.length; text: root.strings.t("saved.none") }
      }
    }
  }
}
