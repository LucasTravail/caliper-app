"""Slicing with the Bambu Studio command line, with the official Bambu Lab profiles.

BAMBU_CLI: path of the bambu-studio program (default: the Windows install, or /opt/bambu/bin/bambu-studio).
BAMBU_PROFILES: the BBL profile folder (default: resources/profiles/BBL next to the program).
"""
import json
import os
import re
import shutil
import subprocess
import tempfile
import threading
import zipfile
from functools import lru_cache
from pathlib import Path

# the app's printer ids -> Bambu machine models
MODELS = {
    "x1c": "Bambu Lab X1 Carbon", "x1e": "Bambu Lab X1E", "p1s": "Bambu Lab P1S", "p1p": "Bambu Lab P1P",
    "a1": "Bambu Lab A1", "a1m": "Bambu Lab A1 mini", "h2s": "Bambu Lab H2S", "h2d": "Bambu Lab H2D",
    "p2s": "Bambu Lab P2S",
}
PLATES = {"Textured PEI Plate": "textured_plate_temp", "High Temp Plate": "hot_plate_temp",
          "Engineering Plate": "eng_plate_temp", "Cool Plate": "cool_plate_temp", "Supertack Plate": "supertack_plate_temp"}
USER = {"machine": "linea machine", "process": "linea process", "filament": "linea filament"}
_lock = threading.BoundedSemaphore(int(os.environ.get("BAMBU_CONCURRENCY", "1")))


def cli() -> Path:
    if os.environ.get("BAMBU_CLI"):
        return Path(os.environ["BAMBU_CLI"])
    win = Path(r"C:\Program Files\Bambu Studio\bambu-studio.exe")
    return win if win.exists() else Path("/opt/bambu/bin/bambu-studio")


def profiles() -> Path:
    if os.environ.get("BAMBU_PROFILES"):
        return Path(os.environ["BAMBU_PROFILES"])
    for up in (cli().parent, cli().parent.parent):
        p = up / "resources" / "profiles" / "BBL"
        if p.exists():
            return p
    return cli().parent / "resources" / "profiles" / "BBL"


def available() -> bool:
    return cli().exists() and profiles().exists()


@lru_cache(maxsize=1)
def _index() -> dict:
    """name -> raw preset, for each kind, plus the machine models."""
    root = profiles()
    out = {"machine": {}, "process": {}, "filament": {}, "model": {}}
    for kind in ("machine", "process", "filament"):
        for f in (root / kind).glob("*.json"):
            try:
                j = json.loads(f.read_text(encoding="utf-8"))
            except ValueError:
                continue
            if not isinstance(j, dict) or "name" not in j:
                continue
            if j.get("type") == "machine_model":
                out["model"][j["name"]] = j
            else:
                out[kind][j["name"]] = j
    return out


def flat(kind: str, name: str) -> dict:
    """The preset with all its parents merged in (the command line wants a full preset)."""
    j = _index()[kind][name]
    base = flat(kind, j["inherits"]) if j.get("inherits") else {}
    # the G-codes of the recent machines (start, end, filament change...) are in "template" presets named in "include":
    # without them the printer gets a generic start that never loads the AMS slot chosen and always levels the bed
    for inc in j.get("include") or []:
        t = _index()[kind].get(inc) or {}
        base.update({k: v for k, v in t.items() if k not in ("name", "type", "instantiation", "inherits", "from", "setting_id")})
    base.update({k: v for k, v in j.items() if k not in ("inherits", "include")})
    return base


@lru_cache(maxsize=64)
def _flat_cached(kind: str, name: str) -> str:
    return json.dumps(flat(kind, name))


def _f(kind, name) -> dict:
    return json.loads(_flat_cached(kind, name))


def machine_name(model: str, nozzle: float) -> str:
    if model not in MODELS:
        raise ValueError(f"Imprimante inconnue : {model}")
    name = f"{MODELS[model]} {nozzle:g} nozzle"
    if name not in _index()["machine"]:
        raise ValueError(f"Pas de profil Bambu pour {MODELS[model]} avec une buse de {nozzle:g} mm.")
    return name


