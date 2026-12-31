# 0020 — Define Completeness

**Proposed.** Roadmap Order 3 from PR #62 (*"Define completeness"*) and [`docs/roadmap.md`](../../docs/roadmap.md). This spec extends Axiom's deterministic finite-system contracts, SMT formal proof declarations, evaluation reports, Markdown review renderer, and native Common Lisp project DSL (`axiom.dsl`) so system owners can explicitly declare allowed inputs, states, effects, rejections, invariants (with proofs, assumptions, and non-vacuous premise witnesses), required and forbidden scenarios, and explicit exclusions—while flagging missing rejection rules and contradictory requirements fail-closed and separating bounded observations from formal proofs and exhaustive finite model checks.

1. **Pure Core & 100% Legacy Backward Compatibility**:
   - Keep all core packages (`axiom.system`, `axiom.smt`, `axiom.harness`, `axiom.dsl`, `axiom.review`) strictly pure Common Lisp (`:use #:cl` only, zero filesystem/network/process I/O, zero `cl:eval`/`cl:load`/`cl:compile`, zero consumer code evaluated as policy), and protect `src/smt.lisp` and `src/relation.lisp` in `axexec:+kernel-paths+`.
   - Legacy Spec `0012`–`0019` contracts that omit the new optional completeness fields (`:rejections`, `:effects`, `:invariants`, `:exclusions`, `:strict?` on `:finite-system`; `:assumptions`, `:premise-witness?` on SMT declarations; `:exclusions` on v2 meta-harnesses) MUST preserve 100% identical canonical digests (`contract/digest`, `system-digest`, `declaration-digest`, `suite-digest`), legacy schemas, and existing test behavior—including:
     - `test/test_system_completeness.py:test_final_state_and_forbidden_word`
     - `test/spec-0012-smt-test.lisp:75` (`extract-model?` remains `false` on `:premise` unless `:premise-witness? true`)
     - `test/test_project_dsl.py:143` (Markdown count of `**One possible case**` on `:witness` declarations)
     - `test/test_system_architecture.py:53` (legacy `:finite-system` `obligation/report` keys unchanged)
     - `test/test_lisp_dsl.py` and pinned `examples/history-checks/{review,refined-review}.json` contract digests.

2. **Total Deterministic Rules, Declared Rejections & Declared Effects (`src/system.lisp`)**:
   - Extend `system-shape!` with optional keys `"rejections"`, `"effects"`, `"invariants"`, `"exclusions"`, and `"strict?"`.
   - **Completeness mode** activates when any of `:rejections`, `:effects`, `:invariants`, `:exclusions`, or `:strict? true` is present on a `:finite-system` specification.
   - **Contradictory `:strict? false` rejection:** Passing `:strict? false` alongside any completeness field (`:rejections`, `:effects`, `:invariants`, `:exclusions`) MUST fail closed (`:invalid`, `:reason :contradictory-strict-flag`).
   - **Exactly one rule per declared `(state, input)`:**
     - Duplicate `(state, input)` transitions MUST fail closed with `:invalid` (`:reason :duplicate-transition-rule`, `:state`, `:input`).
     - Missing `(state, input)` pairs MUST fail closed with `:invalid` (`:reason :incomplete-rules`, `:expected`, `:declared`, and deterministic `:missing-rules` vector of `[state input]` pairs in `(states x inputs)` declaration order).
   - **Declared `:rejections` and missing rejection rules:**
     - Whenever completeness mode is active (`completeness-mode-p`), `:rejections` MUST be declared; omitting `:rejections` in completeness mode (whether triggered by `:strict? true`, `:effects`, `:invariants`, or `:exclusions`) MUST fail closed (`:invalid`, `:reason :missing-rejection-rules`).
     - `:rejections` must be a vector of unique non-blank strings that are a subset of `:outputs`.
     - An empty `:rejections` vector (`[]`) requires at least one entry in system `:exclusions` with `:category :no-rejections`; otherwise validation MUST fail closed (`:invalid`, `:reason :missing-rejection-rules`).
     - A non-empty `:rejections` vector MUST NOT be combined with a `:category :no-rejections` system exclusion (`:invalid`, `:reason :contradictory-no-rejections-exclusion`), and requires every declared rejection output to appear in at least one transition rule in `:transitions` (else `:invalid`, `:reason :missing-rejection-rules`, `:uncovered-rejections`).
   - **Declared `:effects`:**
     - `:effects` must be a vector of `0..4096` unique non-blank strings.
     - When `:effects` is absent, 4-tuple transitions `[state input output next-state]` are required on both contract and candidate (legacy parity).
     - When `:effects` is present, 5-tuple transitions `[state input output next-state [effect ...]]` are required on both contract and candidate receipts, where `[effect ...]` is an **ordered vector of unique declared effects** (causal order is significant, so `["wal" "reply"] != ["reply" "wal"]` yields `:deny :transition-mismatch`; wrong arity fails with `:reason :invalid-transition-arity`, undeclared effect with `:reason :unknown-effect`, duplicate effect in a row with `:reason :duplicate-effect`).
     - `bound-model-receipt!` MUST accept both 4- and 5-tuple wire formats before staleness checks so a stale receipt from a pre-`:effects` contract still reports `:defer :stale-contract` rather than crashing as malformed; after freshness passes, exact arity (4 vs 5) and effect-domain membership are enforced against the current system.
     - `src/histories.lisp` and `src/refinement.lisp` MUST remain compatible with 5-tuple system transitions by comparing visible `[output next-state]` outcomes via `outcome` (including `"control-survived"` checks in `run-discrepancy`).

