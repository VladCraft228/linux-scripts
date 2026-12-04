import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons as Commons
import "DockModel.js" as Model

Item {
  id: root

  readonly property string selectedIconDirectory: (Quickshell.env("XDG_DATA_HOME")
    || (Quickshell.env("HOME") + "/.local/share")) + "/icons/hicolor/scalable/apps"
  property var selectedIconPaths: Object.create(null)
  property var pendingSelectedIconPaths: Object.create(null)
  property string selectedIconRevision: ""
  property bool selectedIconScanQueued: false
  property var appVersions: ({})
  property var pendingAppVersions: ({})
  property bool appVersionScanQueued: false
  property var committedPreferences: Model.settings({}, [])
  property var previewPreferences: ({})
  readonly property var preferences: Object.assign({}, committedPreferences, previewPreferences)
  readonly property bool settingsOpen: settingsWindow.visible
  readonly property bool settingsActive: settingsWindow.active
  property bool settingsReady: false
  property bool stockDockDisabled: false
  property var projectManifest: ({})
  property var sessionOrder: []
  property var startingApps: new Map()
  property int launchSerial: 0
  property var recentWindows: []
  property var previewFrames: new Map()
  readonly property var groupedApps: {
    // Reading both models keeps pins and running apps in sync when apps are installed.
    const installed = DesktopEntries.applications.values;
    const pins = committedPreferences.pins.filter(id => installed.some(app => app.id === id));
    const windows = ToplevelManager.toplevels.values.filter(window => {
      if (window.title !== settingsWindow.title && window.title !== appsWindow.title)
        return true;
      const client = clientFor(window);
      return !client || client.lastIpcObject.pid !== Quickshell.processId;
    });
    return Model.groupApps(pins, windows,
                           id => DesktopEntries.byId(id),
                           id => DesktopEntries.heuristicLookup(id));
  }

  readonly property var settingsApp: ({
    key: "vladcraft228.prychal-dock:settings",
    name: settingsWindow.title,
    settings: true,
    windows: []
  })
  readonly property var apps: {
    const ordered = Model.orderedApps(groupedApps, sessionOrder);
    return settingsOpen ? ordered.concat(settingsApp) : ordered;
  }

  onGroupedAppsChanged: {
    const keys = new Set(groupedApps.map(app => app.key));
    const order = sessionOrder.filter(key => keys.has(key));
    if (order.length !== sessionOrder.length)
      sessionOrder = order;
    if (startingApps.size) {
      const pending = new Map(startingApps);
      for (const app of groupedApps) {
        const attempt = pending.get(app.key);
        if (attempt && app.windows.some(window => !attempt.windows.includes(window)))
          pending.delete(app.key);
      }
      if (pending.size !== startingApps.size)
        startingApps = pending;
    }
    const windows = new Set(ToplevelManager.toplevels.values);
    const recent = recentWindows.filter(window => windows.has(window));
    if (recent.length !== recentWindows.length)
      recentWindows = recent;
    const frames = new Map(previewFrames);
    for (const [window, image] of previewFrames) {
      if (!windows.has(window)) {
        frames.delete(window);
        image.destroy();
      }
    }
    if (frames.size !== previewFrames.size)
      previewFrames = frames;
  }

  function rememberPreview(window, result) {
    if (!result.url || !ToplevelManager.toplevels.values.includes(window))
      return;
    // Keep the Qt pixmap in use after the capture Loader destroys its item.
    // Some Qt versions invalidate the GrabResult when its source disappears.
    const image = previewImage.createObject(root, {source: result.url});
    if (!image)
      return;
    const frames = new Map(previewFrames);
    const previous = frames.get(window);
    if (previous) {
      frames.delete(window);
      previous.destroy();
    }
    frames.set(window, image);
    if (frames.size > 12) {
      const oldest = frames.keys().next().value;
      frames.get(oldest).destroy();
      frames.delete(oldest);
    }
    previewFrames = frames;
  }

  function previewFrame(window) {
    const frame = previewFrames.get(window);
    return frame ? frame.source : "";
  }

  Component {
    id: previewImage
    Image { visible: false }
  }

  function initialPins() {
    return [
      ["com.mitchellh.ghostty", "org.gnome.Ptyxis", "kitty", "Alacritty", "foot"],
      ["org.gnome.Nautilus", "thunar", "org.kde.dolphin"],
      ["chromium", "firefox", "google-chrome"],
      ["dev.zed.Zed", "code", "org.gnome.TextEditor"]
    ].map(group => group.map(id => DesktopEntries.byId(id)).find(app => app))
     .filter(app => app).map(app => app.id);
  }

  function loadPreferences(text) {
    try {
      committedPreferences = Model.settings(JSON.parse(text), initialPins());
      settingsReady = true;
    } catch (error) {
      console.warn("Prychal Dock: invalid preferences; leaving the file unchanged");
    }
  }

  function save(values) {
    if (!settingsReady)
      return;
    committedPreferences = Model.settings(Object.assign({}, committedPreferences, values), []);
    clearPreview();
    settingsFile.setText(JSON.stringify(committedPreferences, null, 2) + "\n");
  }

  function preview(key, value) {
    if (settingsReady)
      previewPreferences = ({[key]: value});
  }

  function clearPreview() {
    if (Object.keys(previewPreferences).length)
      previewPreferences = ({});
  }

  function resetAppearance() {
    save(Model.settings({pins: committedPreferences.pins}, []));
  }

  function togglePin(app) {
    root.toggleAppPin(app?.entry);
  }

  function commitOrder(order) {
    const entries = new Map(apps.filter(app => app.pinned).map(app => [app.key, app.entry.id]));
    const visiblePins = order.filter(key => entries.has(key)).map(key => {
      const id = entries.get(key);
      entries.delete(key);
      return id;
    });
    const reordered = new Set(visiblePins);
    const oldPins = committedPreferences.pins;
    let index = 0;
    const pins = oldPins.map(id => reordered.has(id) ? visiblePins[index++] : id);
    sessionOrder = order;
    if (pins.some((id, index) => id !== oldPins[index]))
      save({pins});
  }

  function clientFor(window) {
    return Hyprland.toplevels.values.find(client => client.wayland === window) || null;
  }

  function ownToplevel(host) {
    return ToplevelManager.toplevels.values.find(window => {
      if (window.title !== host.title)
        return false;
      const client = clientFor(window);
      return client && client.lastIpcObject.pid === Quickshell.processId;
    }) || null;
  }

  function minimizeOwnWindow(host) {
    const window = ownToplevel(host);
    const client = window && clientFor(window);
    const command = Model.windowClickCommand(client?.address, -1, false, true);
    if (command)
      Hyprland.dispatch(command);
    else
      host.showMinimized();
  }

  function maximizeOwnWindow(host) {
    const window = ownToplevel(host);
    const client = window && clientFor(window);
    const command = Model.maximizeWindowCommand(client?.address);
    if (command)
      Hyprland.dispatch(command);
    else if (host.visibility === Window.Maximized)
      host.showNormal();
    else
      host.showMaximized();
  }

  function restoreOwnWindow(host) {
    const window = ownToplevel(host);
    if (!window || !isParked(window))
      return false;
    activate(window, -1, false);
    return true;
  }

  function isParked(window) {
    const client = clientFor(window);
    return !!(client && client.workspace && client.workspace.name === "special:minimized");
  }

  function activate(window, monitorId, toggleMinimize) {
    if (!window)
      return;
    const client = clientFor(window);
    const command = Model.windowClickCommand(client && client.address, monitorId, toggleMinimize);
    if (command) {
      Hyprland.dispatch(command);
      return;
    }
    if (window.minimized)
      window.minimized = false;
    window.activate();
  }

  function addDesktopPins(paths, before) {
    if (!settingsReady || paths.length === 0 || paths.length > 8 || desktopImport.running)
      return false;
    const helper = decodeURIComponent(String(Qt.resolvedUrl("import-launchers.sh")).replace(/^file:\/\//, ""));
    desktopImport.beforeKey = before;
    desktopImport.command = ["bash", helper].concat(paths);
    desktopImport.running = true;
    return true;
  }

  function pinDropped(ids, before) {
    const order = apps.map(app => app.key);
    const keys = Array.from(new Set(ids.map(Model.normalizeId)));
    // Dropping an already pinned launcher onto itself is a no-op.
    if (keys.includes(before))
      before = order.slice(order.indexOf(before)).find(key => !keys.includes(key)) || "";
    const nextOrder = Model.insertKeys(order, keys, before);
    const pins = committedPreferences.pins;
    const idsByKey = new Map(pins.map(id => [Model.normalizeId(id), id]));
    for (const id of ids)
      idsByKey.set(Model.normalizeId(id), id);
    const nextPins = nextOrder.filter(key => idsByKey.has(key)).map(key => idsByKey.get(key));
    for (const id of pins) {
      if (!nextPins.includes(id) && !ids.includes(id))
        nextPins.push(id);
    }
    save({pins: nextPins});
    sessionOrder = nextOrder;
  }

  Process {
    id: desktopImport
    property string beforeKey

    stdout: StdioCollector { id: imported }
    onExited: (code, status) => {
      if (code === 0 && status === 0) {
        const ids = imported.text.trim().split("\n").filter(id => /^[A-Za-z0-9_.-]{1,200}$/.test(id));
        if (ids.length)
          root.pinDropped(ids, beforeKey);
      } else {
        Quickshell.execDetached(["omarchy-notification-send", "--app-name", "Prychal Dock",
          "Could not import launchers", "Use valid local .desktop files and make sure desktop-file-utils is installed."]);
      }
    }
  }

  function pinEntry(entry) {
    if (entry && !preferences.pins.includes(entry.id))
      save({pins: preferences.pins.concat(entry.id)});
  }

  function openSettings() {
    if (restoreOwnWindow(settingsWindow))
      return;
    if (settingsWindow.visibility === Window.Minimized)
      settingsWindow.showNormal();
    else
      settingsWindow.show();
    settingsWindow.requestActivate();
  }

  function closeSettings() {
    settingsWindow.close();
  }

  property string omarchyPath: Quickshell.env("OMARCHY_PATH") || "/usr/share/omarchy"
  property var nativeAppsGrid: null
  property bool triedNativeApps: false

  function createOmarchyComponent(path, properties) {
    const component = Qt.createComponent(Qt.resolvedUrl(omarchyPath + "/shell/" + path), Component.PreferSynchronous);
    const instance = component.status === Component.Ready ? component.createObject(root, properties) : null;
    if (!instance)
      console.warn("Prychal Dock: could not load Omarchy Apps:", path, component.errorString());
    return instance;
  }

  function loadNativeApps() {
    triedNativeApps = true;
    const library = createOmarchyComponent("services/AppLibrary.qml", {omarchyPath: root.omarchyPath});
    if (!library)
      return;
    if (typeof library.sortedEntries === "function" && typeof library.launch === "function") {
      const grid = createOmarchyComponent("plugins/dock/AppGrid.qml", {appLibrary: library, dock: gridDock});
      if (grid && typeof grid.toggle === "function") {
        nativeAppsGrid = grid;
        return;
      }
      if (grid)
        grid.destroy();
    }
    library.destroy();
  }

  QtObject {
    id: gridDock

    function isPinned(id) { return root.committedPreferences.pins.includes(id); }

    function setPinned(id, pinned) {
      if (!root.settingsReady)
        return;
      if (pinned) {
        root.pinEntry(DesktopEntries.byId(id));
      } else {
        root.save({pins: root.committedPreferences.pins.filter(pin => pin !== id)});
      }
    }

    function launchEntry(entry) {
      if (entry && root.nativeAppsGrid)
        root.nativeAppsGrid.appLibrary.launch(entry.id, entry.name);
    }

    function moveExternalDrag(screen, x, y) {
      const panels = dockPanels.instances;
      for (let i = 0; i < panels.length; i++) {
        const panel = panels[i];
        if (panel.screen === screen)
          panel.updateGridDrag(x, y);
        else
          panel.clearGridDrag();
      }
    }

    function dropExternalDrag(screen, x, y, id) {
      const entry = DesktopEntries.byId(id);
      if (entry && root.settingsReady) {
        const panels = dockPanels.instances;
        for (let i = 0; i < panels.length; i++) {
          if (panels[i].screen !== screen)
            continue;
          const index = panels[i].updateGridDrag(x, y);
          if (index >= 0)
            root.pinDropped([entry.id], root.apps[index]?.key || "");
          break;
        }
      }
      endExternalDrag();
    }

    function endExternalDrag() {
      const panels = dockPanels.instances;
      for (let i = 0; i < panels.length; i++)
        panels[i].clearGridDrag();
    }
  }

  function toggleNativeApps() {
    if (!triedNativeApps)
      loadNativeApps();
    if (nativeAppsGrid) {
      nativeAppsGrid.toggle();
      return true;
    }
    return false;
  }

  function toggleAppPin(entry) {
    if (!settingsReady || !entry)
      return;
    const pins = committedPreferences.pins;
    save({pins: pins.includes(entry.id) ? pins.filter(id => id !== entry.id) : pins.concat(entry.id)});
  }

  function toggleApps() {
    if (restoreOwnWindow(appsWindow))
      return;
    if (appsWindow.visibility === Window.Minimized) {
      appsWindow.showNormal();
      appsWindow.requestActivate();
      return;
    }
    if (appsWindow.visible) {
      appsWindow.close();
      return;
    }
    appsWindow.show();
    appsWindow.requestActivate();
  }

  function primaryClick(app, screen, monitorId) {
    if (app.settings) {
      openSettings();
      return;
    }
    const focused = Hyprland.activeToplevel;
    const window = (focused && app.windows.find(candidate => candidate === focused.wayland))
      || app.windows.find(candidate => candidate.screens.includes(screen)) || app.windows[0];
    if (window)
      activate(window, monitorId, true);
    else if (app.entry)
      launchEntry(app.entry);
  }

  function notifyLaunchFailure(name, detail) {
    const description = detail.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
    Quickshell.execDetached(["omarchy-notification-send", "--app-name", "Prychal Dock",
                             "-u", "normal", "Could not launch " + name, "Launcher: " + description]);
  }

  function launchEntry(entry) {
    if (!entry)
      return;
    const helper = decodeURIComponent(String(Qt.resolvedUrl("launch-desktop.py")).replace(/^file:\/\//, ""));
    const command = Model.launchCommand(entry, helper);
    const name = entry.name || entry.id || "application";
    if (!command.length) {
      notifyLaunchFailure(name, "No launch command in the desktop entry.");
      return;
    }

    const key = Model.normalizeId(entry.id);
    const serial = ++launchSerial;
    const start = { serial, windows: apps.find(app => app.key === key)?.windows || [], expires: Date.now() + 5000 };
    const pending = new Map(startingApps);
    pending.set(key, start);
    startingApps = pending;
    // Match Omarchy's shell launcher environment without interpreting desktop argv as shell code.
    const launcher = launcherComponent.createObject(root, {
      command: ["env", "-u", "MALLOC_CONF", "bash", "-lc", 'exec "$@"', "bash"].concat(command),
      executable: command[0],
      workingDirectory: Quickshell.env("HOME"),
      appName: name,
      key,
      serial,
      deadline: start.expires
    });
    if (launcher)
      launcher.running = true;
    else
      launchFailed(name, key, serial, "Could not create the launcher process.");
  }

  function launchFailed(name, key, serial, detail) {
    const active = startingApps.get(key);
    if (active?.serial !== serial)
      return;

    // Hyprland can report the new window shortly after the launcher exits.
    const pending = new Map(startingApps);
    pending.set(key, Object.assign({}, active, {failure: {name, detail, due: Date.now() + 350}}));
    startingApps = pending;
  }

  Timer {
    interval: 250
    repeat: true
    running: root.startingApps.size > 0
    onTriggered: {
      const now = Date.now();
      const pending = new Map(root.startingApps);
      const failures = [];
      for (const [key, start] of root.startingApps) {
        if (start.failure && now >= start.failure.due) {
          failures.push(start.failure);
          pending.delete(key);
        } else if (!start.failure && now >= start.expires) {
          pending.delete(key);
        }
      }
      if (pending.size !== root.startingApps.size)
        root.startingApps = pending;
      for (const failure of failures)
        root.notifyLaunchFailure(failure.name, failure.detail);
    }
  }

  Component {
    id: launcherComponent

    Process {
      id: launch
      required property string appName
      required property string executable
      required property string key
      required property int serial
      required property double deadline
      property string diagnostic: ""
      property bool finished: false

      stderr: SplitParser {
        onRead: line => {
          const message = line.trim().slice(0, 240);
          if (!message)
            return;
          launch.diagnostic = message;
          console.warn("Prychal Dock launcher [" + launch.key + "]: " + message);
        }
      }

      function finish(exitCode, exitStatus) {
        if (finished)
          return;
        finished = true;
        if (exitCode !== 0 || exitStatus !== 0) {
          const status = exitCode === -1 ? "Could not start the launcher for " + executable
            : "exit code " + exitCode + (exitStatus === 0 ? "" : " (crashed)");
          console.warn("Prychal Dock launcher [" + key + "]: " + status);
          if (Date.now() <= deadline)
            root.launchFailed(appName, key, serial, diagnostic || status);
        }
        destroy();
      }

      onExited: (exitCode, exitStatus) => launch.finish(exitCode, exitStatus)
      // Quickshell reports a missing executable through runningChanged only.
      onRunningChanged: if (!running) launch.finish(-1, -1)
    }
  }

  function rememberFocus() {
    const window = Hyprland.activeToplevel?.wayland;
    if (window && window !== recentWindows[0])
      recentWindows = [window].concat(recentWindows.filter(item => item !== window));
  }

  function iconFor(app) {
    if (!app)
      return Quickshell.iconPath("application-x-executable", "application-x-executable");
    if (app.settings)
      return Qt.resolvedUrl("prychal-dock.svg");
    const entry = app.entry || app;
    const icon = entry.icon || "application-x-executable";
    const name = String(icon).replace(/\.(svg|png)$/i, "");
    const path = root.selectedIconPaths[name];
    if (path)
      return Commons.Util.fileUrl(path) + "?omarchy-icons=" + root.selectedIconRevision;
    return Quickshell.iconPath(icon, "application-x-executable");
  }

  function refreshSelectedIcons() {
    if (selectedIconScan.running)
      selectedIconScanQueued = true;
    else
      selectedIconScan.running = true;
  }

  function refreshAppVersions() {
    if (appVersionScan.running)
      appVersionScanQueued = true;
    else
      appVersionScan.running = true;
  }

  function appVersion(entry) {
    const id = String(entry && entry.id || "").replace(/\.desktop$/i, "");
    return String(appVersions[id] || "");
  }

  Process {
    id: selectedIconScan
    command: ["bash", "-c",
      'if [[ -d "$1" ]]; then find "$1" -maxdepth 1 -xtype f \\( -name "*.svg" -o -name "*.png" \\) -printf "%f\\t%p\\n"; fi',
      "bash", root.selectedIconDirectory]
    stdout: SplitParser {
      onRead: function(line) {
        const separator = line.indexOf("\t");
        if (separator < 1)
          return;
        const fileName = line.slice(0, separator);
        const name = fileName.replace(/\.(svg|png)$/i, "");
        const path = line.slice(separator + 1);
        const previous = root.pendingSelectedIconPaths[name];
        if (name && (!previous || /\.svg$/i.test(fileName)))
          root.pendingSelectedIconPaths[name] = path;
      }
    }
    onStarted: root.pendingSelectedIconPaths = Object.create(null)
    onExited: (exitCode, exitStatus) => {
      if (exitCode === 0 && exitStatus === 0)
        root.selectedIconPaths = root.pendingSelectedIconPaths;
      else
        console.warn("Prychal Dock: could not scan Omarchy's selected app icons");
      if (root.selectedIconScanQueued) {
        root.selectedIconScanQueued = false;
        running = true;
      }
    }
  }

  Process {
    id: appVersionScan
    command: [root.omarchyPath + "/bin/omarchy-launch-versions"]
    stdout: SplitParser {
      onRead: function(line) {
        const separator = line.indexOf("\t");
        if (separator > 0)
          root.pendingAppVersions[line.slice(0, separator)] = line.slice(separator + 1);
      }
    }
    onStarted: root.pendingAppVersions = ({})
    onExited: (exitCode, exitStatus) => {
      if (exitCode === 0 && exitStatus === 0)
        root.appVersions = root.pendingAppVersions;
      else
        console.warn("Prychal Dock: could not read installed application versions");
      if (root.appVersionScanQueued) {
        root.appVersionScanQueued = false;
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
      root.refreshSelectedIcons();
      const revision = String(text() || "").trim().split(/\s+/)[0] || "";
      if (revision && revision !== root.selectedIconRevision)
        root.selectedIconRevision = revision;
    }
    onLoadFailed: root.refreshSelectedIcons()
  }

  FileView {
    path: Quickshell.env("HOME") + "/.config/omarchy/shell.json"
    preload: true
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      let config;
      try {
        config = JSON.parse(text());
      } catch (error) {
        config = null;
      }
      root.stockDockDisabled = !!config && config.version === 1
        && Array.isArray(config.disabledPlugins) && config.disabledPlugins.includes("omarchy.dock");
    }
    onLoadFailed: root.stockDockDisabled = false
  }

  IpcHandler {
    target: "omarchy.dock"
    enabled: root.stockDockDisabled
    function apps(): void { root.toggleApps(); }
  }

  IpcHandler {
    target: "vladcraft228.prychal-dock"
    function apps(): void { root.toggleApps(); }
    function version(): string {
      return settingsWindow.aboutVersion || "unavailable";
    }
    function nativeApps(): void {
      if (!root.toggleNativeApps())
        root.toggleApps();
    }
    function captionVersion(): string {
      return settingsWindow.aboutVersion || "unavailable";
    }
    function layoutVersion(): string {
      return settingsWindow.aboutVersion || "unavailable";
    }
    function windowInterfaceVersion(): string {
      return appsWindow.title === "Prychal Dock Apps" ? (settingsWindow.aboutVersion || "unavailable") : "unavailable";
    }
    function interfaceVersion(): string {
      return appsWindow.tileInterface ? (settingsWindow.aboutVersion || "unavailable") : "unavailable";
    }
    function settingsVersion(): string {
      return settingsWindow.keyboardSettings ? (settingsWindow.aboutVersion || "unavailable") : "unavailable";
    }
  }

  FileView {
    path: Qt.resolvedUrl("manifest.json")
    preload: true
    onLoaded: {
      try {
        root.projectManifest = JSON.parse(text());
      } catch (error) {
        console.warn("Prychal Dock: invalid manifest", error);
      }
    }
  }

  FileView {
    id: settingsFile
    path: Quickshell.env("HOME") + "/.config/omarchy/prychal-dock.json"
    preload: true
    atomicWrites: true
    printErrors: false
    onLoaded: root.loadPreferences(text())
    onLoadFailed: function(error) {
      if (error === FileViewError.FileNotFound)
        root.loadPreferences("{}");
      else
        console.warn("Prychal Dock: could not read preferences");
    }
    onSaveFailed: function(error) {
      console.warn("Prychal Dock: could not save preferences", FileViewError.toString(error));
    }
  }

  Connections {
    target: Hyprland
    function onActiveToplevelChanged() { root.rememberFocus(); }
    function onRawEvent(event) {
      if (event.name === "custom") {
        if (event.data === "prychal.switch.next")
          switcher.step(1);
        else if (event.data === "prychal.switch.previous")
          switcher.step(-1);
        else if (event.data === "prychal.switch.commit")
          switcher.commit();
      }
      if (event.name === "fullscreen")
        Qt.callLater(Hyprland.refreshWorkspaces);
      if (root.committedPreferences.autoHide && root.committedPreferences.autoHideMode === "overlap"
          && ["openwindow", "closewindow", "movewindowv2", "workspacev2", "activespecial",
              "fullscreen", "changefloatingmode", "pin", "focusedmon"].includes(event.name))
        Qt.callLater(Hyprland.refreshToplevels);
    }
  }

  DockSwitcher {
    id: switcher
    dock: root
  }

  DockSettingsWindow {
    id: settingsWindow
    dock: root
    project: root.projectManifest
  }

  DockAppsWindow {
    id: appsWindow
    dock: root
  }

  Variants {
    id: dockPanels
    model: Quickshell.screens

    DockScreen {
      required property var modelData
      screen: modelData
      dock: root
    }
  }
}
