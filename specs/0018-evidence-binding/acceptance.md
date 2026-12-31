# Acceptance criteria

Construct two synthetic builds (**Build A** and **Build B**) that produce **identical visible transition tables** (`[initial, rows]`, identical `model-digest`) but have **distinct independently measured subject digests** (`subject_A != subject_B`).

## Concrete Two-Build Wire-Format Vectors

Let `C_cur` be the canonical v2 `contract/digest` of the reviewed contract (`pass.axl` or `refined.axl` with `:binding :bound`), `C_old` be an outdated contract digest (`C_old != C_cur`), `S_A` and `S_B` be the independently measured `sha256:` subject digests of Build A and Build B (`S_A != S_B`), and `ROWS` be the identical visible 4-row transition table for `single-ride-pass`:

```json
[
  ["valid", "tap",    "admitted", "spent"],
  ["valid", "reload", "rejected", "valid"],
  ["spent", "tap",    "rejected", "spent"],
  ["spent", "reload", "loaded",   "valid"]
]
```

| Blob | Legacy Spec 0015 (`system-gate`, `:binding :legacy`) | Bound Build A (`:binding :bound`) | Bound Build B (`:binding :bound`) |
| --- | --- | --- | --- |
| `review` | *(not used)* | `["synthetic-fare-reviewer", C_cur]` | `["synthetic-fare-reviewer", C_cur]` |
| `subject` | *(not used)* | `S_A` | `S_B` |
| `model` | `["valid", ROWS]` | `[C_cur, S_A, "valid", ROWS]` | `[C_cur, S_B, "valid", ROWS]` |
| `runs` | *(not used)* | `[C_cur, S_A, RUNS_A]` | `[C_cur, S_B, RUNS_B]` |
| `concrete` | *(not used)* | `[C_cur, S_A, "ready", CONC_A]` | `[C_cur, S_B, "ready", CONC_B]` |

### Expected Evaluation Matrix (for `evaluate` and `agent-gate`)

| Case | Supplied blobs | Exit | Verdict | `"behavior"` (`:finite-system`) report key expectations |
| --- | --- | --- | --- | --- |
| Valid Build A | `review, subject=S_A, model=model_A, runs=runs_A, concrete=conc_A` | `0` | `:allow` | `:binding :bound`, `:reason :system-complete`, `:observed 4`, `:subject-digest S_A`, `:model-digest M` |
| Valid Build B | `review, subject=S_B, model=model_B, runs=runs_B, concrete=conc_B` | `0` | `:allow` | `:binding :bound`, `:reason :system-complete`, `:observed 4`, `:subject-digest S_B`, same `:model-digest M`, distinct `decision/id` |
| Swapped model (A → B) | `review, subject=S_B, model=model_A, runs=runs_B, concrete=conc_B` | `3` | `:defer` | `:binding :bound`, `:reason :stale-subject`, `:observed 0`, `:initial nil`, `:model-digest nil`, `:reachable []`, no `:counterexample`, requirements `:defer`/`:stale-subject` |
| Swapped broken model (A → B) | `review, subject=S_B, model=[C_cur, S_A, "spent", BAD_ROWS], runs=runs_B, concrete=conc_B` | `3` | `:defer` | `:reason :stale-subject`, `:observed 0`, **no** `:counterexample`, never `:deny` |
| Swapped `runs` or `concrete` (A → B) | `review, subject=S_B, model=model_B, runs=runs_A` (or `concrete=conc_A`) | `3` | `:defer` | `"behavior"` `:allow`, `"histories"` (or `"refinement"`) `:defer` / `:stale-subject`, overall `:defer` |
| Stale contract | `review, subject=S_B, model=[C_old, S_B, ...], runs=[C_old, ...], concrete=[C_old, ...]` | `3` | `:defer` | `review` `:stale-review`, `model`/`runs`/`concrete` all `:stale-contract` with `:observed 0` |
| Stale old-vocab model | `model=[C_old, S_B, "old-start", [["old-start", "old-op", "old-out", "old-start"]]]` | `3` | `:defer` | `:reason :stale-contract`, `:observed 0` (vocabulary checked only after identity match) |
| Stale duplicate-row model | `model=[C_old, S_B, "valid", [ROW0, ROW0]]` | `4` | `:invalid` | Wire-format & duplicate check runs before staleness |
| Missing `subject` | `review, model=model_B, runs=runs_B, concrete=conc_B` (no `subject`) | `3` | `:defer` | `"behavior"`, `"histories"`, `"refinement"` all `:defer` / `:missing-subject` |
| Missing `model` | `review, subject=S_B, runs=runs_B, concrete=conc_B` (no `model`) | `3` | `:defer` | `"behavior"` `:defer` / `:missing-model`, `:observed 0` |
| Legacy 2-tuple on bound gate | `model=["valid", ROWS]` on `bound-system-gate` / `history-gate` / `refinement-gate` | `4` | `:invalid` | `{:reason :legacy-model-receipt}` naming `[contract-digest subject-digest initial transitions]` |
| Bound 4-tuple on legacy gate | `model=[C_cur, S_A, "valid", ROWS]` on `system-gate` (`:binding :legacy`) | `4` | `:invalid` | Rejected fail-closed; digests are never silently ignored |
| Legacy replay (`system-gate`) | `model=["valid", ROWS]` on `examples/system-completeness/service.axl` | `0` | `:allow` | `:binding :legacy`, `:reason :system-complete`, `:observed 20`, no `:contract-digest`/`:subject-digest` |

