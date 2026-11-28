# Vatra

A native Rust dashboard for Linux laptop power and CPU telemetry. Vatra opens
an ordinary desktop window using winit, softbuffer, and tiny-skia.

## Try the live dashboard

On Debian 13 or an MX Linux release based on Debian 13, install the build tools
and Fontconfig. Vatra uses the system sans-serif font:

```sh
sudo apt install build-essential pkg-config libxkbcommon-dev libwayland-dev libglib2.0-dev fontconfig
```

Use a current stable Rust toolchain. On Arch-based systems, the GIO
linker files are supplied by `glib2`. From this directory:

```sh
cargo test
cargo run --release --locked
```

The first Cargo command resolves dependencies and generates Cargo.lock.
Keep Cargo.lock with the source when committing this version.

## Install or uninstall

Run `bash install.sh` as your regular user. Open **Vatra** from the
application menu or run `~/.local/bin/vatra`. Launching it again signals
the running window. On Wayland, the compositor controls whether it can be
raised or highlighted. Rerun the installer after
updating the source. Run `bash uninstall.sh` to remove the launcher and
executable. History and the optional system helper can be removed separately.

## Install or update the Debian packages

On Debian 13 or MX Linux based on Debian 13, install `dpkg-dev` and
`desktop-file-utils` in addition to the build dependencies above. On XFCE,
also install `libxfce4panel-2.0-dev`, `libxfce4ui-2-dev`, and `libgtk-3-dev`. Quit any running
Vatra instance. From `common/vatra`, use one command to build and install:

```sh
bash packaging/install-deb.sh
```

The installer includes Vatra Panel on XFCE. Pass `--tray-only` for the main
package alone, or `--with-xfce-panel` to include the XFCE plugin explicitly.
To install a matching set of already built packages, such as the extracted
`vatra-debian-trixie` CI artifact, pass `--from-dir /absolute/path/to/packages`.
Use `/usr/bin/vatra --version` to check the installed package build.
Open **Vatra** from the application menu after updating. If an older
Vatra Panel is already loaded, reload XFCE Panel once with `xfce4-panel -r`.

For TLP controls, install TLP 1.8, Python 3, and pkexec, and run a graphical
polkit agent. The package provides the optional helper. If switching from
the user-local installer to the Debian package, run `bash uninstall.sh` to
remove the old executable and launcher.

The GitHub Actions workflow runs the tests on Debian 13 and groups the
application and XFCE panel packages in one build artifact.

## Readings

Vatra reads Linux sysfs every two seconds while Vatra is running. It selects
the first present system battery by sysfs name and summarizes the available CPU
frequency policies. Missing sensor data appears as a dash or as unavailable.
Charge start and stop thresholds are shown when the battery driver exposes
them. Vatra displays these thresholds as read-only telemetry.

Battery power comes from the driver or is calculated from voltage and current.
In **Overview**, switch the history chart between **Power**, **Charge** and
**Temperature**. Positive power means charging and negative power means
discharging. Charge is shown in percent and temperature is shown in °C
when the battery driver provides it. Hover over a reading to see its value
and age. Drag the range slider or use Left/Right to show the last 1–10 minutes.
Recent readings are saved every 30 seconds
and on normal exit to `$XDG_STATE_HOME/vatra/battery-power.tsv` (by default,
`~/.local/state/vatra/battery-power.tsv`). The chart leaves gaps for times
when Vatra was not running or no sample was available. Existing power-only
history is still readable. The runtime estimate uses the
latest discharge sample and can vary with load. These values describe the
battery. **CPU package · Average** in Overview is calculated from changes in
readable RAPL package energy counters over the sampling interval. Package
power is separate from battery power and wall power. The field shows
Unavailable when the kernel does not expose readable package counters.

Monitoring and profile previews run without root and do not require TLP.

Below the chart, **Battery discharge** shows the average, lowest and highest
observed draw in watts over the last 1, 5 and 10 minutes. Each window uses the
available discharge samples. Charging and missing readings are skipped, and an
empty window shows dashes. The chart range slider does not change these windows.

