"""python -m unittest test_versions : the versions of the AI ("Vernier"), without calling it."""
import os
import unittest

os.environ.setdefault("CAD_TOKENS", "tok")
from fastapi.testclient import TestClient  # noqa: E402

import ai_versions  # noqa: E402
import app as appmod  # noqa: E402
import cad_ai  # noqa: E402


class Versions(unittest.TestCase):
    def test_listing(self):
        v = ai_versions.listing()
        self.assertEqual(v["name"], "Vernier")
        ids = [x["id"] for x in v["versions"]]
        self.assertIn(v["current"], ids)
        self.assertEqual(len(ids), len(set(ids)))
        self.assertEqual([x["current"] for x in v["versions"]].count(True), 1)
        self.assertEqual(ai_versions.label("0.1"), "Vernier 0.1")

    def test_each_version_loads_on_its_own(self):
        seen = set()
        for x in ai_versions.registry()["versions"]:
            vid, mod = ai_versions.engine(x["id"])
            self.assertEqual(vid, x["id"])
            self.assertTrue(callable(mod.design))
            seen.add(open(mod.__file__, encoding="utf-8").read())
            # an old version builds with its own runner
            self.assertTrue(mod.run_code("import cadquery as cq\nresult = cq.Workplane().box(5, 5, 5)\n")["ok"])
        self.assertEqual(len(seen), len(ai_versions.registry()["versions"]), "two versions have the same code")
        self.assertIs(ai_versions.engine(None)[1], cad_ai)

    def test_unknown_version(self):
        with self.assertRaises(ValueError):
            ai_versions.engine("9.9")

    def test_web(self):
        c = TestClient(appmod.app)
        self.assertEqual(c.get("/ai/versions").status_code, 401)
        r = c.get("/ai/versions", headers={"Authorization": "Bearer tok"})
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json()["name"], "Vernier")
        self.assertIn("Vernier", c.get("/health").json()["ai"])


if __name__ == "__main__":
    unittest.main()
