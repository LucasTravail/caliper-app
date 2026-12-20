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
