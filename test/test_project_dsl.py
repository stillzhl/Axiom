"""Exercise the generated AXL file as a project would, with and without Z3."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest


ROOT = Path(__file__).resolve().parents[1]
AXIOM = ROOT / "scripts/axiom"
PROBE = ROOT / "examples/project-dsl/observe.py"
Z3 = os.environ.get("AXIOM_Z3_BIN") or shutil.which("z3")


def obligation(report, name):
    return next(o for o in report["obligations"] if o["obligation/id"] == name)


class ProjectDSL(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.source = subprocess.check_output(
            [AXIOM, "scaffold", "--template", "project-dsl", "--project-id", "synth-pool"],
            text=True,
        )
        cls.rows = json.loads(subprocess.check_output([sys.executable, "-I", PROBE]))
        cls.buggy = json.loads(subprocess.check_output([sys.executable, "-I", PROBE, "--buggy"]))
        if Z3:
            version = subprocess.check_output([Z3, "--version"], text=True).split()[2]
            cls.pinned = ["--z3", Z3, "--require-z3-version", version]

    def check(self, code, rows=None, *, source=None, solver=(), gate=False,
              markdown=False, action="evaluate"):
        with TemporaryDirectory() as work:
            model = Path(work) / "pool.axl"
            model.write_text(source or self.source, encoding="utf-8")
            command = ["agent-gate", "--protocol", "claude-stop-hook"] if gate else [action]
            fmt = "markdown" if markdown else "json"
            args = [AXIOM, *command, "--input", model, "--format", fmt, *solver]
            if rows is not None:
                data = Path(work) / "observed steps.json"
                data.write_text(json.dumps(rows), encoding="utf-8")
                args.extend(["--blob", f"observations={data}"])
            p = subprocess.run(args, cwd=work, capture_output=True, text=True)
            self.assertEqual(p.returncode, code, (p.stdout, p.stderr))
            if markdown:
                return p.stdout
            if code != 4:
                return json.loads(p.stdout)

    def test_missing_or_partial_evidence(self):
        for rows in (None, [], self.rows[:-1], self.rows):
            report = self.check(3, rows)
            self.assertEqual(report["project/id"], "synth-pool")
            self.assertEqual(obligation(report, "model")["obligation/reason"], "missing-evidence")
            table = obligation(report, "implementation")["obligation/report"]
            self.assertEqual((table["observed"], table["expected"]), (len(rows or []), 6))

    def test_wrong_step_outranks_missing_evidence(self):
        broken = self.check(2, self.buggy[:-1])
        witness = obligation(broken, "implementation")["obligation/counterexamples"][0]
        self.assertEqual(witness["witness"], {"op": "start", "limit": 2, "active": 2, "next": 3})
        good = self.check(3, self.rows)
        self.assertEqual(broken["contract/digest"], good["contract/digest"])
        self.assertNotEqual(broken["decision/id"], good["decision/id"])
        # Even a safe no-op must be rejected when the model requires a start.
        self.check(2, [["start", 2, 0, 0]])

    def test_invalid_rows_and_models(self):
        for rows in ({"passed": True}, [["start", 2]], self.rows[:1] * 2,
                     [["other", 2, 0, 1]], [["start", 2, 0, True]]):
            with self.subTest(rows=rows):
                self.check(4, rows)
        for term in ('(reserve "start" 0)', '(reserve "finish" 1)'):
            self.check(4, source=self.source.replace('(reserve "start" 1)', term))

    def test_project_can_define_a_reset_operation(self):
        source = self.source.replace('"synth-pool"', '"synth-retry"')
        source = source[:source.index("(def operations")] + """