3. **Contradictory Requirement Detection (`src/system.lisp`)**:
   - In completeness mode, `validate-system!` MUST statically reject contradictory requirements fail-closed:
     - **Requirement-vs-requirement conflicts** (`:invalid`, `:reason :contradictory-requirements`):
       1. Two `:possible` requirements sharing an input prefix that require different outputs at the same step (`:conflict-kind :conflicting-possible-outputs`).
       2. Two `:possible` requirements with identical input sequences and different declared `:end` states (`:conflict-kind :conflicting-possible-ends`).
       3. A `:possible` requirement `P` and a `:forbidden` requirement `F` where `F` matches a prefix of `P` with no `:end`, or `P` and `F` have identical traces and compatible `:end` (`F` has no `:end`, or `P` and `F` declare the same `:end`) (`:conflict-kind :possible-forbidden-conflict`).
     - **Model-vs-requirement conflicts** (`:invalid`, `:reason :contradictory-requirement`):
       1. Any `:possible` requirement that does not simulate to `:allow` on the declared model from `:initial` (`:conflict-kind :possible-contradicts-model`).
       2. Any `:forbidden` requirement that matches (does not simulate to `:allow`) on the declared model from `:initial` (`:conflict-kind :forbidden-permitted-by-model`).

4. **Finite-System Invariants with Exhaustive Proofs, Assumptions & Premise Witnesses (`src/system.lisp`)**:
   - Support up to `128` declared `:invariants` on `:finite-system`, each with unique non-blank `:id`, `:when` predicate, `:assert` predicate, and optional `:assumptions` (`<= 32` non-blank strings of `<= 512` chars each).
   - Provide a closed, strictly typed, pure transition-row predicate grammar (depth `<= 32`, nodes `<= 256`, zero host eval) supporting boolean connectives (`true`, `false`, `:is-rejection?`, `:and`, `:or`, `:not`, `:implies`), domain-sorted equality (`:=`, `:not=` over `:state`/`:next`, `:input`, `:output`, `:effect-count`, `:is-rejection?` and typed domain-validated literals, rejecting cross-domain field comparisons and unanchored literal-to-literal string comparisons), and domain predicates (`:is-rejection`, `:has-effect`, `:no-effects`, `:in`), failing closed on undeclared `:rejections`/`:effects`, unknown domain literals, sort mismatches, or unknown operators.
   - `validate-system!` MUST exhaustively check all `|states| * |inputs|` declared rows in declaration order:
     - Zero rows matching `:when` -> fail closed (`:invalid`, `:reason :vacuous-invariant-premise`).
     - Any row matching `:when` and violating `:assert` -> fail closed (`:invalid`, `:reason :invariant-contradicts-model`, concrete `:counterexample` row).
     - Otherwise emit a structured proof record containing `:id`, `:status :proved`, `:proof-scope :all-declared-transitions`, `:checked-transitions`, `:total-transitions`, `:matched-transitions`, `:assumptions`, `:when`, `:assert`, and `:premise-witness` (first matching declared row).
   - `axsys:check` MUST also verify each invariant over observed candidate rows and attach `:candidate-status` (`:proved` only when complete, fresh, zero violations, and `cand-matched > 0`; `:violated` with `:candidate-counterexample` if any observed row violates `:assert`; `:vacuous` if complete, fresh, zero violations, and `cand-matched == 0`; `:unproved` if stale/missing/incomplete) to each proof record in completeness-mode reports, while omitting all new keys from legacy reports.

