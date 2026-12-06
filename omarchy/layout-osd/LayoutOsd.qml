pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons as Commons
import qs.Ui as Ui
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
  property string lastDevicesOutput: ""
  property int socketFailures: 0
  property bool socketFallback: false
  property bool socketRequestPending: false

  readonly property string commandSocketPath: {
    if (Hyprland.requestSocketPath)
      return Hyprland.requestSocketPath;

    const runtime = Quickshell.env("XDG_RUNTIME_DIR");
    const signature = Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE");
    return runtime && signature ? runtime + "/hypr/" + signature + "/.socket.sock" : "";
  }
  readonly property bool useCommandSocket: commandSocketPath !== "" && !socketFallback
  readonly property var borderSpec: Commons.Border.surfaceSpec(
    "popups",
    "border",
    Commons.Color.popups.border,
    Math.max(1, Commons.Style.space(1))
  )

  function isRealScreen(candidate) {
    return !!candidate && !!candidate.name && candidate.name !== "FALLBACK"
      && candidate.width > 0 && candidate.height > 0;
  }

  function show(code, caption, capsEnabled) {
    const monitor = Hyprland.focusedMonitor;
    const screens = Quickshell.screens;
    let screen = null;
    let firstReal = null;

    for (let i = 0; i < screens.length; i++) {
      const candidate = screens[i];
      if (!isRealScreen(candidate))
        continue;
      if (!firstReal)
        firstReal = candidate;
      if (monitor && candidate.name === monitor.name) {
        screen = candidate;
        break;
      }
    }

    screen = screen || firstReal;
    if (!screen) {
      root.opened = false;
      return;
    }

    root.targetScreenName = screen.name;
    root.code = code;
    root.caption = caption;
    root.capsEnabled = capsEnabled;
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
    const checkLayout = root.requestLayoutSerial === root.layoutEventSerial;
    if (checkLayout && output === root.lastDevicesOutput)
      return true;

    const result = Layouts.applySnapshot(root.layoutStates, root.capsStates, output, checkLayout);
    if (!result)
      return false;

    root.capsStates = result.capsStates;

    // A layout event may arrive after the request started. An older reply
    // must not undo that event, but its Caps Lock state is still usable.
    if (checkLayout) {
      root.lastDevicesOutput = output;
      root.layoutStates = result.layoutStates;
      if (result.layoutChanged) {
        root.updateLayout(result.layoutChanged.active_keymap, !result.capsChanged);
      } else if (root.layoutKeymap === "" && result.initialKeyboard) {
        root.updateLayout(result.initialKeyboard.active_keymap, false);
      }
    }

    if (result.capsChanged)
      root.show(result.capsChanged.capsLock ? "ON" : "OFF", "CAPS LOCK", result.capsChanged.capsLock);
    return true;
  }

  function noteSocketFailure() {
    if (!root.socketRequestPending)
      return;

    root.socketRequestPending = false;
    requestTimeout.stop();
    if (commandSocket.connected)
      commandSocket.connected = false;
    root.socketFailures += 1;
    if (root.socketFailures >= 3) {
      root.socketFallback = true;
      socketRetryTimer.restart();
      root.refreshDevices();
    }
  }

  function receiveSocketData(output) {
    if (!root.socketRequestPending || !root.updateDevices(output))
      return;

    root.socketRequestPending = false;
    requestTimeout.stop();
    if (commandSocket.connected)
      commandSocket.connected = false;
    root.socketFailures = 0;
    root.socketFallback = false;
  }

  function refreshDevices() {
    if (root.useCommandSocket) {
      if (!root.socketRequestPending && !commandSocket.connected) {
        root.socketRequestPending = true;
        root.requestLayoutSerial = root.layoutEventSerial;
        requestTimeout.restart();
        commandSocket.connected = true;
      }
    } else if (!devices.running) {
      root.requestLayoutSerial = root.layoutEventSerial;
      devices.running = true;
    }
  }

  TextMetrics {
    id: codeMetrics
    font.family: Commons.Style.font.family
    font.pixelSize: Commons.Style.font.displayLarge
    font.bold: true
    text: root.code
  }

  TextMetrics {
    id: captionMetrics
    font.family: Commons.Style.font.family
    font.pixelSize: Commons.Style.font.body
    text: root.caption
  }

  Commons.ShellIpc {
    target: "layout-osd"
    function refresh(): string {
      root.refreshDevices();
      return "ok";
    }
  }

  Connections {
    target: Hyprland

    function onRawEvent(event) {
      if (!event)
        return;

      if (event.name === "configreloaded") {
        root.lastDevicesOutput = "";
        root.refreshDevices();
        return;
      }

      if (event.name !== "activelayout")
        return;

      const layout = Layouts.layoutEvent(event);
      if (!layout || root.layoutStates.get(layout.name) === layout.keymap)
        return;

      root.layoutEventSerial += 1;
      root.layoutStates.set(layout.name, layout.keymap);
      root.updateLayout(layout.keymap, true);
    }
  }

  Connections {
    target: Commons.InputDevices

    function onChanged() {
      root.refreshDevices();
    }
  }

  Component.onCompleted: {
    root.refreshDevices();
    briefsProc.running = true;
  }

  Process {
    id: briefsProc
    command: ["xkbcli", "list", "--load-exotic"]

    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: Layouts.setBriefs(text)
    }
  }

  Timer {
    interval: root.useCommandSocket ? 60 : 150
    repeat: true
    running: true
    onTriggered: root.refreshDevices()
  }

  Timer {
    id: requestTimeout
    interval: 150
    onTriggered: root.noteSocketFailure()
  }

  Timer {
    id: socketRetryTimer
    interval: 5000
    onTriggered: {
      root.socketFailures = 0;
      root.socketFallback = false;
    }
  }

  Timer {
    id: devicesTimeout
    interval: 1000
    onTriggered: devices.running = false
  }

  Socket {
    id: commandSocket
    path: root.commandSocketPath

    onConnectionStateChanged: {
      if (connected && root.socketRequestPending) {
        write("j/devices");
        flush();
      }
    }

    // Parse the reply before peer-close cleanup; EOF is not needed to delimit
    // this JSON response and can race Quickshell's socket teardown on Qt 6.12.
    parser: StdioCollector {
      waitForEnd: false
      onDataChanged: root.receiveSocketData(text)
    }
  }

  Process {
    id: devices
    command: ["hyprctl", "-j", "devices"]

    onRunningChanged: {
      if (running)
        devicesTimeout.restart();
      else
        devicesTimeout.stop();
    }

    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.updateDevices(text)
    }
  }

  Timer {
    id: hideTimer
    interval: 650
    onTriggered: root.opened = false
  }

  // Map only the target monitor while the OSD is visible.
  Variants {
    model: Quickshell.screens

    PanelWindow {
      id: panel

      required property var modelData

      screen: modelData
      visible: root.opened && root.isRealScreen(modelData) && root.targetScreenName === modelData.name
      implicitWidth: Commons.Style.space(360)
      implicitHeight: Math.max(
        Commons.Style.space(130),
        Math.ceil(Commons.Style.font.displayLarge * 1.6 + Commons.Style.font.body * 1.6 + Commons.Style.space(48))
      )
      color: "transparent"
      exclusionMode: ExclusionMode.Ignore
      WlrLayershell.namespace: "layout-osd"
      WlrLayershell.layer: WlrLayer.Overlay
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
      mask: Region {}

      Ui.BorderSurface {
        id: card
        anchors.centerIn: parent
        visible: root.opened && root.targetScreenName === panel.modelData.name
        width: Math.max(
          Commons.Style.space(180),
          Math.min(
            panel.implicitWidth,
            card.borderLeft + card.borderRight + Commons.Style.space(32)
              + Math.ceil(Math.max(codeMetrics.advanceWidth, captionMetrics.advanceWidth))
          )
        )
        height: Math.max(
          Commons.Style.space(110),
          Math.min(
            panel.implicitHeight,
            card.borderTop + card.borderBottom + Commons.Style.space(24)
              + Math.ceil(codeMetrics.boundingRect.height + Commons.Style.space(3) + captionMetrics.boundingRect.height)
          )
        )
        radius: Math.max(Commons.Style.space(12), Commons.Style.cornerRadius)
        color: Commons.Util.alpha(Commons.Color.background, 0.96)
        borderSpec: root.borderSpec

        Column {
          anchors.centerIn: parent
          width: parent.width - card.borderLeft - card.borderRight - Commons.Style.space(24)
          spacing: Commons.Style.space(3)

          Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: root.code
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: root.capsEnabled ? Commons.Color.accent : Commons.Color.popups.text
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
            color: Commons.Color.popups.text
            font.family: Commons.Style.font.family
            font.pixelSize: Commons.Style.font.body
          }
        }
      }
    }
  }
}
