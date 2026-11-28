import contextlib
import io
from pathlib import Path
import runpy
import tempfile
import unittest
from unittest.mock import patch

helper = runpy.run_path(str(Path(__file__).resolve().parents[1] / "packaging/vatra-tlp-helper"))
api = helper["edit_tuning"].__globals__


def preview(kind, value):
    with contextlib.redirect_stdout(io.StringIO()) as output:
        helper["edit_tuning"](kind, value, None)
    return output.getvalue().splitlines()[0]


class TuningTest(unittest.TestCase):
    def test_charge_increase_sets_stop_first_and_verifies_both_values(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            start, end = paths = tuple(root / name for name in helper["CHARGE_NAMES"])
            start.write_text("40")
            end.write_text("60")
            original_write = Path.write_text
            order = []

            def write(path, value):
                order.append(path)
                return original_write(path, value)

            with patch.dict(api, tuning_source=lambda: "AC", battery_status=lambda: ("AC", 40),
                            charge_owner_clear=lambda: None,
                            charge_tuning_state=lambda: (paths, {start: "40", end: "60"}, {})), \
                 patch.object(Path, "write_text", write), contextlib.redirect_stdout(io.StringIO()):
                token = preview("charge", "70:90")
                self.assertFalse(order)
                helper["edit_tuning"]("charge", "70:90", token)
            self.assertEqual(order, [end, start])
            self.assertEqual([path.read_text() for path in paths], ["70", "90"])

    def test_charge_rejects_crossing_read_only_threshold(self):
        with tempfile.TemporaryDirectory() as folder:
            paths = tuple(Path(folder) / name for name in helper["CHARGE_NAMES"])
            start, end = paths
            with patch.dict(api, tuning_source=lambda: "BAT", charge_owner_clear=lambda: None,
                            charge_tuning_state=lambda: (paths, {end: "80"}, {start: "70"})):
                with self.assertRaisesRegex(ValueError, "lower than stop"):
                    preview("charge", "-:60")

    def test_governor_rolls_back_if_driver_changes_epp(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder)
            governor = path / "scaling_governor"
            epp = path / "energy_performance_preference"
            governor.write_text("schedutil")
            epp.write_text("balance_power")
            write = Path.write_text

            def write_with_side_effect(target, value):
                if target == governor and value == "powersave":
                    write(epp, "performance")
                return write(target, value)

            with patch.dict(api, tuning_source=lambda: "AC", battery_status=lambda: ("AC", 65),
                            cpu_tuning_state=lambda _: ({governor: "schedutil"}, ["powersave"], False,
                                                       {epp: "balance_power"})), \
                 patch.object(Path, "write_text", write_with_side_effect):
                token = preview("governor", "powersave")
                with self.assertRaisesRegex(ValueError, "driver changed EPP"):
                    helper["edit_tuning"]("governor", "powersave", token)
            self.assertEqual(governor.read_text(), "schedutil")
            self.assertEqual(epp.read_text(), "balance_power")

    def test_intel_boost_inversion_respects_saved_maximum(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder)
            boost = path / "no_turbo"
            maximum = path / "scaling_max_freq"
            minimum = path / "scaling_min_freq"
            boost.write_text("1")
            maximum.write_text("2000000")
            minimum.write_text("400000")
            write = Path.write_text

            def write_with_side_effect(target, value):
                if target == boost and value == "0":
                    write(maximum, "4300000")
                return write(target, value)

            with patch.dict(api, tuning_source=lambda: "AC", battery_status=lambda: ("AC", 70),
                            effective_config=lambda: {"CPU_SCALING_MAX_FREQ_ON_AC": '"3100000"'},
                            cpu_tuning_state=lambda _: ({boost: "1"}, ["0", "1"], True,
                                                       {maximum: "2000000", minimum: "400000"})), \
                 patch.object(Path, "write_text", write_with_side_effect), contextlib.redirect_stdout(io.StringIO()):
                token = preview("boost", "1")
                helper["edit_tuning"]("boost", "1", token)
            self.assertEqual(boost.read_text(), "0")
            self.assertEqual(maximum.read_text(), "3100000")


if __name__ == "__main__":
    unittest.main()