def _instances(kind: str, machine: str):
    for name, j in _index()[kind].items():
        if j.get("instantiation") != "true":
            continue
        f = _f(kind, name)
        if machine in f.get("compatible_printers", []):
            yield name, f


def _first(v, default=None):
    return v[0] if isinstance(v, list) and v else (v if v not in (None, []) else default)


def _vendor_rank(v: str) -> int:
    return {"Bambu Lab": 0, "Generic": 1}.get(v, 2)


@lru_cache(maxsize=32)
def filaments(model: str, nozzle: float = 0.4) -> list[dict]:
    """The filaments Bambu Studio offers for this printer: Bambu Lab first, then Generic, then the other brands."""
    m = machine_name(model, nozzle)
    out = []
    for name, f in _instances("filament", m):
        out.append({
            "name": name,
            "label": re.sub(r"\s*@.*$", "", name),
            "id": _first(f.get("filament_id"), ""),
            "vendor": _first(f.get("filament_vendor"), "Generic"),
            "type": _first(f.get("filament_type"), ""),
            "temp": int(float(_first(f.get("nozzle_temperature"), 0) or 0)),
        })
    out.sort(key=lambda x: (_vendor_rank(x["vendor"]), x["vendor"], x["label"]))
    return out


def pick_filament(model: str, nozzle: float, info_idx: str = "", kind: str = "") -> dict:
    """The profile of an AMS spool: the one with the same filament id, else the Generic one of the same type."""
    fs = filaments(model, nozzle)
    if info_idx:
        for f in fs:
            if f["id"] == info_idx:
                return f
    kind = (kind or "PLA").upper()
    for want in (lambda f: f["vendor"] == "Generic" and f["label"].upper() == f"GENERIC {kind}",
                 lambda f: f["vendor"] == "Generic" and f["type"].upper() == kind,
                 lambda f: f["type"].upper() == kind,
                 lambda f: f["label"] == "Generic PLA"):
        for f in fs:
            if want(f):
                return f
    return fs[0]


@lru_cache(maxsize=32)
def processes(model: str, nozzle: float = 0.4) -> list[dict]:
    m = machine_name(model, nozzle)
    default = _f("machine", m).get("default_print_profile", "")
    out = [{"name": n, "layer": float(_first(p.get("layer_height"), 0.2)), "default": n == default}
           for n, p in _instances("process", m)]
    out.sort(key=lambda p: p["layer"])
    return out


def pick_process(model: str, nozzle: float, layer: float | None) -> str:
    ps = processes(model, nozzle)
    if not ps:
        raise ValueError("Aucun profil d'impression pour cette imprimante.")
    std = [p for p in ps if p["default"]] or ps
    if layer is None:
        return std[0]["name"]
    # the closest layer height; among equals the Standard / Optimal / Fine one rather than Strength or Support
    best = min(abs(p["layer"] - layer) for p in ps)
    near = [p for p in ps if abs(p["layer"] - layer) - best < 1e-6]
    pref = ("Standard", "Optimal", "Fine", "Draft", "Extra Draft", "High Quality", "Extra Fine")
    near.sort(key=lambda p: next((i for i, w in enumerate(pref) if f" {w} @" in p["name"]), 99))
    return near[0]["name"]


def pick_plate(model: str, filament: dict, wanted: str | None = None) -> str:
    """The build plate: the one asked for, else the printer's usual one, else the first the filament can print on."""
    def ok(p):
        return float(_first(filament.get(PLATES[p]), 0) or 0) > 0
    usual = _index()["model"].get(MODELS[model], {}).get("default_bed_type", "Textured PEI Plate")
    for p in (wanted, usual, *PLATES):
        if p in PLATES and ok(p):
            return p
    return usual if usual in PLATES else "Textured PEI Plate"