## Power modes

Open **Power modes** and choose a mode. **Automatic** uses balanced performance
on AC and `balance_power` on battery. TLP switches between them as the power
source changes, including when Vatra is closed. **Balanced**, **Performance**,
and **Power Saver** use the same preference for AC and battery. Power Saver
prefers `power` and falls back to `balance_power` if the CPU policies do not
offer `power`. Mode buttons request authorization when there is a change.

In **Advanced**, choose AC or BAT and a preset. Edit its energy preference
and maximum CPU speed separately. **Reset limit** restores the selected
preset's ceiling. **Custom** keeps the current CPU ceiling until you set one.
These edits save to `$XDG_CONFIG_HOME/vatra/profiles.conf` (normally
`~/.config/vatra/profiles.conf`). **Review changes** applies the selected
preset to the active power source. Selecting a quick mode in **Power modes**
uses the saved AC and BAT settings together.

When the page opens, Vatra checks standard TLP executable paths and known
systemd power manager units. An unavailable systemd query is reported as
unknown. For TLP releases that report AC and BAT keys, Vatra reads effective
EPP and maximum frequency from `tlp-stat -c` and shows the source filenames.
These are configured values. The live CPU readings above are from sysfs.
For TLP 1.8, the preview also compares the power source and mode, configured
EPP, and live EPP. Vatra refreshes Profiles when Linux reports a change in
external power. TLP still has to confirm the active source before Apply is
available. Select **Refresh** or press R to refresh manually and follow the
active source.

## Low-battery Power Saver

Open **Power modes**, choose a threshold (10–30%, in 5-point steps), and
select **Turn on**. Authorize the TLP helper once for this Vatra session.
Apply a regular Vatra mode first so TLP has saved EPP and CPU ceilings to
restore on both AC and battery.

While running on battery, Vatra enables temporary Power Saver at or below
the threshold. It uses a supported power-saving EPP and limits the CPU to
at most 60% of its configured frequency range above the minimum. An
existing lower ceiling is respected. Vatra removes its temporary override
when AC returns, the charge rises 5 points above the threshold, or the
feature stops. Manual changes are available while protection is waiting
for the threshold. The most recently applied profile is restored when
temporary protection ends. During protection, Power modes shows the saved
profile, live CPU ceiling and EPP. Manual changes pause until protection
ends or you select **Turn off**.

Vatra remembers whether protection is enabled and the selected threshold.
Protection keeps running when the window is minimized to an active
indicator. **Quit Vatra** stops it and keeps your preference for next launch. Vatra requests authorization again
on restart. If authorization is cancelled, select **Retry** in **Power
modes**. **Turn off** saves the disabled preference. If an interrupted
helper leaves a temporary override, restarting protection recovers it.
A reboot also expires the override.

## Wi-Fi power saving

Open **Devices** to see the live state of each Wi-Fi interface and the saved
TLP settings for AC and battery. Select **On** or **Off** for either source
to review the change. The optional control requires TLP 1.8 and `iw`.
Vatra verifies the current adapter state after applying the setting. For the
inactive source, TLP applies the saved setting when that source becomes active.

Active NetworkManager Wi-Fi profiles must use the `Ignore` power-saving
policy for TLP to control this setting. Saved profiles that are disconnected
do not block changes. Devices names the first active conflicting profile. To assign that profile to TLP, use
`nmcli connection modify id "PROFILE" 802-11-wireless.powersave 1`, with
the connection profile name in place of PROFILE, then select **Refresh**.
Devices also reports missing driver support and unavailable tools. Manual
changes remain available while low-battery protection is waiting for the
threshold.

## CPU controls and charge thresholds

In **Devices → CPU**, Vatra lists the governor choices common to the CPU
policies and displays Boost when the driver provides a compatible control.
Changes made in Devices go through review and verification. They affect
the live controls until TLP reapplies its saved policy.

