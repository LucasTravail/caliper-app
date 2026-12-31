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
        named = ns.get("parts")
        # the real object the part is built on (a board, a motor), placed in the assembly: shown with the part, not in `result`,
        # so neither printed nor in the STEP; its pieces come after those of the part, marked "ref"
        refs = ns.get("reference")
        refs = refs if isinstance(refs, dict) else {}
        if refs and not (isinstance(named, dict) and named):
            named = {"Piece": wp}
        import re
        import struct

        # 0.1 mm / 0.2 rad: three times fewer triangles than 0.05 / 0.1, the same on the screen (smooth shading) and for a 3D
        # printer (under a layer); the STEP stays exact
        def stl_of(w, tol=0.1, ang=0.2):
            ss = w.vals() if hasattr(w, "vals") else [w]
            ss = [x for x in ss if x is not None]
            if not ss:
                return 0, b""
            c = ss[0] if len(ss) == 1 else cq.Compound.makeCompound(ss)
            cq.exporters.export(cq.Workplane("XY").newObject([c]), f"{out}/p.stl", tolerance=tol, angularTolerance=ang)
            raw = open(f"{out}/p.stl", "rb").read()
            if raw[:5] == b"solid":  # ASCII: should not happen (CadQuery writes binary)
                raise ValueError("STL texte inattendu")
            n = struct.unpack("<I", raw[80:84])[0]
            return n, raw[84:84 + 50 * n]

        def elements(v):
            # a piece: a Workplane, a (Workplane, "#RRGGBB") pair, or a list of them: its elements, each with its colour
            if isinstance(v, tuple) and len(v) == 2 and isinstance(v[1], str):
                return [v]
            if isinstance(v, (list, tuple)):
                out_ = []
                for x in v:
                    out_ += elements(x)
                return out_
            return [(v, None)]

        def colour(col):
            ok = isinstance(col, str) and re.fullmatch(r"#[0-9A-Fa-f]{6}", col.strip())
            return col.strip().upper() if ok else None

        parts = []
        if isinstance(named, dict) and named:
            # one STL per named piece, put one after the other: the app knows which triangles are which piece
            tris = b""

            pieces = [(k, v, False) for k, v in list(named.items())[:20]] + [(k, v, True) for k, v in list(refs.items())[:4]]

            def solids(w):
                ss = w.vals() if hasattr(w, "vals") else [w]
                return [b for x in ss if hasattr(x, "Solids") for b in x.Solids()]

            # who owns each body: `a.add(b)` changes `a` in place, so an element can also hold the bodies of other elements
            owners = {}
            for pi, (_, v, _) in enumerate(pieces):
                for ei, (w, _) in enumerate(elements(v)[:80]):
                    for b in solids(w):
                        owners.setdefault(b.hashCode(), set()).add((pi, ei))
            for name, v, is_ref in pieces:
                total, colors = 0, []
                pi = next(i for i, pc in enumerate(pieces) if pc[0] == name and pc[2] == is_ref)
                for ei, (w, col) in enumerate(elements(v)[:80]):
                    if not is_ref:
                        # a piece to print in several bodies that do not touch: a tab or a boss floating beside it (the bodies
                        # that are also elements of their own do not count)
                        bodies = sum(1 for b in solids(w) if owners.get(b.hashCode(), set()) <= {(pi, ei)})
                        if bodies > 1:
                            raise ValueError(
                                f"le morceau {name!r} est fait de {bodies} solides separes qui ne se touchent pas : une patte, "
                                "un bossage ou une nervure n'est pas relie au reste. Ajoute de la matiere pour les relier "
                                "au corps (union, avec un conge), ou fais-en un morceau a part dans `parts`")
                    n, t = stl_of(w)
                    if n == 0:
                        continue
                    tris += t
                    total += n
                    colors.append({"tris": n, "color": colour(col)})
                if total:
                    parts.append({"name": str(name)[:24], "tris": total, "colors": colors, **({"ref": True} if is_ref else {})})
            if parts:
                with open(f"{out}/part.stl", "wb") as f:
                    f.write(b"Linea".ljust(80, b" ") + struct.pack("<I", sum(p["tris"] for p in parts)) + tris)
        if not parts:
            cq.exporters.export(wp, f"{out}/part.stl", tolerance=0.1, angularTolerance=0.2)
        # pictures of the principle of the answers of a choice question: {"q3": {"Option": scene}}, a scene as a piece; coarse
        # (they are small pictures), at most 4 questions of 4 answers
        illus = []
        pics = ns.get("illus")
        if isinstance(pics, dict):
            for qid, opts in list(pics.items())[:4]:
                if not isinstance(opts, dict):
                    continue
                for opt, scene in list(opts.items())[:4]:
                    tris, colors = b"", []
                    for w, col in elements(scene)[:30]:
                        n, t = stl_of(w, 0.2, 0.35)
                        if n:
                            tris += t
                            colors.append({"tris": n, "color": colour(col)})
                    total = sum(c["tris"] for c in colors)
                    if not total:
                        continue
                    k = len(illus)
                    with open(f"{out}/illus_{k}.stl", "wb") as f:
                        f.write(b"Linea".ljust(80, b" ") + struct.pack("<I", total) + tris)
                    illus.append({"q": str(qid), "option": str(opt), "tris": total, "colors": colors})
        def overlaps() -> list[str]:
            """Matter in the same place: a printed piece through the real object, or two pieces through each other."""
            def bodies(v):
                return [b for w, _ in elements(v)[:80] for x in (w.vals() if hasattr(w, "vals") else [w])
                        if hasattr(x, "Solids") for b in x.Solids()]

            def common(a, b):
                total = 0.0
                for x in a:
                    for y in b:
                        p, q = x.BoundingBox(), y.BoundingBox()
                        if (p.xmin > q.xmax or q.xmin > p.xmax or p.ymin > q.ymax or q.ymin > p.ymax
                                or p.zmin > q.zmax or q.zmin > p.zmax):
                            continue
                        total += sum(s.Volume() for s in x.intersect(y).Solids())
                return total

            if not (isinstance(named, dict) and named):
                return []
            mine = [(str(k), bodies(v)) for k, v in list(named.items())[:20]]
            real = [(str(k), bodies(v)) for k, v in list(refs.items())[:4]]
            found = [f"{k} traverse l'objet reel {n} ({c:.1f} mm3)" for k, a in mine for n, b in real if (c := common(a, b)) > 1]
            found += [f"{k} et {n} se chevauchent ({c:.1f} mm3)"
                      for i, (k, a) in enumerate(mine) for n, b in mine[i + 1:] if (c := common(a, b)) > 1]
            return found

        try:
            clashes = overlaps()
        except Exception:  # noqa: BLE001 - a check that fails never loses a built part
            clashes = []
        print(json.dumps({
            "ok": True, "overlaps": clashes, "volume": round(vol, 2),
            "bbox": [round(bb.xlen, 2), round(bb.ylen, 2), round(bb.zlen, 2)],
            "solids": len(comp.Solids()), "parts": parts, "illus": illus,
        }))
    except BaseException as e:  # noqa: BLE001 - everything goes back to the AI as text
        print(json.dumps({"ok": False, "error": f"{type(e).__name__}: {str(e)[:400]}"}))


if __name__ == "__main__":
    main()
