"""Spec 0021 (Visual Failure Review & Declarative Failure Injection) E2E acceptance suite."""

import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest


ROOT = Path(__file__).resolve().parents[1]
AXIOM = ROOT / "scripts/axiom"
EMIT = ROOT / "scripts/axiom-dsl-emit"
CONTRACTS = ROOT / "examples/visual-failure-review/contracts"
FAILOVER_LISP = CONTRACTS / "failover_service.lisp"
FAILOVER_EDN = CONTRACTS / "failover_service.edn"
PROBE_PY = CONTRACTS / "probe.py"
HISTORY_EX = ROOT / "examples/history-checks"
DEF_COMP_QUEUE = ROOT / "examples/define-completeness/contracts/queue_gate.lisp"
SYNTH_V1_ALLOW = ROOT / "examples/synthetic-project/allow.edn"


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


def run_axiom(command, input_path=None, *, fmt="json", blobs=(), extra=(), env=None):
    args = [AXIOM, command]
    if input_path is not None:
        args.extend(["--input", input_path])
    if fmt is not None:
        args.extend(["--format", fmt])
    args.extend(extra)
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


def write_json(path, value):
    p = Path(path)
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(json.dumps(value) + "\n", encoding="utf-8")
    return p


def extract_embedded_review_json(html_text):
    m = re.search(
        r'<script\s+type="application/json"\s+id="axiom-review-data">(.*?)</script>',
        html_text,
        re.S,
    )
    if not m:
        raise AssertionError("Missing <script type=\"application/json\" id=\"axiom-review-data\"> block")
    return m.group(1), json.loads(m.group(1))


def assert_offline_html_invariants(tc, html_text):
    tc.assertTrue(html_text.startswith("<!DOCTYPE html>"), html_text[:120])
    tc.assertIn(
        '<meta http-equiv="Content-Security-Policy" '
        'content="default-src \'none\'; script-src \'unsafe-inline\'; style-src \'unsafe-inline\'; base-uri \'none\'">',
        html_text,
    )
    tc.assertIn(
        "Verdicts are computed exclusively by Axiom&#39;s offline evaluator; this visual view is advisory."
        if "Axiom&#39;s" in html_text
        else "Verdicts are computed exclusively by Axiom's offline evaluator; this visual view is advisory.",
        html_text,
    )
    for forbidden in (
        ".innerHTML",
        ".outerHTML",
        "insertAdjacentHTML",
        "document.write",
        "eval(",
        "new Function",
        "http://",
        "https://",
    ):
        tc.assertNotIn(forbidden, html_text, f"Forbidden token {forbidden!r} in offline HTML")


