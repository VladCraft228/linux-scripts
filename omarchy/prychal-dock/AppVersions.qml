import QtQuick
import Quickshell.Io

Item {
  id: root

  required property string omarchyPath
  readonly property int refreshInterval: 5 * 60 * 1000
  property var versions: ({})
  property var pendingVersions: ({})
  property double lastScanAt: 0

  function refresh() {
    if (versionScan.running || Date.now() - lastScanAt < refreshInterval)
      return;
    versionScan.running = true;
  }

  function version(entry) {
    const id = String(entry && entry.id || "").replace(/\.desktop$/i, "");
    return String(versions[id] || "");
  }

  Process {
    id: versionScan
    command: [root.omarchyPath + "/bin/omarchy-launch-versions"]
    stdout: SplitParser {
      onRead: function(line) {
        const separator = line.indexOf("\t");
        if (separator > 0)
          root.pendingVersions[line.slice(0, separator)] = line.slice(separator + 1);
      }
    }
    onStarted: root.pendingVersions = ({})
    onExited: (exitCode, exitStatus) => {
      if (exitCode === 0 && exitStatus === 0) {
        root.versions = root.pendingVersions;
        root.lastScanAt = Date.now();
      } else {
        console.warn("Prychal Dock: could not read installed application versions");
      }
    }
  }
}
