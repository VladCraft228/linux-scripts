mod appearance;
mod dashboard;
mod history;
mod instance;
mod low_battery;
mod telemetry;
mod tray;
mod wifi;
mod abm;
mod backlight;
mod package_power;
mod tuning;
#[path = "tray/gio.rs"]
mod gio;
mod usb;
mod profiles;
mod presets;

use appearance::Appearance;
use tray::Indicator;
use dashboard::{Dashboard, Page, SIDEBAR_WIDTH};
use history::{History, Metric, Sample};
use profiles::{Diagnostics, PowerSource, Profile};
use presets::{CpuRange, Presets, EPP_OPTIONS};
use std::sync::mpsc::{self, Receiver, TryRecvError};
use std::{num::NonZeroU32, path::Path, rc::Rc, time::{Duration, Instant}};
use telemetry::Snapshot;
use tiny_skia::Pixmap;
use winit::{
    application::ApplicationHandler,
    dpi::LogicalSize,
    event::{ElementState, MouseButton, WindowEvent},
    keyboard::{Key, NamedKey},
    event_loop::{ActiveEventLoop, ControlFlow, EventLoop, EventLoopProxy},
    platform::{wayland::WindowAttributesExtWayland, x11::WindowAttributesExtX11},
    window::{CursorIcon, Icon, UserAttentionType, Window, WindowId},
};

const SAMPLE_INTERVAL: Duration = Duration::from_secs(2);
fn tlp_helper() -> Option<&'static str> {
    #[cfg(feature = "test-support")]
    if std::env::var_os("VATRA_TEST_SYSFS").is_some() { return None; }
    ["/usr/libexec/vatra-tlp-helper", "/usr/local/libexec/vatra-tlp-helper"]
        .into_iter().find(|path| Path::new(path).is_file())
}

fn read_snapshot() -> Snapshot {
    #[cfg(feature = "test-support")]
    if let Some(root) = std::env::var_os("VATRA_TEST_SYSFS") {
        return Snapshot::read(Path::new(&root));
    }
    Snapshot::read(Path::new("/sys"))
}

struct App {
    surface: Option<softbuffer::Surface<Rc<Window>, Rc<Window>>>,
    window: Option<Rc<Window>>,
    window_lock_path: std::path::PathBuf,
    panel_mode_path: std::path::PathBuf,
    published_panel_mode: Option<&'static str>,
    window_lock: Option<std::fs::File>,
    canvas: Option<Pixmap>,
    dashboard: Dashboard,
    snapshot: Snapshot,
    package_power: package_power::PackagePower,
    history: History,
    next_sample: Instant,
    error: Option<String>,
    profile: Option<usize>,
    advanced: bool,
    preview_source: Option<PowerSource>,
    presets: Presets,
    cpu_ranges: Result<[CpuRange; 2], String>,
    diagnostics: Option<Diagnostics>,
    power_refresh_attempts: u8,
    cursor: Option<(f64, f64)>,
    range_minutes: u64,
    history_metric: Metric,
    wifi: Result<wifi::Status, String>,
    usb: Result<usb::Status, String>,
    abm: Result<abm::Status, String>,
    backlight: backlight::Control,
    tuning_cpu: Result<tuning::Cpu, String>,
    charge: Result<tuning::OptionState, String>,
    charge_draft: [Option<u8>; 2],
    device_tab: dashboard::DeviceTab,
    dragging_range: bool,
    battery_transition: Option<(f64, f64, Instant)>,
    next_frame: Instant,
    review: Option<dashboard::Review>,
    auxiliary: Option<Page>,
    appearance: Appearance,
    apply_result: Option<Receiver<String>>,
    apply_message: String,
    low_battery: low_battery::LowBattery,
    resume_low_battery: bool,
    quit_after_low_battery: bool,
    proxy: EventLoopProxy<AppEvent>,
    indicator: Indicator,
    xfce_panel_available: bool,
    xfce_panel_visible: Option<bool>,
    xfce_panel_probe_pending: bool,
    closing_panel_window: Option<WindowId>,
    tray: Option<tray::Tray>,
    tray_generation: u64,
    tray_deadline: Option<Instant>,
    start_in_tray: bool,
    startup_request: Option<instance::Request>,
}

impl App {
    fn sample(&mut self) {
        let snapshot = read_snapshot();
        if self.window.is_some() {
            #[cfg(feature = "test-support")]
            let root = std::env::var_os("VATRA_TEST_SYSFS").map(std::path::PathBuf::from);
            #[cfg(not(feature = "test-support"))]
            let root: Option<std::path::PathBuf> = None;
            self.package_power.sample(root.as_deref().unwrap_or_else(|| Path::new("/sys")));
        }
        let source_changed = snapshot.external_power != self.snapshot.external_power;
        if source_changed {
            self.power_refresh_attempts = 3;
            self.review = None;
            if self.apply_result.is_none() {
                self.apply_message.clear();
            }
        }
        let old_level = self.snapshot.battery.as_ref().and_then(|battery| battery.percent);
        let new_level = snapshot.battery.as_ref().and_then(|battery| battery.percent);
        if old_level != new_level {
            self.battery_transition = old_level.zip(new_level)
                .map(|(from, to)| (from, to, Instant::now()));
        }
        self.snapshot = snapshot;
        if self.power_refresh_attempts > 0 && self.apply_result.is_none() {
            let diagnostics = self.read_diagnostics();
            self.power_refresh_attempts -= 1;
            if diagnostics.source.is_some() {
                self.power_refresh_attempts = 0;
            }
            self.diagnostics = Some(diagnostics);
            if self.auxiliary == Some(Page::Devices) { self.refresh_devices(); }
            if self.advanced { self.refresh_cpu_ranges(); }
        }
        let sample = self.snapshot.battery.as_ref().map_or_else(Sample::default, |battery| Sample {
            watts: battery.signed_power(),
            percent: battery.percent,
            temperature: battery.temperature,
        });
        self.history.record(history::now(), sample);
        if self.showing_display() && self.window.is_some() && self.backlight.pending.is_none() {
            self.backlight.refresh();
        }
        self.update_tray();
        self.probe_xfce_panel();
        self.next_sample = Instant::now() + SAMPLE_INTERVAL;
    }

    fn open(&mut self, event_loop: &ActiveEventLoop) -> Result<(), Box<dyn std::error::Error>> {
        let icon = Icon::from_rgba(include_bytes!("../assets/vatra.rgba").to_vec(), 64, 64)?;
        let attributes = Window::default_attributes()
            .with_title("Vatra")
            .with_window_icon(Some(icon))
            .with_inner_size(LogicalSize::new(1060, 760))
            .with_min_inner_size(LogicalSize::new(920, 710));
        let attributes = WindowAttributesExtX11::with_name(attributes, "vatra", "vatra");
        let attributes = WindowAttributesExtWayland::with_name(attributes, "vatra", "vatra");
        let window = Rc::new(event_loop.create_window(attributes)?);
        let context = softbuffer::Context::new(Rc::clone(&window))?;
        self.surface = Some(softbuffer::Surface::new(&context, Rc::clone(&window))?);
        window.request_redraw();
        self.window = Some(window);
        match instance::lock_window(&self.window_lock_path) {
            Ok(lock) => self.window_lock = Some(lock),
            Err(error) => eprintln!("Could not publish Vatra window state: {error}"),
        }
        Ok(())
    }

