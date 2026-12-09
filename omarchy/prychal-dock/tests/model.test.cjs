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
