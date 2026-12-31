"""End-to-end checks for reviewed contracts, input planning and concrete runs."""

from copy import deepcopy
from itertools import product
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest


ROOT = Path(__file__).resolve().parents[1]
AXIOM = ROOT / "scripts/axiom"
EXAMPLE = ROOT / "examples/history-checks"
SOURCE = (EXAMPLE / "pass.axl").read_text()
OTHER = "sha256:" + "f" * 64


def report(decision, kind="history-suite"):
    return next(o["obligation/report"] for o in decision["obligations"]
                if o["obligation/kind"] == kind)


def transform(expr):
    # Inject events after lowering, without changing the declared contract.
    return SOURCE.replace("(history-gate ", "(def gate (history-gate ") + ")\n" + expr


class Histories(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        with TemporaryDirectory() as tmp:
            path = Path(tmp) / "measurements"
            raw = subprocess.check_output([sys.executable, "-I", EXAMPLE / "run.py", "--out", path])
            cls.baseline = json.loads(raw)
            cls.blobs = {p.stem: json.loads(p.read_text()) for p in path.glob("*.json")}
            cls.blobs["review"] = json.loads((EXAMPLE / "review.json").read_text())

    def check(self, code, blobs=None, *, source=SOURCE, command="evaluate", fmt="json", extra=()):
        with TemporaryDirectory() as tmp:
            module = Path(tmp) / "input.axl"
            module.write_text(source)
            args = [AXIOM, command, "--input", module, "--format", fmt, *extra]
            for name, data in (blobs or {}).items():
                path = Path(tmp) / (name + ".json")
                path.write_text(json.dumps(data) + "\n")
                args.extend(["--blob", f"{name}={path}"])
            run = subprocess.run(args, cwd=tmp, capture_output=True, text=True, timeout=60)
            self.assertEqual(run.returncode, code, (run.stdout[:1200], run.stderr))
            return json.loads(run.stdout) if fmt == "json" else run.stdout

    def test_catalog_and_plan(self):
        catalog = json.loads(subprocess.check_output([AXIOM, "lang-spec", "--format", "json"]))
        self.assertIn("history-gate", [m["name"] for m in catalog["dsl-macros"]])
        self.assertEqual(catalog["limits"]["max-history-steps"], 2048)
        for n in (1, 2, 3, 5, 7):
            source = SOURCE.replace(":through 2", f":through {n}")
            plan = report(self.check(3, source=source))["plan"]
            alphabet = ["tap", "reload"]
            words = {w for k in range(1, n+1) for w in product(alphabet, repeat=k)}
            words.update([("tap", "reload", "tap"), ("tap", "tap"), ("tap",)*4])
            ordered = sorted(words, key=lambda w: (len(w), list(map(alphabet.index, w))))
            expected = [["candidate", list(w)] for w in ordered]
            self.assertEqual(plan, expected + [["retry-credit", ["tap"]*4]])

    def test_exact_step_budget(self):
        # 1,538 generated steps plus 255 steps each on controls and their healthy twins.
        controls = []
        for n in range(8):
            length = 31 if n == 7 else 32
            word = ["tap"]*n + ["reload"] + ["tap"]*(length - n - 1)
            controls.append('{:id "f%d" :inputs %s :expect ["loaded" "valid"]}' % (n, json.dumps(word)))
        start = SOURCE.split(":through")[0]
        def make():
            return start + ":through 7 :controls [" + " ".join(controls) + "]} *inputs*)"
        self.assertEqual(sum(len(w) for _, w in report(self.check(3, source=make()))["plan"]), 2048)
        controls.append('{:id "extra" :inputs ["tap"] :expect ["rejected" "valid"]}')
        self.check(4, source=make())

    def test_review_precedes_work_and_invalidates_on_change(self):
        receipt = self.blobs["review"]
        wrong = ["another-reviewer", receipt[1]]
        for evidence, reason in [({}, "missing-review"), ({"review": wrong}, "wrong-reviewer"),
                                 ({"review": [receipt[0], OTHER]}, "stale-review")]:
            dec = self.check(3, {**self.blobs, **evidence} if evidence else {})
            self.assertEqual(report(dec, "contract-review")["reason"], reason)
            self.assertFalse(any(t["spec-accepted?"] for t in dec["tasks"]))
            nxt = self.check(0, evidence, command="next")
            self.assertEqual([t["task"] for t in nxt["waiting"]], ["check-system"])
        pinned = {"review": receipt}
        self.assertEqual(self.check(0, pinned, command="next")["waiting"], [])
        self.assertEqual(self.check(3, pinned, command="agent-gate")["next-tasks"], ["check-system"])
        for old, new in ((":through 2", ":through 3"), ("synth-transit", "other"),
                         ("retry-credit", "retry-fault"), ("two-rides-on-one-fare", "twice")):
            dec = self.check(3, self.blobs, source=SOURCE.replace(old, new))
            self.assertEqual(report(dec, "contract-review")["reason"], "stale-review")
            self.assertEqual(report(dec)["reason"], "stale-contract")

    def test_consistent_decisions_and_bounded_reports(self):
        dec = self.check(0, self.blobs)
        self.assertEqual(dec["contract/digest"], self.baseline["contract/digest"])
        self.assertEqual((report(dec)["reason"], report(dec)["detected"]), ("bounded-agreement", 1))
        for command in ("status", "agent-gate", "explain"):
            extra = ("--decision", dec["decision/id"]) if command == "explain" else ()
            got = self.check(0, self.blobs, command=command, extra=extra)
            self.assertEqual(dec["decision/id"], got["decision/id"])
        markdown = self.check(0, self.blobs, fmt="markdown")
        for text in ["Bounded evidence", "9 of 9 runs", "retry-credit", "1 of 1 detected"]:
            self.assertIn(text, markdown)

    def test_real_reader_can_pass_the_table_and_fail_the_gate(self):
        for flag, reason in (("--broken", "history-mismatch"), ("--surviving-control", "control-survived")):
            run = subprocess.run([sys.executable, "-I", EXAMPLE / "run.py", flag], capture_output=True)
            self.assertEqual(run.returncode, 2, run.stderr)
            dec = json.loads(run.stdout)
            self.assertEqual(report(dec, "finite-system")["result"], "allow")
            self.assertEqual(report(dec)["reason"], reason)
            self.assertEqual(report(dec)["counterexample"]["step"], 4)

    def test_wrong_failure_is_not_detection(self):
        for n, column, value in ((0, 2, "loaded"), (3, 0, "valid"), (3, 3, "valid")):
            blobs = deepcopy(self.blobs)
            blobs["runs"][2][-1][1][n][column] = value
            result = report(self.check(2, blobs))
            self.assertEqual((result["reason"], result["detected"]), ("wrong-fault", 0))
            self.assertEqual(result["counterexample"]["step"], n+1)
        blobs = deepcopy(self.blobs)
        blobs["runs"][2].pop(-2)
        result = report(self.check(3, blobs))
        self.assertEqual(result["detected"], 0)
        self.assertEqual(result["controls"][0]["status"], "no-healthy-run")

    def test_mismatch_outranks_missing_and_shortest_prefix_wins(self):
        blobs = deepcopy(self.blobs)
        runs = blobs["runs"][2]
        runs[2][1][1][2] = "admitted"
        runs[-2][1][0][0] = "spent"
        runs.pop(0)
        dec = self.check(2, blobs)
        result = report(dec)
        self.assertTrue(result["missing"])
        self.assertEqual(result["counterexample"]["step"], 1)
        self.assertEqual(len(result["counterexample"]["steps"]), 1)
        agent = self.check(2, blobs, command="agent-gate")
        self.assertEqual(dec["decision/id"], agent["decision/id"])
        self.assertTrue(agent["counterexamples"])
        runs.reverse()
        self.assertEqual(report(self.check(2, blobs)), result)
        self.assertIn("Shortest failing prefix", self.check(2, blobs, fmt="markdown"))

    def test_missing_and_stale(self):
        for missing in self.blobs:
            self.check(3, {k: v for k, v in self.blobs.items() if k != missing})
        blobs = deepcopy(self.blobs)
        blobs["subject"] = OTHER
        self.assertEqual(report(self.check(3, blobs))["reason"], "stale-subject")
        blobs["runs"][2][-1][0] = "old-control-name"
        self.assertEqual(report(self.check(3, blobs))["observed"], 0)
        blobs["runs"][2][-1][1] = []
        self.check(4, blobs)

    def test_observation_boundary(self):
        for injection in (
            '(assoc ev :complete? false)',
            '(assoc ev :payload (assoc (:payload ev) :extra true))',
            '(assoc ev :payload (assoc (:payload ev) :kind (keyword nil "system/review")))',
            '(assoc ev :payload (assoc (:payload ev) :domain :misc))',
            '(assoc ev :payload (assoc (:payload ev) :complete? "yes"))',
        ):
            self.check(4, self.blobs, source=transform(
                '(assoc gate :events (for [ev (:events gate)] ' + injection + '))'))
        for extra in ('(first (:events gate))',
                      '{:type :observation-recorded :kind :system/review :complete? false :payload {}}'):
            self.check(4, self.blobs, source=transform(
                '(assoc gate :events (conj (:events gate) ' + extra + '))'))
        for value in (':claim-asserted', ':evidence-recorded'):
            dec = self.check(3, self.blobs, source=transform(
                '(assoc gate :events (for [ev (:events gate)] (assoc ev :type ' + value + ')))'))
            self.assertEqual(report(dec, "contract-review")["reason"], "missing-review")
        incomplete = transform('''(assoc gate :events (for [ev (:events gate)]
            (assoc ev :payload (assoc (:payload ev) :complete? false))))''')
        self.assertEqual(report(self.check(3, self.blobs, source=incomplete))["reason"],
                         "incomplete-observation")

    def test_invalid_receipts(self):
        for name, data in (("review", [1, OTHER]), ("subject", "not-a-digest"), ("subject", None),
                           ("runs", []), ("runs", [OTHER, OTHER, [False]])):
            self.check(4, {**self.blobs, name: data})
        for row in (["candidate", [["valid", "tap", "rejected", "valid"]]],
                    ["unplanned", [["valid", "tap", "rejected", "valid"]]],
                    ["candidate", [["valid", "undisclosed", "rejected", "valid"]]]):
            blobs = deepcopy(self.blobs)
            blobs["runs"][2].append(row)
            self.check(4, blobs)

    def test_campaign_and_owner_errors(self):
        for old, new in ((":through 2", ":through 0"), (":through 2", ":through 8"),
                         (":through 2", ":through true"), (":through 2", ":through 2 :junk 3"),
                         ("retry-credit", "candidate"), ("synthetic-fare-reviewer", "  "),
                         (':expect ["admitted"', ':expect ["rejected"'),
                         ("must-not-run", "must-run"), (':end "spent"', ':end "valid"')):
            self.check(4, source=SOURCE.replace(old, new), command="validate")

    def test_custom_harness_cannot_override_the_pin_or_promote_a_draft(self):
        for field in ("specs", "tasks"):
            expr = f'(assoc gate :{field} (map (fn [x] (assoc x :id (keyword (:id x)))) (:{field} gate)))'
            self.check(4, source=transform(expr), command="validate")
        for digest in ("malformed", OTHER):
            expr = f'(assoc gate :candidate (assoc (:candidate gate) :contract-digest "{digest}"))'
            self.check(4, self.blobs, source=transform(expr))
        expr = '(assoc gate :candidate (dissoc (:candidate gate) :contract-digest))'
        self.check(0, self.blobs, source=transform(expr))
        pending = transform('(assoc gate :specs [(defspec "system" "r1" :draft)])')
        design = self.check(3, source=pending)
        blobs = deepcopy(self.blobs)
        blobs["review"][1] = blobs["model"][0] = blobs["runs"][0] = design["contract/digest"]
        decision = self.check(3, blobs, source=pending)
        self.assertEqual(report(decision, "contract-review")["result"], "allow")
        self.assertFalse(any(t["spec-accepted?"] for t in decision["tasks"]))
        self.assertEqual(self.check(0, blobs, source=pending, command="next")["waiting"][0]["task"],
                         "check-system")

    def test_escape_markdown(self):
        source = SOURCE.replace("retry-credit", "fault|<b>`").replace("synthetic-fare-reviewer", "r|<img>")
        md = self.check(3, source=source, fmt="markdown")
        self.assertNotIn("<img>", md)
        self.assertNotIn("fault|", md)
        self.assertIn("fault\\u007C", md)


if __name__ == "__main__":
    unittest.main()
