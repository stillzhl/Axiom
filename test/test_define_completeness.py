"""Spec 0020 (Define Completeness) end-to-end CLI acceptance suite."""

from copy import deepcopy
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
EMIT = ROOT / "scripts/axiom-dsl-emit"
CONTRACTS = ROOT / "examples/define-completeness/contracts"
QUEUE_GATE_LISP = CONTRACTS / "queue_gate.lisp"
PROBE_PY = CONTRACTS / "probe.py"
HISTORY_EX = ROOT / "examples/history-checks"
LISP_DSL_CONTRACTS = ROOT / "examples/lisp-project-dsl/contracts"


def find_z3():
    candidate = os.environ.get("AXIOM_Z3_BIN") or shutil.which("z3")
    if not candidate or not os.access(candidate, os.X_OK):
        return None, None
    out = subprocess.check_output([candidate, "--version"], text=True, timeout=10)
    parts = out.strip().split()
    ver = parts[2] if len(parts) >= 3 else None
    return candidate, ver


def require_z3_enabled():
    return os.environ.get("AXIOM_REQUIRE_Z3") == "1"


def make_z3_free_env(tmp_dir):
    bin_dir = Path(tmp_dir) / "z3-free-bin"
    bin_dir.mkdir(parents=True, exist_ok=True)
    for tool in (
        "bash",
        "sh",
        "env",
        "find",
        "mkdir",
        "rm",
        "mv",
        "chmod",
        "dirname",
        "basename",
        "sleep",
        "rmdir",
    ):
        p = shutil.which(tool)
        if p:
            dst = bin_dir / tool
            if not dst.exists():
                os.symlink(p, dst)
    env = os.environ.copy()
    env["PATH"] = str(bin_dir)
    env.pop("AXIOM_Z3_BIN", None)
    return env


def run_cmd(args, *, cwd=ROOT, timeout=60, env=None):
    return subprocess.run(
        [str(a) for a in args],
        cwd=str(cwd),
        capture_output=True,
        text=True,
        timeout=timeout,
        env=env,
    )


def emit_lisp_str(tmp_dir, name, lisp_src, *, fmt="edn"):
    lisp_path = Path(tmp_dir) / f"{name}.lisp"
    lisp_path.write_text(lisp_src, encoding="utf-8")
    if fmt == "edn":
        edn_path = Path(tmp_dir) / f"{name}.edn"
        proc = run_cmd([EMIT, "--input", lisp_path, "--format", "edn", "--output", edn_path])
        return proc, edn_path
    proc = run_cmd([EMIT, "--input", lisp_path, "--format", fmt])
    return proc, lisp_path


def run_axiom(command, input_path, *, fmt="json", blobs=(), extra=(), env=None):
    args = [AXIOM, command, "--input", input_path, "--format", fmt, *extra]
    for name, path in blobs:
        args.extend(["--blob", f"{name}={path}"])
    proc = run_cmd(args, env=env)
    doc = json.loads(proc.stdout) if (fmt == "json" and proc.stdout.strip()) else None
    return proc.returncode, doc, proc.stdout, proc.stderr


def ob_by_id(doc, ob_id):
    for ob in doc["obligations"]:
        if ob["obligation/id"] == ob_id:
            return ob
    raise AssertionError(f"Missing obligation {ob_id!r} in {[o['obligation/id'] for o in doc['obligations']]}")


def inv_by_id(report, inv_id):
    for inv in report["invariants"]:
        if inv["id"] == inv_id:
            return inv
    raise AssertionError(f"Missing invariant {inv_id!r} in {[i['id'] for i in report['invariants']]}")


def write_json(path, value):
    p = Path(path)
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(json.dumps(value) + "\n", encoding="utf-8")
    return p


