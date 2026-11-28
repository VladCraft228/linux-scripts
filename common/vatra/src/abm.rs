use std::process::Command;

pub struct Status {
    pub ac: Option<u8>,
    pub battery: Option<u8>,
    pub live: u8,
    pub panel: String,
    pub blocked: String,
}

impl Status {
    pub fn read(helper: Option<&str>) -> Result<Self, String> {
        let helper = helper.ok_or("Install the Vatra TLP helper to check adaptive backlight.")?;
        let output = Command::new(helper).arg("--abm-status").output()
            .map_err(|error| format!("Could not check adaptive backlight: {error}"))?;
        if !output.status.success() {
            let message = String::from_utf8_lossy(&output.stderr).trim().to_owned();
            return Err(if message.is_empty() { "Adaptive backlight status is unavailable.".into() } else { message });
        }
        let text = String::from_utf8_lossy(&output.stdout);
        let invalid = "Invalid adaptive backlight status. Update the Vatra TLP helper.";
        let mut fields = text.trim_end_matches(['\n', '\r']).splitn(5, '\t');
        let level = |value: &str| value.parse::<u8>().ok().filter(|value| *value <= 4);
        Ok(Self {
            ac: level(fields.next().ok_or(invalid)?),
            battery: level(fields.next().ok_or(invalid)?),
            live: level(fields.next().ok_or(invalid)?).ok_or(invalid)?,
            panel: fields.next().ok_or(invalid)?.into(),
            blocked: fields.next().ok_or(invalid)?.into(),
        })
    }
}
