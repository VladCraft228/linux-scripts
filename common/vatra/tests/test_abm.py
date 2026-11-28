import contextlib
import io
from pathlib import Path
import runpy
import tempfile
import unittest
from unittest.mock import patch

helper = runpy.run_path(str(Path(__file__).resolve().parents[1] / "packaging/vatra-tlp-helper"))
api = helper["edit_abm"].__globals__
before = {"AMDGPU_ABM_LEVEL_ON_AC": '"0"', "AMDGPU_ABM_LEVEL_ON_BAT": '"1"'}


class AbmTest(unittest.TestCase):
    def test_requires_internal_panel_on_amdgpu(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            card = root / "card0"
            (card / "device").mkdir(parents=True)
            (card / "device/driver").symlink_to(root / "amdgpu")
            for connector in ("card0-HDMI-A-1", "card0-eDP-1"):
                path = card / connector / "amdgpu/panel_power_savings"
                path.parent.mkdir(parents=True)
                path.write_text("2\n")
            expected = card / "card0-eDP-1/amdgpu/panel_power_savings"
            with patch.dict(api, DRM=root):
                self.assertEqual(helper["abm_panel"](), (expected, "2"))
                expected.unlink()
                with self.assertRaisesRegex(ValueError, "internal display"):
                    helper["abm_panel"]()

    def test_updates_live_only_for_current_source(self):
        for target in ("AC", "BAT"):
            with self.subTest(target=target), tempfile.TemporaryDirectory() as folder:
                panel = Path(folder) / "panel_power_savings"
                panel.write_text("1")
                writes = []
                updated = {**before, f"AMDGPU_ABM_LEVEL_ON_{target}": '"3"'}
                with patch.dict(api, effective_config=lambda: updated if writes else before,
                                abm_source=lambda _: "BAT", battery_status=lambda: ("BAT", 65),
                                abm_panel=lambda: (panel, panel.read_text()),
                                read_abm_override=lambda: (None, {}),
                                store_override=lambda data, path: writes.append(data)), \
                     contextlib.redirect_stdout(io.StringIO()) as output:
                    helper["edit_abm"](target, "3", None)
                    self.assertFalse(writes)
                    token = output.getvalue().splitlines()[0]
                    helper["edit_abm"](target, "3", token)
                self.assertIn(f"AMDGPU_ABM_LEVEL_ON_{target}=3".encode(), writes[0])
                self.assertEqual(panel.read_text(), "3" if target == "BAT" else "1")

    def test_review_distinguishes_saved_level_from_live_level(self):
        configured = {**before, "AMDGPU_ABM_LEVEL_ON_AC": '"4"'}
        for source, live, expected in (
            ("AC", "4", ["AC", "4", "4", "4", "4"]),
            ("AC", "2", ["AC", "4", "4", "2", "4"]),
            ("BAT", "1", ["AC", "4", "4", "", ""]),
        ):
            with self.subTest(source=source, live=live), \
                 patch.dict(api, effective_config=lambda: configured, abm_source=lambda _: source,
                            abm_panel=lambda: (Path("/test/panel_power_savings"), live),
                            read_abm_override=lambda: (None, {})), \
                 contextlib.redirect_stdout(io.StringIO()) as output:
                helper["edit_abm"]("AC", "4", None)
                self.assertEqual(output.getvalue().splitlines()[2].split("\t"), expected)

    def test_rolls_back_saved_settings_when_driver_rejects_level(self):
        class RejectingPanel:
            def write_text(self, _):
                pass

        panel = RejectingPanel()
        updates = []
        updated = {**before, "AMDGPU_ABM_LEVEL_ON_BAT": '"3"'}
        with patch.dict(api, effective_config=lambda: updated if updates else before,
                        abm_source=lambda _: "BAT", battery_status=lambda: ("BAT", 65),
                        abm_panel=lambda: (panel, "1"), read_abm_override=lambda: (None, {}),
                        store_override=lambda data, path: updates.append(data)), \
             contextlib.redirect_stdout(io.StringIO()) as output:
            helper["edit_abm"]("BAT", "3", None)
            token = output.getvalue().splitlines()[0]
            with self.assertRaisesRegex(ValueError, "could not be verified"):
                helper["edit_abm"]("BAT", "3", token)
        self.assertEqual(updates[-1], None)


if __name__ == "__main__":
    unittest.main()
