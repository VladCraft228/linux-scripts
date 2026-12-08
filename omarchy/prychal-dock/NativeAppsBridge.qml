import QtQuick
import Quickshell

Item {
  id: bridge

  required property var dock
  required property var panels
  required property string omarchyPath
  property var grid: null
  property bool triedLoading: false

  function createOmarchyComponent(path, properties) {
    const component = Qt.createComponent(
      Qt.resolvedUrl(omarchyPath + "/shell/" + path), Component.PreferSynchronous);
    const instance = component.status === Component.Ready ? component.createObject(dock, properties) : null;
    if (!instance)
      console.warn("Prychal Dock: could not load Omarchy Apps:", path, component.errorString());
    return instance;
  }

  function load() {
    triedLoading = true;
    const library = createOmarchyComponent("services/AppLibrary.qml", {omarchyPath});
    if (!library)
      return;
    if (typeof library.sortedEntries !== "function" || typeof library.launch !== "function") {
      library.destroy();
      console.warn("Prychal Dock: Omarchy AppLibrary API is incompatible");
      return;
    }

    const instance = createOmarchyComponent("plugins/dock/AppGrid.qml", {
      appLibrary: library,
      dock: gridDock
    });
    if (instance && typeof instance.toggle === "function" && instance.appLibrary === library) {
      grid = instance;
      return;
    }
    if (instance)
      instance.destroy();
    library.destroy();
    console.warn("Prychal Dock: Omarchy Apps grid API is incompatible");
  }

  function toggle() {
    if (!triedLoading)
      load();
    if (!grid)
      return false;
    grid.toggle();
    return true;
  }

  QtObject {
    id: gridDock

    function isPinned(id) {
      return bridge.dock.committedPreferences.pins.includes(id);
    }

    function setPinned(id, pinned) {
      if (!bridge.dock.settingsReady)
        return;
      if (pinned)
        bridge.dock.pinEntry(DesktopEntries.byId(id));
      else
        bridge.dock.save({
          pins: bridge.dock.committedPreferences.pins.filter(pin => pin !== id)
        });
    }

    function launchEntry(entry) {
      if (entry && bridge.grid)
        bridge.grid.appLibrary.launch(entry.id, entry.name);
    }

    function moveExternalDrag(screen, x, y) {
      for (const panel of bridge.panels) {
        if (panel.screen === screen)
          panel.updateGridDrag(x, y);
        else
          panel.clearGridDrag();
      }
    }

    function dropExternalDrag(screen, x, y, id) {
      const entry = DesktopEntries.byId(id);
      if (entry && bridge.dock.settingsReady) {
        for (const panel of bridge.panels) {
          if (panel.screen !== screen)
            continue;
          const index = panel.updateGridDrag(x, y);
          if (index >= 0)
            bridge.dock.pinDropped([entry.id], bridge.dock.apps[index]?.key || "");
          break;
        }
      }
      endExternalDrag();
    }

    function endExternalDrag() {
      for (const panel of bridge.panels)
        panel.clearGridDrag();
    }
  }
}