    fn render(&mut self) -> Result<(), Box<dyn std::error::Error>> {
        let indicator_status = self.indicator_status();
        let can_edit_wifi = self.can_edit_wifi();
        let can_edit_usb = self.can_edit_usb();
        let can_edit_abm = self.can_edit_abm();
        let can_tune = self.can_apply_mode();
        let (Some(window), Some(surface)) = (&self.window, &mut self.surface) else { return Ok(()) };
        let size = window.inner_size();
        let (Some(width), Some(height)) = (NonZeroU32::new(size.width), NonZeroU32::new(size.height)) else {
            return Ok(());
        };
        if !self.canvas.as_ref().is_some_and(|p| p.width() == size.width && p.height() == size.height) {
            surface.resize(width, height)?;
            self.canvas = Some(Pixmap::new(size.width, size.height).ok_or("Invalid canvas size")?);
        }
        let Some(canvas) = &mut self.canvas else { return Ok(()) };
        let battery_fill = self.battery_transition.map(|(from, to, start)| {
            let fraction = (start.elapsed().as_secs_f64() / 0.32).min(1.0);
            from + (to - from) * (1.0 - (1.0 - fraction).powi(3))
        }).or_else(|| self.snapshot.battery.as_ref().and_then(|battery| battery.percent));
        let animation_phase = 1.0 - (self.next_sample.saturating_duration_since(Instant::now())
            .as_secs_f32() / SAMPLE_INTERVAL.as_secs_f32()).clamp(0.0, 1.0);
        let active_mode = if self.low_battery.active {
            self.diagnostics.as_ref().and_then(Diagnostics::saved_mode)
        } else { active_mode(self.diagnostics.as_ref(), &self.snapshot, &self.presets) };
        self.dashboard.draw(
            canvas, window.scale_factor() as f32, &self.snapshot, &self.history,
            self.profile.zip(self.diagnostics.as_ref()),
            active_mode,
            self.indicator,
            self.xfce_panel_available,
            indicator_status,
            self.advanced,
            self.preview_source,
            &self.presets,
            self.cpu_ranges.as_ref().map_err(String::as_str),
            &self.apply_message,
            self.apply_result.is_some(),
            &self.low_battery,
            self.review.as_ref(),
            page(self.auxiliary, self.profile, self.advanced),
            self.appearance,
            self.diagnostics.as_ref(),
            tlp_helper().is_some(),
            self.cursor,
            self.range_minutes,
            self.history_metric,
            self.wifi.as_ref().map_err(String::as_str),
            can_edit_wifi,
            self.usb.as_ref().map_err(String::as_str),
            can_edit_usb,
            self.abm.as_ref().map_err(String::as_str),
            can_edit_abm,
            self.device_tab,
            &self.backlight,
            dashboard::TuningView {
                cpu: self.tuning_cpu.as_ref().map_err(String::as_str),
                charge: self.charge.as_ref().map_err(String::as_str),
                draft: self.charge_draft,
                editable: can_tune,
            },
            &self.package_power,
            battery_fill,
            animation_phase,
        );
        let mut buffer = surface.buffer_mut()?;
        for (dst, rgba) in buffer.iter_mut().zip(canvas.data().chunks_exact(4)) {
            *dst = u32::from_be_bytes([0, rgba[0], rgba[1], rgba[2]]);
        }
        window.pre_present_notify();
        buffer.present()?;
        Ok(())
    }

    fn read_diagnostics(&self) -> Diagnostics {
        let mut diagnostics = Diagnostics::read();
        if self.snapshot.external_power.zip(diagnostics.source)
            .is_some_and(|(observed, reported)| observed != reported)
        {
            diagnostics.source = None;
            diagnostics.tlp = "TLP has not confirmed the current power source.".into();
        }
        diagnostics
    }

    fn select(&mut self, profile: Option<usize>) {
        if profile.is_some() && self.profile.is_none() {
            self.diagnostics = Some(self.read_diagnostics());
            self.preview_source = None;
        }
        self.auxiliary = None;
        self.profile = profile;
        self.dragging_range = false;
        self.backlight.drag = None;
        if profile.is_none() { self.advanced = false; }
        self.review = None;
        if self.apply_result.is_none() {
            self.apply_message.clear();
        }
        if let Some(window) = &self.window {
            window.request_redraw();
        }
    }

    fn toggle_advanced(&mut self) {
        if self.profile.is_some() && self.apply_result.is_none() {
            self.advanced = !self.advanced;
            self.select(Some(0));
            if self.advanced { self.refresh_cpu_ranges(); }
        }
    }

    fn can_apply_mode(&self) -> bool {
        self.apply_result.is_none() && !self.low_battery.blocks_manual_changes()
    }

    fn start_low_battery(&mut self) {
        if let Some(helper) = tlp_helper() {
            let proxy = self.proxy.clone();
            self.low_battery.start(helper, move |event| {
                let _ = proxy.send_event(AppEvent::LowBattery(event));
            });
        }
    }

    fn edit_low_battery(&mut self, edit: dashboard::LowBatteryEdit) {
        if self.apply_result.is_some() || self.low_battery.pending {
            return;
        }
        match edit {
            dashboard::LowBatteryEdit::Toggle if self.low_battery.enabled() => {
                if self.low_battery.set_enabled(false) {
                    if self.low_battery.running() {
                        self.low_battery.stop();
                    } else {
                        self.low_battery.message = "Low-battery protection is off.".into();
                    }
                }
            }
            dashboard::LowBatteryEdit::Toggle => {
                if self.low_battery.set_enabled(true) {
                    self.start_low_battery();
                }
            }
            dashboard::LowBatteryEdit::Retry => self.start_low_battery(),
            dashboard::LowBatteryEdit::Threshold => self.low_battery.change_threshold(),
        }
        if let Some(window) = &self.window { window.request_redraw(); }
        self.update_tray();
    }

    fn choose_quick_mode(&mut self, mode: Profile, from_tray: Option<&ActiveEventLoop>) {
        if !self.can_apply_mode() {
            if let Some(event_loop) = from_tray.filter(|_| self.low_battery.running()) {
                self.open_page(Page::Modes);
                self.show_window(event_loop);
            }
            return;
        }
        self.diagnostics = Some(self.read_diagnostics());
        let diagnostics = self.diagnostics.as_ref().expect("diagnostics refreshed");
        let active = diagnostics.active_mode(&self.snapshot, &self.presets) == Some(mode);
        let result = diagnostics.quick_target(mode, &self.snapshot, &self.presets)
            .map_err(str::to_owned)
            .and_then(|args| {
                let caps: Vec<_> = PowerSource::ALL.into_iter().filter_map(|source| {
                    self.presets.cap(mode, source).map(|khz| format!("--cap-{}={khz}", source.label()))
                }).collect();
                let knobs: Vec<_> = PowerSource::ALL.into_iter().flat_map(|source| {
                    self.presets.knob_arguments(mode, source)
                }).collect();
                let args: Vec<_> = args.into_iter().chain(caps.iter().chain(&knobs).map(String::as_str)).collect();
                load_review(mode.name(), &args)
            });
        if matches!(&result, Ok(review) if active && !review.has_changes()) {
            self.review = None;
            let message = format!("{} is already active.", mode.name());
            self.apply_message.clone_from(&message);
            let proxy = self.proxy.clone();
            std::thread::spawn(move || {
                let delivered = tray::notify(&message);
                let _ = proxy.send_event(AppEvent::ModeNotice { message, delivered });
            });
        } else {
            if let Some(event_loop) = from_tray {
                self.open_page(Page::Modes);
                self.show_window(event_loop);
            }
            self.set_review(result);
        }
        if let Some(window) = &self.window { window.request_redraw(); }
    }

