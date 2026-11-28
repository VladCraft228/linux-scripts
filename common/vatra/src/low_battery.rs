use std::{
    env, fs,
    io::{self, BufRead, BufReader},
    path::{Path, PathBuf},
    process::{ChildStdin, Command, Stdio},
};

pub const THRESHOLDS: [u8; 5] = [10, 15, 20, 25, 30];

pub enum Event {
    Ready,
    Active(bool),
    Stopped(Option<String>),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Settings {
    enabled: bool,
    threshold_index: usize,
}

impl Default for Settings {
    fn default() -> Self {
        Self { enabled: false, threshold_index: 2 }
    }
}

impl Settings {
    fn read(path: &Path) -> io::Result<Self> {
        let contents = fs::read_to_string(path)?;
        let mut settings = Self::default();
        for (key, value) in contents.lines().filter_map(|line| line.split_once('=')) {
            match key {
                "enabled" => settings.enabled = value == "true",
                "threshold" => {
                    if let Ok(percent) = value.parse::<u8>() {
                        if let Some(index) = THRESHOLDS.iter().position(|threshold| *threshold == percent) {
                            settings.threshold_index = index;
                        }
                    }
                }
                _ => {}
            }
        }
        Ok(settings)
    }

    fn save(self, path: &Path) -> io::Result<()> {
        let directory = path.parent().ok_or(io::ErrorKind::InvalidInput)?;
        fs::create_dir_all(directory)?;
        let temporary = path.with_extension(format!("tmp-{}", std::process::id()));
        let contents = format!("enabled={}\nthreshold={}\n",
            self.enabled, THRESHOLDS[self.threshold_index]);
        let result = fs::write(&temporary, contents).and_then(|_| fs::rename(&temporary, path));
        if result.is_err() { let _ = fs::remove_file(temporary); }
        result
    }
}

fn config_path() -> Option<PathBuf> {
    env::var_os("XDG_CONFIG_HOME").map(PathBuf::from).filter(|path| path.is_absolute())
        .or_else(|| env::var_os("HOME").map(|home| PathBuf::from(home).join(".config")))
        .map(|directory| directory.join("vatra/low-battery"))
}

#[derive(Default)]
pub struct LowBattery {
    settings: Settings,
    worker_input: Option<ChildStdin>,
    pub pending: bool,
    pub active: bool,
    pub message: String,
}

impl LowBattery {
    pub fn load() -> Self {
        let mut protection = Self::default();
        if let Some(path) = config_path() {
            match Settings::read(&path) {
                Ok(settings) => protection.settings = settings,
                Err(error) if error.kind() == io::ErrorKind::NotFound => {}
                Err(error) => protection.message = format!("Could not load low-battery settings: {error}"),
            }
        }
        protection
    }

    pub fn threshold(&self) -> u8 {
        THRESHOLDS[self.settings.threshold_index]
    }

    pub fn enabled(&self) -> bool {
        self.settings.enabled
    }

    fn save(&mut self, settings: Settings) -> bool {
        let result = config_path().ok_or(io::ErrorKind::NotFound.into())
            .and_then(|path| settings.save(&path));
        match result {
            Ok(()) => {
                self.settings = settings;
                true
            }
            Err(error) => {
                self.message = format!("Could not save low-battery settings: {error}");
                false
            }
        }
    }

    pub fn set_enabled(&mut self, enabled: bool) -> bool {
        self.save(Settings { enabled, ..self.settings })
    }

    pub fn change_threshold(&mut self) {
        let threshold_index = (self.settings.threshold_index + 1) % THRESHOLDS.len();
        self.save(Settings { threshold_index, ..self.settings });
    }

    pub fn running(&self) -> bool {
        self.worker_input.is_some()
    }

    pub fn blocks_manual_changes(&self) -> bool {
        self.active || self.pending
    }

    pub fn stop(&mut self) {
        self.worker_input.take();
        self.pending = true;
        self.message = "Restoring saved TLP settings…".into();
    }

    pub fn start(&mut self, helper: &str, send: impl Fn(Event) + Send + 'static) {
        let result = Command::new("/usr/bin/pkexec")
            .args(["--disable-internal-agent", helper])
            .arg("--watch-low-battery")
            .arg(self.threshold().to_string())
            .stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::piped())
            .spawn();
        let mut child = match result {
            Ok(child) => child,
            Err(error) => {
                self.message = format!("Could not start low-battery protection: {error}");
                return;
            }
        };
        self.worker_input = child.stdin.take();
        let stdout = child.stdout.take().expect("piped helper output");
        self.pending = true;
        self.message = "Waiting for administrator authorization…".into();
        std::thread::spawn(move || {
            for line in BufReader::new(stdout).lines().map_while(Result::ok) {
                match line.as_str() {
                    "ready" => send(Event::Ready),
                    "active" => send(Event::Active(true)),
                    "restored" => send(Event::Active(false)),
                    _ => (),
                }
            }
            let error = match child.wait_with_output() {
                Ok(output) if output.status.success() => None,
                Ok(output) if output.status.code() == Some(126) => Some("Authorization cancelled.".into()),
                Ok(output) if output.status.code() == Some(127) => Some("Authorization unavailable or denied.".into()),
                Ok(output) => Some(match String::from_utf8_lossy(&output.stderr).trim() {
                    "" => format!("Low-battery protection stopped ({})", output.status),
                    details => details.to_owned(),
                }),
                Err(error) => Some(format!("Could not check low-battery protection: {error}")),
            };
            send(Event::Stopped(error));
        });
    }

    pub fn handle(&mut self, event: Event) {
        match event {
            Event::Ready if self.running() => {
                self.pending = false;
                self.message = "Watching battery level for this session.".into();
            }
            Event::Active(active) if self.running() => {
                self.active = active;
                self.message = if active { "Temporary Power Saver is active." }
                    else { "Saved TLP settings restored. Watching battery level." }.into();
            }
            Event::Stopped(error) => {
                self.worker_input.take();
                self.pending = false;
                self.active = false;
                self.message = match (self.enabled(), error) {
                    (true, Some(error)) => format!("Paused: {error}"),
                    (true, None) => "Paused. Select Retry to resume protection.".into(),
                    (false, Some(error)) => error,
                    (false, None) => "Low-battery protection is off.".into(),
                };
            }
            _ => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn remembers_enabled_threshold_and_explicit_disable() -> io::Result<()> {
        let directory = env::temp_dir().join(format!("vatra-low-battery-{}", std::process::id()));
        let path = directory.join("low-battery");
        let enabled = Settings { enabled: true, threshold_index: 4 };
        enabled.save(&path)?;
        assert_eq!(Settings::read(&path)?, enabled);

        let mut protection = LowBattery { settings: Settings::read(&path)?, ..Default::default() };
        protection.handle(Event::Stopped(Some("Authorization cancelled.".into())));
        assert!(protection.enabled());
        assert!(!protection.running());
        assert_eq!(Settings::read(&path)?, enabled);

        let disabled = Settings { enabled: false, ..enabled };
        disabled.save(&path)?;
        assert_eq!(Settings::read(&path)?, disabled);
        fs::remove_dir_all(directory)?;
        Ok(())
    }
}
