const test = require("node:test");
const assert = require("node:assert/strict");
const Model = require("../DockModel.js");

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

test("switcher layout setting defaults old settings to carousel", () => {
  assert.equal(Model.settings({}, []).switcherLayout, "carousel");
  assert.equal(Model.settings({switcherLayout: "grid"}, []).switcherLayout, "grid");
  assert.equal(Model.settings({switcherLayout: "unknown"}, []).switcherLayout, "carousel");
});

test("grid switcher navigation moves by column and wraps", () => {
  assert.equal(Model.switcherStep(-1, 8, 1, 3, false), 0);
  assert.equal(Model.switcherStep(2, 8, 1, 3, false), 3);
  assert.equal(Model.switcherStep(2, 8, 1, 3, true), 5);
  assert.equal(Model.switcherStep(5, 8, 1, 3, true), 0);
  assert.equal(Model.switcherStep(0, 8, -1, 3, true), 5);
  assert.equal(Model.switcherStep(0, 0, 1, 3, true), -1);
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