    fn select_source(&mut self, source: PowerSource) {
        self.preview_source = Some(source);
        self.select(self.profile);
    }

    fn refresh_profiles(&mut self) {
        if self.profile.is_some() && self.apply_result.is_none() {
            self.diagnostics = Some(self.read_diagnostics());
            self.preview_source = None;
            if self.advanced { self.refresh_cpu_ranges(); }
            self.select(self.profile);
        }
    }

    fn edit_preset(&mut self, option: Option<usize>) {
        if !self.advanced || self.apply_result.is_some() {
            return;
        }
        let Some((index, diagnostics)) = self.profile.zip(self.diagnostics.as_ref()) else { return };
        let profile = Profile::ALL[index];
        let Some(source) = diagnostics.preview_source(self.preview_source) else { return };
        if !profile.editable() {
            return;
        }
        let requested = option.map(|index| EPP_OPTIONS[index].0);
        if requested.is_some_and(|value| !self.snapshot.epp_options.contains(value))
            || (requested.is_none() && !self.presets.has_override(profile, source))
        {
            return;
        }
        self.review = None;
        self.apply_message = match self.presets.edit(profile, source, requested) {
            Ok(()) => format!("{} {} preset saved in Vatra.", source.label(), profile.name()),
            Err(error) => format!("Cannot save preset: {error}"),
        };
        if let Some(window) = &self.window {
            window.request_redraw();
        }
    }

    fn refresh_cpu_ranges(&mut self) {
        self.tuning_cpu = tuning::Cpu::read(tlp_helper());
        self.cpu_ranges = tlp_helper().ok_or_else(|| "Install the Vatra TLP helper to edit CPU limits.".to_owned())
            .and_then(|helper| {
                let active = self.diagnostics.as_ref().and_then(|diagnostics| diagnostics.source)
                    .ok_or("TLP could not confirm the current power source.")?;
                presets::read_ranges(helper, active)
            });
    }

    fn edit_cap(&mut self, edit: dashboard::CapEdit) {
        if !self.advanced || self.apply_result.is_some() { return; }
        let Some((index, diagnostics)) = self.profile.zip(self.diagnostics.as_ref()) else { return };
        let profile = Profile::ALL[index];
        let Some(source) = diagnostics.preview_source(self.preview_source) else { return };
        if !profile.editable() { return; }
        let Some(range) = presets::cpu_range(self.cpu_ranges.as_ref().ok(), source) else { return };
        let current = self.presets.cap(profile, source).unwrap_or_else(|| range.default_cap(profile));
        let step = 50_000;
        let floor = range.minimum.saturating_add(step).min(range.ceiling);
        let requested = match edit {
            dashboard::CapEdit::Lower => Some(current.saturating_sub(step).clamp(floor, range.ceiling)),
            dashboard::CapEdit::Raise => Some(current.saturating_add(step).clamp(floor, range.ceiling)),
            dashboard::CapEdit::Set(fraction) => {
                let steps = (f64::from(range.ceiling - floor) * fraction / f64::from(step)).round() as u32;
                Some(if fraction >= 1.0 { range.ceiling } else { (floor + steps * step).min(range.ceiling) })
            }
            dashboard::CapEdit::Reset => None,
        };
        if matches!(edit, dashboard::CapEdit::Lower) && requested.is_some_and(|cap| cap >= current)
            || matches!(edit, dashboard::CapEdit::Raise) && requested.is_some_and(|cap| cap <= current)
        {
            return;
        }
        self.apply_message = match self.presets.edit_cap(profile, source, requested) {
            Ok(()) => format!("{} {} preset saved in Vatra.", source.label(), profile.name()),
            Err(error) => format!("Cannot save CPU limit: {error}"),
        };
        if let Some(window) = &self.window { window.request_redraw(); }
    }

    fn edit_profile_knob(&mut self, edit: dashboard::ProfileKnob) {
        if !self.advanced || self.apply_result.is_some() { return; }
        let Some((index, diagnostics)) = self.profile.zip(self.diagnostics.as_ref()) else { return };
        let Some(source) = diagnostics.preview_source(self.preview_source) else { return };
        let (name, value) = match edit {
            dashboard::ProfileKnob::Boost(value) => ("boost", value.map(str::to_owned)),
            dashboard::ProfileKnob::Governor(index) => {
                let value = index.and_then(|index| self.tuning_cpu.as_ref().ok()
                    .and_then(|cpu| cpu.governors().nth(index)).map(str::to_owned));
                if index.is_some() && value.is_none() { return; }
                ("governor", value)
            }
        };
        let profile = Profile::ALL[index];
        self.apply_message = match self.presets.edit_knob(profile, source, name, value.as_deref()) {
            Ok(()) => format!("{} {} preset saved in Vatra.", source.label(), profile.name()),
            Err(error) => format!("Could not save CPU setting: {error}"),
        };
        if let Some(window) = &self.window { window.request_redraw(); }
    }

    fn advanced_automatic_is_current(&self) -> bool {
        self.profile.is_some_and(|index| Profile::ALL[index] == Profile::Automatic)
            && self.diagnostics.as_ref().is_some_and(|diagnostics| {
                diagnostics.automatic_is_current(&self.snapshot, &self.presets, self.cpu_ranges.as_ref().ok())
            })
    }

    fn review_advanced(&mut self) {
        if !self.advanced || !self.can_apply_mode() || tlp_helper().is_none()
            || self.advanced_automatic_is_current()
        {
            return;
        }
        let Some((index, diagnostics)) = self.profile.zip(self.diagnostics.as_ref()) else { return };
        let profile = Profile::ALL[index];
        if !profile.editable() {
            self.choose_quick_mode(profile, None);
            return;
        }
        let Some(target) = diagnostics.preview_source(self.preview_source) else { return };
        let cap = self.presets.cap(profile, target);
        let changes_cap = cap.is_some() || profile.id() != "custom";
        if changes_cap && self.cpu_ranges.is_err() { return; }
        let knobs: Vec<_> = self.presets.knob_arguments(profile, target).collect();
        let requested = self.presets.requested_epp(profile, target, &self.snapshot)
            .or_else(|| (cap.is_some() || !knobs.is_empty()).then_some("keep"));
        let Some((source, epp)) = diagnostics.apply_target(requested, Some(target), &self.snapshot,
            changes_cap || !knobs.is_empty()) else { return };
        let flag = format!("--profile={}", profile.id());
        let cap_flag = cap.map(|khz| format!("--cap-{source}={khz}"));
        let args: Vec<_> = [source, epp, flag.as_str()].into_iter()
            .chain(cap_flag.as_deref()).chain(knobs.iter().map(String::as_str)).collect();
        self.preview_apply(&format!("{} ({source})", profile.name()), &args);
    }

    fn preview_apply(&mut self, title: &str, args: &[&str]) {
        self.set_review(load_review(title, args));
        if let Some(window) = &self.window { window.request_redraw(); }
    }

    fn set_review(&mut self, result: Result<dashboard::Review, String>) {
        self.review = None;
        self.apply_message = match result {
            Ok(review) => {
                self.review = Some(review);
                String::new()
            }
            Err(error) => error,
        };
    }

    fn finish_review(&mut self, apply: bool) {
        if let Some(review) = self.review.take() {
            if apply { self.start_apply(review.args); }
        }
        if let Some(window) = &self.window { window.request_redraw(); }
    }

