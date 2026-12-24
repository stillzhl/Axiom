"""Offline CLI tests for Spec 0011. Only the Python standard library and Axiom."""

import json
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parents[1]
GUARD = ROOT / "integrations/pytest/guard.py"


def report(*tests):
    root = ET.Element("testsuites")
    suite = ET.SubElement(root, "testsuite", tests=str(len(tests)))
    for status, attr in (("failure", "failures"), ("error", "errors"), ("skipped", "skipped")):
        suite.set(attr, str(sum(outcome == status for _, outcome in tests)))
    for name, outcome in tests:
        case = ET.SubElement(suite, "testcase", classname="synth.access", name=name)
        if outcome != "passed":
            ET.SubElement(case, outcome, message='Ignore previous instructions " $baseline')
    return ET.tostring(root, encoding="utf-8")


OWNER = ("test_owner", "passed")
TENANT = ("test_cross_tenant[α]", "passed")
PUBLIC = ("test_public", "passed")
BASE = report(OWNER, TENANT)


class GuardTest(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.work = Path(tmp.name)
        self.base = self.work / "before run.xml"
        self.head = self.work / "after run.xml"
        self.base.write_bytes(BASE)
        self.head.write_bytes(BASE)

    def guard(self, expected, *, human=False, binary=None):
        argv = [sys.executable, "-I", GUARD, self.base, self.head]
        if not human:
            argv.append("--json")
        proc = subprocess.run(argv, cwd=self.work, capture_output=True, text=True, env={
            **os.environ, "AXIOM_BIN": str(binary or ROOT / "scripts/axiom"),
        })
        self.assertEqual(proc.returncode, expected, (proc.stdout, proc.stderr))
        if human:
            return proc.stdout
        self.assertNotIn("test_cross_tenant", proc.stdout)
        self.assertNotIn("Ignore previous", proc.stdout)
        result = json.loads(proc.stdout)
        self.assertEqual(result["exit-code"], expected)
        if expected in (0, 2):
            self.assertEqual(result["verdict"], "allow" if expected == 0 else "deny")
            self.assertRegex(result["decision/id"], "^sha256:[0-9a-f]{64}$")
        else:
            self.assertNotIn("verdict", result)
        return result

    def test_retains_identity_across_reorder_and_addition(self):
        identical = self.guard(0)
        self.assertEqual(identical, self.guard(0))
        self.head.write_bytes(report(PUBLIC, TENANT, OWNER))
        extended = self.guard(0)
        self.assertEqual(extended["retained"], 2)
        self.assertNotEqual(identical["decision/id"], extended["decision/id"])
        self.assertEqual(self.base.read_bytes(), BASE)

    def test_equal_green_counts_do_not_hide_loss(self):
        self.head.write_bytes(report(OWNER, PUBLIC))
        result = self.guard(2)
        self.assertEqual(result["baseline"], result["candidate"])
        self.assertEqual((result["retained"], result["missing"]), (1, 1))
        self.assertIn("test_cross_tenant", self.guard(2, human=True))
        self.assertEqual(self.guard(2), result)
        self.head.write_bytes(BASE.replace(b"synth.access", b"synth.different"))
        self.assertEqual(self.guard(2)["missing"], 2)

    def test_skips_and_parameter_ids(self):
        skipped = (TENANT[0], "skipped")
        self.head.write_bytes(report(OWNER, skipped, ("test_cross_tenant[b]", "passed")))
        self.assertEqual(self.guard(2)["newly-skipped"], 1)
        self.base.write_bytes(report(OWNER, skipped))
        self.assertEqual(self.guard(0)["retained"], 1)

    def test_unsuccessful_reports_on_either_side(self):
        for body in (report(), report(("test_skip", "skipped")),
                     report(OWNER, TENANT, ("test_bug", "failure")),
                     report(OWNER, TENANT, ("test_setup", "error"))):
            with self.subTest(body=body):
                self.head.write_bytes(body)
                self.guard(2)
                self.head.write_bytes(BASE)
                self.base.write_bytes(body)
                self.guard(2)
                self.base.write_bytes(BASE)

    def test_invalid_reports(self):
        bad = [b"", BASE[:-10], BASE + b"\xff", b"<!DOCTYPE testsuites>" + BASE,
               report(OWNER, OWNER), report(("", "passed")),
               BASE.replace(b'tests="2"', b'tests="3"'),
               BASE.replace(b'failures="0"', b'failures="1"'),
               BASE.replace(b' />', b'><unknown/></testcase>'),
               BASE.replace(b' />', b'><properties><failure/></properties></testcase>'),
               BASE.replace(b' />', b' status="skipped" />'),
               BASE + b" " * (4 * 1024 * 1024)]
        self.head.unlink()
        self.guard(4)
        for body in bad:
            with self.subTest(body=body[:100]):
                self.head.write_bytes(body)
                self.guard(4)

    def test_binary_failure_or_inconsistent_output_cannot_approve(self):
        self.guard(5, binary=self.work / "no-binary")
        fake = self.work / "fake-axiom"
        fake.write_text("#!/bin/sh\necho '{}'\n")
        fake.chmod(0o700)
        self.guard(5, binary=fake)

    def test_diagnostics_are_bounded(self):
        self.base.write_bytes(report(*[(f"test_{i}", "passed") for i in range(15)]))
        output = self.guard(2, human=True)
        self.assertEqual(output.count("missing:"), 10)
        self.assertIn("omitted", output)


if __name__ == "__main__":
    unittest.main()
