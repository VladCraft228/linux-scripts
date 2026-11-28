import contextlib
from contextlib import contextmanager
import io
from pathlib import Path
import runpy
import tempfile
import unittest
from unittest.mock import patch

helper = runpy.run_path(str(Path(__file__).resolve().parents[1] / "packaging/vatra-tlp-helper"))
api = helper["watch_low_battery"].__globals__
target = helper["low_battery_target"]
caps = helper["MAX_KEYS"]
epp = helper["KEYS"]
saved = {caps["AC"]: '"4373858"', caps["BAT"]: '"3500000"',
         epp["AC"]: '"balance_performance"', epp["BAT"]: '"balance_power"'}


class LowBatteryTest(unittest.TestCase):
    def test_threshold_and_hysteresis(self):
        self.assertFalse(target("BAT", 21, 20, False))
        self.assertTrue(target("BAT", 20, 20, False))
        self.assertTrue(target("BAT", 24, 20, True))
        self.assertFalse(target("BAT", 25, 20, True))
        self.assertFalse(target("AC", None, 20, True))
        self.assertFalse(target(None, 5, 20, False))
        self.assertTrue(target("BAT", None, 20, True))

    def test_caps_do_not_raise_the_ceiling_or_lower_it_to_the_floor(self):
        current = {"policy0": ("powersave", 412000, 1800000, "balance_power",
                               ["balance_power", "power"])}
        with patch.dict(api, preview_baseline=lambda before, _: before,
                        cpu_ranges=lambda *_: {"BAT": (412000, 4374000)}):
            self.assertEqual(helper["low_battery_settings"](saved, current, {}),
                             {epp["BAT"]: "power", caps["BAT"]: "1800000"})
            current["policy0"] = ("powersave", 412000, 412000, "balance_power", ["balance_power"])
            with self.assertRaisesRegex(ValueError, "safe lower"):
                helper["low_battery_settings"](saved, current, {})

    def test_watcher_allows_manual_changes_until_protection_is_active(self):
        transitions = []
        locks = set()
        current = ("BAT", 40)
        saved_profile = "Automatic"
        power_lock = helper["TLP_LOCK"]
        watch_lock = helper["LOW_BATTERY_WATCH_LOCK"]

        @contextmanager
        def lock(path):
            if path in locks:
                raise BlockingIOError
            locks.add(path)
            try:
                yield
            finally:
                locks.remove(path)

        manual_apply = iter([True, False])
        ticks = iter([
            ("BAT", 40, False), ("BAT", 20, False), ("BAT", 20, True), ("BAT", 23, True),
            ("BAT", 25, True), ("BAT", 19, False), ("AC", 19, True),
            ("BAT", 18, False), ("BAT", 18, True),
        ])

        def poll(*args):
            nonlocal current, saved_profile
            source, percent, protected = next(ticks)
            current = (source, percent)
            self.assertIn(watch_lock, locks)
            self.assertEqual(power_lock in locks, protected)
            if percent == 40:
                with lock(power_lock):
                    pass
            elif percent == 20:
                if next(manual_apply):
                    locks.add(power_lock)
                else:
                    saved_profile = "Balanced"
                    locks.remove(power_lock)
            elif protected:
                with self.assertRaises(BlockingIOError):
                    with lock(power_lock):
                        self.fail("Manual change overlapped with the active override.")
            return ([0], [], []) if (source, percent, protected) == ("BAT", 18, True) else ([], [], [])

        def enable():
            self.assertIn(power_lock, locks)
            transitions.append(("apply", saved_profile))
            return True

        def restore(source):
            self.assertIn(power_lock, locks)
            transitions.append((source, saved_profile))

        with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(io.StringIO()) as output:
            with patch.dict(api, LOW_BATTERY_LINK=Path(folder) / "temp.conf",
                            LOW_BATTERY_RUNTIME=Path(folder) / "target.conf", tlp_lock=lock,
                            battery_status=lambda: current, verify_manager=lambda *_, **__: True,
                            effective_config=lambda: saved, enable_low_battery=enable,
                            restore_low_battery=restore), \
                 patch.object(api["select"], "select", side_effect=poll):
                helper["watch_low_battery"](20)
        self.assertEqual(transitions, [(step, "Balanced") for step in ("apply", "BAT", "apply", "AC", "apply", "BAT")])
        self.assertEqual(output.getvalue().splitlines(),
                         ["ready", "active", "restored", "active", "restored", "active"])
        self.assertFalse(locks)

    def test_unusable_drop_in_is_removed_before_applying(self):
        current = {"policy0": ("powersave", 412000, 3500000, "balance_power",
                               ["balance_power", "power"])}
        values = {epp["BAT"]: "power", caps["BAT"]: "2800000"}
        with tempfile.TemporaryDirectory() as folder:
            link, runtime = (Path(folder) / name for name in ("temp.conf", "target.conf"))
            with patch.dict(api, LOW_BATTERY_LINK=link, LOW_BATTERY_RUNTIME=runtime,
                            prepare=lambda *_: (saved, current, {}, None),
                            read_override=lambda: (None, {}, {}),
                            low_battery_settings=lambda *_: values,
                            effective_config=lambda: saved):
                with self.assertRaisesRegex(ValueError, "did not select"):
                    helper["enable_low_battery"]()
            self.assertFalse(runtime.exists())
            self.assertFalse(link.is_symlink())


if __name__ == "__main__":
    unittest.main()
