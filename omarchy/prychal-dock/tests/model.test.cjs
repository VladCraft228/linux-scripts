const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const Model = require("../DockModel.js");

function deferredQueue() {
  const callbacks = [];
  return {
    callLater: callback => callbacks.push(callback),
    flush: () => callbacks.splice(0).forEach(callback => callback()),
    get length() { return callbacks.length; }
  };
}

test("keyed windows retain their toplevel as stable identity", () => {
  const first = {};
  const second = {};

  assert.deepEqual(Model.keyedWindows([first, second]), [
    {key: first, window: first},
    {key: second, window: second}
  ]);
});

test("client map resolves each Wayland toplevel without scanning", () => {
  const first = {};
  const second = {};
  const clients = [{wayland: first}, {wayland: null}, {wayland: second}];
  const mapped = Model.clientMap(clients);

  assert.equal(mapped.size, 2);
  assert.equal(mapped.get(first), clients[0]);
  assert.equal(mapped.get(second), clients[2]);
});

test("switcher entries are keyed by window and preserve recent ordering", () => {
  const first = {};
  const second = {};
  const app = {windows: [first, second]};

  assert.deepEqual(Model.switcherEntries([app], [second], null), [
    {key: second, app, window: second},
    {key: first, app, window: first}
  ]);
});

test("window cycling wraps and chooses an endpoint when current window is elsewhere", () => {
  const windows = [{}, {}, {}];

  assert.equal(Model.nextWindow(windows, windows[0], 1), windows[1]);
  assert.equal(Model.nextWindow(windows, windows[0], -1), windows[2]);
  assert.equal(Model.nextWindow(windows, {}, 1), windows[0]);
  assert.equal(Model.nextWindow(windows, {}, -1), windows[2]);
  assert.equal(Model.nextWindow([], null, 1), null);
});

test("application icons scale down uniformly while preserving their aspect ratio", () => {
  assert.equal(Model.appIconDisplaySize(44), 37);
  assert.equal(Model.appIconDisplaySize(37), 31);
  assert.equal(Model.appIconDisplaySize(20), 17);
});

test("switcher layout setting defaults old settings to carousel", () => {
  assert.equal(Model.settings({}, []).switcherLayout, "carousel");
  assert.equal(Model.settings({switcherLayout: "grid"}, []).switcherLayout, "grid");
  assert.equal(Model.settings({switcherLayout: "unknown"}, []).switcherLayout, "carousel");
  assert.equal(Model.settings({}, []).switcherEnabled, false);
  assert.equal(Model.settings({switcherEnabled: true}, []).switcherEnabled, true);
  assert.equal(Model.settings({switcherEnabled: 1}, []).switcherEnabled, false);
  assert.equal(Model.settings({}, []).unreadBadges, true);
  assert.equal(Model.settings({}, []).attentionDots, true);
  assert.equal(Model.settings({}, []).countOtherApps, true);
});

test("end padding and indicator gap normalize independently", () => {
  assert.equal(Model.settings({}, []).endPadding, 0);
  assert.equal(Model.settings({borderPadding: 8}, []).endPadding, 0);
  assert.equal(Model.settings({}, []).borderPadding, 0);
  assert.equal(Model.settings({}, []).innerPadding, 0);
  assert.equal(Model.settings({borderPadding: 8}, []).innerPadding, 0);
  assert.equal(Model.settings({}, []).hoverPadding, 7);
  assert.equal(Model.settings({iconSize: 64}, []).hoverPadding, 10);
  assert.equal(Model.settings({}, []).indicatorGap, 3);
  assert.equal(Model.settings({borderPadding: -2}, []).borderPadding, 0);
  assert.equal(Model.settings({borderPadding: 30}, []).borderPadding, 24);
  assert.equal(Model.settings({indicatorGap: -2}, []).indicatorGap, 0);
  assert.equal(Model.settings({indicatorGap: 30}, []).indicatorGap, 20);
});

