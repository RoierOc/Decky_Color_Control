"""Decky backend for the Legion Go S color panel."""

import json
from pathlib import Path

import decky

from color_settings import DEFAULT_STATE, load_state, save_state


CONFIG_DIR = Path(decky.DECKY_USER_HOME) / ".config/legion-color-control"
SETTINGS_PATH = CONFIG_DIR / "settings.json"
STATUS_PATH = CONFIG_DIR / "status.json"


def daemon_status():
    try:
        with open(STATUS_PATH, encoding="utf-8") as file:
            status = json.load(file)
        if not isinstance(status, dict) or type(status.get("active")) is not bool:
            raise ValueError("Estado del servicio inválido")
        error = status.get("error")
        if error is not None and not isinstance(error, str):
            raise ValueError("Estado del servicio inválido")
        return {"active": status["active"], "error": error}
    except FileNotFoundError:
        return {"active": False, "error": "Servicio de color no disponible"}
    except (OSError, ValueError, TypeError) as error:
        return {"active": False, "error": f"No se pudo leer el estado del servicio: {error}"}


def response(state, ok=True, error=None):
    daemon = daemon_status()
    if error:
        daemon = {"active": daemon["active"], "error": error}
    return {"ok": ok, "profile": state["profile"], "settings": state["settings"], "daemon": daemon}


class Plugin:
    async def get_state(self):
        try:
            return response(load_state(SETTINGS_PATH))
        except FileNotFoundError:
            return response(DEFAULT_STATE)
        except (OSError, ValueError, TypeError, json.JSONDecodeError) as error:
            return response(DEFAULT_STATE, False, f"Ajustes inválidos: {error}")

    async def set_state(self, settings: dict):
        try:
            state = save_state(SETTINGS_PATH, {"version": 1, **settings})
            return response(state)
        except (OSError, ValueError, TypeError) as error:
            return response(DEFAULT_STATE, False, f"No se pudieron guardar los ajustes: {error}")
