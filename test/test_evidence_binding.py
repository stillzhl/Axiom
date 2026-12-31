"""Spec 0018 acceptance and adversarial checks for evidence binding."""

from copy import deepcopy
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest


ROOT = Path(__file__).resolve().parents[1]
AXIOM = ROOT / "scripts/axiom"
HISTORY_EX = ROOT / "examples/history-checks"
SYSTEM_EX = ROOT / "examples/system-completeness"
REFINED_SRC = (HISTORY_EX / "refined.axl").read_text(encoding="utf-8")
PASS_SRC = (HISTORY_EX / "pass.axl").read_text(encoding="utf-8")
SERVICE_SRC = (SYSTEM_EX / "service.axl").read_text(encoding="utf-8")

SUBJ_A = "sha256:" + "a" * 64
SUBJ_B = "sha256:" + "b" * 64
OLD_CONTRACT = "sha256:" + "0" * 64
PRE0018_PASS_DIGEST = "sha256:78c726cf30e7856d762323cca8b32d766abd17c4ceab7460ab9cc10a29ee6bce"
PRE0018_REFINED_DIGEST = "sha256:53904462ad29ec0875f7684cf744783b2a92df328804144d3a2829d5e52e1b13"

BOUND_STANDALONE = """
(def pass-sys
  (defsystem
    {:initial "valid"
     :states ["valid" "spent"]
     :inputs ["tap" "reload"]
     :outputs ["admitted" "loaded" "rejected"]
     :behavior [(on-state "valid"
                  (responds "tap" "admitted" "spent")
                  (rejects "reload"))
                (on-state "spent"
                  (rejects "tap")
                  (responds "reload" "loaded" "valid"))]
     :requirements [(must-run "reload-restores" [["tap" "admitted"] ["reload" "loaded"] ["tap" "admitted"]] :end "spent")
                    (must-not-run "two-rides" [["tap" "admitted"] ["tap" "admitted"]])]}))
(bound-system-gate "synth-bound-standalone" pass-sys *inputs*)
"""

VALID_ROWS = [
    ["valid", "tap", "admitted", "spent"],
    ["valid", "reload", "rejected", "valid"],
    ["spent", "tap", "rejected", "spent"],
    ["spent", "reload", "loaded", "valid"],
]


def report(decision, kind="finite-system"):
    return next(o["obligation/report"] for o in decision["obligations"]
                if o["obligation/kind"] == kind)


def wrap_refined(expr):
    return REFINED_SRC.replace("(refinement-gate ", "(def gate (refinement-gate ") + ")\n" + expr


def wrap_pass(expr):
    return PASS_SRC.replace("(history-gate ", "(def gate (history-gate ") + ")\n" + expr


