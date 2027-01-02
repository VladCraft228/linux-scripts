import QtQuick
import qs.Commons as Commons

Item {
  id: root

  property url source: ""
  property bool themeAdaptive: false
  property color tintColor: "white"
  property size sourceSize: Qt.size(96, 96)
  property int fillMode: Image.PreserveAspectFit
  readonly property color midTone: Commons.Util.mix(tintColor, Commons.Color.foreground, 0.48)
  readonly property color softTone: Commons.Util.mix(tintColor, Commons.Color.background, 0.22)

  Image {
    anchors.fill: parent
    source: root.source
    sourceSize: root.sourceSize
    fillMode: root.fillMode
    visible: !root.themeAdaptive
  }

  Item {
    id: mark
    anchors.fill: parent
    visible: root.themeAdaptive

    Rectangle {
      x: parent.width * 0.15
      y: parent.height * 0.27
      width: parent.width * 0.22
      height: parent.height * 0.39
      radius: width * 0.24
      color: root.tintColor
      border.width: Math.max(1, parent.width * 0.025)
      border.color: Commons.Util.alpha(Commons.Color.background, 0.52)

      Rectangle {
        x: parent.width * 0.2
        y: parent.height * 0.16
        width: parent.width * 0.6
        height: Math.max(1, parent.height * 0.08)
        radius: height / 2
        color: root.softTone
      }
    }

    Rectangle {
      x: parent.width * 0.63
      y: parent.height * 0.27
      width: parent.width * 0.22
      height: parent.height * 0.39
      radius: width * 0.24
      color: root.softTone
      border.width: Math.max(1, parent.width * 0.025)
      border.color: Commons.Util.alpha(Commons.Color.background, 0.52)

      Rectangle {
        x: parent.width * 0.2
        y: parent.height * 0.16
        width: parent.width * 0.6
        height: Math.max(1, parent.height * 0.08)
        radius: height / 2
        color: root.tintColor
      }
    }

    Rectangle {
      x: parent.width * 0.39
      y: parent.height * 0.15
      width: parent.width * 0.22
      height: parent.height * 0.51
      radius: width * 0.24
      color: root.midTone
      border.width: Math.max(1, parent.width * 0.025)
      border.color: Commons.Util.alpha(Commons.Color.background, 0.52)

      Rectangle {
        x: parent.width * 0.2
        y: parent.height * 0.13
        width: parent.width * 0.6
        height: Math.max(1, parent.height * 0.08)
        radius: height / 2
        color: Commons.Color.background
      }
    }

    Rectangle {
      x: parent.width * 0.08
      y: parent.height * 0.62
      width: parent.width * 0.84
      height: parent.height * 0.31
      radius: width * 0.12
      color: Commons.Util.mix(Commons.Color.background, root.tintColor, 0.22)
      border.width: Math.max(1, parent.width * 0.04)
      border.color: root.tintColor

      Row {
        anchors.centerIn: parent
        spacing: parent.width * 0.12

        Repeater {
          model: [root.tintColor, root.midTone, root.softTone]

          Rectangle {
            required property color modelData
            width: mark.width * 0.1
            height: width
            radius: width / 2
            color: modelData
          }
        }
      }
    }
  }
}