5. **Explicit Exclusions (`src/system.lisp`, `src/harness.lisp`, `src/dsl.lisp`)**:
   - Support explicit `:exclusions` vectors on both `:finite-system` models and top-level v2 meta-harnesses using a closed category vocabulary (`#{:no-rejections :concurrency :timing :hardware :environment :unmodeled-input :bounded-depth :trust-boundary :other}`), unique non-blank `:id`, non-blank `:reason` (`<= 512` chars), and optional non-blank `:scope` (`<= 256` chars).
   - Pin harness-level `:exclusions` into `canonical-contract-basis` and `axdsl:contract-digest` ONLY when `:exclusions` is present on the harness, so legacy harnesses preserve identical digests while exclusion edits on completeness harnesses invalidate prior approvals and change `contract/digest`.

6. **SMT Formal Proofs: Assumptions & Premise Witnesses (`src/smt.lisp`)**:
   - Support optional `:assumptions` (`<= 64` non-blank strings `<= 512` chars) and optional `:premise-witness?` (boolean; permitted on `:proof` and `:mutant` only, rejected on `:witness`) on SMT declarations.
   - Pin `:assumptions` (when present) and `:premise-witness?` (when `true`) in normalized declarations and `declaration-digest`, omitting them when absent/false for 100% Spec 0012 digest and query parity.
   - When `:premise-witness? true`, phase `"premise"` sets `extract-model? = true`, `evaluate-suite` records `"premise-witness"` on the declaration report (and on the `"premise"` phase entry, with `nil` in the unpinned S7 admission branch) and fails closed (`:operational`, `:reason :malformed-model`) if `"premise"` returns `sat` without a valid model map, and offline `verify-proof-evidence` requires a valid `"premise-witness"` map when `:premise-witness? true` and `:verdict :allow` and preserves it in the verified output.

7. **Separate Labeling of Bounded Observations (`src/harness.lisp`, `src/review.lisp`)**:
   - Every evaluated obligation in `evaluate-harness` MUST carry structured provenance metadata `:obligation/evidence-class` (`:formal-proof`, `:exhaustive-finite-model`, `:finite-refinement`, `:governance-attestation`, or `:bounded-observation`) and `:obligation/bounded?` (`false` for `:formal-proof`, `:finite-system`, `:finite-refinement`, `:contract-review`; `true` for `:relation-table`, `:history-suite`, `:test-suite`, `:simulation`, `:property`, `:fault-matrix`, `:model-check`, `:trace-invariant`, `:horn-goal`).
   - `axiom.review:harness-markdown` MUST render obligations under distinct top-level sections separating `## Formal proofs and exhaustive model checks` from `## Bounded observations` (with an explicit scope banner and per-obligation evidence-class badge, plus a scope note under `## Trace invariants`), render `:assumptions` and `- **Premise witness**` on `:formal-proof` declarations for both live and verified offline proof evidence (strictly distinct from `:witness`'s `- **One possible case**`, formatting empty zero-variable witness `{}` as `` `(no variables)` ``), respect `"assumptions"` in `show-declarations`'s `together` grouping, and render `:rejections`, `:effects` column, `### Model invariants` (proof, assumptions, premise witness), and `### Exclusions` (system and harness) with full literal escaping (`<`, `>`, `&`, `\`, bidi/control chars).

8. **Native Common Lisp Completeness DSL (`src/dsl.lisp`)**:
   - Export pure completeness authoring verbs in `AXIOM.DSL` / `AXIOM.DSL.USER`: `defcompleteness`, `performs`, `defsystem-invariant`, `rejections-preserve-state`, `rejections-have-no-effects`, `defexclusion`, and `defproof-law`, failing closed on `nil`/`+ax-nil+`/`+ax-false+`/non-boolean overrides of `:strict?` or `:premise-witness?` and using strict sequence coercion (rejecting maps, sets, scalars, and `nil` on `:exclusions`/`:assumptions`/explicit `performs` effects), plus `:exclusions` preservation and hardened Markdown escaping in `defharness`, `contract-digest`, and `inspect-markdown`.
