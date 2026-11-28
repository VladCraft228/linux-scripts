use std::process::Command;

pub struct Status {
    pub enabled: Option<bool>,
    pub blocked: String,
    pub devices: Vec<(String, bool)>,
}

impl Status {
    pub fn read(helper: Option<&str>) -> Result<Self, String> {
        let helper = helper.ok_or("Install the Vatra TLP helper to check USB autosuspend.")?;
        let output = Command::new(helper).arg("--usb-status").output()
            .map_err(|error| format!("Could not check USB autosuspend: {error}"))?;
        if !output.status.success() {
            let message = String::from_utf8_lossy(&output.stderr).trim().to_owned();
            return Err(if message.is_empty() { "USB autosuspend status is unavailable.".into() } else { message });
        }
        let text = String::from_utf8_lossy(&output.stdout);
        let invalid = "Invalid USB status. Update the Vatra TLP helper.";
        let mut lines = text.lines();
        let (policy, blocked) = lines.next().and_then(|line| line.split_once('\t')).ok_or(invalid)?;
        let enabled = match policy { "0" => Some(false), "1" => Some(true), _ => None };
        let devices = lines.map(|line| {
            let mut fields = line.split('\t');
            let id = fields.next().ok_or(invalid)?;
            let name = fields.next().ok_or(invalid)?;
            let auto = match fields.next() {
                Some("auto") => true,
                Some("on") => false,
                _ => return Err(invalid),
            };
            let label = if name.is_empty() { id.to_owned() } else { format!("{name} ({id})") };
            Ok((label, auto))
        }).collect::<Result<_, _>>()?;
        Ok(Self { enabled, blocked: blocked.into(), devices })
    }
}
