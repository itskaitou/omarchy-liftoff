import QtQuick
import QtQuick.Effects

// A piece of the wallpaper, blurred the way Hyprland does behind a glassy bar.
Item {
  id: root
  property url wallpaper
  property size screen: Qt.size(1, 1)
  property size decode
  property point at                  // where on the screen this lies
  property var blur: ({})
  property real dpr: 1
  property real radius: 0
  readonly property bool ready: picture.status === Image.Ready
  // Measured beside the real thing: each pass goes twice as far, in pixels of the screen, not of the scale.
  readonly property real reach: blur.enabled ? Math.min(64, 2.4 * blur.size * Math.pow(2, blur.passes) / dpr) : 0
  readonly property int pad: Math.ceil(reach)

  visible: ready
  Item {
    id: piece
    // With some of what is around it, which shines in at the edges.
    x: -root.pad; y: -root.pad
    width: root.width + 2 * root.pad; height: root.height + 2 * root.pad
    visible: false
    clip: true
    Image {
      id: picture
      x: -root.at.x + root.pad; y: -root.at.y + root.pad
      width: root.screen.width; height: root.screen.height
      source: root.wallpaper
      sourceSize: root.decode
      fillMode: Image.PreserveAspectCrop
      retainWhileLoading: true
      asynchronous: true
      mipmap: true
    }
  }
  MultiEffect {
    id: blurred
    anchors.fill: piece
    visible: false
    layer.enabled: true
    source: piece
    autoPaddingEnabled: false
    blurEnabled: root.reach > 0
    blurMax: Math.max(2, Math.round(root.reach))
    blur: 1
  }
  ShaderEffect {
    anchors.fill: parent
    property variant source: blurred
    property size size: Qt.size(width, height)
    property real pad: root.pad
    property real radius: root.radius
    property real passes: root.blur.enabled ? Math.max(1, root.blur.passes) : 1
    property real vibrancy: root.blur.enabled ? root.blur.vibrancy : 0
    property real darkness: root.blur.enabled ? root.blur.vibrancy_darkness : 0
    property real brightness: root.blur.enabled ? root.blur.brightness : 1
    property real noise: root.blur.enabled ? root.blur.noise : 0
    fragmentShader: Qt.resolvedUrl("shaders/glass.frag.qsb")
  }
}
