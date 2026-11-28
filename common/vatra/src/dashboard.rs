use crate::appearance::{Appearance, ACCENTS, BOLT_OPTIONS, PERCENT_OPTIONS};
use crate::history::{self, History, Metric, DISCHARGE_WINDOWS, WINDOW_SECONDS};
use crate::low_battery::LowBattery;
use crate::presets::{self, CpuRange, Presets, EPP_OPTIONS};
use crate::profiles::{Diagnostics, PowerSource, Profile};
use crate::telemetry::Snapshot;
use crate::tray::Indicator;
use crate::{abm, backlight, package_power, tuning, usb, wifi};
use fontdue::{Font, FontSettings, Metrics};
use std::collections::HashMap;
use std::process::Command;
use tiny_skia::{Color, Paint, PathBuilder, Pixmap, PixmapPaint, Rect, Stroke, Transform};

const GREEN: [u8; 3] = [112, 222, 181];
const TEXT: [u8; 3] = [231, 239, 246];
const MUTED: [u8; 3] = [161, 181, 199];
pub const SIDEBAR_WIDTH: f32 = 160.0;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Page { Overview, Modes, Advanced, Diagnostics, Devices, Appearance, About }

impl Page {
    const ALL: [Self; 7] = [Self::Overview, Self::Modes, Self::Advanced, Self::Diagnostics, Self::Appearance, Self::About, Self::Devices];

    pub fn title(self) -> &'static str {
        match self {
            Self::Overview => "Overview",
            Self::Modes => "Power modes",
            Self::Advanced => "Advanced",
            Self::Diagnostics => "Diagnostics",
            Self::Devices => "Devices",
            Self::Appearance => "Appearance",
            Self::About => "About",
        }
    }
}

fn sidebar_y(index: usize) -> f32 { 88.0 + 43.0 * index as f32 }

pub fn sidebar_hit(x: f64, y: f64) -> Option<Page> {
    Page::ALL.into_iter().enumerate()
        .find(|(index, _)| hit(x, y, 12.0, sidebar_y(*index), 136.0))
        .map(|(_, page)| page)
}

pub fn accent_hit(x: f64, y: f64) -> Option<usize> {
    (0..ACCENTS.len()).find(|&index| hit(x, y, accent_x(index), 145.0, 118.0))
}

fn accent_x(index: usize) -> f32 { 44.0 + index as f32 * 128.0 }

const WHEEL_SIZE: u32 = 174;
const WHEEL_LEFT: f32 = 44.0;
const WHEEL_TOP: f32 = 210.0;
const STYLE_OPTION_WIDTH: f32 = 132.0;
const STYLE_X: f32 = 250.0;
const PERCENT_TOP: f32 = 259.0;
const BOLT_TOP: f32 = 343.0;
const INDICATOR_TOP: f32 = 507.0;
const INDICATOR_X: f32 = 44.0;
const INDICATOR_WIDTH: f32 = 128.0;

fn indicator_x(index: usize) -> f32 {
    INDICATOR_X + index as f32 * (INDICATOR_WIDTH + 8.0)
}

fn style_x(index: usize) -> f32 { STYLE_X + index as f32 * (STYLE_OPTION_WIDTH + 8.0) }

pub enum AppearanceEdit {
    Accent([u8; 3]),
    Percent(usize),
    Bolt(usize),
    Indicator(Indicator),
}

pub fn appearance_hit(
    x: f64, y: f64, xfce_panel_available: bool, selected: Indicator,
) -> Option<AppearanceEdit> {
    for (index, indicator) in Indicator::ALL.into_iter().enumerate() {
        if (indicator != Indicator::XfcePanel || xfce_panel_available)
            && hit(x, y, indicator_x(index), INDICATOR_TOP, INDICATOR_WIDTH)
        {
            return Some(AppearanceEdit::Indicator(indicator));
        }
    }
    if let Some(index) = accent_hit(x, y) {
        return Some(AppearanceEdit::Accent(ACCENTS[index].0));
    }
    if let Some(color) = wheel_color(x as f32 - WHEEL_LEFT, y as f32 - WHEEL_TOP) {
        return Some(AppearanceEdit::Accent(color));
    }
    if selected == Indicator::Off { return None; }
    for index in 0..PERCENT_OPTIONS.len() {
        if hit(x, y, style_x(index), PERCENT_TOP, STYLE_OPTION_WIDTH) {
            return Some(AppearanceEdit::Percent(index));
        }
    }
    for index in 0..BOLT_OPTIONS.len() {
        if hit(x, y, style_x(index), BOLT_TOP, STYLE_OPTION_WIDTH) {
            return Some(AppearanceEdit::Bolt(index));
        }
    }
    None
}

fn wheel_color(x: f32, y: f32) -> Option<[u8; 3]> {
    let radius = WHEEL_SIZE as f32 / 2.0;
    let (dx, dy) = ((x - radius) / radius, (y - radius) / radius);
    let saturation = dx.hypot(dy);
    if saturation > 1.0 { return None; }
    let hue = (dy.atan2(dx) / std::f32::consts::TAU).rem_euclid(1.0) * 6.0;
    let component = |offset: f32| {
        let wave = (hue + offset).rem_euclid(6.0_f32);
        let channel = (wave.min(4.0 - wave)).clamp(0.0, 1.0);
        (255.0 * (1.0 - saturation * channel)).round() as u8
    };
    Some([component(5.0_f32), component(3.0_f32), component(1.0_f32)])
}

fn wheel_marker(color: [u8; 3]) -> (f32, f32) {
    let [r, g, b] = color.map(f32::from);
    let max = r.max(g).max(b);
    let delta = max - r.min(g).min(b);
    let radius = WHEEL_SIZE as f32 / 2.0;
    if delta == 0.0 { return (radius, radius); }
    let hue = if r == max { (g - b) / delta }
        else if g == max { 2.0 + (b - r) / delta }
        else { 4.0 + (r - g) / delta };
    let angle = hue * std::f32::consts::TAU / 6.0;
    let distance = radius * delta / max;
    (radius + distance * angle.cos(), radius + distance * angle.sin())
}

fn make_wheel() -> Option<Pixmap> {
    let mut wheel = Pixmap::new(WHEEL_SIZE, WHEEL_SIZE)?;
    for (index, pixel) in wheel.data_mut().chunks_exact_mut(4).enumerate() {
        let x = (index % WHEEL_SIZE as usize) as f32 + 0.5;
        let y = (index / WHEEL_SIZE as usize) as f32 + 0.5;
        if let Some([r, g, b]) = wheel_color(x, y) {
            pixel.copy_from_slice(&[r, g, b, 255]);
        }
    }
    Some(wheel)
}

pub struct Review {
    pub args: Vec<String>,
    title: String,
    rows: Vec<[String; 9]>,
    kind: ReviewKind,
    pub raising: bool,
}

fn profile_control_review(label: &str, current: &str, next: &str) -> String {
    let current = if current.is_empty() { "Unavailable" } else { current };
    if next.is_empty() {
        format!("{label}  {current} · Keep current")
    } else if current == next {
        format!("{label}  {current} · Same value")
    } else {
        format!("{label}  {current} to {next}")
    }
}

#[derive(Clone, Copy)]
enum ReviewKind { Cpu, Wifi, Usb, Abm, Boost, Governor, Charge }

impl Review {
    pub fn has_changes(&self) -> bool {
        self.rows.iter().any(|row| row[1..].chunks_exact(2).any(|pair| !pair[1].is_empty() && pair[0] != pair[1]))
    }

    pub fn abm_applies_live(&self) -> bool {
        matches!(self.kind, ReviewKind::Abm)
            && self.rows.first().is_some_and(|row| !row[3].is_empty())
    }

    pub fn load(title: &str, arguments: &[&str], helper: &str) -> Result<Self, String> {
        if !std::path::Path::new(helper).is_file() {
            return Err("Install the Vatra TLP helper to preview changes.".into());
        }
        let output = Command::new(helper).arg("--preview").args(arguments).output()
            .map_err(|err| format!("Cannot open power preview: {err}"))?;
        if !output.status.success() {
            let message = String::from_utf8_lossy(&output.stderr).trim().to_owned();
            return Err(if message.is_empty() { "Power preview unavailable.".into() } else { message });
        }
        let body = String::from_utf8(output.stdout).map_err(|_| "Invalid power preview.")?;
        let mut lines = body.lines();
        let invalid = "Invalid power preview. Update the Vatra TLP helper.";
        let token = lines.next().filter(|token| token.len() == 64
            && token.bytes().all(|byte| byte.is_ascii_hexdigit())).ok_or(invalid)?;
        let raising = match lines.next() {
            Some("raise") => true,
            Some("normal") => false,
            _ => return Err(invalid.into()),
        };
        let rows: Vec<[String; 9]> = lines.map(|line| {
            let mut fields: Vec<_> = line.split('\t').map(str::to_owned).collect();
            if fields.len() == 5 { fields.resize(9, String::new()); }
            fields.try_into().map_err(|_| invalid)
        }).collect::<Result<_, _>>()?;
        if rows.is_empty() || rows.len() > 2 { return Err(invalid.into()); }
        let mut args: Vec<String> = arguments.iter().map(|arg| (*arg).to_owned()).collect();
        args.push(format!("--expect={token}"));
        let kind = match arguments.first().copied() {
            Some("--wifi") => ReviewKind::Wifi,
            Some("--usb") => ReviewKind::Usb,
            Some("--abm") => ReviewKind::Abm,
            Some("--tune") => match arguments.get(1).copied() {
                Some("boost") => ReviewKind::Boost,
                Some("governor") => ReviewKind::Governor,
                Some("charge") => ReviewKind::Charge,
                _ => return Err(invalid.into()),
            },
            _ => ReviewKind::Cpu,
        };
        Ok(Self { args, title: title.into(), rows, kind, raising })
    }
}

pub struct Dashboard {
    font: Font,
    wheel: Option<Pixmap>,
    glyphs: HashMap<(char, u16), (Metrics, Vec<u8>)>,
}

