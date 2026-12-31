# 0021 — Visual Failure Review & Declarative Failure Injection

**Proposed.** Roadmap Order 4 from PR #62 (*"Review a failure visually"*) and [`docs/roadmap.md`](../../docs/roadmap.md), paired with the owner enhancement promoting **declarative failure injection** (`:fault-injection`) to a first-class, digest-bound Axiom obligation integrated directly with C4 component ownership and visual failure replay.

Starting from any failed rule or obligation, a reviewer can replay the shortest witnessed disagreement step-by-step, inspect expected vs actual replies/states/effects, trace fault-injection steps (`inject-at`, `fault-kind`, `mode`), and locate the responsible C4 component and code pointer—entirely offline in pure Common Lisp (`--format html`, `--format markdown`, and `axiom review`).

1. **Pure Core, Kernel-Path Protection & 100% Legacy Backward Compatibility**:
   - Introduce two new strictly pure Common Lisp core packages (`:use #:cl` only, zero filesystem/network/process I/O, zero `cl:eval`/`cl:load`/`cl:compile`, zero consumer code evaluated as policy):
     - `#:axiom.architecture` (`#:axarch`) in `src/architecture.lisp`
     - `#:axiom.faults` (`#:axfault`) in `src/faults.lisp`
   - Register both modules in `src/packages.lisp`, `build.lisp`, `test/test-helper.lisp`, `scripts/axiom-dsl-emit`, `scripts/check-ledger-helper.lisp`, `test/spec-0004-github-test.lisp`, and `axexec:+kernel-paths+` (`src/execute.lisp`), and export shared pure helpers from `src/system.lisp` (`#:axiom.system`).
   - Legacy Spec `0001`–`0020` contracts that omit `:architecture` and `:fault-injection` MUST preserve 100% identical `canonical-contract-basis`, `contract/digest`, `decision/id`, JSON/EDN/Markdown outputs, and existing test suites—including `test/test_system_architecture.py`, `test/test_system_completeness.py`, `test/test_project_dsl.py`, `test/test_lisp_dsl.py`, `test/test_define_completeness.py`, and pinned `examples/history-checks/{review,refined-review}.json` digests.

