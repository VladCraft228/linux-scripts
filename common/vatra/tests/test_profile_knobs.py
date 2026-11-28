import contextlib
import io
from pathlib import Path
import runpy
import unittest
from unittest.mock import patch

helper = runpy.run_path(str(Path(__file__).resolve().parents[1] / "packaging/vatra-tlp-helper"))
api = helper["apply"].__globals__
gov = helper["GOV_KEYS"]
boost = helper["BOOST_KEYS"]
epp = helper["KEYS"]
preferences = ["balance_power", "performance"]


class ProfileKnobTest(unittest.TestCase):
    def test_preview_and_apply_governor_and_boost_together(self):
        initial = {gov["BAT"]: '"powersave"', boost["BAT"]: '"1"', epp["BAT"]: '"balance_power"'}
        config = initial.copy()
        live = {"governor": "powersave", "boost": "1"}
        writes = []

        def store(data):
            writes.append(data)
            for line in data.decode().splitlines():
                if not line.startswith("#"):
                    key, value = line.split("=", 1)
                    config[key] = f'"{value}"'

        def tlp(*command, **kwargs):
            self.assertEqual(command, ("/usr/sbin/tlp", "start"))
            live["governor"] = config[gov["BAT"]].strip('"')
            live["boost"] = config[boost["BAT"]].strip('"')

        args = ("BAT", "keep", None, None, "custom", {})
        knobs = {gov["BAT"]: "schedutil", boost["BAT"]: "0"}
        with patch.dict(api, effective_config=lambda: config.copy(), verify_manager=lambda _: None,
                        cpu_state=lambda: {"policy0": (live["governor"], 412000, 2500000, "balance_power", preferences)},
                        validate_profile_knobs=lambda _: None, read_override=lambda: (None, {}, {}),
                        profile_boost_snapshot=lambda _: [("/test/boost", live["boost"], False)],
                        store_override=store, run=tlp), contextlib.redirect_stdout(io.StringIO()) as output:
            helper["preview"](*args, knobs)
            token, _, row = output.getvalue().splitlines()
            self.assertEqual(row.split("\t")[5:], ["powersave", "schedutil", "On", "Off"])
            self.assertFalse(writes)
            helper["apply"](*args, token, knobs)
        self.assertEqual(live, {"governor": "schedutil", "boost": "0"})
        self.assertEqual(config[epp["BAT"]], initial[epp["BAT"]])
        self.assertIn(b"CPU_BOOST_ON_BAT=0", writes[0])

    def test_standard_profile_shows_controls_for_both_sources_without_adding_overrides(self):
        configured = {gov["AC"]: '"schedutil"', boost["AC"]: '"1"'}
        with patch.dict(api, effective_config=lambda: configured, verify_manager=lambda _: None,
                        read_override=lambda: (None, {}, {}),
                        cpu_state=lambda: {"policy0": ("powersave", 412000, 2500000, "balance_power", preferences)},
                        read_boost_snapshot=lambda: [("/test/boost", "0", False)],
                        calculate_maxima=lambda *_: ({key: "2500000" for key in helper["MAX_KEYS"].values()}, False)), \
             contextlib.redirect_stdout(io.StringIO()) as output:
            helper["preview"]("BAT", "balance_power", "balance_power", "balanced", None, {})
        rows = [row.split("\t") for row in output.getvalue().splitlines()[2:]]
        self.assertEqual([row[0] for row in rows], ["AC", "BAT"])
        self.assertEqual(rows[0][5:], ["schedutil", "", "On", ""])
        self.assertEqual(rows[1][5:], ["powersave", "", "Off", ""])

    def test_performance_governor_requires_matching_epp_and_keep_is_unchanged(self):
        initial = {gov["BAT"]: '"powersave"', epp["BAT"]: '"balance_power"'}
        with patch.dict(api, effective_config=lambda: initial,
                        verify_manager=lambda _: None, validate_profile_knobs=lambda _: None,
                        cpu_state=lambda: {"policy0": ("powersave", 412000, 2500000, "balance_power", preferences)}):
            with self.assertRaisesRegex(ValueError, "Performance EPP"):
                helper["prepare"]("BAT", "keep", None, {gov["BAT"]: "performance"})
            self.assertEqual(helper["prepare"]("BAT", "balance_power", None)[2], {epp["BAT"]: "balance_power"})
            result = helper["prepare"]("BAT", "performance", None, {gov["BAT"]: "performance"})[2]
            self.assertEqual(result, {epp["BAT"]: "performance", gov["BAT"]: "performance"})


if __name__ == "__main__":
    unittest.main()