impl Dashboard {
    pub fn new() -> Result<Self, String> {
        let output = Command::new("fc-match")
            .args(["-f", "%{file}", "sans-serif"])
            .output()
            .map_err(|err| format!("Cannot run fc-match: {err}"))?;
        let path = std::str::from_utf8(&output.stdout).map_err(|err| err.to_string())?;
        if !output.status.success() || path.is_empty() {
            return Err("No usable system font found".into());
        }
        let bytes = std::fs::read(path).map_err(|err| format!("Cannot read font {path}: {err}"))?;
        let font = Font::from_bytes(bytes, FontSettings::default()).map_err(str::to_owned)?;
        Ok(Self { font, wheel: make_wheel(), glyphs: HashMap::new() })
    }

    pub fn draw(
        &mut self,
        pixels: &mut Pixmap,
        scale: f32,
        snapshot: &Snapshot,
        history: &History,
        profiles: Option<(usize, &Diagnostics)>,
        active_mode: Option<Profile>,
        indicator: Indicator,
        xfce_panel_available: bool,
        indicator_status: &str,
        advanced: bool,
        preview_source: Option<PowerSource>,
        presets: &Presets,
        cpu_ranges: Result<&[CpuRange; 2], &str>,
        apply_message: &str,
        applying: bool,
        low_battery: &LowBattery,
        review: Option<&Review>,
        page: Page,
        appearance: Appearance,
        diagnostics: Option<&Diagnostics>,
        helper_available: bool,
        cursor: Option<(f64, f64)>,
        range_minutes: u64,
        history_metric: Metric,
        wifi: Result<&wifi::Status, &str>,
        can_edit_wifi: bool,
        usb: Result<&usb::Status, &str>,
        can_edit_usb: bool,
        abm: Result<&abm::Status, &str>,
        can_edit_abm: bool,
        device_tab: DeviceTab,
        backlight: &backlight::Control,
        tuning: TuningView<'_>,
        package_power: &package_power::PackagePower,
        battery_fill: Option<f64>,
        animation_phase: f32,
    ) {
        pixels.fill(Color::from_rgba8(13, 18, 25, 255));
        let width = pixels.width() as f32 / scale - SIDEBAR_WIDTH;
        let height = pixels.height() as f32 / scale;
        let accent = appearance.accent();
        let mut frame = Frame { pixels, dashboard: self, scale, cursor, offset: 0.0, accent };
        frame.rect(0.0, 0.0, SIDEBAR_WIDTH, height, rgb([19, 25, 34]));
        frame.text(24.0, 49.0, 29, "Vatra", TEXT);
        for (index, item) in Page::ALL.into_iter().enumerate() {
            frame.button(12.0, sidebar_y(index), 136.0, item.title(), item == page);
        }
        frame.offset = SIDEBAR_WIDTH;
        frame.cursor = cursor.map(|(x, y)| (x - f64::from(SIDEBAR_WIDTH), y));
        frame.text(26.0, 51.0, 28, page.title(), TEXT);
        let panel = rgb([24, 33, 44]);
        if page == Page::About {
            frame.rounded(24.0, 82.0, width - 48.0, 240.0, 16.0, panel);
            frame.text(44.0, 135.0, 24, &format!("Vatra {}", env!("CARGO_PKG_VERSION")), TEXT);
            frame.text(44.0, 171.0, 17, "A battery and power dashboard for Linux", MUTED);
            frame.text(44.0, 211.0, 16, "Created by Vladyslav Havryliuk (VladCraft228)", TEXT);
            frame.text(44.0, 246.0, 15, "Linux Scripts · MIT License", MUTED);
            frame.button(44.0, 264.0, 132.0, "Open GitHub", true);
            return;
        }
        if page == Page::Appearance {
            frame.rounded(24.0, 82.0, width - 48.0, 368.0, 16.0, panel);
            frame.text(44.0, 122.0, 20, "Accent color", TEXT);
            for (index, (color, name)) in ACCENTS.into_iter().enumerate() {
                let x = accent_x(index);
                frame.button(x, 145.0, 118.0, name, color == accent);
                frame.rounded(x + 92.0, 155.0, 15.0, 15.0, 7.5, rgb(color));
            }
            frame.color_wheel();
            let (marker_x, marker_y) = wheel_marker(accent);
            frame.rounded(WHEEL_LEFT + marker_x - 6.0, WHEEL_TOP + marker_y - 6.0,
                12.0, 12.0, 6.0, rgb([13, 18, 25]));
            frame.rounded(WHEEL_LEFT + marker_x - 4.0, WHEEL_TOP + marker_y - 4.0,
                8.0, 8.0, 4.0, rgb(accent));
            frame.rounded(44.0, 400.0, 25.0, 19.0, 5.0, rgb(accent));
            frame.text(78.0, 415.0, 14, &format!("#{}", appearance.hex().to_uppercase()), TEXT);
            if indicator != Indicator::Off {
                frame.text(STYLE_X, 242.0, 16, "Battery percentage", TEXT);
                for (index, label) in PERCENT_OPTIONS.into_iter().enumerate() {
                    frame.button(style_x(index), PERCENT_TOP, STYLE_OPTION_WIDTH, label, index == appearance.percent);
                }
                frame.text(STYLE_X, 326.0, 16, "Charging bolt", TEXT);
                for (index, label) in BOLT_OPTIONS.into_iter().enumerate() {
                    frame.button(style_x(index), BOLT_TOP, STYLE_OPTION_WIDTH, label, index == appearance.bolt);
                }
            }
            frame.rounded(24.0, 466.0, width - 48.0, 151.0, 16.0, panel);
            frame.text(44.0, 493.0, 18, "Battery indicator", TEXT);
            for (index, option) in Indicator::ALL.into_iter().enumerate() {
                let x = indicator_x(index);
                if option == Indicator::XfcePanel && !xfce_panel_available {
                    frame.text(x + 12.0, INDICATOR_TOP + 22.0, 14, "Vatra Panel", MUTED);
                } else {
                    frame.button(x, INDICATOR_TOP, INDICATOR_WIDTH, option.label(), option == indicator);
                }
            }
            frame.text_clipped(44.0, 566.0, 16, indicator_status, TEXT, width - 88.0);
            let details = if !apply_message.is_empty() {
                apply_message
            } else if indicator == Indicator::XfcePanel {
                "Manage Vatra Panel in XFCE Panel Preferences."
            } else if xfce_panel_available {
                "Vatra Panel shows the battery percentage as full-size text."
            } else {
                "Vatra Panel is available with the optional XFCE plugin."
            };
            frame.text_clipped(44.0, 594.0, 14, details, MUTED, width - 88.0);
            return;
        }
        if page == Page::Diagnostics {
            frame.rounded(24.0, 82.0, width - 48.0, 176.0, 16.0, panel);
            frame.text(44.0, 118.0, 20, "Processor", TEXT);
            frame.rows(44.0, 150.0, &[
                format!("{} · {} policies", snapshot.driver, snapshot.policy_count),
                format!("Governor: {} · EPP: {}", snapshot.governor, snapshot.epp),
                format!("CPU limits: {} – {}", snapshot.minimum, snapshot.maximum),
                format!("Platform profile: {}", snapshot.platform_profile),
            ]);
            if let Some(state) = diagnostics {
                frame.rounded(24.0, 274.0, width - 48.0, 156.0, 16.0, panel);
                frame.text(44.0, 310.0, 20, "TLP configuration", TEXT);
                frame.rows(44.0, 338.0, &[state.tlp.clone(), state.managers.clone(),
                    state.effective_cpu[0].clone(), state.effective_cpu[1].clone()]);
            }
            if let Some(battery) = &snapshot.battery {
                frame.rounded(24.0, 446.0, width - 48.0, 156.0, 16.0, panel);
                frame.text(44.0, 481.0, 20, &format!("Battery · {}", battery.name), TEXT);
                frame.rows(44.0, 510.0, &[
                    format!("{} · {} · {} cycles", reading(battery.voltage, " V", 2),
                        reading(battery.current, " A", 2), reading(battery.cycles, "", 0)),
                    format!("Capacity: {} / {} {} · Temperature: {}", reading(battery.full, "", 1),
                        reading(battery.design, "", 1), battery.capacity_unit, reading(battery.temperature, " °C", 1)),
                    format!("Charge thresholds: {} start / {} stop",
                        reading(battery.charge_start, "%", 0), reading(battery.charge_end, "%", 0)),
                ]);
            }
            return;
        }
        if let Some(review) = review {
            frame.rounded(24.0, 82.0, width - 48.0, 397.0, 16.0, panel);
            frame.text(44.0, 135.0, 25, &format!("Review {}", review.title), TEXT);
            frame.text(44.0, 165.0, 14, "Current settings and proposed changes", MUTED);
            for (index, [source, old_epp, new_epp, old_limit, new_limit, old_gov, new_gov, old_boost, new_boost])
                in review.rows.iter().enumerate()
            {
                let y = 199.0 + index as f32 * 81.0;
                let source_label = match source.as_str() {
                    "AC" => "Plugged in",
                    "BAT" => "On battery",
                    _ => "All power sources",
                };
                frame.text(44.0, y, 17, source_label, accent);
                match review.kind {
                    ReviewKind::Wifi | ReviewKind::Usb | ReviewKind::Abm => {
                        let setting = match review.kind {
                            ReviewKind::Usb => "USB autosuspend policy",
                            ReviewKind::Abm => "Saved adaptive backlight level",
                            _ => "Wi-Fi power saving",
                        };
                        let saved = if matches!(review.kind, ReviewKind::Abm) && old_epp == new_epp {
                            format!("{setting}  {old_epp}")
                        } else {
                            format!("{setting}  {old_epp} to {new_epp}")
                        };
                        frame.text(44.0, y + 27.0, 15, &saved, TEXT);
                        if matches!(review.kind, ReviewKind::Abm) && old_limit != new_limit {
                            frame.text(44.0, y + 53.0, 15,
                                &format!("Live level  {old_limit} to {new_limit}"), TEXT);
                        }
                    }
                    ReviewKind::Boost | ReviewKind::Governor => {
                        let label = if matches!(review.kind, ReviewKind::Boost) { "Boost" } else { "Governor" };
                        frame.text(44.0, y + 27.0, 15, &format!("{label}  {old_epp} to {new_epp}"), TEXT);
                    }
                    ReviewKind::Charge => {
                        frame.text(44.0, y + 27.0, 15, &format!("Start charging  {old_epp} to {new_epp}"), TEXT);
                        frame.text(44.0, y + 54.0, 15, &format!("Stop charging  {old_limit} to {new_limit}"), TEXT);
                    }
                    ReviewKind::Cpu => {
                        frame.text(44.0, y + 27.0, 15, &format!("CPU limit  {old_limit} to {new_limit}"), TEXT);
                        let x = width * 0.49;
                        frame.text(x, y + 27.0, 13, &format!("EPP  {old_epp} to {new_epp}"), TEXT);
                        frame.text_clipped(44.0, y + 50.0, 13,
                            &profile_control_review("Governor", old_gov, new_gov), TEXT, x - 62.0);
                        frame.text_clipped(x, y + 50.0, 13,
                            &profile_control_review("Boost", old_boost, new_boost), TEXT, width - x - 44.0);
                    }
                }
            }
            let note = match review.kind {
                ReviewKind::Cpu if review.rows.iter().any(|row| row[8] == "Off") =>
                    "Boost Off can lower the live CPU limit. The minimum frequency is preserved.",
                ReviewKind::Cpu => "Settings without an override keep their current TLP policy.",
                ReviewKind::Abm if review.abm_applies_live() => "Vatra will verify the live level after applying.",
                ReviewKind::Wifi | ReviewKind::Abm => "The setting takes effect when this power source is active.",
                ReviewKind::Usb => "Restart for consistent behavior on already connected devices.",
                ReviewKind::Boost => "Disabling Boost can lower the live CPU ceiling. TLP may reapply its policy.",
                ReviewKind::Governor => "Changes the live governor. TLP may reapply its saved profile.",
                ReviewKind::Charge => "Vatra verifies the applied limits. Persistence depends on the hardware.",
            };
            frame.text(44.0, 368.0, 14, note, MUTED);
            if review.raising {
                frame.text(44.0, 399.0, 14, "A higher CPU limit can increase power use and heat.", accent);
            }
            frame.button(44.0, OVERLAY_ACTION_TOP, 132.0, "Cancel", false);
            frame.button(190.0, OVERLAY_ACTION_TOP, 152.0,
                if review.raising { "Raise and apply" } else { "Apply changes" }, true);
            return;
        }
        if page == Page::Devices {
            for (index, tab) in DeviceTab::ALL.into_iter().enumerate() {
                frame.button(device_tab_x(index), 26.0, 124.0, tab.label(), tab == device_tab);
            }
            frame.rounded(24.0, 82.0, width - 48.0, 270.0, 16.0, panel);
            frame.button(width - 151.0, 99.0, 107.0, "Refresh", false);
            if matches!(device_tab, DeviceTab::Cpu | DeviceTab::Battery) {
                frame.draw_tuning(width, device_tab, tuning, apply_message);
                return;
            }
            if device_tab == DeviceTab::Display {
                frame.text(44.0, 121.0, 20, "AMD adaptive backlight", TEXT);
                let details = match abm {
                    Ok(status) => {
                        frame.text_clipped(44.0, 154.0, 14,
                            &format!("Live · {} · Level {}", status.panel, status.live), accent, width - 88.0);
                        for (index, (label, level)) in [("Plugged in", status.ac), ("On battery", status.battery)]
                            .into_iter().enumerate()
                        {
                            let y = wifi_y(index);
                            frame.text(44.0, y + 22.0, 15, label, TEXT);
                            if can_edit_abm {
                                for (option, name) in ["Off", "1", "2", "3", "4"].into_iter().enumerate() {
                                    frame.button(abm_x(option), y, 49.0, name, level == Some(option as u8));
                                }
                            } else {
                                frame.text(abm_x(0), y + 22.0, 15,
                                    &level.map_or_else(|| "Unset".into(), |value| format!("Level {value}")), MUTED);
                            }
                        }
                        if !status.blocked.is_empty() { &status.blocked }
                        else if !can_edit_abm { "Changes are available when low-battery protection is idle." }
                        else { "ABM adapts the backlight to screen content. Higher levels allow more dimming." }
                    }
                    Err(error) => error,
                };
                frame.text_clipped(44.0, 305.0, 14, details, MUTED, width - 88.0);
                frame.text_clipped(44.0, 332.0, 14, apply_message, accent, width - 88.0);
                frame.rounded(24.0, 368.0, width - 48.0, 156.0, 16.0, panel);
                frame.text(44.0, 408.0, 20, "Screen brightness", TEXT);
                match &backlight.device {
                    Ok(device) => {
                        let percent = backlight.drag.or(backlight.pending).unwrap_or_else(|| device.percent());
                        frame.text(width - 100.0, 408.0, 18, &format!("{percent}%"), accent);
                        let track = brightness_track(width);
                        let filled = track * f32::from(percent) / 100.0;
                        frame.rounded(BRIGHTNESS_LEFT, BRIGHTNESS_TOP, track, 6.0, 3.0, rgb([47, 62, 79]));
                        if filled > 0.0 {
                            frame.rounded(BRIGHTNESS_LEFT, BRIGHTNESS_TOP, filled, 6.0, 3.0, rgb(accent));
                        }
                        frame.rounded(BRIGHTNESS_LEFT + filled - 7.0, BRIGHTNESS_TOP - 4.0,
                            14.0, 14.0, 7.0, rgb(accent));
                    }
                    Err(error) => frame.text_clipped(44.0, 450.0, 14, error, MUTED, width - 88.0),
                }
                if !backlight.message.is_empty() {
                    frame.text_clipped(44.0, 490.0, 14, &backlight.message, MUTED, width - 88.0);
                }
                return;
            }
            frame.text(44.0, 121.0, 20, "Wi-Fi power saving", TEXT);
            if let Ok(status) = wifi {
                frame.text_clipped(44.0, 154.0, 14, &format!("Live · {}", status.live), accent, width - 88.0);
                for (index, (label, current)) in [("Plugged in", &status.ac), ("On battery", &status.battery)]
                    .into_iter().enumerate()
                {
                    let y = wifi_y(index);
                    frame.text(44.0, y + 22.0, 15, label, TEXT);
                    if status.blocked.is_empty() && can_edit_wifi {
                        for (option, value) in ["off", "on"].into_iter().enumerate() {
                            frame.button(wifi_x(option), y, 84.0,
                                if value == "on" { "On" } else { "Off" }, current == value);
                        }
                    } else {
                        frame.text(wifi_x(0), y + 22.0, 15, current, MUTED);
                    }
                }
            }
            let details = match wifi {
                Err(error) => error,
                Ok(status) if !status.blocked.is_empty() => &status.blocked,
                Ok(_) if !can_edit_wifi => "Wi-Fi changes are available when low-battery protection is idle.",
                Ok(_) => "Choose On or Off to review a change.",
            };
            frame.text_clipped(44.0, 320.0, 14, details, MUTED, width - 88.0);

            frame.rounded(24.0, 368.0, width - 48.0, 262.0, 16.0, panel);
            frame.text(44.0, 407.0, 20, "USB autosuspend", TEXT);
            let usb_note = match usb {
                Ok(status) => {
                    let policy = match status.enabled { Some(true) => "On", Some(false) => "Off", None => "Unset" };
                    frame.text(44.0, 439.0, 14, &format!("Saved TLP policy: {policy} · All power sources"), TEXT);
                    if can_edit_usb {
                        for (index, enabled) in [false, true].into_iter().enumerate() {
                            frame.button(usb_x(width, index), USB_TOP, 84.0,
                                if enabled { "On" } else { "Off" }, status.enabled == Some(enabled));
                        }
                    }
                    let auto = status.devices.iter().filter(|device| device.1).count();
                    let summary = if status.devices.is_empty() {
                        "Live · No USB peripherals with a readable power policy".into()
                    } else {
                        format!("Live · {auto} can autosuspend · {} kept awake", status.devices.len() - auto)
                    };
                    frame.text_clipped(44.0, 467.0, 14, &summary, accent, width - 88.0);
                    for (index, (name, auto)) in status.devices.iter().take(3).enumerate() {
                        let mode = if *auto { "Auto" } else { "Kept awake" };
                        frame.text_clipped(44.0, 492.0 + 21.0 * index as f32, 13,
                            &format!("{name} · {mode}"), MUTED, width - 88.0);
                    }
                    if status.devices.len() > 3 {
                        frame.text(44.0, 556.0, 13, &format!("+{} other devices", status.devices.len() - 3), MUTED);
                    }
                    if !status.blocked.is_empty() { status.blocked.as_str() }
                    else if !can_edit_usb { "USB changes are available when low-battery protection is idle." }
                    else { "Restart to apply a new policy consistently to connected devices." }
                }
                Err(error) => error,
            };
            frame.text_clipped(44.0, 585.0, 14, usb_note, MUTED, width - 88.0);
            frame.text_clipped(44.0, 610.0, 14, apply_message, accent, width - 88.0);
            return;
        }
        if page == Page::Overview && indicator == Indicator::Off {
            frame.button(width - HEADER_INSET, 24.0, 132.0, "Set up indicator", false);
            if !apply_message.is_empty() {
                frame.text(185.0, 46.0, 13, apply_message, MUTED);
            }
        }
        if let Some((selected, diagnostics)) = profiles {
            if advanced { frame.rounded(24.0, 82.0, width - 48.0, 574.0, 16.0, panel); }
            if !advanced {
                let hint = if low_battery.active {
                    "Temporary Power Saver is active. Manual changes resume when it ends."
                } else if low_battery.pending {
                    "Waiting for low-battery protection to finish its current operation."
                } else { "Choose a mode to review its CPU limits and EPP." };
                frame.text(26.0, 109.0, 15, hint, MUTED);
                for (index, mode) in Profile::QUICK.into_iter().enumerate() {
                    let (x, y, w) = mode_card(width, index);
                    let active = active_mode == Some(mode);
                    let hovered = !applying && !low_battery.blocks_manual_changes()
                        && frame.hovered(x, y, w, MODE_HEIGHT);
                    let surface = if active { [49, 42, 35] } else if hovered { [36, 49, 64] } else { [24, 33, 44] };
                    let border = if active { accent } else if hovered { [107, 142, 169] } else { [49, 63, 79] };
                    frame.rounded(x, y, w, MODE_HEIGHT, 15.0, rgb(border));
                    frame.rounded(x + 1.0, y + 1.0, w - 2.0, MODE_HEIGHT - 2.0, 14.0, rgb(surface));
                    frame.rounded(x + 17.0, y + 15.0, 36.0, 36.0, 10.0, rgb([63, 49, 37]));
                    frame.mode_icon(mode, x + 26.0, y + 24.0);
                    frame.text(x + 65.0, y + 39.0, 20, mode.name(), TEXT);
                    if active {
                        frame.text(x + w - 62.0, y + 37.0, 12,
                            if low_battery.active { "Saved" } else { "Active" }, accent);
                    }
                    let description = match mode {
                        Profile::Automatic => "Dynamic CPU range · follows AC/BAT",
                        Profile::Balanced => "Balanced EPP · 80% of speed range",
                        Profile::Performance => "Performance EPP · full speed range",
                        Profile::PowerSaver if snapshot.epp_options.contains("power") => "Power EPP · 60% of speed range",
                        Profile::PowerSaver => "Balanced power EPP · 60% of speed range",
                        Profile::Custom => unreachable!(),
                    };
                    let edited = PowerSource::ALL.into_iter().any(|source|
                        presets.cap(mode, source).is_some() || presets.has_override(mode, source)
                            || presets.has_knobs(mode, source));
                    frame.text_clipped(x + 18.0, y + 79.0, 15,
                        if edited { "Uses your saved AC and battery settings" } else { description }, MUTED, w - 36.0);
                }
                let source = match diagnostics.source {
                    Some(PowerSource::Ac) => "Plugged in",
                    Some(PowerSource::Battery) => "On battery",
                    None => "Power source unconfirmed",
                };
                frame.rounded(24.0, 388.0, width - 48.0, 104.0, 15.0, panel);
                frame.text(43.0, 420.0, 18, source, TEXT);
                if !apply_message.is_empty() {
                    frame.text(43.0, 451.0, 14, apply_message, MUTED);
                } else if !helper_available {
                    frame.text(43.0, 451.0, 14, "Install the Vatra TLP helper to change modes.", MUTED);
                }
                if applying {
                    let progress = (width - 148.0).max(0.0) * animation_phase;
                    frame.rounded(43.0, 470.0, width - 86.0, 4.0, 2.0, rgb([51, 64, 80]));
                    frame.rounded(43.0 + progress, 470.0, 62.0, 4.0, 2.0, rgb(accent));
                }
                frame.rounded(24.0, 508.0, width - 48.0, 132.0, 15.0, panel);
                frame.text(43.0, 542.0, 18, "Low-battery Power Saver", TEXT);
                if !applying && !low_battery.pending {
                    if helper_available && low_battery.enabled() && !low_battery.running() {
                        frame.button(width - 351.0, LOW_BATTERY_BUTTON_Y, 84.0, "Retry", true);
                    }
                    if !low_battery.running() {
                        frame.button(width - 256.0, LOW_BATTERY_BUTTON_Y, 84.0,
                            &format!("≤ {}%", low_battery.threshold()), false);
                    }
                    if helper_available || low_battery.enabled() {
                        frame.button(width - 161.0, LOW_BATTERY_BUTTON_Y, 116.0,
                            if low_battery.enabled() { "Turn off" } else { "Turn on" }, low_battery.enabled());
                    }
                }
                let active_details = low_battery.active.then(|| {
                    let base = active_mode.map_or("TLP settings", Profile::name);
                    format!("Saved: {base}   ·   Temporary CPU limit: {}   ·   EPP: {}", snapshot.maximum, snapshot.epp)
                });
                let details = if let Some(details) = active_details.as_deref() { details }
                    else if !low_battery.message.is_empty() { &low_battery.message }
                    else if !helper_available { "Install the Vatra TLP helper to enable protection." }
                    else if low_battery.enabled() { "Protection is paused. Select Retry to resume." }
                    else { "Automatically limits CPU speed and favors energy savings." };
                frame.text_clipped(43.0, 575.0, 14, details, MUTED, width - 86.0);
                frame.text_clipped(43.0, 605.0, 14, &format!("Starts at {}% · Restores at {}% or when plugged in",
                    low_battery.threshold(), low_battery.threshold() + 5), MUTED, width - 86.0);
                return;
            }
            frame.text(40.0, 115.0, 20, "CPU preferences", TEXT);
            let source = diagnostics.preview_source(preview_source);
            for (index, power) in PowerSource::ALL.into_iter().enumerate() {
                let label = if diagnostics.source == Some(power) {
                    format!("{} active", power.label())
                } else {
                    power.label().into()
                };
                frame.button(source_x(width, index), SOURCE_TOP, SOURCE_WIDTH, &label, source == Some(power));
            }
            frame.button(width - REFRESH_INSET, SOURCE_TOP, REFRESH_WIDTH, "Refresh", false);
            frame.text(40.0, 139.0, 14, "Choose a power source and a mode to edit or review.", MUTED);
            for (index, profile) in Profile::ALL.into_iter().enumerate() {
                frame.button(profile_x(index), 158.0, PROFILE_WIDTH, profile.name(), selected == index);
            }
            let selected = Profile::ALL[selected];
            let automatic_current = selected == Profile::Automatic
                && diagnostics.automatic_is_current(snapshot, presets, cpu_ranges.ok());
            let saved_cap = source.and_then(|source| presets.cap(selected, source));
            let has_knobs = source.is_some_and(|source| presets.has_knobs(selected, source));
            let requested = source.and_then(|source| presets.requested_epp(selected, source, snapshot))
                .or_else(|| (saved_cap.is_some() || has_knobs).then_some("keep"));
            let range = source.and_then(|source| presets::cpu_range(cpu_ranges.ok(), source));
            let selected_cap = range.map(|range| saved_cap.unwrap_or_else(|| range.default_cap(selected)));
            if let Some((range, cap)) = range.zip(selected_cap).filter(|_| selected.editable()) {
                frame.text(40.0, CAP_TOP + 22.0, 14, "Maximum CPU speed", TEXT);
                frame.button(194.0, CAP_TOP, 32.0, "-", false);
                frame.text(236.0, CAP_TOP + 22.0, 14,
                    &if saved_cap.is_none() && selected.id() == "custom" { "Keep current".into() } else { presets::limit_label(u64::from(cap)) }, accent);
                frame.button(342.0, CAP_TOP, 32.0, "+", false);
                let fraction = f64::from(cap.saturating_sub(range.minimum).min(range.ceiling - range.minimum))
                    / f64::from(range.ceiling - range.minimum);
                frame.rounded(CAP_TRACK_START as f32, CAP_TOP + 14.0,
                    (CAP_TRACK_END - CAP_TRACK_START) as f32, 6.0, 3.0, rgb([62, 79, 98]));
                let knob = CAP_TRACK_START + (CAP_TRACK_END - CAP_TRACK_START) * fraction;
                frame.rounded(knob as f32 - 5.0, CAP_TOP + 10.0, 10.0, 14.0, 5.0, rgb(accent));
                if saved_cap.is_some() {
                    frame.button(558.0, CAP_TOP, 132.0, "Reset limit", false);
                }
            } else if !selected.editable() {
                frame.text(40.0, CAP_TOP + 22.0, 14, "Automatic uses the default CPU ceiling for each source.", MUTED);
            }
            if selected.editable() && source.is_some() {
                for (index, (value, label)) in EPP_OPTIONS.into_iter().enumerate() {
                    let label = if value == "balance_performance" { "Balance perf." } else { label };
                    if snapshot.epp_options.contains(value) {
                        frame.button(epp_x(index), EDIT_TOP, EPP_WIDTH, label, requested == Some(value));
                    } else {
                        frame.text(epp_x(index) + 12.0, EDIT_TOP + 22.0, 14, label, MUTED);
                    }
                }
                if source.is_some_and(|source| presets.has_override(selected, source)) {
                    frame.button(RESET_X, EDIT_TOP, RESET_WIDTH, "Reset", false);
                }
            }
            if let Some(source) = source {
                let cpu = tuning.cpu.ok();
                frame.text(40.0, PROFILE_BOOST_Y + 22.0, 14, "Boost", TEXT);
                frame.text(40.0, PROFILE_GOVERNOR_Y + 22.0, 14, "Governor", TEXT);
                let boost = presets.knob(selected, source, "boost");
                let governor = presets.knob(selected, source, "governor");
                for (index, (value, label)) in [(None, "Keep current"), (Some("0"), "Off"), (Some("1"), "On")]
                    .into_iter().enumerate()
                {
                    if value.is_none() || cpu.is_some_and(tuning::Cpu::supports_preset_boost) {
                        frame.button(profile_boost_x(index), PROFILE_BOOST_Y, if index == 0 { 115.0 } else { 58.0 },
                            label, boost == value);
                    }
                }
                if !cpu.is_some_and(tuning::Cpu::supports_preset_boost) {
                    frame.text_clipped(271.0, PROFILE_BOOST_Y + 22.0, 13,
                        "Per-source Boost unavailable with this driver or TLP.", MUTED, width - 315.0);
                }
                frame.button(135.0, PROFILE_GOVERNOR_Y, 115.0, "Keep current", governor.is_none());
                if let Some(cpu) = cpu.filter(|cpu| cpu.governor.editable()) {
                    for (index, option) in cpu.governors().enumerate() {
                        frame.button(profile_governor_x(index), PROFILE_GOVERNOR_Y, 76.0, option,
                            governor == Some(option));
                    }
                }
                let active = diagnostics.source == Some(source);
                let [current_epp, max] = if active {
                    [snapshot.epp.clone(), snapshot.maximum_khz
                        .map_or_else(|| snapshot.maximum.clone(), presets::limit_label)]
                } else {
                    diagnostics.configured_cpu(source)
                };
                let supported = requested.filter(|value| snapshot.epp_options.contains(*value));
                let after = match supported { Some(value) => value, None => current_epp.as_str() };
                let proposed_limit = if selected.id() == "custom" && saved_cap.is_none() {
                    max.clone()
                } else {
                    selected_cap.map_or_else(|| "Unavailable".into(), |khz| presets::limit_label(u64::from(khz)))
                };
                frame.rounded(40.0, 392.0, width - 80.0, 140.0, 12.0, rgb([19, 26, 37]));
                let middle = width * 0.40;
                let end = width * 0.67;
                frame.text(56.0, 418.0, 17, "Preview", TEXT);
                frame.text(middle, 418.0, 13, if active { "Current" } else { "Saved in TLP" }, MUTED);
                frame.text(end, 418.0, 13, if automatic_current { "Automatic" } else { "After apply" },
                    if automatic_current { MUTED } else { accent });
                frame.text(56.0, 453.0, 15, "Energy preference", TEXT);
                frame.text(middle, 453.0, 13, &current_epp, TEXT);
                frame.text(end, 453.0, 13, after, if automatic_current { TEXT } else { accent });
                frame.text(56.0, 492.0, 15, "Maximum CPU speed", TEXT);
                frame.text(middle, 492.0, 13, &max, TEXT);
                frame.text(end, 492.0, 13, &proposed_limit, if automatic_current { TEXT } else { accent });
            }
            let changes_cap = saved_cap.is_some() || selected.id() != "custom";
            let preflight = if changes_cap && cpu_ranges.is_err() {
                cpu_ranges.err().unwrap_or_default().to_owned()
            } else if automatic_current {
                "Automatic is already active. No changes needed.".into()
            } else if !selected.editable() {
                "Review Automatic to see the limits for both power sources.".into()
            } else if source != diagnostics.source {
                "Preset edits are saved. Switch power source to apply here.".into()
            } else {
                requested.map_or_else(|| "Choose an energy preference or a CPU limit.".into(), |value| {
                    if has_knobs {
                        "Review the selected governor, Boost, and CPU settings before applying.".into()
                    } else if changes_cap && (value == "keep" || value == snapshot.epp.as_str()) {
                        "Review the selected CPU limit before applying.".into()
                    } else {
                        diagnostics.preflight(value, source, snapshot).replace(" → ", " to ")
                    }
                })
            };
            frame.text_clipped(40.0, 562.0, 14, &preflight, accent, width - 80.0);
            let eligible = if selected.editable() {
                (!changes_cap || range.is_some()) && diagnostics.apply_target(requested, source, snapshot, changes_cap || has_knobs).is_some()
            } else {
                !automatic_current && diagnostics.quick_target(selected, snapshot, presets).is_ok() && range.is_some()
            };
            if helper_available && eligible && !applying && !low_battery.blocks_manual_changes() {
                frame.button(40.0, APPLY_TOP, APPLY_WIDTH, "Review changes", false);
            }
            if low_battery.blocks_manual_changes() {
                frame.text_clipped(40.0, APPLY_TOP + 22.0, 13,
                    "Manual changes resume when low-battery protection is idle.", MUTED, width - 88.0);
            } else if !apply_message.is_empty() {
                frame.text_clipped(205.0, APPLY_TOP + 22.0, 13, apply_message, MUTED, width - 245.0);
            } else if !helper_available {
                frame.text(40.0, APPLY_TOP + 22.0, 13, "Apply requires the Vatra TLP helper.", MUTED);
            }
            return;
        }
        let card_width = (width - 64.0) * 0.56;
        let right = card_width + 40.0;
        frame.rounded(24.0, 82.0, card_width, 212.0, 16.0, panel);
        frame.rounded(right, 82.0, width - right - 24.0, 212.0, 16.0, panel);

        frame.text(44.0, 114.0, 17, "Battery", MUTED);
        if let Some(battery) = &snapshot.battery {
            let charging = battery.state.as_deref() == Some("Charging");
            let tone = if charging { GREEN } else if battery.percent.is_some_and(|n| n <= 20.0) {
                [255, 131, 121]
            } else { accent };
            frame.text(44.0, 184.0, 58, &reading(battery.percent, "%", 0), TEXT);
            frame.battery(232.0, 143.0, battery_fill, tone);
            let state = match battery.state.as_deref() {
                Some("Discharging") => "On battery",
                Some(state) => state,
                None => "State unavailable",
            };
            frame.text(46.0, 216.0, 18, state, tone);
            if !charging && battery.hours_remaining.is_some() {
                frame.text(46.0, 252.0, 17, &format!("{} remaining (estimated)", remaining(battery.hours_remaining)), TEXT);
            }
            let mut detail = format!("Battery health: {}", reading(battery.health, "%", 0));
            if let Some(stop) = battery.charge_end {
                detail.push_str(&format!("  ·  Charge limit: {stop:.0}%"));
            }
            frame.text(46.0, 275.0, 14, &detail, MUTED);
        } else {
            frame.text(44.0, 167.0, 24, "No battery detected", TEXT);
        }

        let x = right + 20.0;
        frame.text(x, 114.0, 17, "Battery power", MUTED);
        if let Some(battery) = &snapshot.battery {
            frame.text(x, 181.0, 43, &reading(battery.power, " W", 1), TEXT);
            let direction = match battery.state.as_deref() {
                Some("Charging") => "Power into battery",
                Some("Discharging") => "Power drawn from battery",
                _ => "Battery reading",
            };
            frame.text(x, 214.0, 15, direction, MUTED);
            frame.text(x, 241.0, 14, if battery.derived_power { "Calculated from voltage × current" }
                else if battery.power.is_some() { "Reported by the battery driver" }
                else { "Power reading unavailable" }, MUTED);
        }
        frame.text(x, 275.0, 14, &format!("CPU frequency limit: {}", snapshot.maximum), MUTED);

        frame.rounded(24.0, 310.0, width - 48.0, 68.0, 16.0, panel);
        frame.text(44.0, 337.0, 13, "Power mode", MUTED);
        let mode_label = if low_battery.active {
            let base = active_mode.map_or("TLP settings", Profile::name);
            format!("{base}  ·  Temporary Power Saver")
        } else { active_mode.map_or("No matching preset", Profile::name).into() };
        frame.text_clipped(44.0, 360.0, 18, &mode_label,
            if active_mode.is_some() || low_battery.active { accent } else { TEXT }, width - 240.0);
        let package_x = width * 0.51;
        frame.text(package_x, 337.0, 13, "CPU package · Average", MUTED);
        let package_value = match package_power.watts {
            Some(watts) => format!("{watts:.1} W"),
            None if package_power.available => "Measuring…".into(),
            None => "Unavailable".into(),
        };
        frame.text(package_x, 360.0, 16, &package_value, TEXT);
        frame.button(width - MODE_BUTTON_INSET, MODE_BUTTON_TOP, 132.0, "Change mode", false);

        let chart_bottom = (height - 24.0 - DISCHARGE_STATS_HEIGHT).min(CHART_TOP + 330.0);
        frame.rounded(24.0, CHART_TOP, width - 48.0, chart_bottom - CHART_TOP, 16.0, panel);
        frame.text(44.0, CHART_TOP + 32.0, 19, "Battery history", TEXT);
        for (index, metric) in Metric::ALL.into_iter().enumerate() {
            frame.button(metric_x(index), METRIC_TOP, metric_width(metric), metric.label(), metric == history_metric);
        }
        let slider_x = width - 207.0;
        frame.text(slider_x - 66.0, CHART_TOP + 33.0, 13, &format!("{range_minutes} min"), TEXT);
        frame.rounded(slider_x, SLIDER_TOP, SLIDER_WIDTH, 6.0, 3.0, rgb([47, 62, 79]));
        let thumb = SLIDER_WIDTH * (range_minutes - 1) as f32 / 9.0;
        frame.rounded(slider_x, SLIDER_TOP, thumb, 6.0, 3.0, rgb(accent));
        frame.rounded(slider_x + thumb - 7.0, SLIDER_TOP - 4.0, 14.0, 14.0, 7.0, rgb(accent));
        let plot_width = width - 128.0;
        let top = CHART_TOP + 73.0;
        let plot_height = chart_bottom - top - 29.0;
        let left = 78.0;
        let end = history::now();
        let seconds = (range_minutes * 60).min(WINDOW_SECONDS);
        let start = end.saturating_sub(seconds);
        let points = || history.points(history_metric, start, end);
        let mut readings = points().filter_map(|(_, value)| value);
        let first = readings.next();
        let (minimum, maximum) = readings.fold(
            (first.unwrap_or(0.0), first.unwrap_or(0.0)),
            |(minimum, maximum), value| (minimum.min(value), maximum.max(value)),
        );
        let (low, high) = match history_metric {
            Metric::Power => {
                let low = minimum.min(0.0).floor();
                let high = maximum.max(0.0).ceil();
                (low, if high == low { 1.0 } else { high })
            }
            Metric::Charge => (0.0, 100.0),
            Metric::Temperature => {
                let low = (minimum / 5.0).floor() * 5.0;
                let high = (maximum / 5.0).ceil() * 5.0;
                (low, high.max(low + 5.0))
            }
        };
        let (low, high) = (low as f32, high as f32);
        let value_y = |value: f64| top + plot_height * (high - value as f32) / (high - low);
        let point_x = |time: u64| left + plot_width * (time - start) as f32 / seconds as f32;
        let reference = if history_metric == Metric::Power && low < 0.0 && high > 0.0 {
            0.0
        } else {
            (low + high) / 2.0
        };
        let axis = rgb([69, 86, 105]);
        for value in [high, reference, low] {
            let y = value_y(f64::from(value));
            frame.rect(left, y, plot_width, 1.0, axis);
            if first.is_some() || history_metric != Metric::Temperature {
                let unit = history_metric.unit();
                let label = if value.fract() == 0.0 { format!("{value:.0} {unit}") } else { format!("{value:.1} {unit}") };
                frame.text(35.0, y + 4.0, 10, &label, MUTED);
            }
        }
        let mut path = PathBuilder::new();
        let mut previous = None;
        let hovered_time = frame.cursor.and_then(|(x, y)| {
            let x = x as f32;
            let y = y as f32;
            if !((left..=left + plot_width).contains(&x) && (top..=top + plot_height).contains(&y)) {
                return None;
            }
            Some(start + (seconds as f32 * (x - left) / plot_width).round() as u64)
        });
        let mut closest = None;
        for (time, value) in points() {
            let Some(value) = value else { previous = None; continue };
            let x = point_x(time);
            let y = value_y(value);
            if previous.is_some_and(|last| time - last <= 6) {
                path.line_to(x + SIDEBAR_WIDTH, y);
            } else {
                path.move_to(x + SIDEBAR_WIDTH, y);
                frame.rect(x - 1.0, y - 1.0, 2.0, 2.0, rgb(accent));
            }
            previous = Some(time);
            if let Some(target) = hovered_time {
                let distance = time.abs_diff(target);
                if distance <= 3 && closest.is_none_or(|(best, _, _)| distance < best) {
                    closest = Some((distance, time, value));
                }
            }
        }
        if let Some(path) = path.finish() {
            let mut paint = Paint::default();
            paint.set_color(rgb(accent));
            let stroke = Stroke { width: 2.0, ..Stroke::default() };
            frame.pixels.stroke_path(&path, &paint, &stroke, Transform::from_scale(scale, scale), None);
        }
        let subtitle = if let Some((_, time, value)) = closest {
            let x = point_x(time);
            frame.rect(x, top, 1.0, plot_height, axis);
            frame.rounded(x - 3.0, value_y(value) - 3.0, 6.0, 6.0, 3.0, rgb(accent));
            let age = end - time;
            format!("{value:.1} {}  ·  {}m {:02}s ago", history_metric.unit(), age / 60, age % 60)
        } else {
            match history_metric {
                Metric::Power => "Positive: charging  /  Negative: discharging",
                Metric::Charge => "Battery charge level",
                Metric::Temperature => "Battery temperature reported by the driver",
            }.into()
        };
        frame.text(44.0, CHART_TOP + 54.0, 13, &subtitle, MUTED);
        if first.is_none() {
            let message = match history_metric {
                Metric::Power => "Waiting for charge or discharge readings",
                Metric::Charge => "No battery charge readings in this range",
                Metric::Temperature if snapshot.battery.as_ref().is_some_and(|battery| battery.temperature.is_some()) =>
                    "Waiting for battery temperature readings",
                Metric::Temperature => "The battery driver is not reporting a temperature",
            };
            frame.text(left + 16.0, top + plot_height / 2.0, 13, message, MUTED);
        }
        let oldest = format!("{range_minutes} min ago");
        for (offset, label) in [(0.0, oldest.as_str()), (1.0, "Now")] {
            let label_offset = if offset == 1.0 { 24.0 } else { 0.0 };
            frame.text(left + plot_width * offset - label_offset, chart_bottom - 10.0, 11, label, MUTED);
        }

        let stats_top = chart_bottom + 12.0;
        frame.rounded(24.0, stats_top, width - 48.0, DISCHARGE_STATS_HEIGHT - 12.0, 16.0, panel);
        frame.text(44.0, stats_top + 23.0, 14, "Battery discharge · W", TEXT);
        let column_width = (width - 88.0) / 3.0;
        for (index, seconds) in DISCHARGE_WINDOWS.into_iter().enumerate() {
            let x = 44.0 + column_width * index as f32;
            let stats = history.discharge_stats(end, seconds);
            let (average, minimum, maximum, samples) = stats
                .map_or((None, None, None, 0), |stats| {
                    (Some(stats.average), Some(stats.minimum), Some(stats.maximum), stats.samples)
                });
            let label = format!("{} min · {samples} samples", seconds / 60);
            frame.text(x, stats_top + 46.0, 13, &label, MUTED);
            frame.text(x, stats_top + 69.0, 17, &format!("Avg {}", reading(average, "", 1)), accent);
            frame.text(x, stats_top + 91.0, 13, &format!(
                "Min {}  ·  Max {}", reading(minimum, "", 1), reading(maximum, "", 1),
            ), TEXT);
        }
    }
}

