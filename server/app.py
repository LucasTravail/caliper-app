"""Caliper CAD server: POST /cad {messages, code?} -> {message, code, stl_b64, step_b64, ...}.

Environment: ANTHROPIC_API_KEY (stays on the server), CAD_TOKENS (comma-separated access tokens given to the apps).
"""
import base64
import hmac
import json
import os
import re
import threading
import time
from collections import defaultdict, deque
from pathlib import Path

import anthropic
from fastapi import Depends, FastAPI, Header, HTTPException, Request, WebSocket, WebSocketDisconnect
from fastapi.responses import FileResponse, Response
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, Field

import bambu_slicer
import cad_ai
import ai_versions
from caliper_hub import CaliperHub

app = FastAPI(title="Caliper CAD", docs_url=None, redoc_url=None)
_client = None
_slots = threading.BoundedSemaphore(int(os.environ.get("CAD_CONCURRENCY", "2")))
_hits: dict[str, deque] = defaultdict(deque)
RATE_PER_HOUR = int(os.environ.get("CAD_RATE_PER_HOUR", "60"))


def client() -> anthropic.Anthropic:
    global _client
    if _client is None:
        _client = anthropic.Anthropic()  # reads ANTHROPIC_API_KEY
    return _client


def tokens() -> list[str]:
    return [t.strip() for t in os.environ.get("CAD_TOKENS", "").split(",") if t.strip()]


def auth(authorization: str | None, request: Request | None = None) -> str:
    given = (authorization or "").removeprefix("Bearer ").strip()
    for t in tokens():
        if hmac.compare_digest(given, t):
            return t
    # the web page opened on the server's own PC needs no token (CAD_LOCAL_OPEN=0 to turn that off)
    if request is not None and request.client and request.client.host in ("127.0.0.1", "::1") \
            and os.environ.get("CAD_LOCAL_OPEN", "1") != "0":
        return "local"
    raise HTTPException(401, "Acces refuse : jeton invalide.")


def who(request: Request, authorization: str | None = Header(default=None)) -> str:
    return auth(authorization, request)


class Msg(BaseModel):
    role: str = Field(pattern="^(user|assistant)$")
    content: str = Field(max_length=60000)  # un message trop long est raccourci dans trim_history, pas refuse


class CadRequest(BaseModel):
    messages: list[Msg] = Field(min_length=1, max_length=400)  # une longue conversation est raccourcie (trim_history), pas refusee
    code: str | None = Field(default=None, max_length=30000)
    ref_code: str | None = Field(default=None, max_length=30000)  # the model of the real object, sent until the part exists
    images: list[str] = Field(default_factory=list, max_length=4)  # base64 JPEG / PNG / WEBP, sent with the last message
    ai_version: str | None = Field(default=None, max_length=10)  # "0.1": another version of the AI (developer mode); none: current


KEEP_LAST = 20   # derniers messages gardes en plus du premier
MSG_CHARS = 6000


def trim_history(msgs: list) -> list:
    """Garde le 1er message (le cahier des charges) et les KEEP_LAST derniers ; le code actuel de la piece est joint
    au dernier message, donc les echanges du milieu ne sont pas necessaires. Les messages trop longs sont coupes."""
    out = [m.model_dump() for m in msgs]
    if len(out) > KEEP_LAST + 1:
        out = [out[0]] + out[-KEEP_LAST:]
    for m in out[:-1]:
        if len(m["content"]) > MSG_CHARS:
            m["content"] = m["content"][:MSG_CHARS] + " [...]"
    return out


@app.get("/health")
def health():
    return {"ok": True, "ai": ai_versions.label(ai_versions.current())}


@app.get("/ai/versions")
def versions(tok: str = Depends(who)):
    return ai_versions.listing()


