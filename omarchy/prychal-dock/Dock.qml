import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons as Commons
import "DockModel.js" as Model

Item {
  id: root

  property var committedPreferences: Model.settings({}, [])
  property var previewPreferences: ({})
  readonly property var preferences: Object.assign({}, committedPreferences, previewPreferences)
  readonly property bool settingsOpen: settingsWindow.visible
  readonly property bool settingsActive: settingsWindow.active
  property bool settingsReady: false
  property bool stockDockDisabled: false
  property var projectManifest: ({})
  readonly property var clientsByToplevel: Model.clientMap(Hyprland.toplevels.values)
  property string ownSettingsWrite: ""
  property var sessionOrder: []
  property var startingApps: new Map()
  property int launchSerial: 0
  property var recentWindows: []
  property var previewFrames: new Map()
  property var urgentAddresses: new Set()
  property var launcherEntries: new Map()
  property var notificationCalls: new Map()
  property var notificationEntries: new Map()
  property bool switcherBindingSyncPending: false
  property string switcherBindingOutput: ""
  readonly property var notificationCounts: Model.notificationCounts(notificationEntries)
  property int monitorBackoffMs: 1000
  readonly property bool debugBadges: Quickshell.env("PRYCHAL_DEBUG") === "1"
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
    const sectioned = Model.partitionByPinned(ordered);
    if (settingsOpen || committedPreferences.pinSettings)
      return sectioned.concat(settingsApp);
    return sectioned;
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

  function notificationBadge(app) {
    const appIds = Model.launcherMatchIds(app);
    const launcher = Model.launcherBadge(launcherEntries, appIds);
    let fallbackCount = 0;
    for (const [id, count] of notificationCounts) {
      if (appIds.includes(Model.normalizeLauncherAppId(id))) {
        fallbackCount = count;
        break;
      }
    }
    return {
      count: launcher.hasCount ? launcher.count
        : (preferences.countOtherApps ? fallbackCount : 0),
      urgent: launcher.urgent
    };
  }

  function handleMonitorLine(line) {
    const launcher = Model.updateLauncherEntries(launcherEntries, line);
    if (launcher !== launcherEntries)
      launcherEntries = launcher;

    const event = Model.parseNotificationEvent(line);
    if (event?.type === "launcher" && debugBadges) {
      const matches = groupedApps.filter(app => Model.appMatchesLauncherId(event.appId, app));
      console.warn("Prychal Dock badge update", event.appId, event);
      if (!matches.length)
        console.warn("Prychal Dock badge app ID did not match a dock app", event.appId);
    } else if (event?.type === "notify" && debugBadges) {
      console.warn("Prychal Dock notification observed", event.appName, event.desktopEntry);
    }
    if (!event)
      return;
    if (event.type === "notify") {
      const calls = new Map(notificationCalls);
      calls.set(event.token, {
        appId: Model.notificationAppId(event.desktopEntry, event.appName, DesktopEntries.applications.values),
        replacesId: event.replacesId
      });
      while (calls.size > 512)
        calls.delete(calls.keys().next().value);
      notificationCalls = calls;
      return;
    }
    if (event.type === "notify-reply" || event.type === "notify-result") {
      const calls = new Map(notificationCalls);
      const call = calls.get(event.token);
      calls.delete(event.token);
      notificationCalls = calls;
      if (!call)
        return;
      const notifications = new Map(notificationEntries);
      const notificationId = String(event.notificationId);
      if (call.replacesId && String(call.replacesId) !== notificationId)
        notifications.delete(String(call.replacesId));
      if (call.appId)
        notifications.set(notificationId, call.appId);
      else
        notifications.delete(notificationId);
      while (notifications.size > 256)
        notifications.delete(notifications.keys().next().value);
      notificationEntries = notifications;
      return;
    }
    if (event.type === "closed") {
      const notifications = new Map(notificationEntries);
      if (notifications.delete(String(event.notificationId)))
        notificationEntries = notifications;
    }
  }

  function clearNotificationFallback(appId) {
    const notifications = Model.clearNotificationApp(notificationEntries, appId);
    if (notifications !== notificationEntries)
      notificationEntries = notifications;
  }

  function clearFocusedNotificationFallback() {
    const focused = Hyprland.activeToplevel?.wayland;
    const app = groupedApps.find(candidate => candidate.windows.includes(focused));
    if (app?.entry)
      clearNotificationFallback(app.entry.id);
  }

  Component {
    id: previewImage
    Image { visible: false }
  }

  Process {
    id: notificationMonitor
    command: ["python3", Quickshell.env("HOME")
      + "/.config/omarchy/plugins/vladcraft228.prychal-dock/badge-monitor.py"]
    stdout: SplitParser { onRead: line => root.handleMonitorLine(line) }
    stderr: SplitParser { onRead: line => console.warn(line) }
    onExited: (exitCode, exitStatus) => {
      monitorRestart.interval = root.monitorBackoffMs;
      root.monitorBackoffMs = Math.min(30000, root.monitorBackoffMs * 2);
      monitorRestart.restart();
      console.warn("Prychal Dock: D-Bus badge monitor exited", exitCode, exitStatus);
    }
    onStarted: root.monitorBackoffMs = 1000
  }

  Timer {
    id: monitorRestart
    repeat: false
    onTriggered: notificationMonitor.running = true
  }

  Component.onCompleted: notificationMonitor.running = true
  Component.onDestruction: monitorRestart.stop()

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
    const switcherWasEnabled = committedPreferences.switcherEnabled;
    let parsed;
    try {
      parsed = JSON.parse(text);
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed))
        throw new Error("preferences must be a JSON object");
    } catch (error) {
      console.warn("Prychal Dock: invalid preferences; leaving the file unchanged", error);
      Quickshell.execDetached(["omarchy-notification-send", "--app-name", "Prychal Dock",
        "Invalid dock settings", "prychal-dock.json is invalid. Fix or remove it to restore saved dock settings."]);
      committedPreferences = Model.settings({}, initialPins());
      settingsReady = true;
      if (switcherWasEnabled)
        switcher.cancel();
      synchronizeSwitcherBindings();
      return false;
    }
    committedPreferences = Model.settings(parsed, initialPins());
    settingsReady = true;
    if (switcherWasEnabled && !committedPreferences.switcherEnabled)
      switcher.cancel();
    synchronizeSwitcherBindings();
    return true;
  }

  function save(values) {
    if (!settingsReady)
      return;
    const switcherWasEnabled = committedPreferences.switcherEnabled;
    committedPreferences = Model.settings(Object.assign({}, committedPreferences, values), []);
    clearPreview();
    settingsSave.restart();
    if (switcherWasEnabled !== committedPreferences.switcherEnabled) {
      if (!committedPreferences.switcherEnabled)
        switcher.cancel();
      synchronizeSwitcherBindings();
    }
  }

  function applySwitcherBindings() {
    const path = decodeURIComponent(String(Qt.resolvedUrl("switcher-bindings.lua"))
      .replace(/^file:\/\//, ""));
    const expression = "dofile(" + JSON.stringify(path) + ")";
    runSwitcherBindingCommand(["hyprctl", "eval", expression]);
  }

  function runSwitcherBindingCommand(command) {
    Model.startSwitcherBindingProcess(root, switcherBindings, staleSwitcherBindings, command);
  }

  function synchronizeSwitcherBindings() {
    if (!settingsReady)
      return;
    if (committedPreferences.switcherEnabled) {
      applySwitcherBindings();
      return;
    }
    Model.startSwitcherBindingProcess(root, staleSwitcherBindings, switcherBindings,
      ["hyprctl", "binds", "-j"]);
  }

  function reloadHyprlandBindings() {
    runSwitcherBindingCommand(["hyprctl", "reload"]);
  }

  function switcherBindingError(message) {
    console.warn("Prychal Dock: could not update Alt+Tab bindings", message);
    Quickshell.execDetached(["omarchy-notification-send", "--app-name", "Prychal Dock",
      "Could not update Alt+Tab bindings", String(message)]);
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
    return clientsByToplevel.get(window) || null;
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

  function restoreAll() {
    const addresses = Hyprland.toplevels.values
      .filter(client => client.workspace && client.workspace.name === "special:minimized")
      .map(client => client.address);
    const command = Model.restoreAllCommand(addresses);
    if (command)
      Hyprland.dispatch(command);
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
    id: ensureDockMinimizeState
    running: true
    command: ["bash", "-c", "if [ \"$(omarchy-dock visibility 2>/dev/null)\" = \"off\" ]; then omarchy-dock visibility hidden; fi"]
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
    if (entry && !committedPreferences.pins.includes(entry.id)) {
      const key = Model.normalizeId(entry.id);
      if (!sessionOrder.includes(key))
        sessionOrder = sessionOrder.concat(key);
      save({pins: committedPreferences.pins.concat(entry.id)});
    }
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
  function toggleNativeApps() {
    return nativeAppsBridge.toggle();
  }

  function toggleSeparatorBefore(key) {
    const seps = committedPreferences.separators || [];
    const next = seps.includes(key) ? seps.filter(x => x !== key) : seps.concat(key);
    save({separators: next});
  }
  function toggleSeparatorAfter(key) {
    // store as "after:<key>"
    const token = "after:" + key;
    const seps = committedPreferences.separators || [];
    const next = seps.includes(token) ? seps.filter(x => x !== token) : seps.concat(token);
    save({separators: next});
  }
  function toggleAppPin(entry) {
    if (!settingsReady || !entry)
      return;
    const pins = committedPreferences.pins;
    const nextPins = pins.includes(entry.id) ? pins.filter(id => id !== entry.id) : pins.concat(entry.id);
    // Keep pinned apps in their saved order instead of appending them after running apps.
    if (!pins.includes(entry.id)) {
      const key = Model.normalizeId(entry.id);
      if (!sessionOrder.includes(key))
        sessionOrder = sessionOrder.concat(key);
    } else {
      const removedKey = Model.normalizeId(entry.id);
      sessionOrder = sessionOrder.filter(key => key !== removedKey);
      const nextSeps = (committedPreferences.separators || []).filter(
        s => s !== removedKey && s !== "after:" + removedKey
      );
      save({pins: nextPins, separators: nextSeps});
      return;
    }
    save({pins: nextPins});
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

  function cycleAppWindow(app, direction, monitorId) {
    if (!app || app.windows.length < 2)
      return;
    const focused = Hyprland.activeToplevel?.wayland;
    const window = Model.nextWindow(app.windows, focused, direction);
    if (window)
      activate(window, monitorId, false);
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
    const start = {
      serial,
      windows: apps.find(app => app.key === key)?.windows || [],
      expires: Date.now() + Model.timings.launchTimeoutMs
    };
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
    pending.set(key, Object.assign({}, active, {
      failure: {name, detail, due: Date.now() + Model.timings.launchFailureGraceMs}
    }));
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
    const client = clientFor(window);
    if (client)
      urgentAddresses = Model.updateUrgentAddresses(urgentAddresses, client.address, false);
  }

  function appUrgent(app) {
    return !!app && app.windows.some(window => {
      const client = clientFor(window);
      return client && Model.isUrgent(urgentAddresses, client.address);
    });
  }

  function iconFor(app) {
    if (!app)
      return Quickshell.iconPath("application-x-executable", "application-x-executable");
    if (app.settings)
      return Qt.resolvedUrl("prychal-dock.svg");
    const entry = app.entry || app;
    return selectedIcons.iconPath(entry.icon || "application-x-executable");
  }

  function refreshAppVersions() {
    packageVersions.refresh();
  }

  function appVersion(entry) {
    return packageVersions.version(entry);
  }

  SelectedAppIcons { id: selectedIcons }
  AppVersions { id: packageVersions; omarchyPath: root.omarchyPath }

  Process {
    id: switcherBindings
    stdout: SplitParser { onRead: line => root.switcherBindingOutput += line + "\n" }
    stderr: SplitParser { onRead: line => console.warn("Prychal Dock switcher:", line) }
    onExited: (exitCode, exitStatus) => {
      const response = root.switcherBindingOutput.trim();
      if (exitCode !== 0 || exitStatus !== 0 || (response && response !== "ok"))
        Qt.callLater(() => root.switcherBindingError(
          response || "Hyprland returned exit code " + exitCode + "."));
      Model.deferSwitcherBindingSync(root, callback => Qt.callLater(callback));
    }
  }

  Process {
    id: staleSwitcherBindings
    stdout: SplitParser { onRead: line => root.switcherBindingOutput += line + "\n" }
    stderr: SplitParser { onRead: line => console.warn("Prychal Dock switcher:", line) }
    onExited: (exitCode, exitStatus) => {
      if (root.switcherBindingSyncPending) {
        Model.deferSwitcherBindingSync(root, callback => Qt.callLater(callback));
        return;
      }
      if (exitCode !== 0 || exitStatus !== 0) {
        Qt.callLater(() => root.switcherBindingError(
          "Could not inspect current Hyprland bindings."));
        return;
      }
      let bindings;
      try {
        bindings = JSON.parse(root.switcherBindingOutput);
      } catch (error) {
        Qt.callLater(() => root.switcherBindingError(
          "Hyprland returned invalid binding data."));
        return;
      }
      if (!Array.isArray(bindings)) {
        Qt.callLater(() => root.switcherBindingError(
          "Hyprland returned an unexpected binding list."));
        return;
      }
      const staleBindingsFound = bindings.some(binding =>
        String(binding.description || "").startsWith("Prychal Dock switcher:"));
      Model.deferSwitcherBindingResolution(root, staleBindingsFound,
        callback => Qt.callLater(callback));
    }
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
    function restoreAll(): void { root.restoreAll(); }
    function reveal(): void {
      const monitor = Hyprland.focusedMonitor;
      const panel = dockPanels.instances.find(item => item.monitor === monitor)
        || dockPanels.instances[0];
      if (panel)
        panel.reveal();
    }
    function nativeApps(): void {
      if (!root.toggleNativeApps())
        root.toggleApps();
    }
    function info(): string {
      const version = settingsWindow.aboutVersion || "unavailable";
      return JSON.stringify({
        version,
        captionVersion: version,
        layoutVersion: version,
        windowInterfaceVersion: appsWindow.title === "Prychal Dock Apps" ? version : "unavailable",
        interfaceVersion: appsWindow.tileInterface ? version : "unavailable",
        settingsVersion: settingsWindow.keyboardSettings ? version : "unavailable"
      });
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
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      if (root.ownSettingsWrite && text() === root.ownSettingsWrite) {
        root.ownSettingsWrite = "";
        return;
      }
      settingsSave.stop();
      root.ownSettingsWrite = "";
      root.loadPreferences(text());
    }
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

  Timer {
    id: settingsSave
    interval: Model.timings.settingsSaveMs
    onTriggered: {
      root.ownSettingsWrite = JSON.stringify(root.committedPreferences, null, 2) + "\n";
      settingsFile.setText(root.ownSettingsWrite);
    }
  }

  Connections {
    target: Hyprland
    function onActiveToplevelChanged() {
      root.rememberFocus();
      root.clearFocusedNotificationFallback();
    }
    function onRawEvent(event) {
      if (event.name === "urgent")
        root.urgentAddresses = Model.updateUrgentAddresses(root.urgentAddresses, event.data, true);
      else if (event.name === "activewindowv2")
        root.urgentAddresses = Model.updateUrgentAddresses(root.urgentAddresses,
          String(event.data || "").split(",")[0], false);
      if (event.name === "custom" && root.committedPreferences.switcherEnabled) {
        if (event.data === "prychal.switch.next")
          switcher.step(1);
        else if (event.data === "prychal.switch.previous")
          switcher.step(-1);
        else if (event.data === "prychal.switch.commit")
          switcher.commit();
      }
      if (event.name === "configreloaded" && root.committedPreferences.switcherEnabled)
        root.applySwitcherBindings();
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

  NativeAppsBridge {
    id: nativeAppsBridge
    dock: root
    panels: dockPanels.instances
    omarchyPath: root.omarchyPath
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
