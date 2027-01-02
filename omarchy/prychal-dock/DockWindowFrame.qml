import QtQuick
import QtQuick.Controls.Basic
import qs.Commons as Commons

Item {
  id: frame

  required property Window host
  readonly property int headerHeight: 31

  signal minimizeRequested()
  signal maximizeRequested()

  Rectangle {
    id: titleBar
    anchors { top: parent.top; left: parent.left; right: parent.right }
    height: frame.headerHeight
    color: Qt.tint(Commons.Color.background, Commons.Util.alpha(Commons.Color.menu.text, 0.08))

    ThemeAppIcon {
      id: windowIcon
      anchors { left: parent.left; leftMargin: 9; verticalCenter: parent.verticalCenter }
      width: 16
      height: 16
      source: "prychal-dock.svg"
      themeAdaptive: true
      tintColor: Commons.Color.menu.text
    }

    Text {
      anchors {
        left: windowIcon.right
        leftMargin: 7
        right: tools.left
        rightMargin: 8
        verticalCenter: parent.verticalCenter
      }
      text: frame.host.title
      textFormat: Text.PlainText
      elide: Text.ElideRight
      color: Commons.Color.menu.text
      font.family: Commons.Style.font.menuFamily || Commons.Style.font.family
      font.pixelSize: Commons.Style.font.body || 12
    }

    Item {
      anchors { left: parent.left; top: parent.top; bottom: parent.bottom; right: tools.left }
      DragHandler {
        target: null
        onActiveChanged: if (active) frame.host.startSystemMove()
      }
      TapHandler { onDoubleTapped: frame.maximizeRequested() }
    }

    Row {
      id: tools
      anchors { top: parent.top; bottom: parent.bottom; right: parent.right; rightMargin: 4 }
      Repeater {
        model: [
          { glyph: "−", name: "Minimize", trigger: () => frame.minimizeRequested() },
          { glyph: "□", name: "Maximize or restore", trigger: () => frame.maximizeRequested() },
          { glyph: "×", name: "Close", trigger: () => frame.host.close() }
        ]

        Button {
          id: action
          required property var modelData
          width: 32
          height: parent.height
          focusPolicy: Qt.TabFocus
          text: modelData.glyph
          Accessible.name: modelData.name
          HoverHandler { cursorShape: Qt.PointingHandCursor }
          onClicked: modelData.trigger()
          background: Rectangle {
            color: action.hovered || action.down ? Commons.Color.menu.selectedBackground : "transparent"
          }
          contentItem: Text {
            text: action.text
            color: Commons.Color.menu.text
            font.pixelSize: 16
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
          }
        }
      }
    }
  }

  Repeater {
    model: [
      Qt.LeftEdge, Qt.RightEdge, Qt.TopEdge, Qt.BottomEdge,
      Qt.TopEdge | Qt.LeftEdge, Qt.TopEdge | Qt.RightEdge,
      Qt.BottomEdge | Qt.LeftEdge, Qt.BottomEdge | Qt.RightEdge
    ]

    MouseArea {
      required property int modelData
      readonly property bool leftEdge: (modelData & Qt.LeftEdge) !== 0
      readonly property bool rightEdge: (modelData & Qt.RightEdge) !== 0
      readonly property bool topEdge: (modelData & Qt.TopEdge) !== 0
      readonly property bool bottomEdge: (modelData & Qt.BottomEdge) !== 0
      readonly property bool across: leftEdge || rightEdge
      readonly property bool down: topEdge || bottomEdge
      readonly property int band: 5
      enabled: frame.host.visibility !== Window.Maximized
      hoverEnabled: enabled
      x: leftEdge ? 0 : rightEdge ? frame.width - band : band
      y: topEdge ? 0 : bottomEdge ? frame.height - band : band
      width: across ? band : Math.max(0, frame.width - 2 * band)
      height: down ? band : Math.max(0, frame.height - 2 * band)
      cursorShape: across && down ? (leftEdge === topEdge ? Qt.SizeFDiagCursor : Qt.SizeBDiagCursor)
        : across ? Qt.SizeHorCursor : Qt.SizeVerCursor
      onPressed: frame.host.startSystemResize(modelData)
    }
  }
}