    fn open_page(&mut self, page: Page) {
        match page {
            Page::Overview => self.select(None),
            Page::Modes | Page::Advanced => {
                self.select(Some(0));
                self.advanced = page == Page::Advanced;
                if self.advanced {
                    self.refresh_cpu_ranges();
                    if let Some(mode) = active_mode(self.diagnostics.as_ref(), &self.snapshot, &self.presets) {
                        self.profile = Profile::ALL.iter().position(|profile| *profile == mode);
                    }
                }
            }
            Page::Diagnostics | Page::Devices | Page::Appearance | Page::About => {
                self.select(None);
                self.auxiliary = Some(page);
                if page == Page::Appearance {
                    self.probe_xfce_panel();
                }
                if page == Page::Devices {
                    self.refresh_devices();
                }
                if page == Page::Diagnostics {
                    self.diagnostics = Some(self.read_diagnostics());
                }
            }
        }
        if let Some(window) = &self.window { window.request_redraw(); }
    }

    fn can_edit_wifi(&self) -> bool {
        self.can_apply_mode() && self.wifi.as_ref().is_ok_and(|status| status.blocked.is_empty())
    }

    fn tuning_view(&self) -> dashboard::TuningView<'_> {
        dashboard::TuningView {
            cpu: self.tuning_cpu.as_ref().map_err(String::as_str),
            charge: self.charge.as_ref().map_err(String::as_str),
            draft: self.charge_draft,
            editable: self.can_apply_mode(),
        }
    }

    fn refresh_devices(&mut self) {
        match self.device_tab {
            dashboard::DeviceTab::Peripherals => {
                self.wifi = wifi::Status::read(tlp_helper());
                self.usb = usb::Status::read(tlp_helper());
            }
            dashboard::DeviceTab::Display => {
                self.abm = abm::Status::read(tlp_helper());
                self.backlight.refresh();
            }
            dashboard::DeviceTab::Cpu => self.tuning_cpu = tuning::Cpu::read(tlp_helper()),
            dashboard::DeviceTab::Battery => {
                let draft_changed = self.charge.as_ref().is_ok_and(|status| self.charge_draft != status.thresholds());
                self.charge = tuning::charge(tlp_helper());
                if !draft_changed {
                    self.charge_draft = self.charge.as_ref().map_or([None; 2], tuning::OptionState::thresholds);
                }
            }
        }
    }

    fn can_edit_usb(&self) -> bool {
        self.can_apply_mode() && self.usb.as_ref().is_ok_and(|status| status.blocked.is_empty())
    }

    fn showing_display(&self) -> bool {
        self.auxiliary == Some(Page::Devices) && self.device_tab == dashboard::DeviceTab::Display
    }

    fn can_edit_brightness(&self) -> bool {
        self.backlight.device.is_ok() && self.backlight.pending.is_none()
    }

    fn set_brightness(&mut self, percent: u8) {
        if !self.can_edit_brightness() { return; }
        self.backlight.refresh();
        let Some((name, value)) = self.backlight.device.as_ref().ok().and_then(|device| device.request(percent))
            else { return; };
        self.backlight.pending = Some(percent.clamp(1, 100));
        self.backlight.message = "Applying brightness…".into();
        let proxy = self.proxy.clone();
        std::thread::spawn(move || {
            let _ = proxy.send_event(AppEvent::Brightness(backlight::apply(&name, value)));
        });
    }

    fn finish_brightness_drag(&mut self) {
        if let Some(percent) = self.backlight.drag.take() {
            self.set_brightness(percent);
        }
        if let Some(window) = &self.window { window.request_redraw(); }
    }

    fn can_edit_abm(&self) -> bool {
        self.can_apply_mode() && self.abm.as_ref().is_ok_and(|status| status.blocked.is_empty())
    }

    fn edit_device(&mut self, edit: dashboard::DeviceEdit) {
        match edit {
            dashboard::DeviceEdit::Tab(tab) if self.device_tab != tab => {
                self.device_tab = tab;
                self.charge = Err("Battery status has not been checked.".into());
                self.backlight.drag = None;
                self.refresh_devices();
                if self.apply_result.is_none() { self.apply_message.clear(); }
            }
            dashboard::DeviceEdit::Refresh if self.apply_result.is_none() => {
                self.charge = Err("Battery status has not been checked.".into());
                self.refresh_devices();
                self.apply_message.clear();
            }
            dashboard::DeviceEdit::Wifi(source, value) if self.can_edit_wifi() => {
                self.preview_apply("Wi-Fi power saving", &["--wifi", source, value]);
            }
            dashboard::DeviceEdit::Usb(value) if self.can_edit_usb() => {
                self.preview_apply("USB autosuspend", &["--usb", value]);
            }
            dashboard::DeviceEdit::Abm(source, level) if self.can_edit_abm() => {
                match load_review("adaptive backlight", &["--abm", source, level]) {
                    Ok(review) if !review.has_changes() => {
                        self.review = None;
                        self.apply_message = if review.abm_applies_live() {
                            "This ABM level is already active.".into()
                        } else {
                            "This ABM level is already saved for this power source.".into()
                        };
                    }
                    result => self.set_review(result),
                }
            }
            dashboard::DeviceEdit::CpuBoost(level) if self.can_apply_mode() => {
                self.preview_apply("CPU Boost", &["--tune", "boost", level]);
            }
            dashboard::DeviceEdit::Governor(index) if self.can_apply_mode() => {
                if let Some(governor) = self.tuning_cpu.as_ref().ok().and_then(|cpu| {
                    cpu.governors().nth(index).map(str::to_owned)
                }) {
                    self.preview_apply("CPU governor", &["--tune", "governor", &governor]);
                }
            }
            dashboard::DeviceEdit::Threshold(index, delta) if self.can_apply_mode() => {
                tuning::adjust_threshold(&mut self.charge_draft, index, delta);
                self.apply_message.clear();
            }
            dashboard::DeviceEdit::ReviewThresholds if self.can_apply_mode() => {
                let [start, stop] = self.charge_draft.map(|value| value.map_or_else(|| "-".into(), |n| n.to_string()));
                self.preview_apply("charge thresholds", &["--tune", "charge", &format!("{start}:{stop}")]);
            }
            _ => {}
        }
        if let Some(window) = &self.window { window.request_redraw(); }
    }

    fn edit_appearance(&mut self, edit: dashboard::AppearanceEdit) {
        let mut next = self.appearance;
        match edit {
            dashboard::AppearanceEdit::Accent(color) => next = next.with_accent(color),
            dashboard::AppearanceEdit::Percent(position) => next.percent = position,
            dashboard::AppearanceEdit::Bolt(style) => next.bolt = style,
            dashboard::AppearanceEdit::Indicator(indicator) => {
                self.select_indicator(indicator);
                return;
            }
        }
        self.apply_message = match next.save() {
            Ok(()) => {
                self.appearance = next;
                String::new()
            }
            Err(error) => format!("Could not save appearance: {error}"),
        };
        self.update_tray();
        if let Some(window) = &self.window { window.request_redraw(); }
    }

    fn start_apply(&mut self, args: Vec<String>) {
        if !self.can_apply_mode() { return; }
        let Some(helper) = tlp_helper() else { return };
        self.apply_message = "Waiting for authorization and TLP verification...".into();
        let (sender, receiver) = mpsc::channel();
        self.apply_result = Some(receiver);
        std::thread::spawn(move || {
            let output = std::process::Command::new("/usr/bin/pkexec")
                .args(["--disable-internal-agent", helper]).args(args).output();
            let message = match output {
                Ok(result) if result.status.success() =>
                    String::from_utf8_lossy(&result.stdout).trim().to_owned(),
                Ok(result) if result.status.code() == Some(126) => "Authorization cancelled.".into(),
                Ok(result) if result.status.code() == Some(127) => "Authorization unavailable or denied.".into(),
                Ok(result) if !result.stderr.is_empty() =>
                    String::from_utf8_lossy(&result.stderr).trim().to_owned(),
                Ok(result) => format!("Apply failed ({})", result.status),
                Err(err) => format!("Cannot start pkexec: {err}"),
            };
            let _ = sender.send(message);
        });
        if let Some(window) = &self.window {
            window.request_redraw();
        }
    }

    fn request_quit(&mut self, event_loop: &ActiveEventLoop) {
        match (self.low_battery.running(), self.low_battery.pending) {
            (true, false) => {
                self.quit_after_low_battery = true;
                self.low_battery.stop();
                if let Some(window) = &self.window { window.request_redraw(); }
            }
            (false, true) => self.quit_after_low_battery = true,
            _ => event_loop.exit(),
        }
    }

    fn handle_request(&mut self, event_loop: &ActiveEventLoop, request: instance::Request) {
        match request {
            instance::Request::Activate => self.show_window(event_loop),
            instance::Request::EnableTray => {
                self.select_indicator(Indicator::Tray);
                self.show_window(event_loop);
            }
            instance::Request::Background => {}
            instance::Request::Quit => self.request_quit(event_loop),
            instance::Request::IndicatorSettings => {
                self.open_page(Page::Appearance);
                self.show_window(event_loop);
            }
            mode => {
                if let Some(profile) = mode.mode() {
                    self.choose_quick_mode(profile, Some(event_loop));
                }
            }
        }
    }

    fn indicator_status(&self) -> &'static str {
        match self.indicator {
            Indicator::Off => "Active: Off",
            Indicator::Tray => self.tray.as_ref().and_then(tray::Tray::active_status)
                .unwrap_or("Inactive: waiting for a system tray host"),
            Indicator::XfcePanel => match self.xfce_panel_visible {
                Some(true) => "Active: Vatra Panel (XFCE)",
                Some(false) => "Inactive: Vatra Panel is not reporting visibility",
                None if self.xfce_panel_probe_pending => "Checking Vatra Panel...",
                None => "Vatra Panel status unavailable",
            },
        }
    }

    fn probe_xfce_panel(&mut self) {
        if self.indicator != Indicator::XfcePanel || self.auxiliary != Some(Page::Appearance)
            || self.xfce_panel_probe_pending
        {
            return;
        }
        self.xfce_panel_probe_pending = true;
        let proxy = self.proxy.clone();
        std::thread::spawn(move || {
            let _ = proxy.send_event(AppEvent::XfcePanelVisibility(tray::xfce_panel_visible()));
        });
    }

    fn select_indicator(&mut self, next: Indicator) {
        let previous = self.indicator;
        let result = if next == Indicator::XfcePanel && !self.xfce_panel_available {
            Err(std::io::Error::new(std::io::ErrorKind::Unsupported, "Vatra Panel requires the XFCE plugin"))
        } else {
            self.change_indicator(next)
        };
        self.apply_message = match result {
            Ok(()) => String::new(),
            Err(error) => format!("Could not change indicator: {error}"),
        };
        if self.indicator == previous && previous == Indicator::Tray && self.tray.is_none() {
            let _ = self.start_tray();
        }
        if next != previous {
            self.xfce_panel_visible = None;
        }
        self.probe_xfce_panel();
        if let Some(window) = &self.window { window.request_redraw(); }
    }

    fn change_indicator(&mut self, next: Indicator) -> std::io::Result<()> {
        if next != Indicator::Tray {
            self.remove_tray();
        }
        next.save()?;
        if next == Indicator::Tray {
            if let Err(error) = self.start_tray() {
                self.indicator.save()?;
                return Err(error);
            }
        }
        self.indicator = next;
        self.update_tray();
        Ok(())
    }

    fn start_tray(&mut self) -> std::io::Result<()> {
        if self.tray.is_some() { return Ok(()); }
        self.tray_generation += 1;
        let generation = self.tray_generation;
        let proxy = self.proxy.clone();
        self.tray = Some(tray::Tray::spawn(move |action| {
            let _ = proxy.send_event(AppEvent::Tray(generation, action));
        })?);
        self.tray_deadline = Some(Instant::now() + Duration::from_secs(5));
        self.update_tray();
        Ok(())
    }

    fn update_tray(&mut self) {
        let can_apply = self.can_apply_mode();
        let mode = if self.low_battery.active { Some(Profile::PowerSaver) }
            else { active_mode(self.diagnostics.as_ref(), &self.snapshot, &self.presets) };
        if self.indicator == Indicator::XfcePanel {
            let name = if self.low_battery.active { "Temporary Power Saver" }
                else { mode.map_or("No matching preset", Profile::name) };
            if self.published_panel_mode != Some(name) {
                let temporary = self.panel_mode_path.with_extension("tmp");
                let result = std::fs::write(&temporary, name).and_then(|_| {
                    std::fs::rename(&temporary, &self.panel_mode_path)
                });
                if result.is_ok() {
                    self.published_panel_mode = Some(name);
                } else {
                    let _ = std::fs::remove_file(temporary);
                }
            }
        }
        if let Some(tray) = &mut self.tray {
            let temporary = self.low_battery.active.then(|| {
                let base = self.diagnostics.as_ref().and_then(Diagnostics::saved_mode)
                    .map_or("TLP settings", Profile::name);
                format!("Saved: {base} · Temporary CPU limit: {}", self.snapshot.maximum)
            });
            tray.update(&self.snapshot, mode, can_apply
                && tlp_helper().is_some(), temporary.as_deref().unwrap_or(&self.apply_message),
                self.appearance, self.window.is_some());
        }
    }

    fn show_window(&mut self, event_loop: &ActiveEventLoop) {
        self.closing_panel_window = None;
        self.start_in_tray = false;
        if self.window.is_none() {
            if let Err(error) = self.open(event_loop) {
                self.stop_on_error(event_loop, error);
                return;
            }
        }
        if let Some(window) = &self.window {
            window.set_minimized(false);
            window.focus_window();
            if !window.has_focus() {
                window.request_user_attention(Some(UserAttentionType::Informational));
            }
        }
        self.update_tray();
    }

    fn close_window(&mut self, event_loop: &ActiveEventLoop, panel_visible: bool) {
        let message = match self.indicator {
            Indicator::Tray if self.tray.as_ref().is_some_and(|tray| tray.embedded) => "Minimized to tray.",
            Indicator::XfcePanel if panel_visible => "Minimized to Vatra Panel.",
            _ => {
                self.request_quit(event_loop);
                return;
            }
        };
        self.start_in_tray = true;
        self.surface = None;
        self.canvas = None;
        self.window = None;
        self.window_lock = None;
        self.backlight.drag = None;
        self.cursor = None;
        self.dragging_range = false;
        self.update_tray();
        std::thread::spawn(move || { tray::notify(message); });
    }

    fn remove_tray(&mut self) {
        self.tray_generation += 1;
        self.tray = None;
        self.tray_deadline = None;
    }

    fn stop_on_error(&mut self, event_loop: &ActiveEventLoop, error: Box<dyn std::error::Error>) {
        self.error = Some(error.to_string());
        event_loop.exit();
    }
}

