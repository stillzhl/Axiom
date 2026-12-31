"""Spec 0019 acceptance, equivalence oracle, and security boundary checks."""

from copy import deepcopy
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
CONTRACTS = ROOT / "examples/lisp-project-dsl/contracts"
PROJECT_DSL_EX = ROOT / "examples/project-dsl"
SYSTEM_EX = ROOT / "examples/system-completeness"
HISTORY_EX = ROOT / "examples/history-checks"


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
    for tool in ("bash", "sh", "env", "find", "mkdir", "rm", "mv", "chmod", "dirname", "basename", "sleep", "rmdir"):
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


def emit_contract(lisp_path, *, fmt="edn", output_path=None, blobs=()):
    args = [EMIT, "--input", lisp_path, "--format", fmt]
    for name, path in blobs:
        args.extend(["--blob", f"{name}={path}"])
    if output_path is not None:
        args.extend(["--output", output_path])
    return run_cmd(args)


def run_axiom_json(command, input_path, *, blobs=(), extra=(), env=None):
    args = [AXIOM, command, "--input", input_path, "--format", "json", *extra]
    for name, path in blobs:
        args.extend(["--blob", f"{name}={path}"])
    proc = run_cmd(args, env=env)
    data = json.loads(proc.stdout) if proc.stdout.strip() else None
    return proc.returncode, data, proc.stdout, proc.stderr


def extract_fenced_block(markdown_text, lang):
    pattern = rf"```{re.escape(lang)}\r?\n(.*?)\r?\n```"
    matches = re.findall(pattern, markdown_text, flags=re.S)
    return matches


def write_json_blobs(directory, blob_map):
    d = Path(directory)
    d.mkdir(parents=True, exist_ok=True)
    pairs = []
    for name, value in blob_map.items():
        path = d / f"{name}.json"
        path.write_text(json.dumps(value) + "\n", encoding="utf-8")
        pairs.append((name, path))
    return pairs