impl Frame<'_> {
    fn draw_tuning(&mut self, width: f32, tab: DeviceTab, state: TuningView<'_>, message: &str) {
        let muted = width - 88.0;
        if tab == DeviceTab::Cpu {
            self.text(44.0, 121.0, 20, "CPU controls", TEXT);
            match state.cpu {
                Ok(cpu) => {
                    let boost = match cpu.boost.first.as_str() { "0" => "Off", "1" => "On", "mixed" => "Mixed", _ => "Unavailable" };
                    self.text(44.0, 173.0, 15, &format!("Boost · {boost}"), TEXT);
                    if state.editable && cpu.boost.editable() {
                        for (index, (value, label)) in [("0", "Off"), ("1", "On")].into_iter().enumerate() {
                            self.button(wifi_x(index), BOOST_Y, 84.0, label, cpu.boost.first == value);
                        }
                    } else if !cpu.boost.blocked.is_empty() {
                        self.text_clipped(208.0, 173.0, 13, &cpu.boost.blocked, MUTED, width - 252.0);
                    }
                    let governor = if cpu.governor.first == "-" { "Unavailable" } else { &cpu.governor.first };
                    self.text(44.0, 213.0, 15, &format!("Governor · {governor}"), TEXT);
                    if state.editable && cpu.governor.editable() {
                        for (index, label) in cpu.governor.second.split(',').filter(|label| !label.is_empty()).enumerate() {
                            let (x, y) = governor_position(index);
                            self.button(x, y, 128.0, label, cpu.governor.first == label);
                        }
                    } else if !cpu.governor.blocked.is_empty() {
                        self.text_clipped(44.0, 242.0, 13, &cpu.governor.blocked, MUTED, muted);
                    }
                    let note = if state.editable { "Live settings · TLP may reapply its saved CPU policy." }
                        else { "Changes are available when low-battery protection is idle." };
                    self.text_clipped(44.0, 327.0, 13, note, MUTED, muted);
                }
                Err(error) => self.text_clipped(44.0, 164.0, 14, error, MUTED, muted),
            }
        } else {
            self.text(44.0, 121.0, 20, "Battery charge thresholds", TEXT);
            match state.charge {
                Ok(status) => {
                    for (index, label) in ["Start charging", "Stop charging"].into_iter().enumerate() {
                        let y = threshold_y(index);
                        self.text(44.0, y + 22.0, 15, label, TEXT);
                        if let Some(value) = state.draft[index] {
                            self.text(267.0, y + 22.0, 16, &format!("{value}%"), self.accent);
                            let live = status.thresholds()[index].unwrap_or(value);
                            if live != value { self.text(388.0, y + 22.0, 13, &format!("Live: {live}%"), MUTED); }
                            if state.editable && status.editable() {
                                self.button(208.0, y, 40.0, "−", false);
                                self.button(331.0, y, 40.0, "+", false);
                            }
                        } else {
                            self.text(208.0, y + 22.0, 14, "Unavailable", MUTED);
                        }
                    }
                    if state.editable && status.editable() && status.thresholds() != state.draft {
                        self.button(44.0, CHARGE_REVIEW_Y, 170.0, "Review thresholds", true);
                    }
                    let note = if !status.blocked.is_empty() { &status.blocked }
                        else if !state.editable { "Changes are available when low-battery protection is idle." }
                        else { "Use − or + to adjust the supported thresholds, then review the change." };
                    self.text_clipped(44.0, 327.0, 13, note, MUTED, muted);
                    if !status.device.is_empty() {
                        self.text_clipped(width - 265.0, 122.0, 13, &status.device, MUTED, 108.0);
                    }
                }
                Err(error) => self.text_clipped(44.0, 164.0, 14, error, MUTED, muted),
            }
        }
        self.text_clipped(44.0, 377.0, 14, message, self.accent, muted);
    }
}