class TestRunnableQueueGateExample(unittest.TestCase):
    """End-to-end verification of examples/define-completeness/contracts/queue_gate.lisp + probe.py."""

    def test_01_emit_validate_healthy_and_mutated_probes(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            edn_path = tmp_dir / "queue_gate.edn"
            emit_proc = run_cmd([EMIT, "--input", QUEUE_GATE_LISP, "--format", "edn", "--output", edn_path])
            self.assertEqual(emit_proc.returncode, 0, emit_proc.stderr)
            self.assertEqual(emit_proc.stdout, "")

            # inspect-markdown includes Declared Exclusions and clean Lisp/EDN blocks
            md_emit = run_cmd([EMIT, "--input", QUEUE_GATE_LISP, "--format", "markdown"])
            self.assertEqual(md_emit.returncode, 0, md_emit.stderr)
            self.assertIn("## Declared Exclusions", md_emit.stdout)
            self.assertIn("`harness-concurrency`", md_emit.stdout)
            self.assertIn("`harness-bounded-samples`", md_emit.stdout)

            # validate exits 0
            v_rc, v_doc, v_out, v_err = run_axiom("validate", edn_path)
            self.assertEqual(v_rc, 0, (v_out, v_err))
            self.assertTrue(v_doc["valid?"])

            # 1. Missing blobs -> :defer (3), candidate-status unproved
            d_rc, d_doc, d_out, d_err = run_axiom("evaluate", edn_path)
            self.assertEqual(d_rc, 3, (d_out, d_err))
            self.assertEqual(d_doc["verdict"], "defer")
            qm_def = ob_by_id(d_doc, "queue-model")
            self.assertEqual(qm_def["obligation/evidence-class"], "exhaustive-finite-model")
            self.assertFalse(qm_def["obligation/bounded?"])
            for inv in qm_def["obligation/report"]["invariants"]:
                self.assertEqual(inv["status"], "proved")
                self.assertEqual(inv["candidate-status"], "unproved")

            # 2. Healthy probe receipts
            good_dir = tmp_dir / "good"
            probe_ok = run_cmd([sys.executable, "-I", PROBE_PY, "--out-dir", good_dir])
            self.assertEqual(probe_ok.returncode, 0, probe_ok.stderr)
            good_blobs = [("model", good_dir / "model.json"), ("samples", good_dir / "samples.json")]

            # Without Z3 -> :defer (3) on queue-laws, while queue-model & depth-samples are satisfied
            no_z3_env = make_z3_free_env(tmp_dir)
            nz_rc, nz_doc, nz_out, nz_err = run_axiom("evaluate", edn_path, blobs=good_blobs, env=no_z3_env)
            self.assertEqual(nz_rc, 3, (nz_out, nz_err))
            self.assertEqual(ob_by_id(nz_doc, "queue-model")["obligation/truth"], "satisfied")
            self.assertEqual(ob_by_id(nz_doc, "depth-samples")["obligation/truth"], "satisfied")
            self.assertEqual(ob_by_id(nz_doc, "queue-laws")["obligation/truth"], "unknown")
            for inv in ob_by_id(nz_doc, "queue-model")["obligation/report"]["invariants"]:
                self.assertEqual(inv["candidate-status"], "proved")
                self.assertIsInstance(inv["premise-witness"], dict)
                self.assertTrue(inv["assumptions"])

            # With live pinned Z3 -> :allow (0), full JSON + Markdown + agent-gate checks
            z3_bin, z3_ver = find_z3()
            if require_z3_enabled():
                self.assertTrue(z3_bin and z3_ver, "AXIOM_REQUIRE_Z3=1 requires live z3 binary")
            if z3_bin and z3_ver:
                z3_flags = ("--z3", z3_bin, "--require-z3-version", z3_ver)
                ok_rc, ok_doc, ok_out, ok_err = run_axiom("evaluate", edn_path, blobs=good_blobs, extra=z3_flags)
                self.assertEqual(ok_rc, 0, (ok_out[:600], ok_err[:600]))
                self.assertEqual(ok_doc["verdict"], "allow")
                self.assertIn(ok_doc["contract/digest"], md_emit.stdout)

                # Evidence class + bounded flags
                self.assertEqual(ob_by_id(ok_doc, "queue-model")["obligation/evidence-class"], "exhaustive-finite-model")
                self.assertFalse(ob_by_id(ok_doc, "queue-model")["obligation/bounded?"])
                self.assertEqual(ob_by_id(ok_doc, "queue-laws")["obligation/evidence-class"], "formal-proof")
                self.assertFalse(ob_by_id(ok_doc, "queue-laws")["obligation/bounded?"])
                self.assertEqual(ob_by_id(ok_doc, "depth-samples")["obligation/evidence-class"], "bounded-observation")
                self.assertTrue(ob_by_id(ok_doc, "depth-samples")["obligation/bounded?"])

                # Live SMT premise witness extracted
                laws_rep = ob_by_id(ok_doc, "queue-laws")["obligation/report"]
                law_decl = next(d for d in laws_rep["declarations"] if d["id"] == "depth-stays-within-capacity")
                self.assertIsInstance(law_decl["premise-witness"], dict)
                self.assertEqual(set(law_decl["premise-witness"].keys()), {"cap", "depth", "next"})
                self.assertTrue(law_decl["assumptions"])

                # Markdown separation + labels
                md_rc, _, md_out, md_err = run_axiom(
                    "evaluate", edn_path, fmt="markdown", blobs=good_blobs, extra=z3_flags
                )
                self.assertEqual(md_rc, 0, md_err)
                pos_formal = md_out.index("## Formal proofs and exhaustive model checks")
                pos_bounded = md_out.index("## Bounded observations")
                pos_excl = md_out.index("## Declared exclusions")
                self.assertLess(pos_formal, pos_bounded)
                self.assertLess(pos_bounded, pos_excl)
                self.assertIn("Passing bounded observations does not establish an unbounded proof.", md_out)
                self.assertIn("### Model invariants", md_out)
                self.assertIn("- **Assumptions**", md_out)
                self.assertIn("- **Premise witness** `cap =", md_out)
                self.assertIn("- **One possible case** `cap =", md_out)

                # agent-gate approve
                ag_rc, ag_doc, ag_out, ag_err = run_axiom(
                    "agent-gate",
                    edn_path,
                    blobs=good_blobs,
                    extra=(*z3_flags, "--protocol", "claude-stop-hook"),
                )
                self.assertEqual(ag_rc, 0, (ag_out, ag_err))
                self.assertEqual(ag_doc["decision"], "approve")

            # 3. Mutated probes: all fail closed with exit 2 (:deny) even without Z3
            for flag, check_fn in (
                (
                    "--broken-effect",
                    lambda doc: (
                        self.assertEqual(ob_by_id(doc, "queue-model")["obligation/report"]["reason"], "transition-mismatch"),
                        self.assertEqual(
                            ob_by_id(doc, "queue-model")["obligation/report"]["counterexample"]["expected"][2],
                            ["wal-append", "dispatch", "reply"],
                        ),
                        self.assertEqual(
                            ob_by_id(doc, "queue-model")["obligation/report"]["counterexample"]["actual"][2],
                            ["dispatch", "wal-append", "reply"],
                        ),
                    ),
                ),
                (
                    "--broken-rejection",
                    lambda doc: (
                        self.assertEqual(
                            inv_by_id(ob_by_id(doc, "queue-model")["obligation/report"], "rejections-preserve-state")[
                                "candidate-status"
                            ],
                            "violated",
                        ),
                        self.assertEqual(
                            inv_by_id(ob_by_id(doc, "queue-model")["obligation/report"], "rejections-have-no-effects")[
                                "candidate-status"
                            ],
                            "violated",
                        ),
                    ),
                ),
                (
                    "--vacuous-rejections",
                    lambda doc: (
                        self.assertEqual(
                            inv_by_id(ob_by_id(doc, "queue-model")["obligation/report"], "rejections-preserve-state")[
                                "candidate-status"
                            ],
                            "vacuous",
                        ),
                        self.assertEqual(
                            inv_by_id(ob_by_id(doc, "queue-model")["obligation/report"], "rejections-have-no-effects")[
                                "candidate-status"
                            ],
                            "vacuous",
                        ),
                    ),
                ),
                (
                    "--broken-bounded",
                    lambda doc: (
                        self.assertEqual(ob_by_id(doc, "queue-model")["obligation/truth"], "satisfied"),
                        self.assertEqual(ob_by_id(doc, "depth-samples")["obligation/truth"], "violated"),
                    ),
                ),
            ):
                mut_dir = tmp_dir / flag.lstrip("-")
                p_res = run_cmd([sys.executable, "-I", PROBE_PY, flag, "--out-dir", mut_dir])
                self.assertEqual(p_res.returncode, 0, p_res.stderr)
                m_rc, m_doc, m_out, m_err = run_axiom(
                    "evaluate",
                    edn_path,
                    blobs=[("model", mut_dir / "model.json"), ("samples", mut_dir / "samples.json")],
                    env=no_z3_env,
                )
                self.assertEqual(m_rc, 2, (flag, m_out[:400], m_err[:400]))
                self.assertEqual(m_doc["verdict"], "deny")
                check_fn(m_doc)


class TestTotalityRejectionsAndEffects(unittest.TestCase):
    """Spec 0020 deterministic totality, rejection coverage, and ordered 5-tuple :effects."""

    def _eval_edn_str(self, tmp_dir, name, edn_text, blobs=()):
        p = Path(tmp_dir) / f"{name}.edn"
        p.write_text(edn_text, encoding="utf-8")
        return run_axiom("validate", p), run_axiom("evaluate", p, blobs=blobs)

    def _base_system_edn(self, *, extra_fields="", transitions=None, requirements=None):
        if transitions is None:
            transitions = (
                '[["idle" "start" "ok" "busy"] '
                '["idle" "stop" "rejected" "idle"] '
                '["busy" "start" "rejected" "busy"] '
                '["busy" "stop" "ok" "idle"]]'
            )
        if requirements is None:
            requirements = (
                '[{:id "cycle" :kind :possible :trace [["start" "ok"] ["stop" "ok"]] :end "idle"}]'
            )
        return (
            '{:schema/version 2 :project/id "synth-totality" '
            ':specs [{:id "s1" :revision "r1" :state :accepted :approval nil}] '
            ':tasks [{:id "t1" :spec "s1" :depends-on #{} :scope #{"src/"} :obligations #{"sys"}}] '
            ':obligations [{:id "sys" :kind :finite-system :observation-kind :sys/model '
            ':system {:states ["idle" "busy"] :inputs ["start" "stop"] :outputs ["ok" "rejected"] '
            f':initial "idle" :transitions {transitions} :requirements {requirements} {extra_fields}'
            '}}] :rules [] :invariants [] :gates [] :events [] :required-observations #{} '
            ':blob-bindings [{:blob "model" :mode :json-row :event-id "ev-m" :observation-kind :sys/model}]}\n'
        )

    def test_01_duplicate_and_missing_rules(self):
        with TemporaryDirectory() as tmp:
            # Duplicate (state, input) in contract
            dup_edn = self._base_system_edn(
                extra_fields=':rejections ["rejected"]',
                transitions=(
                    '[["idle" "start" "ok" "busy"] '
                    '["idle" "start" "rejected" "idle"] '
                    '["idle" "stop" "rejected" "idle"] '
                    '["busy" "start" "rejected" "busy"] '
                    '["busy" "stop" "ok" "idle"]]'
                ),
            )
            (v_rc, v_doc, v_out, v_err), _ = self._eval_edn_str(tmp, "dup", dup_edn)
            self.assertEqual(v_rc, 4, (v_out, v_err))
            self.assertEqual(v_doc["error"], "invalid")
            self.assertEqual(v_doc["details"]["reason"], "duplicate-transition-rule")
            self.assertEqual(v_doc["details"]["state"], "idle")
            self.assertEqual(v_doc["details"]["input"], "start")

            # Missing (state, input) in contract -> deterministic :missing-rules
            miss_edn = self._base_system_edn(
                extra_fields=':rejections ["rejected"]',
                transitions='[["idle" "start" "ok" "busy"] ["busy" "stop" "ok" "idle"]]',
            )
            (m_rc, m_doc, m_out, m_err), _ = self._eval_edn_str(tmp, "miss", miss_edn)
            self.assertEqual(m_rc, 4, (m_out, m_err))
            self.assertEqual(m_doc["error"], "invalid")
            self.assertEqual(m_doc["details"]["reason"], "incomplete-rules")
            self.assertEqual(m_doc["details"]["expected"], 4)
            self.assertEqual(m_doc["details"]["declared"], 2)
            self.assertEqual(m_doc["details"]["missing-rules"], [["idle", "stop"], ["busy", "start"]])

            # Duplicate (state, input) in candidate receipt -> exit 4
            ok_edn = self._base_system_edn(extra_fields=':rejections ["rejected"]')
            ok_path = Path(tmp) / "ok.edn"
            ok_path.write_text(ok_edn, encoding="utf-8")
            dup_cand = write_json(
                Path(tmp) / "dup_cand.json",
                [
                    "idle",
                    [
                        ["idle", "start", "ok", "busy"],
                        ["idle", "start", "ok", "busy"],
                        ["idle", "stop", "rejected", "idle"],
                        ["busy", "start", "rejected", "busy"],
                        ["busy", "stop", "ok", "idle"],
                    ],
                ],
            )
            c_rc, c_doc, c_out, c_err = run_axiom("evaluate", ok_path, blobs=[("model", dup_cand)])
            self.assertEqual(c_rc, 4, (c_out, c_err))
            self.assertEqual(c_doc["details"]["reason"], "duplicate-transition-rule")

    def test_02_rejections_strict_flag_and_exclusions(self):
        with TemporaryDirectory() as tmp:
            # Completeness mode via :strict? true without :rejections -> :missing-rejection-rules
            (rc, doc, _, _), _ = self._eval_edn_str(tmp, "strict_no_rej", self._base_system_edn(extra_fields=":strict? true"))
            self.assertEqual(rc, 4)
            self.assertEqual(doc["details"]["reason"], "missing-rejection-rules")

            # Completeness mode via :exclusions without :rejections -> :missing-rejection-rules
            (rc, doc, _, _), _ = self._eval_edn_str(
                tmp,
                "excl_no_rej",
                self._base_system_edn(
                    extra_fields=':exclusions [{:id "e1" :category :timing :reason "No timing"}]'
                ),
            )
            self.assertEqual(rc, 4)
            self.assertEqual(doc["details"]["reason"], "missing-rejection-rules")

            # Empty :rejections [] without :no-rejections exclusion -> :missing-rejection-rules
            (rc, doc, _, _), _ = self._eval_edn_str(tmp, "empty_no_excl", self._base_system_edn(extra_fields=":rejections []"))
            self.assertEqual(rc, 4)
            self.assertEqual(doc["details"]["reason"], "missing-rejection-rules")

            # Empty :rejections [] WITH :category :no-rejections -> exit 0 valid!
            (rc, doc, out, err), _ = self._eval_edn_str(
                tmp,
                "empty_with_excl",
                self._base_system_edn(
                    extra_fields=':rejections [] :exclusions [{:id "no-rej" :category :no-rejections :reason "Total accepting API"}]'
                ),
            )
            self.assertEqual(rc, 0, (out, err))
            self.assertTrue(doc["valid?"])

            # Non-empty :rejections WITH :category :no-rejections -> :contradictory-no-rejections-exclusion
            (rc, doc, _, _), _ = self._eval_edn_str(
                tmp,
                "nonempty_with_no_rej",
                self._base_system_edn(
                    extra_fields=':rejections ["rejected"] :exclusions [{:id "no-rej" :category :no-rejections :reason "Bogus"}]'
                ),
            )
            self.assertEqual(rc, 4)
            self.assertEqual(doc["details"]["reason"], "contradictory-no-rejections-exclusion")

            # :strict? false alongside completeness field -> :contradictory-strict-flag
            (rc, doc, _, _), _ = self._eval_edn_str(
                tmp,
                "strict_false",
                self._base_system_edn(extra_fields=':strict? false :rejections ["rejected"]'),
            )
            self.assertEqual(rc, 4)
            self.assertEqual(doc["details"]["reason"], "contradictory-strict-flag")

            # Uncovered rejection label -> :missing-rejection-rules + :uncovered-rejections
            (rc, doc, _, _), _ = self._eval_edn_str(
                tmp,
                "uncovered",
                self._base_system_edn(
                    extra_fields=':rejections ["rejected" "ok"]',
                    transitions=(
                        '[["idle" "start" "rejected" "busy"] '
                        '["idle" "stop" "rejected" "idle"] '
                        '["busy" "start" "rejected" "busy"] '
                        '["busy" "stop" "rejected" "idle"]]'
                    ),
                    requirements='[{:id "r1" :kind :possible :trace [["start" "rejected"]]}]',
                ),
            )
            self.assertEqual(rc, 4)
            self.assertEqual(doc["details"]["reason"], "missing-rejection-rules")
            self.assertEqual(doc["details"]["uncovered-rejections"], ["ok"])

    def test_03_effects_arity_domain_order_stale_and_history_control_survived(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)

            # 1. 4-tuple on :effects system -> :invalid-transition-arity
            (rc, doc, _, _), _ = self._eval_edn_str(
                tmp_dir, "eff_4tuple", self._base_system_edn(extra_fields=':rejections ["rejected"] :effects ["a" "b"]')
            )
            self.assertEqual(rc, 4)
            self.assertEqual(doc["details"]["reason"], "invalid-transition-arity")

            # 2. Undeclared effect -> :unknown-effect
            (rc, doc, _, _), _ = self._eval_edn_str(
                tmp_dir,
                "eff_unknown",
                self._base_system_edn(
                    extra_fields=':rejections ["rejected"] :effects ["a" "b"]',
                    transitions=(
                        '[["idle" "start" "ok" "busy" ["a" "bogus"]] '
                        '["idle" "stop" "rejected" "idle" []] '
                        '["busy" "start" "rejected" "busy" []] '
                        '["busy" "stop" "ok" "idle" ["a" "b"]]]'
                    ),
                ),
            )
            self.assertEqual(rc, 4)
            self.assertEqual(doc["details"]["reason"], "unknown-effect")

            # 3. Duplicate effect in same row -> :duplicate-effect
            (rc, doc, _, _), _ = self._eval_edn_str(
                tmp_dir,
                "eff_dup",
                self._base_system_edn(
                    extra_fields=':rejections ["rejected"] :effects ["a" "b"]',
                    transitions=(
                        '[["idle" "start" "ok" "busy" ["a" "a"]] '
                        '["idle" "stop" "rejected" "idle" []] '
                        '["busy" "start" "rejected" "busy" []] '
                        '["busy" "stop" "ok" "idle" ["a" "b"]]]'
                    ),
                ),
            )
            self.assertEqual(rc, 4)
            self.assertEqual(doc["details"]["reason"], "duplicate-effect")

            # 4. Reordered effects ["b" "a"] vs ["a" "b"] on candidate -> exit 2 :transition-mismatch
            valid_eff_edn = self._base_system_edn(
                extra_fields=':rejections ["rejected"] :effects ["a" "b"]',
                transitions=(
                    '[["idle" "start" "ok" "busy" ["a" "b"]] '
                    '["idle" "stop" "rejected" "idle" []] '
                    '["busy" "start" "rejected" "busy" []] '
                    '["busy" "stop" "ok" "idle" ["a" "b"]]]'
                ),
            )
            eff_path = tmp_dir / "valid_eff.edn"
            eff_path.write_text(valid_eff_edn, encoding="utf-8")
            reordered = write_json(
                tmp_dir / "reordered.json",
                [
                    "idle",
                    [
                        ["idle", "start", "ok", "busy", ["b", "a"]],
                        ["idle", "stop", "rejected", "idle", []],
                        ["busy", "start", "rejected", "busy", []],
                        ["busy", "stop", "ok", "idle", ["a", "b"]],
                    ],
                ],
            )
            r_rc, r_doc, r_out, r_err = run_axiom("evaluate", eff_path, blobs=[("model", reordered)])
            self.assertEqual(r_rc, 2, (r_out, r_err))
            self.assertEqual(ob_by_id(r_doc, "sys")["obligation/report"]["reason"], "transition-mismatch")

            # 5. Stale pre-:effects 4-tuple receipt on bound :effects system -> exit 3 :stale-contract (NOT exit 4)
            bound_lisp = """
(defparameter *sys*
  (defcompleteness
    :initial "idle"
    :states #("idle" "busy")
    :inputs #("start" "stop")
    :outputs #("ok" "rejected")
    :rejections #("rejected")
    :effects #("a" "b")
    :behavior
    (vec (on-state "idle"
           (performs "start" "ok" "busy" #("a" "b"))
           (performs "stop" "rejected" nil))
         (on-state "busy"
           (performs "start" "rejected" nil)
           (performs "stop" "ok" "idle" #("a" "b"))))
    :requirements
    (vec (must-run "cycle" #(#("start" "ok") #("stop" "ok")) :end "idle"))))

(bound-system-gate "synth-bound-eff" *sys*)
"""
            e_proc, bound_edn = emit_lisp_str(tmp_dir, "bound_eff", bound_lisp)
            self.assertEqual(e_proc.returncode, 0, e_proc.stderr)
            subj_sha = "sha256:" + "a" * 64
            old_contract_sha = "sha256:" + "0" * 64
            subj_blob = write_json(tmp_dir / "subject.json", subj_sha)
            stale_4tuple_model = write_json(
                tmp_dir / "stale_4tuple.json",
                [
                    old_contract_sha,
                    subj_sha,
                    "idle",
                    [
                        ["idle", "start", "ok", "busy"],
                        ["idle", "stop", "rejected", "idle"],
                        ["busy", "start", "rejected", "busy"],
                        ["busy", "stop", "ok", "idle"],
                    ],
                ],
            )
            s_rc, s_doc, s_out, s_err = run_axiom(
                "evaluate", bound_edn, blobs=[("subject", subj_blob), ("model", stale_4tuple_model)]
            )
            self.assertEqual(s_rc, 3, (s_out, s_err))
            self.assertEqual(s_doc["verdict"], "defer")
            beh_ob = next(o for o in s_doc["obligations"] if o["obligation/kind"] == "finite-system")
            self.assertEqual(beh_ob["obligation/report"]["reason"], "stale-contract")

            # 6. history-suite control-survived compatibility on 5-tuple :effects system
            hist_lisp = """
(defparameter *pass*
  (defcompleteness
    :initial "valid"
    :states #("valid" "spent")
    :inputs #("tap" "reload")
    :outputs #("admitted" "loaded" "rejected")
    :rejections #("rejected")
    :effects #("debit" "credit")
    :behavior
    (vec (on-state "valid"
           (performs "tap" "admitted" "spent" #("debit"))
           (performs "reload" "rejected" nil))
         (on-state "spent"
           (performs "tap" "rejected" nil)
           (performs "reload" "loaded" "valid" #("credit"))))
    :requirements
    (vec (must-run "ride-again" #(#("tap" "admitted") #("reload" "loaded") #("tap" "admitted")) :end "spent")
         (must-not-run "two-rides" #(#("tap" "admitted") #("tap" "admitted"))))))

(history-gate "synth-hist-5tuple" *pass*
  (dict :reviewer "synth-rev"
        :through 1
        :controls (vec (dict :id "ctrl-double-tap"
                             :inputs #("tap" "tap")
                             :expect #("admitted" "spent")))))
"""
            h_proc, hist_edn = emit_lisp_str(tmp_dir, "hist_5tuple", hist_lisp)
            self.assertEqual(h_proc.returncode, 0, h_proc.stderr)
            # Get contract digest first
            _, init_doc, _, _ = run_axiom("evaluate", hist_edn)
            cdig = init_doc["contract/digest"]
            rev_blob = write_json(tmp_dir / "review.json", ["synth-rev", cdig])
            model_5 = write_json(
                tmp_dir / "h_model.json",
                [
                    cdig,
                    subj_sha,
                    "valid",
                    [
                        ["valid", "tap", "admitted", "spent", ["debit"]],
                        ["valid", "reload", "rejected", "valid", []],
                        ["spent", "tap", "rejected", "spent", []],
                        ["spent", "reload", "loaded", "valid", ["credit"]],
                    ],
                ],
            )
            # Healthy runs: control fires (actual != healthy) -> exit 0
            base_runs = [
                ["candidate", [["valid", "tap", "admitted", "spent"]]],
                ["candidate", [["valid", "reload", "rejected", "valid"]]],
                ["candidate", [["valid", "tap", "admitted", "spent"], ["spent", "tap", "rejected", "spent"]]],
                [
                    "candidate",
                    [
                        ["valid", "tap", "admitted", "spent"],
                        ["spent", "reload", "loaded", "valid"],
                        ["valid", "tap", "admitted", "spent"],
                    ],
                ],
            ]
            runs_ok = write_json(
                tmp_dir / "runs_ok.json",
                [
                    cdig,
                    subj_sha,
                    base_runs
                    + [
                        [
                            "ctrl-double-tap",
                            [
                                ["valid", "tap", "admitted", "spent"],
                                ["spent", "tap", "admitted", "spent"],
                            ],
                        ]
                    ],
                ],
            )
            hok_rc, hok_doc, hok_out, hok_err = run_axiom(
                "evaluate",
                hist_edn,
                blobs=[("subject", subj_blob), ("review", rev_blob), ("model", model_5), ("runs", runs_ok)],
            )
            self.assertEqual(hok_rc, 0, (hok_out[:500], hok_err[:500]))
            self.assertEqual(hok_doc["verdict"], "allow")

            # Surviving control: control returns healthy [rejected, spent] instead of faulty [admitted, spent] -> exit 2 control-survived
            runs_surv = write_json(
                tmp_dir / "runs_surv.json",
                [
                    cdig,
                    subj_sha,
                    base_runs
                    + [
                        [
                            "ctrl-double-tap",
                            [
                                ["valid", "tap", "admitted", "spent"],
                                ["spent", "tap", "rejected", "spent"],
                            ],
                        ]
                    ],
                ],
            )
            hbad_rc, hbad_doc, hbad_out, hbad_err = run_axiom(
                "evaluate",
                hist_edn,
                blobs=[("subject", subj_blob), ("review", rev_blob), ("model", model_5), ("runs", runs_surv)],
            )
            self.assertEqual(hbad_rc, 2, (hbad_out[:500], hbad_err[:500]))
            hist_ob = next(o for o in hbad_doc["obligations"] if o["obligation/kind"] == "history-suite")
            self.assertEqual(hist_ob["obligation/report"]["reason"], "control-survived")


class TestContradictoryRequirementsAndSystemInvariants(unittest.TestCase):
    """Spec 0020 contradictory requirement rejection and finite-system invariant proofs."""

    def _sys_harness_edn(self, *, requirements, invariants="[]"):
        return (
            '{:schema/version 2 :project/id "synth-inv" '
            ':specs [{:id "s1" :revision "r1" :state :accepted :approval nil}] '
            ':tasks [{:id "t1" :spec "s1" :depends-on #{} :scope #{"src/"} :obligations #{"sys"}}] '
            ':obligations [{:id "sys" :kind :finite-system :observation-kind :sys/model '
            ':system {:states ["idle" "busy"] :inputs ["start" "stop"] :outputs ["ok" "rejected"] '
            ':rejections ["rejected"] :effects ["wal"] :initial "idle" '
            ':transitions [["idle" "start" "ok" "busy" ["wal"]] '
            '["idle" "stop" "rejected" "idle" []] '
            '["busy" "start" "rejected" "busy" []] '
            '["busy" "stop" "ok" "idle" ["wal"]]] '
            f':requirements {requirements} :invariants {invariants}'
            '}}] :rules [] :invariants [] :gates [] :events [] :required-observations #{} '
            ':blob-bindings [{:blob "model" :mode :json-row :event-id "ev-m" :observation-kind :sys/model}]}\n'
        )

    def test_01_all_five_contradictory_requirement_kinds(self):
        cases = [
            (
                "conflicting_possible_outputs",
                '[{:id "p1" :kind :possible :trace [["start" "ok"]]} {:id "p2" :kind :possible :trace [["start" "rejected"]]}]',
                "contradictory-requirements",
                "conflicting-possible-outputs",
            ),
            (
                "conflicting_possible_ends",
                '[{:id "p1" :kind :possible :trace [["start" "ok"]] :end "busy"} {:id "p2" :kind :possible :trace [["start" "ok"]] :end "idle"}]',
                "contradictory-requirements",
                "conflicting-possible-ends",
            ),
            (
                "possible_forbidden_prefix",
                '[{:id "p1" :kind :possible :trace [["start" "ok"] ["stop" "ok"]] :end "idle"} {:id "f1" :kind :forbidden :trace [["start" "ok"]]}]',
                "contradictory-requirements",
                "possible-forbidden-conflict",
            ),
            (
                "possible_contradicts_model",
                '[{:id "p1" :kind :possible :trace [["start" "rejected"]]}]',
                "contradictory-requirement",
                "possible-contradicts-model",
            ),
            (
                "forbidden_permitted_by_model",
                '[{:id "f1" :kind :forbidden :trace [["start" "ok"] ["stop" "ok"]] :end "idle"}]',
                "contradictory-requirement",
                "forbidden-permitted-by-model",
            ),
        ]
        with TemporaryDirectory() as tmp:
            for name, reqs, exp_reason, exp_kind in cases:
                p = Path(tmp) / f"{name}.edn"
                p.write_text(self._sys_harness_edn(requirements=reqs), encoding="utf-8")
                rc, doc, out, err = run_axiom("validate", p)
                self.assertEqual(rc, 4, (name, out, err))
                self.assertEqual(doc["details"]["reason"], exp_reason, (name, doc))
                self.assertEqual(doc["details"]["conflict-kind"], exp_kind, (name, doc))

    def test_02_system_invariant_static_errors_and_candidate_statuses(self):
        base_req = '[{:id "cycle" :kind :possible :trace [["start" "ok"] ["stop" "ok"]] :end "idle"}]'
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            # 1. Vacuous premise -> exit 4 :vacuous-invariant-premise
            p_vac = tmp_dir / "vac.edn"
            p_vac.write_text(
                self._sys_harness_edn(
                    requirements=base_req,
                    invariants='[{:id "vac" :when [:and [:= :state "idle"] [:= :state "busy"]] :assert true}]',
                ),
                encoding="utf-8",
            )
            rc, doc, _, _ = run_axiom("validate", p_vac)
            self.assertEqual(rc, 4)
            self.assertEqual(doc["details"]["reason"], "vacuous-invariant-premise")

            # 2. Model-contradicting invariant -> exit 4 :invariant-contradicts-model + counterexample
            p_fal = tmp_dir / "fal.edn"
            p_fal.write_text(
                self._sys_harness_edn(
                    requirements=base_req,
                    invariants='[{:id "fal" :when [:= :output "ok"] :assert [:no-effects]}]',
                ),
                encoding="utf-8",
            )
            rc, doc, _, _ = run_axiom("validate", p_fal)
            self.assertEqual(rc, 4)
            self.assertEqual(doc["details"]["reason"], "invariant-contradicts-model")
            self.assertEqual(doc["details"]["counterexample"]["state"], "idle")

            # 3. Cross-domain comparison & unanchored string comparison -> exit 4
            for label, expr in (
                ("cross_domain", '[:= :state :input]'),
                ("unanchored_str", '[:= "idle" "idle"]'),
            ):
                p_bad = tmp_dir / f"{label}.edn"
                p_bad.write_text(
                    self._sys_harness_edn(
                        requirements=base_req,
                        invariants=f'[{{:id "{label}" :when {expr} :assert true}}]',
                    ),
                    encoding="utf-8",
                )
                rc, doc, _, _ = run_axiom("validate", p_bad)
                self.assertEqual(rc, 4, (label, doc))
                self.assertEqual(doc["error"], "invalid")

            # 4. Valid invariant using :is-rejection? directly in :bool position -> test all 4 candidate statuses
            p_ok = tmp_dir / "ok_inv.edn"
            p_ok.write_text(
                self._sys_harness_edn(
                    requirements=base_req,
                    invariants=(
                        '[{:id "rej-clean" :when :is-rejection? '
                        ':assert [:and [:= :next :state] [:no-effects]] '
                        ':assumptions ["Single-threaded model"]}]'
                    ),
                ),
                encoding="utf-8",
            )
            # unproved (missing candidate -> exit 3)
            rc, doc, _, _ = run_axiom("evaluate", p_ok)
            self.assertEqual(rc, 3)
            inv = inv_by_id(ob_by_id(doc, "sys")["obligation/report"], "rej-clean")
            self.assertEqual(inv["status"], "proved")
            self.assertEqual(inv["candidate-status"], "unproved")
            self.assertEqual(inv["assumptions"], ["Single-threaded model"])
            self.assertEqual(inv["premise-witness"]["output"], "rejected")

            # proved (healthy candidate -> exit 0)
            good_m = write_json(
                tmp_dir / "good_m.json",
                [
                    "idle",
                    [
                        ["idle", "start", "ok", "busy", ["wal"]],
                        ["idle", "stop", "rejected", "idle", []],
                        ["busy", "start", "rejected", "busy", []],
                        ["busy", "stop", "ok", "idle", ["wal"]],
                    ],
                ],
            )
            rc, doc, _, _ = run_axiom("evaluate", p_ok, blobs=[("model", good_m)])
            self.assertEqual(rc, 0)
            inv = inv_by_id(ob_by_id(doc, "sys")["obligation/report"], "rej-clean")
            self.assertEqual(inv["candidate-status"], "proved")

            # violated (candidate emits effect on rejection -> exit 2)
            viol_m = write_json(
                tmp_dir / "viol_m.json",
                [
                    "idle",
                    [
                        ["idle", "start", "ok", "busy", ["wal"]],
                        ["idle", "stop", "rejected", "idle", ["wal"]],
                        ["busy", "start", "rejected", "busy", []],
                        ["busy", "stop", "ok", "idle", ["wal"]],
                    ],
                ],
            )
            rc, doc, _, _ = run_axiom("evaluate", p_ok, blobs=[("model", viol_m)])
            self.assertEqual(rc, 2)
            inv = inv_by_id(ob_by_id(doc, "sys")["obligation/report"], "rej-clean")
            self.assertEqual(inv["candidate-status"], "violated")
            self.assertEqual(inv["candidate-counterexample"]["effects"], ["wal"])

            # vacuous (candidate replaces all rejections with "ok" -> exit 2, :vacuous)
            vac_m = write_json(
                tmp_dir / "vac_m.json",
                [
                    "idle",
                    [
                        ["idle", "start", "ok", "busy", ["wal"]],
                        ["idle", "stop", "ok", "idle", []],
                        ["busy", "start", "ok", "busy", []],
                        ["busy", "stop", "ok", "idle", ["wal"]],
                    ],
                ],
            )
            rc, doc, _, _ = run_axiom("evaluate", p_ok, blobs=[("model", vac_m)])
            self.assertEqual(rc, 2)
            inv = inv_by_id(ob_by_id(doc, "sys")["obligation/report"], "rej-clean")
            self.assertEqual(inv["candidate-status"], "vacuous")


class TestSmtPremiseWitnessesAndOfflineEvidence(unittest.TestCase):
    """Spec 0020 SMT defproof-law premise witnesses (live Z3 + unconditional offline checks)."""

    # Deterministic pure SHA-256 digests for offline-pos-inc under z3-version "4.8.12"
    OFFLINE_DECL_DIGEST = "sha256:73c65c8d8a4d137be7f9db2d3f8ec46eaf07a0c9e68ffa7f9016b6c33416e3f1"
    OFFLINE_PREMISE_SCRIPT = "sha256:829e35d7040774ca04d537c06a92be754e6bcbf1334c5b6035a5f86a657862b7"
    OFFLINE_NEG_SCRIPT = "sha256:f0c4a286bc2c4c8a40d13619ae6c0f9ccc605c0848c571dd65df8a5c7d80638b"

    def _require_or_skip_z3(self):
        z3_bin, z3_ver = find_z3()
        if require_z3_enabled():
            self.assertTrue(
                z3_bin and z3_ver,
                "AXIOM_REQUIRE_Z3=1 requires a working z3 binary on PATH or AXIOM_Z3_BIN",
            )
        if not (z3_bin and z3_ver):
            self.skipTest("z3 binary unavailable and AXIOM_REQUIRE_Z3 != 1")
        return z3_bin, z3_ver

    def test_01_live_z3_defproof_law_vacuous_and_empty_sorts(self):
        z3_bin, z3_ver = self._require_or_skip_z3()
        z3_flags = ("--z3", z3_bin, "--require-z3-version", z3_ver)
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            # 1. defproof-law + defwitness: prove & evaluate JSON + Markdown
            suite_lisp = """
(defformal-suite "live-pw-suite"
  :timeout-ms 10000
  :declarations
  (vec (defproof-law "pos-inc"
         :sorts (dict :x :int)
         :premise (vec :> :x 0)
         :conclusion (vec :>= (vec :+ :x 1) 2)
         :assumptions #("Unbounded integer arithmetic"))
       (defwitness "can-reach-five"
         :sorts (dict :x :int)
         :premise (vec :> :x 0)
         :conclusion (vec := :x 5)
         :assumptions #("Unbounded integer arithmetic"))))
"""
            e_proc, suite_edn = emit_lisp_str(tmp_dir, "live_pw", suite_lisp)
            self.assertEqual(e_proc.returncode, 0, e_proc.stderr)

            p_rc, p_doc, p_out, p_err = run_axiom("prove", suite_edn, extra=z3_flags)
            self.assertEqual(p_rc, 0, (p_out, p_err))
            self.assertEqual(p_doc["verdict"], "allow")
            pos_decl = next(d for d in p_doc["declarations"] if d["id"] == "pos-inc")
            self.assertIsInstance(pos_decl["premise-witness"], dict)
            self.assertGreater(pos_decl["premise-witness"]["x"], 0)
            self.assertEqual(pos_decl["assumptions"], ["Unbounded integer arithmetic"])
            prem_phase = next(ph for ph in pos_decl["phases"] if ph["phase"] == "premise")
            self.assertEqual(prem_phase["model"], pos_decl["premise-witness"])

            md_rc, _, md_out, md_err = run_axiom("prove", suite_edn, fmt="markdown", extra=z3_flags)
            self.assertEqual(md_rc, 0, md_err)
            self.assertIn("- **Assumptions** `Unbounded integer arithmetic`", md_out)
            self.assertIn("- **Premise witness** `x =", md_out)
            self.assertIn("- **One possible case** `x = 5`", md_out)

            # Also verify via evaluate on a harness wrapping the suite
            h_lisp = f"""
(defharness "live-pw-harness"
  :specs (vec (defspec "s1" "r1" :accepted))
  :tasks (vec (deftask "t1" :spec "s1" :scope (set-of "src/") :obligations (set-of "p")))
  :obligations (vec (defobligation "p" :formal-proof :suite {suite_lisp}))
  :events (vec))
"""
            he_proc, h_edn = emit_lisp_str(tmp_dir, "live_pw_h", h_lisp)
            self.assertEqual(he_proc.returncode, 0, he_proc.stderr)
            ev_rc, ev_doc, ev_out, ev_err = run_axiom("evaluate", h_edn, extra=z3_flags)
            self.assertEqual(ev_rc, 0, (ev_out, ev_err))
            self.assertEqual(ev_doc["verdict"], "allow")
            ev_md_rc, _, ev_md_out, ev_md_err = run_axiom("evaluate", h_edn, fmt="markdown", extra=z3_flags)
            self.assertEqual(ev_md_rc, 0, ev_md_err)
            self.assertIn("- **Premise witness** `x =", ev_md_out)
            self.assertIn("- **One possible case** `x = 5`", ev_md_out)

            # Unpinned S7 admission gate -> :defer (3), unpinned-solver, premise-witness null, assumptions preserved
            unp_rc, unp_doc, unp_out, unp_err = run_axiom("evaluate", h_edn, extra=("--z3", z3_bin))
            self.assertEqual(unp_rc, 3, (unp_out, unp_err))
            unp_rep = ob_by_id(unp_doc, "p")["obligation/report"]
            self.assertEqual(unp_rep["reason"], "unpinned-solver")
            unp_decl = next(d for d in unp_rep["declarations"] if d["id"] == "pos-inc")
            self.assertIsNone(unp_decl["premise-witness"])
            self.assertEqual(unp_decl["assumptions"], ["Unbounded integer arithmetic"])

            # 2. Vacuous premise fails closed (exit 2, vacuous-premise)
            vac_lisp = """
(defformal-suite "vac-pw-suite"
  :timeout-ms 10000
  :declarations
  (vec (defproof-law "vacuous-law"
         :sorts (dict :x :int)
         :premise (vec :and (vec :> :x 0) (vec :< :x 0))
         :conclusion (vec := :x 42))))
"""
            ve_proc, vac_edn = emit_lisp_str(tmp_dir, "vac_pw", vac_lisp)
            self.assertEqual(ve_proc.returncode, 0, ve_proc.stderr)
            v_rc, v_doc, v_out, v_err = run_axiom("prove", vac_edn, extra=z3_flags)
            self.assertEqual(v_rc, 2, (v_out, v_err))
            self.assertEqual(v_doc["declarations"][0]["reason"], "vacuous-premise")

            # 3. Empty-sorts {} defproof-law renders `(no variables)` and never empty ``
            empty_lisp = """
(defformal-suite "empty-sorts-suite"
  :timeout-ms 10000
  :declarations
  (vec (defproof-law "tautology"
         :sorts (dict)
         :premise t
         :conclusion t
         :assumptions #("Zero free variables"))))
"""
            ee_proc, empty_edn = emit_lisp_str(tmp_dir, "empty_sorts", empty_lisp)
            self.assertEqual(ee_proc.returncode, 0, ee_proc.stderr)
            em_rc, em_doc, em_out, em_err = run_axiom("prove", empty_edn, extra=z3_flags)
            self.assertEqual(em_rc, 0, (em_out, em_err))
            self.assertEqual(em_doc["declarations"][0]["premise-witness"], {})
            emd_rc, _, emd_out, emd_err = run_axiom("prove", empty_edn, fmt="markdown", extra=z3_flags)
            self.assertEqual(emd_rc, 0, emd_err)
            self.assertIn("- **Premise witness** `(no variables)`", emd_out)
            self.assertNotIn("**Premise witness** ``", emd_out)

    def test_02_unconditional_offline_evidence_unpinned_and_missing_solver(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            no_z3_env = make_z3_free_env(tmp_dir)

            def make_offline_harness(ev_decl_lisp):
                return f"""
(defharness "offline-pw-harness"
  :specs (vec (defspec "s1" "r1" :accepted))
  :tasks (vec (deftask "t1" :spec "s1" :scope (set-of "src/") :obligations (set-of "p")))
  :obligations
  (vec (defobligation "p" :formal-proof
         :require-z3-version "4.8.12"
         :suite (defformal-suite "offline-pw-suite"
                  :timeout-ms 10000
                  :declarations
                  (vec (defproof-law "offline-pos-inc"
                         :sorts (dict :x :int)
                         :premise (vec :> :x 0)
                         :conclusion (vec :>= (vec :+ :x 1) 2)
                         :assumptions #("Unbounded integer arithmetic"))))))
  :events (vec (dict :id "ev-proof"
                     :type :evidence-recorded
                     :payload (dict :obligation "p"
                                    :z3-version "4.8.12"
                                    :declarations (vec {ev_decl_lisp})))))
"""

            # 1. Valid offline evidence with :premise-witness -> exit 0, offline-proof-evidence, Markdown renders witness
            good_ev = (
                f'(dict :id "offline-pos-inc" :verdict :allow :reason :proved :z3-version "4.8.12" '
                f':declaration-digest "{self.OFFLINE_DECL_DIGEST}" '
                f':script-digests (dict :premise "{self.OFFLINE_PREMISE_SCRIPT}" '
                f':negated-conclusion "{self.OFFLINE_NEG_SCRIPT}") '
                f':premise-witness (dict :x 7))'
            )
            p1, edn1 = emit_lisp_str(tmp_dir, "offline_ok", make_offline_harness(good_ev))
            self.assertEqual(p1.returncode, 0, p1.stderr)
            rc1, doc1, out1, err1 = run_axiom("evaluate", edn1, env=no_z3_env)
            self.assertEqual(rc1, 0, (out1, err1))
            self.assertEqual(doc1["verdict"], "allow")
            rep1 = ob_by_id(doc1, "p")["obligation/report"]
            self.assertEqual(rep1["mode"], "offline-proof-evidence")
            self.assertEqual(rep1["declarations"][0]["premise-witness"], {"x": 7})
            self.assertEqual(rep1["declarations"][0]["assumptions"], ["Unbounded integer arithmetic"])

            md_rc, _, md_out, md_err = run_axiom("evaluate", edn1, fmt="markdown", env=no_z3_env)
            self.assertEqual(md_rc, 0, md_err)
            self.assertIn("- **Premise witness** `x = 7`", md_out)
            self.assertIn("- **Assumptions** `Unbounded integer arithmetic`", md_out)
            self.assertNotIn("**One possible case**", md_out)

            # 2. Offline evidence with :verdict :allow missing :premise-witness -> exit 4 :missing-premise-witness
            missing_pw_ev = (
                f'(dict :id "offline-pos-inc" :verdict :allow :reason :proved :z3-version "4.8.12" '
                f':declaration-digest "{self.OFFLINE_DECL_DIGEST}" '
                f':script-digests (dict :premise "{self.OFFLINE_PREMISE_SCRIPT}" '
                f':negated-conclusion "{self.OFFLINE_NEG_SCRIPT}"))'
            )
            p2, edn2 = emit_lisp_str(tmp_dir, "offline_missing_pw", make_offline_harness(missing_pw_ev))
            self.assertEqual(p2.returncode, 0, p2.stderr)
            rc2, doc2, out2, err2 = run_axiom("evaluate", edn2, env=no_z3_env)
            self.assertEqual(rc2, 4, (out2, err2))
            self.assertEqual(doc2["error"], "invalid")
            self.assertEqual(doc2["details"]["reason"], "missing-premise-witness")

            # 3. Z3-free missing-solver path on standalone `axiom prove` -> exit 5 missing-solver
            standalone_lisp = """
(defformal-suite "missing-z3-suite"
  :declarations
  (vec (defproof-law "p1"
         :sorts (dict :x :int)
         :premise (vec :> :x 0)
         :conclusion (vec :>= :x 1))))
"""
            p3, edn3 = emit_lisp_str(tmp_dir, "missing_z3", standalone_lisp)
            self.assertEqual(p3.returncode, 0, p3.stderr)
            rc3, doc3, out3, err3 = run_axiom("prove", edn3, env=no_z3_env)
            self.assertEqual(rc3, 5, (out3, err3))
            self.assertEqual(doc3["error"], "operational")
            self.assertEqual(doc3["details"]["reason"], "missing-solver")


class TestExclusionsDigestPinningLabelingAndDslGuards(unittest.TestCase):
    """Spec 0020 exclusion digest pinning, evidence-class labeling, escaping, and DSL guards."""

    def test_01_exclusions_digest_pinning_stale_invalidation_and_legacy_parity(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            # Legacy harness omitting :exclusions preserves exact legacy contract/digest from examples/history-checks/review.json
            pass_edn = tmp_dir / "pass.edn"
            self.assertEqual(
                run_cmd([EMIT, "--input", LISP_DSL_CONTRACTS / "pass.lisp", "--format", "edn", "--output", pass_edn]).returncode,
                0,
            )
            _, pass_doc, _, _ = run_axiom("evaluate", pass_edn)
            pinned_review = json.loads((HISTORY_EX / "review.json").read_text(encoding="utf-8"))
            self.assertEqual(pass_doc["contract/digest"], pinned_review[1])

            # Adding/editing/removing :exclusions on system OR harness changes contract/digest and invalidates bound receipts
            def make_bound(sys_excl_str, h_excl_str):
                return f"""
(defparameter *sys*
  (defcompleteness
    :initial "idle"
    :states #("idle" "busy")
    :inputs #("go")
    :outputs #("ok" "rejected")
    :rejections #("rejected")
    :behavior
    (vec (on-state "idle" (responds "go" "ok" "busy"))
         (on-state "busy" (rejects "go")))
    :requirements (vec (must-run "r1" #(#("go" "ok")) :end "busy"))
    {sys_excl_str}))

(defharness "excl-pin"
  :specs (vec (defspec "s1" "r1" :accepted))
  :tasks (vec (deftask "t1" :spec "s1" :scope (set-of "src/") :obligations (set-of "sys")))
  :obligations (vec (defobligation "sys" :finite-system :binding :bound :system *sys* :observation-kind :sys/model))
  {h_excl_str}
  :events (vec)
  :blob-bindings
  (vec (dict :blob "subject" :mode :subject-json)
       (dict :blob "model" :mode :json-row :event-id "ev-m" :observation-kind :sys/model)))
"""

            _, edn_base = emit_lisp_str(tmp_dir, "ex_base", make_bound("", ""))
            _, edn_sys_ex = emit_lisp_str(
                tmp_dir,
                "ex_sys",
                make_bound(':exclusions (vec (defexclusion "se1" :timing "No SLA"))', ""),
            )
            _, edn_h_ex1 = emit_lisp_str(
                tmp_dir,
                "ex_h1",
                make_bound("", ':exclusions (vec (defexclusion "he1" :concurrency "Single writer"))'),
            )
            _, edn_h_ex2 = emit_lisp_str(
                tmp_dir,
                "ex_h2",
                make_bound("", ':exclusions (vec (defexclusion "he1" :concurrency "Updated reason"))'),
            )

            digs = []
            for p in (edn_base, edn_sys_ex, edn_h_ex1, edn_h_ex2):
                _, d, _, _ = run_axiom("evaluate", p)
                digs.append(d["contract/digest"])
            self.assertEqual(len(set(digs)), 4, f"Expected 4 distinct contract digests, got {digs}")

            # Receipt bound to edn_h_ex1 is valid on edn_h_ex1 (exit 0) but stale-contract on edn_h_ex2 (exit 3)
            subj_sha = "sha256:" + "d" * 64
            subj_blob = write_json(tmp_dir / "subj.json", subj_sha)
            model_h1 = write_json(
                tmp_dir / "model_h1.json",
                [
                    digs[2],
                    subj_sha,
                    "idle",
                    [["idle", "go", "ok", "busy"], ["busy", "go", "rejected", "busy"]],
                ],
            )
            rc_ok, _, out_ok, err_ok = run_axiom(
                "evaluate", edn_h_ex1, blobs=[("subject", subj_blob), ("model", model_h1)]
            )
            self.assertEqual(rc_ok, 0, (out_ok, err_ok))
            rc_st, doc_st, out_st, err_st = run_axiom(
                "evaluate", edn_h_ex2, blobs=[("subject", subj_blob), ("model", model_h1)]
            )
            self.assertEqual(rc_st, 3, (out_st, err_st))
            self.assertEqual(ob_by_id(doc_st, "sys")["obligation/report"]["reason"], "stale-contract")

            # inspect-markdown renders ## Declared Exclusions and escapes <script>, <img>, |, `
            inj_lisp = make_bound(
                "",
                ':exclusions (vec (defexclusion "he-inj" :other "Drop <script><img> | `tick`" :scope "a|b"))',
            )
            md_proc, _ = emit_lisp_str(tmp_dir, "ex_inj", inj_lisp, fmt="markdown")
            self.assertEqual(md_proc.returncode, 0, md_proc.stderr)
            before_src = md_proc.stdout.split("## Common Lisp Source", 1)[0]
            self.assertIn("## Declared Exclusions", before_src)
            self.assertNotIn("<script>", before_src)
            self.assertNotIn("<img>", before_src)
            self.assertIn("\\u003Cscript\\u003E", before_src)
            self.assertIn("\\u003Cimg\\u003E", before_src)
            self.assertIn("\\u007C", before_src)
            self.assertIn("\\u0060", before_src)

    def test_02_separate_bounded_labeling_and_markdown_injection_escaping(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            mixed_lisp = """
(defparameter *sys*
  (defcompleteness
    :initial "s0"
    :states #("s0" "s1")
    :inputs #("step")
    :outputs #("ok" "rejected")
    :rejections #("rejected")
    :effects #("log")
    :behavior
    (vec (on-state "s0" (performs "step" "ok" "s1" #("log")))
         (on-state "s1" (performs "step" "rejected" nil)))
    :requirements (vec (must-run "r1" #(#("step" "ok")) :end "s1"))
    :invariants (vec (rejections-preserve-state :assumptions #("Guard <img src=x> | `code`"))
                     (rejections-have-no-effects))
    :exclusions (vec (defexclusion "se1" :timing "Sys <svg onload=1> | `bt`" :scope "clock"))))

(defparameter *concrete*
  (dict :initial "c0"
        :states #("c0" "c1")
        :projection #(#("c0" "s0") #("c1" "s1"))))

(defparameter *rel*
  (defrelation "bounded-rel"
    :domains (dict :k #(1))
    :observations (dict :v :int)
    :invariants (vec (dict :id "pos" :assert #(:>= :v 0)))))

(defharness "mixed-labeling"
  :specs (vec (defspec "s1" "r1" :review-required))
  :tasks (vec (deftask "t-rev" :spec "s1" :obligations (set-of "ob-rev"))
              (deftask "t1" :spec "s1" :depends-on (set-of "t-rev") :scope (set-of "src/")
                :obligations (set-of "ob-rev" "ob-proof" "ob-sys" "ob-ref" "ob-rel" "ob-hist" "ob-test")))
  :obligations
  (vec (defobligation "ob-rev" :contract-review :reviewer "alice" :observation-kind :m/rev)
       (defobligation "ob-proof" :formal-proof
         :suite (defformal-suite "s-p"
                  :declarations (vec (defproof-law "law1"
                                       :sorts (dict :x :int)
                                       :premise #(:> :x 0)
                                       :conclusion #(:>= :x 1)
                                       :assumptions #("Proof <svg> `tick` | pipe")))))
       (defobligation "ob-sys" :finite-system :binding :bound :system *sys* :observation-kind :m/sys)
       (defobligation "ob-ref" :finite-refinement :model "ob-sys" :concrete *concrete* :observation-kind :m/ref)
       (defobligation "ob-rel" :relation-table :relation *rel* :observation-kind :m/rel)
       (defobligation "ob-hist" :history-suite :model "ob-sys"
         :campaign (dict :through 1
                         :controls (vec (dict :id "ctrl1"
                                              :inputs #("step" "step")
                                              :expect #("ok" "s1"))))
         :observation-kind :m/hist)
       (defobligation "ob-test" :test-suite))
  :invariants (vec (definvariant tr-ok #(:seen ?x)))
  :exclusions (vec (defexclusion "he1" :environment "Env <img src=1> & <svg>" :scope "host"))
  :events (vec (dict :id "ev-tr" :type :observation-recorded
                     :payload (dict :kind :m/trace :facts (vec #(:seen 1))))))
"""
            e_proc, mixed_edn = emit_lisp_str(tmp_dir, "mixed_label", mixed_lisp)
            self.assertEqual(e_proc.returncode, 0, e_proc.stderr)
            no_z3_env = make_z3_free_env(tmp_dir)
            rc, doc, out, err = run_axiom("evaluate", mixed_edn, env=no_z3_env)
            self.assertEqual(rc, 3, (out[:500], err[:500]))

            expected_classes = {
                "ob-rev": ("governance-attestation", False),
                "ob-proof": ("formal-proof", False),
                "ob-sys": ("exhaustive-finite-model", False),
                "ob-ref": ("finite-refinement", False),
                "ob-rel": ("bounded-observation", True),
                "ob-hist": ("bounded-observation", True),
                "ob-test": ("bounded-observation", True),
            }
            for oid, (exp_cls, exp_bounded) in expected_classes.items():
                ob = ob_by_id(doc, oid)
                self.assertEqual(ob["obligation/evidence-class"], exp_cls, oid)
                self.assertIs(ob["obligation/bounded?"], exp_bounded, oid)

            md_rc, _, md_out, md_err = run_axiom("evaluate", mixed_edn, fmt="markdown", env=no_z3_env)
            self.assertEqual(md_rc, 3, md_err)
            pos_gov = md_out.index("## Governance attestations")
            pos_formal = md_out.index("## Formal proofs and exhaustive model checks")
            pos_bounded = md_out.index("## Bounded observations")
            self.assertLess(pos_gov, pos_formal)
            self.assertLess(pos_formal, pos_bounded)
            self.assertIn("Passing bounded observations does not establish an unbounded proof.", md_out)
            self.assertIn("Evidence class: `formal-proof` (unbounded-within-model)", md_out)
            self.assertIn("Evidence class: `exhaustive-finite-model` (unbounded-within-model)", md_out)
            self.assertIn("Evidence class: `finite-refinement` (unbounded-within-model)", md_out)
            self.assertIn("Evidence class: `bounded-observation` (bounded)", md_out)
            self.assertIn("### Model invariants", md_out)
            self.assertIn("### Exclusions", md_out)
            self.assertIn("## Declared exclusions", md_out)
            self.assertIn("## Trace invariants", md_out)
            self.assertIn("Evaluated over observed trace facts only.", md_out)

            # Zero unescaped HTML/SVG tags anywhere in Markdown output
            self.assertNotIn("<img", md_out)
            self.assertNotIn("<svg", md_out)
            self.assertNotIn("<script", md_out)
            self.assertIn("\\u003Cimg", md_out)
            self.assertIn("\\u003Csvg", md_out)

    def test_03_cl_dsl_fail_closed_guards_via_emitter(self):
        bad_snippets = [
            (
                "strict_nil",
                """
(defcompleteness :strict? nil
  :states #("s") :inputs #("i") :outputs #("r") :rejections #("r") :initial "s"
  :behavior (vec (on-state "s" (rejects "i")))
  :requirements (vec (must-run "m" #(#("i" "r")))))
""",
            ),
            (
                "strict_false",
                """
(defcompleteness :strict? +ax-false+
  :states #("s") :inputs #("i") :outputs #("r") :rejections #("r") :initial "s"
  :behavior (vec (on-state "s" (rejects "i")))
  :requirements (vec (must-run "m" #(#("i" "r")))))
""",
            ),
            (
                "proof_law_nil",
                '(defproof-law "p" :premise-witness? nil :sorts (dict :x :int) :premise #(:> :x 0) :conclusion #(:>= :x 1))',
            ),
            (
                "proof_law_false",
                '(defproof-law "p" :premise-witness? +ax-false+ :sorts (dict :x :int) :premise #(:> :x 0) :conclusion #(:>= :x 1))',
            ),
            (
                "harness_exclusions_nil",
                '(defharness "p" :exclusions nil)',
            ),
            (
                "performs_dict_effects",
                '(performs "in" "out" "next" (dict :a 1))',
            ),
            (
                "performs_nil_effects",
                '(performs "in" "out" "next" nil)',
            ),
        ]
        with TemporaryDirectory() as tmp:
            for label, src in bad_snippets:
                proc, _ = emit_lisp_str(tmp, label, src)
                self.assertEqual(proc.returncode, 4, (label, proc.returncode, proc.stdout, proc.stderr))


if __name__ == "__main__":
    unittest.main()