(defn failure [] (reserve "failure" 1))
(defn success [] {:op "success" :step [:= :next 0]})
(def operations [(failure) (success)])
""" + source[source.index(";;; Harness machinery"):]
        rows = [["failure", 2, i, min(i + 1, 2)] for i in range(3)]
        rows += [["success", 2, i, 0] for i in range(3)]
        report = self.check(3, rows, source=source)
        self.assertEqual(report["project/id"], "synth-retry")
        self.assertEqual(obligation(report, "implementation")["obligation/reason"], "relation-complete")
        # A decrement is within bounds but violates the project's reset rule.
        rows[-1][-1] = 1
        wrong = self.check(2, rows, source=source)
        self.assertEqual(obligation(wrong, "implementation")["obligation/reason"], "relation-violation")

    def test_read_claims_without_a_solver_or_observations(self):
        review = self.check(3, markdown=True)
        self.assertIn("**DEFER**", review)
        self.assertIn("if (active + 1) ≤ limit then next = (active + 1) else next = active", review)
        self.assertIn("**Must always hold** `next ≥ 0 and next ≤ limit`", review)
        self.assertIn("**Must be possible** `next ≠ active`", review)
        self.assertIn("**Unchecked.", review)
        self.assertNotIn("**Proved.", review)
        self.assertIn("0 of 6 rows", review)
        changed = self.source.replace("(within-limit :next)", "[:< :next :limit]")
        self.assertIn("**Must always hold** `next < limit`",
                      self.check(3, source=changed, markdown=True))

    def test_review_distinguishes_bad_observations_and_invalid_data(self):
        review = self.check(2, self.buggy, markdown=True)
        self.assertIn("**DENY**", review)
        self.assertIn('active = 2, limit = 2, next = 3, op = "start"', review)
        self.assertIn(self.check(2, self.buggy)["decision/id"], review)
        self.assertNotIn("**Disproved.", review)
        invalid = self.check(4, [["start", 2]], markdown=True)
        self.assertIn("Review unavailable", invalid)
        self.assertIn("Review unavailable", self.check(4, markdown=True, gate=True))
        self.check(4, source=self.source.replace(":otherwise", ":otherwize", 1))

    def test_markdown_cannot_manufacture_a_result(self):
        source = '(error "payload ` | \\n# FORGED")'
        report = self.check(4, source=source, markdown=True)
        self.assertNotIn("\n# FORGED", report)
        self.assertIn(r"\u0060", report)
        self.assertIn(r"\u007C", report)
        # Only a truly complementary guard may be rewritten as if/then/else.
        source = self.source.replace("[:not enabled]", "[:> :active 0]")
        review = self.check(3, source=source, markdown=True)
        self.assertIn(" or ", review)
        self.assertNotIn(" else ", review)

    @unittest.skipUnless(Z3, "requires live Z3")
    def test_live_review_matches_json_including_phase_digests(self):
        for status, rows in ((0, self.rows), (2, self.buggy), (3, self.rows[:-1])):
            report = self.check(status, rows, solver=self.pinned)
            md = self.check(status, rows, solver=self.pinned, markdown=True)
            self.assertIn(report["decision/id"], md)
            self.assertIn(report["contract/digest"], md)
            self.assertIn(f"**{report['verdict'].upper()}**", md)
            self.assertEqual(md.count("**Proved."), 2)
            self.assertEqual(md.count("**One possible case**"), 2)
            for claim in obligation(report, "model")["obligation/report"]["declarations"]:
                for phase in claim["phases"]:
                    self.assertIn(phase["script-digest"], md)
        unpinned = self.check(3, self.rows, solver=["--z3", Z3], markdown=True)
        self.assertIn("unpinned-solver", unpinned)
        self.assertNotIn("**Proved.", unpinned)
        mismatch = self.check(5, self.rows, solver=[*self.pinned[:-1], "0.0.0"], markdown=True)
        self.assertIn("Review unavailable", mismatch)

    @unittest.skipUnless(Z3, "requires live Z3")
    def test_standalone_proofs_controls_and_vacuity(self):
        suite = """(defformal-suite "synth-controls" :declarations
          [(defproof "synth-bounds" :sorts {:x :int} :premise [:> :x 0] :conclusion [:>= :x 1])
           (defmutant "synth-control" :sorts {:x :int} :premise [:> :x 0] :conclusion [:> :x 1])])"""
        args = dict(action="prove", source=suite, solver=self.pinned)
        md = self.check(0, markdown=True, **args)
        self.assertIn(self.check(0, **args)["digest"], md)
        self.assertEqual(md.count("**Proved."), 1)
        self.assertIn("**Control passed.", md)
        args["source"] = '(defproof "synth-empty" :sorts {} :premise false :conclusion true)'
        md = self.check(2, markdown=True, **args)
        self.assertIn("assumptions have no solution", md)
        self.assertNotIn("**Proved.", md)

    @unittest.skipUnless(Z3, "requires live Z3")
    def test_agent_needs_both_checks_and_a_pin(self):
        unpinned = self.check(3, self.rows, solver=["--z3", Z3])
        self.assertEqual(obligation(unpinned, "model")["obligation/reason"], "unpinned-solver")
        for code, rows in ((0, self.rows), (2, self.buggy), (3, self.rows[:-1])):
            result = self.check(code, rows, solver=self.pinned, gate=True)
            self.assertEqual(result["decision"], "approve" if code == 0 else "block")

    @unittest.skipUnless(Z3, "requires live Z3")
    def test_bad_guard_and_unreachable_operation(self):
        for guard, reason in (("[:<= :active :limit]", "counterexample-found"),
                              ("false", "unreachable-witness")):
            source = self.source.replace("[:<= [:+ :active slots] :limit]", guard)
            report = self.check(2, source=source, solver=self.pinned)
            self.assertEqual(obligation(report, "model")["obligation/reason"], reason)
            review = self.check(2, source=source, solver=self.pinned, markdown=True)
            if reason == "counterexample-found":
                self.assertIn("**Counterexample**", review)
                self.assertIn("**Disproved.", review)
            else:
                self.assertIn("**Unreachable.", review)

    @unittest.skipUnless(Z3, "requires live Z3")
    def test_new_operation_extends_both_checks(self):
        source = self.source.replace('(release "finish" 1)',
                                     '(release "finish" 1) (reserve "pair" 2)')
        partial = self.check(3, self.rows, source=source, solver=self.pinned)
        table = obligation(partial, "implementation")["obligation/report"]
        self.assertEqual((table["observed"], table["expected"]), (6, 9))
        pairs = [["pair", 2, 0, 2], ["pair", 2, 1, 1], ["pair", 2, 2, 2]]
        full = self.check(0, self.rows + pairs, source=source, solver=self.pinned)
        proofs = obligation(full, "model")["obligation/report"]["declarations"]
        self.assertEqual(len(proofs), 6)
        self.assertIn(("pair-bounds", "proved"), [(d["id"], d["reason"]) for d in proofs])


if __name__ == "__main__":
    unittest.main()