const OVERLAY_ACTION_TOP: f32 = 429.0;

fn wifi_x(index: usize) -> f32 { 208.0 + index as f32 * 92.0 }
fn wifi_y(index: usize) -> f32 { 177.0 + index as f32 * 55.0 }

const BRIGHTNESS_LEFT: f32 = 48.0;
const BRIGHTNESS_TOP: f32 = 441.0;

fn brightness_track(width: f32) -> f32 { (width - 96.0).max(1.0) }

pub fn brightness_hit(width: f64, x: f64, y: f64) -> bool {
    let left = f64::from(BRIGHTNESS_LEFT);
    let top = f64::from(BRIGHTNESS_TOP);
    (left - 8.0..=left + f64::from(brightness_track(width as f32)) + 8.0).contains(&x)
        && (top - 12.0..=top + 18.0).contains(&y)
}

pub fn brightness_percent(width: f64, x: f64) -> u8 {
    let position = (x - f64::from(BRIGHTNESS_LEFT)) / f64::from(brightness_track(width as f32));
    (position.clamp(0.0, 1.0) * 100.0).round().max(1.0) as u8
}

const USB_TOP: f32 = 385.0;
fn usb_x(width: f32, index: usize) -> f32 { width - 220.0 + index as f32 * 92.0 }

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum DeviceTab { Peripherals, Display, Cpu, Battery }

