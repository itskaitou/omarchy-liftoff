import QtQuick
import QtQuick.Shapes

// A bookmark: an outline, or full for a workspace that has been saved, or a tick
// for the moment after. Many: one behind another, for a session.
Shape {
  id: root
  property color ink: "white"
  property bool full: false
  property bool ticked: false
  property bool many: false
  width: 12; height: 14
  preferredRendererType: Shape.CurveRenderer
  ShapePath {
    strokeColor: root.ticked ? "transparent" : root.ink
    fillColor: root.full && !root.ticked ? root.ink : "transparent"
    strokeWidth: 1.6
    joinStyle: ShapePath.RoundJoin
    PathSvg { path: "M 2 1.5 H 10 V 12.5 L 6 9.2 L 2 12.5 Z" }
  }
  ShapePath {
    strokeColor: root.many ? root.ink : "transparent"
    fillColor: "transparent"
    strokeWidth: 1.6
    joinStyle: ShapePath.RoundJoin
    capStyle: ShapePath.RoundCap
    PathSvg { path: "M 5.5 -1.8 H 13.2 V 8.2" }
  }
  ShapePath {
    strokeColor: root.ticked ? root.ink : "transparent"
    fillColor: "transparent"
    strokeWidth: 2
    joinStyle: ShapePath.RoundJoin
    capStyle: ShapePath.RoundCap
    PathSvg { path: "M 1.5 7.5 L 4.8 10.8 L 10.5 3.6" }
  }
}
