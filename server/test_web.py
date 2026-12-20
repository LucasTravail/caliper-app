"""python -m unittest test_web : the web page's endpoints (no AI call)."""
import base64
import os
import tempfile
import unittest
from pathlib import Path

os.environ["CAD_TOKENS"] = "tok"
from fastapi.testclient import TestClient  # noqa: E402

import app as appmod  # noqa: E402

H = {"Authorization": "Bearer tok"}
CODE = "import cadquery as cq\nresult = cq.Workplane('XY').box(20, 10, 5).faces('>Z').hole(3)\n"


class Web(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        appmod.PROJECTS = Path(self.tmp.name)
        self.c = TestClient(appmod.app)

    def tearDown(self):
        self.tmp.cleanup()

    def test_page_and_files_are_served(self):
        r = self.c.get("/")
        self.assertEqual(r.status_code, 200)
        self.assertIn("CAO par IA", r.text)
        self.assertEqual(self.c.get("/static/app.js").status_code, 200)
        self.assertEqual(self.c.get("/static/three/three.module.js").status_code, 200)

    def test_needs_a_token(self):
        self.assertEqual(self.c.get("/projects").status_code, 401)
        self.assertEqual(self.c.post("/run", json={"code": CODE}).status_code, 401)
        self.assertEqual(self.c.get("/projects", headers={"Authorization": "Bearer nope"}).status_code, 401)
        self.assertEqual(self.c.get("/projects", headers=H).status_code, 200)

    def test_run_builds_the_code_and_reports_errors(self):
        r = self.c.post("/run", json={"code": CODE}, headers=H)
        self.assertEqual(r.status_code, 200, r.text)
        j = r.json()
        self.assertEqual(j["bbox"], [20.0, 10.0, 5.0])
        self.assertTrue(base64.b64decode(j["step_b64"]).startswith(b"ISO-10303-21"))
        bad = self.c.post("/run", json={"code": "import os\nresult = 1"}, headers=H)
        self.assertEqual(bad.status_code, 422)
        self.assertIn("import interdit", bad.json()["detail"])

    def test_projects_are_kept(self):
        j = self.c.post("/run", json={"code": CODE}, headers=H).json()
        body = {"name": "Plaque", "history": [{"role": "user", "content": "x"}], "log": [{"u": True, "t": "x", "p": 0}],
                "code": CODE, "stl_b64": j["stl_b64"], "step_b64": j["step_b64"]}
        self.assertEqual(self.c.put("/projects/abc_1", json=body, headers=H).status_code, 200)
        lst = self.c.get("/projects", headers=H).json()
        self.assertEqual([p["name"] for p in lst], ["Plaque"])
        got = self.c.get("/projects/abc_1", headers=H).json()
        self.assertEqual(got["code"], CODE)
        self.assertEqual(got["stl_b64"], j["stl_b64"])
        self.assertEqual(self.c.delete("/projects/abc_1", headers=H).status_code, 200)
        self.assertEqual(self.c.get("/projects/abc_1", headers=H).status_code, 404)

    def test_bad_project_ids_are_refused(self):
        for pid in ["..%2Fx", "a b", "x" * 60]:
            r = self.c.get("/projects/" + pid, headers=H)
            self.assertIn(r.status_code, (400, 404), pid)


if __name__ == "__main__":
    unittest.main()