## Required Acceptance Cases

1. **Valid set of bound receipts (Build A and Build B)**
   - Supplying `{review, subject=S_A, model=model_A, runs=runs_A, concrete=conc_A}` evaluates to `:allow` (exit `0`) in `evaluate`, `status`, `explain`, and `agent-gate` with identical `decision/id`.
   - Supplying `{review, subject=S_B, model=model_B, runs=runs_B, concrete=conc_B}` also evaluates to `:allow` (exit `0`), with equal `model-digest` to Build A, distinct `subject-digest`, and distinct `decision/id`.
   - Permuting rows in `model` preserves the semantic `:finite-system` report (`model-digest`, `binding`, `result`, `reason`) while changing `blob-digests` and `decision/id`.

2. **Swapped table / swapped receipt between identical-table builds**
   - Swapping Build A's `model_A` into Build B's evaluation blocks approval (`:defer`, exit `3`) in both `evaluate` and `agent-gate`, with `"behavior"` reporting `:binding :bound`, `:result :defer`, `:reason :stale-subject`, `:observed 0`, `:initial nil`, `:model-digest nil`, `:reachable []`, every requirement `:defer` with `:reason :stale-subject`, and no `:counterexample`.
   - Swapping Build A's `runs_A` or `concrete_A` into Build B's evaluation likewise blocks approval (`:defer`, exit `3`, `:stale-subject`).
   - Swapping a **broken** Build A `model_A` (with wrong initial or wrong transition) into Build B still reports `:defer` (`:stale-subject`, exit `3`) and **never** leaks `:deny` or a `:counterexample` from the outdated subject.

3. **Stale contract**
   - Changing any part of the contract (state/input/output/transition/requirement, history depth, fault control, reviewer, concrete projection or `:binding`) invalidates ALL receipts together: `review` (`:stale-review`), `model` (`:stale-contract`), `runs` (`:stale-contract`) and `concrete` (`:stale-contract`), exiting `3` (`:defer`) with `observed = 0` on each.
   - Pre-0018 review digests (from `reviewed-system` before `:binding :bound`) defer with `:stale-review`.
   - A stale `model` receipt carrying an older contract's renamed vocabulary defers cleanly (`:stale-contract`, exit `3`) rather than failing as `:invalid`; a stale `model` receipt with duplicate `(state, input)` rows, non-vector rows, `> 4096` rows, or malformed structure still fails closed (`:invalid`, exit `4`).