impl DeviceTab {
    const ALL: [Self; 4] = [Self::Peripherals, Self::Display, Self::Cpu, Self::Battery];
    fn label(self) -> &'static str {
        match self {
            Self::Peripherals => "Peripherals",
            Self::Display => "Display",
            Self::Cpu => "CPU",
            Self::Battery => "Battery",
        }
    }
}

fn device_tab_x(index: usize) -> f32 { 170.0 + index as f32 * 132.0 }
fn abm_x(index: usize) -> f32 { 208.0 + index as f32 * 57.0 }

pub enum DeviceEdit {
    Refresh, Tab(DeviceTab), Wifi(&'static str, &'static str), Usb(&'static str), Abm(&'static str, &'static str),
    CpuBoost(&'static str), Governor(usize), Threshold(usize, i8), ReviewThresholds,
}

#[derive(Clone, Copy)]
pub struct TuningView<'a> {
    pub cpu: Result<&'a tuning::Cpu, &'a str>,
    pub charge: Result<&'a tuning::OptionState, &'a str>,
    pub draft: [Option<u8>; 2],
    pub editable: bool,
}

const BOOST_Y: f32 = 151.0;
const CHARGE_REVIEW_Y: f32 = 267.0;

fn governor_position(index: usize) -> (f32, f32) {
    (44.0 + 139.0 * (index % 4) as f32, 225.0 + 40.0 * (index / 4) as f32)
}

fn threshold_y(index: usize) -> f32 { 153.0 + 52.0 * index as f32 }

fn tuning_hit(x: f64, y: f64, tab: DeviceTab, state: TuningView<'_>) -> Option<DeviceEdit> {
    if !state.editable { return None; }
    if tab == DeviceTab::Cpu {
        let cpu = state.cpu.ok()?;
        if cpu.boost.editable() {
            for (index, level) in ["0", "1"].into_iter().enumerate() {
                if cpu.boost.first != level && hit(x, y, wifi_x(index), BOOST_Y, 84.0) {
                    return Some(DeviceEdit::CpuBoost(level));
                }
            }
        }
        if cpu.governor.editable() {
            for (index, label) in cpu.governor.second.split(',').enumerate() {
                let (left, top) = governor_position(index);
                if !label.is_empty() && cpu.governor.first != label && hit(x, y, left, top, 128.0) {
                    return Some(DeviceEdit::Governor(index));
                }
            }
        }
    } else if state.charge.ok()?.editable() {
        for (index, value) in state.draft.into_iter().enumerate() {
            if value.is_some() {
                for (left, delta) in [(208.0, -5), (331.0, 5)] {
                    if hit(x, y, left, threshold_y(index), 40.0) {
                        return Some(DeviceEdit::Threshold(index, delta));
                    }
                }
            }
        }
        if state.charge.ok()?.thresholds() != state.draft && hit(x, y, 44.0, CHARGE_REVIEW_Y, 170.0) {
            return Some(DeviceEdit::ReviewThresholds);
        }
    }
    None
}

pub fn device_hit(width: f64, x: f64, y: f64, tab: DeviceTab, (wifi, usb, abm): (bool, bool, bool),
    tuning: TuningView<'_>) -> Option<DeviceEdit> {
    for (index, option) in DeviceTab::ALL.into_iter().enumerate() {
        if hit(x, y, device_tab_x(index), 26.0, 124.0) {
            return Some(DeviceEdit::Tab(option));
        }
    }
    if hit(x, y, width as f32 - 151.0, 99.0, 107.0) {
        return Some(DeviceEdit::Refresh);
    }
    if matches!(tab, DeviceTab::Cpu | DeviceTab::Battery) {
        return tuning_hit(x, y, tab, tuning);
    }
    if tab == DeviceTab::Display {
        if abm {
            for (index, source) in ["AC", "BAT"].into_iter().enumerate() {
                for (option, level) in ["0", "1", "2", "3", "4"].into_iter().enumerate() {
                    if hit(x, y, abm_x(option), wifi_y(index), 49.0) {
                        return Some(DeviceEdit::Abm(source, level));
                    }
                }
            }
        }
        return None;
    }
    if wifi {
        for (index, source) in ["AC", "BAT"].into_iter().enumerate() {
            for (option, value) in ["off", "on"].into_iter().enumerate() {
                if hit(x, y, wifi_x(option), wifi_y(index), 84.0) {
                    return Some(DeviceEdit::Wifi(source, value));
                }
            }
        }
    }
    if usb {
        for (index, value) in ["0", "1"].into_iter().enumerate() {
            if hit(x, y, usb_x(width as f32, index), USB_TOP, 84.0) {
                return Some(DeviceEdit::Usb(value));
            }
        }
    }
    None
}

pub fn github_hit(x: f64, y: f64) -> bool { hit(x, y, 44.0, 264.0, 132.0) }

pub fn overlay_hit(x: f64, y: f64) -> Option<bool> {
    if hit(x, y, 44.0, OVERLAY_ACTION_TOP, 132.0) {
        Some(false)
    } else if hit(x, y, 190.0, OVERLAY_ACTION_TOP, 152.0) {
        Some(true)
    } else {
        None
    }
}

const MODE_HEIGHT: f32 = 108.0;
const CHART_TOP: f32 = 394.0;
const DISCHARGE_STATS_HEIGHT: f32 = 120.0;
const METRIC_TOP: f32 = CHART_TOP + 10.0;
const METRIC_WIDTH: f32 = 104.0;

fn metric_x(index: usize) -> f32 {
    190.0 + 93.0 * index as f32
}

fn metric_width(metric: Metric) -> f32 {
    if metric == Metric::Temperature { METRIC_WIDTH } else { 87.0 }
}

pub fn metric_hit(x: f64, y: f64) -> Option<Metric> {
    Metric::ALL.into_iter().enumerate()
        .find(|(index, metric)| hit(x, y, metric_x(*index), METRIC_TOP, metric_width(*metric)))
        .map(|(_, metric)| metric)
}
const SLIDER_TOP: f32 = CHART_TOP + 25.0;
const SLIDER_WIDTH: f32 = 156.0;
const MODE_BUTTON_TOP: f32 = 327.0;
const MODE_BUTTON_INSET: f32 = 176.0;

fn mode_card(width: f32, index: usize) -> (f32, f32, f32) {
    let card = (width - 64.0) / 2.0;
    (24.0 + (card + 16.0) * (index % 2) as f32, 133.0 + 124.0 * (index / 2) as f32, card)
}

const LOW_BATTERY_BUTTON_Y: f32 = 520.0;

pub enum LowBatteryEdit { Toggle, Retry, Threshold }

pub fn low_battery_hit(
    width: f64, x: f64, y: f64, low_battery: &LowBattery, applying: bool, helper: bool,
) -> Option<LowBatteryEdit> {
    let top = f64::from(LOW_BATTERY_BUTTON_Y);
    if applying || low_battery.pending || !(top..top + f64::from(BUTTON_HEIGHT)).contains(&y) {
        return None;
    }
    if (helper || low_battery.enabled()) && (width - 161.0..width - 45.0).contains(&x) {
        Some(LowBatteryEdit::Toggle)
    } else if !low_battery.running() && (width - 256.0..width - 172.0).contains(&x) {
        Some(LowBatteryEdit::Threshold)
    } else if helper && low_battery.enabled() && !low_battery.running()
        && (width - 351.0..width - 267.0).contains(&x)
    {
        Some(LowBatteryEdit::Retry)
    } else {
        None
    }
}

pub fn quick_mode_hit(width: f64, x: f64, y: f64) -> Option<Profile> {
    Profile::QUICK.into_iter().enumerate().find(|(index, _)| {
        let (left, top, card) = mode_card(width as f32, *index);
        (f64::from(left)..f64::from(left + card)).contains(&x)
            && (f64::from(top)..f64::from(top + MODE_HEIGHT)).contains(&y)
    }).map(|(_, mode)| mode)
}

pub fn slider_hit(width: f64, x: f64, y: f64) -> bool {
    (width - 217.0..=width - 41.0).contains(&x) && (f64::from(SLIDER_TOP - 15.0)..=f64::from(SLIDER_TOP + 20.0)).contains(&y)
}

pub fn slider_minutes(width: f64, x: f64) -> u64 {
    1 + (((x - (width - 207.0)) / f64::from(SLIDER_WIDTH)).clamp(0.0, 1.0) * 9.0).round() as u64
}

const HEADER_INSET: f32 = 156.0;
const PROFILE_WIDTH: f32 = 124.0;
const BUTTON_HEIGHT: f32 = 34.0;
const APPLY_TOP: f32 = 582.0;
const APPLY_WIDTH: f32 = 148.0;

pub fn hits_apply(x: f64, y: f64) -> bool {
    (40.0..f64::from(40.0 + APPLY_WIDTH)).contains(&x)
        && (f64::from(APPLY_TOP)..f64::from(APPLY_TOP + BUTTON_HEIGHT)).contains(&y)
}

const SOURCE_TOP: f32 = 94.0;
const SOURCE_WIDTH: f32 = 108.0;
const REFRESH_INSET: f32 = 126.0;
const REFRESH_WIDTH: f32 = 86.0;

fn source_x(width: f32, index: usize) -> f32 {
    width - 358.0 + 116.0 * index as f32
}

pub fn source_hit(width: f64, x: f64, y: f64) -> Option<PowerSource> {
    PowerSource::ALL.into_iter().enumerate()
        .find(|(index, _)| hit(x, y, source_x(width as f32, *index), SOURCE_TOP, SOURCE_WIDTH))
        .map(|(_, source)| source)
}

pub fn hits_refresh(width: f64, x: f64, y: f64) -> bool {
    hit(x, y, width as f32 - REFRESH_INSET, SOURCE_TOP, REFRESH_WIDTH)
}

fn hit(x: f64, y: f64, left: f32, top: f32, width: f32) -> bool {
    (f64::from(left)..f64::from(left + width)).contains(&x)
        && (f64::from(top)..f64::from(top + BUTTON_HEIGHT)).contains(&y)
}

fn profile_x(index: usize) -> f32 {
    40.0 + index as f32 * (PROFILE_WIDTH + 8.0)
}

const PROFILE_BOOST_Y: f32 = 296.0;
const PROFILE_GOVERNOR_Y: f32 = 338.0;

fn profile_boost_x(index: usize) -> f32 { [135.0, 258.0, 324.0][index] }
fn profile_governor_x(index: usize) -> f32 { 257.0 + index as f32 * 79.0 }

pub enum ProfileKnob { Boost(Option<&'static str>), Governor(Option<usize>) }

pub fn profile_knob_hit(x: f64, y: f64, cpu: Option<&tuning::Cpu>) -> Option<ProfileKnob> {
    if hit(x, y, 135.0, PROFILE_BOOST_Y, 115.0) {
        return Some(ProfileKnob::Boost(None));
    }
    if hit(x, y, 135.0, PROFILE_GOVERNOR_Y, 115.0) {
        return Some(ProfileKnob::Governor(None));
    }
    if let Some(cpu) = cpu {
        if cpu.supports_preset_boost() {
            for (index, value) in ["0", "1"].into_iter().enumerate() {
                if hit(x, y, profile_boost_x(index + 1), PROFILE_BOOST_Y, 58.0) {
                    return Some(ProfileKnob::Boost(Some(value)));
                }
            }
        }
        if cpu.governor.editable() {
            for (index, _) in cpu.governors().enumerate() {
                if hit(x, y, profile_governor_x(index), PROFILE_GOVERNOR_Y, 76.0) {
                    return Some(ProfileKnob::Governor(Some(index)));
                }
            }
        }
    }
    None
}

const CAP_TOP: f32 = 253.0;
const CAP_TRACK_START: f64 = 396.0;
const CAP_TRACK_END: f64 = 542.0;

pub enum CapEdit { Lower, Raise, Set(f64), Reset }

pub fn cap_edit_hit(x: f64, y: f64) -> Option<CapEdit> {
    if hit(x, y, 194.0, CAP_TOP, 32.0) {
        Some(CapEdit::Lower)
    } else if hit(x, y, 342.0, CAP_TOP, 32.0) {
        Some(CapEdit::Raise)
    } else if hit(x, y, 558.0, CAP_TOP, 132.0) {
        Some(CapEdit::Reset)
    } else if hit(x, y, CAP_TRACK_START as f32 - 5.0, CAP_TOP, (CAP_TRACK_END - CAP_TRACK_START) as f32 + 10.0) {
        Some(CapEdit::Set(((x - CAP_TRACK_START) / (CAP_TRACK_END - CAP_TRACK_START)).clamp(0.0, 1.0)))
    } else {
        None
    }
}

const EDIT_TOP: f32 = 202.0;
const EPP_WIDTH: f32 = 139.0;
const RESET_X: f32 = 628.0;
const RESET_WIDTH: f32 = 72.0;

fn epp_x(index: usize) -> f32 {
    40.0 + index as f32 * (EPP_WIDTH + 8.0)
}

pub fn epp_edit_hit(x: f64, y: f64) -> Option<Option<usize>> {
    if hit(x, y, RESET_X, EDIT_TOP, RESET_WIDTH) {
        return Some(None);
    }
    (0..EPP_OPTIONS.len()).find(|&index| hit(x, y, epp_x(index), EDIT_TOP, EPP_WIDTH)).map(Some)
}

pub fn tray_hit(width: f64, x: f64, y: f64) -> bool {
    hit(x, y, width as f32 - HEADER_INSET, 24.0, 132.0)
}

pub fn navigation_hit(width: f64, x: f64, y: f64, in_profiles: bool) -> bool {
    let (inset, top) = if in_profiles { (HEADER_INSET, 24.0) } else { (MODE_BUTTON_INSET, MODE_BUTTON_TOP) };
    hit(x, y, width as f32 - inset, top, 132.0)
}

pub fn click_target(width: f64, x: f64, y: f64, in_profiles: bool) -> Option<Option<usize>> {
    if !in_profiles && navigation_hit(width, x, y, false) {
        return Some(Some(0));
    }
    if in_profiles {
        return (0..Profile::ALL.len())
            .find(|&index| hit(x, y, profile_x(index), 158.0, PROFILE_WIDTH))
            .map(Some);
    }
    None
}

fn reading(value: Option<f64>, unit: &str, digits: usize) -> String {
    value.map(|n| format!("{n:.digits$}{unit}")).unwrap_or_else(|| "—".into())
}

fn remaining(hours: Option<f64>) -> String {
    hours.map(|value| {
        let minutes = (value * 60.0).round() as u64;
        format!("{}h {}m", minutes / 60, minutes % 60)
    }).unwrap_or_else(|| "Unavailable".into())
}

struct Frame<'a> {
    pixels: &'a mut Pixmap,
    dashboard: &'a mut Dashboard,
    scale: f32,
    cursor: Option<(f64, f64)>,
    offset: f32,
    accent: [u8; 3],
}

fn rgb([r, g, b]: [u8; 3]) -> Color {
    Color::from_rgba8(r, g, b, 255)
}

impl Frame<'_> {
    fn color_wheel(&mut self) {
        let Some(wheel) = &self.dashboard.wheel else { return };
        self.pixels.draw_pixmap(WHEEL_LEFT as i32 + self.offset as i32, WHEEL_TOP as i32,
            wheel.as_ref(), &PixmapPaint::default(), Transform::from_scale(self.scale, self.scale), None);
    }