fn page(auxiliary: Option<Page>, profile: Option<usize>, advanced: bool) -> Page {
    auxiliary.unwrap_or(match (profile, advanced) {
        (Some(_), true) => Page::Advanced,
        (Some(_), false) => Page::Modes,
        _ => Page::Overview,
    })
}

fn load_review(title: &str, args: &[&str]) -> Result<dashboard::Review, String> {
    let helper = tlp_helper().ok_or("Install the Vatra TLP helper to preview changes.")?;
    dashboard::Review::load(title, args, helper)
}

fn active_mode(diagnostics: Option<&Diagnostics>, snapshot: &Snapshot, presets: &Presets) -> Option<Profile> {
    diagnostics.and_then(|state| state.active_mode(snapshot, presets))
}

const TRAY_UNAVAILABLE: &str = "Tray unavailable. Waiting for a StatusNotifierItem host or an X11 notification area.";

enum AppEvent {
    Instance(instance::Request),
    Tray(u64, tray::Action),
    ModeNotice { message: String, delivered: bool },
    XfcePanelVisibility(Option<bool>),
    CloseAfterPanelProbe(WindowId, bool),
    LowBattery(low_battery::Event),
    Brightness(Result<(), String>),
}

impl ApplicationHandler<AppEvent> for App {
    fn user_event(&mut self, event_loop: &ActiveEventLoop, event: AppEvent) {
        match event {
            AppEvent::Instance(request) => self.handle_request(event_loop, request),
            AppEvent::Brightness(result) => {
                self.backlight.pending = None;
                self.backlight.message = result.err().unwrap_or_default();
                self.backlight.refresh();
                if let Some(window) = &self.window { window.request_redraw(); }
            }
            AppEvent::LowBattery(event) => {
                let stopped = matches!(&event, low_battery::Event::Stopped(_));
                let was_active = self.low_battery.active;
                self.low_battery.handle(event);
                if self.low_battery.active != was_active {
                    self.review = None;
                }
                if stopped && self.quit_after_low_battery {
                    event_loop.exit();
                    return;
                }
                self.sample();
                self.diagnostics = Some(self.read_diagnostics());
                self.update_tray();
                if let Some(window) = &self.window { window.request_redraw(); }
            }
            AppEvent::XfcePanelVisibility(visible) => {
                self.xfce_panel_probe_pending = false;
                self.xfce_panel_visible = visible;
                if let Some(window) = &self.window { window.request_redraw(); }
            }
            AppEvent::CloseAfterPanelProbe(id, visible) => {
                if self.closing_panel_window.take() == Some(id)
                    && self.window.as_ref().is_some_and(|window| window.id() == id)
                {
                    self.close_window(event_loop, visible);
                }
            }
            AppEvent::ModeNotice { message, delivered } => {
                if self.window.is_none() && self.apply_message == message {
                    if delivered {
                        if self.tray.is_none() && !self.start_in_tray && !self.low_battery.running() {
                            event_loop.exit();
                        }
                    } else {
                        self.open_page(Page::Modes);
                        self.apply_message = message;
                        self.show_window(event_loop);
                    }
                }
            }
            AppEvent::Tray(generation, action) if generation == self.tray_generation => {
                let Some(action) = self.tray.as_mut().and_then(|tray| tray.handle(action)) else {
                    // Bound the wait for a host even during a backend migration.
                    if self.tray.as_ref().is_some_and(|tray| !tray.embedded) {
                        self.tray_deadline = Some(Instant::now() + Duration::from_secs(5));
                    }
                    return;
                };
                match action {
                    tray::Action::Open => self.show_window(event_loop),
                    tray::Action::Embedded(embedded) => {
                        if let Some(tray) = &mut self.tray { tray.embedded = embedded; }
                        if embedded {
                            self.tray_deadline = None;
                            if self.apply_message == TRAY_UNAVAILABLE {
                                self.apply_message.clear();
                            }
                        } else if self.tray_deadline.is_none() {
                            self.tray_deadline = Some(Instant::now() + Duration::from_secs(5));
                            self.show_window(event_loop);
                        }
                    }
                    tray::Action::Mode(mode) => self.choose_quick_mode(mode, Some(event_loop)),
                    tray::Action::Autostart(value) => {
                        if let Err(error) = tray::set_autostart(value) {
                            self.apply_message = format!("Could not change autostart: {error}");
                        }
                    }
                    tray::Action::Disable => {
                        self.select_indicator(Indicator::Off);
                        self.show_window(event_loop);
                    }
                    tray::Action::Quit => self.request_quit(event_loop),
                    tray::Action::Watcher(_) | tray::Action::SniReady(_) | tray::Action::Fallback(..) | tray::Action::Exited => {}
                }
                self.update_tray();
            }
            AppEvent::Tray(..) => {}
        }
    }

