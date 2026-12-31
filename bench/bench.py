"""Bench of the CAD AI, on this PC only: same code as the server (a copy per version), real test objects, compared side by side.
Start: powershell -File bench\\start.ps1  then http://127.0.0.1:8770"""
import base64
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

from fastapi import FastAPI, HTTPException
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel
from starlette.middleware.trustedhost import TrustedHostMiddleware

BENCH = Path(__file__).resolve().parent
SERVER = BENCH.parent / "server"
VERSIONS, CASES, RUNS = BENCH / "versions", BENCH / "cases", BENCH / "runs"
for d in (CASES, RUNS):
    d.mkdir(exist_ok=True)
for line in (SERVER / ".env").read_text(encoding="utf-8").splitlines():
    m = re.match(r"\s*([A-Z_]+)\s*=\s*(.*)", line)
    if m:
        os.environ[m.group(1)] = m.group(2).strip().strip("\"'")

sys.path.insert(0, str(SERVER))
import anthropic  # noqa: E402
from app import trim_history, Msg  # noqa: E402  (the server's own history rule)

client = anthropic.Anthropic()
# dollars per million tokens (input, output)
PRICES = {"claude-sonnet-5-5": (2, 10), "claude-sonnet-5-6": (2, 10), "claude-opus-5-5": (4, 20), "claude-opus-5-6": (4, 20)}
ANSWER_MODEL = "claude-haiku-5-5"

app = FastAPI(title="Banc CAO", docs_url=None, redoc_url=None)
app.add_middleware(TrustedHostMiddleware, allowed_hosts=["127.0.0.1", "localhost"])  # this PC only: a run costs money
app.mount("/three", StaticFiles(directory=SERVER / "static" / "three"), name="three")
app.mount("/static", StaticFiles(directory=BENCH / "static"), name="static")
app.mount("/app", StaticFiles(directory=BENCH / "web_build", html=True, check_dir=False), name="app")
busy: dict[str, str] = {}  # run id -> what it is doing
lock = threading.Lock()


def safe(name: str) -> str:
    if not re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_.-]{0,59}", name):
        raise HTTPException(400, "Nom invalide (lettres, chiffres, point, - et _).")
    return name


def read(p: Path) -> dict:
    return json.loads(p.read_text(encoding="utf-8"))


def write(p: Path, data: dict) -> None:
    tmp = p.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
    tmp.replace(p)