4. **Missing evidence, incomplete observations, and raw-harness guards**
   - Omitting any one of `review`, `subject`, `model`, `runs` or `concrete` defers (exit `3`) with the exact reason (`:missing-review`, `:missing-subject`, `:missing-model`, `:missing-runs`, `:missing-concrete`).
   - Omitting `subject` defers `"behavior"`, `"histories"` and `"refinement"` together with `:missing-subject` (even when `model`, `runs` and `concrete` are supplied).
   - Setting `:complete? false` on the `model` observation demotes an otherwise matching bound model to `:defer` (`:incomplete-observation`, exit `3`).
   - `:claim-asserted` and `:evidence-recorded` events never discharge bound `:finite-system` obligations.
   - Raw-harness adversarial rejections (`:invalid`, exit `4`, never exit `5` `TYPE-ERROR`):
     - Reordering `:history-suite` or `:finite-refinement` before `:finite-system` works cleanly for valid bound contracts (no false C1 collision), still enforces `:bound` even when `:binding` is omitted, and rejects `:binding :legacy`.
     - Omitting or passing non-string `:model` on `:history-suite` / `:finite-refinement` exits `4` (`:invalid`).
     - Sharing `:observation-kind` between any two of `("finite-system" "contract-review" "history-suite" "finite-refinement")` (e.g., bound `:finite-system` and `:finite-refinement`, or `:contract-review` and `:finite-system`).
     - Passing a non-map non-nil `:candidate` (e.g., `"bogus"`, `42`, `false`, `[]`) or `{:source-digest nil}` or `{:contract-digest nil}`.
     - Passing an invalid `:binding` value (`nil`, `"bound"`, `:ns/bound`).

5. **Legacy replay and explicit migration path**
   - Legacy Spec 0015 contracts (`system-gate`, `examples/system-completeness/service.axl`) continue to replay `[initial, transitions]` with unchanged verdicts (`allow` `0`, `deny` `2`, `defer` `3`), report `:binding :legacy`, keep `examples/system-completeness/architecture.py` and `review.template.html` green, and show an explicit unbound-legacy notice in Markdown.
   - Supplying a legacy 2-tuple `[initial, transitions]` to a bound gate (`history-gate`, `refinement-gate`, `bound-system-gate` or `:binding :bound`) fails closed with `:invalid` (exit `4`) and a migration diagnostic (`:reason :legacy-model-receipt`) naming `[contract-digest subject-digest initial transitions]`.
   - Supplying a bound 4-tuple `[contractDigest, subjectDigest, initial, transitions]` to a legacy `:binding :legacy` gate fails closed with `:invalid` (exit `4`).
   - Migrating a standalone `system-gate` to `bound-system-gate` accepts matching 4-tuple bound receipts (`:allow`, exit `0`), blocks swapped subjects (`:defer`, exit `3`, `:stale-subject`), blocks stale contracts (`:defer`, exit `3`, `:stale-contract`), enforces closed receipt envelopes (`:invalid`, exit `4`), and fails closed (`:invalid`, exit `4`, never exit `5`) on `bound-system-gate`, `history-gate`, and `refinement-gate` if `nil`, a single blob map `(get *inputs* "model")`, any non-map, or a non-blob map value is passed instead of `*inputs*`. `(keys nil)` and `(vals nil)` continue returning `[]`, while 0-arg, multi-arg, and non-map calls to `keys`/`vals` fail closed with exit `4` (`:invalid`).

6. **Verification and honest scope**
   - Full `./scripts/check` passes (including Lisp suites, static core-purity scans verifying `AXIOM.SYSTEM` `:use`s only `COMMON-LISP` via live package list and `src/system.lisp`, `test_evidence_binding.py`, `test_history_checks.py`, `test_finite_refinement.py`, `test_system_completeness.py`, `test/system_reference.py` covering both legacy and bound modes, Spec 0018 `.axl` gates + M1/M2/M3/M5 mutation probes, and live Z3).
   - `examples/history-checks/proof/calibrate.py` unpacks and checks the bound 4-tuple `model` receipt alongside `concrete`.
   - Markdown output and Spec 0018 docs explicitly record controller-authenticated inputs (`contract`, `review`, `subject`, `model`, `runs`, `concrete`) and keep the proof scoped to the reported deterministic finite machine.