@app.post("/cad")
def cad(req: CadRequest, tok: str = Depends(who)):
    if req.messages[-1].role != "user":
        raise HTTPException(400, "Le dernier message doit venir de l'utilisateur.")
    now = time.time()
    q = _hits[tok]
    while q and q[0] < now - 3600:
        q.popleft()
    if len(q) >= RATE_PER_HOUR:
        raise HTTPException(429, "Trop de demandes cette heure-ci.")
    q.append(now)
    if not _slots.acquire(timeout=60):
        raise HTTPException(503, "Serveur occupe, reessayez dans un instant.")
    try:
        try:
            imgs = [base64.b64decode(i, validate=True) for i in req.images]
        except Exception:
            raise HTTPException(400, "Image illisible.")
        if any(len(i) > 4_000_000 for i in imgs):
            raise HTTPException(413, "Image trop lourde (4 Mo maximum).")
        vid, engine = ai_versions.engine(req.ai_version)
        out = engine.design(client(), trim_history(req.messages), req.code, imgs, req.ref_code)
        return out | {"ai_version": vid, "ai_name": ai_versions.label(vid)}
    except ValueError as e:
        raise HTTPException(400, str(e))
    except RuntimeError as e:
        raise HTTPException(422, str(e))
    except anthropic.APIError as e:
        raise HTTPException(502, f"IA indisponible : {getattr(e, 'message', e)}")
    finally:
        _slots.release()


# ---- the web page (chat + 3D view) and what it needs ----

HERE = Path(__file__).parent
app.mount("/static", StaticFiles(directory=HERE / "static"), name="static")
PROJECTS = HERE / "projects"


@app.get("/", include_in_schema=False)
def page():
    return FileResponse(HERE / "static" / "index.html", headers={"Cache-Control": "no-store"})


class RunRequest(BaseModel):
    code: str = Field(max_length=30000)


@app.post("/run")
def run(req: RunRequest, tok: str = Depends(who)):
    """Builds the code as it is (no AI): for editing the CadQuery code by hand."""
    if not _slots.acquire(timeout=60):
        raise HTTPException(503, "Serveur occupe, reessayez dans un instant.")
    try:
        r = cad_ai.run_code(req.code)
    finally:
        _slots.release()
    if not r.get("ok"):
        raise HTTPException(422, r.get("error", "erreur"))
    return {"code": req.code, "volume": r["volume"], "bbox": r["bbox"], "solids": r["solids"],
            "stl_b64": base64.b64encode(r["stl"]).decode(), "step_b64": base64.b64encode(r["step"]).decode()}


# ---- slicing with Bambu Studio (the official Bambu Lab profiles) ----

@app.get("/slicer/filaments")
def slicer_filaments(model: str, nozzle: float = 0.4, tok: str = Depends(who)):
    try:
        return {"filaments": bambu_slicer.filaments(model, nozzle),
                "processes": [p for p in bambu_slicer.processes(model, nozzle) if "Support" not in p["name"]]}
    except ValueError as e:
        raise HTTPException(400, str(e))


class SlicePiece(BaseModel):
    name: str = Field(default="piece", max_length=80)
    stl_b64: str = Field(max_length=60_000_000)


class SliceRequest(BaseModel):
    model: str = Field(max_length=10)
    nozzle: float = 0.4
    parts: list[SlicePiece] = Field(min_length=1, max_length=40)
    filament: str | None = Field(default=None, max_length=120)  # a profile name from /slicer/filaments
    info_idx: str = Field(default="", max_length=20)            # else the AMS spool: tray_info_idx (GFA00...)
    type: str = Field(default="", max_length=20)                # and its type, for the Generic fallback
    colour: str | None = Field(default=None, max_length=9)
    layer: float | None = Field(default=None, ge=0.04, le=1.0)
    walls: int | None = Field(default=None, ge=1, le=20)
    infill: int | None = Field(default=None, ge=0, le=100)
    supports: bool = False
    plate: str | None = Field(default=None, max_length=30)  # Textured PEI Plate, Cool Plate...
    thumb_b64: str | None = Field(default=None, max_length=3_000_000)        # the part drawn by the phone, PNG 512 x 512
    thumb_small_b64: str | None = Field(default=None, max_length=600_000)    # and 128 x 128


