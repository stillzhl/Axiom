# 0018 — Local verification

**Status:** Proposed — local implementation (`T1`–`T4`) complete and checked on branch `feat/spec-0018-evidence-binding` based on `e384184` (`main`, PR #62 merged). **Human approval, hosted CI, and merge remain pending.**

Toolchain: SBCL `2.2.9.debian`, Python `3.12`, Z3 `4.8.12` (Lean 4.8.0 not installed in this VM; `examples/history-checks/proof/calibrate.py` was syntax-checked and updated for bound 4-tuple `model` receipts, but the optional Lean audit was not re-executed here).

## Local checks (`./scripts/check`)

- Full `./scripts/check` with live Z3 (`4.8.12`) passed (`exit 0`):
  - **Common Lisp test suite (`test/run-tests.lisp`):** `86` passed, `0` failed, `0` skipped (`2,162` assertions, including `SPEC0012-Z3-LIVE-BINARY-SMOKE` and extended `SPEC0004-STATIC-GET-ONLY-AND-ZERO-SOCKET-SCANS` verifying `AXIOM.SYSTEM` `:use`s only `COMMON-LISP` in both the live image and `src/system.lisp`).
  - **Specs `0001`–`0012` CLI, ledger, benchmark, pytest-retention, relation-table, 31/31 Spec `0012` mutation probes, and live Z3 `prove` gates:** passed.
  - **Python suites:**
    - `test/test_project_dsl.py`: `12/12` passed.
    - `test/test_system_completeness.py`: `13/13` passed (legacy Spec 0015 replay preserved with `:binding :legacy`).
    - `test/test_system_architecture.py`: `5/5` passed.
    - `test/test_history_checks.py`: `13/13` passed (with bound 4-tuple `model` receipts).
    - `test/test_finite_refinement.py`: `11/11` passed (`refinement_reference.py`: `1,527` cases agree).
    - `test/test_evidence_binding.py`: `7/7` test groups passed covering two-build identical-table valid runs (same `model-digest`, distinct `subject-digest` and `decision/id`, row-order invariance), swapped `model`/`runs`/`concrete` and broken swapped `model` (`:defer`/`:stale-subject`, `observed=0`, no counterexample, non-contradictory Markdown prose), stale contract + pre-0018 review digest invalidation + old-vocab stale vs duplicate/malformed/oversized stale receipts, missing blobs / `:complete? false` / quarantined claims, raw-harness guards (reordered obligations, `:binding :legacy` rejection on referenced systems, invalid `:binding` values, non-string/omitted `:model`, C1 shared `:observation-kind` rejection, C2/Finding 5 non-map `:candidate` and null candidate digests), legacy replay + `bound-system-gate` standalone migration, `validate-blob-inputs` symmetry across `bound-system-gate`/`history-gate`/`refinement-gate`, `keys`/`vals` arity & `nil` compatibility, and `lang-spec` catalog export.
  - **Differential oracle (`test/system_reference.py`):** `68,544` legacy cases + `612` bound cases agree with the independent Python oracle (plus direct bound checks for `:legacy-model-receipt`, old-vocab `:stale-contract`, and duplicate-row stale `:invalid`).
  - **Examples (`examples/history-checks/run.py`):** verified all 6 modes (`evaluate` `0`, `--broken` `2`, `--surviving-control` `2`, `--late` `0`, `--refine` `0`, `--refine --late` `2`) emit and verify bound 4-tuple `model` receipts (`:binding :bound`).
  - **Static core-purity scan & consumer neutrality:** clean across `src/system.lisp`, `src/histories.lisp`, `src/refinement.lisp`, `src/harness.lisp`, `src/review.lisp`, and `src/axl.lisp`; zero consumer-specific references; `git diff --check` clean.

## Spec 0018 `.axl` meta-harness checks (`examples/evidence-binding/`)

- **Macro parity:** Exact byte-for-byte identity verified for `defspec0018-harness` across `01-bootstrap-defer.axl`, `02-adversarial-counterexamples-deny.axl`, and `03-verified-target-allow.axl`.
- **`axiom validate`:** `valid?: true` on all 3 models.
- **Stage 1 (`01-bootstrap-defer.axl`):** `evaluate` exits `3` (`:defer`, 4 required observation domains missing, 1 `:claim-asserted` quarantined); `next` marks `T2-pure-bound-model-checker` eligible.
- **Stage 2 (`02-adversarial-counterexamples-deny.axl`):** `evaluate` exits `2` (`:deny`, all 9 safety invariants violated, Horn goal violated, `0` vacuous `forall-empty-complete` proofs); `query` verified all **45/45** leak, conflict, unknown-tag, self-equal, and missing-check rules fired individually.
- **Stage 3 (`03-verified-target-allow.axl`):** `evaluate` exits `0` (`:allow`, `19/19` obligations satisfied, `1` `:claim-asserted` quarantined, `0` vacuous proofs); `evaluate`, `status`, `explain`, `agent-gate`, and `agent-gate --protocol claude-stop-hook` (`decision: "approve"`) all produced identical `decision/id` `sha256:04744e008e4df559d2fcdbfc668a32fc5e69eb7dda5fc837fe930fa37a10754f` (`contract/digest` `sha256:e177aa6dba03e14d84f53e74883af5108ed40b175644b00a7b30b25ebaac3b0f`).
- **Mutation & bypass probes on `03-verified-target-allow.axl`:**
  - M1 (`28/28` across all 9 `:evidence-recorded` events: `:passed? false` -> `2`, `:fresh? false` -> `3`, tampered string `:contract-digest` -> `3`, `:seed-count 99` -> `3`; note v2 `evaluate-evidence-obligation` checks `:contract-digest` on `:evidence-recorded` when supplied as a string, whereas bound observation receipts require valid string digests unconditionally).
  - M2 (`4/4` `:complete? false` -> `3`), M3 rule-head spoofing (`exit 4`), and `15/15` Finding 1/2/6 bypass probes (failing valid-build `:runs`/`:concrete`, orphan 0-obs/`:allow`/`:defer` inconsistencies, unknown migration/envelope tags, conflicting case verdicts, self-equal swap/stale cases, wrong-reviewer admit, row-order drift) all blocked; wired into `./scripts/check`.

## Review provenance

- **Initial `T1` authoring & self-audit (Gemini Neon Extra High):** Authored Spec 0018 and the three `.axl` models and completed Rounds 1–2 self-audits (C1–C3, H1–H6, M1–M5, L1–L3, R2-H1–H2, R2-M1–M4, R2-L1–L2).
- **Independent distinct-model review & implementation (Gemini Carbon High):** Under the owner-updated Independent Frontier Model Review Gate (distinct frontier model from the author, replacing the Claude Opus 5.5 requirement), independently reviewed `T1` against the live codebase and binary, surfaced Findings 1–8, closed all 8 findings in `T1`, and implemented and verified `T2`–`T4`. **No Claude review was performed.**
- **PR #63 review fix:** Tightened `validate-blob-inputs` in `stdlib/prelude.axl` to reject `nil` blob values (`{"model" nil}`, `{"subject" nil}`) fail-closed with exit `4` (`:invalid`), added regression coverage in `test/test_evidence_binding.py`, and re-ran full `./scripts/check`.
- **Human review:** Pending.

## Scope and limits

Offline receipt binding guarantees cryptographic consistency of `review`, `subject`, `model`, `runs`, and `concrete` against one canonical contract digest and one subject digest. A trusted controller outside Axiom must still authenticate reviewer identity and timing, load protected contract/prelude/evaluator revisions, measure `subject` independently outside candidate control, and execute isolated candidate and fault probes. Finite-system and finite-refinement claims remain scoped to the reported deterministic finite machine.
