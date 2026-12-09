import importlib.util
from pathlib import Path
import unittest


MODULE_PATH = Path(__file__).parents[1] / "badge-monitor.py"
SPEC = importlib.util.spec_from_file_location("badge_monitor", MODULE_PATH)
badge_monitor = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(badge_monitor)


class BadgeMonitorTests(unittest.TestCase):
    def test_application_uri_removes_scheme_and_one_desktop_suffix(self):
        self.assertEqual(
            badge_monitor.normalize_app_id("application://org.telegram.desktop.desktop"),
            "org.telegram.desktop",
        )
        self.assertEqual(
            badge_monitor.normalize_app_id("telegram-desktop.desktop"),
            "telegram-desktop",
        )

    def test_normalization_is_case_insensitive_and_rejects_non_strings(self):
        self.assertEqual(badge_monitor.normalize_app_id("TelegramDesktop"), "telegramdesktop")
        self.assertEqual(badge_monitor.normalize_app_id(None), "")


if __name__ == "__main__":
    unittest.main()
