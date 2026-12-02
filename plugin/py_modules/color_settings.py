"""Shared settings format for the Decky backend and Gamescope daemon."""

import json
import math
import os
import secrets
from pathlib import Path


DEFAULT_STATE = {
    "version": 1,
    "profile": "actual",
    "settings": {
        "saturation": 2.0,
        "brightness": 0.0,
        "contrast": 1.0,
        "gamma": 1.0,
        "red": 1.0,
        "green": 1.0,
        "blue": 1.0,
    },
}

RANGES = {
    "saturation": (0.0, 2.5),
    "brightness": (-0.25, 0.25),
    "contrast": (0.5, 1.5),
    "gamma": (0.5, 2.0),
    "red": (0.5, 1.5),
    "green": (0.5, 1.5),
    "blue": (0.5, 1.5),
}


def validate_state(value):
    """Return a normalized copy, rejecting incomplete or invalid input."""
    if not isinstance(value, dict) or type(value.get("version")) is not int or value["version"] != 1:
        raise ValueError("Invalid settings version")
    profile = value.get("profile")
    settings = value.get("settings")
    if not isinstance(profile, str) or not isinstance(settings, dict):
        raise ValueError("Invalid profile or settings")

    normalized = {}
    for name, (minimum, maximum) in RANGES.items():
        number = settings.get(name)
        if isinstance(number, bool) or not isinstance(number, (int, float)):
            raise ValueError(f"Invalid {name}")
        try:
            number = float(number)
        except OverflowError as error:
            raise ValueError(f"Invalid {name}") from error
        if not math.isfinite(number):
            raise ValueError(f"Invalid {name}")
        normalized[name] = min(max(number, minimum), maximum)
    return {
        "version": 1,
        "profile": profile if profile in ("actual", "neutral", "custom") else "custom",
        "settings": normalized,
    }


def load_state(path):
    with open(path, encoding="utf-8") as file:
        return validate_state(json.load(file))


def write_json(path, value):
    """Replace a JSON file atomically, including data needed after a restart."""
    path = Path(path)
    home = Path(os.environ.get("DECKY_USER_HOME") or "/home/deck")
    privileged = os.geteuid() == 0
    if privileged and (
        not path.is_absolute()
        or not home.is_absolute()
        or ".." in path.parts
        or ".." in home.parts
        or not path.is_relative_to(home)
        or path == home
    ):
        raise ValueError("Settings path leaves the deck home directory")
    if not privileged:
        path = path.absolute()
    if ".." in path.parts:
        raise ValueError("Settings path contains parent traversal")

    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    directory = os.open("/", flags)
    owner = None
    home_depth = len(home.parts) - 1
    if privileged and home_depth == 0:
        stat = os.fstat(directory)
        owner = (stat.st_uid, stat.st_gid)
    try:
        for depth, component in enumerate(path.parent.parts[1:], 1):
            created = False
            try:
                child = os.open(component, flags, dir_fd=directory)
            except FileNotFoundError:
                if privileged and owner is None:
                    raise
                try:
                    os.mkdir(component, mode=0o755, dir_fd=directory)
                    created = True
                except FileExistsError:
                    pass
                child = os.open(component, flags, dir_fd=directory)
            os.close(directory)
            directory = child
            if privileged and depth == home_depth:
                stat = os.fstat(directory)
                owner = (stat.st_uid, stat.st_gid)
            elif privileged and created:
                os.fchown(directory, *owner)

        if privileged:
            os.fchown(directory, *owner)
        temporary = f".legion-color-control-{secrets.token_hex(16)}.tmp"
        try:
            descriptor = os.open(
                temporary, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,
                mode=0o644, dir_fd=directory,
            )
            with os.fdopen(descriptor, "w", encoding="utf-8") as file:
                os.fchmod(file.fileno(), 0o644)
                if privileged:
                    os.fchown(file.fileno(), *owner)
                json.dump(value, file, separators=(",", ":"), allow_nan=False)
                file.write("\n")
                file.flush()
                os.fsync(file.fileno())
            os.replace(temporary, path.name, src_dir_fd=directory, dst_dir_fd=directory)
            temporary = None
            os.fsync(directory)
        finally:
            if temporary is not None:
                try:
                    os.unlink(temporary, dir_fd=directory)
                except FileNotFoundError:
                    pass
    finally:
        os.close(directory)


def save_state(path, value):
    state = validate_state(value)
    write_json(path, state)
    return state