test("border padding and indicator gap affect cross-axis thickness, not end padding", () => {
  const baseThickness = Model.dockBaseThickness(44, 4, 3, "pill");
  assert.equal(baseThickness, 64);
  assert.equal(Model.dockBaseThickness(44, 5, 3, "pill"), baseThickness + 2);
  assert.equal(Model.dockBaseThickness(44, 4, 4, "pill"), baseThickness + 1);
  assert.equal(Model.dockBaseThickness(44, 4, 3, "pill", 10), baseThickness + 10);
  assert.equal(Model.dockBaseThickness(44, 4, 3, "hidden"), 54);
  assert.equal(Model.dockIndicatorClearance("hidden", 10), 0);
  assert.equal(Model.dockIndicatorClearance("dot", 3), 10);
  assert.equal(Model.indicatorThickness("pill", true), 4);
  assert.equal(Model.indicatorThickness("line", false), 2);
  assert.equal(Model.indicatorThickness("dot", false), 5);
  assert.equal(Model.indicatorThickness("dot", true), 7);
  assert.equal(Model.indicatorThickness("hidden", true), 0);
});

test("shelf base thickness applies hover clearance and inner-side padding independently", () => {
  const configuredIconSize = 64;
  const renderedIconSize = Model.appIconDisplaySize(configuredIconSize);
  const clearance = Model.dockIndicatorClearance("pill", 7);

  assert.equal(renderedIconSize, 54);
  const hoverPadding = Model.settings({iconSize: configuredIconSize}, []).hoverPadding;
  const baseThickness = Model.dockBaseThickness(renderedIconSize, 0, 7, "pill", 0, hoverPadding);
  assert.equal(hoverPadding, configuredIconSize - renderedIconSize);
  assert.equal(baseThickness, configuredIconSize + clearance + 2);
  assert.equal(Model.dockBaseThickness(renderedIconSize, 0, 7, "pill", 8, hoverPadding), baseThickness + 8);
});

test("end padding adjusts only the dock's long-axis length", () => {
  const length = Model.dockLength(1920, 5, 53, 8, 4);
  assert.equal(length, 291);
  assert.equal(Model.dockLength(1920, 5, 53, 9, 4), length);
  assert.equal(Model.dockLength(1920, 5, 53, 8, 5), length + 2);
});

test("reserved thickness preserves indicator clearance on every dock edge", () => {
  const borderPadding = 16;
  const indicatorGap = 3;
  const baseThickness = Model.dockBaseThickness(44, borderPadding, indicatorGap, "pill");
  const indicatorClearance = 7 + indicatorGap;
  const reserved = Model.reservedDockThickness(44, 55,
    borderPadding + indicatorClearance, 9, baseThickness);
  for (const side of ["bottom", "top", "left", "right"]) {
    const rect = Model.edgeRect(side, 1920, 1080, 400, reserved, 0);
    assert.equal(side === "left" || side === "right" ? rect.width : rect.height, reserved);
  }
});

test("grid switcher navigation moves by column and wraps", () => {
  assert.equal(Model.switcherStep(-1, 8, 1, 3, false), 0);
  assert.equal(Model.switcherStep(2, 8, 1, 3, false), 3);
  assert.equal(Model.switcherStep(2, 8, 1, 3, true), 5);
  assert.equal(Model.switcherStep(5, 8, 1, 3, true), 7);
  assert.equal(Model.switcherStep(7, 8, 1, 3, true), 1);
  assert.equal(Model.switcherStep(0, 8, -1, 3, true), 6);
  assert.equal(Model.switcherStep(0, 8, -1, 3, false), 7);
  assert.equal(Model.switcherStep(0, 0, 1, 3, true), -1);
});

test("switcher navigation wraps in both directions and closes onto the next entry", () => {
  assert.equal(Model.switcherStep(2, 3, 1, 3, false), 0);
  assert.equal(Model.switcherStep(0, 3, -1, 3, false), 2);
  assert.equal(Model.switcherCloseSelection(0, 3), 1);
  assert.equal(Model.switcherCloseSelection(2, 3), 0);
  assert.equal(Model.switcherCloseSelection(0, 1), -1);
});

