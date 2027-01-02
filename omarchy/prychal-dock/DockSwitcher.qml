import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons as Commons
import "DockModel.js" as Model

PanelWindow {
  id: switcher

  required property var dock
  property var entries: []
  property int selected: -1
  property int targetMonitor: -1
  readonly property bool gridMode: dock.preferences.switcherLayout === "grid"
  readonly property int gridColumns: Math.max(1, Math.floor((implicitWidth - 16) / 228))
  readonly property int gridRows: Math.min(3, Math.max(1, Math.ceil(entries.length / gridColumns)))

  visible: entries.length > 0
  implicitWidth: gridMode
    ? Math.max(160, Math.floor((screen ? screen.width : 960) * 0.9))
    : Math.max(160, Math.min(screen ? screen.width - 32 : 960, 960, entries.length * 228 + 16))
  implicitHeight: gridMode
    ? Math.max(160, Math.min(screen ? screen.height * 0.9 : 600, gridRows * 160 + 16))
    : 176
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.namespace: "prychal-switcher"
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

  function step(direction, vertical = false) {
    if (!entries.length) {
      const monitor = Hyprland.focusedMonitor;
      const focused = Hyprland.activeToplevel?.wayland;
      const candidates = Model.switcherEntries(dock.apps, dock.recentWindows, focused);
      if (!candidates.length)
        return;
      const output = Quickshell.screens.find(output => monitor && output.name === monitor.name)
        || Quickshell.screens[0];
      if (!output)
        return;
      screen = output;
      targetMonitor = monitor ? monitor.id : -1;
      selected = candidates[0].window === focused ? 0 : -1;
      entries = candidates;
      keyTarget.forceActiveFocus();
    }
    selected = Model.switcherStep(selected, entries.length, direction, gridColumns, gridMode && vertical);
  }

  function cancel() {
    entries = [];
    selected = -1;
  }

  function closeWindow(index) {
    const entry = entries[index];
    if (!entry?.window)
      return;
    if (index === selected)
      selected = Model.switcherCloseSelection(index, entries.length);
    entry.window.close();
  }

  Connections {
    target: switcher.dock
    function onAppsChanged() {
      if (!switcher.entries.length)
        return;
      const openWindows = new Set();
      for (const app of switcher.dock.apps) {
        for (const window of app.windows)
          openWindows.add(window);
      }
      const next = Model.reconcileSwitcherEntries(switcher.entries, switcher.selected, openWindows);
      if (next.entries.length === switcher.entries.length)
        return;
      switcher.entries = next.entries;
      switcher.selected = next.selected;
    }
  }

  function commit() {
    const entry = entries[selected];
    const monitor = targetMonitor;
    cancel();
    if (entry?.window && dock.apps.some(app => app.windows.includes(entry.window)))
      dock.activate(entry.window, monitor, false);
  }


  Rectangle {
    id: keyTarget
    anchors.fill: parent
    focus: true
    radius: 14
    color: Commons.Color.background
    border.color: Commons.Util.alpha(Commons.Color.foreground, 0.3)

    Keys.onPressed: event => {
      if (event.key === Qt.Key_Delete
          && !(event.modifiers & (Qt.ControlModifier | Qt.MetaModifier))) {
        event.accepted = true;
        if (!event.isAutoRepeat)
          switcher.closeWindow(switcher.selected);
      }
    }
    Keys.onEscapePressed: switcher.cancel()
    Keys.onLeftPressed: switcher.step(-1)
    Keys.onRightPressed: switcher.step(1)
    Keys.onUpPressed: if (switcher.gridMode) switcher.step(-1, true)
    Keys.onDownPressed: if (switcher.gridMode) switcher.step(1, true)
    Keys.onReleased: event => {
      if (event.key === Qt.Key_Alt || event.key === Qt.Key_AltGr) {
        event.accepted = true
        switcher.commit()
      }
    }

    Component {
      id: cardDelegate

      Rectangle {
        id: card
        required property var modelData
        required property int index
        readonly property var targetWindow: modelData.window
        readonly property bool selected: index === switcher.selected
        readonly property bool inViewport: switcher.gridMode
          ? card.y < gridTiles.contentY + gridTiles.height
            && card.y + card.height > gridTiles.contentY
          : card.x < tiles.contentX + tiles.width
            && card.x + card.width > tiles.contentX
        width: switcher.gridMode ? Math.max(140, gridTiles.cellWidth - 8) : Math.min(220, tiles.width)
        height: switcher.gridMode ? gridTiles.cellHeight - 8 : tiles.height - 6
        clip: true
        radius: 8
        color: Commons.Util.alpha(Commons.Color.foreground, 0.08)

        Loader {
          id: capture
          anchors.fill: parent
          anchors.margins: 3
          clip: true
          active: switcher.visible && switcher.dock.preferences.previews
            && !!card.targetWindow && !card.targetWindow.minimized
            && !switcher.dock.isParked(card.targetWindow) && card.inViewport

          sourceComponent: ScreencopyView {
            anchors.centerIn: parent
            captureSource: card.targetWindow
            live: false
            paintCursor: false
            visible: hasContent
            readonly property real ratio: sourceSize.width > 0 && sourceSize.height > 0
              ? sourceSize.width / sourceSize.height
              : parent.width / Math.max(1, parent.height)
            width: Math.max(parent.width, parent.height * ratio)
            height: Math.max(parent.height, parent.width / Math.max(0.01, ratio))
          }
        }

        Image {
          anchors.fill: parent
          anchors.margins: 3
          visible: status === Image.Ready
          source: switcher.dock.preferences.previews && card.targetWindow
            && (!capture.item || !capture.item.hasContent)
            ? switcher.dock.previewFrame(card.targetWindow) : ""
          fillMode: Image.PreserveAspectCrop
          smooth: true
        }

        Rectangle {
          anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 3 }
          z: 1
          height: 30
          radius: 4
          color: Commons.Util.alpha(Commons.Color.background, 0.76)

          ThemeAppIcon {
            id: icon
            anchors { left: parent.left; leftMargin: 6; verticalCenter: parent.verticalCenter }
            width: Model.appIconDisplaySize(20)
            height: width
            source: switcher.dock.iconFor(card.modelData.app)
            themeAdaptive: card.modelData.app.settings === true
            tintColor: Commons.Color.menu.selectedText
            fillMode: Image.PreserveAspectFit
          }

          Text {
            anchors {
              left: icon.right
              right: parent.right
              verticalCenter: parent.verticalCenter
              leftMargin: 6
              rightMargin: 6
            }
            text: card.targetWindow?.title || Model.appLabel(card.modelData.app)
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: Commons.Color.foreground
            font.family: Commons.Style.font.family
            font.pixelSize: Commons.Style.font.body
          }
        }

        Rectangle {
          anchors.fill: parent
          radius: card.radius
          color: "transparent"
          border.width: card.selected ? 2 : 1
          border.color: card.selected ? Commons.Color.accent
            : Commons.Util.alpha(Commons.Color.foreground, 0.2)
        }

        ToolButton {
          id: closeButton
          z: 2
          hoverEnabled: true
          HoverHandler { cursorShape: Qt.PointingHandCursor }
          anchors { top: parent.top; right: parent.right; margins: 6 }
          width: 28
          height: 28
          focusPolicy: Qt.NoFocus
          text: "×"
          Accessible.name: "Close window"
          font.pixelSize: 20
          contentItem: Text {
            text: closeButton.text
            color: closeButton.hovered ? Qt.hsla(0, 0, 1, 1) : Commons.Color.foreground
            font: closeButton.font
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
          }
          background: Rectangle {
            radius: 5
            color: closeButton.hovered
              ? Qt.hsla(0, 0.8, 0.6, 0.9) : Commons.Util.alpha(Commons.Color.background, 0.68)
            border.color: closeButton.hovered
              ? Qt.hsla(0, 0.8, 0.6, 1) : Commons.Util.alpha(Commons.Color.foreground, 0.28)
          }
          onClicked: switcher.closeWindow(card.index)
        }

        TapHandler {
          onTapped: {
            switcher.selected = card.index;
            switcher.commit();
          }
        }
      }
    }

    ListView {
      id: tiles
      visible: !switcher.gridMode
      anchors.fill: parent
      anchors.margins: 8
      anchors.bottomMargin: 16
      orientation: ListView.Horizontal
      spacing: 8
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      keyNavigationEnabled: false
      model: ScriptModel {
        objectProp: "key"
        values: switcher.gridMode ? [] : switcher.entries
      }
      currentIndex: switcher.selected
      onCurrentIndexChanged: {
        if (currentIndex >= 0)
          positionViewAtIndex(currentIndex, ListView.Contain)
      }
      ScrollBar.horizontal: ScrollBar { policy: ScrollBar.AsNeeded }

      WheelHandler {
        target: null
        onWheel: event => {
          const delta = event.pixelDelta.x || event.pixelDelta.y
            || (event.angleDelta.x || event.angleDelta.y) / 2
          const end = tiles.originX + Math.max(0, tiles.contentWidth - tiles.width)
          tiles.contentX = Math.max(tiles.originX, Math.min(end, tiles.contentX - delta))
          event.accepted = true
        }
      }

      delegate: cardDelegate
    }

    GridView {
      id: gridTiles
      visible: switcher.gridMode
      anchors.fill: parent
      anchors.margins: 8
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      cellWidth: width / switcher.gridColumns
      cellHeight: 160
      model: ScriptModel {
        objectProp: "key"
        values: switcher.gridMode ? switcher.entries : []
      }
      currentIndex: switcher.selected
      onCurrentIndexChanged: {
        if (currentIndex >= 0)
          positionViewAtIndex(currentIndex, GridView.Contain)
      }
      ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
      delegate: cardDelegate
    }
  }
}