In **Advanced**, choose a power source and a preset to save a governor
and Boost policy separately for AC and battery. Review shows the governor and Boost for each power source beside EPP and
the frequency ceiling, including settings left on **Keep current**. **Keep current** leaves
that TLP setting alone when applying the preset. If a CPU driver exposes
only per-policy Boost, the live switch in Devices remains available and
the preset Boost control is unavailable with TLP 1.8. On AMD and Intel
active P-state drivers, use Performance EPP with the performance governor.

Enabling Boost in Devices preserves the saved CPU ceiling. Disabling Boost
can lower the live ceiling if the driver does so.

In **Devices → Battery**, use the buttons to draft charge thresholds, then
select **Review thresholds**. Controls depend on the battery driver and the
accepted values can vary by hardware. If TLP has configured thresholds,
Vatra leaves ownership with TLP. Otherwise Vatra writes and reads back the
supported kernel controls. Persistence across restarts depends on firmware.

## USB autosuspend

In **Devices**, **USB autosuspend** shows the saved TLP policy and reads
the current kernel power policy of attached USB peripherals. Select **On**
or **Off** to review a change, then authorize saving it. TLP 1.8 uses one
USB policy for AC and battery and retains its configured device exclusions.
Saving the policy leaves the live kernel settings alone. Restart to let
Linux and TLP start connected peripherals with the updated policy.

## Screen brightness

Open **Devices → Display** for the built-in display brightness slider.
Click or drag to the desired level and release to apply, or use Left and
Right for five-point steps. Vatra uses the desktop session's logind
backlight control and reads the driver level to reflect external changes,
including brightness keys. A readable backlight interface and an authorized
local session are required. The slider uses a nonzero minimum.

## AMD adaptive backlight

Open **Devices → Display** to see the live ABM level and the separate TLP
levels for AC and battery. **Off** sets level 0. Levels 1–4 allow progressively
more dimming to save power and can change color balance. The driver adapts
the backlight to screen content. ABM does not set the desktop brightness
slider. Vatra needs an
internal AMD-driven panel that exposes the ABM control. If it cannot find
exactly one compatible panel or verify TLP ownership, it shows the reason.

Reviewing a level leaves the display alone. After authorization, Vatra
verifies the level on the active power source. TLP takes care of the saved
level when switching to the other power source.

## Apply CPU settings through TLP 1.8

On Debian 13, the optional helper requires Python 3, TLP 1.8, systemd and
pkexec with a graphical polkit agent. The Debian package includes the helper.
For a source install, install it separately as administrator from this
directory, then launch Vatra as your regular user.

```sh
sudo install -D -o root -g root -m 0755 packaging/vatra-tlp-helper \
    /usr/local/libexec/vatra-tlp-helper
cargo run --release --locked
```

Review the current and proposed values before applying. When a plan raises
the current limit or exceeds a mode's default, select **Raise and apply** to
confirm. Polkit asks for administrator authorization. The helper checks the
source, live CPU policies, and known power managers again. It writes the
selected settings to `/etc/tlp.d/99-vatra-epp.conf` and checks the effective
configuration. It runs `tlp start` when live settings need updating.
It verifies EPP, governor and the live CPU frequency limits afterward. If a
check fails, it attempts to restore the previous override and reapply the
previous TLP configuration if necessary.

To remove the helper, delete /usr/local/libexec/vatra-tlp-helper. To also
restore the underlying TLP configuration, remove Vatra's 99-vatra-epp.conf
drop-in and apply TLP again. Existing TLP drop-ins remain in place.

The quick modes also set a CPU frequency ceiling via TLP. Automatic and
Performance use the full available range. Balanced and Power Saver use 80%
and 60% of the range above the minimum, respectively. An existing lower TLP
ceiling defines the maximum usable range. Vatra preserves the existing
minimum frequency and any governor or Boost setting left on **Keep
current**. The frequency range still allows the CPU to scale with load.
Manual limits must be within the supported range and above the configured minimum.


## System tray on X11 and Wayland

