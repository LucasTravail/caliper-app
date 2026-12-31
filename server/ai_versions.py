"""The versions of the CAD AI ("Vernier 0.2"...): the one in service is cad_ai.py of this folder, the older ones are frozen in
ai_versions/<id>/ (see ai_versions/README.md). Each answer says which version made it; the app can ask for another one."""
import importlib.util
import json
import threading
from functools import lru_cache
from pathlib import Path

import cad_ai

HERE = Path(__file__).parent
ROOT = HERE / "ai_versions"
_lock = threading.Lock()


@lru_cache(maxsize=1)
def registry() -> dict:
    return json.loads((ROOT / "versions.json").read_text(encoding="utf-8"))


def name() -> str:
    return registry()["name"]


def current() -> str:
    return registry()["current"]


def label(vid: str) -> str:
    return f"{name()} {vid}"


def listing() -> dict:
    r = registry()
    return {"name": r["name"], "current": r["current"],
            "versions": [{"id": v["id"], "name": label(v["id"]), "date": v.get("date", ""), "note": v.get("note", ""),
                          "current": v["id"] == r["current"]} for v in r["versions"]]}


_engines: dict = {}


def engine(vid: str | None):
    """The cad_ai module of a version (None or "": the one in service). ValueError for a version that does not exist."""
    vid = vid or current()
    v = next((x for x in registry()["versions"] if x["id"] == vid), None)
    if v is None:
        raise ValueError(f"Version de l'IA inconnue : {vid}")
    if not v.get("dir"):
        return vid, cad_ai
    with _lock:
        if vid not in _engines:
            d = ROOT / v["dir"]
            spec = importlib.util.spec_from_file_location(f"cad_ai_v{vid.replace('.', '_')}", d / "cad_ai.py")
            mod = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(mod)
            settings = d / "settings.json"
            if settings.exists():
                mod.MODEL = json.loads(settings.read_text(encoding="utf-8")).get("model", mod.MODEL)
            _engines[vid] = mod
        return vid, _engines[vid]
