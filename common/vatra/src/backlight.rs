use crate::gio::*;
use std::{
    ffi::CString,
    fs,
    path::Path,
    ptr::{null, null_mut},
};

#[derive(Debug)]
pub struct Backlight {
    name: String,
    value: u32,
    maximum: u32,
}

impl Backlight {
    fn read(root: &Path) -> Result<Self, String> {
        let devices = fs::read_dir(root).map_err(|_| "No Linux backlight interface is available.")?;
        let mut candidates = Vec::new();
        for entry in devices.flatten() {
            let Ok(name) = entry.file_name().into_string() else { continue; };
            if !name.bytes().all(|byte| byte.is_ascii_alphanumeric() || b"._-:".contains(&byte)) {
                continue;
            }
            let path = entry.path();
            let read = |file| fs::read_to_string(path.join(file)).ok();
            let priority = match read("type").as_deref().map(str::trim) {
                Some("firmware") => 0,
                Some("platform") => 1,
                Some("raw") => 2,
                _ => continue,
            };
            let number = |file| read(file).and_then(|text| text.trim().parse::<u32>().ok());
            let (Some(maximum), Some(value)) = (number("max_brightness"), number("brightness")) else {
                continue;
            };
            if maximum > 0 && value <= maximum {
                candidates.push((priority, Self { name, value, maximum }));
            }
        }
        candidates.sort_by_key(|(priority, _)| *priority);
        let mut candidates = candidates.into_iter();
        let (priority, result) = candidates.next().ok_or("No supported backlight was found.")?;
        if candidates.next().is_some_and(|(next, _)| priority == next) {
            return Err("Multiple backlights have the same priority. The internal panel is ambiguous.".into());
        }
        Ok(result)
    }

    fn read_system() -> Result<Self, String> {
        #[cfg(feature = "test-support")]
        if let Some(root) = std::env::var_os("VATRA_TEST_SYSFS") {
            return Self::read(&Path::new(&root).join("class/backlight"));
        }
        Self::read(Path::new("/sys/class/backlight"))
    }

    pub fn percent(&self) -> u8 {
        ((u64::from(self.value) * 100 + u64::from(self.maximum) / 2) / u64::from(self.maximum)) as u8
    }

    fn raw_level(&self, percent: u8) -> u32 {
        let percent = u64::from(percent.clamp(1, 100));
        ((u64::from(self.maximum) * percent + 50) / 100).max(1) as u32
    }

    pub fn request(&self, percent: u8) -> Option<(String, u32)> {
        let level = self.raw_level(percent);
        (self.value != level).then(|| (self.name.clone(), level))
    }
}

pub struct Control {
    pub device: Result<Backlight, String>,
    pub drag: Option<u8>,
    pub pending: Option<u8>,
    pub message: String,
}

impl Default for Control {
    fn default() -> Self {
        Self {
            device: Err("Backlight has not been checked.".into()),
            drag: None,
            pending: None,
            message: String::new(),
        }
    }
}

impl Control {
    pub fn refresh(&mut self) {
        self.device = Backlight::read_system();
    }
}

pub fn apply(name: &str, value: u32) -> Result<(), String> {
    #[cfg(feature = "test-support")]
    if std::env::var_os("VATRA_TEST_SYSFS").is_some() {
        return Err("Brightness writes are disabled with test sysfs.".into());
    }
    let device = Backlight::read_system()?;
    if device.name != name || !(1..=device.maximum).contains(&value) {
        return Err("The backlight device changed. Try again.".into());
    }
    let arguments = CString::new(format!("('backlight', '{name}', {value})"))
        .map_err(|_| "Invalid backlight device name.")?;
    unsafe {
        let bus = g_bus_get_sync(1, null_mut(), null_mut()); // G_BUS_TYPE_SYSTEM
        if bus.is_null() { return Err("Could not reach the system D-Bus.".into()); }
        g_dbus_connection_set_exit_on_close(bus, 0);
        let args = g_variant_parse(c"(ssu)".as_ptr(), arguments.as_ptr(), null(), null_mut(), null_mut());
        if args.is_null() {
            g_object_unref(bus);
            return Err("Could not prepare the brightness request.".into());
        }
        let reply = g_dbus_connection_call_sync(bus, c"org.freedesktop.login1".as_ptr(),
            c"/org/freedesktop/login1/session/auto".as_ptr(), c"org.freedesktop.login1.Session".as_ptr(),
            c"SetBrightness".as_ptr(), args, c"()".as_ptr(), 0, 2500, null_mut(), null_mut());
        g_variant_unref(args);
        g_object_unref(bus);
        if reply.is_null() { return Err("The system session could not change this backlight.".into()); }
        g_variant_unref(reply);
    }
    let actual = Backlight::read_system()?;
    if actual.name != name || actual.value != value {
        return Err("The requested brightness could not be verified.".into());
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn brightness_rounds_and_never_requests_zero() {
        let backlight = Backlight { name: "amdgpu_bl1".into(), value: 128, maximum: 255 };
        assert_eq!(backlight.percent(), 50);
        assert_eq!(backlight.request(50), None);
        assert_eq!(backlight.request(0), Some(("amdgpu_bl1".into(), 3)));
        assert_eq!(backlight.request(100), Some(("amdgpu_bl1".into(), 255)));
        let coarse = Backlight { maximum: 2, ..backlight };
        assert_eq!(coarse.raw_level(1), 1);
    }

    #[test]
    fn firmware_is_preferred_and_tied_devices_are_reported() -> std::io::Result<()> {
        let root = std::env::temp_dir().join(format!("vatra-backlight-{}", std::process::id()));
        let device = |name: &str, kind: &str| -> std::io::Result<()> {
            let path = root.join(name);
            fs::create_dir_all(&path)?;
            fs::write(path.join("type"), kind)?;
            fs::write(path.join("brightness"), "50")?;
            fs::write(path.join("max_brightness"), "100")
        };
        device("amdgpu_bl1", "raw")?;
        device("acpi_video0", "firmware")?;
        assert_eq!(Backlight::read(&root).unwrap().name, "acpi_video0");
        device("acpi_video1", "firmware")?;
        assert!(Backlight::read(&root).unwrap_err().contains("ambiguous"));
        fs::remove_dir_all(root)?;
        Ok(())
    }
}
