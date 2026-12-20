"""Runs ONE piece of CadQuery code written by the AI, in its own process (called by app.py).

Usage: python runner.py CODE.py OUTDIR
Writes OUTDIR/part.step, OUTDIR/part.stl and prints one JSON line {ok, error, volume, bbox, solids}.
The process gets no secret (app.py gives it an empty environment) and, on Linux, memory / CPU limits.
"""
import ast
import json
import sys

ALLOWED_IMPORTS = {"cadquery", "math"}
FORBIDDEN_NAMES = {
    "open", "exec", "eval", "compile", "__import__", "input", "globals", "locals", "vars",
    "getattr", "setattr", "delattr", "breakpoint", "exit", "quit", "os", "sys", "subprocess",
    "importlib", "builtins", "memoryview",
}
FORBIDDEN_ATTRS = {"importers", "exporters", "importStep", "exportStep", "read", "write", "system", "popen"}


def check(code: str) -> None:
    tree = ast.parse(code)
    for n in ast.walk(tree):
        if isinstance(n, ast.Import):
            for a in n.names:
                if a.name.split(".")[0] not in ALLOWED_IMPORTS:
                    raise ValueError(f"import interdit : {a.name}")
        elif isinstance(n, ast.ImportFrom):
            if (n.module or "").split(".")[0] not in ALLOWED_IMPORTS:
                raise ValueError(f"import interdit : {n.module}")
        elif isinstance(n, ast.Name) and n.id in FORBIDDEN_NAMES:
            raise ValueError(f"nom interdit : {n.id}")
        elif isinstance(n, ast.Attribute) and (n.attr.startswith("__") or n.attr in FORBIDDEN_ATTRS):
            raise ValueError(f"attribut interdit : {n.attr}")


def limits() -> None:
    try:
        import resource
    except ImportError:  # Windows (local tests only)
        return
    resource.setrlimit(resource.RLIMIT_AS, (3 * 1024**3, 3 * 1024**3))
    resource.setrlimit(resource.RLIMIT_CPU, (90, 90))
    resource.setrlimit(resource.RLIMIT_FSIZE, (200 * 1024**2, 200 * 1024**2))


def main() -> None:
    code_path, out = sys.argv[1], sys.argv[2]
    try:
        code = open(code_path, encoding="utf-8").read()
        check(code)
        limits()
        import cadquery as cq

        ns: dict = {}
        exec(compile(code, "piece.py", "exec"), ns)
        if "result" not in ns:
            raise ValueError("la variable `result` n'existe pas")
        r = ns["result"]
        if isinstance(r, cq.Assembly):
            r = cq.Workplane("XY").add(r.toCompound())
        shapes = r.vals() if hasattr(r, "vals") else [r]
        shapes = [s for s in shapes if s is not None]
        if not shapes:
            raise ValueError("`result` est vide")
        comp = shapes[0] if len(shapes) == 1 else cq.Compound.makeCompound(shapes)
        if not comp.isValid():
            raise ValueError("la forme obtenue n'est pas valide (solide invalide)")
        vol = comp.Volume()
        if vol <= 1e-6:
            raise ValueError("la forme n'a pas de volume (surface ou vide)")
        bb = comp.BoundingBox()
        if max(bb.xlen, bb.ylen, bb.zlen) > 5000:
            raise ValueError("la piece depasse 5 m : verifiez les unites (mm)")
        wp = cq.Workplane("XY").newObject([comp])
        cq.exporters.export(wp, f"{out}/part.step")
        cq.exporters.export(wp, f"{out}/part.stl", tolerance=0.05, angularTolerance=0.1)
        print(json.dumps({
            "ok": True, "volume": round(vol, 2),
            "bbox": [round(bb.xlen, 2), round(bb.ylen, 2), round(bb.zlen, 2)],
            "solids": len(comp.Solids()),
        }))
    except BaseException as e:  # noqa: BLE001 - everything goes back to the AI as text
        print(json.dumps({"ok": False, "error": f"{type(e).__name__}: {str(e)[:400]}"}))


if __name__ == "__main__":
    main()
