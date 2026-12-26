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
- Hyprland Lua dispatchers are needed for the optional visual Alt+Tab
  switcher. The titlebar override is optional and requires `hyprbars`.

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
  badge-monitor.py manifest.json prychal-dock.svg "$target/" &&
omarchy-shell shell rescanPlugins
```

The registry scan completes asynchronously. Once `omarchy plugin list` shows
`vladcraft228.prychal-dock`, enable it:

```sh
omarchy plugin enable vladcraft228.prychal-dock && omarchy restart shell
```

On Omarchy builds with the stock dock, disable it to use a single dock:

```sh
omarchy plugin disable omarchy.dock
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
- If Omarchy adds a second titlebar to the Settings or Apps window, load
  `hyprland-titlebars.lua` from your Hyprland Lua overrides.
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
- Right-click an icon to pin, unpin, launch another window, run its desktop
  actions (such as opening a private browser window), or close its windows.
  Drag icons to reorder them. Pinned order is saved; running app order
  lasts until the app closes or the shell restarts. Drop outside the dock to
  cancel. Drop local `.desktop` files to pin them at the marked position.
  Importing standalone launchers requires `desktop-file-utils`; re-importing an
  edited launcher from the same path updates its existing dock entry. Hover
  over a running app while dragging an ordinary local file to bring its window
  forward.
- Right-click the dock background or select **Dock settings…** from an icon
  menu. **Panel** controls the screen edge, screen edge offset, border padding,
  end padding, colors, transparency, border and corners. Screen edge offset
  moves the whole dock inward from the selected monitor edge. Border padding
  adds space between the dock frame and its contents on every side (0–24 px).
  Inner-side padding adds room on the side facing the screen center without
  moving the icons (so for a bottom dock it adds space above the icons).
  Hover zoom clearance reserves a separate buffer on that side for magnified
  icons; it defaults to the existing icon-size allowance and can be adjusted
  independently.
  End padding adds space before the first and after the last icon along the
  dock (0–24 px); it does not change the icon's distance from the screen edge.
  **Icons**
  controls size, spacing, magnification and app pinning.
  **Neighbor magnification** sets the share of the hovered icon's zoom applied
  to its closest neighbors. **Behavior** controls previews, auto-hide timing,
  the switcher layout and reset. **Indicators** controls running-app marker
  shape, the gap between each marker and its app icon, and active/running
  colors. Its **Notifications** section controls unread count badges,
  attention dots and whether notifications are counted for other apps.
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

The model tests use Node.js, and launcher selection is tested with Python's
standard library.

```sh
node --test tests/model.test.cjs &&
python3 -B -m unittest discover -s tests -p 'test_*.py'
```

## Alt+Tab window switcher

To use Prychal's visual switcher, add these bindings after Omarchy's defaults
in your user Hyprland bindings. They replace the two stock cycle shortcuts
only when you add them. Release Alt to switch, or press Escape to cancel.

```lua
hl.unbind("ALT + TAB")
hl.unbind("ALT + SHIFT + TAB")
hl.bind("ALT + TAB", hl.dsp.event("prychal.switch.next"))
hl.bind("ALT + SHIFT + TAB", hl.dsp.event("prychal.switch.previous"))
-- Hyprland reports XKB keycodes (evdev + 8): 64 = Alt_L, 108 = Alt_R.
do
  local down = {}
  local commit = hl.dsp.event("prychal.switch.commit")
  hl.on("input.keyboard.key", function(code, _, state)
    if code ~= 64 and code ~= 108 then
      return
    end
    if state == 1 then
      down[code] = true
    elseif state == 0 then
      down[code] = nil
      if next(down) == nil then
        hl.dispatch(commit)
      end
    end
  end)
end
```

The switcher lists recently focused windows first and also shows minimized
windows. A fullscreen window minimized through Prychal returns to the
fullscreen state it had before minimization. Click a switcher card to commit
that selection immediately. Under **Behavior**, **Switcher layout** selects
the default horizontal carousel or a grid. The grid uses up to 90% of the
screen width, shows at most three rows before scrolling, and supports Left/Right
to move one card and Up/Down to move one row. Alt-release commits, Escape
cancels, and Delete closes the selected window in either layout. The dock's
`info` IPC method returns JSON with the release and component interface versions.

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