Select **Appearance → Battery indicator → System tray** or launch
`vatra --enable-tray`.
Vatra listens for a StatusNotifierWatcher and a registered host on the
session D-Bus. It prefers its native Rust StatusNotifierItem with compatible
hosts, including KDE Plasma and XFCE panels with StatusNotifier support. If
no compatible host is present in an X11 session, it tries the legacy GTK
Notification Area. On Debian/MX the legacy backend needs `python3-gi` and
`gir1.2-gtk-3.0`. On Arch the corresponding packages are
`python-gobject` and `gtk3`. SNI uses GIO and only needs a session bus and a
compatible tray host at runtime.

The tray menu opens the dashboard, reviews TLP profiles, changes login
startup, disables the tray, or quits Vatra. The tooltip shows battery
percentage, charge or discharge state, power and an estimated time when
the device supplies enough data. The system tray shows the active Vatra
mode. Vatra Panel reads its battery estimates from UPower and shows the
mode when the dashboard process is running. Closing the window minimizes Vatra to the tray
or to **Vatra Panel** when the selected indicator is visible. Vatra sends
a desktop notification. The same menu entry is **Open Vatra** while the
dashboard is closed and **Quit Vatra** while it is open.
Without an active indicator the window close exits Vatra.
If the tray host disappears and no replacement is ready, Vatra shows
the dashboard and continues listening for a host.

### Tray testing

The GitHub Actions workflow exercises the SNI service with a fake host on an
isolated session bus and smoke-tests the dashboard under Xvfb and headless
Weston. The X11 smoke test also checks GTK embedding with an XEmbed host.
The compositor tests use a fake sysfs battery. Power controls are disabled
when this fixture is in use.

```sh
dbus-run-session -- env VATRA_TEST_SNI=1 cargo test --locked isolated_sni_registration_and_recovery
cargo build --locked --features test-support
dbus-run-session -- xvfb-run -a bash tests/smoke.sh x11 target/debug/vatra
dbus-run-session -- bash tests/smoke.sh wayland target/debug/vatra
```

Weston checks Wayland window creation and rendering. On Plasma Wayland,
check the icon and tooltip in the actual panel, left click and menu actions,
tray-only startup, quitting from the tray, and recovery after restarting
Plasma Shell. Presentation and activation policy can depend on the shell.

## Vatra Panel for XFCE

Vatra Panel displays a battery icon with an optional full-size percentage.
It uses UPower for battery updates and opens Vatra when clicked. Right-click
to open the dashboard, review a power mode, open indicator settings, or quit
Vatra. The panel item remains available after quitting the application.
Power changes use the dashboard’s regular review and authorization flow.
Install the panel together with Vatra using the Debian installer above.

In **Appearance → Battery indicator**, select **Vatra Panel** and add
**Vatra Panel** from XFCE’s **Panel → Add New Items** once. Selecting it stops
Vatra’s compact tray. Switching to **System tray** or **Off** hides the panel
indicator. The XFCE panel item remains configured and reappears when selected.
Vatra’s selection does not control other apps’ indicators. **Appearance**
also shows the currently active indicator. A panel item reports its
presence while visible. The accent, percentage mode, and charging bolt are
shared between System tray and Vatra Panel. In Vatra Panel, **Beside battery**
shows a vertical battery and a separate text label at the panel’s font size.

On another desktop, a saved XFCE panel choice falls back to the system tray.
The main Vatra package is available without the XFCE plugin on other desktops.
To uninstall just the plugin, remove its XFCE panel item and run
`sudo apt remove vatra-xfce-panel`.

## Review power changes

Power modes and Advanced show the current and proposed maximum CPU
frequency and EPP before applying. The active profile uses live values;
the inactive profile shows the saved TLP configuration. Selecting a mode
from the tray opens the review window. Selecting Cancel makes no changes.
If the measured range or TLP configuration changes before authorization,
review the plan again.

## Sidebar and appearance

Use the sidebar to navigate Overview, Power modes, Advanced, Diagnostics,
Appearance and About. Appearance saves the accent color for the graph,
normal battery fill, selection highlights and the tray battery icon.
Pick a preset or choose a custom color on the wheel. The XFCE tray can put
the battery percentage inside the icon, beside it or in the tooltip only.
The charging bolt can match the accent, use white or be hidden.