test("switcher removes closed windows and retains or repairs the selected entry", () => {
  const first = {};
  const second = {};
  const third = {};
  const entries = [first, second, third].map(window => ({key: window, window}));

  assert.deepEqual(Model.reconcileSwitcherEntries(entries, 1, new Set([first, third])), {
    entries: [entries[0], entries[2]],
    selected: 1
  });
  assert.deepEqual(Model.reconcileSwitcherEntries(entries, 1, new Set([first, second, third])), {
    entries,
    selected: 1
  });
  assert.deepEqual(Model.reconcileSwitcherEntries(entries, 1, new Set()), {
    entries: [],
    selected: -1
  });
});

test("pending binding sync defers until exit and observes ON to OFF changes", () => {
  const deferred = deferredQueue();
  const calls = [];
  const root = {
    switcherBindingSyncPending: true,
    committedPreferences: {switcherEnabled: true},
    processRunning: true,
    synchronizeSwitcherBindings() {
      assert.equal(this.processRunning, false);
      calls.push(this.committedPreferences.switcherEnabled ? "apply" : "inspect");
    }
  };

  assert.equal(Model.deferSwitcherBindingSync(root, deferred.callLater), true);
  assert.equal(root.switcherBindingSyncPending, false);
  assert.equal(deferred.length, 1);
  root.processRunning = false;
  root.committedPreferences.switcherEnabled = false;
  deferred.flush();

  assert.deepEqual(calls, ["inspect"]);
});

test("pending binding sync defers until exit and observes OFF to ON changes", () => {
  const deferred = deferredQueue();
  const calls = [];
  const root = {
    switcherBindingSyncPending: true,
    committedPreferences: {switcherEnabled: false},
    processRunning: true,
    synchronizeSwitcherBindings() {
      assert.equal(this.processRunning, false);
      calls.push(this.committedPreferences.switcherEnabled ? "apply" : "inspect");
    }
  };

  assert.equal(Model.deferSwitcherBindingSync(root, deferred.callLater), true);
  root.processRunning = false;
  root.committedPreferences.switcherEnabled = true;
  deferred.flush();

  assert.deepEqual(calls, ["apply"]);
});

test("pending sync is retried when another process starts before the deferred callback", () => {
  const deferred = deferredQueue();
  const makeProcess = () => ({
    running: false,
    commands: [],
    exec(command) {
      this.commands.push(command);
      this.running = true;
    }
  });
  const switcherBindings = makeProcess();
  const staleSwitcherBindings = makeProcess();
  const root = {
    switcherBindingSyncPending: true,
    switcherBindingOutput: "previous output",
    synchronizeSwitcherBindings() {
      Model.startSwitcherBindingProcess(this, switcherBindings, staleSwitcherBindings, ["apply"]);
    }
  };

  Model.deferSwitcherBindingSync(root, deferred.callLater);
  staleSwitcherBindings.running = true;
  deferred.flush();

  assert.equal(root.switcherBindingSyncPending, true);
  assert.deepEqual(switcherBindings.commands, []);

  staleSwitcherBindings.running = false;
  assert.equal(Model.deferSwitcherBindingSync(root, deferred.callLater), true);
  assert.equal(root.switcherBindingSyncPending, false);
  deferred.flush();

  assert.deepEqual(switcherBindings.commands, [["apply"]]);
  assert.equal(root.switcherBindingSyncPending, false);
});

test("stale binding resolution defers cleanup and rechecks the latest preference", () => {
  const deferred = deferredQueue();
  const calls = [];
  const root = {
    committedPreferences: {switcherEnabled: true},
    applySwitcherBindings: () => calls.push("apply"),
    reloadHyprlandBindings: () => calls.push("reload")
  };

  Model.deferSwitcherBindingResolution(root, true, deferred.callLater);
  root.committedPreferences.switcherEnabled = false;
  assert.deepEqual(calls, []);
  deferred.flush();

  assert.deepEqual(calls, ["reload"]);
});