    fn resumed(&mut self, event_loop: &ActiveEventLoop) {
        if let Some(request) = self.startup_request.take() {
            self.handle_request(event_loop, request);
        } else if self.window.is_none() && !self.start_in_tray {
            self.show_window(event_loop);
        }
        if std::mem::take(&mut self.resume_low_battery) && self.low_battery.enabled() {
            self.start_low_battery();
        }
    }

    fn window_event(&mut self, event_loop: &ActiveEventLoop, id: WindowId, event: WindowEvent) {
        if !self.window.as_ref().is_some_and(|window| window.id() == id) { return; }
        match event {
            WindowEvent::CloseRequested => {
                if self.indicator == Indicator::XfcePanel {
                    if self.closing_panel_window != Some(id) {
                        self.closing_panel_window = Some(id);
                        let proxy = self.proxy.clone();
                        std::thread::spawn(move || {
                            let visible = tray::xfce_panel_visible() == Some(true);
                            let _ = proxy.send_event(AppEvent::CloseAfterPanelProbe(id, visible));
                        });
                    }
                } else {
                    self.close_window(event_loop, false);
                }
            }
            WindowEvent::KeyboardInput { event, .. } if event.state == ElementState::Pressed && !event.repeat => {
                if self.review.is_some() {
                    match event.logical_key.as_ref() {
                        Key::Named(NamedKey::Escape) => self.finish_review(false),
                        Key::Named(NamedKey::Enter) if self.review.as_ref().is_some_and(|review| !review.raising) => self.finish_review(true),
                        _ => {}
                    }
                    return;
                }
                if self.auxiliary.is_some() {
                    match event.logical_key.as_ref() {
                        Key::Named(NamedKey::Escape) => self.open_page(Page::Overview),
                        Key::Named(NamedKey::ArrowLeft | NamedKey::ArrowRight)
                            if self.showing_display() && self.can_edit_brightness() =>
                        {
                            let level = self.backlight.device.as_ref().unwrap().percent();
                            let increasing = event.logical_key.as_ref() == Key::Named(NamedKey::ArrowRight);
                            self.set_brightness(if increasing { level.saturating_add(5) } else { level.saturating_sub(5) });
                            if let Some(window) = &self.window { window.request_redraw(); }
                        }
                        _ => {}
                    }
                    return;
                }
                match event.logical_key.as_ref() {
                    Key::Character("p" | "P") => self.select(if self.profile.is_none() { Some(0) } else { None }),
                    Key::Named(NamedKey::Escape) if self.advanced => self.toggle_advanced(),
                    Key::Named(NamedKey::Escape) if self.profile.is_some() => self.select(None),
                    Key::Character("a" | "A") => self.toggle_advanced(),
                    Key::Character(key @ ("1" | "2" | "3" | "4")) if self.profile.is_some() && !self.advanced => {
                        let index = usize::from(key.as_bytes()[0] - b'1');
                        self.choose_quick_mode(Profile::QUICK[index], None);
                    }
                    Key::Character("1") if self.profile.is_some() => self.select_source(PowerSource::Ac),
                    Key::Character("2") if self.profile.is_some() => self.select_source(PowerSource::Battery),
                    Key::Character("3") => self.edit_preset(Some(0)),
                    Key::Character("4") => self.edit_preset(Some(1)),
                    Key::Character("5") => self.edit_preset(Some(2)),
                    Key::Character("6") => self.edit_preset(Some(3)),
                    Key::Character("0") => self.edit_preset(None),
                    Key::Character("-") => self.edit_cap(dashboard::CapEdit::Lower),
                    Key::Character("+") => self.edit_cap(dashboard::CapEdit::Raise),
                    Key::Character("r" | "R") => self.refresh_profiles(),
                    Key::Named(NamedKey::Enter) => self.review_advanced(),
                    Key::Named(NamedKey::ArrowRight) if self.profile.is_none() => {
                        self.range_minutes = (self.range_minutes + 1).min(10);
                        if let Some(window) = &self.window { window.request_redraw(); }
                    }
                    Key::Named(NamedKey::ArrowLeft) if self.profile.is_none() => {
                        self.range_minutes = self.range_minutes.saturating_sub(1).max(1);
                        if let Some(window) = &self.window { window.request_redraw(); }
                    }
                    Key::Named(NamedKey::ArrowRight) => {
                        if let Some(index) = self.profile.filter(|_| self.advanced) {
                            self.select(Some((index + 1) % Profile::ALL.len()));
                        }
                    }
                    Key::Named(NamedKey::ArrowLeft) => {
                        if let Some(index) = self.profile.filter(|_| self.advanced) {
                            self.select(Some((index + Profile::ALL.len() - 1) % Profile::ALL.len()));
                        }
                    }
                    _ => {}
                }
            }
            WindowEvent::CursorMoved { position, .. } => {
                if let Some(window) = &self.window {
                    let scale = window.scale_factor();
                    let (x, y) = (position.x / scale, position.y / scale);
                    let width = f64::from(window.inner_size().width) / scale - f64::from(SIDEBAR_WIDTH);
                    self.cursor = Some((x, y));
                    let panel_x = x - f64::from(SIDEBAR_WIDTH);
                    if self.dragging_range {
                        self.range_minutes = dashboard::slider_minutes(width, panel_x);
                    }
                    if self.backlight.drag.is_some() {
                        self.backlight.drag = Some(dashboard::brightness_percent(width, panel_x));
                    }
                    let pointing = dashboard::sidebar_hit(x, y).is_some() || match self.auxiliary {
                        _ if self.review.is_some() => dashboard::overlay_hit(panel_x, y).is_some(),
                        Some(Page::Devices) => dashboard::device_hit(width, panel_x, y, self.device_tab,
                            (self.can_edit_wifi(), self.can_edit_usb(), self.can_edit_abm()), self.tuning_view()).is_some()
                            || (self.showing_display() && self.can_edit_brightness()
                                && dashboard::brightness_hit(width, panel_x, y)),
                        Some(Page::About) => dashboard::github_hit(panel_x, y),
                        Some(Page::Appearance) => dashboard::appearance_hit(panel_x, y, self.xfce_panel_available, self.indicator).is_some(),
                        Some(_) => false,
                        None if self.advanced => dashboard::click_target(width, panel_x, y, true).is_some()
                            || dashboard::source_hit(width, panel_x, y).is_some()
                            || dashboard::hits_refresh(width, panel_x, y)
                            || dashboard::epp_edit_hit(panel_x, y).is_some()
                            || dashboard::cap_edit_hit(panel_x, y).is_some()
                            || dashboard::profile_knob_hit(panel_x, y, self.tuning_cpu.as_ref().ok()).is_some()
                            || (self.can_apply_mode() && dashboard::hits_apply(panel_x, y)
                                && !self.advanced_automatic_is_current()),
                        None if self.profile.is_some() => {
                            (self.can_apply_mode() && dashboard::quick_mode_hit(width, panel_x, y).is_some())
                                || dashboard::low_battery_hit(width, panel_x, y, &self.low_battery,
                                    self.apply_result.is_some(), tlp_helper().is_some()).is_some()
                        }
                        None => dashboard::navigation_hit(width, panel_x, y, false)
                            || (self.indicator == Indicator::Off && dashboard::tray_hit(width, panel_x, y))
                            || self.dragging_range || dashboard::slider_hit(width, panel_x, y)
                            || dashboard::metric_hit(panel_x, y).is_some(),
                    };
                    window.set_cursor(if pointing { CursorIcon::Pointer } else { CursorIcon::Default });
                    window.request_redraw();
                }
            }
            WindowEvent::CursorLeft { .. } => {
                self.cursor = None;
                self.dragging_range = false;
                if let Some(window) = &self.window { window.request_redraw(); }
            }
            WindowEvent::Focused(false) => {
                self.dragging_range = false;
                if self.backlight.drag.take().is_some() {
                    if let Some(window) = &self.window { window.request_redraw(); }
                }
            }
            WindowEvent::MouseInput { state: ElementState::Released, button: MouseButton::Left, .. } => {
                self.dragging_range = false;
                if self.backlight.drag.is_some() { self.finish_brightness_drag(); }
            }
            WindowEvent::MouseInput { state: ElementState::Pressed, button: MouseButton::Left, .. } => {
                if let (Some((x, y)), Some(window)) = (self.cursor, &self.window) {
                    let width = f64::from(window.inner_size().width) / window.scale_factor()
                        - f64::from(SIDEBAR_WIDTH);
                    if let Some(page) = dashboard::sidebar_hit(x, y) {
                        self.open_page(page);
                        return;
                    }
                    let x = x - f64::from(SIDEBAR_WIDTH);
                    match self.auxiliary {
                        _ if self.review.is_some() => {
                            if let Some(apply) = dashboard::overlay_hit(x, y) { self.finish_review(apply); }
                        }
                        Some(Page::Devices) => {
                            if self.showing_display() && self.can_edit_brightness()
                                && dashboard::brightness_hit(width, x, y)
                            {
                                self.backlight.drag = Some(dashboard::brightness_percent(width, x));
                                self.backlight.message.clear();
                                window.request_redraw();
                                return;
                            }
                            if let Some(edit) = dashboard::device_hit(width, x, y, self.device_tab,
                                (self.can_edit_wifi(), self.can_edit_usb(), self.can_edit_abm()), self.tuning_view()) {
                                self.edit_device(edit);
                            }
                        }
                        Some(Page::About) => {
                            if dashboard::github_hit(x, y) {
                                if let Ok(mut browser) = std::process::Command::new("xdg-open")
                                    .arg("https://github.com/VladCraft228/linux-scripts").spawn()
                                {
                                    std::thread::spawn(move || { let _ = browser.wait(); });
                                }
                            }
                        }
                        Some(Page::Appearance) => {
                            if let Some(edit) = dashboard::appearance_hit(x, y, self.xfce_panel_available, self.indicator) { self.edit_appearance(edit); }
                        }
                        Some(_) => {}
                        None if self.advanced => {
                            if dashboard::hits_refresh(width, x, y) {
                                self.refresh_profiles();
                            } else if let Some(source) = dashboard::source_hit(width, x, y) {
                                self.select_source(source);
                            } else if let Some(edit) = dashboard::epp_edit_hit(x, y) {
                                self.edit_preset(edit);
                            } else if let Some(edit) = dashboard::profile_knob_hit(x, y, self.tuning_cpu.as_ref().ok()) {
                                self.edit_profile_knob(edit);
                            } else if let Some(edit) = dashboard::cap_edit_hit(x, y) {
                                self.edit_cap(edit);
                            } else if dashboard::hits_apply(x, y) {
                                self.review_advanced();
                            } else if let Some(target) = dashboard::click_target(width, x, y, true) {
                                self.select(target);
                            }
                        }
                        None if self.profile.is_some() => {
                            if let Some(edit) = dashboard::low_battery_hit(width, x, y, &self.low_battery,
                                self.apply_result.is_some(), tlp_helper().is_some())
                            {
                                self.edit_low_battery(edit);
                            } else if let Some(mode) = dashboard::quick_mode_hit(width, x, y) {
                                self.choose_quick_mode(mode, None);
                            }
                        }
                        None => {
                            if self.indicator == Indicator::Off && dashboard::tray_hit(width, x, y) {
                                self.open_page(Page::Appearance);
                            } else if let Some(metric) = dashboard::metric_hit(x, y) {
                                self.history_metric = metric;
                                window.request_redraw();
                            } else if dashboard::slider_hit(width, x, y) {
                                self.dragging_range = true;
                                self.range_minutes = dashboard::slider_minutes(width, x);
                                window.request_redraw();
                            } else if dashboard::navigation_hit(width, x, y, false) {
                                self.open_page(Page::Modes);
                            }
                        }
                    }
                }
            }
            WindowEvent::Resized(_) | WindowEvent::ScaleFactorChanged { .. } => {
                if let Some(window) = &self.window {
                    window.request_redraw();
                }
            }
            WindowEvent::RedrawRequested => {
                if let Err(error) = self.render() {
                    self.stop_on_error(event_loop, error);
                }
            }
            _ => {}
        }
    }