class TestFlagshipEquivalence(unittest.TestCase):
    """Exact equivalence between static emitted .edn + --blob and .axl oracles."""

    def assertEquivalentDecision(self, axl_res, edn_res, expected_rc, label):
        axl_rc, axl_doc, axl_out, axl_err = axl_res
        edn_rc, edn_doc, edn_out, edn_err = edn_res
        self.assertEqual(axl_rc, expected_rc, (label, "axl", axl_out[:600], axl_err[:600]))
        self.assertEqual(edn_rc, expected_rc, (label, "edn", edn_out[:600], edn_err[:600]))
        self.assertIsNotNone(axl_doc, (label, "axl empty"))
        self.assertIsNotNone(edn_doc, (label, "edn empty"))
        for key in (
            "contract/digest",
            "input/digest",
            "blob-digests",
            "obligations",
            "decision/id",
            "verdict",
        ):
            self.assertEqual(
                edn_doc.get(key),
                axl_doc.get(key),
                f"{label}: mismatch on {key}:\nEDN={edn_doc.get(key)}\nAXL={axl_doc.get(key)}",
            )

    def test_01_pool_equivalence_and_mutation(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            pool_edn = tmp_dir / "pool.edn"
            emit_res = emit_contract(CONTRACTS / "pool.lisp", fmt="edn", output_path=pool_edn)
            self.assertEqual(emit_res.returncode, 0, emit_res.stderr)
            self.assertEqual(emit_res.stdout, "")
            self.assertIn(":blob-bindings", pool_edn.read_text(encoding="utf-8"))

            # Generate .axl oracle via scaffold
            scaf = run_cmd([AXIOM, "scaffold", "--template", "project-dsl", "--project-id", "synth-pool"])
            self.assertEqual(scaf.returncode, 0, scaf.stderr)
            pool_axl = tmp_dir / "pool.axl"
            pool_axl.write_text(scaf.stdout, encoding="utf-8")

            # Validate emitted .edn
            v_rc, v_doc, _, v_err = run_axiom_json("validate", pool_edn)
            self.assertEqual(v_rc, 0, v_err)
            self.assertTrue(v_doc["valid?"])

            # 1. Missing observations -> :defer (3)
            self.assertEquivalentDecision(
                run_axiom_json("evaluate", pool_axl),
                run_axiom_json("evaluate", pool_edn),
                3,
                "pool-missing",
            )

            # 2. Buggy probe -> :deny (2)
            buggy_rows = subprocess.check_output(
                [sys.executable, "-I", str(PROJECT_DSL_EX / "observe.py"), "--buggy"],
                text=True,
                timeout=20,
            )
            buggy_path = tmp_dir / "buggy.json"
            buggy_path.write_text(buggy_rows, encoding="utf-8")
            self.assertEquivalentDecision(
                run_axiom_json("evaluate", pool_axl, blobs=[("observations", buggy_path)]),
                run_axiom_json("evaluate", pool_edn, blobs=[("observations", buggy_path)]),
                2,
                "pool-buggy",
            )

            # 3. Healthy probe without Z3 -> :defer (3)
            good_rows = subprocess.check_output(
                [sys.executable, "-I", str(PROJECT_DSL_EX / "observe.py")],
                text=True,
                timeout=20,
            )
            good_path = tmp_dir / "good.json"
            good_path.write_text(good_rows, encoding="utf-8")
            self.assertEquivalentDecision(
                run_axiom_json("evaluate", pool_axl, blobs=[("observations", good_path)]),
                run_axiom_json("evaluate", pool_edn, blobs=[("observations", good_path)]),
                3,
                "pool-healthy-no-z3",
            )

            # 4. Healthy probe with live Z3 -> :allow (0) (mandatory when AXIOM_REQUIRE_Z3=1)
            z3_bin, z3_ver = find_z3()
            if require_z3_enabled():
                self.assertTrue(
                    z3_bin and z3_ver,
                    "AXIOM_REQUIRE_Z3=1 requires a working z3 binary on PATH or AXIOM_Z3_BIN",
                )
            if z3_bin and z3_ver:
                z3_flags = ("--z3", z3_bin, "--require-z3-version", z3_ver)
                self.assertEquivalentDecision(
                    run_axiom_json("evaluate", pool_axl, blobs=[("observations", good_path)], extra=z3_flags),
                    run_axiom_json("evaluate", pool_edn, blobs=[("observations", good_path)], extra=z3_flags),
                    0,
                    "pool-healthy-live-z3",
                )

            # 5. Mutated pool.lisp changes contract/digest
            mut_src = (CONTRACTS / "pool.lisp").read_text(encoding="utf-8").replace(
                '(release "finish" 1))',
                '(release "finish" 1)\n        (reserve "pair" 2))',
                1,
            )
            mut_lisp = tmp_dir / "pool-mut.lisp"
            mut_edn = tmp_dir / "pool-mut.edn"
            mut_lisp.write_text(mut_src, encoding="utf-8")
            m_emit = emit_contract(mut_lisp, fmt="edn", output_path=mut_edn)
            self.assertEqual(m_emit.returncode, 0, m_emit.stderr)
            _, orig_doc, _, _ = run_axiom_json("evaluate", pool_edn)
            _, mut_doc, _, _ = run_axiom_json("evaluate", mut_edn)
            self.assertNotEqual(orig_doc["contract/digest"], mut_doc["contract/digest"])

    def test_02_service_equivalence(self):
        with TemporaryDirectory() as tmp:
            service_edn = Path(tmp) / "service.edn"
            emit_res = emit_contract(CONTRACTS / "service.lisp", fmt="edn", output_path=service_edn)
            self.assertEqual(emit_res.returncode, 0, emit_res.stderr)
            service_axl = SYSTEM_EX / "service.axl"

            # Missing model -> :defer (3)
            self.assertEquivalentDecision(
                run_axiom_json("evaluate", service_axl),
                run_axiom_json("evaluate", service_edn),
                3,
                "service-missing",
            )
            # Faulty model -> :deny (2)
            broken = SYSTEM_EX / "broken.json"
            self.assertEquivalentDecision(
                run_axiom_json("evaluate", service_axl, blobs=[("model", broken)]),
                run_axiom_json("evaluate", service_edn, blobs=[("model", broken)]),
                2,
                "service-broken",
            )
            # Healthy model -> :allow (0)
            good = SYSTEM_EX / "good.json"
            self.assertEquivalentDecision(
                run_axiom_json("evaluate", service_axl, blobs=[("model", good)]),
                run_axiom_json("evaluate", service_edn, blobs=[("model", good)]),
                0,
                "service-good",
            )

    def test_03_pass_equivalence(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            pass_edn = tmp_dir / "pass.edn"
            emit_res = emit_contract(CONTRACTS / "pass.lisp", fmt="edn", output_path=pass_edn)
            self.assertEqual(emit_res.returncode, 0, emit_res.stderr)
            pass_axl = HISTORY_EX / "pass.axl"

            # 1. Missing review/subject -> :defer (3)
            self.assertEquivalentDecision(
                run_axiom_json("evaluate", pass_axl),
                run_axiom_json("evaluate", pass_edn),
                3,
                "pass-missing",
            )

            # Collect healthy blobs using existing synthetic fare-reader harness
            healthy_dir = tmp_dir / "healthy"
            run_out = subprocess.check_output(
                [sys.executable, "-I", str(HISTORY_EX / "run.py"), "evaluate", "--out", str(healthy_dir)],
                text=True,
                timeout=30,
            )
            baseline = json.loads(run_out)
            base_blobs = {p.stem: json.loads(p.read_text(encoding="utf-8")) for p in healthy_dir.glob("*.json")}
            base_blobs["review"] = json.loads((HISTORY_EX / "review.json").read_text(encoding="utf-8"))

            # 2. Healthy -> :allow (0)
            healthy_pairs = write_json_blobs(tmp_dir / "h_blobs", base_blobs)
            self.assertEquivalentDecision(
                run_axiom_json("evaluate", pass_axl, blobs=healthy_pairs),
                run_axiom_json("evaluate", pass_edn, blobs=healthy_pairs),
                0,
                "pass-healthy",
            )

            # 3. Swapped model receipt -> :defer (3), stale-subject
            swapped = deepcopy(base_blobs)
            swapped["model"][1] = "sha256:" + "b" * 64
            swap_dir = tmp_dir / "swap_blobs"
            swap_dir.mkdir()
            swap_pairs = write_json_blobs(swap_dir, swapped)
            axl_swap = run_axiom_json("evaluate", pass_axl, blobs=swap_pairs)
            edn_swap = run_axiom_json("evaluate", pass_edn, blobs=swap_pairs)
            self.assertEquivalentDecision(axl_swap, edn_swap, 3, "pass-swapped-model")
            beh = next(o for o in edn_swap[1]["obligations"] if o["obligation/kind"] == "finite-system")
            self.assertEqual(beh["obligation/report"]["reason"], "stale-subject")

            # 4. Stale contract -> :defer (3), stale-contract
            stale = deepcopy(base_blobs)
            stale["model"][0] = "sha256:" + "0" * 64
            stale_dir = tmp_dir / "stale_blobs"
            stale_dir.mkdir()
            stale_pairs = write_json_blobs(stale_dir, stale)
            axl_stale = run_axiom_json("evaluate", pass_axl, blobs=stale_pairs)
            edn_stale = run_axiom_json("evaluate", pass_edn, blobs=stale_pairs)
            self.assertEquivalentDecision(axl_stale, edn_stale, 3, "pass-stale-contract")
            beh_s = next(o for o in edn_stale[1]["obligations"] if o["obligation/kind"] == "finite-system")
            self.assertEqual(beh_s["obligation/report"]["reason"], "stale-contract")
            self.assertEqual(edn_stale[1]["contract/digest"], baseline["contract/digest"])

    def test_04_refined_equivalence_and_mutation(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            refined_edn = tmp_dir / "refined.edn"
            emit_res = emit_contract(CONTRACTS / "refined.lisp", fmt="edn", output_path=refined_edn)
            self.assertEqual(emit_res.returncode, 0, emit_res.stderr)
            refined_axl = HISTORY_EX / "refined.axl"

            # Collect healthy blobs
            healthy_dir = tmp_dir / "healthy"
            subprocess.check_output(
                [sys.executable, "-I", str(HISTORY_EX / "run.py"), "evaluate", "--refine", "--out", str(healthy_dir)],
                text=True,
                timeout=30,
            )
            base_blobs = {p.stem: json.loads(p.read_text(encoding="utf-8")) for p in healthy_dir.glob("*.json")}
            base_blobs["review"] = json.loads((HISTORY_EX / "refined-review.json").read_text(encoding="utf-8"))

            # 1. Missing concrete -> :defer (3)
            no_conc = {k: v for k, v in base_blobs.items() if k != "concrete"}
            nc_dir = tmp_dir / "no_conc"
            nc_dir.mkdir()
            nc_pairs = write_json_blobs(nc_dir, no_conc)
            self.assertEquivalentDecision(
                run_axiom_json("evaluate", refined_axl, blobs=nc_pairs),
                run_axiom_json("evaluate", refined_edn, blobs=nc_pairs),
                3,
                "refined-missing-concrete",
            )

            # 2. Healthy -> :allow (0)
            ok_dir = tmp_dir / "ok_blobs"
            ok_dir.mkdir()
            ok_pairs = write_json_blobs(ok_dir, base_blobs)
            self.assertEquivalentDecision(
                run_axiom_json("evaluate", refined_axl, blobs=ok_pairs),
                run_axiom_json("evaluate", refined_edn, blobs=ok_pairs),
                0,
                "refined-healthy",
            )

            # 3. Late fault on tap 5 -> :deny (2)
            late_dir = tmp_dir / "late"
            late_proc = run_cmd(
                [sys.executable, "-I", HISTORY_EX / "run.py", "evaluate", "--refine", "--late", "--out", late_dir]
            )
            self.assertEqual(late_proc.returncode, 2, (late_proc.stdout[:400], late_proc.stderr[:400]))
            late_blobs = {p.stem: json.loads(p.read_text(encoding="utf-8")) for p in late_dir.glob("*.json")}
            late_blobs["review"] = json.loads((HISTORY_EX / "refined-review.json").read_text(encoding="utf-8"))
            l_dir = tmp_dir / "late_blobs"
            l_dir.mkdir()
            l_pairs = write_json_blobs(l_dir, late_blobs)
            self.assertEquivalentDecision(
                run_axiom_json("evaluate", refined_axl, blobs=l_pairs),
                run_axiom_json("evaluate", refined_edn, blobs=l_pairs),
                2,
                "refined-late-fault",
            )

            # 4. Swapped concrete receipt -> :defer (3), stale-subject
            swapped = deepcopy(base_blobs)
            swapped["concrete"][1] = "sha256:" + "c" * 64
            sw_dir = tmp_dir / "sw_blobs"
            sw_dir.mkdir()
            sw_pairs = write_json_blobs(sw_dir, swapped)
            axl_sw = run_axiom_json("evaluate", refined_axl, blobs=sw_pairs)
            edn_sw = run_axiom_json("evaluate", refined_edn, blobs=sw_pairs)
            self.assertEquivalentDecision(axl_sw, edn_sw, 3, "refined-swapped-concrete")
            ref_ob = next(o for o in edn_sw[1]["obligations"] if o["obligation/kind"] == "finite-refinement")
            self.assertEqual(ref_ob["obligation/report"]["reason"], "stale-subject")

            # 5. Mutated refined.lisp changes contract/digest
            mut_src = (CONTRACTS / "refined.lisp").read_text(encoding="utf-8").replace(":through 2", ":through 3", 1)
            mut_lisp = tmp_dir / "refined-mut.lisp"
            mut_edn = tmp_dir / "refined-mut.edn"
            mut_lisp.write_text(mut_src, encoding="utf-8")
            m_emit = emit_contract(mut_lisp, fmt="edn", output_path=mut_edn)
            self.assertEqual(m_emit.returncode, 0, m_emit.stderr)
            _, orig_doc, _, _ = run_axiom_json("evaluate", refined_edn)
            _, mut_doc, _, _ = run_axiom_json("evaluate", mut_edn)
            self.assertNotEqual(orig_doc["contract/digest"], mut_doc["contract/digest"])

    def test_05_native_edn_query(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            lisp_file = tmp_dir / "consensus.lisp"
            edn_file = tmp_dir / "consensus.edn"
            lisp_file.write_text(
                """
(defharness "synth-edn-query"
  :specs (vec (defspec "s1" "r1" :accepted))
  :tasks (vec (deftask "t1" :spec "s1" :scope (set-of "src/") :obligations (set-of "ob1")))
  :obligations (vec (defobligation "ob1" :trace-invariant :invariant :no-two-leaders))
  :required-observations (set-of :consensus/trace)
  :rules (vec (defrule two-leaders #(two-leaders ?term) :-
                #(leader ?term ?a)
                #(leader ?term ?b)
                #(:not= ?a ?b)))
  :invariants (vec (definvariant no-two-leaders
                     (forall #(?t :term) (not #(two-leaders ?t)))
                     :severity :deny
                     :required-observations (set-of :consensus/trace)))
  :events (vec (dict :id "ev-1"
                     :type :observation-recorded
                     :payload (dict :kind :consensus/trace
                                    :facts (vec #(:term 7)
                                                #(:leader 7 "n1")
                                                #(:leader 7 "n2"))))))
""",
                encoding="utf-8",
            )
            e_res = emit_contract(lisp_file, fmt="edn", output_path=edn_file)
            self.assertEqual(e_res.returncode, 0, e_res.stderr)

            q_rc, q_doc, q_out, q_err = run_axiom_json(
                "query", edn_file, extra=("--goal", "[:two-leaders 7]")
            )
            self.assertEqual(q_rc, 0, (q_out, q_err))
            self.assertEqual(q_doc["query/truth"], "satisfied")
            self.assertTrue(len(q_doc["query/matches"]) >= 1)
            self.assertEqual(q_doc["query/matches"][0]["proof"]["proof/rule"], "two-leaders")


class TestAntiSpoofingAndPreEmbedding(unittest.TestCase):
    """Fail-closed anti-spoofing for --blob on .edn inputs (v2 and non-v2)."""

    def test_01_undeclared_blob_on_edn_with_blob_bindings(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            service_edn = tmp_dir / "service.edn"
            self.assertEqual(emit_contract(CONTRACTS / "service.lisp", output_path=service_edn).returncode, 0)
            spoof = tmp_dir / "spoof.json"
            spoof.write_text('{"x": 1}\n', encoding="utf-8")
            rc, doc, out, err = run_axiom_json(
                "evaluate",
                service_edn,
                blobs=[("model", SYSTEM_EX / "good.json"), ("undeclared", spoof)],
            )
            self.assertEqual(rc, 4, (out, err))
            self.assertEqual(doc["error"], "invalid")

    def test_02_pre_embedded_edn_rejects_blobs_at_eval_time(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            pre_edn = tmp_dir / "service-pre.edn"
            res = emit_contract(
                CONTRACTS / "service.lisp",
                fmt="edn",
                output_path=pre_edn,
                blobs=[("model", SYSTEM_EX / "good.json")],
            )
            self.assertEqual(res.returncode, 0, res.stderr)
            pre_text = pre_edn.read_text(encoding="utf-8")
            self.assertNotIn(":blob-bindings", pre_text)

            # Without --blob -> :allow (0)
            rc, doc, out, err = run_axiom_json("evaluate", pre_edn)
            self.assertEqual(rc, 0, (out, err))
            self.assertEqual(doc["verdict"], "allow")

            # Passing --blob to pre-embedded .edn -> exit 4 (:invalid)
            rc2, doc2, out2, err2 = run_axiom_json(
                "evaluate", pre_edn, blobs=[("model", SYSTEM_EX / "good.json")]
            )
            self.assertEqual(rc2, 4, (out2, err2))
            self.assertEqual(doc2["error"], "invalid")

    def test_03_non_v2_edn_suite_rejects_blobs_in_prove(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            suite_lisp = tmp_dir / "suite.lisp"
            suite_edn = tmp_dir / "suite.edn"
            suite_lisp.write_text(
                """
(defformal-suite "synth-non-v2-suite"
  :declarations
  (vec (defproof "nonneg"
         :sorts (dict :x :int)
         :premise (vec :>= :x 0)
         :conclusion (vec :>= :x 0))))
""",
                encoding="utf-8",
            )
            e_res = emit_contract(suite_lisp, fmt="edn", output_path=suite_edn)
            self.assertEqual(e_res.returncode, 0, e_res.stderr)
            spoof = tmp_dir / "spoof.json"
            spoof.write_text('{"spoof": true}\n', encoding="utf-8")
            rc, doc, out, err = run_axiom_json("prove", suite_edn, blobs=[("spoof", spoof)])
            self.assertEqual(rc, 4, (out, err))
            self.assertEqual(doc["error"], "invalid")

    def test_04_v2_edn_without_blob_bindings_rejects_blobs(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            h_lisp = tmp_dir / "static.lisp"
            h_edn = tmp_dir / "static.edn"
            h_lisp.write_text(
                """
(defharness "synth-no-bindings"
  :specs (vec (defspec "s1" "r1" :accepted))
  :tasks (vec (deftask "t1" :spec "s1" :scope (set-of "src/") :obligations (set-of)))
  :obligations (vec)
  :events (vec))
""",
                encoding="utf-8",
            )
            self.assertEqual(emit_contract(h_lisp, fmt="edn", output_path=h_edn).returncode, 0)
            spoof = tmp_dir / "spoof.json"
            spoof.write_text('{"a": 1}\n', encoding="utf-8")
            rc, doc, out, err = run_axiom_json("evaluate", h_edn, blobs=[("spoof", spoof)])
            self.assertEqual(rc, 4, (out, err))
            self.assertEqual(doc["error"], "invalid")

    def test_05_explicit_blob_gate_calls_work_under_emit_blob(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            explicit_lisp = tmp_dir / "service-explicit.lisp"
            explicit_edn = tmp_dir / "service-explicit.edn"
            src = (CONTRACTS / "service.lisp").read_text(encoding="utf-8").replace(
                '(system-gate "synth-service" *service*)',
                '(system-gate "synth-service" *service* (blob-get *inputs* "model"))',
                1,
            )
            explicit_lisp.write_text(src, encoding="utf-8")
            res = emit_contract(
                explicit_lisp,
                fmt="edn",
                output_path=explicit_edn,
                blobs=[("model", SYSTEM_EX / "good.json")],
            )
            self.assertEqual(res.returncode, 0, res.stderr)
            self.assertNotIn(":blob-bindings", explicit_edn.read_text(encoding="utf-8"))

            rc, doc, out, err = run_axiom_json("evaluate", explicit_edn)
            self.assertEqual(rc, 0, (out, err))
            self.assertEqual(doc["verdict"], "allow")

            rc2, doc2, out2, err2 = run_axiom_json(
                "evaluate", explicit_edn, blobs=[("model", SYSTEM_EX / "good.json")]
            )
            self.assertEqual(rc2, 4, (out2, err2))
            self.assertEqual(doc2["error"], "invalid")


class TestReviewerInspectabilityAndRoundTrip(unittest.TestCase):
    """Markdown expansion review, non-v2 rendering, and :/ EDN round-trip."""

    def test_01_markdown_roundtrip_all_four_flagship_contracts(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            # Prepare matching blobs for service.lisp as a full round-trip decision/id check
            for name, axl_oracle, blobs, expected_rc in (
                ("pool", None, (), 3),
                ("service", SYSTEM_EX / "service.axl", [("model", SYSTEM_EX / "good.json")], 0),
                ("pass", HISTORY_EX / "pass.axl", (), 3),
                ("refined", HISTORY_EX / "refined.axl", (), 3),
            ):
                lisp_path = CONTRACTS / f"{name}.lisp"
                src_text = lisp_path.read_text(encoding="utf-8").strip()
                md_res = emit_contract(lisp_path, fmt="markdown")
                self.assertEqual(md_res.returncode, 0, (name, md_res.stderr))
                md = md_res.stdout
                self.assertNotIn("This is SBCL", md)

                # Verbatim Lisp source block present
                lisp_blocks = extract_fenced_block(md, "lisp")
                self.assertTrue(lisp_blocks, f"{name}: missing ```lisp block in markdown")
                self.assertEqual(lisp_blocks[0].strip(), src_text)

                # Expanded Canonical v1 EDN block present and parseable
                edn_blocks = extract_fenced_block(md, "edn")
                self.assertTrue(edn_blocks, f"{name}: missing ```edn block in markdown")
                extracted = tmp_dir / f"{name}-extracted.edn"
                extracted.write_text(edn_blocks[0] + "\n", encoding="utf-8")

                v_rc, v_doc, _, v_err = run_axiom_json("validate", extracted)
                self.assertEqual(v_rc, 0, (name, v_err))
                self.assertTrue(v_doc["valid?"])

                e_rc, e_doc, e_out, e_err = run_axiom_json("evaluate", extracted, blobs=blobs)
                self.assertEqual(e_rc, expected_rc, (name, e_out[:400], e_err[:400]))
                # Digest reported in markdown matches evaluated contract/digest
                self.assertIn(e_doc["contract/digest"], md)
                # Every obligation id appears in markdown summary
                for ob in e_doc["obligations"]:
                    self.assertIn(ob["obligation/id"], md)

                if axl_oracle is not None:
                    a_rc, a_doc, _, _ = run_axiom_json("evaluate", axl_oracle, blobs=blobs)
                    self.assertEqual(a_rc, expected_rc)
                    self.assertEqual(e_doc["decision/id"], a_doc["decision/id"])
                    self.assertEqual(e_doc["contract/digest"], a_doc["contract/digest"])

    def test_02_non_v2_markdown_suite_and_relation(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            suite_lisp = tmp_dir / "suite.lisp"
            suite_lisp.write_text(
                """
(defformal-suite "synth-md-suite"
  :declarations
  (vec (defproof "p1"
         :sorts (dict :x :int)
         :premise (vec :>= :x 0)
         :conclusion (vec :>= :x 0))))
""",
                encoding="utf-8",
            )
            rel_lisp = tmp_dir / "rel.lisp"
            rel_lisp.write_text(
                """
(defrelation "synth-md-rel"
  :domains (dict :x #(:a :b))
  :observations (dict :ok :bool)
  :invariants (vec (dict :id "inv1" :assert :ok)))
""",
                encoding="utf-8",
            )
            for label, path, ident in (
                ("suite", suite_lisp, "synth-md-suite"),
                ("relation", rel_lisp, "synth-md-rel"),
            ):
                md_res = emit_contract(path, fmt="markdown")
                self.assertEqual(md_res.returncode, 0, (label, md_res.stderr))
                self.assertIn(ident, md_res.stdout)
                self.assertIn("sha256:", md_res.stdout)
                self.assertTrue(extract_fenced_block(md_res.stdout, "lisp"))
                self.assertTrue(extract_fenced_block(md_res.stdout, "edn"))

    def test_03_slash_keyword_roundtrip_and_prove(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            div_lisp = tmp_dir / "div.lisp"
            div_edn = tmp_dir / "div.edn"
            div_lisp.write_text(
                """
(defformal-suite "synth-real-div"
  :timeout-ms 10000
  :defs (dict :pos-real (dict :params #(#(:v :real))
                              :return :bool
                              :body (vec :> :v (vec :rat 0 1))))
  :declarations
  (vec (defmutant "div-mutant"
         :sorts (dict :a :real :b :real)
         :premise (vec :and (vec :pos-real :a) (vec :pos-real :b))
         :conclusion (vec := (vec :/ :a :b) (vec :rat 1 1)))))
""",
                encoding="utf-8",
            )
            e_res = emit_contract(div_lisp, fmt="edn", output_path=div_edn)
            self.assertEqual(e_res.returncode, 0, e_res.stderr)
            self.assertIn(":/", div_edn.read_text(encoding="utf-8"))

            # Always exercise missing-solver behavior (even on CI runners with Z3 installed):
            # standalone `axiom prove` must parse and validate `:/` cleanly and stop at
            # missing-solver (exit 5), never EDN syntax error (exit 4).
            no_z3_env = make_z3_free_env(tmp_dir)
            rc_miss, doc_miss, out_miss, err_miss = run_axiom_json("prove", div_edn, env=no_z3_env)
            self.assertEqual(rc_miss, 5, (out_miss, err_miss))
            self.assertEqual(doc_miss["error"], "operational")
            self.assertEqual(doc_miss["details"]["reason"], "missing-solver")

            z3_bin, z3_ver = find_z3()
            if require_z3_enabled():
                self.assertTrue(
                    z3_bin and z3_ver,
                    "AXIOM_REQUIRE_Z3=1 requires a working z3 binary on PATH or AXIOM_Z3_BIN",
                )
            if z3_bin and z3_ver:
                rc, doc, out, err = run_axiom_json(
                    "prove", div_edn, extra=("--z3", z3_bin, "--require-z3-version", z3_ver)
                )
                self.assertEqual(rc, 0, (out, err))
                self.assertEqual(doc["verdict"], "allow")


class TestNonExecutionSecurityBoundary(unittest.TestCase):
    """Offline evaluator must never execute host Lisp across all 11 commands & symlinks."""

    def _make_hostile_fixture(self, tmp_dir):
        sentinel = tmp_dir / "PWNED_SENTINEL"
        hostile_code = (
            f'#.(with-open-file (s "{sentinel}" :direction :output :if-exists :supersede) '
            f'(write-string "read-eval" s))\n'
            f'(with-open-file (s "{sentinel}" :direction :output :if-exists :supersede) '
            f'(write-string "runtime" s))\n'
            '(error "hostile lisp executed")\n'
        )
        hostile_lisp = tmp_dir / "hostile.lisp"
        hostile_lsp = tmp_dir / "hostile.lsp"
        hostile_cl = tmp_dir / "hostile.cl"
        for p in (hostile_lisp, hostile_lsp, hostile_cl):
            p.write_text(hostile_code, encoding="utf-8")

        # Direct symlink: evil.axl -> hostile.lisp
        direct_link = tmp_dir / "evil.axl"
        os.symlink(str(hostile_lisp), str(direct_link))

        # Relative multi-hop symlink: sub/evil.axl -> ../dir2/l2 -> ../hostile.lisp
        sub_dir = tmp_dir / "sub"
        dir2 = tmp_dir / "dir2"
        sub_dir.mkdir()
        dir2.mkdir()
        l2 = dir2 / "l2"
        os.symlink("../hostile.lisp", str(l2))
        rel_multihop = sub_dir / "evil.axl"
        os.symlink("../dir2/l2", str(rel_multihop))

        # Symlink loop
        loop1 = tmp_dir / "loop1.axl"
        loop2 = tmp_dir / "loop2.axl"
        os.symlink(str(loop2), str(loop1))
        os.symlink(str(loop1), str(loop2))

        # Valid relation & rows for check-relation pair tests
        valid_rel = tmp_dir / "valid-rel.edn"
        valid_rel.write_text(
            '{:schema/version 1 :id "r" :domains {:x [:a]} :observations {:ok :bool} :invariants [{:id "i" :assert :ok}]}\n',
            encoding="utf-8",
        )
        valid_rows = tmp_dir / "valid-rows.edn"
        valid_rows.write_text('[{:x :a :ok true}]\n', encoding="utf-8")

        return {
            "sentinel": sentinel,
            "lisp": hostile_lisp,
            "lsp": hostile_lsp,
            "cl": hostile_cl,
            "direct_link": direct_link,
            "rel_multihop": rel_multihop,
            "loop": loop1,
            "valid_rel": valid_rel,
            "valid_rows": valid_rows,
        }

    def test_01_all_eleven_commands_reject_hostile_lisp_before_load_blobs(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            fx = self._make_hostile_fixture(tmp_dir)
            missing_blob = f"missing={tmp_dir / 'does-not-exist.json'}"

            invocations = [
                ("validate", [AXIOM, "validate", "--input", fx["lisp"], "--format", "json"]),
                ("evaluate", [AXIOM, "evaluate", "--input", fx["lisp"], "--blob", missing_blob, "--format", "json"]),
                ("status", [AXIOM, "status", "--input", fx["lisp"], "--blob", missing_blob, "--format", "json"]),
                ("next", [AXIOM, "next", "--input", fx["lisp"], "--blob", missing_blob, "--format", "json"]),
                ("explain", [AXIOM, "explain", "--input", fx["lisp"], "--blob", missing_blob, "--format", "json"]),
                ("prove", [AXIOM, "prove", "--input", fx["lisp"], "--blob", missing_blob, "--format", "json"]),
                ("query", [AXIOM, "query", "--input", fx["lisp"], "--goal", "[:x 1]", "--blob", missing_blob, "--format", "json"]),
                ("agent-gate", [AXIOM, "agent-gate", "--input", fx["lisp"], "--blob", missing_blob, "--format", "json"]),
                ("macroexpand", [AXIOM, "macroexpand", "--input", fx["lisp"], "--format", "json"]),
                ("lower-v1", [AXIOM, "lower-v1", "--input", fx["lisp"], "--format", "json"]),
                ("check-relation-model", [AXIOM, "check-relation", "--model", fx["lisp"], "--rows", fx["valid_rows"], "--format", "json"]),
                ("check-relation-rows", [AXIOM, "check-relation", "--model", fx["valid_rel"], "--rows", fx["lisp"], "--format", "json"]),
            ]
            for label, cmd in invocations:
                proc = run_cmd(cmd)
                self.assertEqual(proc.returncode, 4, (label, proc.returncode, proc.stdout[:300], proc.stderr[:300]))
                doc = json.loads(proc.stdout)
                self.assertEqual(doc["error"], "invalid", (label, doc))
                self.assertFalse(fx["sentinel"].exists(), f"{label}: sentinel file was created!")

    def test_02_extensions_and_symlinks_rejected_before_load_blobs(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            fx = self._make_hostile_fixture(tmp_dir)
            missing_blob = f"missing={tmp_dir / 'does-not-exist.json'}"

            for label in ("lsp", "cl", "direct_link", "rel_multihop", "loop"):
                proc = run_cmd([AXIOM, "evaluate", "--input", fx[label], "--blob", missing_blob, "--format", "json"])
                self.assertEqual(proc.returncode, 4, (label, proc.returncode, proc.stdout[:300], proc.stderr[:300]))
                doc = json.loads(proc.stdout)
                self.assertEqual(doc["error"], "invalid", (label, doc))
                self.assertFalse(fx["sentinel"].exists(), f"{label}: sentinel file was created!")

    def test_03_symlinked_directory_component_plus_dotdot_hop_rejected(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            realdir = tmp_dir / "realdir"
            realsub = realdir / "sub"
            dir1 = tmp_dir / "dir1"
            realsub.mkdir(parents=True)
            dir1.mkdir()

            # Valid v2 harness inside .lisp so any bypass would exit 0 instead of 4
            real_hostile = realdir / "real_hostile.lisp"
            real_hostile.write_text(
                '{:schema/version 2 :project/id "pwned" :specs [] :tasks [] '
                ':obligations [] :rules [] :invariants [] :gates [] :events [] '
                ':required-observations #{}}\n',
                encoding="utf-8",
            )
            os.symlink("real_hostile.lisp", str(realdir / "hop2"))
            os.symlink("../hop2", str(realsub / "evil.axl"))
            os.symlink(str(realsub), str(dir1 / "linkdir"))

            attack_path = dir1 / "linkdir" / "evil.axl"
            missing_blob = f"missing={tmp_dir / 'does-not-exist.json'}"
            proc = run_cmd([AXIOM, "evaluate", "--input", attack_path, "--blob", missing_blob, "--format", "json"])
            self.assertEqual(proc.returncode, 4, (proc.returncode, proc.stdout[:400], proc.stderr[:400]))
            doc = json.loads(proc.stdout)
            self.assertEqual(doc["error"], "invalid", doc)


class TestEmitterHardening(unittest.TestCase):
    """Fail-closed hardening of scripts/axiom-dsl-emit."""

    def test_01_read_eval_and_two_form_attack_blocked_before_form_1(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            sentinel1 = tmp_dir / "SENTINEL_1"
            sentinel2 = tmp_dir / "SENTINEL_2"
            out_target = tmp_dir / "should-not-exist.edn"

            single = tmp_dir / "read-eval.lisp"
            single.write_text(
                f'#.(with-open-file (s "{sentinel1}" :direction :output :if-exists :supersede) '
                f'(write-string "pwn" s))\n(dict :a 1)\n',
                encoding="utf-8",
            )
            r1 = emit_contract(single, output_path=out_target)
            self.assertNotEqual(r1.returncode, 0)
            self.assertEqual(r1.stdout, "")
            self.assertFalse(sentinel1.exists())
            self.assertFalse(out_target.exists())

            two_form = tmp_dir / "two-form.lisp"
            two_form.write_text(
                f'(progn (setf *read-eval* t) '
                f'(with-open-file (s "{sentinel1}" :direction :output :if-exists :supersede) '
                f'(write-string "form1" s)))\n'
                f'#.(with-open-file (s "{sentinel2}" :direction :output :if-exists :supersede) '
                f'(write-string "form2" s))\n'
                '(dict :a 1)\n',
                encoding="utf-8",
            )
            r2 = emit_contract(two_form, output_path=out_target)
            self.assertNotEqual(r2.returncode, 0)
            self.assertEqual(r2.stdout, "")
            self.assertFalse(sentinel1.exists(), "Form 1 ran before upfront read-all rejected form 2 #.(...)!")
            self.assertFalse(sentinel2.exists())
            self.assertFalse(out_target.exists())

    def test_02_non_data_and_malformed_constructors_fail_closed(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            existing_out = tmp_dir / "untouched.edn"
            existing_out.write_text("{:keep true}\n", encoding="utf-8")

            bad_programs = [
                ("closure", "(lambda (x) x)\n"),
                ("hash-table", "(make-hash-table)\n"),
                ("float", "1.5\n"),
                ("ax-list", "(lst 1 2)\n"),
                ("ax-sym", '(sym "x")\n'),
                ("raw-cons", "(list 1 2)\n"),
                ("odd-dict", "(dict :a 1 :b)\n"),
                ("dup-dict", "(dict :a 1 :a 2)\n"),
                ("empty-file", "; comment only\n"),
                ("nil-blob-input", '(validate-blob-inputs "t" (dict "a" +ax-nil+))\n'),
                ("kw-space-harness", '(defharness "roundtrip" :required-observations (set-of (kw "a b")))\n'),
                ("kw-2arg-comma", '(defharness "roundtrip" :required-observations (set-of (kw "ns" "a,b")))\n'),
                ("kw-2arg-ns-semi", '(defharness "roundtrip" :required-observations (set-of (kw "a;b" "name")))\n'),
                ("kw-leading-colon", '(defharness "roundtrip" :required-observations (set-of (kw ":foo")))\n'),
                ("kw-native-space", '(defharness "roundtrip" :required-observations (set-of :|a b|))\n'),
                ("kw-native-bracket", '(dict :|a[0]| 1)\n'),
                ("kw-native-quote", '(dict :|a"b| 1)\n'),
            ]
            for label, src in bad_programs:
                p = tmp_dir / f"{label}.lisp"
                p.write_text(src, encoding="utf-8")
                res = emit_contract(p, output_path=existing_out)
                self.assertNotEqual(res.returncode, 0, (label, res.stdout, res.stderr))
                self.assertEqual(res.stdout, "", (label, res.stdout))
                self.assertEqual(existing_out.read_text(encoding="utf-8"), "{:keep true}\n", label)

    def test_03_malformed_blobs_and_float_json_fail_closed(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            float_json = tmp_dir / "float.json"
            float_json.write_text('[["start", 2, 0, 1.5]]\n', encoding="utf-8")

            # Float inside JSON blob rejected
            r_float = emit_contract(CONTRACTS / "pool.lisp", blobs=[("observations", float_json)])
            self.assertNotEqual(r_float.returncode, 0)
            self.assertEqual(r_float.stdout, "")

            # Malformed --blob (missing =)
            r_mal = run_cmd([EMIT, "--input", CONTRACTS / "pool.lisp", "--blob", "noequals"])
            self.assertNotEqual(r_mal.returncode, 0)
            self.assertEqual(r_mal.stdout, "")

            # Duplicate --blob name
            r_dup = emit_contract(
                CONTRACTS / "service.lisp",
                blobs=[("model", SYSTEM_EX / "good.json"), ("model", SYSTEM_EX / "broken.json")],
            )
            self.assertNotEqual(r_dup.returncode, 0)
            self.assertEqual(r_dup.stdout, "")

    def test_04_clean_stdout_and_atomic_output_refuses_symlink(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            res = emit_contract(CONTRACTS / "service.lisp", fmt="edn")
            self.assertEqual(res.returncode, 0, res.stderr)
            self.assertNotIn("This is SBCL", res.stdout)
            self.assertTrue(res.stdout.startswith("{"))

            victim = tmp_dir / "victim.txt"
            victim.write_text("do-not-overwrite\n", encoding="utf-8")
            sym_out = tmp_dir / "out-link.edn"
            os.symlink(str(victim), str(sym_out))
            r_sym = emit_contract(CONTRACTS / "service.lisp", fmt="edn", output_path=sym_out)
            self.assertNotEqual(r_sym.returncode, 0)
            self.assertEqual(r_sym.stdout, "")
            self.assertEqual(victim.read_text(encoding="utf-8"), "do-not-overwrite\n")
            # No temp files left behind
            leftovers = list(tmp_dir.glob(".axiom-dsl-emit.*.tmp"))
            self.assertEqual(leftovers, [])

    def test_05_wildcard_characters_in_paths_work_cleanly(self):
        with TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            in_dir = tmp_dir / "dir[1]*?"
            in_dir.mkdir()
            in_file = in_dir / "file[1]*?.lisp"
            in_file.write_text((CONTRACTS / "service.lisp").read_text(encoding="utf-8"), encoding="utf-8")
            blob_file = in_dir / "model[1]?.json"
            blob_file.write_text((SYSTEM_EX / "good.json").read_text(encoding="utf-8"), encoding="utf-8")
            out_file = tmp_dir / "newdir[2]*?" / "out[2]?.edn"

            res = emit_contract(
                in_file,
                fmt="edn",
                output_path=out_file,
                blobs=[("model", blob_file)],
            )
            self.assertEqual(res.returncode, 0, (res.stdout, res.stderr))
            self.assertEqual(res.stdout, "")
            self.assertTrue(out_file.exists())
            self.assertTrue(out_file.read_text(encoding="utf-8").startswith("{"))


class TestAxlDeprecationMetadata(unittest.TestCase):
    """Structured :axl-deprecation metadata in axiom lang-spec --format json."""

    def test_lang_spec_declares_axl_deprecation(self):
        proc = run_cmd([AXIOM, "lang-spec", "--format", "json"])
        self.assertEqual(proc.returncode, 0, proc.stderr)
        doc = json.loads(proc.stdout)
        dep = doc.get("axl-deprecation")
        self.assertIsInstance(dep, dict)
        self.assertEqual(dep.get("status"), "deprecated")
        self.assertEqual(dep.get("replacement"), "common-lisp-dsl")
        self.assertEqual(dep.get("authoring-package"), "axiom.dsl")
        self.assertEqual(dep.get("authoring-emitter"), "scripts/axiom-dsl-emit")
        self.assertEqual(dep.get("offline-evaluator-format"), "canonical-edn-v1")
        criteria = dep.get("sunset-criteria")
        self.assertIsInstance(criteria, list)
        self.assertGreaterEqual(len(criteria), 4)


if __name__ == "__main__":
    unittest.main()