class TestRunnableFailoverServiceExample(unittest.TestCase):
    """End-to-end verification of examples/visual-failure-review/contracts/failover_service.lisp + probe.py."""

    def test_01_emit_validate_healthy_and_all_probe_modes(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            edn_path = tmp_dir / "failover_service.edn"
            emit_proc = run_cmd([EMIT, "--input", FAILOVER_LISP, "--format", "edn", "--output", edn_path])
            self.assertEqual(emit_proc.returncode, 0, emit_proc.stderr)
            self.assertEqual(emit_proc.stdout, "")

            # inspect-markdown surfaces Declared Architecture and Fault Injection Campaigns
            md_emit = run_cmd([EMIT, "--input", FAILOVER_LISP, "--format", "markdown"])
            self.assertEqual(md_emit.returncode, 0, md_emit.stderr)
            self.assertIn("## Declared Architecture", md_emit.stdout)
            self.assertIn("## Fault Injection Campaigns", md_emit.stdout)
            self.assertIn("`recovery-controller`", md_emit.stdout)
            self.assertIn("`detect-write-effect-leak`", md_emit.stdout)

            # validate exits 0
            v_rc, v_doc, v_out, v_err = run_axiom("validate", edn_path)
            self.assertEqual(v_rc, 0, (v_out, v_err))
            self.assertTrue(v_doc["valid?"])

            # Missing blobs -> :defer (3)
            d_rc, d_doc, d_out, d_err = run_axiom("evaluate", edn_path)
            self.assertEqual(d_rc, 3, (d_out, d_err))
            self.assertEqual(d_doc["verdict"], "defer")
            cdig = d_doc["contract/digest"]
            self.assertIn(cdig, md_emit.stdout)

            # Healthy probe receipts
            good_dir = tmp_dir / "healthy"
            p_ok = run_cmd(
                [sys.executable, "-I", PROBE_PY, "--contract-digest", cdig, "--out-dir", good_dir]
            )
            self.assertEqual(p_ok.returncode, 0, p_ok.stderr)
            good_blobs = [
                ("subject", good_dir / "subject.json"),
                ("model", good_dir / "model.json"),
                ("faults", good_dir / "faults.json"),
            ]

            # Without Z3 -> :defer (3) on proofs, while behavior & faults are satisfied
            no_z3_env = make_z3_free_env(tmp_dir)
            nz_rc, nz_doc, nz_out, nz_err = run_axiom(
                "evaluate", edn_path, blobs=good_blobs, env=no_z3_env
            )
            self.assertEqual(nz_rc, 3, (nz_out, nz_err))
            self.assertEqual(ob_by_id(nz_doc, "behavior")["obligation/truth"], "satisfied")
            self.assertEqual(ob_by_id(nz_doc, "faults")["obligation/truth"], "satisfied")
            self.assertEqual(ob_by_id(nz_doc, "faults")["obligation/evidence-class"], "bounded-observation")
            self.assertTrue(ob_by_id(nz_doc, "faults")["obligation/bounded?"])
            self.assertEqual(ob_by_id(nz_doc, "proofs")["obligation/truth"], "unknown")

            # Live pinned Z3 -> :allow (0), JSON + Markdown + HTML + review + agent-gate
            z3_bin, z3_ver = find_z3()
            if require_z3_enabled():
                self.assertTrue(z3_bin and z3_ver, "AXIOM_REQUIRE_Z3=1 requires live z3 binary")
            if z3_bin and z3_ver:
                z3_flags = ("--z3", z3_bin, "--require-z3-version", z3_ver)
                ok_rc, ok_doc, ok_out, ok_err = run_axiom(
                    "evaluate", edn_path, blobs=good_blobs, extra=z3_flags
                )
                self.assertEqual(ok_rc, 0, (ok_out[:600], ok_err[:600]))
                self.assertEqual(ok_doc["verdict"], "allow")
                self.assertEqual(ob_by_id(ok_doc, "behavior")["obligation/evidence-class"], "exhaustive-finite-model")
                self.assertFalse(ob_by_id(ok_doc, "behavior")["obligation/bounded?"])
                self.assertEqual(ob_by_id(ok_doc, "faults")["obligation/evidence-class"], "bounded-observation")
                self.assertTrue(ob_by_id(ok_doc, "faults")["obligation/bounded?"])
                self.assertEqual(ob_by_id(ok_doc, "faults")["obligation/report"]["reason"], "fault-campaign-verified")
                self.assertEqual(ob_by_id(ok_doc, "faults")["obligation/report"]["detected"], 2)
                self.assertEqual(ob_by_id(ok_doc, "faults")["obligation/report"]["tolerated"], 2)
                self.assertEqual(ob_by_id(ok_doc, "proofs")["obligation/evidence-class"], "formal-proof")
                proof_decl = next(
                    d
                    for d in ob_by_id(ok_doc, "proofs")["obligation/report"]["declarations"]
                    if d["id"] == "promotion-epoch-strictly-exceeds-fenced-primary"
                )
                self.assertIsInstance(proof_decl["premise-witness"], dict)
                self.assertEqual(
                    set(proof_decl["premise-witness"].keys()),
                    {"old-epoch", "fenced-epoch", "new-epoch"},
                )

                # evaluate --format markdown
                md_rc, _, md_out, md_err = run_axiom(
                    "evaluate", edn_path, fmt="markdown", blobs=good_blobs, extra=z3_flags
                )
                self.assertEqual(md_rc, 0, md_err)
                self.assertIn("## C4 Architecture", md_out)
                self.assertIn("## Formal proofs and exhaustive model checks", md_out)
                self.assertIn("## Bounded observations", md_out)
                self.assertIn("Passing bounded observations does not establish an unbounded proof.", md_out)
                self.assertIn("## Declared exclusions", md_out)
                self.assertIn("Fault injection", md_out)

                # evaluate --format html and review --format json|markdown|html
                eh_rc, _, eh_out, eh_err = run_axiom(
                    "evaluate", edn_path, fmt="html", blobs=good_blobs, extra=z3_flags
                )
                self.assertEqual(eh_rc, 0, eh_err)
                assert_offline_html_invariants(self, eh_out)
                _, eh_data = extract_embedded_review_json(eh_out)

                rj_rc, rj_doc, rj_out, rj_err = run_axiom(
                    "review", edn_path, fmt="json", blobs=good_blobs, extra=z3_flags
                )
                self.assertEqual(rj_rc, 0, (rj_out[:300], rj_err))
                self.assertTrue(rj_doc["advisory"])
                self.assertEqual(rj_doc["verdict"], "allow")
                self.assertEqual(rj_doc["decision/id"], ok_doc["decision/id"])
                self.assertEqual(rj_doc["failures"], [])
                self.assertEqual(len(rj_doc["components"]), 3)
                self.assertEqual(len(rj_doc["operations"]), 4)
                self.assertEqual(eh_data, rj_doc)

                rh_rc, _, rh_out, rh_err = run_axiom(
                    "review", edn_path, fmt="html", blobs=good_blobs, extra=z3_flags
                )
                self.assertEqual(rh_rc, 0, rh_err)
                assert_offline_html_invariants(self, rh_out)
                _, rh_data = extract_embedded_review_json(rh_out)
                self.assertEqual(rh_data, rj_doc)

                rm_rc, _, rm_out, rm_err = run_axiom(
                    "review", edn_path, fmt="markdown", blobs=good_blobs, extra=z3_flags
                )
                self.assertEqual(rm_rc, 0, rm_err)
                self.assertIn("# C4 architecture & failure-injection review for", rm_out)
                self.assertIn("No violated obligations.", rm_out)

                # agent-gate approve
                ag_rc, ag_doc, ag_out, ag_err = run_axiom(
                    "agent-gate",
                    edn_path,
                    blobs=good_blobs,
                    extra=(*z3_flags, "--protocol", "claude-stop-hook"),
                )
                self.assertEqual(ag_rc, 0, (ag_out, ag_err))
                self.assertEqual(ag_doc["decision"], "approve")

            # Helper to run mutated probe and inspect both evaluate & review (without requiring Z3)
            def eval_and_review_mode(flag, expected_eval_rc):
                mdir = tmp_dir / flag.lstrip("-")
                pr = run_cmd(
                    [sys.executable, "-I", PROBE_PY, "--contract-digest", cdig, flag, "--out-dir", mdir]
                )
                self.assertEqual(pr.returncode, 0, (flag, pr.stderr))
                mblobs = [
                    ("subject", mdir / "subject.json"),
                    ("model", mdir / "model.json"),
                    ("faults", mdir / "faults.json"),
                ]
                erc, edoc, eout, eerr = run_axiom("evaluate", edn_path, blobs=mblobs, env=no_z3_env)
                self.assertEqual(erc, expected_eval_rc, (flag, eout[:400], eerr[:400]))
                rrc, rdoc, rout, rerr = run_axiom("review", edn_path, blobs=mblobs, env=no_z3_env)
                self.assertEqual(rrc, 0, (flag, rout[:400], rerr[:400]))
                self.assertEqual(rdoc["decision/id"], edoc["decision/id"])
                self.assertEqual(rdoc["verdict"], edoc["verdict"])
                return edoc, rdoc, mblobs

            # 1. --broken-promotion: exit 2, BFS shortest replay serving -> down -> waiting -> promote,
            #    responsible component recovery-controller + probe.py code pointer
            _, bp_rev, bp_blobs = eval_and_review_mode("--broken-promotion", 2)
            self.assertEqual(len(bp_rev["failures"]), 1)
            bp_fail = bp_rev["failures"][0]
            self.assertEqual(bp_fail["obligation-id"], "behavior")
            self.assertEqual(bp_fail["reason"], "transition-mismatch")
            self.assertEqual(bp_fail["failing-input"], "promote")
            self.assertFalse(bp_fail.get("unreachable-from-initial?", False))
            replay = bp_fail["shortest-replay"]
            self.assertEqual(len(replay), 3)
            self.assertEqual(
                [(s["before"], s["input"], s["actual-next"], s["mismatch?"]) for s in replay],
                [
                    ("serving", "heartbeat-loss", "down", False),
                    ("down", "fence", "waiting", False),
                    ("waiting", "promote", "waiting", True),
                ],
            )
            last_step = replay[-1]
            self.assertEqual(last_step["expected-reply"], "promoted")
            self.assertEqual(last_step["actual-reply"], "rejected")
            self.assertEqual(last_step["expected-next"], "serving")
            self.assertEqual(last_step["actual-next"], "waiting")
            self.assertEqual(last_step["expected-effects"], ["fence-old-primary", "wal-append", "reply"])
            self.assertEqual(last_step["actual-effects"], [])
            self.assertEqual(bp_fail["component"]["id"], "recovery-controller")
            self.assertEqual(
                bp_fail["component"]["code"],
                {
                    "file": "examples/visual-failure-review/contracts/probe.py",
                    "symbol": "handle_promote",
                    "lines": "L39-L45",
                },
            )
            self.assertIn("failover-and-promote", bp_fail["affected-requirements"])
            self.assertIn("faults", bp_fail["related-obligations"])
            comp_status = {c["id"]: c["status"] for c in bp_rev["components"]}
            self.assertEqual(comp_status["recovery-controller"], "failed")

            # Verify evaluate --format html returns exit 2 and embeds exact review JSON
            bph_rc, _, bph_out, bph_err = run_axiom(
                "evaluate", edn_path, fmt="html", blobs=bp_blobs, env=no_z3_env
            )
            self.assertEqual(bph_rc, 2, bph_err)
            assert_offline_html_invariants(self, bph_out)
            _, bph_data = extract_embedded_review_json(bph_out)
            self.assertEqual(bph_data, bp_rev)

            # Verify review --format markdown renders C4 failed class + shortest sequenceDiagram + code pointer
            bpm_rc, _, bpm_out, bpm_err = run_axiom(
                "review", edn_path, fmt="markdown", blobs=bp_blobs, env=no_z3_env
            )
            self.assertEqual(bpm_rc, 0, bpm_err)
            self.assertIn("## Shortest witnessed failures", bpm_out)
            self.assertIn("sequenceDiagram", bpm_out)
            self.assertIn("class C2 failed", bpm_out)
            self.assertIn("handle_promote", bpm_out)
            self.assertIn("L39-L45", bpm_out)

            # 2. --surviving-fault -> exit 2, :fault-survived
            sf_eval, sf_rev, _ = eval_and_review_mode("--surviving-fault", 2)
            self.assertEqual(ob_by_id(sf_eval, "faults")["obligation/report"]["reason"], "fault-survived")
            sf_fail = sf_rev["failures"][0]
            self.assertEqual(sf_fail["obligation-id"], "faults")
            self.assertEqual(sf_fail["reason"], "fault-survived")
            self.assertEqual(sf_fail["component"]["id"], "write-ingress")
            self.assertEqual(sf_fail["fault-context"]["scenario-id"], "detect-write-effect-leak")
            self.assertEqual(sf_fail["fault-context"]["inject-at"], 2)
            self.assertTrue(sf_fail["shortest-replay"][1]["injected?"])
            self.assertTrue(sf_fail["shortest-replay"][1]["mismatch?"])

            # 3. --trailing-fault-mismatch -> exit 2, :wrong-fault-symptom at step 3 > inject-at 2
            tf_eval, tf_rev, _ = eval_and_review_mode("--trailing-fault-mismatch", 2)
            tf_rep = ob_by_id(tf_eval, "faults")["obligation/report"]
            self.assertEqual(tf_rep["reason"], "wrong-fault-symptom")
            self.assertEqual(tf_rep["counterexample"]["step"], 3)
            self.assertEqual(tf_rep["counterexample"]["inject-at"], 2)
            tf_fail = tf_rev["failures"][0]
            self.assertEqual(len(tf_fail["shortest-replay"]), 3)
            self.assertTrue(tf_fail["shortest-replay"][1]["injected?"])
            self.assertFalse(tf_fail["shortest-replay"][1]["mismatch?"])
            self.assertTrue(tf_fail["shortest-replay"][2]["mismatch?"])
            self.assertEqual(tf_fail["component"]["id"], "health-monitor")

            # 4. --recovery-failed -> exit 2, :recovery-failed
            rf_eval, rf_rev, _ = eval_and_review_mode("--recovery-failed", 2)
            self.assertEqual(ob_by_id(rf_eval, "faults")["obligation/report"]["reason"], "recovery-failed")
            rf_fail = rf_rev["failures"][0]
            self.assertEqual(rf_fail["fault-context"]["scenario-id"], "tolerate-crash-recovery-promote")
            self.assertEqual(rf_fail["component"]["id"], "recovery-controller")

            # 5. --effect-leak -> exit 2, :recovery-failed with leaked wal-append effect
            el_eval, el_rev, _ = eval_and_review_mode("--effect-leak", 2)
            self.assertEqual(ob_by_id(el_eval, "faults")["obligation/report"]["reason"], "recovery-failed")
            el_fail = el_rev["failures"][0]
            self.assertEqual(el_fail["fault-context"]["scenario-id"], "tolerate-partition-fence")
            self.assertEqual(el_fail["shortest-replay"][-1]["expected-effects"], [])
            self.assertEqual(el_fail["shortest-replay"][-1]["actual-effects"], ["wal-append"])
            self.assertEqual(el_fail["component"]["id"], "write-ingress")

            # 6. --stale-receipt -> exit 3, :stale-contract
            st_eval, _, _ = eval_and_review_mode("--stale-receipt", 3)
            self.assertEqual(ob_by_id(st_eval, "behavior")["obligation/report"]["reason"], "stale-contract")
            self.assertEqual(ob_by_id(st_eval, "faults")["obligation/report"]["reason"], "stale-contract")
            self.assertEqual(len(ob_by_id(st_eval, "faults")["obligation/report"]["missing"]), 8)

            # 7. --missing-baseline -> exit 3, :no-baseline
            mb_eval, _, _ = eval_and_review_mode("--missing-baseline", 3)
            mb_rep = ob_by_id(mb_eval, "faults")["obligation/report"]
            self.assertEqual(mb_rep["reason"], "missing-fault-runs")
            sc0 = next(s for s in mb_rep["scenarios"] if s["id"] == "detect-write-effect-leak")
            self.assertEqual(sc0["status"], "no-baseline")
            self.assertIn(["detect-write-effect-leak", "baseline"], mb_rep["missing"])

    def test_02_unreachable_state_and_other_obligation_failure_projections(self):
        """Verify unreachable-from-initial direct replay and requirement-violated/relation-table projections."""
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            # System with an unreachable state "orphan" so transition-mismatch on orphan sets unreachable-from-initial?
            unreach_edn = (
                '{:schema/version 2 :project/id "synth-unreach" '
                ':specs [{:id "s1" :revision "r1" :state :accepted :approval nil}] '
                ':tasks [{:id "t1" :spec "s1" :depends-on #{} :scope #{"src/"} :obligations #{"sys" "rel"}}] '
                ':architecture {:system {:name "Unreach Sys" :purpose "Test unreachable state replay"} '
                ':container {:name "Core" :technology "CL" :purpose "Runs state machine"} '
                ':model "sys" '
                ':components [{:id "c-main" :name "Main Comp" :purpose "Owns step" :caller "User" '
                ':relationship "Calls" :inputs ["step"] :obligations ["sys" "rel"] '
                ':code {:file "src/core.py" :symbol "run_step" :lines "L1-L10"}}]} '
                ':obligations ['
                '{:id "sys" :kind :finite-system :observation-kind :sys/model '
                ':system {:states ["alive" "orphan"] :inputs ["step"] :outputs ["ok" "bad"] '
                ':initial "alive" '
                ':transitions [["alive" "step" "ok" "alive"] ["orphan" "step" "ok" "orphan"]] '
                ':requirements [{:id "r-alive" :kind :possible :trace [["step" "ok"]] :end "alive"}]}} '
                '{:id "rel" :kind :relation-table :observation-kind :sys/rel '
                ':relation {:schema/version 1 :id "r1" :domains {:x [1]} :observations {:y :int} '
                ':invariants [{:id "y-pos" :assert [:> :y 0]}]}}'
                '] :rules [] :invariants [] :gates [] :events [] :required-observations #{} '
                ':blob-bindings ['
                '{:blob "model" :mode :json-row :event-id "ev-m" :observation-kind :sys/model} '
                '{:blob "rel" :mode :json-tuple-rows :event-id "ev-r" :observation-kind :sys/rel :fields [:x :y]}'
                ']}\n'
            )
            p = tmp_dir / "unreach.edn"
            p.write_text(unreach_edn, encoding="utf-8")
            m_blob = write_json(
                tmp_dir / "m.json",
                ["alive", [["alive", "step", "ok", "alive"], ["orphan", "step", "bad", "orphan"]]],
            )
            r_blob = write_json(tmp_dir / "r.json", [[1, 0]])
            erc, _, eout, eerr = run_axiom("evaluate", p, blobs=[("model", m_blob), ("rel", r_blob)])
            self.assertEqual(erc, 2, (eout, eerr))
            rrc, rdoc, rout, rerr = run_axiom("review", p, blobs=[("model", m_blob), ("rel", r_blob)])
            self.assertEqual(rrc, 0, (rout, rerr))
            sys_fail = next(f for f in rdoc["failures"] if f["obligation-id"] == "sys")
            self.assertTrue(sys_fail["unreachable-from-initial?"])
            self.assertEqual(len(sys_fail["shortest-replay"]), 1)
            self.assertEqual(sys_fail["shortest-replay"][0]["before"], "orphan")
            self.assertEqual(sys_fail["component"]["id"], "c-main")
            rel_fail = next(f for f in rdoc["failures"] if f["obligation-id"] == "rel")
            self.assertEqual(rel_fail["failed-rule"], "y-pos")
            self.assertEqual(rel_fail["witness"], {"x": 1, "y": 0})
            self.assertEqual(rel_fail["component"]["id"], "c-main")


class TestArchitectureValidationAndDigestPinning(unittest.TestCase):
    """Spec 0021 C4 :architecture static validation and conditional contract/digest pinning."""

    def _make_harness(self, arch_edn, *, extra_obs=""):
        return (
            '{:schema/version 2 :project/id "synth-arch" '
            ':specs [{:id "s1" :revision "r1" :state :accepted :approval nil}] '
            ':tasks [{:id "t1" :spec "s1" :depends-on #{} :scope #{"src/"} :obligations #{"sys"}}] '
            f'{arch_edn} '
            ':obligations ['
            '{:id "sys" :kind :finite-system :observation-kind :sys/model '
            ':system {:states ["idle" "busy"] :inputs ["start" "stop"] :outputs ["ok" "rejected"] '
            ':initial "idle" '
            ':transitions [["idle" "start" "ok" "busy"] ["idle" "stop" "rejected" "idle"] '
            '["busy" "start" "rejected" "busy"] ["busy" "stop" "ok" "idle"]] '
            ':requirements [{:id "c" :kind :possible :trace [["start" "ok"] ["stop" "ok"]] :end "idle"}]}}'
            f'{extra_obs}] '
            ':rules [] :invariants [] :gates [] :events [] :required-observations #{}}\n'
        )

    def _valid_arch(self, *, comp_name="Controller", code_edn=':code {:file "src/ctrl.py" :symbol "dispatch" :lines "L1-L20"}'):
        return (
            ':architecture {:system {:name "Sys" :purpose "Demo"} '
            ':container {:name "Svc" :technology "Python" :purpose "Runs ops"} '
            ':components ['
            '{:id "c1" :name "' + comp_name + '" :purpose "Handles ops" :caller "Client" '
            ':relationship "Calls" :inputs ["start" "stop"] :obligations ["sys"] ' + code_edn + '}'
            ']}'
        )

    def test_01_architecture_static_rejections(self):
        cases = [
            (
                "missing_owner",
                ':architecture {:system {:name "S" :purpose "P"} :container {:name "C" :technology "T" :purpose "P"} '
                ':components [{:id "c1" :name "A" :purpose "P" :caller "U" :relationship "R" :inputs ["start"]}]}',
                "",
                "missing-component-owner",
            ),
            (
                "ambiguous_owner",
                ':architecture {:system {:name "S" :purpose "P"} :container {:name "C" :technology "T" :purpose "P"} '
                ':components [{:id "c1" :name "A" :purpose "P" :caller "U" :relationship "R" :inputs ["start" "stop"]} '
                '{:id "c2" :name "B" :purpose "P" :caller "U" :relationship "R" :inputs ["start"]}]}',
                "",
                "ambiguous-component-owner",
            ),
            (
                "unknown_input",
                ':architecture {:system {:name "S" :purpose "P"} :container {:name "C" :technology "T" :purpose "P"} '
                ':components [{:id "c1" :name "A" :purpose "P" :caller "U" :relationship "R" :inputs ["start" "stop" "bogus"]}]}',
                "",
                "unknown-component-input",
            ),
            (
                "empty_inputs",
                ':architecture {:system {:name "S" :purpose "P"} :container {:name "C" :technology "T" :purpose "P"} '
                ':components [{:id "c1" :name "A" :purpose "P" :caller "U" :relationship "R" :inputs []}]}',
                "",
                "empty-component-inputs",
            ),
            (
                "dup_input",
                ':architecture {:system {:name "S" :purpose "P"} :container {:name "C" :technology "T" :purpose "P"} '
                ':components [{:id "c1" :name "A" :purpose "P" :caller "U" :relationship "R" :inputs ["start" "start"]}]}',
                "",
                "duplicate-component-input",
            ),
            (
                "dup_id",
                ':architecture {:system {:name "S" :purpose "P"} :container {:name "C" :technology "T" :purpose "P"} '
                ':components [{:id "c1" :name "A" :purpose "P" :caller "U" :relationship "R" :inputs ["start"]} '
                '{:id "c1" :name "B" :purpose "P" :caller "U" :relationship "R" :inputs ["stop"]}]}',
                "",
                "duplicate-component-id",
            ),
            (
                "dup_name",
                ':architecture {:system {:name "S" :purpose "P"} :container {:name "C" :technology "T" :purpose "P"} '
                ':components [{:id "c1" :name "Same" :purpose "P" :caller "U" :relationship "R" :inputs ["start"]} '
                '{:id "c2" :name "Same" :purpose "P" :caller "U" :relationship "R" :inputs ["stop"]}]}',
                "",
                "duplicate-component-name",
            ),
            (
                "unknown_ob",
                ':architecture {:system {:name "S" :purpose "P"} :container {:name "C" :technology "T" :purpose "P"} '
                ':components [{:id "c1" :name "A" :purpose "P" :caller "U" :relationship "R" :inputs ["start" "stop"] :obligations ["nope"]}]}',
                "",
                "unknown-component-obligation",
            ),
            (
                "unknown_model",
                ':architecture {:system {:name "S" :purpose "P"} :container {:name "C" :technology "T" :purpose "P"} '
                ':model "nope" :components [{:id "c1" :name "A" :purpose "P" :caller "U" :relationship "R" :inputs ["start" "stop"]}]}',
                "",
                "unknown-architecture-model",
            ),
            (
                "ambiguous_model",
                ':architecture {:system {:name "S" :purpose "P"} :container {:name "C" :technology "T" :purpose "P"} '
                ':components [{:id "c1" :name "A" :purpose "P" :caller "U" :relationship "R" :inputs ["start" "stop"]}]}',
                ' {:id "sys2" :kind :finite-system :observation-kind :sys/model2 '
                ':system {:states ["idle" "busy"] :inputs ["start" "stop"] :outputs ["ok" "rejected"] '
                ':initial "idle" :transitions [["idle" "start" "ok" "busy"] ["idle" "stop" "rejected" "idle"] '
                '["busy" "start" "rejected" "busy"] ["busy" "stop" "ok" "idle"]] '
                ':requirements [{:id "c2" :kind :possible :trace [["start" "ok"]] :end "busy"}]}}',
                "ambiguous-architecture-model",
            ),
            (
                "code_path_dotdot",
                self._valid_arch(code_edn=':code {:file "../etc/passwd" :symbol "f"}'),
                "",
                "invalid-code-path",
            ),
            (
                "code_path_abs",
                self._valid_arch(code_edn=':code {:file "/etc/passwd" :symbol "f"}'),
                "",
                "invalid-code-path",
            ),
            (
                "code_path_backslash",
                self._valid_arch(code_edn=':code {:file "src\\\\ctrl.py" :symbol "f"}'),
                "",
                "invalid-code-path",
            ),
            (
                "code_symbol_xss",
                self._valid_arch(code_edn=':code {:file "src/ctrl.py" :symbol "<script>"}'),
                "",
                "invalid-code-symbol",
            ),
            (
                "code_lines_reversed",
                self._valid_arch(code_edn=':code {:file "src/ctrl.py" :symbol "f" :lines "L20-L10"}'),
                "",
                "invalid-code-lines",
            ),
            (
                "code_lines_zero",
                self._valid_arch(code_edn=':code {:file "src/ctrl.py" :symbol "f" :lines "L0"}'),
                "",
                "invalid-code-lines",
            ),
        ]
        with TemporaryDirectory() as tmp:
            for name, arch, extra_obs, expected_reason in cases:
                p = Path(tmp) / f"{name}.edn"
                p.write_text(self._make_harness(arch, extra_obs=extra_obs), encoding="utf-8")
                rc, doc, out, err = run_axiom("validate", p)
                self.assertEqual(rc, 4, (name, out, err))
                self.assertEqual(doc["error"], "invalid", (name, doc))
                self.assertEqual(doc["details"]["reason"], expected_reason, (name, doc))

    def test_02_conditional_architecture_digest_pinning_and_legacy_compatibility(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            p_no_arch = tmp_dir / "no_arch.edn"
            p_arch_a = tmp_dir / "arch_a.edn"
            p_arch_b = tmp_dir / "arch_b.edn"
            p_arch_c = tmp_dir / "arch_c.edn"

            p_no_arch.write_text(self._make_harness(""), encoding="utf-8")
            p_arch_a.write_text(self._make_harness(self._valid_arch(comp_name="Controller A")), encoding="utf-8")
            p_arch_b.write_text(self._make_harness(self._valid_arch(comp_name="Controller B")), encoding="utf-8")
            p_arch_c.write_text(
                self._make_harness(
                    self._valid_arch(
                        comp_name="Controller A",
                        code_edn=':code {:file "src/ctrl.py" :symbol "dispatch" :lines "L1-L25"}',
                    )
                ),
                encoding="utf-8",
            )

            digs = []
            for p in (p_no_arch, p_arch_a, p_arch_b, p_arch_c):
                rc, doc, out, err = run_axiom("evaluate", p)
                self.assertEqual(rc, 3, (p.name, out, err))
                digs.append(doc["contract/digest"])
            self.assertEqual(len(set(digs)), 4, f"Expected 4 distinct digests, got {digs}")

            # Legacy Spec 0018/0019 pinned history-checks digest remains unchanged
            pinned_review = json.loads((HISTORY_EX / "review.json").read_text(encoding="utf-8"))
            pinned_digest = pinned_review[1]
            pass_lisp = ROOT / "examples/lisp-project-dsl/contracts/pass.lisp"
            em_edn = tmp_dir / "pass.edn"
            ep = run_cmd([EMIT, "--input", pass_lisp, "--format", "edn", "--output", em_edn])
            self.assertEqual(ep.returncode, 0, ep.stderr)
            _, pass_doc, _, _ = run_axiom("evaluate", em_edn)
            self.assertEqual(pass_doc["contract/digest"], pinned_digest)


class TestFaultInjectionStaticAndRuntime(unittest.TestCase):
    """Spec 0021 :fault-injection static validation, 8 fault kinds, and runtime receipts."""

    def _base_fault_harness(
        self,
        campaign_edn,
        *,
        arch_edn=None,
        binding=":bound",
        with_effects=True,
        faults_first=False,
    ):
        if arch_edn is None:
            arch_edn = (
                ':architecture {:system {:name "S" :purpose "P"} '
                ':container {:name "C" :technology "Py" :purpose "P"} :model "sys" '
                ':components ['
                '{:id "c-start" :name "Start" :purpose "P" :caller "U" :relationship "R" :inputs ["start"]} '
                '{:id "c-stop" :name "Stop" :purpose "P" :caller "U" :relationship "R" :inputs ["stop"]}]}'
            )
        if with_effects:
            sys_edn = (
                '{:states ["idle" "busy"] :inputs ["start" "stop"] :outputs ["ok" "rejected"] '
                ':rejections ["rejected"] :effects ["wal"] :initial "idle" '
                ':transitions [["idle" "start" "ok" "busy" ["wal"]] '
                '["idle" "stop" "rejected" "idle" []] '
                '["busy" "start" "rejected" "busy" []] '
                '["busy" "stop" "ok" "idle" ["wal"]]] '
                ':requirements [{:id "r1" :kind :possible :trace [["start" "ok"] ["stop" "ok"]] :end "idle"}]}'
            )
        else:
            sys_edn = (
                '{:states ["idle" "busy"] :inputs ["start" "stop"] :outputs ["ok" "rejected"] '
                ':initial "idle" '
                ':transitions [["idle" "start" "ok" "busy"] ["idle" "stop" "rejected" "idle"] '
                '["busy" "start" "rejected" "busy"] ["busy" "stop" "ok" "idle"]] '
                ':requirements [{:id "r1" :kind :possible :trace [["start" "ok"] ["stop" "ok"]] :end "idle"}]}'
            )
        sys_ob = (
            f'{{:id "sys" :kind :finite-system :binding {binding} :observation-kind :sys/model :system {sys_edn}}}'
        )
        flt_ob = (
            f'{{:id "faults" :kind :fault-injection :model "sys" :observation-kind :sys/faults :campaign {campaign_edn}}}'
        )
        obs = f'{flt_ob} {sys_ob}' if faults_first else f'{sys_ob} {flt_ob}'
        return (
            '{:schema/version 2 :project/id "synth-faults" '
            ':specs [{:id "s1" :revision "r1" :state :accepted :approval nil}] '
            ':tasks [{:id "t1" :spec "s1" :depends-on #{} :scope #{"src/"} :obligations #{"sys" "faults"}}] '
            f'{arch_edn} '
            f':obligations [{obs}] '
            ':rules [] :invariants [] :gates [] :events [] :required-observations #{} '
            ':blob-bindings ['
            '{:blob "subject" :mode :subject-json} '
            '{:blob "model" :mode :json-row :event-id "ev-m" :observation-kind :sys/model} '
            '{:blob "faults" :mode :json-row :event-id "ev-f" :observation-kind :sys/faults}'
            ']}\n'
        )

    def test_01_all_eight_fault_kinds_and_static_rejection_reasons(self):
        all_8 = (
            "wrong-reply",
            "state-corruption",
            "effect-leak",
            "effect-omission",
            "stale-state",
            "crash-recovery",
            "partition",
            "invariant-breach",
        )
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            # 1. All 8 fault kinds valid in one campaign (even when :fault-injection is declared BEFORE :finite-system)
            sc_items = []
            for idx, fk in enumerate(all_8):
                sc_items.append(
                    f'{{:id "sc-{idx}" :fault-kind :{fk} :mode :detect-fault :component "c-start" '
                    f':inputs ["start"] :inject-at 1 :expect-fault ["rejected" "idle" []]}}'
                )
            req_kinds = " ".join(f":{fk}" for fk in all_8)
            camp_all8 = f'{{:required-fault-kinds [{req_kinds}] :scenarios [{" ".join(sc_items)}]}}'
            p_all8 = tmp_dir / "all8.edn"
            p_all8.write_text(self._base_fault_harness(camp_all8, faults_first=True), encoding="utf-8")
            rc, doc, out, err = run_axiom("validate", p_all8)
            self.assertEqual(rc, 0, (out, err))
            self.assertTrue(doc["valid?"])

            # 2. Static rejections
            bad_cases = [
                (
                    "unknown_fault_kind",
                    '{:scenarios [{:id "s1" :fault-kind :cosmic-ray :mode :detect-fault :inputs ["start"] :inject-at 1 :expect-fault ["rejected" "idle" []]}]}',
                    None,
                    ":bound",
                    "invalid-fault-kind",
                ),
                (
                    "noop_fault_scenario",
                    '{:scenarios [{:id "s1" :fault-kind :wrong-reply :mode :detect-fault :inputs ["start"] :inject-at 1 :expect-fault ["ok" "busy" ["wal"]]}]}',
                    None,
                    ":bound",
                    "noop-fault-scenario",
                ),
                (
                    "invalid_inject_at",
                    '{:scenarios [{:id "s1" :fault-kind :wrong-reply :mode :detect-fault :inputs ["start"] :inject-at 2 :expect-fault ["rejected" "idle" []]}]}',
                    None,
                    ":bound",
                    "invalid-inject-at",
                ),
                (
                    "invalid_mode_fields",
                    '{:scenarios [{:id "s1" :fault-kind :wrong-reply :mode :detect-fault :inputs ["start"] :inject-at 1 :expect-recovery [["ok" "busy" ["wal"]]]}]}',
                    None,
                    ":bound",
                    "invalid-fault-mode-fields",
                ),
                (
                    "invalid_recovery_length",
                    '{:scenarios [{:id "s1" :fault-kind :partition :mode :tolerate-fault :inputs ["start" "stop"] :inject-at 1 :expect-recovery [["ok" "busy" ["wal"]]]}]}',
                    None,
                    ":bound",
                    "invalid-recovery-length",
                ),
                (
                    "fault_component_mismatch",
                    '{:scenarios [{:id "s1" :fault-kind :wrong-reply :mode :detect-fault :component "c-stop" :inputs ["start"] :inject-at 1 :expect-fault ["rejected" "idle" []]}]}',
                    None,
                    ":bound",
                    "fault-component-mismatch",
                ),
                (
                    "missing_architecture",
                    '{:require-component-coverage? true :scenarios [{:id "s1" :fault-kind :wrong-reply :mode :detect-fault :inputs ["start"] :inject-at 1 :expect-fault ["rejected" "idle" []]}]}',
                    "",
                    ":bound",
                    "missing-architecture",
                ),
                (
                    "uncovered_component",
                    '{:require-component-coverage? true :scenarios [{:id "s1" :fault-kind :wrong-reply :mode :detect-fault :inputs ["start"] :inject-at 1 :expect-fault ["rejected" "idle" []]}]}',
                    None,
                    ":bound",
                    "uncovered-fault-component",
                ),
                (
                    "missing_fault_kind",
                    '{:required-fault-kinds [:wrong-reply :partition] :scenarios [{:id "s1" :fault-kind :wrong-reply :mode :detect-fault :inputs ["start"] :inject-at 1 :expect-fault ["rejected" "idle" []]}]}',
                    None,
                    ":bound",
                    "missing-fault-kind",
                ),
                (
                    "legacy_binding_forbidden",
                    '{:scenarios [{:id "s1" :fault-kind :wrong-reply :mode :detect-fault :inputs ["start"] :inject-at 1 :expect-fault ["rejected" "idle" []]}]}',
                    None,
                    ":legacy",
                    "legacy-binding-forbidden",
                ),
            ]
            for name, camp, arch, binding, expected_reason in bad_cases:
                p = tmp_dir / f"{name}.edn"
                p.write_text(
                    self._base_fault_harness(camp, arch_edn=arch, binding=binding),
                    encoding="utf-8",
                )
                rc, doc, out, err = run_axiom("validate", p)
                self.assertEqual(rc, 4, (name, out, err))
                self.assertEqual(doc["error"], "invalid", (name, doc))
                self.assertEqual(doc["details"]["reason"], expected_reason, (name, doc))

    def test_02_stale_4tuple_against_5tuple_duplicate_unexpected_and_baseline_mismatch(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            camp = (
                '{:scenarios ['
                '{:id "sc-det" :fault-kind :wrong-reply :mode :detect-fault :inputs ["start"] :inject-at 1 :expect-fault ["rejected" "idle" []]} '
                '{:id "sc-tol" :fault-kind :partition :mode :tolerate-fault :inputs ["start"] :inject-at 1 :expect-recovery [["ok" "busy" ["wal"]]]}'
                ']}'
            )
            p = tmp_dir / "runtime.edn"
            p.write_text(self._base_fault_harness(camp), encoding="utf-8")
            _, init_doc, _, _ = run_axiom("evaluate", p)
            cdig = init_doc["contract/digest"]
            subj_sha = "sha256:" + "a" * 64
            old_cdig = "sha256:" + "0" * 64
            subj_blob = write_json(tmp_dir / "subj.json", subj_sha)
            healthy_model = write_json(
                tmp_dir / "model.json",
                [
                    cdig,
                    subj_sha,
                    "idle",
                    [
                        ["idle", "start", "ok", "busy", ["wal"]],
                        ["idle", "stop", "rejected", "idle", []],
                        ["busy", "start", "rejected", "busy", []],
                        ["busy", "stop", "ok", "idle", ["wal"]],
                    ],
                ],
            )

            # 1. Pre-staleness 4-tuple stale receipt against 5-tuple :effects contract -> exit 3 :stale-contract (NOT exit 4)
            stale_4tuple_faults = write_json(
                tmp_dir / "stale4.json",
                [
                    old_cdig,
                    subj_sha,
                    [
                        ["sc-det", "baseline", [["idle", "start", "ok", "busy"]]],
                        ["sc-det", "injected", [["idle", "start", "rejected", "idle"]]],
                    ],
                ],
            )
            s_rc, s_doc, s_out, s_err = run_axiom(
                "evaluate",
                p,
                blobs=[("subject", subj_blob), ("model", healthy_model), ("faults", stale_4tuple_faults)],
            )
            self.assertEqual(s_rc, 3, (s_out, s_err))
            self.assertEqual(ob_by_id(s_doc, "faults")["obligation/report"]["reason"], "stale-contract")
            self.assertEqual(len(ob_by_id(s_doc, "faults")["obligation/report"]["missing"]), 4)
            self.assertEqual(ob_by_id(s_doc, "faults")["obligation/evidence-class"], "bounded-observation")
            self.assertTrue(ob_by_id(s_doc, "faults")["obligation/bounded?"])

            # 2. Duplicate (scenario-id, variant) -> exit 4
            dup_faults = write_json(
                tmp_dir / "dup.json",
                [
                    cdig,
                    subj_sha,
                    [
                        ["sc-det", "baseline", [["idle", "start", "ok", "busy", ["wal"]]]],
                        ["sc-det", "baseline", [["idle", "start", "ok", "busy", ["wal"]]]],
                    ],
                ],
            )
            d_rc, d_doc, d_out, d_err = run_axiom(
                "evaluate",
                p,
                blobs=[("subject", subj_blob), ("model", healthy_model), ("faults", dup_faults)],
            )
            self.assertEqual(d_rc, 4, (d_out, d_err))
            self.assertEqual(d_doc["details"]["reason"], "duplicate-fault-run")

            # 3. Unexpected scenario run -> exit 4
            unexp_faults = write_json(
                tmp_dir / "unexp.json",
                [
                    cdig,
                    subj_sha,
                    [
                        ["sc-unknown", "baseline", [["idle", "start", "ok", "busy", ["wal"]]]],
                    ],
                ],
            )
            u_rc, u_doc, u_out, u_err = run_axiom(
                "evaluate",
                p,
                blobs=[("subject", subj_blob), ("model", healthy_model), ("faults", unexp_faults)],
            )
            self.assertEqual(u_rc, 4, (u_out, u_err))
            self.assertEqual(u_doc["details"]["reason"], "unexpected-fault-run")

            # 4. Baseline mismatch -> exit 2 :baseline-mismatch
            bad_base = write_json(
                tmp_dir / "bad_base.json",
                [
                    cdig,
                    subj_sha,
                    [
                        ["sc-det", "baseline", [["idle", "start", "rejected", "idle", []]]],
                        ["sc-det", "injected", [["idle", "start", "rejected", "idle", []]]],
                        ["sc-tol", "baseline", [["idle", "start", "ok", "busy", ["wal"]]]],
                        ["sc-tol", "injected", [["idle", "start", "ok", "busy", ["wal"]]]],
                    ],
                ],
            )
            b_rc, b_doc, b_out, b_err = run_axiom(
                "evaluate",
                p,
                blobs=[("subject", subj_blob), ("model", healthy_model), ("faults", bad_base)],
            )
            self.assertEqual(b_rc, 2, (b_out, b_err))
            self.assertEqual(ob_by_id(b_doc, "faults")["obligation/report"]["reason"], "baseline-mismatch")

            # 5. :tolerate-fault missing baseline -> exit 3 :no-baseline
            tol_nobase = write_json(
                tmp_dir / "tol_nobase.json",
                [
                    cdig,
                    subj_sha,
                    [
                        ["sc-det", "baseline", [["idle", "start", "ok", "busy", ["wal"]]]],
                        ["sc-det", "injected", [["idle", "start", "rejected", "idle", []]]],
                        ["sc-tol", "injected", [["idle", "start", "ok", "busy", ["wal"]]]],
                    ],
                ],
            )
            t_rc, t_doc, t_out, t_err = run_axiom(
                "evaluate",
                p,
                blobs=[("subject", subj_blob), ("model", healthy_model), ("faults", tol_nobase)],
            )
            self.assertEqual(t_rc, 3, (t_out, t_err))
            sc_tol = next(
                s for s in ob_by_id(t_doc, "faults")["obligation/report"]["scenarios"] if s["id"] == "sc-tol"
            )
            self.assertEqual(sc_tol["status"], "no-baseline")

    def test_03_lang_spec_exposes_spec0021_metadata(self):
        rc, doc, out, err = run_axiom("lang-spec")
        self.assertEqual(rc, 0, (out, err))
        ob_kinds = {o["kind"] for o in doc["obligation-kinds"]}
        cli_cmds = {c["name"]: c for c in doc["cli-commands"]}
        self.assertIn("fault-injection", ob_kinds)
        self.assertIn("review", cli_cmds)
        self.assertIn("html", cli_cmds["evaluate"]["signature"])
        self.assertIn("html", cli_cmds["review"]["signature"])
        self.assertIn("fault-kinds", doc)
        self.assertEqual(len(doc["fault-kinds"]), 8)
        for lim in ("max-components", "max-fault-scenarios", "max-fault-steps-per-scenario", "max-fault-campaign-steps"):
            self.assertIn(lim, doc["limits"])


class TestHtmlMarkdownAndCliSecurity(unittest.TestCase):
    """Spec 0021 HTML/Markdown XSS/Mermaid escaping, review .lisp non-exec, and --format html guards."""

    def test_01_adversarial_xss_and_mermaid_injection_escaped_in_html_and_markdown(self):
        payload = '</script><img onerror=alert(1)> | ` %%{init}%%'
        # Escape quotes/backslashes for EDN string literal
        edn_payload = payload.replace("\\", "\\\\").replace('"', '\\"')
        harness_edn = (
            '{:schema/version 2 :project/id "synth-xss-probe" '
            ':specs [{:id "s1" :revision "r1" :state :accepted :approval nil}] '
            ':tasks [{:id "t1" :spec "s1" :depends-on #{} :scope #{"src/"} :obligations #{"sys" "faults"}}] '
            ':architecture {'
            f':system {{:name "Sys {edn_payload}" :purpose "Purpose {edn_payload}"}} '
            f':container {{:name "Cont {edn_payload}" :technology "Py" :purpose "P {edn_payload}"}} '
            ':model "sys" '
            ':components ['
            f'{{:id "end" :name "Comp {edn_payload}" :purpose "P {edn_payload}" '
            f':caller "click {edn_payload}" :relationship "rel {edn_payload}" '
            ':inputs ["go"] :obligations ["sys" "faults"] '
            ':code {:file "src/app.py" :symbol "handle_go" :lines "L1-L5"}}'
            ']} '
            ':obligations ['
            '{:id "sys" :kind :finite-system :binding :bound :observation-kind :sys/model '
            ':system {:states ["a" "b"] :inputs ["go"] :outputs ["ok" "bad"] :initial "a" '
            ':transitions [["a" "go" "ok" "b"] ["b" "go" "ok" "a"]] '
            ':requirements [{:id "r1" :kind :possible :trace [["go" "ok"]] :end "b"}]}} '
            '{:id "faults" :kind :fault-injection :model "sys" :observation-kind :sys/faults '
            ':campaign {:scenarios [{:id "sc1" :fault-kind :wrong-reply :mode :detect-fault '
            f':inputs ["go"] :inject-at 1 :expect-fault ["bad" "a"] :description "Desc {edn_payload}"'
            '}]}}'
            '] :rules [] :invariants [] :gates [] :events [] :required-observations #{} '
            ':blob-bindings ['
            '{:blob "subject" :mode :subject-json} '
            '{:blob "model" :mode :json-row :event-id "ev-m" :observation-kind :sys/model} '
            '{:blob "faults" :mode :json-row :event-id "ev-f" :observation-kind :sys/faults}'
            ']}\n'
        )
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            p = tmp_dir / "xss.edn"
            p.write_text(harness_edn, encoding="utf-8")
            _, init_doc, _, _ = run_axiom("evaluate", p)
            cdig = init_doc["contract/digest"]
            subj = "sha256:" + "c" * 64
            subj_b = write_json(tmp_dir / "subj.json", subj)
            model_b = write_json(
                tmp_dir / "model.json",
                [cdig, subj, "a", [["a", "go", "bad", "a"], ["b", "go", "ok", "a"]]],
            )
            faults_b = write_json(
                tmp_dir / "faults.json",
                [
                    cdig,
                    subj,
                    [
                        ["sc1", "baseline", [["a", "go", "ok", "b"]]],
                        ["sc1", "injected", [["a", "go", "ok", "b"]]],
                    ],
                ],
            )
            blobs = [("subject", subj_b), ("model", model_b), ("faults", faults_b)]

            # HTML review & evaluate --format html
            eh_rc, _, eh_out, eh_err = run_axiom("evaluate", p, fmt="html", blobs=blobs)
            self.assertEqual(eh_rc, 2, eh_err)
            assert_offline_html_invariants(self, eh_out)

            rh_rc, _, rh_out, rh_err = run_axiom("review", p, fmt="html", blobs=blobs)
            self.assertEqual(rh_rc, 0, rh_err)
            assert_offline_html_invariants(self, rh_out)

            for html_doc in (eh_out, rh_out):
                # Never allow raw unescaped </script><img or <img onerror anywhere in HTML!
                self.assertNotIn("</script><img", html_doc)
                self.assertNotIn("<img onerror", html_doc)
                raw_json, parsed = extract_embedded_review_json(html_doc)
                self.assertNotIn("<", raw_json)
                self.assertNotIn(">", raw_json)
                self.assertIn("\\u003c/script\\u003e\\u003cimg", raw_json)
                self.assertEqual(parsed["components"][0]["id"], "end")

            # Markdown review & evaluate --format markdown: synthetic Mermaid IDs U0/C0 only,
            # zero raw </script> or <img anywhere in Markdown, zero %%{init}%% inside Mermaid blocks!
            rm_rc, _, rm_out, rm_err = run_axiom("review", p, fmt="markdown", blobs=blobs)
            self.assertEqual(rm_rc, 0, rm_err)
            self.assertIn("flowchart LR", rm_out)
            self.assertIn('U0["', rm_out)
            self.assertIn('C0["', rm_out)
            self.assertIn("class C0 failed", rm_out)
            self.assertNotIn("</script>", rm_out)
            self.assertNotIn("<img onerror", rm_out)
            mermaid_blocks = re.findall(r"```mermaid\n(.*?)```", rm_out, re.S)
            self.assertTrue(mermaid_blocks, "Expected Mermaid blocks in Markdown review")
            for block in mermaid_blocks:
                self.assertNotIn("%%{init}%%", block)
                self.assertNotIn("</script>", block)
                self.assertNotIn("<img", block)

            # Diagnostic HTML on invalid file escapes error output cleanly
            bad_path = tmp_dir / 'bad_<img_onerror=1>.edn'
            bad_path.write_text("{:broken", encoding="utf-8")
            dh_rc, _, dh_out, dh_err = run_axiom("evaluate", bad_path, fmt="html")
            self.assertEqual(dh_rc, 4, dh_err)
            self.assertTrue(dh_out.startswith("<!DOCTYPE html>"))
            self.assertNotIn("<img_onerror=1>", dh_out)

    def test_02_review_rejects_lisp_and_symlinks_before_load_blobs_and_rejects_v1(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            sentinel = tmp_dir / "hostile_executed.txt"
            hostile = tmp_dir / "hostile.lisp"
            hostile.write_text(
                f'(with-open-file (s "{sentinel}" :direction :output :if-exists :supersede) (write-string "pwned" s))\n',
                encoding="utf-8",
            )
            symlink_edn = tmp_dir / "evil.edn"
            os.symlink(hostile, symlink_edn)
            missing_blob = tmp_dir / "does_not_exist.json"

            for target in (hostile, symlink_edn):
                rc, doc, out, err = run_axiom(
                    "review",
                    target,
                    blobs=[("model", missing_blob)],
                )
                self.assertEqual(rc, 4, (target.name, out, err))
                self.assertEqual(doc["error"], "invalid")
                # Must fail on reject-lisp-source! BEFORE attempting to read missing_blob
                self.assertIn("axiom-dsl-emit", doc["message"])
                self.assertFalse(sentinel.exists(), f"Hostile Lisp was executed via {target}")

            # review on v1 scenario -> exit 4
            v1_rc, v1_doc, v1_out, v1_err = run_axiom("review", SYNTH_V1_ALLOW)
            self.assertEqual(v1_rc, 4, (v1_out, v1_err))
            self.assertEqual(v1_doc["error"], "invalid")

    def test_03_format_html_rejected_on_non_visual_commands(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            edn_path = tmp_dir / "failover.edn"
            ep = run_cmd([EMIT, "--input", FAILOVER_LISP, "--format", "edn", "--output", edn_path])
            self.assertEqual(ep.returncode, 0, ep.stderr)

            for cmd, extra in (
                ("validate", ()),
                ("prove", ()),
                ("agent-gate", ("--protocol", "claude-stop-hook")),
                ("next", ()),
            ):
                rc, _, out, err = run_axiom(cmd, edn_path, fmt="html", extra=extra)
                self.assertEqual(rc, 4, (cmd, rc, out[:200], err[:200]))


class TestCommonLispDslFailClosedGuards(unittest.TestCase):
    """Spec 0021 CL DSL fail-closed guards via scripts/axiom-dsl-emit."""

    BASE_DEFS = """
(defparameter *s*
  (defcompleteness
    :initial "a"
    :states #("a" "b")
    :inputs #("go")
    :outputs #("ok" "rejected")
    :rejections #("rejected")
    :behavior (vec (on-state "a" (performs "go" "ok" "b"))
                   (on-state "b" (performs "go" "rejected" nil)))
    :requirements (vec (must-run "r1" #(#("go" "ok")) :end "b"))))

(defparameter *arch*
  (defarchitecture
    :system (dict :name "S" :purpose "P")
    :container (dict :name "C" :technology "CL" :purpose "P")
    :components (vec (defcomponent "c1"
                       :name "Comp" :purpose "P" :caller "U" :relationship "R"
                       :inputs #("go")))))

(defparameter *camp*
  (deffault-campaign
    :scenarios (vec (deffault-scenario "f1"
                      :fault-kind :wrong-reply
                      :mode :detect-fault
                      :inputs #("go")
                      :inject-at 1
                      :expect-fault #("rejected" "a")))))
"""

    def test_01_dsl_nil_key_args_and_structural_guards_exit_4(self):
        bad_snippets = [
            ("fig_arch_nil", '(fault-injection-gate "p" *s* *camp* :architecture nil)'),
            ("fig_inputs_nil", '(fault-injection-gate "p" *s* *camp* :inputs nil)'),
            ("vfg_reviewer_nil", '(visual-fault-gate "p" *s* *arch* *camp* :reviewer nil)'),
            ("vfg_hist_nil", '(visual-fault-gate "p" *s* *arch* *camp* :history-campaign nil)'),
            ("vfg_concrete_nil", '(visual-fault-gate "p" *s* *arch* *camp* :concrete nil)'),
            ("vfg_formal_nil", '(visual-fault-gate "p" *s* *arch* *camp* :formal-suite nil)'),
            ("vfg_excl_nil", '(visual-fault-gate "p" *s* *arch* *camp* :exclusions nil)'),
            ("vfg_inputs_nil", '(visual-fault-gate "p" *s* *arch* *camp* :inputs nil)'),
            (
                "vfg_concrete_without_rev_hist",
                '(visual-fault-gate "p" *s* *arch* *camp* :concrete (dict :states #("c0") :initial "c0" :projection #(#("c0" "a"))))',
            ),
            (
                "vfg_reviewer_in_hist",
                '(visual-fault-gate "p" *s* *arch* *camp* :reviewer "rev" :history-campaign (dict :reviewer "dup" :through 1 :controls #()))',
            ),
            (
                "comp_non_seq_inputs",
                '(defcomponent "c1" :name "A" :purpose "P" :caller "U" :relationship "R" :inputs "go")',
            ),
            (
                "camp_non_seq_scenarios",
                '(deffault-campaign :scenarios "not-a-seq")',
            ),
            (
                "camp_nil_coverage_bool",
                '(deffault-campaign :require-component-coverage? nil :scenarios (vec (deffault-scenario "f1" :fault-kind :wrong-reply :mode :detect-fault :inputs #("go") :inject-at 1 :expect-fault #("rejected" "a"))))',
            ),
            (
                "harness_arch_nil",
                '(defharness "p" :architecture nil)',
            ),
        ]
        with TemporaryDirectory() as tmp:
            for name, expr in bad_snippets:
                proc, _ = emit_lisp_str(tmp, name, self.BASE_DEFS + "\n" + expr + "\n")
                self.assertEqual(proc.returncode, 4, (name, proc.returncode, proc.stdout[:300], proc.stderr[:300]))


class TestSpec0022C4SvgAndDependencies(unittest.TestCase):
    """Spec 0022 E2E suite: :depends-on validation/projection, failover_service.edn parity,
    dashed Mermaid edges, interactive offline vector SVG + <noscript> static SVG, XSS/bidi escaping, and lang-spec."""

    def test_01_failover_service_edn_parity_depends_on_markdown_and_svg_html(self):
        self.assertTrue(FAILOVER_EDN.exists(), f"Missing checked-in {FAILOVER_EDN}")
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            reemitted = tmp_dir / "failover_service.edn"
            ep = run_cmd([EMIT, "--input", FAILOVER_LISP, "--format", "edn", "--output", reemitted])
            self.assertEqual(ep.returncode, 0, ep.stderr)
            self.assertEqual(ep.stdout, "")
            self.assertEqual(
                reemitted.read_bytes(),
                FAILOVER_EDN.read_bytes(),
                "Checked-in failover_service.edn is out of sync with failover_service.lisp",
            )

            # inspect-markdown surfaces ### Component Dependencies
            im = run_cmd([EMIT, "--input", FAILOVER_LISP, "--format", "markdown"])
            self.assertEqual(im.returncode, 0, im.stderr)
            self.assertIn("### Component Dependencies", im.stdout)
            self.assertIn("`write-ingress`", im.stdout)
            self.assertIn("`health-monitor`", im.stdout)
            self.assertIn("Checks primary serving authority", im.stdout)

            # validate exits 0 on checked-in failover_service.edn
            v_rc, v_doc, v_out, v_err = run_axiom("validate", FAILOVER_EDN)
            self.assertEqual(v_rc, 0, (v_out, v_err))
            self.assertTrue(v_doc["valid?"])

            # review --format json projects :depends-on with :target-name on write-ingress & recovery-controller,
            # and omits depends-on on health-monitor
            rj_rc, rj_doc, rj_out, rj_err = run_axiom("review", FAILOVER_EDN, fmt="json")
            self.assertEqual(rj_rc, 0, (rj_out[:400], rj_err))
            comps_by_id = {c["id"]: c for c in rj_doc["components"]}
            self.assertEqual(
                comps_by_id["write-ingress"]["depends-on"],
                [
                    {
                        "target": "health-monitor",
                        "target-name": "Health & Fence Monitor",
                        "relationship": "Checks primary serving authority",
                    }
                ],
            )
            self.assertNotIn("depends-on", comps_by_id["health-monitor"])
            self.assertEqual(
                comps_by_id["recovery-controller"]["depends-on"],
                [
                    {
                        "target": "health-monitor",
                        "target-name": "Health & Fence Monitor",
                        "relationship": "Verifies old primary is fenced before promotion",
                    },
                    {
                        "target": "write-ingress",
                        "target-name": "Write Ingress",
                        "relationship": "Reopens durable write ingress after promotion",
                    },
                ],
            )

            # review --format markdown emits retitled heading, Component dependencies table, and dashed Mermaid edges
            rm_rc, _, rm_out, rm_err = run_axiom("review", FAILOVER_EDN, fmt="markdown")
            self.assertEqual(rm_rc, 0, rm_err)
            self.assertIn("# C4 architecture & failure-injection review for `synth-failover-service`", rm_out)
            self.assertIn("### Component dependencies", rm_out)
            self.assertRegex(rm_out, r'C0 -.->\|"[^"]+"\| C1')
            self.assertRegex(rm_out, r'C2 -.->\|"[^"]+"\| C1')
            self.assertRegex(rm_out, r'C2 -.->\|"[^"]+"\| C0')
            self.assertIn("Checks primary serving authority", rm_out)
            self.assertIn("Verifies old primary is fenced before promotion", rm_out)
            self.assertIn("Reopens durable write ingress after promotion", rm_out)

            # review --format html emits vector <svg>, zero-http:// probe, interactive JS markers/views,
            # deterministic <noscript> static SVG with c4-ns-arrow* & dashed c4-edge-dep
            rh_rc, _, rh_out, rh_err = run_axiom("review", FAILOVER_EDN, fmt="html")
            self.assertEqual(rh_rc, 0, rh_err)
            assert_offline_html_invariants(self, rh_out)
            self.assertIn("<title>Axiom C4 Architecture &amp; Failure Injection Review — synth-failover-service", rh_out)
            self.assertIn("<h1>Axiom C4 Architecture &amp; Failure Injection Review: synth-failover-service</h1>", rh_out)
            self.assertIn('<svg id="c4-svg-ns"', rh_out)
            self.assertIn("document.createElementNS(SVG_NS", rh_out)
            for token in (
                "c4-arrow",
                "c4-arrow-dep",
                "c4-arrow-fail",
                "buildC4ContextSvg",
                "buildC4ContainerSvg",
                "buildC4ComponentsSvg",
                "c4-inspector",
                "c4-svg-noscript",
                "c4-ns-arrow",
                "c4-ns-arrow-dep",
                "c4-ns-arrow-fail",
                "c4-edge-dep",
            ):
                self.assertIn(token, rh_out, f"Missing expected SVG token {token!r}")

    def test_02_invalid_depends_on_rejected_fail_closed_exit_4(self):
        base_prefix = (
            '{:schema/version 2 :project/id "s22-bad-deps" '
            ':specs [{:id "s1" :revision "r1" :state :accepted :approval nil}] '
            ':tasks [{:id "t1" :spec "s1" :depends-on #{} :scope #{"src/"} :obligations #{"sys"}}] '
            ':architecture {:system {:name "S" :purpose "P"} '
            ':container {:name "C" :technology "CL" :purpose "P"} :model "sys" :components ['
            '{:id "c1" :name "C1" :purpose "P" :caller "U" :relationship "R" :inputs ["a"] '
            ':depends-on '
        )
        base_suffix = (
            '} {:id "c2" :name "C2" :purpose "P" :caller "U" :relationship "R" :inputs ["b"]}]} '
            ':obligations [{:id "sys" :kind :finite-system :binding :bound :observation-kind :sys/model '
            ':system {:states ["s0"] :inputs ["a" "b"] :outputs ["ok"] :initial "s0" '
            ':transitions [["s0" "a" "ok" "s0"] ["s0" "b" "ok" "s0"]] '
            ':requirements [{:id "r1" :kind :possible :trace [["a" "ok"]] :end "s0"}]}}] '
            ':rules [] :invariants [] :gates [] :events [] :required-observations #{}}\n'
        )
        cases = [
            ("unknown-target", '[{:target "ghost" :relationship "Calls"}]', "unknown-dependency-target"),
            ("self-dep", '[{:target "c1" :relationship "Loops"}]', "self-dependency-forbidden"),
            ("dup-target", '[{:target "c2" :relationship "A"} {:target "c2" :relationship "B"}]', "duplicate-dependency-target"),
            ("blank-rel", '[{:target "c2" :relationship "   "}]', "invalid-dependency-relationship"),
            ("non-vec", '{:target "c2" :relationship "A"}', "invalid-component-dependencies"),
            ("malformed-shape", '[{:target "c2" :relationship "A" :extra "nope"}]', None),
        ]
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            for name, dep_edn, expected_reason in cases:
                p = tmp_dir / f"{name}.edn"
                p.write_text(base_prefix + dep_edn + base_suffix, encoding="utf-8")
                for cmd in ("validate", "evaluate"):
                    rc, doc, out, err = run_axiom(cmd, p)
                    self.assertEqual(rc, 4, (name, cmd, out, err))
                    self.assertEqual(doc["error"], "invalid")
                    if expected_reason is not None:
                        self.assertEqual(doc["details"]["reason"], expected_reason, (name, cmd, doc))

            # DSL c4-dep and defcomponent :depends-on nil guards -> exit 4
            for name, expr in (
                ("c4_dep_nil_target", '(c4-dep nil "R")'),
                ("c4_dep_nil_rel", '(c4-dep "c2" nil)'),
                ("comp_deps_nil", '(defcomponent "c1" :name "A" :purpose "P" :caller "U" :relationship "R" :inputs #("go") :depends-on nil)'),
            ):
                proc, _ = emit_lisp_str(tmp_dir, name, expr + "\n")
                self.assertEqual(proc.returncode, 4, (name, proc.returncode, proc.stdout[:300], proc.stderr[:300]))

    def test_03_xss_and_bidi_escaped_across_c4_svg_noscript_and_depends_on(self):
        bidi = "\u200b\u2028\u2029\u202e\ufeff"
        payload = f'</script><svg onload=alert(1)>&"\' {bidi}'
        edn_payload = (
            payload.replace("\\", "\\\\")
            .replace('"', '\\"')
            .replace("\u200b", "\\u200b")
            .replace("\u2028", "\\u2028")
            .replace("\u2029", "\\u2029")
            .replace("\u202e", "\\u202e")
            .replace("\ufeff", "\\ufeff")
        )
        # Emit raw UTF-8 bidi codepoints directly in EDN strings too (valid EDN UTF-8)
        raw_edn_payload = payload.replace("\\", "\\\\").replace('"', '\\"')
        harness_edn = (
            '{:schema/version 2 :project/id "s22-xss-svg" '
            ':specs [{:id "s1" :revision "r1" :state :accepted :approval nil}] '
            ':tasks [{:id "t1" :spec "s1" :depends-on #{} :scope #{"src/"} :obligations #{"sys"}}] '
            ':architecture {'
            f':system {{:name "Sys {raw_edn_payload}" :purpose "SP {raw_edn_payload}"}} '
            f':container {{:name "Cont {raw_edn_payload}" :technology "Py" :purpose "CP {raw_edn_payload}"}} '
            ':model "sys" '
            ':components ['
            f'{{:id "c0" :name "Comp0 {raw_edn_payload}" :purpose "P0 {raw_edn_payload}" '
            f':caller "Caller0 {raw_edn_payload}" :relationship "Rel0 {raw_edn_payload}" '
            ':inputs ["a"] '
            f':depends-on [{{:target "c1" :relationship "DepRel {raw_edn_payload}"}}]}} '
            '{:id "c1" :name "Target One" :purpose "P1" :caller "Client" :relationship "Uses" :inputs ["b"]}'
            ']} '
            ':obligations [{:id "sys" :kind :finite-system :binding :bound :observation-kind :sys/model '
            ':system {:states ["s0"] :inputs ["a" "b"] :outputs ["ok"] :initial "s0" '
            ':transitions [["s0" "a" "ok" "s0"] ["s0" "b" "ok" "s0"]] '
            ':requirements [{:id "r1" :kind :possible :trace [["a" "ok"]] :end "s0"}]}}] '
            ':rules [] :invariants [] :gates [] :events [] :required-observations #{}}\n'
        )
        self.assertTrue(edn_payload)
        with TemporaryDirectory() as tmp:
            p = Path(tmp) / "s22_xss.edn"
            p.write_text(harness_edn, encoding="utf-8")
            rh_rc, _, rh_out, rh_err = run_axiom("review", p, fmt="html")
            self.assertEqual(rh_rc, 0, rh_err)
            assert_offline_html_invariants(self, rh_out)
            self.assertNotIn("<svg onload=", rh_out.lower())
            self.assertNotIn("</script><svg", rh_out.lower())
            for ch in bidi:
                self.assertNotIn(ch, rh_out, f"Raw invisible/bidi char U+{ord(ch):04X} leaked in HTML")
            self.assertNotIn("&amp;lt;", rh_out)
            self.assertIn("c4-svg-noscript", rh_out)
            raw_json, parsed = extract_embedded_review_json(rh_out)
            self.assertIn("\\u202e", raw_json)
            self.assertEqual(parsed["components"][0]["depends-on"][0]["relationship"], f"DepRel {payload}")

            rm_rc, _, rm_out, rm_err = run_axiom("review", p, fmt="markdown")
            self.assertEqual(rm_rc, 0, rm_err)
            self.assertIn("### Component dependencies", rm_out)
            self.assertNotIn("</script>", rm_out)
            self.assertNotIn("<svg onload=", rm_out)

    def test_04_lang_spec_exposes_spec0022_metadata(self):
        rc, doc, out, err = run_axiom("lang-spec")
        self.assertEqual(rc, 0, (out, err))
        self.assertEqual(doc["limits"]["max-component-dependencies"], 64)
        cli_cmds = {c["name"]: c for c in doc["cli-commands"]}
        self.assertIn("C4 architecture & failure-injection review", cli_cmds["review"]["doc"])
        self.assertIn("SVG", cli_cmds["review"]["doc"])
        schemas = {s["context"]: s for s in doc["schemas"]}
        self.assertIn("architecture component dependency", schemas)
        self.assertIn("depends-on", schemas["architecture component"]["optional"])


if __name__ == "__main__":
    unittest.main()
