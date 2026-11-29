import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons as Commons
import "Layouts.js" as Layouts

Item {
  id: root

  property string layoutKeymap: ""
  property var capsStates: new Map()
  property var targetScreen: null
  property string code: ""
  property string caption: ""
  property bool capsEnabled: false
  property bool opened: false

  function show(code, caption, capsEnabled) {
    const monitor = Hyprland.focusedMonitor;
    root.targetScreen = monitor
      ? (Quickshell.screens.find(screen => screen.name === monitor.name) || null)
      : null;
    root.code = code;
    root.caption = caption;
    root.capsEnabled = capsEnabled;
    root.opened = true;
    hideTimer.restart();
  }

  function updateDevices(output) {
    const keyboards = Layouts.keyboardSnapshot(output);
    if (!keyboards)
      return;

    if (!root.layoutKeymap && keyboards.length > 0) {
      const keyboard = keyboards.find(keyboard => keyboard.main) || keyboards[0];
      root.layoutKeymap = keyboard.active_keymap;
    }

    const caps = Layouts.capsChange(root.capsStates, keyboards);
    root.capsStates = caps.states;
    if (caps.changed)
      root.show(caps.changed.capsLock ? "ON" : "OFF", "CAPS LOCK", caps.changed.capsLock);
  }

  Connections {
    target: Hyprland

    function onRawEvent(event) {
      if (!event || event.name !== "activelayout")
        return;

      const layout = Layouts.layoutEvent(event.data);
      if (!layout || layout.keymap === root.layoutKeymap)
        return;

      const hadLayout = root.layoutKeymap !== "";
      root.layoutKeymap = layout.keymap;
      if (!hadLayout)
        return;
      const label = Layouts.keymapLabel(layout.keymap);
      root.show(label[0], label[1], false);
    }
  }

  Component.onCompleted: devices.running = true

  // Hyprland publishes layout changes, but Caps Lock is available in devices JSON.
  Timer {
    interval: 1000
    repeat: true
    running: true
    onTriggered: if (!devices.running) devices.running = true
  }

  Process {
    id: devices
    command: ["hyprctl", "-j", "devices"]

    stdout: StdioCollector {
      onStreamFinished: root.updateDevices(text)
    }
  }

  Timer {
    id: hideTimer
    interval: 800
    onTriggered: root.opened = false
  }

  PanelWindow {
    screen: root.targetScreen
    visible: root.opened
    implicitWidth: Commons.Style.space(180)
    implicitHeight: Commons.Style.space(110)
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "layout-osd"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    mask: Region {}

    Rectangle {
      anchors.fill: parent
      radius: Math.max(Commons.Style.space(12), Commons.Style.cornerRadius)
      color: Commons.Util.alpha(Commons.Color.background, 0.96)
      border.color: Commons.Util.alpha(Commons.Color.foreground, 0.25)

      Column {
        anchors.centerIn: parent
        width: parent.width - Commons.Style.space(24)
        spacing: Commons.Style.space(3)

        Text {
          width: parent.width
          horizontalAlignment: Text.AlignHCenter
          text: root.code
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: root.capsEnabled ? Commons.Color.accent : Commons.Color.foreground
          font.family: Commons.Style.font.family
          font.pixelSize: Commons.Style.font.displayLarge
          font.bold: true
        }

        Text {
          width: parent.width
          horizontalAlignment: Text.AlignHCenter
          text: root.caption
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: Commons.Color.foreground
          font.family: Commons.Style.font.family
          font.pixelSize: Commons.Style.font.body
        }
      }
    }
  }
}
