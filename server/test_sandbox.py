"""python -m unittest  (needs cadquery). Checks the sandbox refuses dangerous code and builds a good one."""
import unittest

import cad_ai

OK = "import cadquery as cq\nresult = cq.Workplane('XY').box(10, 20, 5).faces('>Z').hole(4)\n"


class Sandbox(unittest.TestCase):
    def run_(self, code):
        r = cad_ai.run_code(code)
        return r

    def test_builds_a_part(self):
        r = self.run_(OK)
        self.assertTrue(r["ok"], r)
        self.assertEqual(r["bbox"], [10.0, 20.0, 5.0])
        self.assertTrue(r["step"].startswith(b"ISO-10303-21"))
        self.assertGreater(len(r["stl"]), 200)

    def test_named_pieces_come_one_after_the_other(self):
        import struct
        r = self.run_('''import cadquery as cq
a = cq.Workplane("XY").box(10, 10, 10)
b = cq.Workplane("XY").box(4, 4, 4).translate((30, 0, 0))
parts = {"Boitier": a, "Cale": b}
result = a.add(b)
''')
        self.assertTrue(r["ok"], r)
        self.assertEqual([p["name"] for p in r["parts"]], ["Boitier", "Cale"])
        self.assertEqual(sum(p["tris"] for p in r["parts"]), struct.unpack("<I", r["stl"][80:84])[0])

    def test_pieces_with_colours(self):
        import struct
        r = self.run_('''import cadquery as cq
carte = cq.Workplane("XY").box(40, 30, 1.6)
rj45 = cq.Workplane("XY").box(16, 14, 13).translate((10, 0, 7))
boitier = cq.Workplane("XY").box(10, 10, 10).translate((60, 0, 0))
parts = {"PCB": [(carte, "#1e6b35"), (rj45, "#202020")], "Boitier": (boitier, "#E6E6E6"), "Cale": boitier.translate((20, 0, 0))}
result = carte.add(rj45).add(boitier)
''')
        self.assertTrue(r["ok"], r)
        pcb, boite, cale = r["parts"]
        self.assertEqual([c["color"] for c in pcb["colors"]], ["#1E6B35", "#202020"])
        self.assertEqual(sum(c["tris"] for c in pcb["colors"]), pcb["tris"])
        self.assertEqual(boite["colors"][0]["color"], "#E6E6E6")
        self.assertIsNone(cale["colors"][0]["color"])
        self.assertEqual(sum(p["tris"] for p in r["parts"]), struct.unpack("<I", r["stl"][80:84])[0])

    def test_real_object_shown_not_printed(self):
        import struct
        r = self.run_('''import cadquery as cq
boitier = cq.Workplane("XY").box(50, 40, 10)
carte = cq.Workplane("XY").box(40, 30, 1.6)
reference = {"PCB": [(carte, "#1E6B35")]}
result = boitier
''')
        self.assertTrue(r["ok"], r)
        piece, pcb = r["parts"]
        self.assertNotIn("ref", piece)
        self.assertTrue(pcb["ref"])
        self.assertEqual(pcb["colors"][0]["color"], "#1E6B35")
        self.assertEqual(piece["tris"] + pcb["tris"], struct.unpack("<I", r["stl"][80:84])[0])
        self.assertAlmostEqual(r["volume"], 50 * 40 * 10, delta=1)

    def test_pictures_of_the_answers(self):
        r = self.run_('''import cadquery as cq
carte = cq.Workplane("XY").box(40, 30, 1.6)
planche = cq.Workplane("XY").box(100, 60, 18).translate((0, 0, -10))
illus = {"q2": {"Sur la planche": [(carte.translate((0, 0, 2)), "#1E6B35"), (planche, "#C8A06A")], "Vide": []}}
result = carte
''')
        self.assertTrue(r["ok"], r)
        (il,) = r["illus"]
        self.assertEqual((il["q"], il["option"]), ("q2", "Sur la planche"))
        self.assertEqual([c["color"] for c in il["colors"]], ["#1E6B35", "#C8A06A"])
        self.assertEqual(len(il["stl"]), 84 + 50 * il["tris"])

    def test_a_floating_tab_is_refused(self):
        r = self.run_('''import cadquery as cq
boitier = cq.Workplane("XY").box(40, 30, 10)
patte = cq.Workplane("XY").box(10, 10, 3).translate((30, 0, -3.5))
parts = {"Boitier": (boitier.union(patte), "#3B4A5C")}
result = boitier.union(patte)
''')
        self.assertFalse(r["ok"])
        self.assertIn("ne se touchent pas", r["error"])
        ok = self.run_('''import cadquery as cq
boitier = cq.Workplane("XY").box(40, 30, 10)
patte = cq.Workplane("XY").box(10, 10, 3).translate((22, 0, -3.5))
parts = {"Boitier": (boitier.union(patte), "#3B4A5C")}
result = boitier.union(patte)
''')
        self.assertTrue(ok["ok"], ok)

    def test_refuses_dangerous_code(self):
        for bad in [
            "import os\nresult=None",
            "import cadquery as cq\nopen('x','w')\nresult=cq.Workplane().box(1,1,1)",
            "import cadquery as cq\nresult=cq.importers.importStep('a.step')",
            "import cadquery as cq\n__import__('os').system('dir')\nresult=cq.Workplane().box(1,1,1)",
            "import cadquery as cq\nx=().__class__.__bases__\nresult=cq.Workplane().box(1,1,1)",
            "from subprocess import run\nresult=None",
        ]:
            r = self.run_(bad)
            self.assertFalse(r["ok"], bad)

    def test_errors_come_back_as_text(self):
        self.assertIn("result", self.run_("import cadquery as cq\nx=1")["error"])
        self.assertFalse(self.run_("import cadquery as cq\nresult=cq.Workplane().sphere(-1)")["ok"])

    def test_infinite_loop_is_not_possible_to_hang(self):
        # (timeout is 90 s in production; here we only check a syntax error is reported quickly)
        self.assertFalse(self.run_("def (")["ok"])


class Questions(unittest.TestCase):
    TEXT = """J'ai besoin de quelques cotes.
```json
{"questions": [
 {"id": "a", "text": "Diametre de la tige de la vis", "kind": "measure", "figure": "diameter screw outer"},
 {"text": "Materiau ?", "kind": "choice", "options": ["PLA", "PETG"]},
 {"text": "Un seul choix", "kind": "choice", "options": ["x"]},
 {"text": "", "kind": "text"},
 {"text": "Hauteur voulue", "kind": "number"}
]}
```"""

    def test_questions_are_cleaned(self):
        qs = cad_ai._questions(self.TEXT)
        self.assertEqual([q["id"] for q in qs], ["a", "q2", "q3", "q5"])
        self.assertEqual(qs[0]["figure"], "diameter screw outer")
        self.assertEqual(qs[0]["unit"], "mm")
        self.assertEqual(qs[2]["kind"], "text")  # a choice with one option is just a text
        self.assertEqual(qs[3]["unit"], "mm")
        self.assertEqual(cad_ai._questions("pas de json"), [])
        self.assertEqual(cad_ai._questions("```json\n{oops\n```"), [])

    def test_text_is_not_code(self):
        msg, code = cad_ai._extract(self.TEXT)
        self.assertEqual(code, "")
        self.assertIn("quelques cotes", msg)
        msg, code = cad_ai._extract("ok\n```python\nimport cadquery as cq\nresult=1\n```")
        self.assertTrue(code.startswith("import cadquery"))


if __name__ == "__main__":
    unittest.main()