2. **First-Class Declarative C4 Architecture (`src/architecture.lisp`, `src/harness.lisp`)**:
   - Support an optional top-level `:architecture` key on v2 meta-harnesses (`+allowed-harness-top-keys+`).
   - Pin `:architecture` into `canonical-contract-basis` (`src/harness.lisp`), `axdsl:contract-digest` (`src/dsl.lisp`), and `evaluate-harness` output ONLY when `:architecture` is present on the harness—so legacy harnesses preserve identical digests while modifying component ownership, inputs, or code pointers on an architecture-declared harness invalidates prior approvals and changes `contract/digest`.
   - Enforce a strict closed schema for `:architecture`:
     - Top-level `:architecture`: required `(:system :container :components)`, optional `(:model)`.
     - `:system`: required `(:name :purpose)` (non-blank strings: `:name <= 256`, `:purpose <= 512`).
     - `:container`: required `(:name :technology :purpose)` (non-blank strings: `:name <= 256`, `:technology <= 256`, `:purpose <= 512`).
     - `:components`: `ax-vec` of `1..64` component maps with unique valid `:id` (`axv:id-val-p`, `1..128`, `:reason :duplicate-component-id`) and unique non-blank `:name` (`<= 256`, `:reason :duplicate-component-name`); required `(:id :name :purpose :caller :relationship :inputs)`, optional `(:obligations :code)`:
       - `:inputs`: `ax-vec` of `1..4096` unique non-blank strings (`:reason :empty-component-inputs` if empty; `:reason :duplicate-component-input` if duplicated within one component; `:reason :ambiguous-component-owner` if owned by two components).
       - `:obligations` (optional): `ax-vec` of `0..256` unique valid obligation IDs, each referencing an existing obligation ID in harness `:obligations` (`:reason :unknown-component-obligation` if absent; `:reason :duplicate-component-obligation` if duplicated).
       - `:code` (optional): closed map with required `(:file :symbol)` and optional `(:lines)`:
         - `:file`: safe relative path (`axv:path-p`, length `<= 512`; rejects leading `/`, trailing `/`, `//`, `.` or `..` segments, `\`, `:`, NUL, and control chars; `:reason :invalid-code-path`).
         - `:symbol`: non-blank ASCII printable identifier (`[A-Za-z0-9_.:/?!*+-]`, `1..256` chars, no whitespace/control/HTML chars; `:reason :invalid-code-symbol`).
         - `:lines` (when present): non-blank string strictly matching `"L<n>"` or `"L<start>-L<end>"` with positive decimal integers (`[1-9][0-9]*` fitting in int64) and `start <= end` (`:reason :invalid-code-lines`).
   - **Total, unambiguous input routing against `:finite-system`:**
     - If `:model` is declared on `:architecture`, it MUST match an existing `:finite-system` obligation ID (`:reason :unknown-architecture-model`).
     - If `:model` is omitted and the harness contains `> 1` `:finite-system` obligations, fail closed (`:invalid`, `:reason :ambiguous-architecture-model`).
     - If `:model` is resolved (either explicitly or as the unique `:finite-system` obligation):
       - Every `:inputs` item in `:components` MUST exist in the target system's `:inputs` (`:invalid`, `:reason :unknown-component-input`).
       - No input may be owned by two components (`:invalid`, `:reason :ambiguous-component-owner`).
       - Every input in the target system's `:inputs` MUST have an owner (`:invalid`, `:reason :missing-component-owner`, `:missing-inputs` in declaration order).

3. **Pure Shortest Witnessed Disagreement & Routing Projection (`axarch:project-failure-review`)**:
   - Consumes validated `(harness decision)` purely in memory (zero filesystem reads, never mutates or recomputes `:verdict` or `:decision/id`, always sets `:advisory true`).
   - Produces the full C4 component/operation ownership index (`:components`, `:operations`, `:obligations`, `:fault-campaigns`) computed over the **full declared contract** (including unexecuted transitions, requirements, and fault scenarios) so reviewers can inspect both healthy and failed runs.
   - For EVERY failed (`:violated`) obligation across `:finite-system`, `:history-suite`, `:finite-refinement`, `:fault-injection`, `:relation-table`, `:formal-proof`, and trace/evidence obligations, emits a canonical failure-review record containing:
     - `:obligation-id`, `:obligation-kind`, `:evidence-class`, `:bounded?`, `:reason`, `:expected`, `:actual`
     - `:shortest-replay`: ordered vector of concrete step maps `[before input expected-reply expected-next actual-reply actual-next mismatch? ...]` (including ordered `:expected-effects`/`:actual-effects` when `:effects` is declared, `:concrete-before`/`:concrete-after` for `:finite-refinement`, and `:injected?`/`:fault-kind`/`:mode`/`:variant` for `:fault-injection`):
       - For `:finite-system` `transition-mismatch`: compute the **shortest deterministic BFS path** from `:initial` to the failing state over the declared model (in declared `:inputs` order), then append the failing transition with exact expected vs actual outcomes; if the failing state is unreachable from `:initial`, mark `:unreachable-from-initial? true` and emit the 1-step direct disagreement at `(state, input)`.
       - For `:finite-system` `requirement-violated` / `initial-mismatch`, `:history-suite`, `:finite-refinement`, and `:fault-injection`: extract the exact shortest failing prefix with expected vs actual replies/states/effects (and `:fault-context` for `:fault-injection`).
       - For `:relation-table` and `:formal-proof`: surface concrete counterexample rule/witness row or failed declaration ID/model assignment.
     - `:failing-input`, resolved responsible C4 `:component` (`:id`, `:name`, `:caller`, `:relationship`, `:code`), `:declared-rules` for that input, `:affected-requirements`, and `:related-obligations`.

4. **First-Class Declarative Failure Injection (`src/faults.lisp`, `src/harness.lisp`)**:
   - Add `:fault-injection` to `+valid-obligation-kinds+` and `lang-spec` (`:obligation/evidence-class :bounded-observation`, `:obligation/bounded? true`).
   - Closed obligation schema (`fault-injection-obligation-shape!`): required `("id" "kind" "model" "campaign" "observation-kind")`.
   - Include `"fault-injection"` in `referenced-finite-system-ids` (automatically forcing the referenced `:finite-system` obligation to `:binding :bound` per Spec 0018, with `:reason :legacy-binding-forbidden` when `:binding :legacy` is supplied), in receipt observation-kind uniqueness checks, and in closed `receipt-event-shape!` / `receipt-payload-shape!` enforcement.
   - Closed campaign schema (`fault-campaign-shape!`): required `("scenarios")`, optional `("require-component-coverage?" "required-fault-kinds")`:
     - Closed 8-kind `:fault-kind` enum: `:wrong-reply`, `:state-corruption`, `:effect-leak`, `:effect-omission`, `:stale-state`, `:crash-recovery`, `:partition`, `:invariant-breach`.
     - Closed scenario schema (`fault-scenario-shape!`): required `("id" "fault-kind" "mode" "inputs" "inject-at")`, optional `("component" "expect-fault" "expect-recovery" "description")`.
     - Strict bounds: `1..256` scenarios (unique valid `:id`, `axv:id-val-p`, `1..128`), `1..32` steps per scenario, `<= 4096` total campaign steps (baseline + injected), `1 <= inject-at <= len(inputs)`.
     - Two closed `:mode` values:
       1. `:detect-fault` (negative control): MUST provide `:expect-fault` and MUST NOT provide `:expect-recovery`; `:expect-fault` is `[reply next-state]` (4-tuple system) or `[reply next-state [effects...]]` (5-tuple `:effects` system), validated in declared vocabularies AND statically verified to **differ** from the healthy declared transition at `inject-at` (else `:invalid`, `:reason :noop-fault-scenario`).
       2. `:tolerate-fault` (resilience / safe-degradation & recovery): MUST provide `:expect-recovery` and MUST NOT provide `:expect-fault`; `:expect-recovery` is a vector of exact length `len(inputs) - inject-at + 1` of domain-validated outcomes covering steps `inject-at .. len(inputs)`.
     - Component & fault-kind coverage checks:
       - If `:component` is given on a scenario AND `:architecture` is present on the harness: `:component` MUST exist in `:architecture` AND MUST own `(nth inputs (1- inject-at))` (else `:invalid`, `:reason :fault-component-mismatch`).
       - If `:require-component-coverage? true` (requires `:architecture` on harness, else `:invalid`, `:reason :missing-architecture`): EVERY declared C4 component MUST be targeted by at least one fault scenario (`:invalid`, `:reason :uncovered-fault-component`, `:uncovered-components`).
       - If `:required-fault-kinds` is present (non-empty unique valid fault kinds): EVERY listed fault kind MUST appear in at least one scenario (`:invalid`, `:reason :missing-fault-kind`, `:missing-fault-kinds`).
   - **Deterministic digest-bound evaluation (`axfault:check-fault-injection`):**
     - Receipt wire format: `[contract-digest subject-digest runs]` with each run `[scenario-id variant steps]` (`variant` in `{"baseline", "injected"}`), accepting uniform 4- or 5-tuple steps prior to staleness checks so stale receipts from pre-`:effects` contracts yield `:defer :stale-contract` rather than exit `4`; rejecting duplicate `(scenario-id, variant)`, unknown variants, unexpected scenarios, or mismatched step lengths/inputs fail-closed (`:invalid`).
     - Baseline runs MUST match the healthy declared model at every step `1..N` (else `:deny :baseline-mismatch`).
     - Injected runs MUST match the healthy declared model on steps `1 .. inject-at - 1` (else `:deny :wrong-fault-symptom`):
       - `:detect-fault`: step `inject-at` matching healthy -> `:deny :fault-survived`; differing from both healthy and `:expect-fault` -> `:deny :wrong-fault-symptom`; after matching `:expect-fault` (advancing `state` to `expect-fault`'s `next-state`), every trailing step `k = inject-at + 1 .. N` MUST match the declared healthy transition `table[(state, inputs[k-1])]` from that post-fault `state` (any mismatch -> `:deny :wrong-fault-symptom` at step `k` with `expected` from `table`). Requires a healthy baseline too (else status `:no-baseline`, `:defer`).
       - `:tolerate-fault`: every step `inject-at .. N` MUST match `:expect-recovery` (else `:deny :recovery-failed` with exact failing step, expected vs actual outcome, and shortest failing prefix). Requires a healthy baseline too (else status `:no-baseline`, `:defer`).
     - Precedence: concrete violation (`:deny`, shortest failing step wins ties in scenario declaration order, baseline before injected) > stale/missing (`:defer`) > all baselines + injected runs verified (`:allow :fault-campaign-verified`), reporting `:observed`, `:expected`, `:detected`, `:expected-detect`, `:tolerated`, `:expected-tolerate`, `:scenarios`, `:missing`, and `:counterexample`.

5. **Native Common Lisp DSL, CLI Visual Commands, Offline HTML & Enhanced Markdown (`src/dsl.lisp`, `src/review.lisp`, `src/cli.lisp`)**:
   - Export pure CL authoring verbs from `#:axiom.dsl` / `#:axiom.dsl.user`: `defcomponent`, `defarchitecture`, `deffault-scenario`, `deffault-campaign`, `fault-injection-gate`, and `visual-fault-gate`, enforcing closed options, strict sequence coercion (`%coerce-strict-seq->ax-vec`), and fail-closed boolean validation (rejecting CL `nil`/`+ax-nil+` where booleans are required).
   - Add pure self-contained offline HTML visual reviewer (`axreview:visual-review-html`, `axreview:diagnostic-html`) with strict CSP, `<`/`>`/`&`/`U+2028`/`U+2029` JSON escaping inside `<script type="application/json">`, zero `.innerHTML` / `outerHTML` / `insertAdjacentHTML` / `document.write` / `eval` / external network URLs, explicit advisory banner, interactive C4 component graph highlighting failing components, step-by-step shortest witnessed disagreement player, expected vs actual diff panel, fault-injection step badge, and responsible component + code pointer locator.
   - Enhance `axreview:harness-markdown` and add `axreview:review-markdown`: render C4 architecture ownership table & Mermaid flowchart highlighting failing components, shortest witnessed failure replay sequenceDiagram & step table (with `inject-at` badge), responsible component & code pointer, and `:fault-injection` summary table under `## Bounded observations`—all escaped via `system-text` / `diagram-label`.
   - Expose via CLI (`src/cli.lisp`):
     - `axiom evaluate --format html` (returns gate exit codes `0` allow / `2` deny / `3` defer / `4` invalid / `5` operational with self-contained HTML output on v2 harnesses).
     - `axiom review --input PATH [--blob name=path ...] [--z3 PATH] [--require-z3-version VER] [--timeout-ms MS] [--max-steps N] [--format edn|json|markdown|html]` (read-only visual review projection rejecting `.lisp`/`.lsp`/`.cl` via `reject-lisp-source!`, exiting `0` on any valid v2 harness with exact verdict & `decision/id` preserved, `4` on invalid input / v1 scenario / `.lisp`, `5` on operational error).
