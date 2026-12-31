# 0020 — Acceptance Criteria

All acceptance checks below must pass locally via `AXIOM_REQUIRE_Z3=1 ./scripts/check` before Spec 0020 can be marked verified.

## 1. Total Deterministic Rules, Rejections & Effects

| Case | Expected outcome |
| --- | --- |
| Duplicate `(state, input)` rule in contract or candidate receipt | Fail closed exit `4` (`:invalid`, `:reason :duplicate-transition-rule`, `:state`, `:input`) |
| Missing `(state, input)` pair in contract | Fail closed exit `4` (`:invalid`, `:reason :incomplete-rules`, `:expected`, `:declared`, deterministic `:missing-rules` vector) |
| Completeness mode activated (`:strict? true`, `:effects`, `:invariants`, or `:exclusions`) without `:rejections` | Fail closed exit `4` (`:invalid`, `:reason :missing-rejection-rules`) |
| `:strict? false` combined with any completeness field (`:rejections`, `:effects`, `:invariants`, `:exclusions`) | Fail closed exit `4` (`:invalid`, `:reason :contradictory-strict-flag`) |
| Empty `:rejections []` without `:category :no-rejections` exclusion | Fail closed exit `4` (`:invalid`, `:reason :missing-rejection-rules`) |
| Empty `:rejections []` WITH `:category :no-rejections` exclusion | Validated cleanly (`exit 0`) |
| Non-empty `:rejections` combined with `:category :no-rejections` system exclusion | Fail closed exit `4` (`:invalid`, `:reason :contradictory-no-rejections-exclusion`) |
| Non-empty `:rejections` with any declared rejection never emitted by `:transitions` | Fail closed exit `4` (`:invalid`, `:reason :missing-rejection-rules`, deterministic `:uncovered-rejections`) |
| `:rejections` containing an output not in `:outputs` | Fail closed exit `4` (`:invalid`) |
| System with `:effects` and 4-tuple transition (contract or fresh candidate) | Fail closed exit `4` (`:invalid`, `:reason :invalid-transition-arity`) |
| System with `:effects` and undeclared effect in 5-tuple row | Fail closed exit `4` (`:invalid`, `:reason :unknown-effect`) |
| System with `:effects` and duplicate effect in 5-tuple row | Fail closed exit `4` (`:invalid`, `:reason :duplicate-effect`) |
| Candidate 5-tuple row with reordered effects (e.g. `["reply" "wal"]` vs declared `["wal" "reply"]`) | Returns `:deny` (`exit 2`, `:reason :transition-mismatch`, showing expected vs actual ordered effects) |
| Stale 4-tuple bound model receipt evaluated against a 5-tuple `:effects` contract | Returns `:defer` (`exit 3`, `:reason :stale-contract`), NOT exit `4` |
| Healthy 5-tuple system combined with `:history-suite` (including fault control) and `:finite-refinement` | Evaluates cleanly (`exit 0` `:allow`; fault-control survival still detected as `"control-survived"`) |

## 2. Contradictory Requirements (Completeness Mode)

| Case | Expected outcome |
| --- | --- |
| Two `:possible` requirements with shared input prefix requiring different outputs at step `k` | Fail closed exit `4` (`:invalid`, `:reason :contradictory-requirements`, `:conflict-kind :conflicting-possible-outputs`) |
| Two `:possible` requirements with identical traces and conflicting `:end` states | Fail closed exit `4` (`:invalid`, `:reason :contradictory-requirements`, `:conflict-kind :conflicting-possible-ends`) |
| `:forbidden` requirement matching a prefix of `:possible` (with no `:end`), or matching identical trace with compatible `:end` | Fail closed exit `4` (`:invalid`, `:reason :contradictory-requirements`, `:conflict-kind :possible-forbidden-conflict`) |
| `:possible` requirement contradicted by declared model from `:initial` | Fail closed exit `4` (`:invalid`, `:reason :contradictory-requirement`, `:conflict-kind :possible-contradicts-model`) |
| `:forbidden` requirement permitted by declared model from `:initial` | Fail closed exit `4` (`:invalid`, `:reason :contradictory-requirement`, `:conflict-kind :forbidden-permitted-by-model`) |
| Legacy contract (no completeness fields) with model-vs-requirement mismatch (`test_system_completeness.py:test_final_state_and_forbidden_word`) | Existing Spec 0015 behavior preserved (`evaluate` exits `2`, `:reason :requirement-violated`) |

## 3. Finite-System Invariants: Exhaustive Proof, Assumptions & Premise Witness

