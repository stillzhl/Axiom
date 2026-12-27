"""Check the public finite-system language and evidence boundary through the CLI."""

import json
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest


ROOT = Path(__file__).resolve().parents[1]
AXIOM = ROOT / "scripts/axiom"
EXAMPLE = ROOT / "examples/system-completeness"

# The project introduces its own operation. The retired state is deliberately
# unreachable, but its response is still part of the owner's required product.
SWITCH = """
(defn toggle-to [destination] (responds "flip" "ok" destination))
(def cycle [["flip" "ok"] ["flip" "ok"]])
(def switch
  (defsystem
    {:initial "red" :states ["red" "blue" "retired"]
     :inputs ["flip"] :outputs ["ok" "rejected"]
     :behavior [(on-state "red" (toggle-to "blue"))
                (on-state "blue" (toggle-to "red"))
                (on-state "retired" (rejects "flip"))]
     :requirements [(must-run "return" cycle :end "red")
                    (must-not-run "wrong-end" cycle :end "blue")]}))
(def gate (system-gate "synth-switch" switch (get *inputs* "model")))
gate
"""
ROWS = [["red", "flip", "ok", "blue"], ["blue", "flip", "ok", "red"],
        ["retired", "flip", "rejected", "retired"]]
GOOD = ["red", ROWS]


def system(report):
    return report["obligations"][0]["obligation/report"]


