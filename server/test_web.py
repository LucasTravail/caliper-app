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

    @unittest.skipUnless(__import__("bambu_slicer").available(), "Bambu Studio absent")
    def test_bambu_slicing(self):
        stl = base64.b64decode(self.c.post("/run", json={"code": CODE}, headers=H).json()["stl_b64"])
        f = self.c.get("/slicer/filaments", params={"model": "p1s", "nozzle": 0.4}, headers=H).json()
        ids = {x["id"] for x in f["filaments"]}
        self.assertIn("GFA00", ids)
        self.assertEqual(f["filaments"][0]["vendor"], "Bambu Lab")
        self.assertTrue(any(x["vendor"] == "Generic" for x in f["filaments"]))
        body = {"model": "p1s", "parts": [{"name": "plaque", "stl_b64": base64.b64encode(stl).decode()}],
                "info_idx": "GFA00", "type": "PLA", "colour": "FF0000FF", "walls": 3, "infill": 20}
        r = self.c.post("/slice", json=body, headers=H)
        self.assertEqual(r.status_code, 200, r.text)
        j = r.json()
        self.assertEqual(j["filament"]["name"], "Bambu PLA Basic @BBL P1S 0.4 nozzle")
        self.assertEqual(j["model_id"], "C12")
        self.assertGreater(j["time_s"], 0)
        self.assertGreater(j["grams"], 0)
        import io, zipfile
        z = zipfile.ZipFile(io.BytesIO(base64.b64decode(j["file_b64"])))
        info = z.read("Metadata/slice_info.config").decode()
        self.assertIn('value="C12"', info)
        self.assertIn('tray_info_idx="GFA00"', info)
        self.assertIn("Metadata/plate_1.gcode", z.namelist())
        # the picture of the part drawn by the phone is where the printer shows it
        png = b"\x89PNG\r\n\x1a\n" + b"x" * 50
        j2 = self.c.post("/slice", json={**body, "thumb_b64": base64.b64encode(png).decode()}, headers=H).json()
        z2 = zipfile.ZipFile(io.BytesIO(base64.b64decode(j2["file_b64"])))
        self.assertEqual(z2.read("Metadata/plate_1.png"), png)
        self.assertEqual(z2.read("Metadata/plate_1_small.png"), png)
        self.assertEqual(len([n for n in z2.namelist() if n == "Metadata/plate_1.png"]), 1)
        # an unknown spool falls back on the Generic profile of its type
        body.update(info_idx="ZZZ", type="PETG")
        self.assertEqual(self.c.post("/slice", json=body, headers=H).json()["filament"]["name"], "Generic PETG")
        self.assertEqual(self.c.post("/slice", json={**body, "model": "zz"}, headers=H).status_code, 400)
        # a full infill on a 0.8 nozzle (the "grid" pattern of the profiles refuses 100 %)
        full = {**body, "info_idx": "GFA00", "type": "PLA", "nozzle": 0.8, "layer": 0.4, "walls": 4, "infill": 100}
        self.assertEqual(self.c.post("/slice", json=full, headers=H).status_code, 200)


if __name__ == "__main__":
    unittest.main()
