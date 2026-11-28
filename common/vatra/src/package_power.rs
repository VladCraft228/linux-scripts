use std::{collections::BTreeMap, fs, path::{Path, PathBuf}, time::Instant};

#[derive(Clone, Copy)]
struct Counter {
    energy: u64,
    range: u64,
}

#[derive(Default)]
pub struct PackagePower {
    previous: Option<(Instant, BTreeMap<PathBuf, Counter>)>,
    pub watts: Option<f64>,
    pub available: bool,
}

fn counters(root: &Path) -> BTreeMap<PathBuf, Counter> {
    let mut result = BTreeMap::new();
    let class = root.join("class/powercap");
    let entries = [class.clone(), class.join("intel-rapl"), class.join("amd-rapl")]
        .into_iter().filter_map(|directory| fs::read_dir(directory).ok()).flatten();
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Some((driver, package)) = name.to_str().and_then(|name| name.split_once(':')) else { continue; };
        if !matches!(driver, "intel-rapl" | "amd-rapl") || package.parse::<u32>().is_err() {
            continue;
        }
        let Ok(path) = entry.path().canonicalize() else { continue; };
        if result.contains_key(&path) { continue; }
        let name = fs::read_to_string(path.join("name")).unwrap_or_default();
        if !name.trim().starts_with("package-") { continue; }
        let number = |name| fs::read_to_string(path.join(name)).ok()?.trim().parse::<u64>().ok();
        let (Some(energy), Some(range)) = (number("energy_uj"), number("max_energy_range_uj"))
            else { return BTreeMap::new(); };
        if range == 0 || energy > range { return BTreeMap::new(); }
        result.insert(path, Counter { energy, range });
    }
    result
}

fn average_watts(old: &BTreeMap<PathBuf, Counter>, new: &BTreeMap<PathBuf, Counter>, seconds: f64) -> Option<f64> {
    if !(0.25..=10.0).contains(&seconds) || old.is_empty() || old.len() != new.len() {
        return None;
    }
    let mut energy = 0.0;
    for (path, current) in new {
        let last = old.get(path)?;
        if last.range != current.range { return None; }
        let delta = if current.energy >= last.energy {
            current.energy - last.energy
        } else {
            current.range - last.energy + current.energy
        };
        energy += delta as f64;
    }
    Some(energy / (seconds * 1_000_000.0))
}

impl PackagePower {
    pub fn sample(&mut self, root: &Path) {
        let time = Instant::now();
        let current = counters(root);
        self.available = !current.is_empty();
        self.watts = self.previous.as_ref().and_then(|(when, prior)| {
            average_watts(prior, &current, time.duration_since(*when).as_secs_f64())
        });
        self.previous = self.available.then_some((time, current));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn discovers_package_zones_without_counting_subzones_or_duplicate_links() -> std::io::Result<()> {
        let root = std::env::temp_dir().join(format!("vatra-powercap-{}", std::process::id()));
        let class = root.join("class/powercap");
        let package = class.join("intel-rapl/intel-rapl:0");
        for (path, name) in [(&package, "package-0"), (&class.join("intel-rapl:0:0"), "core")] {
            fs::create_dir_all(path)?;
            fs::write(path.join("name"), name)?;
            fs::write(path.join("energy_uj"), "1000000")?;
            fs::write(path.join("max_energy_range_uj"), "100000000")?;
        }
        std::os::unix::fs::symlink(&package, class.join("intel-rapl:0"))?;
        assert_eq!(counters(&root).len(), 1);
        fs::remove_dir_all(root)?;
        Ok(())
    }

    #[test]
    fn computes_package_power_with_wraparound_and_skips_long_gaps() {
        let before = BTreeMap::from([(PathBuf::from("package"), Counter { energy: 90_000_000, range: 100_000_000 })]);
        let after = BTreeMap::from([(PathBuf::from("package"), Counter { energy: 10_000_000, range: 100_000_000 })]);
        assert_eq!(average_watts(&before, &after, 2.0), Some(10.0));
        assert_eq!(average_watts(&before, &after, 100.0), None);
        assert_eq!(average_watts(&before, &BTreeMap::new(), 2.0), None);
    }
}
