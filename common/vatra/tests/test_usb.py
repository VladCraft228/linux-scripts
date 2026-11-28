import contextlib
import io
from pathlib import Path
import runpy
import tempfile
import unittest
from unittest.mock import patch

helper = runpy.run_path(str(Path(__file__).resolve().parents[1] / "packaging/vatra-tlp-helper"))
api = helper["edit_usb"].__globals__
before = {"USB_AUTOSUSPEND": '"1"', "USB_EXCLUDE_AUDIO": '"1"'}
after = {**before, "USB_AUTOSUSPEND": '"0"'}


class UsbTest(unittest.TestCase):
    def test_lists_peripherals_with_live_control_and_skips_hubs_and_interfaces(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            for name in ("1-1", "1-1:1.0", "usb1"):
                device = root / name
                (device / "power").mkdir(parents=True)
                (device / "power/control").write_text("auto\n")
                (device / "idVendor").write_text("abcd\n")
                (device / "idProduct").write_text("1234\n")
                (device / "product").write_text("USB\tDevice\n")
            with patch.dict(api, USB_DEVICES=root):
                devices = helper["usb_devices"]()
        self.assertEqual(devices, {"1-1": ("abcd:1234", "USB Device", "auto")})

    def test_preview_does_not_write_and_apply_only_stores_policy(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "usb.conf"
            writes = []
            with patch.dict(api, USB_OVERRIDE=path, battery_status=lambda: ("BAT", 60),
                            effective_config=lambda: after if writes else before,
                            verify_manager=lambda _: None,
                            store_override=lambda data, path: writes.append((data, path))), \
                 contextlib.redirect_stdout(io.StringIO()) as output:
                helper["edit_usb"]("0", None)
                self.assertFalse(writes)
                token = output.getvalue().splitlines()[0]
                helper["edit_usb"]("0", token)
            self.assertEqual(writes, [(b"# Managed by Vatra\nUSB_AUTOSUSPEND=0\n", path)])

    def test_failed_effective_config_verification_restores_previous_state(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "usb.conf"
            writes = []
            with patch.dict(api, USB_OVERRIDE=path, battery_status=lambda: ("AC", 60),
                            effective_config=lambda: before, verify_manager=lambda _: None,
                            store_override=lambda data, _: writes.append(data)), \
                 contextlib.redirect_stdout(io.StringIO()) as output:
                helper["edit_usb"]("0", None)
                token = output.getvalue().splitlines()[0]
                with self.assertRaisesRegex(ValueError, "did not select"):
                    helper["edit_usb"]("0", token)
            self.assertEqual(writes[-1], None)


if __name__ == "__main__":
    unittest.main()