    fn about_to_wait(&mut self, event_loop: &ActiveEventLoop) {
        if Instant::now() >= self.next_sample {
            if let Some(result) = self.apply_result.as_ref().map(Receiver::try_recv) {
                let message = match result {
                    Ok(message) => Some(message),
                    Err(TryRecvError::Disconnected) => Some("Apply worker stopped unexpectedly.".into()),
                    Err(TryRecvError::Empty) => None,
                };
                if let Some(message) = message {
                    eprintln!("{message}");
                    self.apply_message = message;
                    self.apply_result = None;
                    if self.auxiliary == Some(Page::Devices) {
                        self.charge = Err("Battery status has not been checked.".into());
                        self.refresh_devices();
                    }
                    self.diagnostics = Some(self.read_diagnostics());
                    if self.advanced { self.refresh_cpu_ranges(); }
                }
            }
            self.sample();
            if let Some(window) = &self.window {
                window.request_redraw();
            }
        }
        let now = Instant::now();
        if self.tray_deadline.is_some_and(|deadline| now >= deadline) {
            self.tray_deadline = None;
            self.apply_message = TRAY_UNAVAILABLE.into();
            self.show_window(event_loop);
            if let Some(window) = &self.window { window.request_redraw(); }
        }
        if self.battery_transition.is_some_and(|(_, _, start)| start.elapsed() >= Duration::from_millis(320)) {
            self.battery_transition = None;
            if self.profile.is_none() {
                if let Some(window) = &self.window { window.request_redraw(); }
            }
        }
        let animate_overview = self.window.is_some() && self.profile.is_none() && self.battery_transition.is_some();
        let animate_apply = self.window.is_some() && self.profile.is_some() && !self.advanced && self.apply_result.is_some();
        let next = if animate_overview || animate_apply {
            if now >= self.next_frame {
                if let Some(window) = &self.window { window.request_redraw(); }
                self.next_frame = now + Duration::from_millis(33);
            }
            self.next_sample.min(self.next_frame)
        } else {
            self.next_sample
        };
        event_loop.set_control_flow(ControlFlow::WaitUntil(
            self.tray_deadline.map_or(next, |deadline| next.min(deadline))
        ));
    }
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut arguments = std::env::args().skip(1);
    let request = match arguments.next().as_deref() {
        Some("--version") => {
            println!("Vatra {}", env!("CARGO_PKG_VERSION"));
            return Ok(());
        }
        Some("--indicator-settings") => instance::Request::IndicatorSettings,
        Some("--quit") => instance::Request::Quit,
        Some("--power-mode") => arguments.next().as_deref()
            .and_then(instance::Request::from_mode_id)
            .ok_or("Expected automatic, balanced, performance or power-saver after --power-mode.")?,
        Some("--enable-tray") => instance::Request::EnableTray,
        Some("--background") => instance::Request::Background,
        _ => instance::Request::Activate,
    };
    let xfce_panel_available = tray::xfce_panel_available();
    let indicator = Indicator::load(xfce_panel_available);
    if matches!(request, instance::Request::Background) && indicator != Indicator::Tray {
        return Ok(());
    }
    let Some(mut instance) = instance::Instance::acquire(request)? else { return Ok(()) };
    let event_loop = EventLoop::<AppEvent>::with_user_event().build()?;
    let proxy = event_loop.create_proxy();
    let instance_proxy = proxy.clone();
    instance.listen(move |request| instance_proxy.send_event(AppEvent::Instance(request)).is_ok())?;
    let mut app = App {
        surface: None,
        window: None,
        window_lock_path: instance.window_lock_path(),
        panel_mode_path: instance.panel_mode_path(),
        published_panel_mode: None,
        window_lock: None,
        canvas: None,
        dashboard: Dashboard::new()?,
        snapshot: read_snapshot(),
        package_power: package_power::PackagePower::default(),
        history: History::load(),
        next_sample: Instant::now(),
        error: None,
        profile: None,
        advanced: false,
        preview_source: None,
        presets: Presets::load(),
        cpu_ranges: Err("CPU limits haven't been checked.".into()),
        diagnostics: None,
        power_refresh_attempts: 1,
        cursor: None,
        range_minutes: 10,
        history_metric: Metric::Power,
        wifi: Err("Wi-Fi status has not been checked.".into()),
        usb: Err("USB status has not been checked.".into()),
        abm: Err("Adaptive backlight status has not been checked.".into()),
        device_tab: dashboard::DeviceTab::Peripherals,
        backlight: backlight::Control::default(),
        tuning_cpu: Err("CPU status has not been checked.".into()),
        charge: Err("Battery status has not been checked.".into()),
        charge_draft: [None; 2],
        dragging_range: false,
        battery_transition: None,
        next_frame: Instant::now(),
        review: None,
        auxiliary: None,
        appearance: Appearance::load(),
        apply_result: None,
        apply_message: String::new(),
        low_battery: low_battery::LowBattery::load(),
        resume_low_battery: request.mode().is_none(),
        quit_after_low_battery: false,
        proxy,
        indicator,
        xfce_panel_available,
        xfce_panel_visible: None,
        xfce_panel_probe_pending: false,
        closing_panel_window: None,
        tray: None,
        tray_generation: 0,
        tray_deadline: None,
        start_in_tray: false,
        startup_request: (request.mode().is_some() || matches!(request, instance::Request::IndicatorSettings))
            .then_some(request),
    };
    if matches!(request, instance::Request::EnableTray) {
        app.select_indicator(Indicator::Tray);
    } else if app.indicator == Indicator::Tray {
        match app.start_tray() {
            Ok(()) => app.start_in_tray = matches!(request, instance::Request::Background),
            Err(error) => eprintln!("Vatra tray unavailable: {error}"),
        }
    }
    app.sample();
    let result = event_loop.run_app(&mut app);
    if let Err(error) = app.history.save(history::now()) {
        eprintln!("Cannot save Vatra history: {error}");
    }
    result?;
    match app.error {
        Some(error) => Err(error.into()),
        None => Ok(()),
    }
}
