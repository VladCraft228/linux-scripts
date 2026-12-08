import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons

Item {
  id: root

  readonly property string iconDirectory: (Quickshell.env("XDG_DATA_HOME")
    || (Quickshell.env("HOME") + "/.local/share")) + "/icons/hicolor/scalable/apps"
  property var iconPaths: Object.create(null)
  property var pendingIconPaths: Object.create(null)
  property string revision: ""
  property bool scanQueued: false

  function iconPath(icon) {
    const value = String(icon || "application-x-executable");
    const name = value.replace(/\.(svg|png)$/i, "");
    const path = root.iconPaths[name];
    return path
      ? Commons.Util.fileUrl(path) + "?omarchy-icons=" + root.revision
      : Quickshell.iconPath(value, "application-x-executable");
  }

  function refresh() {
    if (iconScan.running)
      scanQueued = true;
    else
      iconScan.running = true;
  }

  Process {
    id: iconScan
    command: ["bash", "-c",
      'if [[ -d "$1" ]]; then find "$1" -maxdepth 1 -xtype f \\( -name "*.svg" -o -name "*.png" \\) -printf "%f\\t%p\\n"; fi',
      "bash", root.iconDirectory]
    stdout: SplitParser {
      onRead: function(line) {
        const separator = line.indexOf("\t");
        if (separator < 1)
          return;
        const fileName = line.slice(0, separator);
        const name = fileName.replace(/\.(svg|png)$/i, "");
        const path = line.slice(separator + 1);
        const previous = root.pendingIconPaths[name];
        if (name && (!previous || /\.svg$/i.test(fileName)))
          root.pendingIconPaths[name] = path;
      }
    }
    onStarted: root.pendingIconPaths = Object.create(null)
    onExited: (exitCode, exitStatus) => {
      if (exitCode === 0 && exitStatus === 0)
        root.iconPaths = root.pendingIconPaths;
      else
        console.warn("Prychal Dock: could not scan Omarchy's selected app icons");
      if (root.scanQueued) {
        root.scanQueued = false;
        running = true;
      }
    }
  }

  FileView {
    path: Quickshell.env("HOME") + "/.local/state/omarchy/current/icons.revision"
    preload: true
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      root.refresh();
      const revision = String(text() || "").trim().split(/\s+/)[0] || "";
      if (revision && revision !== root.revision)
        root.revision = revision;
    }
    onLoadFailed: root.refresh()
  }
}