@app.post("/slice")
def slice_(req: SliceRequest, tok: str = Depends(who)):
    now = time.time()
    q = _hits["slice:" + tok]
    while q and q[0] < now - 3600:
        q.popleft()
    if len(q) >= RATE_PER_HOUR:
        raise HTTPException(429, "Trop de demandes cette heure-ci.")
    q.append(now)
    try:
        parts = [(p.name, base64.b64decode(p.stl_b64, validate=True)) for p in req.parts]
        thumb = base64.b64decode(req.thumb_b64, validate=True) if req.thumb_b64 else None
        small = base64.b64decode(req.thumb_small_b64, validate=True) if req.thumb_small_b64 else None
    except Exception:
        raise HTTPException(400, "Fichier STL illisible.")
    try:
        r = bambu_slicer.slice_parts(parts, req.model, req.nozzle, req.filament, req.info_idx, req.type,
                                     req.colour, req.layer, req.walls, req.infill, req.supports, req.plate,
                                     thumb, small)
    except ValueError as e:
        raise HTTPException(400, str(e))
    except RuntimeError as e:
        raise HTTPException(422, str(e))
    out = {k: v for k, v in r.items() if k not in ("file", "png")}
    out["file_b64"] = base64.b64encode(r["file"]).decode()
    out["png_b64"] = base64.b64encode(r["png"]).decode()
    return out


def _pid(pid: str) -> str:
    if not re.fullmatch(r"[A-Za-z0-9_-]{1,40}", pid):
        raise HTTPException(400, "Identifiant invalide.")
    return pid


class Project(BaseModel):
    name: str = Field(max_length=120)
    history: list[dict] = Field(default_factory=list, max_length=60)
    log: list[dict] = Field(default_factory=list, max_length=120)
    code: str = Field(max_length=30000)
    stl_b64: str = Field(max_length=40_000_000)
    step_b64: str = Field(max_length=40_000_000)


@app.get("/phone", include_in_schema=False)
def phone_page():
    return FileResponse(HERE / "static" / "phone.html", headers={"Cache-Control": "no-store"})


@app.get("/projects")
def projects(tok: str = Depends(who)):
    out = []
    for f in PROJECTS.glob("*.json") if PROJECTS.exists() else []:
        try:
            j = json.loads(f.read_text(encoding="utf-8"))
            out.append({"id": f.stem, "name": j.get("name", f.stem), "updated": f.stat().st_mtime})
        except (ValueError, OSError):
            continue
    return sorted(out, key=lambda e: -e["updated"])


@app.put("/projects/{pid}")
def save_project(pid: str, p: Project, tok: str = Depends(who)):
    pid = _pid(pid)
    PROJECTS.mkdir(exist_ok=True)
    (PROJECTS / f"{pid}.stl").write_bytes(base64.b64decode(p.stl_b64))
    (PROJECTS / f"{pid}.step").write_bytes(base64.b64decode(p.step_b64))
    (PROJECTS / f"{pid}.json").write_text(
        json.dumps({"name": p.name, "history": p.history, "log": p.log, "code": p.code}, ensure_ascii=False), encoding="utf-8")
    return {"ok": True}


@app.get("/projects/{pid}")
def get_project(pid: str, tok: str = Depends(who)):
    pid = _pid(pid)
    f = PROJECTS / f"{pid}.json"
    if not f.exists():
        raise HTTPException(404, "Projet introuvable.")
    j = json.loads(f.read_text(encoding="utf-8"))
    j["stl_b64"] = base64.b64encode((PROJECTS / f"{pid}.stl").read_bytes()).decode()
    j["step_b64"] = base64.b64encode((PROJECTS / f"{pid}.step").read_bytes()).decode()
    return j


@app.delete("/projects/{pid}")
def delete_project(pid: str, tok: str = Depends(who)):
    pid = _pid(pid)
    for ext in ("json", "stl", "step"):
        (PROJECTS / f"{pid}.{ext}").unlink(missing_ok=True)
    return {"ok": True}


# ---- the Caliper, through this PC's Bluetooth (for the Windows build of the app) ----

hub = CaliperHub()


@app.websocket("/caliper")
async def caliper_socket(ws: WebSocket):
    token = ws.query_params.get("token", "")
    local = ws.client is not None and ws.client.host in ("127.0.0.1", "::1") and os.environ.get("CAD_LOCAL_OPEN", "1") != "0"
    if not local and not any(hmac.compare_digest(token, t) for t in tokens()):
        await ws.close(code=4401)
        return
    await ws.accept()
    hub.listeners.add(ws)
    try:
        await ws.send_text(json.dumps(hub.snapshot()))
        while True:
            try:
                msg = json.loads(await ws.receive_text())
            except ValueError:
                continue
            if isinstance(msg, dict):
                await hub.handle(msg)
    except WebSocketDisconnect:
        pass
    finally:
        hub.listeners.discard(ws)
