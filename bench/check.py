"""Geometry checks on a finished part: overlaps with the real object and between printed pieces, loose bodies.
Usage: python check.py VERSION_DIR CODE.py  -> one JSON line. Runs in a process with no secret, like runner.py."""
import json
import sys


def main() -> None:
    sys.path.insert(0, sys.argv[1])
    import cadquery as cq
    import runner

    code = open(sys.argv[2], encoding="utf-8").read()
    runner.check(code)
    ns: dict = {}
    exec(compile(code, "piece.py", "exec"), ns)

    def solids(v):
        if isinstance(v, tuple) and len(v) == 2 and isinstance(v[1], str):
            v = v[0]
        if isinstance(v, (list, tuple)):
            return [s for x in v for s in solids(x)]
        if isinstance(v, cq.Assembly):
            v = v.toCompound()
        vals = v.vals() if hasattr(v, "vals") else [v]
        return [s for x in vals if hasattr(x, "Solids") for s in x.Solids()]

    parts = ns.get("parts") if isinstance(ns.get("parts"), dict) else {"Piece": ns["result"]}
    refs = ns.get("reference") if isinstance(ns.get("reference"), dict) else {}
    mine = {k: solids(v) for k, v in parts.items()}
    real = [s for v in refs.values() for s in solids(v)]

    def overlap(a, b):
        total = 0.0
        for x in a:
            for y in b:
                p, q = x.BoundingBox(), y.BoundingBox()
                if (p.xmin > q.xmax or q.xmin > p.xmax or p.ymin > q.ymax or q.ymin > p.ymax
                        or p.zmin > q.zmax or q.zmin > p.zmax):
                    continue
                total += sum(s.Volume() for s in x.intersect(y).Solids())
        return round(total, 1)

    names = list(mine)
    print(json.dumps({
        "with_object": {k: v for k in names if real and (v := overlap(mine[k], real)) > 1},
        "between_parts": {f"{a} / {b}": v for i, a in enumerate(names) for b in names[i + 1:]
                          if (v := overlap(mine[a], mine[b])) > 1},
        "has_object": bool(real),
    }))


if __name__ == "__main__":
    main()
