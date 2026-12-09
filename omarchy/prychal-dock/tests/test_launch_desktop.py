import importlib.util
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch


MODULE_PATH = Path(__file__).parents[1] / "launch-desktop.py"
SPEC = importlib.util.spec_from_file_location("launch_desktop", MODULE_PATH)
launch_desktop = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(launch_desktop)


class DesktopEntryTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.data_home = Path(self.temporary.name)

    def write_entry(self, relative_path, body):
        path = self.data_home / "applications" / relative_path
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(body, encoding="utf-8")
        return path

    def test_native_launch_requires_a_regular_application_exec(self):
        entry = self.write_entry(
            "native.desktop",
            "[Desktop Entry]\nType=Application\nName=Native\nExec=native-app\n",
        )

        self.assertTrue(launch_desktop.use_native_launch(entry))

    def test_dbus_or_hidden_entries_use_the_fallback_launcher(self):
        dbus_entry = self.write_entry(
            "dbus.desktop",
            "[Desktop Entry]\nType=Application\nName=DBus\n"
            "Exec=dbus-app\nDBusActivatable=true\n",
        )
        hidden_entry = self.write_entry(
            "hidden.desktop",
            "[Desktop Entry]\nType=Application\nName=Hidden\n"
            "Exec=hidden-app\nHidden=true\n",
        )

        self.assertFalse(launch_desktop.use_native_launch(dbus_entry))
        self.assertFalse(launch_desktop.use_native_launch(hidden_entry))

    def test_desktop_file_finds_nested_application_id(self):
        expected = self.write_entry("vendor/editor.desktop", "[Desktop Entry]\n")
        with patch.dict(os.environ, {"XDG_DATA_HOME": str(self.data_home), "XDG_DATA_DIRS": ""}):
            found = launch_desktop.desktop_file("vendor-editor.desktop")

        self.assertEqual(found, expected)


if __name__ == "__main__":
    unittest.main()