test("disabled startup defers reload when stale Prychal bindings are found", () => {
  const deferred = deferredQueue();
  const calls = [];
  const root = {
    committedPreferences: {switcherEnabled: false},
    applySwitcherBindings: () => calls.push("apply"),
    reloadHyprlandBindings: () => calls.push("reload")
  };

  Model.deferSwitcherBindingResolution(root, true, deferred.callLater);
  assert.deepEqual(calls, []);
  deferred.flush();

  assert.deepEqual(calls, ["reload"]);
});

test("both switcher Process handlers use deferred lifecycle helpers", () => {
  const source = fs.readFileSync(require.resolve("../Dock.qml"), "utf8");
  assert.equal((source.match(/Model\.deferSwitcherBindingSync\(root,/g) || []).length, 2);
  assert.equal((source.match(/Model\.deferSwitcherBindingResolution\(root,/g) || []).length, 1);
  assert.equal((source.match(/Model\.startSwitcherBindingProcess\(root,/g) || []).length, 2);
  assert.doesNotMatch(source, /(?:switcherBindings|staleSwitcherBindings)\.exec\(/);
});

test("LauncherEntry JSON updates retain partial values and normalize Telegram IDs", () => {
  const first = JSON.stringify({
    type: "signal",
    sender: ":1.42",
    interface: "com.canonical.Unity.LauncherEntry",
    member: "Update",
    body: ["application://org.telegram.desktop.desktop", {
      count: 7,
      "count-visible": true,
      urgent: false
    }]
  });
  let records = Model.updateLauncherEntries(new Map(), first);
  assert.deepEqual(Model.launcherBadge(records, "org.telegram.desktop"), {
    hasCount: true, count: 7, urgent: false
  });

  records = Model.updateLauncherEntries(records, JSON.stringify({
    type: "signal",
    sender: ":1.42",
    interface: "com.canonical.Unity.LauncherEntry",
    member: "Update",
    body: ["application://org.telegram.desktop.desktop", {urgent: true}]
  }));
  assert.deepEqual(Model.launcherBadge(records, "org.telegram.desktop"), {
    hasCount: true, count: 7, urgent: true
  });
});

test("badge helper events parse normalized IDs and sender removal", () => {
  let records = Model.updateLauncherEntries(new Map(), JSON.stringify({
    type: "launcher",
    sender: ":1.42",
    appId: "application://org.telegram.desktop.desktop",
    count: 7,
    countVisible: true,
    urgent: false
  }));
  assert.deepEqual(Model.launcherBadge(records, ["org.telegram.desktop"]), {
    hasCount: true, count: 7, urgent: false
  });
  records = Model.updateLauncherEntries(records, JSON.stringify({
    type: "gone", sender: ":1.42"
  }));
  assert.equal(records.size, 0);

  assert.deepEqual(Model.parseNotificationEvent(JSON.stringify({
    type: "notify",
    appName: "Telegram",
    desktopEntry: "telegram-desktop.desktop",
    serial: 12,
    replacesId: 3
  })), {
    type: "notify",
    token: "12",
    serial: 12,
    replacesId: 3,
    appName: "Telegram",
    desktopEntry: "telegram-desktop.desktop"
  });
  assert.equal(Model.updateLauncherEntries(records, JSON.stringify({
    type: "notify", appName: "Telegram", desktopEntry: "org.telegram.desktop"
  })), records);
  assert.equal(Model.parseNotificationEvent(JSON.stringify({
    type: "launcher", sender: ":1.42", appId: "org.telegram.desktop"
  })), null);
});

test("launcher application IDs strip one desktop suffix and match desktop and window aliases", () => {
  assert.equal(Model.normalizeLauncherAppId(
    "application://org.telegram.desktop.desktop"), "org.telegram.desktop");
  assert.equal(Model.normalizeLauncherAppId("telegram-desktop.desktop"), "telegram-desktop");

  const app = {
    key: "org.telegram.desktop",
    entry: {id: "telegram-desktop.desktop", startupWMClass: "TelegramDesktop"},
    windows: [{appId: "org.telegram.desktop", class: "TelegramDesktop"}]
  };
  for (const id of ["org.telegram.desktop", "telegram-desktop", "TelegramDesktop"]) {
    assert.equal(Model.appMatchesLauncherId(id, app), true);
  }
  assert.equal(Model.appMatchesLauncherId("org.unrelated.App", app), false);
  assert.deepEqual(Model.launcherMatchIds(app), [
    "org.telegram.desktop", "org.telegram", "telegram-desktop.desktop",
    "telegram-desktop", "telegramdesktop"
  ]);
});

test("LauncherEntry records are removed when their D-Bus sender disappears", () => {
  let records = Model.updateLauncherEntries(new Map(), JSON.stringify({
    type: "signal",
    sender: ":1.42",
    interface: "com.canonical.Unity.LauncherEntry",
    member: "Update",
    body: ["application://org.example.App", {count: 2, "count-visible": true}]
  }));
  records = Model.updateLauncherEntries(records, JSON.stringify({
    type: "signal",
    sender: "org.freedesktop.DBus",
    interface: "org.freedesktop.DBus",
    member: "NameOwnerChanged",
    body: ["org.example.Service", ":1.42", ""]
  }));
  assert.equal(records.size, 0);
});

test("notification monitor parses Notify, reply, and close events without owning the service", () => {
  const request = Model.parseNotificationEvent(JSON.stringify({
    type: "method_call",
    sender: ":1.8",
    cookie: 55,
    interface: "org.freedesktop.Notifications",
    member: "Notify",
    body: ["Browser", 0, "", "New message", "", [], {
      "desktop-entry": {type: "s", data: "org.telegram.desktop.desktop"}
    }, 5000]
  }));
  assert.deepEqual(request, {
    type: "notify",
    token: ":1.8:55",
    sender: ":1.8",
    cookie: 55,
    replacesId: 0,
    appName: "Browser",
    desktopEntry: "org.telegram.desktop.desktop"
  });
  assert.equal(Model.notificationAppId(request.desktopEntry, request.appName, [
    {id: "org.telegram.desktop", name: "Telegram"},
    {id: "org.example.browser", name: "Browser"}
  ]), "org.telegram.desktop");
  assert.deepEqual(Model.parseNotificationEvent(JSON.stringify({
    type: "method_return", destination: ":1.8", reply_cookie: 55, body: [81]
  })), {type: "notify-reply", token: ":1.8:55", notificationId: 81});
  assert.deepEqual(Model.parseNotificationEvent(JSON.stringify({
    type: "signal",
    interface: "org.freedesktop.Notifications",
    member: "NotificationClosed",
    body: [81, 2]
  })), {type: "closed", notificationId: 81});
});

test("notification counts can be cleared by app and desktop-entry hints take precedence", () => {
  const entries = [
    {id: "org.telegram.desktop", name: "Browser"},
    {id: "org.example.browser", name: "Browser"}
  ];
  assert.equal(Model.notificationAppId("org.telegram.desktop.desktop", "Browser", entries),
    "org.telegram.desktop");
  const notifications = new Map([["1", "org.telegram.desktop"], ["2", "org.telegram.desktop"], ["3", "org.example.browser"]]);
  assert.deepEqual([...Model.notificationCounts(notifications)], [
    ["org.telegram.desktop", 2], ["org.example.browser", 1]
  ]);
  assert.deepEqual([...Model.clearNotificationApp(notifications, "org.telegram.desktop")], [
    ["3", "org.example.browser"]
  ]);
});

test("app picker searches generic name, keywords, and comment", () => {
  const apps = [
    {id: "org.firefox", name: "Browser", genericName: "Web Browser"},
    {id: "org.editor", name: "Notes", keywords: ["firefox", "writing"]},
    {id: "org.mail", name: "Mail", comment: "Firefox account support"},
    {id: "org.hidden", name: "Firefox Hidden", noDisplay: true}
  ];

  assert.deepEqual(Model.matchingApps(apps, [], "web").map(app => app.id), ["org.firefox"]);
  assert.deepEqual(Model.matchingApps(apps, [], "writing").map(app => app.id), ["org.editor"]);
  assert.deepEqual(Model.matchingApps(apps, [], "account").map(app => app.id), ["org.mail"]);
});

test("app picker ranks field-prefix matches before substring matches", () => {
  const substring = {id: "org.first", name: "My Browser"};
  const prefix = {id: "org.second", name: "Browser"};

  assert.deepEqual(Model.matchingApps([substring, prefix], [], "brow"), [prefix, substring]);
});

test("urgent addresses normalize prefixes and clear without mutating prior state", () => {
  const initial = new Set();
  const urgent = Model.updateUrgentAddresses(initial, "0xA1B2", true);

  assert.equal(Model.isUrgent(urgent, "a1b2"), true);
  assert.equal(Model.isUrgent(initial, "a1b2"), false);
  assert.equal(Model.isUrgent(Model.updateUrgentAddresses(urgent, "A1B2", false), "0xa1b2"), false);
  assert.equal(Model.updateUrgentAddresses(urgent, "not-an-address", true), urgent);
});

test("all-parked state requires at least one window and every window parked", () => {
  assert.equal(Model.allWindowsParked([], () => true), false);
  assert.equal(Model.allWindowsParked([1, 2], window => window === 1), false);
  assert.equal(Model.allWindowsParked([1, 2], () => true), true);
});

test("restore-all command validates addresses and preserves fullscreen restore tags", () => {
  assert.equal(Model.restoreAllCommand(["invalid"]), "");
  const command = Model.restoreAllCommand(["0x1a", "1a"]);

  assert.match(command, /special:minimized/);
  assert.match(command, /follow = false/);
  assert.match(command, /fullscreen_state/);
  assert.equal((command.match(/address:0x1a/g) || []).length, 1);
});

test("window click command raises target and lowers only unpinned floating siblings on same workspace for maximized windows", () => {
  assert.equal(Model.windowClickCommand("invalid", 0, false), "");
  const command = Model.windowClickCommand("0x1a", 1, false);

  assert.match(command, /alter_zorder\(\{ mode = "top", window = selector \}\)/);
  assert.match(command, /current\.fullscreen == 1 or \(parked and restoreInternal == 1\)/);
  assert.match(command, /not currentWs\.special/);
  assert.match(command, /for i = #all, 1, -1 do/);
  assert.match(command, /other\.workspace and other\.workspace\.id == currentWs\.id/);
  assert.match(command, /other\.floating and not other\.pinned/);
  assert.match(command, /alter_zorder\(\{ mode = "bottom", window = otherSel \}\)/);
});

test("separators normalize to string array", () => {
  assert.deepEqual(Model.settings({separators: ["a", 1, "b"]}, []).separators, ["a", "b"]);
  assert.deepEqual(Model.settings({}, []).separators, []);
});

test("partitionByPinned keeps pinned order and appends running apps", () => {
  const browser = {key: "browser", pinned: true, windows: []};
  const files = {key: "files", pinned: true, windows: []};
  const terminal = {key: "terminal", pinned: false, windows: []};

  assert.deepEqual(
    Model.partitionByPinned([files, terminal, browser]).map(app => app.key),
    ["files", "browser", "terminal"]
  );
});

test("partitionByPinned handles empty, all-pinned, and all-running input", () => {
  const pinned = {key: "a", pinned: true};
  const running = {key: "b", pinned: false};

  assert.deepEqual(Model.partitionByPinned([]), []);
  assert.deepEqual(Model.partitionByPinned([pinned]).map(app => app.key), ["a"]);
  assert.deepEqual(Model.partitionByPinned([running]).map(app => app.key), ["b"]);
});

test("partitionByPinned preserves grouping of multiple windowed applications", () => {
  const browser = {key: "browser", pinned: true, windows: ["w1", "w2"]};
  const files = {key: "files", pinned: true, windows: []};
  const terminal = {key: "terminal", pinned: false, windows: ["w3"]};
  const editor = {key: "editor", pinned: false, windows: ["w4", "w5"]};

  assert.deepEqual(
    Model.partitionByPinned([browser, terminal, files, editor]).map(app => app.key),
    ["browser", "files", "terminal", "editor"]
  );
});
