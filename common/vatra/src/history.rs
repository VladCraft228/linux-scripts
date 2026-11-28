use std::{
    collections::BTreeMap,
    fs::{self, OpenOptions},
    io::{self, Read, Write},
    os::unix::fs::OpenOptionsExt,
    path::{Path, PathBuf},
    time::{SystemTime, UNIX_EPOCH},
};

pub const WINDOW_SECONDS: u64 = 600;
const MAX_FILE_BYTES: u64 = 64 * 1024;
const SAVE_INTERVAL: u64 = 30;
pub const DISCHARGE_WINDOWS: [u64; 3] = [60, 300, WINDOW_SECONDS];

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Metric {
    #[default]
    Power,
    Charge,
    Temperature,
}

impl Metric {
    pub const ALL: [Self; 3] = [Self::Power, Self::Charge, Self::Temperature];

    pub fn label(self) -> &'static str {
        match self {
            Self::Power => "Power",
            Self::Charge => "Charge",
            Self::Temperature => "Temperature",
        }
    }

    pub fn unit(self) -> &'static str {
        match self {
            Self::Power => "W",
            Self::Charge => "%",
            Self::Temperature => "°C",
        }
    }

    fn valid(self, value: f64) -> bool {
        match self {
            Self::Power => (-1e4..=1e4).contains(&value),
            Self::Charge => (0.0..=100.0).contains(&value),
            Self::Temperature => (-100.0..=200.0).contains(&value),
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Sample {
    pub watts: Option<f64>,
    pub percent: Option<f64>,
    pub temperature: Option<f64>,
}

impl Sample {
    fn value(self, metric: Metric) -> Option<f64> {
        match metric {
            Metric::Power => self.watts,
            Metric::Charge => self.percent,
            Metric::Temperature => self.temperature,
        }
    }

    fn checked(self) -> Self {
        Self {
            watts: self.watts.filter(|&value| Metric::Power.valid(value)),
            percent: self.percent.filter(|&value| Metric::Charge.valid(value)),
            temperature: self.temperature.filter(|&value| Metric::Temperature.valid(value)),
        }
    }
}

pub struct DischargeStats {
    pub average: f64,
    pub minimum: f64,
    pub maximum: f64,
    pub samples: u32,
}

pub struct History {
    path: Option<PathBuf>,
    samples: BTreeMap<u64, Sample>,
    saved_at: u64,
    dirty: bool,
}

pub fn now() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_secs()
}

impl History {
    pub fn load() -> Self {
        let path = std::env::var_os("XDG_STATE_HOME")
            .map(PathBuf::from)
            .filter(|path| path.is_absolute())
            .or_else(|| std::env::var_os("HOME").map(|home| PathBuf::from(home).join(".local/state")))
            .map(|path| path.join("vatra/battery-power.tsv"));
        let time = now();
        let samples = path.as_ref().map(|path| Self::read(path, time)).unwrap_or_default();
        Self { path, samples, saved_at: time, dirty: false }
    }

    fn read(path: &Path, time: u64) -> BTreeMap<u64, Sample> {
        let Ok(file) = fs::File::open(path) else { return BTreeMap::new() };
        let mut contents = String::new();
        if file.take(MAX_FILE_BYTES).read_to_string(&mut contents).is_err() {
            return BTreeMap::new();
        }
        contents.lines().filter_map(|line| {
            let mut fields = line.split('\t');
            let timestamp = fields.next()?.parse::<u64>().ok()?;
            if !(time.saturating_sub(WINDOW_SECONDS)..=time).contains(&timestamp) {
                return None;
            }
            fn value(field: Option<&str>) -> Option<f64> {
                field?.parse::<f64>().ok()
            }
            let watts = value(Some(fields.next()?));
            let percent = value(fields.next());
            let temperature = value(fields.next());
            Some((timestamp, Sample { watts, percent, temperature }.checked()))
        }).collect()
    }

    pub fn points(&self, metric: Metric, start: u64, end: u64) -> impl Iterator<Item = (u64, Option<f64>)> + '_ {
        self.samples.range(start..=end).map(move |(&time, &sample)| (time, sample.value(metric)))
    }

    pub fn discharge_stats(&self, now: u64, seconds: u64) -> Option<DischargeStats> {
        let mut readings = self.samples.range(now.saturating_sub(seconds)..=now)
            .filter_map(|(_, sample)| {
                // Discharge samples are negated at collection, even at zero watts.
                sample.watts.filter(|watts| watts.is_sign_negative()).map(f64::abs)
            });
        let first = readings.next()?;
        let (sum, count, minimum, maximum) = readings.fold(
            (first, 1_u32, first, first),
            |(sum, count, min, max), watts| (sum + watts, count + 1, min.min(watts), max.max(watts)),
        );
        Some(DischargeStats {
            average: sum / f64::from(count),
            minimum,
            maximum,
            samples: count,
        })
    }

    pub fn record(&mut self, time: u64, sample: Sample) {
        self.samples.retain(|timestamp, _| (time.saturating_sub(WINDOW_SECONDS)..=time).contains(timestamp));
        self.samples.insert(time, sample.checked());
        self.dirty = true;
        if time < self.saved_at || time - self.saved_at >= SAVE_INTERVAL {
            self.saved_at = time;
            if let Err(error) = self.save(time) {
                eprintln!("Cannot save Vatra history: {error}");
            }
        }
    }

    pub fn save(&mut self, time: u64) -> io::Result<()> {
        let Some(path) = self.path.as_ref().filter(|_| self.dirty) else { return Ok(()) };
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent)?;
        }
        let mut samples = Self::read(path, time);
        samples.extend(self.samples.range(time.saturating_sub(WINDOW_SECONDS)..=time)
            .map(|(&timestamp, &sample)| (timestamp, sample)));
        let nonce = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_nanos();
        let temporary = path.with_extension(format!("tmp.{}.{nonce}", std::process::id()));
        let mut file = OpenOptions::new().write(true).create_new(true).mode(0o600).open(&temporary)?;
        let result = (|| {
            let field = |value: Option<f64>| value.map_or_else(|| "-".into(), |value| format!("{value:.4}"));
            for (timestamp, sample) in samples {
                writeln!(file, "{timestamp}\t{}\t{}\t{}",
                    field(sample.watts), field(sample.percent), field(sample.temperature))?;
            }
            file.flush()?;
            fs::rename(&temporary, path)
        })();
        if result.is_err() {
            let _ = fs::remove_file(&temporary);
        } else {
            self.dirty = false;
        }
        result
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn power(watts: f64) -> Sample {
        Sample { watts: Some(watts), ..Sample::default() }
    }

    #[test]
    fn discharge_windows_exclude_charging_missing_and_future_samples() {
        let history = History {
            path: None,
            samples: BTreeMap::from([
                (399, power(-100.0)),
                (400, power(-8.0)),
                (700, power(-14.0)),
                (940, power(-6.0)),
                (980, Sample::default()),
                (990, power(25.0)),
                (1000, power(-10.0)),
                (1001, power(-100.0)),
            ]),
            saved_at: 1000,
            dirty: false,
        };
        let actual = DISCHARGE_WINDOWS.map(|seconds| {
            let stats = history.discharge_stats(1000, seconds).unwrap();
            (stats.average, stats.minimum, stats.maximum, stats.samples)
        });
        assert_eq!(actual, [(8.0, 6.0, 10.0, 2), (10.0, 6.0, 14.0, 3), (9.5, 6.0, 14.0, 4)]);
        assert!(history.discharge_stats(999, 19).is_none());
    }

    #[test]
    fn history_round_trip_discards_expired_points_and_keeps_gaps() {
        let path = std::env::temp_dir().join(format!("vatra-history-test-{}", std::process::id()));
        let mut history = History {
            path: Some(path.clone()), samples: BTreeMap::new(), saved_at: 100, dirty: false,
        };
        fs::write(&path, "100\t-7.0\n708\t-6.0\n").unwrap();
        history.record(710, Sample { watts: Some(-5.25), percent: Some(73.0), temperature: Some(34.5) });
        history.record(712, Sample { watts: None, percent: Some(102.0), temperature: None });
        history.save(712).unwrap();
        history.samples = History::read(&path, 712);

        let points = |metric| history.points(metric, 708, 712).collect::<Vec<_>>();
        assert_eq!(points(Metric::Power), [(708, Some(-6.0)), (710, Some(-5.25)), (712, None)]);
        assert_eq!(points(Metric::Charge), [(708, None), (710, Some(73.0)), (712, None)]);
        assert_eq!(points(Metric::Temperature), [(708, None), (710, Some(34.5)), (712, None)]);
        assert!(!history.samples.contains_key(&100));
        fs::remove_file(path).unwrap();
    }
}
