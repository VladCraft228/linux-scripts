# Prychal Dock for Omarchy

The Wayland edition of [Prychal Dock](../../common/prychal-dock/). Runs as an
Omarchy Quickshell service, follows the current shell colors, and uses the
active Omarchy icon set for applications. The dock, app picker and switcher
scale app icons to 85% of their frame while preserving their aspect ratio, so
fallback icons do not appear oversized or distorted. Icon-set changes appear
without restarting the shell. Targets Omarchy 4.6; Omarchy 4.5 compatibility
has not been verified.

## Requirements

- Omarchy 4.6, including its Quickshell `Hyprland` and `Wayland` modules.
- Python 3, `python-gobject` (PyGObject/Gio), `uwsm-app`, and `gtk-launch`.
  The Gio badge monitor falls back to `busctl` when PyGObject is unavailable.
- `desktop-file-utils` is optional and only needed to import standalone
  `.desktop` files by dropping them onto the dock.
- The titlebar override is optional and requires `hyprbars`. The built-in
  Alt+Tab switcher uses Omarchy's Hyprland Lua runtime.

The optional `nativeApps` IPC action loads Omarchy's built-in `AppLibrary.qml`
and `AppGrid.qml`. This compatibility adapter is isolated from the main dock
and falls back to Prychal's app grid if the installed Omarchy API differs.

## Install or update

From this directory, in your Omarchy session:

```sh
target="$HOME/.config/omarchy/plugins/vladcraft228.prychal-dock"
omarchy plugin validate . &&
mkdir -p -- "$target" &&
cp -- ./*.qml DockModel.js import-launchers.sh launch-desktop.py \
  badge-monitor.py hyprland-titlebars.lua switcher-bindings.lua manifest.json \
  prychal-dock.svg "$target/" &&
omarchy-shell shell rescanPlugins
```

The registry scan completes asynchronously. Once `omarchy plugin list` shows
`vladcraft228.prychal-dock`, disable the stock dock and enable Prychal (Prychal
automatically keeps `omarchy-dock visibility` at `hidden` when it was `off` so
window titlebar minimize buttons continue parking windows):

```sh
omarchy plugin disable omarchy.dock
omarchy plugin enable vladcraft228.prychal-dock && omarchy restart shell
```

## Use

- With Omarchy's stock dock disabled, **Apps** in the Omarchy menu and
  **Super+Alt+Space** open Prychal's application grid. Select a tile to launch
  the app. Right-click a tile to pin or unpin it. The **Pin an app** picker in
  settings uses the same grid and only lists apps you can add. Installed
  package versions appear below app names when Omarchy can resolve them. The
  package version scan is cached for five minutes per shell session.
- The stock grid remains available with
  `omarchy-shell vladcraft228.prychal-dock nativeApps`.
- To keep the dock visible and leave room for tiled windows, turn off
  **Auto-hide** and enable **Reserve screen space** in **Behavior**. Turning
  off Auto-hide also keeps the dock visible over fullscreen apps.
- **Reserve screen space** includes the edge offset and the maximum icon size
  during magnification or launch animation. Pop-up menus and previews still
  open over the workspace.
- If Omarchy adds a second titlebar to the Settings or Apps window, add this
  one line to `~/.config/hypr/looknfeel.lua`:
  `dofile(os.getenv("HOME") .. "/.config/omarchy/plugins/vladcraft228.prychal-dock/hyprland-titlebars.lua")`
- Left-click an icon to launch its app or bring a window forward. Clicking an
  active window parks it in Omarchy's `special:minimized` workspace. Click it
  again to restore it onto the workspace where you clicked the dock.
- Middle-click an app icon to launch another instance. Use the mouse wheel over
  an icon to cycle that app's windows. A small urgent dot marks apps asking for
  attention; apps whose windows are all parked use a hollow, dimmed indicator.
- Restore every parked window to the active workspace with
  `omarchy-shell vladcraft228.prychal-dock restoreAll`.
- Hover over an app to see its name. A numbered badge appears when it has two
  or more windows. An icon bounces while its app starts, until a new window
  appears or five seconds elapse. The dock shows the launcher's error or exit
  status in a desktop notification. Launcher stderr also goes to the shell log.
  UWSM launches installed desktop entries directly. Entries using D-Bus
  activation go through GTK. The launcher helper uses Python 3.
- A red pill at the icon's top-left shows an app's Unity LauncherEntry count,
  capped at `99+`. When an app publishes no count, the dock counts its active
  desktop notifications instead, matching the desktop-entry hint first and
  then the app name. Closing a notification or focusing one of the app's
  windows clears that fallback count. A published LauncherEntry count takes
  precedence; its urgent state appears as an amber dot when no count is shown.
  **Unread badges**, **Attention dots**, and **Count notifications for other
  apps** can be changed under **Indicators**. The notification fallback observes
  D-Bus traffic without replacing Omarchy's notification service. **Attention
  dots** controls both urgent-app markers and urgent-notification dots.
  The Gio helper requests `com.canonical.Unity` only when available, without
  replacing or queueing behind another owner. To inspect LauncherEntry updates
  independently, use:

  ```sh
  busctl --user status com.canonical.Unity
  busctl --user monitor --match "type='signal',interface='com.canonical.Unity.LauncherEntry',member='Update'"
  ```

  Set `PRYCHAL_DEBUG=1` in the shell environment before starting Quickshell to
  log badge updates and app-ID match failures.
- Hover over a running app for window cards. Each card activates or closes one
  window. Previews capture a frame through the compositor when available and
  crop to fill the card while preserving the window aspect ratio, and use the
  app icon otherwise. A translucent title strip and close button remain above
  the preview. To update visible cards continuously while
  the preview is open, enable **Live window previews** under **Behavior**.
  Up to 12 recent thumbnails stay in memory for windows the compositor can no
  longer capture. No screenshots are saved to disk.