    fn hovered(&self, x: f32, y: f32, width: f32, height: f32) -> bool {
        self.cursor.is_some_and(|(px, py)| {
            (f64::from(x)..f64::from(x + width)).contains(&px)
                && (f64::from(y)..f64::from(y + height)).contains(&py)
        })
    }

    fn rounded(&mut self, x: f32, y: f32, w: f32, h: f32, r: f32, color: Color) {
        if w <= 0.0 || h <= 0.0 { return; }
        let r = r.min(w / 2.0).min(h / 2.0);
        let x = x + self.offset;
        let (right, bottom) = (x + w, y + h);
        let mut shape = PathBuilder::new();
        shape.move_to(x + r, y);
        shape.line_to(right - r, y);
        shape.quad_to(right, y, right, y + r);
        shape.line_to(right, bottom - r);
        shape.quad_to(right, bottom, right - r, bottom);
        shape.line_to(x + r, bottom);
        shape.quad_to(x, bottom, x, bottom - r);
        shape.line_to(x, y + r);
        shape.quad_to(x, y, x + r, y);
        shape.close();
        if let Some(path) = shape.finish() {
            let mut paint = Paint::default();
            paint.set_color(color);
            paint.anti_alias = true;
            self.pixels.fill_path(&path, &paint, tiny_skia::FillRule::Winding,
                Transform::from_scale(self.scale, self.scale), None);
        }
    }