class SystemCompleteness(unittest.TestCase):
    def check(self, code, candidate=None, source=SWITCH, *, command="evaluate", markdown=False):
        with TemporaryDirectory() as tmp:
            path = Path(tmp) / "contract.axl"
            path.write_text(source, encoding="utf-8")
            args = [AXIOM, command, "--input", path, "--format", "markdown" if markdown else "json"]
            if candidate is not None:
                blob = Path(tmp) / "candidate model.json"
                blob.write_text(json.dumps(candidate), encoding="utf-8")
                args.extend(["--blob", f"model={blob}"])
            run = subprocess.run(args, cwd=tmp, capture_output=True, text=True)
            self.assertEqual(run.returncode, code, (run.stdout, run.stderr))
            return run.stdout if markdown else json.loads(run.stdout)

    def test_catalog_and_scaffold(self):
        catalog = json.loads(subprocess.check_output([AXIOM, "lang-spec", "--format", "json"]))
        self.assertIn("finite-system", {e["kind"] for e in catalog["obligation-kinds"]})
        self.assertIn("system-completeness", {e["template"] for e in catalog["scaffold-templates"]})
        helpers = {"defsystem", "on-state", "responds", "rejects", "must-run", "must-not-run", "system-gate"}
        self.assertTrue(helpers <= {e["name"] for e in catalog["dsl-macros"]})
        source = subprocess.check_output([AXIOM, "scaffold", "--template", "system-completeness",
                                          "--project-id", "synth-custom"], text=True)
        self.assertEqual(source, (EXAMPLE / "service.axl").read_text().replace("synth-service", "synth-custom"))
        self.check(0, source=source, command="validate")
        report = self.check(3, source=source)
        self.assertEqual(report["project/id"], "synth-custom")
        self.assertEqual(system(report)["reason"], "missing-model")
        self.assertEqual(len(system(report)["missing"]), 20)

    def test_simulator_and_agent_gate_agree_with_evaluator(self):
        source = (EXAMPLE / "service.axl").read_text()
        for code, name, flags in ((0, "good", []), (2, "broken", ["--broken"])):
            model = json.loads(subprocess.check_output([sys.executable, "-I", EXAMPLE / "simulator.py", *flags]))
            self.assertEqual(model, json.loads((EXAMPLE / f"{name}.json").read_text()))
            report = self.check(code, model, source)
            agent = self.check(code, model, source, command="agent-gate")
            self.assertEqual(report["decision/id"], agent["decision/id"])
            self.assertEqual(report["verdict"], agent["verdict"])
            paths = {r["id"]: r for r in system(report)["requirements"]}
            self.assertEqual(paths["stale-write"]["result"], "allow")
            self.assertEqual(paths["failover"]["result"], "deny" if code else "allow")
            self.assertEqual(len(paths["failover"]["steps"]), 3 if code else 5)
            if code:
                witness = agent["counterexamples"][0]["detail"]
                self.assertEqual(witness, system(report)["counterexample"])
                self.assertEqual(witness["actual"], ["rejected", "waiting"])
                self.assertEqual(witness["expected"], ["promoted", "transferred"])
        self.assertEqual(self.check(3, command="agent-gate")["verdict"], "defer")

    def test_reachable_and_declared_states_are_distinct(self):
        result = system(self.check(0, GOOD))
        self.assertEqual(result["reachable"], ["red", "blue"])
        self.assertEqual((result["expected"], result["observed"]), (3, 3))
        self.assertEqual(result["requirements"][0]["steps"], ROWS[:2])
        self.assertEqual(result["requirements"][1]["reason"], "end-mismatch")
        incomplete = system(self.check(3, ["red", ROWS[:2]]))
        self.assertEqual(incomplete["missing"], [["retired", "flip"]])
        changed = ["red", ROWS[:2] + [["retired", "flip", "rejected", "red"]]]
        self.assertEqual(system(self.check(2, changed))["counterexample"]["state"], "retired")

    def test_violation_outranks_missing_cases(self):
        start = system(self.check(2, ["blue", []]))
        self.assertEqual(start["reason"], "initial-mismatch")
        wrong = system(self.check(2, ["red", [["red", "flip", "rejected", "red"]]]))
        self.assertEqual(wrong["reason"], "transition-mismatch")
        self.assertEqual(len(wrong["missing"]), 2)
        self.assertEqual([r["result"] for r in wrong["requirements"]], ["deny", "allow"])

    def test_missing_edge_cannot_refute_forbidden_trace(self):
        result = system(self.check(3, ["red", ROWS[:1]]))
        for req in result["requirements"]:
            self.assertEqual((req["result"], req["reason"]), ("defer", "missing-transition"))
            self.assertEqual(req["steps"], ROWS[:1])

    def test_final_state_and_forbidden_word(self):
        for before, after, trace, reason in (
            ('cycle :end "red"', 'cycle :end "blue"', "return", "end-mismatch"),
            ('cycle :end "blue"', 'cycle :end "red"', "wrong-end", "trace-matched"),
            ('cycle :end "blue"', 'cycle', "wrong-end", "trace-matched"),
        ):
            with self.subTest(trace=trace, after=after):
                result = system(self.check(2, GOOD, SWITCH.replace(before, after)))
                self.assertEqual(result["reason"], "requirement-violated")
                failure = result["counterexample"]
                self.assertEqual((failure["id"], failure["reason"]), (trace, reason))

    def test_evidence_order_and_contract_identity(self):
        original = self.check(0, GOOD)
        reordered = self.check(0, ["red", ROWS[::-1]])
        self.assertEqual(system(original), system(reordered))
        self.assertEqual(original["contract/digest"], reordered["contract/digest"])
        self.assertNotEqual(original["blob-digests"], reordered["blob-digests"])
        self.assertNotEqual(original["decision/id"], reordered["decision/id"])
        renamed = self.check(0, GOOD, SWITCH.replace("wrong-end", "different-id"))
        self.assertNotEqual(original["contract/digest"], renamed["contract/digest"])
        self.assertNotEqual(system(original)["system-digest"], system(renamed)["system-digest"])
        self.assertEqual(system(original)["model-digest"], system(renamed)["model-digest"])
        self.assertNotEqual(system(original)["model-digest"], system(self.check(2, ["blue", ROWS]))["model-digest"])

    def test_composition_requires_every_obligation(self):
        source = SWITCH + """
(assoc gate :obligations (conj (:obligations gate) (defobligation "tests" :test-suite))
            :tasks [(deftask "release" :spec "system" :obligations #{"behavior" "tests"})])
"""
        result = self.check(3, GOOD, source)
        self.assertEqual(system(result)["result"], "allow")
        self.assertEqual(result["tasks"][0]["result"], "defer")
        agent = self.check(3, GOOD, source, command="agent-gate")
        self.assertEqual([b["id"] for b in agent["blocking-obligations"]], ["tests"])

    def test_candidate_cannot_assert_success(self):
        source = SWITCH + """
(assoc gate :events
  [{:type :claim-asserted :payload {:passed? true}}
   {:type :evidence-recorded :payload {:obligation "behavior" :fresh? true :passed? true}}
   {:type :observation-recorded :payload {:kind :other/model :rows [(json-parse (get-in *inputs* ["model" :text]))]}}])
"""
        result = self.check(3, GOOD, source)
        self.assertEqual(len(result["quarantined-claims"]), 1)
        self.assertEqual(system(result)["reason"], "missing-model")
        marked = source.replace(":other/model", ":system/model :complete? false")
        self.assertEqual(system(self.check(3, GOOD, marked))["reason"], "incomplete-observation")
        self.assertEqual(system(self.check(2, ["blue", ROWS], marked))["reason"], "initial-mismatch")
        for value in (':system/model :domain :other/model', ':system/model :complete? "true"',
                      ':other/model :observation/kind :system/model', '"system/model"'):
            self.check(4, GOOD, source.replace(":other/model", value))
        repeated = SWITCH + '(assoc gate :events (concat (:events gate) (:events gate)))'
        self.check(4, GOOD, repeated)

    def test_bad_evidence_is_invalid_even_after_a_concrete_violation(self):
        for candidate in (True, {"passed": True}, ["red"], ["other", []], ["red", ROWS * 2],
                          ["red", [["red", "flip", "ok"]]], ["red", [["red", "flip", True, "red"]]],
                          ["blue", [["red", "flip", "ok", "absent"]]], ["red", [["red", "flip", "fake", "red"]]]):
            with self.subTest(candidate=candidate):
                self.check(4, candidate)

    def test_invalid_definitions(self):
        for old, new in (
            ('"blue" "retired"', '"blue" "red"'), ('"retired" (rejects "flip")', '"retired"'),
            ('(on-state "retired" (rejects "flip"))', ''), ('(rejects "flip")', '(rejects "other")'),
            ('(toggle-to "red")', '(toggle-to "red") (toggle-to "red")'), ('"wrong-end"', '"return"'),
            ('"return" cycle', '"return" []'), ('cycle :end "red"', 'cycle :end "green"'),
            ('cycle :end "red"', 'cycle :end "red" :skip true'), (':behavior', ':transitions [] :behavior'),
            ('"ok" destination', '"ok" destination destination'), (':states', ':unknown true :states'),
        ):
            with self.subTest(new=new):
                self.check(4, source=SWITCH.replace(old, new, 1), command="validate")

    def test_review_only_draws_checked_steps(self):
        self.assertNotIn("sequenceDiagram", self.check(3, markdown=True))
        model = ["red", ROWS[:1]]
        text = self.check(3, model, markdown=True)
        self.assertIn(self.check(3, model)["decision/id"], text)
        self.assertIn("flowchart", text)
        self.assertIn("sequenceDiagram", text)
        self.assertIn("Unchecked", text)
        self.assertNotIn("2. flip", text)
        self.assertIn("2. flip", self.check(0, GOOD, markdown=True))

    def test_diagram_labels_are_inert(self):
        payload = 'red | ```\n%%{init: INJECTED}%%\n# FORGED'
        source = SWITCH.replace('"red"', json.dumps(payload))
        model = json.loads(json.dumps(GOOD).replace('"red"', json.dumps(payload)))
        text = self.check(0, model, source, markdown=True)
        self.assertNotIn("\n# FORGED", text)
        diagrams = re.findall(r"```mermaid\n(.*?)\n```", text, re.S)
        self.assertTrue(diagrams)
        self.assertNotIn("INJECTED", "".join(diagrams))


if __name__ == "__main__":
    unittest.main()
