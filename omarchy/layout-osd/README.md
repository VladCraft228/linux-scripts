# Mova Layout OSD

A native Omarchy shell plugin based on [Layout OSD for XFCE](https://github.com/VladCraft228/linux-scripts/tree/main/xfce/layout-osd). It shows a small centered popup on the focused monitor when the keyboard layout or Caps Lock changes. The popup uses the active theme and leaves clicks and keyboard focus with the application below it.

## Requirements

Omarchy 4 with Quickshell shell plugins and Hyprland. The plugin uses the bundled `hyprctl`; no extra packages or elevated permissions are needed. It tracks Hyprland XKB layouts. Input methods that change their state independently of XKB do not trigger layout popups.

Layout changes arrive over Hyprland IPC, and device/config changes trigger an
immediate refresh. Layout and Caps Lock changes are also detected from the same
per-keyboard snapshot, read directly from Hyprland's local command socket every
60 ms (short-circuited when unchanged). Replies are parsed incrementally before
peer-close cleanup. If the socket is temporarily unavailable, the plugin falls
back to `hyprctl -j devices` every 150 ms and retries the socket automatically.
New keyboards establish their baseline silently. The OSD stays visible for
650 ms.

## Install

Clone `linux-scripts` or use your existing checkout:

```bash
git clone https://github.com/VladCraft228/linux-scripts.git
cd linux-scripts/omarchy/layout-osd
```

Run this from the plugin directory:

```bash
target="$HOME/.config/omarchy/plugins/vladcraft228.layout-osd"
omarchy plugin validate . &&
  mkdir -p -- "$(dirname -- "$target")" &&
  mkdir -- "$target" &&
  cp -- manifest.json LayoutOsd.qml Layouts.js README.md LICENSE "$target/" &&
  omarchy-shell shell rescanPlugins &&
  omarchy plugin enable vladcraft228.layout-osd
```

To update an existing installation from this directory:

```bash
cp -- manifest.json LayoutOsd.qml Layouts.js README.md LICENSE \
  "$HOME/.config/omarchy/plugins/vladcraft228.layout-osd/" &&
  omarchy restart shell
```

To verify it, switch between two configured keyboard layouts and press Caps Lock twice, about half a second apart. On a multi-monitor setup, focus the second monitor and repeat. The window beneath should retain focus and receive clicks while the OSD is visible.

## Remove

```bash
omarchy plugin remove vladcraft228.layout-osd
```

If you installed the optional Caps Lock binding from 0.1.2, remove its
`vladcraft228.layout-osd.caps-lock` line and run `hyprctl reload`.

## License

MIT, by Vladyslav Havryliuk.