def engine(version: str):
    """The cad_ai.py of a version, loaded fresh (an edit is taken into account at the next request)."""
    d = VERSIONS / safe(version)
    spec = importlib.util.spec_from_file_location(f"cad_ai_{time.time_ns()}", d / "cad_ai.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    mod.MODEL = read(d / "settings.json")["model"]
    return mod


def geometry(version: str, code: str) -> dict | None:
    with tempfile.TemporaryDirectory() as t:
        src = Path(t) / "piece.py"
        src.write_text(code, encoding="utf-8")
        env = {k: os.environ.get(k, "") for k in ("PATH", "SYSTEMROOT")} | {"HOME": t, "USERPROFILE": t, "TEMP": t, "TMP": t}
        try:
            p = subprocess.run([sys.executable, str(BENCH / "check.py"), str(VERSIONS / version), str(src)],
                               capture_output=True, text=True, timeout=120, cwd=t, env=env)
            return json.loads(p.stdout.strip().splitlines()[-1])
        except Exception:  # noqa: BLE001 - a check that fails is "not measured", never a failed run
            return None


def answer_from_sheet(case: dict, questions: list) -> tuple[str, list[str], float]:
    """Plays the user: answers the AI's questions from the object's sheet. Returns (message, unanswered, cost)."""
    ask = [{"id": q["id"], "question": q["text"], "options": q["options"], "unit": q["unit"]} for q in questions]
    r = client.messages.create(
        model=ANSWER_MODEL, max_tokens=4000, thinking={"type": "disabled"},
        system="Tu joues l'utilisateur qui repond aux questions d'un assistant de CAO, avec UNIQUEMENT la fiche de l'objet. "
               "Reponds par un objet JSON {id: reponse}. Pour un choix, recopie exactement une option. Si la fiche ne permet pas "
               "de repondre sans inventer, mets null. Une distance calculable sans ambiguite a partir des cotes est permise.",
        messages=[{"role": "user", "content": f"FICHE :\n{case['request']}\n\n{case['sheet']}\n{memory_text(case)}\n\nQUESTIONS :\n"
                                               f"{json.dumps(ask, ensure_ascii=False)}"}])
    text = "".join(b.text for b in r.content if b.type == "text")
    try:
        got = json.loads(text[text.index("{"):text.rindex("}") + 1])
    except ValueError:
        got = {}
    lines, missing = [], []
    for i, q in enumerate(questions):
        v = got.get(q["id"])
        if v in (None, ""):
            missing.append(q["text"])
            v = "(pas de reponse : fais une hypothese)"
        elif q["unit"] and q["unit"] not in str(v):
            v = f"{v} {q['unit']}"
        lines.append(f"{chr(65 + i)}. {q['text']} : {v}")
    cost = (r.usage.input_tokens * 0.1 + r.usage.output_tokens * 0.5) / 1e6
    return "Mes reponses :\n" + "\n".join(lines), missing, cost


def memory_text(case: dict) -> str:
    return "".join(f"- {q} : {v}\n" for q, v in case.get("memory", {}).items())


def remember(cid: str, message: str) -> None:
    """Keeps the values of an answer message, by question, for the next tries on the same object."""
    if not message.startswith("Mes reponses :"):
        return
    path = CASES / cid / "case.json"
    case = read(path)
    memory = case.setdefault("memory", {})
    for line in message.splitlines()[1:]:
        m = re.match(r"[A-Z]\. (.*) : (.*)$", line.strip())
        if m and "(pas de reponse" not in line:
            memory[m.group(1)] = re.sub(r" mm$", "", m.group(2).strip())
    write(path, case)


def known_values(cid: str, questions: list) -> None:
    """Adds `previous` to the questions whose value was already given for this object (checked by the user in the app)."""
    memory = read(CASES / cid / "case.json").get("memory", {})
    if not memory or not questions:
        return
    for q in questions:
        if q["text"] in memory:
            q["previous"] = memory[q["text"]]
    rest = [{"id": q["id"], "question": q["text"], "options": q["options"]} for q in questions if "previous" not in q]
    if not rest:
        return
    try:
        r = client.messages.create(
            model=ANSWER_MODEL, max_tokens=4000, thinking={"type": "disabled"},
            system="On te donne des reponses deja connues sur un objet et de nouvelles questions. Pour chaque question qui "
                   "demande EXACTEMENT la meme cote ou le meme choix qu'une question deja repondue (memes reperes, memes bords, "
                   "meme face), recopie la valeur connue ; pour un choix, recopie une des options. Au moindre doute : null. "
                   "Reponds par un objet JSON {id: valeur}.",
            messages=[{"role": "user", "content": f"DEJA REPONDU :\n{json.dumps(memory, ensure_ascii=False)}\n\n"
                                                   f"NOUVELLES QUESTIONS :\n{json.dumps(rest, ensure_ascii=False)}"}])
        text = "".join(b.text for b in r.content if b.type == "text")
        got = json.loads(text[text.index("{"):text.rindex("}") + 1])
    except Exception:  # noqa: BLE001 - without it the value is simply asked again
        return
    for q in questions:
        v = got.get(q["id"])
        if "previous" not in q and v not in (None, ""):
            q["previous"] = str(v)


def history_of(turns: list) -> tuple[list, str | None, str | None]:
    history, code, ref_code = [], None, None
    for t in turns:
        if t.get("error"):
            continue
        asked = " ; ".join(q["text"] for q in t["questions"])
        history += [{"role": "user", "content": t["user"]},
                    {"role": "assistant", "content": (t["message"] or "(piece mise a jour)")
                     + (f"\nQuestions posees : {asked}" if asked else "")}]
        code, ref_code = t.get("code") or code, t.get("ref_code") or ref_code
    return history, code, ref_code


def one_turn(run: dict, text: str, images: list[str]) -> dict:
    """One message of the automatic test, built as the app does it."""
    history, code, ref_code = history_of(run["turns"])
    msgs = [Msg(**m) for m in history + [{"role": "user", "content": text}]]
    return ask_ai(run["version"], msgs, code, ref_code, images)[0]


def ask_ai(version: str, msgs: list, code: str | None, ref_code: str | None, images: list[str]) -> tuple[dict, dict | None]:
    """The server's call to the AI, with the version's code: returns (what the bench keeps, what the server answers)."""
    ai = engine(version)
    start = time.time()
    turn = {"user": msgs[-1].content, "photos": len(images), "message": "", "questions": []}
    reply = None
    try:
        reply = ai.design(client, trim_history(msgs), code, [base64.b64decode(i) for i in images], ref_code)
        turn.update({k: v for k, v in reply.items() if k != "step_b64"})
        turn["questions"] = reply.get("questions") or []
        price = PRICES.get(ai.MODEL, (4, 20))
        turn["cost"] = (reply["tokens_in"] * price[0] + reply["tokens_out"] * price[1]) / 1e6
        if reply.get("code"):
            turn["checks"] = geometry(version, reply["code"])
    except Exception as e:  # noqa: BLE001 - a failure is a result of the bench
        turn["error"] = str(e)[:600]
    turn["seconds"] = round(time.time() - start)
    return turn, reply


def work(rid: str, text: str, images: list[str], auto: bool) -> None:
    p = RUNS / f"{rid}.json"
    try:
        run = read(p)
        case = read(CASES / run["case"] / "case.json")
        for step in range(3):
            busy[rid] = "L'IA travaille..."
            turn = one_turn(run, text, images)
            run["turns"].append(turn)
            write(p, run)
            remember(run["case"], turn["user"])
            if not auto or turn.get("error") or turn.get("code") or not turn["questions"]:
                break
            busy[rid] = "Reponses aux questions d'apres la fiche..."
            text, missing, cost = answer_from_sheet(case, turn["questions"])
            turn["missing"], turn["answer_cost"], images = missing, cost, []
            write(p, run)
    except Exception as e:  # noqa: BLE001
        run = read(p)
        run["turns"].append({"user": text, "message": "", "questions": [], "error": str(e)[:600]})
        write(p, run)
    finally:
        busy.pop(rid, None)


def start_work(rid: str, text: str, images: list[str], auto: bool) -> None:
    with lock:
        if rid in busy:
            raise HTTPException(409, "Deja en cours.")
        busy[rid] = "En attente..."
    threading.Thread(target=work, args=(rid, text, images, auto), daemon=True).start()


@app.get("/")
def page():
    return FileResponse(BENCH / "static" / "index.html", headers={"Cache-Control": "no-store"})


@app.get("/api/state")
def state():
    runs = []
    for f in sorted(RUNS.glob("*.json"), key=lambda f: f.name):
        r = read(f)
        runs.append({"id": f.stem, "case": r["case"], "version": r["version"], "verdict": r.get("verdict"), "busy": busy.get(f.stem)})
    return {
        "versions": [{"name": d.name, **read(d / "settings.json")} for d in sorted(VERSIONS.iterdir()) if d.is_dir()],
        "cases": [{"id": d.name, **read(d / "case.json")} for d in sorted(CASES.iterdir()) if (d / "case.json").exists()],
        "runs": runs,
    }


class Case(BaseModel):
    name: str
    request: str
    sheet: str = ""
    photos: list[str] | None = None  # base64 JPEG; None keeps the ones already there


@app.put("/api/cases/{cid}")
def save_case(cid: str, c: Case):
    d = CASES / safe(cid)
    d.mkdir(exist_ok=True)
    old = read(d / "case.json") if (d / "case.json").exists() else {}
    write(d / "case.json", {"memory": old.get("memory", {}), "name": c.name, "request": c.request, "sheet": c.sheet,
                            "photos": c.photos[:4] if c.photos is not None else old.get("photos", [])})
    return {"ok": True}


class NewRun(BaseModel):
    case: str
    version: str


@app.post("/api/runs")
def new_run(n: NewRun):
    case = read(CASES / safe(n.case) / "case.json")
    engine(n.version)
    rid = f"{time.strftime('%m%d-%H%M%S')}-{safe(n.case)[:20]}-{safe(n.version)[:20]}"
    write(RUNS / f"{rid}.json", {"case": n.case, "version": n.version, "turns": []})
    start_work(rid, case["request"], case["photos"], True)
    return {"id": rid}


@app.get("/api/runs/{rid}")
def get_run(rid: str):
    p = RUNS / f"{safe(rid)}.json"
    if not p.exists():
        raise HTTPException(404, "Essai introuvable.")
    return read(p) | {"busy": busy.get(rid)}


class Say(BaseModel):
    text: str
    images: list[str] = []


@app.post("/api/runs/{rid}/say")
def say(rid: str, s: Say):
    get_run(rid)
    start_work(rid, s.text, s.images[:4], False)
    return {"ok": True}


@app.post("/api/runs/{rid}/back")
def back(rid: str):
    """Removes the last exchange (the cost already paid is kept in the total)."""
    run = get_run(rid)
    if run.pop("busy"):
        raise HTTPException(409, "En cours.")
    if run["turns"]:
        t = run["turns"].pop()
        run["dropped_cost"] = run.get("dropped_cost", 0) + t.get("cost", 0)
    write(RUNS / f"{rid}.json", run)
    return {"ok": True}


@app.post("/api/runs/{rid}/reset")
def reset(rid: str):
    """A copy of the run cut back to what the automatic test produced, so the chat can start again; the original stays."""
    run = get_run(rid)
    run.pop("busy")
    keep = next((i + 1 for i, t in enumerate(run["turns"]) if t.get("code") or t.get("error")), len(run["turns"]))
    new = f"{time.strftime('%m%d-%H%M%S')}-{run['case'][:20]}-{run['version'][:20]}"
    write(RUNS / f"{new}.json", run | {"turns": run["turns"][:keep], "verdict": None, "dropped_cost": 0})
    return {"id": new}


class Verdict(BaseModel):
    verdict: str


@app.post("/api/runs/{rid}/verdict")
def verdict(rid: str, v: Verdict):
    run = get_run(rid)
    run.pop("busy")
    run["verdict"] = v.verdict[:20]
    write(RUNS / f"{rid}.json", run)
    return {"ok": True}


class NewVersion(BaseModel):
    name: str
    base: str
    model: str
    note: str = ""


@app.post("/api/versions")
def new_version(v: NewVersion):
    d = VERSIONS / safe(v.name)
    if d.exists():
        raise HTTPException(409, "Cette version existe deja.")
    if v.model not in PRICES:
        raise HTTPException(400, "Modele inconnu.")
    shutil.copytree(VERSIONS / safe(v.base), d, ignore=shutil.ignore_patterns("__pycache__"))
    write(d / "settings.json", {"model": v.model, "note": v.note[:200]})
    return {"ok": True}


# ---- the app's own screen (compiled for the browser) and the server it talks to ----

session = {"case": None, "version": None, "run": None}


class Session(BaseModel):
    case: str
    version: str
    run: str | None = None


@app.post("/api/session")
def set_session(s: Session):
    safe(s.case), safe(s.version)
    session.update(case=s.case, version=s.version, run=s.run and safe(s.run))
    return session


@app.get("/api/session")
def get_session():
    return session


@app.get("/api/app")
def app_start():
    """What the app's screen starts with: the object's request and photos, or an earlier try to carry on."""
    if not session["case"]:
        return {}
    case = read(CASES / session["case"] / "case.json")
    out = {"draft": case["request"], "photos": case["photos"]}
    if session["run"]:
        project = project_of(case, read(RUNS / f"{session['run']}.json")["turns"])
        if project:
            out["project"] = project
    return out


class CadRequest(BaseModel):
    messages: list[Msg]
    code: str | None = None
    ref_code: str | None = None
    images: list[str] = []


@app.post("/cad")
def cad(req: CadRequest):
    """The same request and answer as the server in production, run with the version chosen on the page."""
    cid, version = session["case"], session["version"]
    if not cid:
        raise HTTPException(400, "Choisissez d'abord un objet sur le banc.")
    rid = session["run"]
    if not rid or len(req.messages) == 1:
        rid = f"{time.strftime('%m%d-%H%M%S')}-{cid[:20]}-{version[:20]}"
        write(RUNS / f"{rid}.json", {"case": cid, "version": version, "turns": []})
        session["run"] = rid
    with lock:
        if rid in busy:
            raise HTTPException(409, "Deja en cours.")
        busy[rid] = "L'IA travaille..."
    try:
        remember(cid, req.messages[-1].content)
        turn, reply = ask_ai(version, req.messages, req.code, req.ref_code, req.images)
        run = read(RUNS / f"{rid}.json")
        run["turns"].append(turn)
        write(RUNS / f"{rid}.json", run)
    finally:
        busy.pop(rid, None)
    if reply is None:
        raise HTTPException(422, turn["error"])
    known_values(cid, reply.get("questions") or [])
    return reply


def project_of(case: dict, turns: list) -> dict | None:
    """A try as the app keeps a project: the chat, and the last part built."""
    good = [t for t in turns if not t.get("error")]
    if not good:
        return None
    part = next((t for t in reversed(good) if t.get("code")), None)
    log = []
    for t in good:
        log += [{"u": True, "t": t["user"], "p": t.get("photos", 0)},
                {"u": False, "t": t["message"] or "(piece mise a jour)", "p": 0, "c": t.get("cost", 0)}]
    result = {k: v for k, v in (part or {}).items() if k in ("code", "stl_b64", "parts")}
    return {"name": case["name"], "history": history_of(turns)[0], "log": log, "result": result}


@app.get("/api/view/{rid}")
def view_start(rid: str):
    run = get_run(rid)
    return {"project": project_of(read(CASES / run["case"] / "case.json"), run["turns"])}
