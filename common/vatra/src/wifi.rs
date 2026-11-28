use std::process::Command;

pub struct Status {
    pub ac: String,
    pub battery: String,
    pub live: String,
    pub blocked: String,
}

impl Status {
    pub fn read(helper: Option<&str>) -> Result<Self, String> {
        let helper = helper.ok_or("Install the Vatra TLP helper to check Wi-Fi power saving.")?;
        let output = Command::new(helper).arg("--wifi-status").output()
            .map_err(|error| format!("Could not check Wi-Fi power saving: {error}"))?;
        if !output.status.success() {
            let message = String::from_utf8_lossy(&output.stderr).trim().to_owned();
            return Err(if message.is_empty() { "Wi-Fi status is unavailable.".into() } else { message });
        }
        let text = String::from_utf8_lossy(&output.stdout);
        let invalid = "Invalid Wi-Fi status. Update the Vatra TLP helper.";
        let mut fields = text.trim_end_matches(['\n', '\r']).splitn(4, '\t');
        Ok(Self {
            ac: fields.next().ok_or(invalid)?.to_owned(),
            battery: fields.next().ok_or(invalid)?.to_owned(),
            live: fields.next().ok_or(invalid)?.to_owned(),
            blocked: fields.next().ok_or(invalid)?.to_owned(),
        })
    }
}
