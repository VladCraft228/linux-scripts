import contextlib
import io
from pathlib import Path
import runpy
from types import SimpleNamespace
import unittest
from unittest.mock import patch

helper = runpy.run_path(str(Path(__file__).resolve().parents[1] / "packaging/vatra-tlp-helper"))
api = helper["edit_wifi"].__globals__
configured = {"WIFI_PWR_ON_AC": '"off"', "WIFI_PWR_ON_BAT": '"on"'}
changed = {**configured, "WIFI_PWR_ON_AC": '"on"'}
current = {"wlan0": "off"}


class WifiTest(unittest.TestCase):
    def test_inactive_source_saves_without_touching_live_driver(self):
        plan = ("BAT", configured, "/usr/sbin/iw", current, None, {}, "token")
        writes = []
        with patch.dict(api, wifi_plan=lambda *_: plan, effective_config=lambda: changed,
                        verify_wifi_manager=lambda *_: None, battery_status=lambda: ("BAT", 60),
                        wifi_live=lambda: ("/usr/sbin/iw", current),
                        store_override=lambda data, _: writes.append(data),
                        run=lambda *_: self.fail("Inactive source wrote to driver")), \
             contextlib.redirect_stdout(io.StringIO()) as result:
            helper["edit_wifi"]("AC", "on", "token")
        self.assertEqual(len(writes), 1)
        self.assertIn(b"WIFI_PWR_ON_AC=on", writes[0])
        self.assertIn("saved", result.getvalue())

    def test_failed_live_verification_rolls_back_driver_and_config(self):
        before_file = b"# Managed by Vatra\nWIFI_PWR_ON_AC=off\n"
        plan = ("AC", configured, "/usr/sbin/iw", current, before_file, {}, "token")
        with patch.dict(api, wifi_plan=lambda *_: plan, effective_config=lambda: changed,
                        verify_wifi_manager=lambda *_: None, battery_status=lambda: ("AC", 60),
                        wifi_live=lambda: ("/usr/sbin/iw", current)):
            writes, commands = [], []
            with patch.dict(api, store_override=lambda data, _: writes.append(data),
                            run=lambda *args: commands.append(args)):
                with self.assertRaisesRegex(ValueError, "could not be verified"):
                    helper["edit_wifi"]("AC", "on", "token")
            self.assertEqual(writes[-1], before_file)
            self.assertEqual([command[-1] for command in commands], ["on", "off"])

    def test_network_manager_requires_ignore_for_active_wifi_profiles(self):
        def fake_run(*args, **kwargs):
            if "systemctl" in args[0]:
                return SimpleNamespace(stdout="LoadState=loaded\nActiveState=active\n")
            if "UUID,TYPE" in args:
                self.assertIn("--active", args)
                return SimpleNamespace(stdout="id:wifi\n")
            if "connection.id" in args:
                self.assertEqual(kwargs.get("locale"), "C.UTF-8")
                return SimpleNamespace(stdout="Домашній Wi-Fi\n")
            return SimpleNamespace(stdout="3 (enable)\n")

        with patch.dict(api, run=fake_run):
            with self.assertRaisesRegex(ValueError, "NetworkManager profile .*Домашній Wi-Fi"):
                helper["verify_network_manager"]()

    def test_inactive_saved_wifi_profile_doesnt_block_current_connection(self):
        def fake_run(*args, **kwargs):
            if "systemctl" in args[0]:
                return SimpleNamespace(stdout="LoadState=loaded\nActiveState=active\n")
            if "UUID,TYPE" in args:
                profiles = "home:wifi\nethernet:802-3-ethernet\n"
                if "--active" not in args:
                    profiles += "iphone:wifi\n"
                return SimpleNamespace(stdout=profiles)
            self.assertEqual(args[-1], "home")
            return SimpleNamespace(stdout="1 (ignore)\n")

        with patch.dict(api, run=fake_run):
            helper["verify_network_manager"]()


if __name__ == "__main__":
    unittest.main()