def _user(kind: str, system: str, machine: str, version: str, extra: dict | None = None) -> dict:
    j = _f(kind, system)
    j.update(extra or {})
    j["name"] = USER[kind]
    j["inherits"] = system
    j["from"] = "User"
    j["version"] = version
    for k in ("setting_id", "instantiation"):
        j.pop(k, None)
    if kind != "machine":
        j["compatible_printers"] = [USER["machine"], machine]
        j["compatible_printers_condition"] = ""
    return j


@lru_cache(maxsize=1)
def app_version() -> str:
    """The preset version must not be newer than the program: take it from the program itself."""
    if os.environ.get("BAMBU_VERSION"):
        return os.environ["BAMBU_VERSION"]
    for txt in (str(cli()), _help_text()):
        m = re.search(r"\b0?(\d)\.0?(\d+)\.0?(\d+)\.(\d+)\b", txt)
        if m:
            return ".".join(str(int(g)) for g in m.groups())
    return "2.0.0.0"


def _help_text() -> str:
    try:
        with tempfile.TemporaryDirectory() as d:  # it writes a result.json where it runs
            r = subprocess.run([str(cli()), "--help"], cwd=d, capture_output=True, text=True, timeout=60)
        return (r.stdout or "") + (r.stderr or "")
    except (OSError, subprocess.SubprocessError):
        return ""


PNG = b"\x89PNG\r\n\x1a\n"


def _patch_3mf(path: Path, model_id: str, colour: str | None, thumb: bytes | None = None, small: bytes | None = None):
    """Bambu Studio leaves printer_model_id empty on the command line: the printer checks it. Without a screen it draws no
    picture either: the one drawn by the phone goes where the printer looks for it (its screen, the file list)."""
    pics = {}
    if thumb and thumb.startswith(PNG):
        for n in ("plate_1.png", "plate_no_light_1.png", "top_1.png"):
            pics["Metadata/" + n] = thumb
        pics["Metadata/plate_1_small.png"] = small if small and small.startswith(PNG) else thumb
    tmp = path.with_suffix(".tmp")
    with zipfile.ZipFile(path) as zin, zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as zout:
        names = set(zin.namelist())
        for n, d in pics.items():
            if n not in names:
                zout.writestr(n, d)
        for item in zin.infolist():
            data = pics.get(item.filename) or zin.read(item.filename)
            if item.filename == "Metadata/slice_info.config":
                txt = data.decode("utf-8")
                txt = txt.replace('key="printer_model_id" value=""', f'key="printer_model_id" value="{model_id}"')
                data = txt.encode("utf-8")
            zout.writestr(item, data)
    tmp.replace(path)


def _hex(c: str | None) -> str | None:
    if not c:
        return None
    c = c.strip().lstrip("#")
    return "#" + c[:6].upper() if re.fullmatch(r"[0-9a-fA-F]{6}([0-9a-fA-F]{2})?", c) else None