    fn battery(&mut self, x: f32, y: f32, level: Option<f64>, tone: [u8; 3]) {
        self.rounded(x + 67.0, y + 12.0, 6.0, 12.0, 2.0, rgb(MUTED));
        self.rounded(x, y, 66.0, 36.0, 8.0, rgb(MUTED));
        self.rounded(x + 2.0, y + 2.0, 62.0, 32.0, 6.0, rgb([24, 33, 44]));
        if let Some(level) = level {
            self.rounded(x + 5.0, y + 5.0, 56.0 * level as f32 / 100.0, 26.0, 4.0, rgb(tone));
        }
    }

    fn mode_icon(&mut self, mode: Profile, x: f32, y: f32) {
        let x = x + self.offset;
        let points: &[(f32, f32)] = match mode {
            Profile::Automatic => &[(2., 6.), (14., 6.), (11., 3.), (14., 6.), (11., 9.),
                (14., 6.), (14., 14.), (2., 14.), (5., 11.), (2., 14.), (5., 17.)],
            Profile::Balanced => &[(1., 13.), (5., 13.), (8., 5.), (12., 15.), (16., 9.), (19., 9.)],
            Profile::Performance => &[(11., 0.), (3., 11.), (9., 11.), (7., 19.), (17., 7.), (11., 7.), (11., 0.)],
            Profile::PowerSaver => &[(2., 17.), (4., 8.), (15., 3.), (13., 13.), (7., 16.), (3., 16.), (10., 8.)],
            Profile::Custom => return,
        };
        let mut icon = PathBuilder::new();
        for (index, &(px, py)) in points.iter().enumerate() {
            if index == 0 { icon.move_to(x + px, y + py); }
            else { icon.line_to(x + px, y + py); }
        }
        if let Some(path) = icon.finish() {
            let mut paint = Paint::default();
            paint.set_color(rgb(self.accent));
            paint.anti_alias = true;
            self.pixels.stroke_path(&path, &paint, &Stroke { width: 1.7, ..Stroke::default() },
                Transform::from_scale(self.scale, self.scale), None);
        }
    }

