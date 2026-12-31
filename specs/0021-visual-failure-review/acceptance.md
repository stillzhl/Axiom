# 0021 — Acceptance Criteria

All acceptance checks below must pass locally via `AXIOM_REQUIRE_Z3=1 ./scripts/check` before Spec 0021 can be marked verified.

## 1. Declarative C4 Architecture (`src/architecture.lisp`, `src/harness.lisp`)

| Case | Expected outcome |
| --- | --- |
| Valid `:architecture` with `:system`, `:container`, 1..64 `:components`, optional `:model`, `:obligations`, `:code` (`:file`, `:symbol`, `:lines`) | Validated cleanly (`exit 0`); `:architecture` pinned into `contract/digest` |
| Adding, editing, or removing `:architecture` (component owner, inputs, or `:code` pointer) | Changes `contract/digest` deterministically (invalidating prior review approvals and bound receipts) |
| Legacy harness omitting `:architecture` | Preserves 100% identical `contract/digest` and report keys (`test_lisp_dsl.py`, `test_system_architecture.py`, `test_define_completeness.py`, `examples/history-checks/*.json`) |
| Duplicate component `:id` or duplicate component `:name` or empty `:components []` or `> 64` components | Fail closed exit `4` (`:invalid`, `:reason :duplicate-component-id` / `:duplicate-component-name` / `:invalid-components`) |
| Empty component `:inputs []` or duplicate input within one component | Fail closed exit `4` (`:invalid`, `:reason :empty-component-inputs` / `:duplicate-component-input`) |
| Same input owned by two components | Fail closed exit `4` (`:invalid`, `:reason :ambiguous-component-owner`) |
| Component input not declared in target `:finite-system` `:inputs` | Fail closed exit `4` (`:invalid`, `:reason :unknown-component-input`) |
| System input with no owning component | Fail closed exit `4` (`:invalid`, `:reason :missing-component-owner`, deterministic `:missing-inputs`) |
| `:model` references nonexistent or non-`:finite-system` obligation, OR multiple `:finite-system` obligations without `:model` | Fail closed exit `4` (`:invalid`, `:reason :unknown-architecture-model` / `:ambiguous-architecture-model`) |
| Component `:obligations` references unknown obligation ID or duplicate ID | Fail closed exit `4` (`:invalid`, `:reason :unknown-component-obligation` / `:duplicate-component-obligation`) |
| Unsafe `:code :file` (leading `/`, `..` segment, `.` segment, `\`, `:`, NUL/control chars, blank, `> 512` chars) | Fail closed exit `4` (`:invalid`, `:reason :invalid-code-path`) |
| Invalid `:code :symbol` (blank, whitespace, `<script>`, control chars) or invalid `:code :lines` (`L0`, `L10-L5`, `L01`, `10-20`, `nil`) | Fail closed exit `4` (`:invalid`, `:reason :invalid-code-symbol` / `:invalid-code-lines`) |

## 2. Shortest Witnessed Disagreement & C4 Routing Projection (`axarch:project-failure-review`)

| Case | Expected outcome |
| --- | --- |
| `:finite-system` `transition-mismatch` on a reachable state (e.g., `waiting + promote` reachable in 2 steps from `serving`) | `:shortest-replay` contains exact shortest BFS prefix (`serving -> down -> waiting`) followed by the failing `waiting + promote` step with expected vs actual reply/next/effects, `:unreachable-from-initial? false`, responsible C4 component + `:code`, `:declared-rules`, and `:affected-requirements` |
| `:finite-system` `transition-mismatch` on an unreachable state | `:unreachable-from-initial? true`, `:shortest-replay` contains 1-step direct `(state, input)` disagreement with expected vs actual and responsible C4 component |
| `:finite-system` `requirement-violated` or `initial-mismatch` | Exact failing prefix with expected vs actual (or empty replay for `initial-mismatch`) and component routing |
| `:history-suite` failure (healthy mismatch, `control-survived`, `wrong-fault`) | Shortest failing prefix with expected vs actual at failing step and responsible C4 component |
| `:finite-refinement` failure (`refinement-mismatch` / `concrete-start-mismatch`) | Shortest BFS concrete-to-abstract failing prefix (`:concrete-before`, `:concrete-after`, abstract expected vs actual) and responsible C4 component |
| `:fault-injection` failure (`baseline-mismatch`, `fault-survived`, `wrong-fault-symptom`, `recovery-failed`) | Shortest failing prefix with `:inject-at` marker, `:fault-kind`, `:mode`, `:variant`, expected vs actual (including ordered effects), and responsible C4 component + `:code` |
| `:relation-table` and `:formal-proof` failures | Concrete counterexample rule/witness row or failed declaration ID/model assignment + component routing via `:obligations` |
| Healthy or deferred run | `:advisory true`, exact `decision/id` & `verdict` preserved untouched, full `:operations` and `:components` index computed from full declared contract |

## 3. Declarative Failure Injection (`src/faults.lisp`, `src/harness.lisp`)

| Case | Expected outcome |
| --- | --- |
| Unknown `:fault-kind` (outside 8-kind closed enum), unknown `:mode`, empty/over-limit scenarios (`0` or `> 256`), empty/`> 32` steps, total steps `> 4096`, `inject-at < 1` or `> len(inputs)` | Fail closed exit `4` (`:invalid`, exact `:reason` keyword) |
| `:detect-fault` missing `:expect-fault` or supplying `:expect-recovery`, OR `:tolerate-fault` missing `:expect-recovery` or supplying `:expect-fault` or wrong recovery length | Fail closed exit `4` (`:invalid`, `:reason :invalid-fault-mode-fields` / `:invalid-recovery-length`) |
| `:detect-fault` whose `:expect-fault` equals the declared healthy transition at `inject-at` | Fail closed exit `4` (`:invalid`, `:reason :noop-fault-scenario`) |
| Scenario `:component` does not exist in `:architecture` or does not own `(nth inputs (1- inject-at))` | Fail closed exit `4` (`:invalid`, `:reason :fault-component-mismatch`) |
| `:require-component-coverage? true` without `:architecture` OR leaving any C4 component untargeted | Fail closed exit `4` (`:invalid`, `:reason :missing-architecture` / `:uncovered-fault-component` with `:uncovered-components`) |
| `:required-fault-kinds` missing a required fault kind in `:scenarios` | Fail closed exit `4` (`:invalid`, `:reason :missing-fault-kind` with `:missing-fault-kinds`) |
| `:fault-injection` referencing a `:finite-system` obligation with `:binding :legacy` | Fail closed exit `4` (`:invalid`, `:reason :legacy-binding-forbidden`; Spec 0018 binding preserved automatically via `referenced-finite-system-ids`) |
| Missing subject, missing receipt, stale contract digest (including stale 4-tuple receipt against 5-tuple `:effects` contract), or stale subject digest | Returns `:defer` (`exit 3`, `:reason :missing-subject` / `:missing-fault-runs` / `:stale-contract` / `:stale-subject`, `:missing` contains all `2 * M` pairs), NOT exit `4` |
| Duplicate `(scenario-id, variant)`, unknown variant, unexpected scenario, step-length mismatch, or input mismatch in receipt | Fail closed exit `4` (`:invalid`) |
| Baseline run diverges from declared healthy model | Returns `:deny` (`exit 2`, `:reason :baseline-mismatch`) |
| Injected run diverges before `inject-at`, or `:detect-fault` produces unexpected symptom at `inject-at`, OR `:detect-fault` trailing step `k > inject-at` diverges from declared healthy `table[(state, inputs[k-1])]` from post-fault `state` | Returns `:deny` (`exit 2`, `:reason :wrong-fault-symptom`, exact `expected` vs `actual` and shortest failing prefix `1..k`) |
| `:detect-fault` injected run matches healthy at `inject-at` (fault survived undetected) | Returns `:deny` (`exit 2`, `:reason :fault-survived`) |
| `:detect-fault` or `:tolerate-fault` injected run succeeds but baseline is missing | Returns `:defer` (`exit 3`, scenario status `:no-baseline`, `:missing` includes `[scenario-id "baseline"]`) |
| `:tolerate-fault` injected run diverges from `:expect-recovery` at step `k >= inject-at` (including ordered effect leak/omission) | Returns `:deny` (`exit 2`, `:reason :recovery-failed`, shortest failing prefix `1..k`) |
| All baselines match healthy, all `:detect-fault` match `:expect-fault` (+ post-fault healthy trailing steps), all `:tolerate-fault` match `:expect-recovery`, fresh digests | Returns `:allow` (`exit 0`, `:reason :fault-campaign-verified`, `:obligation/evidence-class :bounded-observation`, `:obligation/bounded? true`) |

## 4. Common Lisp DSL, Offline HTML, Enhanced Markdown & CLI

| Case | Expected outcome |
| --- | --- |
| `defcomponent`, `defarchitecture`, `deffault-scenario`, `deffault-campaign`, `fault-injection-gate`, `visual-fault-gate` with unknown keys, explicit `nil` on strict sequences / optional `&key` args (`:architecture nil`, `:inputs nil`, `:reviewer nil`, etc.), `nil` for `:require-component-coverage?`, `:concrete` without `:reviewer`+`:history-campaign`, or `:reviewer` inside `:history-campaign` | Fail closed exit `4` (`:invalid`) |
| `axiom evaluate --input HARNESS.edn --format html` on healthy / failed / deferred v2 harness | Exits `0` / `2` / `3` respectively; emits self-contained HTML with strict CSP, advisory banner, interactive C4 graph, shortest witnessed replay player, expected vs actual diff, fault-injection badges, and component/code pointer |
| `axiom review --input HARNESS.edn --format json\|edn\|markdown\|html` | Exits `0` on valid v2 harness preserving exact `verdict` and `decision/id`; calls `reject-lisp-source!` BEFORE `load-blobs!` and rejects `.lisp`/`.lsp`/`.cl` (including symlinks) and v1 scenarios with exit `4` |
| HTML & Markdown injection probe (`</script><script>alert(1)</script>`, `<svg onload=...>`, Mermaid reserved IDs `"end"`/`"click"`, backticks, pipes, bidi control chars in labels/descriptions) | Zero raw unescaped payload in server-rendered HTML, JSON payload (`<`, `>`, `&`, `U+2028`, `U+2029`), or Markdown; Mermaid uses synthetic node IDs (`U0..Uk`, `C0..Cm`) + `diagram-label` + `show-aliases`; zero `.innerHTML` / `outerHTML` / `insertAdjacentHTML` / `document.write` / `eval(` / `http://` / `https://` in HTML output |
| Static purity check, standalone loaders, kernel-path protection & full regression suite (`AXIOM_REQUIRE_Z3=1 ./scripts/check`) | All `9` core modules (`system`, `histories`, `refinement`, `architecture`, `faults`, `smt`, `harness`, `review`, `dsl`) pure `:cl` (zero I/O, zero host eval); `src/architecture.lisp` & `src/faults.lisp` registered in `build.lisp`, `test/test-helper.lisp`, `scripts/axiom-dsl-emit`, `scripts/check-ledger-helper.lisp`, `test/spec-0004-github-test.lisp`, and `axexec:+kernel-paths+`; 100% of Spec `0001`–`0021` CL and Python tests pass |