| Case | Expected outcome |
| --- | --- |
| Invariant whose `:when` matches 0 declared rows | Fail closed exit `4` (`:invalid`, `:reason :vacuous-invariant-premise`) |
| Invariant whose `:when` matches a row that violates `:assert` | Fail closed exit `4` (`:invalid`, `:reason :invariant-contradicts-model`, concrete `:counterexample` row) |
| Invariant using `:is-rejection` / `:is-rejection?` without `:rejections`, or `:has-effect` / `:no-effects` / `:effect-count` without `:effects`, or cross-domain comparison (`[:= :state :input]`), or unanchored literal comparison (`[:= "a" "b"]`), or unknown literal/operator/sort mismatch/depth > 32/nodes > 256 | Fail closed exit `4` (`:invalid`) |
| Satisfied invariant over complete deterministic model (including `:is-rejection?` used directly as `:bool`) | Report includes proof record with `:status :proved`, `:proof-scope :all-declared-transitions`, `:checked-transitions == :total-transitions`, `:assumptions`, `:premise-witness` (first matching declared row), and `:candidate-status :proved` on healthy complete candidate |
| Candidate with an observed row violating an invariant | `:candidate-status :violated` with `:candidate-counterexample` (and overall `:deny`) |
| Complete candidate with 0 rows matching an invariant's `:when` premise (e.g. candidate omitted all rejection outputs) | `:candidate-status :vacuous` (never falsely labeled `:proved`) |
| `rejections-preserve-state` and `rejections-have-no-effects` DSL helpers | Expand cleanly, prove exhaustively on healthy models, and fail closed on a rejecting rule that mutates state or emits effects |

## 4. SMT Formal Proofs: Assumptions & Premise Witnesses

| Case | Expected outcome |
| --- | --- |
| `defproof-law` / `:proof` with `:assumptions` and `:premise-witness? true` under live pinned Z3 `4.8.12` | Phase `"premise"` extracts concrete model (recorded on both declaration `"premise-witness"` and `"premise"` phase `"model"`); declaration report includes `"assumptions"` and `"premise-witness"` map; verdict `:allow` (`exit 0`) |
| Zero-variable `:proof` (`:sorts {} :premise true :premise-witness? true`) under live Z3 `4.8.12` | Extracts `{}` cleanly and renders `- **Premise witness** \`(no variables)\`` in Markdown (never empty `` `` ``) |
| `:premise-witness? true` on `:witness` declaration, or malformed `:assumptions`, or `(defproof-law "p" :premise-witness? nil ...)` / `(defcompleteness :strict? nil ...)` | Fail closed exit `4` (`:invalid`) |
| Phase `"premise"` returning `sat` without a valid model map when `:premise-witness? true` | Fail closed `:operational` (`exit 5`, `:reason :malformed-model`) |
| Unpinned S7 admission gate on `:premise-witness? true` declaration | Returns `:defer` (`exit 3`, `:reason :unpinned-solver`) with `"premise-witness": null` and `"assumptions"` preserved |
| Offline `verify-proof-evidence` on `:premise-witness? true` declaration with `:verdict :allow` and missing/non-map `"premise-witness"` | Fail closed exit `4` (`:invalid`, `:reason :missing-premise-witness` / `:malformed-evidence`) |
| Offline `verify-proof-evidence` on `:premise-witness? true` declaration with valid `"premise-witness"` map and matching digests | Returns `:allow` preserving `"premise-witness"` and `"assumptions"` (and renders `- **Premise witness**` in Markdown review) |
| Legacy `:proof` omitting `:assumptions` and `:premise-witness?` (`spec-0012-smt-test.lisp:75`) | `extract-model?` on `"premise"` remains `false`; `declaration-digest` and `suite-digest` remain 100% identical to Spec 0012 |

## 5. Explicit Exclusions, DSL Strictness, Evidence Classification & Markdown Review Separation

| Case | Expected outcome |
| --- | --- |
| Unknown exclusion `:category`, blank `:id`/`:reason`, duplicate `:id`, > 128 exclusions, or `(defharness "p" :exclusions nil)` / `(performs "in" "out" "next" (dict :a 1))` | Fail closed exit `4` (`:invalid`) |
| Adding, editing, or removing a harness-level `:exclusions` entry | Changes `contract/digest` deterministically (invalidating prior review approvals) |
| Legacy harness omitting `:exclusions` | Preserves 100% identical `contract/digest` (`examples/history-checks/{review,refined-review}.json` and `test_lisp_dsl.py`) |
| Structured `evaluate` JSON/EDN output for all 13 obligation kinds | Every obligation includes `:obligation/evidence-class` and `:obligation/bounded?` (`false` for `:formal-proof`, `:finite-system`, `:finite-refinement`, `:contract-review`; `true` for `:relation-table`, `:history-suite`, `:test-suite`, `:simulation`, `:property`, `:fault-matrix`, `:model-check`, `:trace-invariant`, `:horn-goal`) |
| `axiom evaluate --format markdown` on mixed completeness harness (including `<svg>` / backtick / bidi injection in `:assumptions` and `:exclusions`) | Separates `## Formal proofs and exhaustive model checks` from `## Bounded observations` (with explicit scope banner and per-obligation evidence-class badge, plus `Evaluated over observed trace facts only.` under `## Trace invariants`); shows `:assumptions` and `- **Premise witness**` on `:formal-proof` (distinct from `:witness`'s `- **One possible case**`, preserving `test_project_dsl.py:143`); separates `together` declarations when `:assumptions` differ; renders `:rejections`, `:effects` column, `### Model invariants`, and `### Exclusions` (system + harness) with full literal escaping (`assertNotIn("<svg>", md)`) |
| Static purity check, kernel-path protection & full regression suite (`AXIOM_REQUIRE_Z3=1 ./scripts/check`) | All core packages (`axiom.system`, `axiom.smt`, `axiom.harness`, `axiom.dsl`, `axiom.review`) pure `:cl` (zero I/O, zero host eval); `src/smt.lisp` and `src/relation.lisp` in `+kernel-paths+`; 100% of Spec `0001`–`0020` CL and Python tests pass |