def slice_parts(parts: list[tuple[str, bytes]], model: str, nozzle: float = 0.4, filament: str | None = None,
                info_idx: str = "", kind: str = "", colour: str | None = None, layer: float | None = None,
                walls: int | None = None, infill: int | None = None, supports: bool = False,
                plate: str | None = None, thumb: bytes | None = None, thumb_small: bytes | None = None, timeout: int = 600) -> dict:
    """Slice STL parts on one plate. Returns {file: bytes (.gcode.3mf), time_s, grams, layers, filament, process, ...}."""
    if not available():
        raise RuntimeError("Bambu Studio n'est pas installe sur le serveur.")
    if not parts:
        raise ValueError("Rien a decouper.")
    machine = machine_name(model, nozzle)
    fil = next((f for f in filaments(model, nozzle) if f["name"] == filament), None) if filament else None
    if filament and fil is None:
        raise ValueError(f"Filament inconnu pour cette imprimante : {filament}")
    fil = fil or pick_filament(model, nozzle, info_idx, kind)
    proc = pick_process(model, nozzle, layer)
    version = app_version()
    over = {}
    if walls is not None:
        over["wall_loops"] = str(max(1, min(20, int(walls))))
    if infill is not None:
        over["sparse_infill_density"] = f"{max(0, min(100, int(infill)))}%"
        if int(infill) >= 100:
            # like Bambu Studio itself: a full infill is only allowed with the rectilinear pattern
            over["sparse_infill_pattern"] = "zig-zag"
    over["curr_bed_type"] = pick_plate(model, _f("filament", fil["name"]), plate)
    if supports:
        over["enable_support"] = "1"
        over["support_type"] = "tree(auto)"
    fextra = {}
    col = _hex(colour)
    if col:
        fextra["default_filament_colour"] = [col]
        fextra["filament_colour"] = [col]
    model_id = _index()["model"].get(MODELS[model], {}).get("model_id", "")

    if not _lock.acquire(timeout=120):
        raise RuntimeError("Decoupeur occupe, reessayez dans un instant.")
    work = Path(tempfile.mkdtemp(prefix="bambu_"))
    try:
        files = {"machine": _user("machine", machine, machine, version),
                 "process": _user("process", proc, machine, version, over),
                 "filament": _user("filament", fil["name"], machine, version, fextra)}
        for k, v in files.items():
            (work / f"{k}.json").write_text(json.dumps(v), encoding="utf-8")
        stls = []
        for i, (name, data) in enumerate(parts):
            safe = re.sub(r"[^A-Za-z0-9_-]+", "_", name)[:40] or "piece"
            p = work / f"{i:02d}_{safe}.stl"
            p.write_bytes(data)
            stls.append(p.name)
        (work / "out").mkdir()
        cmd = [str(cli()), "--debug", "1", "--slice", "0", "--arrange", "1",
               "--load-settings", "machine.json;process.json", "--load-filaments", "filament.json",
               "--outputdir", "out", "--export-3mf", "out.gcode.3mf", *stls]
        try:
            r = subprocess.run(cmd, cwd=work, capture_output=True, text=True, timeout=timeout)
        except subprocess.TimeoutExpired:
            raise RuntimeError("Le decoupage prend trop de temps.")
        res = {}
        if (work / "out" / "result.json").exists():
            res = json.loads((work / "out" / "result.json").read_text(encoding="utf-8"))
        out = work / "out" / "out.gcode.3mf"
        if r.returncode != 0 or not out.exists():
            msg = res.get("error_string") or (r.stderr or r.stdout or "").strip()[-400:]
            raise RuntimeError(f"Bambu Studio a refuse le decoupage ({r.returncode}) : {msg}")
        _patch_3mf(out, model_id, col, thumb, thumb_small)
        plate = (res.get("sliced_plates") or [{}])[0]
        grams = sum(f.get("total_used_g", 0) for f in plate.get("filaments", []))
        with zipfile.ZipFile(out) as z:
            info = z.read("Metadata/slice_info.config").decode("utf-8")
            png = z.read("Metadata/plate_1.png") if "Metadata/plate_1.png" in z.namelist() else b""
            gcode = z.read("Metadata/plate_1.gcode").decode("utf-8", "replace")
        m = re.search(r'key="prediction" value="(\d+)"', info)
        layers = len(re.findall(r"^; CHANGE_LAYER", gcode, re.M)) or None
        outside = 'key="outside" value="true"' in info
        return {
            "file": out.read_bytes(), "png": png,
            "time_s": int(m.group(1)) if m else int(plate.get("main_predication", 0)),
            "grams": round(grams, 2), "layers": layers, "outside": outside,
            "filament": fil, "process": proc, "plate": over["curr_bed_type"], "machine": machine, "model_id": model_id,
        }
    finally:
        _lock.release()
        shutil.rmtree(work, ignore_errors=True)