- Right-click an icon to pin, unpin, add or remove separators before/after
  an icon, launch another window, run its desktop
  actions (such as opening a private browser window), or close its windows.
  Drag icons to reorder them. Pinned order is saved; running app order
  lasts until the app closes or the shell restarts. Drop outside the dock to
  cancel. Drop local `.desktop` files to pin them at the marked position.
  Importing standalone launchers requires `desktop-file-utils`; re-importing an
  edited launcher from the same path updates its existing dock entry. Hover
  over a running app while dragging an ordinary local file to bring its window
  forward.
- Right-click the dock background, click the pinned Settings icon, or select
  **Dock settings…** from an icon menu. **Panel** controls the screen edge,
  screen edge offset (0–32 px), dock padding (0–24 px, symmetrically applied on
  all sides while icon hover clearance is computed automatically), colors,
  transparency, border and corners.
  **Icons** controls icon size, spacing, magnification, app pinning, whether
  the **Dock Settings** icon is pinned on the dock, and separator styling
  (color, width, and opacity).
  **Neighbor magnification** sets the share of the hovered icon's zoom applied
  to its closest neighbors. **Behavior** controls previews, auto-hide timing,
  the switcher toggle and layout, and reset. **Indicators** controls
  running-app marker shape, the gap between each marker and its app icon, and
  active/running colors. Its **Notifications** section controls unread count
  badges, attention dots and whether notifications are counted for other apps.
- Enter a color as `#RRGGBB` or select **Theme** to use the shell color. Slider
  changes preview while dragging and save on release. **Reset settings…** keeps
  pinned apps and their order.
- On **Behavior**, choose **When a window overlaps** or **When workspace has
  windows** under auto-hide. The second option also hides the dock when tiled
  windows leave space beside the dock. Its screen edge reveals it temporarily.
  The dock starts sliding as soon as it detects an obstruction. The configured
  hide delay applies when you leave a dock revealed at its screen edge.
  Fullscreen hides the dock until the pointer reaches its screen edge. An
  auto-hidden dock can also be shown temporarily with
  `omarchy-shell vladcraft228.prychal-dock reveal`.

The app picker searches application names, generic names, desktop IDs,
keywords, and descriptions, with prefix matches shown first. Settings-file
edits made outside the dock reload automatically. Invalid JSON triggers a
desktop notification and leaves the existing file untouched.

Preferences and pins are stored in `~/.config/omarchy/prychal-dock.json`.

## Tests

The model tests use Node.js, the managed binding lifecycle uses Lua, and
launcher selection is tested with Python's standard library.

```sh
node --test tests/model.test.cjs &&
lua tests/switcher-bindings.test.lua &&
python3 -B -m unittest discover -s tests -p 'test_*.py'
```

## Alt+Tab window switcher

Enable **Enable Alt+Tab Window Switcher** in the **Behavior** section of Dock
Settings. It is off by default. Prychal registers the bindings automatically;
no user Hyprland configuration edit, command, or computer restart is needed.

- **Alt+Tab** opens the switcher and advances through windows in MRU order.
- **Alt+Shift+Tab** moves backwards. Releasing Alt activates the selection.
- **Escape** cancels without changing the active window.
- **Left/Right** move between cards; **Up/Down** move between grid rows.
- **Delete** closes the selected window. Clicking a card activates it
  immediately.

The switcher includes windows from other workspaces and windows parked in
`special:minimized`. A fullscreen window minimized through Prychal returns to
its previous fullscreen state. Under **Behavior**, **Switcher layout** selects
the horizontal carousel or grid. The grid scrolls when it has more than three
rows. Disabling the toggle reloads the current Hyprland configuration so its
original Alt+Tab bindings are restored; this is automatic and does not restart
the shell or computer. Only the two Alt+Tab combinations are overridden while
enabled, and the user's configuration is never edited. Users who previously
added the old manual Lua snippet should remove that legacy snippet once; it
would otherwise be reloaded as their own binding when the switcher is disabled.

The toggle requires the Omarchy 4.6 Hyprland Lua runtime. Existing Alt+Tab
user bindings are temporarily replaced while it is enabled. The dock's `info`
IPC method returns JSON with the release and component interface versions.

### Manual test checklist (Omarchy 4.6 + Hyprland)

1. With the setting off, verify Alt+Tab uses the desktop's original window
   cycling behavior.
2. Enable the switcher in **Dock Settings → Behavior**; test Alt+Tab, repeated
   presses, Alt+Shift+Tab, releasing Shift before Alt, releasing Alt to commit,
   and Escape to cancel.
3. Test Left/Right, grid Up/Down, Delete, card close buttons, and mouse
   activation. Confirm windows on other workspaces and in `special:minimized`
   appear; restoring a parked fullscreen window should preserve fullscreen.
4. Toggle the setting off and verify the original shortcuts work immediately.
   Enable and disable it several times; each press should advance exactly once.
5. Restart the Quickshell service with the feature both on and off. Confirm the
   preference persists, active bindings still work once, and disabled mode
   does not leave Prychal bindings behind.
6. With the feature enabled, reload Hyprland's configuration and verify the
   switcher bindings are reinstalled without editing the user's config.

## Troubleshooting

If `omarchy restart shell` leaves the shell hidden or not rendered in the
active session, switch to TTY3 with `Ctrl+Alt+3` and run `omarchy restart shell`
there, then return to the desktop session.

## Remove

Restore parked windows before removing the dock, or restore them from the
Omarchy dock after re-enabling it.

```sh
omarchy plugin remove vladcraft228.prychal-dock
```

If you previously disabled Omarchy's stock dock, restore it:

```sh
omarchy plugin enable omarchy.dock
```