class EvidenceBinding(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        with TemporaryDirectory() as tmp:
            path = Path(tmp) / "healthy"
            out = subprocess.check_output(
                [sys.executable, "-I", HISTORY_EX / "run.py", "evaluate", "--refine", "--out", path],
                text=True,
            )
            cls.baseline = json.loads(out)
            cls.base_blobs = {p.stem: json.loads(p.read_text(encoding="utf-8")) for p in path.glob("*.json")}
            cls.base_blobs["review"] = json.loads((HISTORY_EX / "refined-review.json").read_text(encoding="utf-8"))
            cls.c_cur = cls.baseline["contract/digest"]
            cls.build_a = cls._for_subject(cls.base_blobs, cls.c_cur, SUBJ_A)
            cls.build_b = cls._for_subject(cls.base_blobs, cls.c_cur, SUBJ_B)

    @staticmethod
    def _for_subject(blobs, contract, subject):
        out = deepcopy(blobs)
        out["subject"] = subject
        out["model"][0] = contract
        out["model"][1] = subject
        out["runs"][0] = contract
        out["runs"][1] = subject
        out["concrete"][0] = contract
        out["concrete"][1] = subject
        return out

    def run_cli(self, expected_code, blobs=None, *, source=REFINED_SRC, command="evaluate", fmt="json", extra=()):
        with TemporaryDirectory() as tmp:
            path = Path(tmp) / "contract.axl"
            path.write_text(source, encoding="utf-8")
            args = [AXIOM, command, "--input", path, "--format", fmt, *extra]
            for name, val in (blobs or {}).items():
                bp = Path(tmp) / f"{name}.json"
                bp.write_text(json.dumps(val) + "\n", encoding="utf-8")
                args.extend(["--blob", f"{name}={bp}"])
            proc = subprocess.run(args, cwd=tmp, capture_output=True, text=True, timeout=60)
            self.assertEqual(proc.returncode, expected_code, (proc.stdout[:1200], proc.stderr[:1200]))
            return json.loads(proc.stdout) if fmt == "json" else proc.stdout

    def test_01_valid_two_builds_same_table_distinct_subjects_and_decisions(self):
        dec_a = self.run_cli(0, self.build_a)
        dec_b = self.run_cli(0, self.build_b)
        rep_a, rep_b = report(dec_a), report(dec_b)
        self.assertEqual(rep_a["binding"], "bound")
        self.assertEqual(rep_b["binding"], "bound")
        self.assertEqual(rep_a["reason"], "system-complete")
        self.assertEqual(rep_b["reason"], "system-complete")
        self.assertEqual(rep_a["observed"], 4)
        self.assertEqual(rep_b["observed"], 4)
        self.assertEqual(rep_a["model-digest"], rep_b["model-digest"])
        self.assertEqual(rep_a["subject-digest"], SUBJ_A)
        self.assertEqual(rep_b["subject-digest"], SUBJ_B)
        self.assertNotEqual(dec_a["decision/id"], dec_b["decision/id"])

        for cmd in ("status", "agent-gate", "explain"):
            extra = ("--decision", dec_a["decision/id"]) if cmd == "explain" else ()
            got = self.run_cli(0, self.build_a, command=cmd, extra=extra)
            self.assertEqual(got["decision/id"], dec_a["decision/id"])

        # Row permutation preserves semantic report & model-digest while changing blob-digests & decision/id.
        permuted = deepcopy(self.build_a)
        permuted["model"][3].reverse()
        dec_perm = self.run_cli(0, permuted)
        self.assertEqual(report(dec_perm), rep_a)
        self.assertNotEqual(dec_perm["blob-digests"], dec_a["blob-digests"])
        self.assertNotEqual(dec_perm["decision/id"], dec_a["decision/id"])

    def test_02_swapped_model_runs_concrete_and_broken_stale_defer_without_leaks(self):
        # Swap Build A's model into Build B (identical visible table, different subject).
        swapped_model = {**self.build_b, "model": deepcopy(self.build_a["model"])}
        for cmd in ("evaluate", "agent-gate"):
            dec = self.run_cli(3, swapped_model, command=cmd)
            if cmd == "evaluate":
                rep = report(dec)
                self.assertEqual(rep["binding"], "bound")
                self.assertEqual(rep["result"], "defer")
                self.assertEqual(rep["reason"], "stale-subject")
                self.assertEqual(rep["observed"], 0)
                self.assertIsNone(rep["initial"])
                self.assertIsNone(rep["model-digest"])
                self.assertEqual(rep["reachable"], [])
                self.assertNotIn("counterexample", rep)
                for req in rep["requirements"]:
                    self.assertEqual((req["result"], req["reason"], req["steps"], req["end"]),
                                     ("defer", "stale-subject", [], None))
        # Markdown must not claim "0 of 4 transitions supplied" on stale bound receipts (Finding 8).
        md = self.run_cli(3, swapped_model, fmt="markdown")
        self.assertIn("0 of 4 current transitions checked", md)
        self.assertIn("No current bound model observation was used", md)
        self.assertNotIn("0 of 4 transitions supplied", md)
        self.assertIn("authenticate the subject measurement", md)

        # Swapping a broken Build A model into Build B must defer (:stale-subject) and NEVER leak :deny/counterexample.
        broken_a = [self.c_cur, SUBJ_A, "spent", [["valid", "tap", "rejected", "valid"]]]
        swapped_broken = {**self.build_b, "model": broken_a}
        rep_broken = report(self.run_cli(3, swapped_broken))
        self.assertEqual((rep_broken["result"], rep_broken["reason"], rep_broken["observed"]),
                         ("defer", "stale-subject", 0))
        self.assertNotIn("counterexample", rep_broken)

        # Swapping runs or concrete between A and B also defers with :stale-subject.
        for blob_name, ob_kind in (("runs", "history-suite"), ("concrete", "finite-refinement")):
            swapped = {**self.build_b, blob_name: deepcopy(self.build_a[blob_name])}
            dec = self.run_cli(3, swapped)
            self.assertEqual(report(dec, "finite-system")["result"], "allow")
            self.assertEqual(report(dec, ob_kind)["reason"], "stale-subject")

    def test_03_stale_contract_pre0018_reviews_old_vocab_and_oversized_stale(self):
        # Changing the contract invalidates review, model, runs, and concrete together.
        changed = REFINED_SRC.replace(":through 2", ":through 3")
        dec = self.run_cli(3, self.build_b, source=changed)
        self.assertEqual(report(dec, "contract-review")["reason"], "stale-review")
        for kind in ("finite-system", "history-suite", "finite-refinement"):
            rep = report(dec, kind)
            self.assertEqual((rep["result"], rep["reason"], rep["observed"]), ("defer", "stale-contract", 0))

        # Pre-0018 review digests defer with :stale-review.
        for src, old_dig in ((PASS_SRC, PRE0018_PASS_DIGEST), (REFINED_SRC, PRE0018_REFINED_DIGEST)):
            dec_old = self.run_cli(3, {"review": ["synthetic-fare-reviewer", old_dig]}, source=src)
            self.assertEqual(report(dec_old, "contract-review")["reason"], "stale-review")

        # Stale receipt with renamed/old contract vocabulary defers cleanly (:stale-contract).
        old_vocab = {**self.build_b, "model": [OLD_CONTRACT, SUBJ_B, "old-s", [["old-s", "old-op", "old-out", "old-s"]]]}
        rep_ov = report(self.run_cli(3, old_vocab))
        self.assertEqual((rep_ov["result"], rep_ov["reason"], rep_ov["observed"]), ("defer", "stale-contract", 0))

        # Stale receipt with duplicate rows, malformed row, or > 4096 rows fails closed (:invalid, exit 4).
        dup_stale = {**self.build_b, "model": [OLD_CONTRACT, SUBJ_B, "valid", [VALID_ROWS[0], VALID_ROWS[0]]]}
        self.run_cli(4, dup_stale)
        bad_row_stale = {**self.build_b, "model": [OLD_CONTRACT, SUBJ_B, "valid", [["only-two", "cells"]]]}
        self.run_cli(4, bad_row_stale)
        oversized_rows = [[f"s{i}", "op", "out", f"s{i}"] for i in range(4097)]
        oversized_stale = {**self.build_b, "model": [OLD_CONTRACT, SUBJ_B, "s0", oversized_rows]}
        self.run_cli(4, oversized_stale)

    def test_04_missing_evidence_incomplete_flag_and_claims(self):
        expected = {
            "review": ("contract-review", "missing-review"),
            "subject": ("finite-system", "missing-subject"),
            "model": ("finite-system", "missing-model"),
            "runs": ("history-suite", "missing-runs"),
            "concrete": ("finite-refinement", "missing-concrete"),
        }
        for missing_key, (kind, reason) in expected.items():
            partial = {k: v for k, v in self.build_b.items() if k != missing_key}
            dec = self.run_cli(3, partial)
            self.assertEqual(report(dec, kind)["reason"], reason)
            if missing_key == "subject":
                for k2 in ("finite-system", "history-suite", "finite-refinement"):
                    self.assertEqual(report(dec, k2)["reason"], "missing-subject")

        # :complete? false on bound model demotes matching model to :incomplete-observation.
        inc_src = wrap_refined("""(assoc gate :events (for [ev (:events gate)]
          (if (= (:id ev) "model") (assoc ev :payload (assoc (:payload ev) :complete? false)) ev)))""")
        dec_inc = self.run_cli(3, self.build_b, source=inc_src)
        self.assertEqual(report(dec_inc, "finite-system")["reason"], "incomplete-observation")

        # :claim-asserted and :evidence-recorded never discharge bound :finite-system.
        for ev_type in (":claim-asserted", ":evidence-recorded"):
            src_claim = wrap_refined(f"""(assoc gate :events (for [ev (:events gate)]
              (if (= (:id ev) "model") (assoc ev :type {ev_type}) ev)))""")
            dec_claim = self.run_cli(3, self.build_b, source=src_claim)
            self.assertEqual(report(dec_claim, "finite-system")["reason"], "missing-model")

    def test_05_raw_harness_guards_reordering_aliasing_candidate_and_binding_opt(self):
        # Reordering :history-suite / :finite-refinement BEFORE :finite-system succeeds when valid bound
        # (proves R2-H1 late model-sources mutation removed) and enforces bound even if :binding is omitted.
        reordered = wrap_refined("""(let [obs (:obligations gate)
                                          rev (nth obs 0) beh (dissoc (nth obs 1) :binding)
                                          his (nth obs 2) ref (nth obs 3)]
                                      (assoc gate :obligations [rev his ref beh]))""")
        reordered_digest = self.run_cli(3, source=reordered)["contract/digest"]
        reordered_blobs = self._for_subject(self.base_blobs, reordered_digest, SUBJ_B)
        reordered_blobs["review"] = [self.base_blobs["review"][0], reordered_digest]
        self.run_cli(0, reordered_blobs, source=reordered)
        # Reordered with legacy 2-tuple model still fails closed as :invalid (:legacy-model-receipt).
        legacy_model = {**reordered_blobs, "model": ["valid", VALID_ROWS]}
        err_out = self.run_cli(4, legacy_model, source=reordered)
        self.assertEqual(err_out["details"].get("reason"), "legacy-model-receipt")

        # Explicit :binding :legacy on referenced :finite-system fails closed regardless of obligation order.
        for expr in (
            """(assoc gate :obligations (for [ob (:obligations gate)]
                 (if (= (:id ob) "behavior") (assoc ob :binding :legacy) ob)))""",
            """(let [obs (:obligations gate)
                     rev (nth obs 0) beh (assoc (nth obs 1) :binding :legacy)
                     his (nth obs 2) ref (nth obs 3)]
                 (assoc gate :obligations [rev his ref beh]))""",
        ):
            self.run_cli(4, source=wrap_refined(expr), command="validate")

        # Invalid :binding values rejected fail-closed.
        for bad_binding in ("nil", '"bound"', ":ns/bound", "42", "true"):
            expr = f"""(assoc gate :obligations (for [ob (:obligations gate)]
              (if (= (:id ob) "behavior") (assoc ob :binding {bad_binding}) ob)))"""
            self.run_cli(4, source=wrap_refined(expr), command="validate")

        # Non-string / omitted :model ref on :history-suite or :finite-refinement fails with exit 4 (never exit 5).
        for bad_ref in ("42", "nil", ":behavior"):
            expr = f"""(assoc gate :obligations (for [ob (:obligations gate)]
              (if (= (:id ob) "histories") (assoc ob :model {bad_ref}) ob)))"""
            self.run_cli(4, source=wrap_refined(expr), command="validate")
        omit_ref = """(assoc gate :obligations (for [ob (:obligations gate)]
          (if (= (:id ob) "refinement") (dissoc ob :model) ob)))"""
        self.run_cli(4, source=wrap_refined(omit_ref), command="validate")

        # C1: Sharing :observation-kind between any two of system/review/history/refinement fails closed.
        for target_id, aliased_kind in (
            ("refinement", ":system/model"),
            ("behavior", ":system/review"),
            ("histories", ":system/concrete"),
        ):
            expr = f"""(assoc gate :obligations (for [ob (:obligations gate)]
              (if (= (:id ob) "{target_id}") (assoc ob :observation-kind {aliased_kind}) ob)))"""
            self.run_cli(4, source=wrap_refined(expr), command="validate")

        # C2 + Finding 5: Non-map non-nil :candidate and null candidate digests fail closed on all harnesses.
        for bad_cand in ('"bogus"', "42", "false", "[]", "{:source-digest nil}", "{:contract-digest nil}"):
            self.run_cli(4, source=wrap_refined(f"(assoc gate :candidate {bad_cand})"), command="validate")
            self.run_cli(4, source=BOUND_STANDALONE.replace(
                "(bound-system-gate ", "(def g (bound-system-gate ") + f")\n(assoc g :candidate {bad_cand})",
                command="validate")

    def test_06_legacy_replay_and_explicit_migration_to_bound_system_gate(self):
        # Legacy Spec 0015 service.axl replays 2-tuple [initial, rows] and reports :binding :legacy + unbound notice.
        good_legacy = json.loads((SYSTEM_EX / "good.json").read_text(encoding="utf-8"))
        dec_leg = self.run_cli(0, {"model": good_legacy}, source=SERVICE_SRC)
        rep_leg = report(dec_leg)
        self.assertEqual(rep_leg["binding"], "legacy")
        self.assertEqual((rep_leg["reason"], rep_leg["observed"]), ("system-complete", 20))
        self.assertNotIn("contract-digest", rep_leg)
        self.assertNotIn("subject-digest", rep_leg)
        md_leg = self.run_cli(0, {"model": good_legacy}, source=SERVICE_SRC, fmt="markdown")
        self.assertIn("Legacy unbound receipt", md_leg)
        self.assertIn("bound-system-gate", md_leg)

        # Bound 4-tuple on legacy system-gate fails closed (exit 4); digests are never ignored.
        bound_4 = [dec_leg["contract/digest"], SUBJ_A, good_legacy[0], good_legacy[1]]
        self.run_cli(4, {"model": bound_4}, source=SERVICE_SRC)

        # Standalone bound-system-gate validates cleanly with no blobs and defers on evaluate.
        self.run_cli(0, source=BOUND_STANDALONE, command="validate")
        init = self.run_cli(3, source=BOUND_STANDALONE)
        c_sa = init["contract/digest"]
        self.assertEqual(report(init)["binding"], "bound")
        self.assertEqual(report(init)["reason"], "missing-subject")

        # Matching bound 4-tuple allows; swapped subject defers; stale contract defers; legacy 2-tuple is invalid.
        good_sa = {"subject": SUBJ_A, "model": [c_sa, SUBJ_A, "valid", VALID_ROWS]}
        dec_sa = self.run_cli(0, good_sa, source=BOUND_STANDALONE)
        self.assertEqual(report(dec_sa)["reason"], "system-complete")
        self.assertEqual(report(dec_sa)["subject-digest"], SUBJ_A)

        swapped_sa = {"subject": SUBJ_B, "model": [c_sa, SUBJ_A, "valid", VALID_ROWS]}
        self.assertEqual(report(self.run_cli(3, swapped_sa, source=BOUND_STANDALONE))["reason"], "stale-subject")

        stale_sa = {"subject": SUBJ_A, "model": [OLD_CONTRACT, SUBJ_A, "valid", VALID_ROWS]}
        self.assertEqual(report(self.run_cli(3, stale_sa, source=BOUND_STANDALONE))["reason"], "stale-contract")

        leg_on_bound = self.run_cli(4, {"subject": SUBJ_A, "model": ["valid", VALID_ROWS]}, source=BOUND_STANDALONE)
        self.assertEqual(leg_on_bound["details"].get("reason"), "legacy-model-receipt")
        self.assertIn("[contract-digest subject-digest initial transitions]", leg_on_bound["message"])

        # Closed receipt envelope enforced on standalone :binding :bound.
        mixed_env = BOUND_STANDALONE.replace(
            "(bound-system-gate ", "(def g (bound-system-gate ") + """
)
(assoc g :events (for [ev (:events g)] (assoc ev :complete? false)))"""
        self.run_cli(4, good_sa, source=mixed_env)

    def test_07_prelude_inputs_validation_symmetry_and_keys_vals_guards(self):
        # Findings 3 & 4: bound-system-gate, history-gate, and refinement-gate all reject nil,
        # single-blob maps, non-maps, and non-blob map values fail-closed (exit 4, never exit 5).
        bad_inputs = (
            '(get *inputs* "model")',
            '{:text "[\\"valid\\", []]" :sha256 "abc"}',
            '"bogus"',
            "[1 2]",
            "false",
            "42",
            '{"model" nil}',
            '{"subject" nil}',
            '{"model" ["valid" []]}',
        )
        for bad in bad_inputs:
            self.run_cli(4, source=BOUND_STANDALONE.replace("*inputs*)", f"{bad})"), command="validate")
            self.run_cli(4, source=PASS_SRC.replace("*inputs*)", f"{bad})"), command="validate")
            self.run_cli(4, source=REFINED_SRC.replace("*inputs*)", f"{bad})"), command="validate")

        # Finding 3: (keys nil) and (vals nil) return [] while 0-arg, 2-arg, and non-map fail with exit 4 (not 5).
        nil_ok = '(defharness "p" :specs [(defspec "s" (if (and (empty? (keys nil)) (empty? (vals nil))) "r1" "r2") :accepted)])'
        self.run_cli(0, source=nil_ok, command="validate")
        for bad_expr in ("(keys)", "(vals)", "(keys {} {})", "(vals {} {})", '(keys "str")', "(vals [1 2])"):
            src = f'(defharness "p" :specs [(defspec "s" (if (empty? {bad_expr}) "r1" "r2") :accepted)])'
            self.run_cli(4, source=src, command="validate")

        # Catalog check: bound-system-gate and optional :binding published in lang-spec.
        catalog = json.loads(subprocess.check_output([AXIOM, "lang-spec", "--format", "json"], text=True))
        self.assertIn("bound-system-gate", {m["name"] for m in catalog["dsl-macros"]})
        fs_schema = next(s for s in catalog["schemas"] if s["context"] == "finite-system obligation")
        self.assertIn("binding", fs_schema["optional"])


if __name__ == "__main__":
    unittest.main()
