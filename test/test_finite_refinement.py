"""Exercise Spec 0017 through the controller, CLI, planner and agent gate."""
from copy import deepcopy
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest


ROOT = Path(__file__).resolve().parents[1]
EXAMPLE = ROOT / "examples/history-checks"
SOURCE = (EXAMPLE / "refined.axl").read_text()
PIN = "sha256:" + "d" * 64


def report(decision, kind="finite-refinement"):
    return next(o["obligation/report"] for o in decision["obligations"]
                if o["obligation/kind"] == kind)


def wrap(expr):
    return SOURCE.replace("(refinement-gate ", "(def gate (refinement-gate ") + ")\n" + expr


class Refinement(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        with TemporaryDirectory() as tmp:
            path = Path(tmp) / "healthy"
            subprocess.run([sys.executable, "-I", EXAMPLE / "run.py", "--refine", "--out", path],
                           check=True, stdout=subprocess.PIPE)
            cls.good = {p.stem: json.loads(p.read_text()) for p in path.glob("*.json")}
            cls.good["review"] = json.loads((EXAMPLE / "refined-review.json").read_text())

    def check(self, code, blobs=None, *, source=SOURCE, command="evaluate", fmt="json"):
        with TemporaryDirectory() as directory:
            path = Path(directory) / "test.axl"
            path.write_text(source)
            args = [ROOT / "scripts/axiom", command, "--input", path, "--format", fmt]
            for name, value in (blobs or {}).items():
                target = path.with_name(name + ".json")
                target.write_text(json.dumps(value))
                args.extend(["--blob", f"{name}={target}"])
            proc = subprocess.run(args, cwd=directory, capture_output=True, text=True, timeout=60)
            self.assertEqual(proc.returncode, code, (proc.stdout[:800], proc.stderr))
            return json.loads(proc.stdout) if fmt == "json" else proc.stdout

    def test_late_bug_beyond_history_plan(self):
        def reader(*flags):
            return subprocess.run([sys.executable, "-I", EXAMPLE / "run.py", "--late", *flags],
                                  capture_output=True, text=True, timeout=60)
        bounded, refined = reader(), reader("--refine")
        self.assertEqual((bounded.returncode, refined.returncode), (0, 2))
        before, after = json.loads(bounded.stdout), json.loads(refined.stdout)
        self.assertEqual(report(before, "history-suite")["plan"], report(after, "history-suite")["plan"])
        for kind in ("finite-system", "history-suite", "contract-review"):
            self.assertEqual(report(after, kind)["result"], "allow")
        failure = report(after)["counterexample"]
        self.assertEqual(failure["inputs"], ["tap"] * 5)
        self.assertEqual(failure["steps"][-1], ["spent3", "tap", "admitted", "spent0"])
        self.assertEqual(failure["expected"], ["rejected", "spent"])
        self.assertEqual(failure["actual"], ["admitted", "spent"])

    def test_closure_replay_and_agent(self):
        baseline = self.check(0, self.good)
        checked = report(baseline)
        self.assertEqual(checked["reachable"], ["ready", "spent0", "spent1", "spent2", "spent3"])
        self.assertEqual((checked["observed"], checked["expected"], checked["missing"]), (10, 10, []))
        reordered = deepcopy(self.good)
        reordered["concrete"][3].reverse()
        self.assertEqual(report(self.check(0, reordered)), checked)
        agent = self.check(0, self.good, command="agent-gate")
        self.assertEqual(agent["decision/id"], baseline["decision/id"])
        self.assertEqual(agent["refinements"][0]["scope"], "reachable-finite-machine")
        self.assertEqual(agent["refinements"][0]["observed"], 10)
        self.assertIn("All finite input sequences", self.check(0, self.good, fmt="markdown"))

    def test_incomplete_frontier_and_successor_disagreement(self):
        data = deepcopy(self.good)
        table = data["concrete"][3]
        table.remove(["spent2", "tap", "rejected", "spent3"])
        rep = report(self.check(3, data))
        self.assertNotIn("spent3", rep["reachable"])
        self.assertEqual(rep["missing"], [["spent2", "tap"]])
        table[1][-1] = "spent0"  # Same reply, wrong next state
        denied = self.check(2, data)
        witness = report(denied)["counterexample"]
        self.assertEqual(witness["inputs"], ["reload"])
        self.assertEqual(witness["expected"], ["rejected", "valid"])
        self.assertEqual(witness["actual"], ["rejected", "spent"])
        agent = self.check(2, data, command="agent-gate")
        self.assertEqual(agent["counterexamples"][0]["detail"], witness)
        md = self.check(2, data, fmt="markdown")
        self.assertIn("Shortest observed failure at step 1", md)
        self.assertIn("Now in spent0", md)
        self.assertIn("Additional states may still be reachable", md)

    def test_only_reachable_domain_is_claimed(self):
        data = deepcopy(self.good)
        # Retry one saturates early, making later retries unreachable.
        table = data["concrete"][3]
        table[4][-1] = "spent1"
        table[6][2] = "admitted"
        table.pop()
        checked = report(self.check(0, data))
        self.assertEqual(checked["reachable"], ["ready", "spent0", "spent1"])
        self.assertEqual(checked["observed"], 6)
        table[6][2] = "outside-domain"
        self.check(4, data)

    def test_starts_and_stale_receipts(self):
        data = deepcopy(self.good)
        data["concrete"][2] = "spent0"
        witness = report(self.check(2, data))["counterexample"]
        self.assertEqual((witness["step"], witness["inputs"], witness["steps"]), (0, [], []))
        for index, reason in ((0, "stale-contract"), (1, "stale-subject")):
            stale = deepcopy(data)
            stale["concrete"][index] = PIN
            result = report(self.check(3, stale))
            self.assertEqual((result["reason"], result["reachable"]), (reason, []))
            self.assertNotIn("counterexample", result)
            stale["concrete"][3].append(stale["concrete"][3][0])
            self.check(4, stale)
        for key in self.good:
            self.check(3, {k: v for k, v in self.good.items() if k != key})

    def test_projection_protected_by_review(self):
        changed = SOURCE.replace('["spent3" "spent"]', '["spent3" "valid"]')
        dec = self.check(3, self.good, source=changed)
        self.assertEqual(report(dec, "contract-review")["reason"], "stale-review")
        self.assertEqual(report(dec)["observed"], 0)
        nxt = self.check(0, self.good, source=changed, command="next")
        self.assertEqual([t["task"] for t in nxt["waiting"]], ["check-system"])
        for old, new in (('["ready"  "valid"]', '["ready" "spent"]'),
                         ('["spent3" "spent"]', ''), ('["spent3" "spent"]', '["spent2" "spent"]'),
                         (':projection', ':unsupported'), (':initial "ready"', ':initial "other"')):
            self.check(4, source=SOURCE.replace(old, new), command="validate")

    def test_exact_start_even_when_both_project_to_valid(self):
        source = SOURCE.replace('["spent1" "spent"]', '["spent1" "valid"]')
        pin = self.check(3, source=source)["contract/digest"]
        data = deepcopy(self.good)
        data["review"][1] = data["model"][0] = data["concrete"][0] = data["runs"][0] = pin
        # Only the reset measurement is available. No step can explain this denial.
        data["concrete"][2:] = ["spent1", []]
        result = report(self.check(2, data, source=source))
        self.assertEqual(result["reason"], "concrete-start-mismatch")
        self.assertEqual(result["counterexample"], {
            "step": 0, "inputs": [], "steps": [], "expected": "ready", "actual": "spent1",
        })

    def test_no_raw_task_shortcuts(self):
        for tasks in ('[]', '[(second (:tasks gate))]',
                      '[(first (:tasks gate)) (assoc (second (:tasks gate)) :depends-on #{})]',
                      '[(first (:tasks gate)) (assoc (second (:tasks gate)) :obligations #{"review" "behavior" "refinement"})]',
                      '[(assoc (first (:tasks gate)) :obligations #{}) (second (:tasks gate))]'):
            self.check(4, source=wrap('(assoc gate :tasks ' + tasks + ')'), command="validate")
        events = '''(assoc gate :events (for [ev (:events gate)]
          (if (= (:id ev) "concrete") REPLACE ev)))'''
        for replacement in ('(assoc ev :type :claim-asserted)',
                            '(assoc ev :payload (assoc (:payload ev) :kind :unrelated))',
                            '(assoc ev :payload (assoc (:payload ev) :complete? false))'):
            result = self.check(3, self.good, source=wrap(events.replace("REPLACE", replacement)))
            self.assertEqual(report(result)["result"], "defer")
        for replacement in ('(assoc ev :complete? false)',
                            '(assoc ev :payload (assoc (:payload ev) :kind (keyword nil "system/concrete")))'):
            self.check(4, self.good, source=wrap(events.replace("REPLACE", replacement)))

    def test_every_required_review_must_be_a_dependency(self):
        source = wrap("""(let [extra (defobligation "other" :contract-review
                                        :reviewer "another" :observation-kind :other/review)
                        prior (first (:tasks gate))
                        check (second (:tasks gate))
                        required (conj (:obligations check) "other")]
           (assoc gate :obligations (conj (:obligations gate) extra)
                       :tasks [prior (assoc check :obligations required)]))""")
        self.check(4, source=source, command="validate")
        guarded = source.replace("[prior (assoc check",
                                 '[(assoc prior :obligations #{"review" "other"}) (assoc check')
        pin = self.check(3, source=guarded)["contract/digest"]
        partial = {"review": [self.good["review"][0], pin]}
        nxt = self.check(0, partial, source=guarded, command="next")
        self.assertEqual([t["task"] for t in nxt["waiting"]], ["check-system"])
        agent = self.check(3, partial, source=guarded, command="agent-gate")
        self.assertEqual(agent["next-tasks"], ["review-design"])

    def test_invalid_after_violation_and_budget(self):
        for data in (None, [], ["bad", PIN, "ready", []], [PIN, PIN, "ready", [[0]]]):
            self.check(4, {**self.good, "concrete": data})
        broken = deepcopy(self.good)
        broken["concrete"][3][0][2] = "rejected"
        broken["concrete"][3][-1][-1] = "unknown-state"
        self.check(4, broken)
        prefix = SOURCE.split('  {:states ["ready"', 1)[0]
        for count, status in ((2048, 0), (2049, 4)):
            states = ["ready"] + [f"s{i}" for i in range(1, count)]
            projection = [[s, "valid" if s == "ready" else "spent"] for s in states]
            source = (prefix + '  {:initial "ready" :states ' + json.dumps(states)
                      + ' :projection ' + json.dumps(projection) + '} *inputs*)')
            self.check(status, source=source, command="validate")

    def test_untrusted_labels(self):
        md = self.check(3, source=SOURCE.replace('spent3', 'x|<svg>`'), fmt="markdown")
        self.assertNotIn("<svg>", md)
        self.assertIn("x\\u007C", md)
        self.assertIn("The contract requires concrete start `ready`", md)
        self.assertIn("missing-review", md)
        self.assertNotIn("All finite input sequences", md)


if __name__ == "__main__":
    unittest.main()