    fn button(&mut self, x: f32, y: f32, width: f32, text: &str, selected: bool) {
        let background = if selected { rgb(self.accent.map(|channel| channel / 4)) }
            else if self.hovered(x, y, width, BUTTON_HEIGHT) { rgb([56, 75, 93]) }
            else { rgb([37, 55, 73]) };
        self.rounded(x, y, width, BUTTON_HEIGHT, 8.0, background);
        let color = if selected { self.accent } else { TEXT };
        self.text_clipped(x + 12.0, y + 22.0, 14, text, color, width - 22.0);
    }

    fn rect(&mut self, x: f32, y: f32, width: f32, height: f32, color: Color) {
        if let Some(rect) = Rect::from_xywh(x + self.offset, y, width, height) {
            let mut paint = Paint::default();
            paint.set_color(color);
            self.pixels.fill_rect(rect, &paint, Transform::from_scale(self.scale, self.scale), None);
        }
    }

    fn rows(&mut self, x: f32, start_y: f32, rows: &[String]) {
        for (index, row) in rows.iter().enumerate() {
            self.text(x, start_y + index as f32 * 23.0, 14, row, TEXT);
        }
    }

    fn text_clipped(&mut self, x: f32, y: f32, size: u16, text: &str, color: [u8; 3], width: f32) {
        let size_px = (size as f32 * self.scale).round();
        let font = &self.dashboard.font;
        let advance = |ch| font.metrics(ch, size_px).advance_width;
        let allowed = width * self.scale;
        if text.chars().map(advance).sum::<f32>() <= allowed {
            self.text(x, y, size, text, color);
            return;
        }
        let mut remaining = allowed - 3.0 * advance('.');
        let mut clipped = String::new();
        for ch in text.chars() {
            remaining -= advance(ch);
            if remaining < 0.0 { break; }
            clipped.push(ch);
        }
        clipped.push_str("...");
        self.text(x, y, size, &clipped, color);
    }

    fn text(&mut self, x: f32, y: f32, size: u16, text: &str, color: [u8; 3]) {
        let size = (size as f32 * self.scale).round() as u16;
        let mut x = (x + self.offset) * self.scale;
        let baseline = (y * self.scale).round() as i32;
        let (width, height) = (self.pixels.width() as usize, self.pixels.height() as usize);
        let canvas = self.pixels.data_mut();
        let font = &self.dashboard.font;
        for ch in text.chars() {
            let ch = if font.has_glyph(ch) { ch } else {
                match ch { '·' => '.', '–' | '—' | '−' => '-', '→' => '>', '×' => 'x', _ => '?' }
            };
            let (metrics, glyph) = self.dashboard.glyphs.entry((ch, size))
                .or_insert_with(|| font.rasterize(ch, size as f32));
            let left = x.round() as i32 + metrics.xmin;
            let top = baseline - metrics.height as i32 - metrics.ymin;
            for (row, coverage) in glyph.chunks(metrics.width.max(1)).enumerate() {
                let y = top + row as i32;
                if y < 0 || y as usize >= height { continue; }
                for (col, alpha) in coverage.iter().copied().enumerate() {
                    let x = left + col as i32;
                    if alpha == 0 || x < 0 || x as usize >= width { continue; }
                    let offset = (y as usize * width + x as usize) * 4;
                    let alpha = u16::from(alpha);
                    for (target, source) in canvas[offset..offset + 3].iter_mut().zip(color) {
                        *target = ((u16::from(source) * alpha + u16::from(*target) * (255 - alpha)) / 255) as u8;
                    }
                }
            }
            x += metrics.advance_width;
        }
    }
}
