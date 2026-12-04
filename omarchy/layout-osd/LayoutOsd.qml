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
  property var layoutStates: new Map()
  property int layoutEventSerial: 0
  property int requestLayoutSerial: 0
  property var capsStates: new Map()
  property string targetScreenName: ""
  property string code: ""
  property string caption: ""
  property bool capsEnabled: false
  property bool opened: false
  property bool remapping: false
  readonly property string commandSocketPath: {
    const runtime = Quickshell.env("XDG_RUNTIME_DIR");
    const signature = Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE");
    return runtime && signature ? runtime + "/hypr/" + signature + "/.socket.sock" : "";
  }
  property bool socketFailed: false
  readonly property bool useCommandSocket: commandSocketPath !== "" && !socketFailed

  function show(code, caption, capsEnabled) {
    const monitor = Hyprland.focusedMonitor;
    const screens = Quickshell.screens;
    const screen = (monitor && screens.find(screen => screen.name === monitor.name)) || screens[0];
    root.targetScreenName = screen ? screen.name : "";
    const alreadyOpened = root.opened;
    root.code = code;
    root.caption = caption;
    root.capsEnabled = capsEnabled;
    if (alreadyOpened) {
      root.remapping = true;
      Qt.callLater(function() { root.remapping = false; });
    }
    root.opened = true;
    hideTimer.restart();
  }

  function updateLayout(keymap, showIndicator) {
    if (keymap === root.layoutKeymap)
      return;

    const hadLayout = root.layoutKeymap !== "";
    root.layoutKeymap = keymap;
    if (hadLayout && showIndicator) {
      const label = Layouts.keymapLabel(keymap);
      root.show(label[0], label[1], false);
    }
  }

  function updateDevices(output) {
    const keyboards = Layouts.keyboardSnapshot(output);
    if (!keyboards)
      return false;

    const caps = Layouts.capsChange(root.capsStates, keyboards);
    root.capsStates = caps.states;

    // A layout event may arrive after the request started. An older reply
    // must not undo that event, but its Caps Lock state is still usable.
    if (root.requestLayoutSerial === root.layoutEventSerial) {
      const layout = Layouts.layoutChange(root.layoutStates, keyboards);
      root.layoutStates = layout.states;
      if (layout.changed) {
        root.updateLayout(layout.changed.active_keymap, !caps.changed);
      } else if (root.layoutKeymap === "" && keyboards.length > 0) {
        const keyboard = keyboards.find(keyboard => keyboard.main) || keyboards[0];
        root.updateLayout(keyboard.active_keymap, false);
      }
    }

    if (caps.changed)
      root.show(caps.changed.capsLock ? "ON" : "OFF", "CAPS LOCK", caps.changed.capsLock);
    return true;
  }

  function refreshDevices() {
    if (root.useCommandSocket) {
      if (!requestTimeout.running && !commandSocket.connected) {
        root.requestLayoutSerial = root.layoutEventSerial;
        requestTimeout.restart();
        commandSocket.connected = true;
      }
    } else if (!devices.running) {
      root.requestLayoutSerial = root.layoutEventSerial;
      devices.running = true;
    }
  }

  Connections {
    target: Hyprland

    function onRawEvent(event) {
      if (!event || event.name !== "activelayout")
        return;

      const layout = Layouts.layoutEvent(event.data);
      if (!layout || root.layoutStates.get(layout.name) === layout.keymap)
        return;

      root.layoutEventSerial += 1;
      root.layoutStates.set(layout.name, layout.keymap);
      root.updateLayout(layout.keymap, true);
    }
  }

  Component.onCompleted: root.refreshDevices()

  Timer {
    interval: root.useCommandSocket ? 40 : 100
    repeat: true
    running: true
    onTriggered: root.refreshDevices()
  }

  Timer {
    id: requestTimeout
    interval: 150
    onTriggered: {
      commandSocket.connected = false;
      root.socketFailed = true;
      root.refreshDevices();
    }
  }

  Socket {
    id: commandSocket
    path: root.commandSocketPath

    onConnectionStateChanged: {
      if (connected) {
        write("j/devices");
        flush();
      }
    }

    parser: StdioCollector {
      waitForEnd: false
      onDataChanged: {
        // A response may arrive in more than one chunk.
        if (!requestTimeout.running || !root.updateDevices(text))
          return;

        requestTimeout.stop();
        commandSocket.connected = false;
      }
    }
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
    interval: 650
    onTriggered: root.opened = false
  }

  // Map only the focused monitor's small surface so it stacks above an open
  // menu without waiting for a full-screen overlay to settle its geometry.
  Variants {
    model: Quickshell.screens

    PanelWindow {
      id: panel

      required property var modelData

      screen: modelData
      visible: root.opened && !root.remapping && root.targetScreenName === modelData.name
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
}
