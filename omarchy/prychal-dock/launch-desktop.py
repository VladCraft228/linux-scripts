"""Choose the launch backend for an installed freedesktop desktop entry."""

from configparser import ConfigParser, Error
import os
from pathlib import Path
import sys


def desktop_file(desktop_id):
    data_home = os.environ.get("XDG_DATA_HOME") or str(Path.home() / ".local/share")
    data_dirs = os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share"
    for directory in (data_home, *data_dirs.split(":")):
        if not os.path.isabs(directory):
            continue
        applications = Path(directory) / "applications"
        direct = applications / desktop_id
        if direct.is_file():
            return direct
        if "-" not in desktop_id:
            continue

        # A nested entry's desktop ID uses '-' in place of each directory '/'.
        for parent, subdirs, files in os.walk(applications):
            relative = Path(parent).relative_to(applications)
            prefix = "-".join(relative.parts)
            prefix = prefix + "-" if prefix else ""
            name = desktop_id[len(prefix):]
            if prefix and name in files:
                return Path(parent) / name
            subdirs[:] = [part for part in subdirs if desktop_id.startswith(prefix + part + "-")]
    return None


def use_native_launch(path):
    if path is None:
        return False
    parser = ConfigParser(interpolation=None, delimiters=("=",), comment_prefixes=("#",))
    parser.optionxform = str
    try:
        with path.open(encoding="utf-8") as source:
            parser.read_file(source)
        entry = parser["Desktop Entry"]
        return (
            entry.get("Type") == "Application"
            and bool(entry.get("Exec", "").strip())
            and not entry.getboolean("DBusActivatable", fallback=False)
            and not entry.getboolean("Hidden", fallback=False)
        )
    except (Error, OSError, KeyError, UnicodeError, ValueError):
        return False


def main():
    if len(sys.argv) != 2:
        return 2
    desktop_id = sys.argv[1]
    if not desktop_id.endswith(".desktop") or "/" in desktop_id or "\\" in desktop_id:
        print("Invalid desktop entry ID", file=sys.stderr)
        return 2

    # Never retry with a second backend after dispatch. An app may already have
    # started even when its launcher later reports an error.
    if use_native_launch(desktop_file(desktop_id)):
        command = ["uwsm-app", "--", desktop_id]
    else:
        command = ["uwsm-app", "--", "gtk-launch", "--", desktop_id]
    try:
        os.execvp(command[0], command)
    except OSError as error:
        print(f"Could not run {command[0]}: {error.strerror}", file=sys.stderr)
        return 127


if __name__ == "__main__":
    raise SystemExit(main())
