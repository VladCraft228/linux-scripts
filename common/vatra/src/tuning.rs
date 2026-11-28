use std::process::Command;

pub struct OptionState {
    pub first: String,
    pub second: String,
    pub device: String,
    pub blocked: String,
}

impl OptionState {
    fn parse(expected: &str, line: &str) -> Result<Self, String> {
        let invalid = "Invalid tuning status. Update the Vatra TLP helper.";
        let fields: Vec<_> = line.splitn(5, '\t').collect();
        let [name, first, second, device, blocked] = fields.as_slice() else { return Err(invalid.into()); };
        if *name != expected { return Err(invalid.into()); }
        Ok(Self { first: (*first).into(), second: (*second).into(),
            device: (*device).into(), blocked: (*blocked).into() })
    }

    pub fn editable(&self) -> bool { self.blocked.is_empty() }

    pub fn thresholds(&self) -> [Option<u8>; 2] {
        [&self.first, &self.second].map(|value| value.parse().ok())
    }
}

pub struct Cpu {
    pub boost: OptionState,
    pub governor: OptionState,
}

fn read(helper: Option<&str>, group: &str) -> Result<String, String> {
    let helper = helper.ok_or("Install the Vatra TLP helper to inspect this setting.")?;
    let output = Command::new(helper).args(["--tuning-status", group]).output()
        .map_err(|error| format!("Could not inspect hardware settings: {error}"))?;
    if !output.status.success() {
        let message = String::from_utf8_lossy(&output.stderr).trim().to_owned();
        return Err(if message.is_empty() { "Hardware settings are unavailable.".into() } else { message });
    }
    String::from_utf8(output.stdout).map_err(|_| "Invalid hardware status.".into())
}

impl Cpu {
    pub fn governors(&self) -> impl Iterator<Item = &str> {
        self.governor.second.split(',').filter(|name| !name.is_empty() && *name != "-")
    }

    pub fn supports_preset_boost(&self) -> bool {
        self.boost.editable() && self.boost.device != "per-policy"
    }

    pub fn read(helper: Option<&str>) -> Result<Self, String> {
        let text = read(helper, "cpu")?;
        let mut lines = text.lines();
        let missing = "Missing CPU tuning status.";
        Ok(Self {
            boost: OptionState::parse("boost", lines.next().ok_or(missing)?)?,
            governor: OptionState::parse("governor", lines.next().ok_or(missing)?)?,
        })
    }
}

pub fn charge(helper: Option<&str>) -> Result<OptionState, String> {
    let text = read(helper, "battery")?;
    OptionState::parse("charge", text.lines().next().ok_or("Missing battery tuning status.")?)
}

pub fn adjust_threshold(draft: &mut [Option<u8>; 2], index: usize, step: i8) {
    if let Some(value) = draft[index] {
        let minimum = if index == 0 { 0 } else { draft[0].map_or(1, |start| start.saturating_add(1)) };
        let maximum = if index == 0 { draft[1].map_or(99, |end| end.saturating_sub(1)) } else { 100 };
        if minimum <= maximum {
            draft[index] = Some((i16::from(value) + i16::from(step)).clamp(i16::from(minimum), i16::from(maximum)) as u8);
        }
    }
}
