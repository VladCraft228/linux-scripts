import QtQuick
import qs.Commons as Commons

Window {
  id: window

  required property var dock
  readonly property bool tileInterface: true

  title: "Prychal Dock Apps"
  flags: Qt.Window | Qt.FramelessWindowHint
  width: 690
  height: 510
  minimumWidth: 300
  minimumHeight: 250
  visible: false
  color: Qt.tint(Commons.Color.background, Commons.Color.menu.background)
  onVisibleChanged: if (visible) dock.refreshAppVersions()

  DockWindowFrame {
    id: chrome
    anchors.fill: parent
    z: 2
    host: window
    onMinimizeRequested: window.dock.minimizeOwnWindow(window)
    onMaximizeRequested: window.dock.maximizeOwnWindow(window)
  }

  Loader {
    anchors.fill: parent
    anchors.margins: 16
    anchors.topMargin: chrome.headerHeight + 12
    active: window.visible
    onLoaded: item.focusSearch()

    sourceComponent: DockAppPicker {
      dock: window.dock
      pinOnly: false
      onClose: window.close()
    }
  }
}
