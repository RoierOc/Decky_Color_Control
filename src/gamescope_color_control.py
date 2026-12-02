#!/usr/bin/env python3
"""Maintain this user's SDR Gamescope look while Steam is present."""

import os
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from color_lut import generate_cube
from color_settings import DEFAULT_STATE, load_state, save_state, write_json


HOME = Path(os.environ.get("DECKY_USER_HOME") or "/home/deck")
SETTINGS_PATH = HOME / ".config/legion-color-control/settings.json"
STATUS_PATH = HOME / ".config/legion-color-control/status.json"
LUT_PATH = HOME / ".local/share/gamescope/saturation-200.cube"
LOOK = "GAMESCOPE_COLOR_LOOK_G22"
WINDOW = re.compile(r'^\s*(0x[0-9a-f]+)\s+.*\("steamwebhelper" "steam"\)', re.MULTILINE)

_generated_settings = None
_applied_settings = None
_last_status = None


def _x(command):
    environment = os.environ.copy()
    environment["DISPLAY"] = ":0"
    environment.pop("LD_PRELOAD", None)
    return subprocess.run(command, env=environment, capture_output=True, text=True, check=False)


def _property(name):
    result = _x(["xprop", "-root", name])
    output = result.stdout + result.stderr
    if "not found" in output.lower() or "no such atom" in output.lower():
        return None
    if result.returncode:
        raise RuntimeError(f"Cannot read Gamescope {name}: {output.strip()}")
    return result.stdout.strip()


def _look_path():
    value = _property(LOOK)
    if value is None:
        return None
    if "=" not in value:
        raise RuntimeError(f"Unexpected Gamescope look: {value}")
    return value.partition("=")[2].strip().strip('"')


def _set_status(active, error=None):
    global _last_status
    status = {"active": active, "error": error}
    if status != _last_status or not STATUS_PATH.exists():
        write_json(STATUS_PATH, status)
        _last_status = status


def _settings(previous):
    try:
        return load_state(SETTINGS_PATH), None
    except FileNotFoundError:
        return save_state(SETTINGS_PATH, previous or DEFAULT_STATE), None
    except (OSError, ValueError) as error:
        fallback = "last valid settings" if previous is not None else "default settings"
        return previous or DEFAULT_STATE, f"Invalid settings file; using {fallback}: {error}"


def _write_lut(settings):
    global _generated_settings
    if settings == _generated_settings and LUT_PATH.exists():
        return
    LUT_PATH.parent.mkdir(parents=True, exist_ok=True)
    temporary = None
    try:
        with tempfile.NamedTemporaryFile("w", encoding="utf-8", dir=LUT_PATH.parent, delete=False) as file:
            temporary = file.name
            file.write(generate_cube(settings))
            file.flush()
            os.fsync(file.fileno())
        os.replace(temporary, LUT_PATH)
        _generated_settings = settings.copy()
    finally:
        if temporary and os.path.exists(temporary):
            os.unlink(temporary)


def _apply(settings, settings_error=None):
    global _applied_settings
    current = _look_path()
    if current and current != str(LUT_PATH):
        _applied_settings = None
        _set_status(False, f"Another Gamescope color look is active: {current}")
        return False
    _write_lut(settings)
    if current != str(LUT_PATH) or settings != _applied_settings:
        result = _x(["xprop", "-root", "-f", LOOK, "8s", "-set", LOOK, str(LUT_PATH)])
        if result.returncode:
            raise RuntimeError(f"Cannot apply Gamescope look: {(result.stderr or result.stdout).strip()}")
        _applied_settings = settings.copy()
    _set_status(True, settings_error)
    return True


def _restore(error=None):
    global _applied_settings
    if _look_path() == str(LUT_PATH):
        result = _x(["xprop", "-root", "-remove", LOOK])
        if result.returncode:
            raise RuntimeError(f"Cannot restore Gamescope look: {(result.stderr or result.stdout).strip()}")
    _applied_settings = None
    _set_status(False, error)


def _steam_window():
    pid = _property("GAMESCOPE_PID")
    if pid is None or not pid.startswith("GAMESCOPE_PID(CARDINAL)"):
        return None
    result = _x(["xwininfo", "-root", "-tree"])
    if result.returncode:
        raise RuntimeError(f"Cannot inspect Steam windows: {(result.stderr or result.stdout).strip()}")
    match = WINDOW.search(result.stdout)
    return (pid, match.group(1)) if match else None


def _watch():
    previous = None
    window = object()
    ready_at = None
    while True:
        try:
            previous, settings_error = _settings(previous)
            current = _steam_window()
            if current != window:
                _restore(settings_error)
                window = current
                ready_at = time.monotonic() + 5 if current else None
            if current is None:
                _set_status(False, settings_error)
            elif time.monotonic() >= ready_at:
                _apply(previous["settings"], settings_error)
            else:
                _set_status(False, settings_error)
        except (OSError, RuntimeError, ValueError) as error:
            _set_status(False, str(error))
        time.sleep(2)


def main():
    if len(sys.argv) != 2 or sys.argv[1] not in ("apply", "restore", "watch"):
        print("Usage: gamescope-saturation {apply|restore|watch}", file=sys.stderr)
        return 2
    try:
        if sys.argv[1] == "watch":
            _watch()
        elif sys.argv[1] == "restore":
            _restore()
        else:
            state, error = _settings(None)
            return 0 if _apply(state["settings"], error) else 1
    except (OSError, RuntimeError, ValueError) as error:
        _set_status(False, str(error))
        print(error, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
