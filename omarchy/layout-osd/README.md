# Layout OSD for Omarchy

A native Omarchy shell plugin based on [Layout OSD for XFCE](https://github.com/VladCraft228/linux-scripts/tree/main/xfce/layout-osd). It shows a small centered popup on the focused monitor when the keyboard layout or Caps Lock changes. The popup uses the active theme and leaves clicks and keyboard focus with the application below it.

## Requirements

Omarchy 4 with Quickshell shell plugins and Hyprland. The plugin uses the bundled `hyprctl`; no extra packages or elevated permissions are needed. It tracks Hyprland XKB layouts. Input methods that change their state independently of XKB do not trigger layout popups.

Layout changes arrive over Hyprland IPC. Caps Lock is read from the per-keyboard `capsLock` value in `hyprctl -j devices` once per second, since Hyprland does not send a Caps Lock event there. A new keyboard establishes its Caps Lock baseline silently. The OSD stays visible for 800 ms after the latest change.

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

Use the local copy command for a fresh installation. To verify it, switch between two configured keyboard layouts and press Caps Lock twice, at least a second apart. On a multi-monitor setup, focus the second monitor and repeat. The window beneath should retain focus and receive clicks while the OSD is visible.

## Remove

```bash
omarchy plugin remove vladcraft228.layout-osd
```

## License

MIT, by Vladyslav Havryliuk.
