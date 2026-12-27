"""Check that the optional C4 example keeps verdicts and ownership separate."""

import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest


ROOT = Path(__file__).resolve().parents[1]
EXAMPLE = ROOT / "examples/system-completeness"


class Architecture(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.example = shutil.copytree(EXAMPLE, Path(tmp.name) / "service")
        self.map = self.example / "architecture.json"
        self.primary = self.decision("broken", 2)

    def decision(self, name, code):
        cmd = [ROOT / "scripts/axiom", "evaluate", "--format", "json", "--input", EXAMPLE / "service.axl"]
        if name != "missing":
            cmd.extend(["--blob", f"model={EXAMPLE / name}.json"])
        run = subprocess.run(cmd, capture_output=True, text=True)
        self.assertEqual(run.returncode, code, run.stderr)
        path = self.example / f"{name}-decision.json"
        path.write_text(run.stdout, encoding="utf-8")
        return path

    def project(self, *args, error=None):
        cmd = [sys.executable, "-I", self.example / "architecture.py", self.primary, *args]
        run = subprocess.run(cmd, capture_output=True, text=True)
        self.assertEqual(run.returncode, 2 if error else 0, run.stderr)
        if error:
            self.assertIn(error, run.stderr)
            self.assertFalse(run.stdout)
        return run.stdout

    def test_preserve_runs_and_route_mismatch_to_requirements(self):
        paths = [self.primary, self.decision("good", 0), self.decision("missing", 3)]
        obj = json.loads(self.project(*paths[1:]))
        self.assertIs(obj["advisory"], True)
        self.assertEqual(len(obj["runs"]), 3)
        for path, run in zip(paths, obj["runs"]):
            decision = json.loads(path.read_text())
            self.assertEqual(run["decision/id"], decision["decision/id"])
            self.assertEqual(run["verdict"], decision["verdict"])
            self.assertEqual(run["report"], decision["obligations"][0]["obligation/report"])
        report = obj["runs"][0]["report"]
        self.assertEqual(report["counterexample"]["input"], "promote")
        op = obj["operations"]["promote"]
        self.assertEqual((op["owner"], op["symbol"]), ("Recovery controller", "recovery"))
        self.assertRegex(op["source"], r"simulator\.py:L\d+-L\d+$")
        self.assertIn(["waiting", "promote", "promoted", "transferred"], op["rules"])
        # newWrite was never executed in either path. It is still in both contracts.
        self.assertEqual(len(report["requirements"][1]["steps"]), 3)
        for action in ("promote", "newWrite"):
            self.assertEqual(obj["operations"][action]["requirements"], ["failover", "stale-write"])

    def test_reject_ambiguous_missing_and_stale_ownership(self):
        spec = self.map.read_text()
        for before, after, msg in (
            (', "promote"', '', "missing owner"),
            ('"oldWrite"', '"promote", "oldWrite"', "ambiguous ownership"),
            ('"oldWrite"', '"write", "oldWrite"', "unknown operation"),
            ('"write_guard"', '"renamed"', "expected one top-level function"),
            ('"Write guard"', '"Recovery controller"', "duplicate or empty component"),
        ):
            with self.subTest(after=after):
                self.map.write_text(spec.replace(before, after))
                self.project(error=msg)

    def test_define_system_before_source_exists(self):
        candidate = self.primary
        self.primary = self.decision("missing", 3)
        spec = json.loads(self.map.read_text())
        for component in spec["components"]:
            del component["symbol"]
        self.map.write_text(json.dumps(spec))
        src = self.example / "simulator.py"
        src.rename(self.example / "no-implementation-yet.txt")
        obj = json.loads(self.project())
        self.assertFalse(obj["sources"])
        self.assertEqual(obj["operations"]["promote"]["owner"], "Recovery controller")
        self.assertIsNone(obj["operations"]["promote"]["source"])
        self.assertEqual(obj["runs"][0]["verdict"], "defer")
        self.assertTrue(all(not r["steps"] for r in obj["runs"][0]["report"]["requirements"]))
        self.assertIn("Planned rule", self.project("--format", "html"))
        self.project(candidate, error="simulator.py")

    def test_reject_cross_contract_and_misidentified_traces(self):
        path = self.decision("good", 0)
        text = path.read_text()
        decision = json.loads(text)
        decision["contract/digest"] = "different"
        path.write_text(json.dumps(decision))
        self.project(path, error="same contract")
        decision = json.loads(text)
        decision["obligations"][0]["obligation/report"]["requirements"].reverse()
        path.write_text(json.dumps(decision))
        self.project(path, error="requirements do not match")

    def test_source_is_read_as_data_and_html_escapes_labels(self):
        payload = "</script><script>alert(1)</script>"
        src = self.example / "simulator.py"
        src.write_text("raise RuntimeError('do not execute')\n" +
                       src.read_text().replace("Crash the old owner", payload))
        html = self.project("--format", "html")
        self.assertNotIn(payload, html)
        data = re.search(r'<script type="application/json" id="data">(.*?)</script>', html, re.S)
        self.assertIsNotNone(data)
        self.assertIn(payload, json.loads(data.group(1))["sources"]["recovery"])
        self.assertNotIn(".innerHTML", html)


if __name__ == "__main__":
    unittest.main()
