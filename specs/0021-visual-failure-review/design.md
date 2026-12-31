# 0021 — Design

## 1. Architecture, Module Boundaries & Backward Compatibility

Spec 0021 promotes C4 component ownership and declarative failure injection into Axiom's pure Common Lisp core and connects every failed obligation directly to an interactive offline visual failure reviewer (`--format html`, `--format markdown`, and `axiom review`) with zero filesystem I/O inside core packages, zero dynamic host execution, and 100% backward compatibility for all Spec `0001`–`0020` contracts.

```text
  Owner Contract (.lisp -> scripts/axiom-dsl-emit -> canonical .edn)
    ├── :architecture (optional, pinned in contract/digest ONLY when present)
    │     ├── C4 :system / :container / :components (1..64, unique :id & :name)
    │     ├── Total unambiguous input routing against :finite-system (:model)
    │     └── Strict relative :code pointers ({:file :symbol :lines}) + :obligations refs
    ├── :finite-system (:binding :bound) + completeness invariants / requirements
    ├── :fault-injection (new bounded-observation obligation, forces :model to :bound)
    │     ├── Closed 8-kind :fault-kind enum, strict 256/32/4096 budgets
    │     ├── :detect-fault (non-noop :expect-fault at inject-at + healthy baseline)
    │     ├── :tolerate-fault (:expect-recovery for inject-at..N + healthy baseline)
    │     └── Optional :require-component-coverage? & :required-fault-kinds gates
    └── :history-suite / :finite-refinement / :relation-table / :formal-proof / ...
                                        │
                                        ▼
  Pure Offline Core (zero I/O, :use #:cl only)
    ├── src/architecture.lisp  (axiom.architecture / axarch)
    │     ├── validate-architecture!
    │     └── project-failure-review  (BFS shortest replay + C4 component/code routing)
    ├── src/faults.lisp        (axiom.faults / axfault)
    │     ├── validate-fault-campaign!
    │     └── check-fault-injection   (digest-bound baseline + injected evaluation)
    ├── src/harness.lisp       (conditional :architecture digest pin + :fault-injection dispatch)
    ├── src/review.lisp        (enhanced Markdown + pure self-contained offline HTML)
    └── src/dsl.lisp           (defcomponent, defarchitecture, deffault-scenario,
                                deffault-campaign, fault-injection-gate, visual-fault-gate)
                                        │
                                        ▼
  Explicit CLI Layer (src/cli.lisp)
    ├── axiom evaluate --format edn|json|markdown|html   (verdict exit codes 0/2/3/4/5)
    └── axiom review   --format edn|json|markdown|html   (read-only projection, exit 0/4/5)
```

### Pure Core Compile Order, Standalone Loaders & Kernel-Path Protection

Register `#:axiom.architecture` (`#:axarch`) and `#:axiom.faults` (`#:axfault`) in `src/packages.lisp` (`:use #:cl` only). Load both immediately after `src/refinement.lisp` and before `src/harness.lisp` in **all four** module loaders:
- `build.lisp` (`lines 57-58`)
- `test/test-helper.lisp` (`lines 23-24`)
- `scripts/axiom-dsl-emit` (`lines 56-57`)
- `scripts/check-ledger-helper.lisp` (`lines 22-23`)

```text
... -> src/system.lisp -> src/histories.lisp -> src/refinement.lisp
    -> src/architecture.lisp -> src/faults.lisp -> src/harness.lisp
    -> src/review.lisp -> src/dsl.lisp -> ...
```

Also:
- Add `"src/architecture.lisp"` and `"src/faults.lisp"` to `axexec:+kernel-paths+` in `src/execute.lisp`.
- Add `"architecture.lisp"` and `"faults.lisp"` to `core-mod` and `strict-mod`, and add `"AXIOM.ARCHITECTURE"` and `"AXIOM.FAULTS"` (`"axiom.architecture"`, `"axiom.faults"`) to the `:use #:cl` package assertions in `test/spec-0004-github-test.lisp` (`lines 245-292`).
- Export shared pure helper functions (`#:label!`, `#:single-receipt!`, `#:pair-key`, `#:in-domain!`, `#:transition-outcome`, `#:outcome`, `#:tuple!`, `#:item`) from `#:axiom.system` (`src/system.lisp:5-16`) so `src/architecture.lisp` and `src/faults.lisp` call them cleanly without package-internal `::` access.

### Backward-Compatibility Matrix (Preserved Contracts & Tests)

| Existing contract / test | Why it stays 100% compatible |
| --- | --- |
| `examples/history-checks/{review,refined-review}.json` & `test/test_lisp_dsl.py` | `canonical-contract-basis` (`src/harness.lisp:70-77`) and `axdsl:contract-digest` (`src/dsl.lisp:1200-1212`) append `"architecture"` ONLY when `(axv:ax-map-contains-kw? harness "architecture")` is true. Harnesses without `:architecture` yield byte-for-byte identical digests. |
| `test/test_system_architecture.py` | Legacy `examples/system-completeness/service.axl` omits `:architecture` and `:fault-injection`; its `obligation/report`, JSON, and standalone Python example remain untouched. |
| `test/test_project_dsl.py`, `test/test_system_completeness.py`, `test/test_define_completeness.py` | Existing `harness-markdown` sections and formatting are unchanged when `:architecture` and `:fault-injection` are absent; `--format html` and `axiom review` are additive. |
| `src/harness.lisp:classify-obligation-evidence` | All 13 existing obligation kinds retain their exact `:obligation/evidence-class` and `:obligation/bounded?`; only the 14th kind `:fault-injection` is added as `:bounded-observation` / `true`. |

---

## 2. Pillar 1 — Declarative C4 Architecture & Visual Failure Projection (`src/architecture.lisp`)

### 2.1 Constants & Closed Schemas

Exported from `#:axiom.architecture` (`#:axarch`):
- `+max-components+ = 64`
- `+max-arch-label-length+ = 256`
- `+max-arch-text-length+ = 512`
- `+max-code-path-length+ = 512`
- `+max-component-obligations+ = 256`

Closed schemas registered via `axv:defschema` (automatically surfaced in `lang-spec` `:schemas`):
```lisp
(axv:defschema architecture-shape! "architecture"
    ("system" "container" "components") ("model"))
(axv:defschema arch-system-shape! "architecture system"
    ("name" "purpose"))
(axv:defschema arch-container-shape! "architecture container"
    ("name" "technology" "purpose"))
(axv:defschema arch-component-shape! "architecture component"
    ("id" "name" "purpose" "caller" "relationship" "inputs") ("obligations" "code"))
(axv:defschema arch-code-shape! "architecture code pointer"
    ("file" "symbol") ("lines"))
```

### 2.2 Strict Validation (`axarch:validate-architecture!`)

Signature: `(validate-architecture! architecture harness)` -> returns `(values architecture arch-index)`.

1. **Structural checks:** `axv:check-strict-data!`, `architecture-shape!`, `arch-system-shape!`, `arch-container-shape!`.
   - `:system` `:name` (non-blank `<= 256`), `:purpose` (non-blank `<= 512`).
   - `:container` `:name` (`<= 256`), `:technology` (`<= 256`), `:purpose` (`<= 512`).
2. **Code pointer validation (`validate-code-pointer!`):**
   - `arch-code-shape!` on `:code` when present (rejects `nil`/non-map fail-closed).
   - `:file`: must be `ax-str` with `(<= (length s) +max-code-path-length+)` AND `(axv:path-p s)` (which rejects blank strings, leading/trailing `/`, empty `//` segments, `.` and `..` segments, `\`, `:`, NUL, and control chars `<= #x1F` / `#x7F..#x9F`). On failure: `axv:invalid!` with `:reason :invalid-code-path`.
   - `:symbol`: must be `ax-str`, `1 <= len <= 256`, every char ASCII printable identifier char in `[A-Za-z0-9_.:/?!*+-]` (no whitespace, no `<>&\"'\``, no control/bidi chars). On failure: `axv:invalid!` with `:reason :invalid-code-symbol`.
   - `:lines` (optional; when key present, MUST be `ax-str`, never `nil`):
     - Must strictly match `L<start>` or `L<start>-L<end>` where `<start>` and `<end>` are positive decimal integers matching `[1-9][0-9]*` (no leading zeros, no sign, no spaces), fitting in signed 64-bit integer range (`axv:int64-p`), and when `<end>` is present, `start <= end`.
     - On failure: `axv:invalid!` with `:reason :invalid-code-lines`.
3. **Component validation:**
   - `:components` must be `ax-vec` with `1 <= count <= 64` (else `:invalid`, `:reason :invalid-components`).
   - Build lookup maps `by-id`, `by-name`, `owner-by-input`, `components-by-ob`, and collect all declared obligation IDs from `harness`:
     - `:id`: `axv:id-val-p` (`1..128` chars matching `[A-Za-z0-9][A-Za-z0-9._/-]*` per `src/value.lisp:670-680`), unique across `:components` (`:reason :duplicate-component-id`).
     - `:name`: non-blank `<= 256`, unique across `:components` (`:reason :duplicate-component-name`).
     - `:purpose` (`<= 512`), `:caller` (`<= 256`), `:relationship` (`<= 256`): non-blank `ax-str`.
     - `:inputs`: `ax-vec` of `1..axsys:+max-pairs+` strings:
       - Empty vector -> `:invalid`, `:reason :empty-component-inputs`.
       - Duplicate within same component -> `:invalid`, `:reason :duplicate-component-input`.
       - Owned by another component -> `:invalid`, `:reason :ambiguous-component-owner`, `:input`, `:components [prev-id cur-id]`.
     - Optional `:obligations`: when key present, must be `ax-vec` of `0..256` unique valid obligation ID strings (`:reason :duplicate-component-obligation`), each present in harness `:obligations` (else `:invalid`, `:reason :unknown-component-obligation`, `:component`, `:obligation`).
4. **Target `:finite-system` resolution & total input routing:**
   - Collect all `:finite-system` obligations in `harness` (in declaration order).
   - If `:model` key is present on `:architecture`:
     - Must be `axv:id-val-p` matching a `:finite-system` obligation in `harness` (else `:invalid`, `:reason :unknown-architecture-model`, `:model`).
   - Else (`:model` omitted):
     - `0` `:finite-system` obligations -> `target-model = nil` (ownership uniqueness + code + obligation refs still enforced).
     - `1` `:finite-system` obligation -> `target-model =` that obligation.
     - `> 1` `:finite-system` obligations -> fail closed `:invalid`, `:reason :ambiguous-architecture-model`, `:models <vec-of-ids>`.
   - When `target-model` is non-nil: validate `target-model` explicitly via `(axsys:validate-system! (axv:ax-map-get-kw target-model "system"))` (in addition to `validate-harness!`'s first-pass `:finite-system` validation in §3.4, guaranteeing exit `4` `:invalid` and never exit `5` even if `validate-architecture!` is called directly on a raw harness):
     - Every input in `owner-by-input` MUST belong to `system.inputs` (else `:invalid`, `:reason :unknown-component-input`, `:component`, `:input`).
     - Every input in `system.inputs` (checked in declaration order) MUST be present in `owner-by-input`; if any are missing, fail closed `:invalid`, `:reason :missing-component-owner`, `:missing-inputs <ax-vec>`.

### 2.3 Pure Shortest Witnessed Disagreement & Routing Projection (`axarch:project-failure-review`)

Signature: `(project-failure-review harness decision)` -> returns pure `ax-map`.

- **Invariant:** Validates `harness` and verifies `decision` matches `harness` (`project/id`, `contract/digest`, obligation count and declaration-order IDs — fails closed `:operational` on mismatch). Never modifies `:verdict` or `:decision/id`; always emits `:advisory true`.
- **Shortest BFS Reachability for `:finite-system` `transition-mismatch`:**
  - Given declared `system` (`initial`, `inputs`, `table`, `has-effects-p`) and failing `(fail-state, fail-input)` from `report.counterexample`:
  - Run deterministic BFS from `spec.initial` over declared `table` iterating `spec.inputs` in declaration order, storing `parent-edge[state] = row` (root `spec.initial` has `parent-edge = :root`).
  - If `fail-state` is reached:
    - Reconstruct prefix rows `p_1 .. p_k` (`k >= 0`, `k = 0` when `fail-state == spec.initial`).
    - For each prefix row `p_j` (`j = 1..k`), emit step map with `expected == actual` and `:mismatch? false`.
    - Append step `k+1` at `(fail-state, fail-input)` with `expected` from `table[(fail-state, fail-input)]` and `actual` from `counterexample.actual`, `:mismatch? true`.
    - Set `:unreachable-from-initial? false`.
  - If `fail-state` is NOT reached from `spec.initial`:
    - Set `:unreachable-from-initial? true`.
    - Emit 1-step direct replay `[{:step 1 :before fail-state :input fail-input :expected-reply ... :expected-next ... :actual-reply ... :actual-next ... :mismatch? true}]` (plus `:expected-effects`/`:actual-effects` if `has-effects-p`).
- **Shortest Replay Extraction Across All Obligation Kinds:**
  - **`:finite-system`**:
    - `initial-mismatch`: `:shortest-replay []`, `:expected`, `:actual`, `:failing-input nil`.
    - `transition-mismatch`: BFS path + failing step as above, `:failing-input fail-input`.
    - `requirement-violated`: in `src/system.lisp:928-936`, `requirement-violated` occurs only when `bad-start` and `mismatch` are both `nil` (every present candidate row agrees with `declared`), so comparing `counterexample.steps` against `declared` `table` would falsely show `expected == actual`. Instead, look up the failing `req` by `counterexample.id` in `system.requirements` and walk `counterexample.steps` (`k = 1..M`, where `M = len(steps)`):
      - For `k < M`: emit healthy step with `expected-reply = req.trace[k-1][1]`, `expected-next = row[3]`, `actual-reply = row[2]`, `actual-next = row[3]`, `:mismatch? false` (plus `:expected-effects`/`:actual-effects` if `has-effects-p`).
      - At final step `k = M`:
        - If `counterexample.reason == :output-mismatch`: `expected-reply = req.trace[M-1][1]`, `expected-next = row[3]`, `actual-reply = row[2]`, `actual-next = row[3]`, `:mismatch? true`, `:expected req.trace[M-1][1]`, `:actual row[2]`.
        - If `counterexample.reason == :end-mismatch`: `expected-reply = req.trace[M-1][1]`, `expected-next = req.end`, `actual-reply = row[2]`, `actual-next = counterexample.end`, `:mismatch? true`, `:expected req.end`, `:actual counterexample.end`.
        - If `counterexample.reason == :trace-matched` (forbidden trace occurred!): `expected-reply = req.trace[M-1][1]`, `expected-next = row[3]`, `actual-reply = row[2]`, `actual-next = row[3]`, `:forbidden-matched? true`, `:mismatch? true`, `:expected {:forbidden-requirement req.id}`, `:actual {:matched-steps M :end counterexample.end}`.
      - Set `:failing-input = (item (nth steps (1- M)) 1)` (when `M > 0`, else `nil`).
  - **`:history-suite`**:
    - Extract `counterexample` (`variant`, `step`, `reason`, `inputs`, `expected`, `actual`, `steps`). Walk `steps` against declared `table` (and control's `expect` on final step if `variant != "candidate"`), marking step `step` `:mismatch? true`; `:failing-input` = input of step `step`.
  - **`:finite-refinement`**:
    - Extract `counterexample` (`step`, `inputs`, `steps`, `expected`, `actual`). If `step == 0` (`concrete-start-mismatch`), `:shortest-replay []`. Else walk concrete steps projecting `concrete-before` / `concrete-after` via `concrete.projection`, pairing each with declared abstract `table` expected `[reply next]`, including `:concrete-before` / `:concrete-after`, marking step `step` `:mismatch? true`; `:failing-input` = input of step `step`.
  - **`:fault-injection`**:
    - Extract `counterexample` (`scenario-id`, `fault-kind`, `mode`, `variant`, `inject-at`, `step`, `reason`, `inputs`, `expected`, `actual`, `steps`). Walk `steps[0..step-1]` with exact expected outcome per step:
      - `variant == "baseline"`: healthy `table` transition at every step `1..step`.
      - `variant == "injected"`: healthy `table` for steps `1..inject-at-1`; for `:detect-fault`, `:expect-fault` at `inject-at` (advancing `state` to `expect-fault`'s `next-state`) and declared healthy `table[(state, inputs[k-1])]` for trailing steps `inject-at+1..step`; for `:tolerate-fault`, `:expect-recovery[k - inject-at]` for every step `k = inject-at..step`.
      - Tag step `inject-at` with `:injected? true`, `:fault-kind`, `:mode`, `:variant`, mark step `step` `:mismatch? true`, set `:failing-input` = input at step `step`, and attach `:fault-context`.
  - **`:relation-table`**:
    - Extract `counterexample` (`rule`, `witness`), `:shortest-replay []`, `:failed-rule`, `:witness`.
  - **`:formal-proof`**:
    - Extract `obligation/counterexamples` (`[{:declaration :reason :model} ...]`), `:shortest-replay []`, `:failed-declarations`.
  - **Other violated obligations** (`:trace-invariant`, `:horn-goal`, `:test-suite`, `:simulation`, `:property`, `:fault-matrix`, `:model-check`):
    - Surface `:counterexamples` / `:proof`, `:shortest-replay []`.
- **Component Ownership & Impact Resolution:**
  - For each failure record:
    1. Resolve responsible component: if `:failing-input` is non-nil and mapped in `owner-by-input`, select that component; else if `:fault-context :component` is set and mapped in `by-id`, select that component; else if any component lists `:obligation-id` in `:obligations`, select the first such component in declaration order; else `nil`.
    2. Populate `:declared-rules` (all declared transition rows from target `:finite-system` where `row[1] == failing-input`, or `[]`).
    3. Populate `:affected-requirements` (all declared requirement IDs in target `:finite-system` whose `:trace` mentions `:failing-input`, or `[]`).
    4. Populate `:related-obligations` (other obligation IDs referencing the same `:model`, owned by the same component, or targeting the same `:failing-input`).
- **Component Status Rollup:**
  - For each declared component in `:components`:
    - `:failed` if any `:violated` obligation routes to this component (via failing input or `:obligations`).
    - `:deferred` if no `:violated` obligation routes to it and at least one `:unknown`/`:operational` obligation routes to it (via `:obligations` or target `:model`).
    - `:healthy` otherwise.

---

## 3. Pillar 2 — First-Class Declarative Failure Injection (`src/faults.lisp`)

### 3.1 Constants, Enums & Closed Schemas

Exported from `#:axiom.faults` (`#:axfault`):
- `+max-fault-scenarios+ = 256`
- `+max-fault-steps-per-scenario+ = 32`
- `+max-fault-campaign-steps+ = 4096`
- `+fault-kinds+`:
  ```lisp
  '("wrong-reply" "state-corruption" "effect-leak" "effect-omission"
    "stale-state" "crash-recovery" "partition" "invariant-breach")
  ```
- `+fault-modes+`: `'("detect-fault" "tolerate-fault")`

Closed schemas (`axv:defschema`):
```lisp
(axv:defschema fault-campaign-shape! "fault-injection campaign"
    ("scenarios") ("require-component-coverage?" "required-fault-kinds"))
(axv:defschema fault-scenario-shape! "fault-injection scenario"
    ("id" "fault-kind" "mode" "inputs" "inject-at")
    ("component" "expect-fault" "expect-recovery" "description"))
```
And in `src/harness.lisp`:
```lisp
(axv:defschema fault-injection-obligation-shape! "fault-injection obligation"
    ("id" "kind" "model" "campaign" "observation-kind"))
```

### 3.2 Static Campaign Validation (`axfault:validate-fault-campaign!`)

Signature: `(validate-fault-campaign! system campaign &optional arch-index)` -> returns `(values spec states inputs outputs table effects scenarios)`.

1. Validate `system` via `(axsys:validate-system! system)` -> `(spec states inputs outputs table effects rejections inv-proofs)`. Let `has-effects-p = (not (null effects))`.
2. Validate `campaign` via `axv:check-strict-data!` and `fault-campaign-shape!`.
3. Validate `:scenarios` is `ax-vec` with `1 <= count <= 256` (else `:invalid`, `:reason :invalid-fault-scenarios`).
4. Validate optional `:require-component-coverage?` (when present, MUST be `ax-bool`, else `:invalid`, `:reason :invalid-component-coverage-flag`) and optional `:required-fault-kinds` (when present, MUST be non-empty `ax-vec` of unique unqualified keywords in `+fault-kinds+`, else `:invalid`, `:reason :invalid-fault-kind` / `:duplicate-required-fault-kind`).
5. Track `seen-ids`, `covered-components`, `covered-fault-kinds`, and `total-steps = 0`. For each scenario in declaration order:
   - `fault-scenario-shape!`.
   - `:id`: valid `axv:id-val-p` (`1..128` chars per `src/value.lisp:670-680`), unique across `:scenarios` (`:reason :duplicate-fault-scenario-id`).
   - `:fault-kind`: unqualified `ax-kw` in `+fault-kinds+` (else `:invalid`, `:reason :invalid-fault-kind`).
   - `:mode`: unqualified `ax-kw` in `+fault-modes+` (else `:invalid`, `:reason :invalid-fault-mode`).
   - `:inputs`: `ax-vec` with `1 <= N <= 32` (`:reason :invalid-fault-inputs`), every entry in `inputs` domain.
   - Charge `(* 2 N)` (baseline + injected) to `total-steps`; enforce `(<= total-steps +max-fault-campaign-steps+)` (else `:invalid`, `:reason :fault-step-budget-exceeded`).
   - `:inject-at`: `ax-int` with `1 <= inject-at <= N` (else `:invalid`, `:reason :invalid-inject-at`).
   - Optional `:description`: when present, non-blank `ax-str` `<= 512` chars.
   - Simulate healthy trajectory `healthy-rows[0..N-1]` from `spec.initial` over `table`.
   - **Outcome helper (`validate-outcome!`):**
     - If `(not has-effects-p)`: 2-tuple `[reply next-state]` (`reply in outputs`, `next-state in states`; wrong arity -> `:invalid-transition-arity`).
     - If `has-effects-p`: 3-tuple `[reply next-state [effects...]]` (`reply in outputs`, `next-state in states`, `[effects...]` `ax-vec` of unique declared `effects`; wrong arity -> `:invalid-transition-arity`, undeclared -> `:unknown-effect`, duplicate -> `:duplicate-effect`).
   - **Mode checks:**
     - `:detect-fault`:
       - MUST have `:expect-fault` and MUST NOT have `:expect-recovery` (else `:invalid`, `:reason :invalid-fault-mode-fields`).
       - Validate `:expect-fault` via `validate-outcome!`.
       - Compare `:expect-fault` against `(axsys:transition-outcome (nth healthy-rows (1- inject-at)) has-effects-p)`. If equal -> fail closed `:invalid`, `:reason :noop-fault-scenario`, `:scenario id`.
     - `:tolerate-fault`:
       - MUST have `:expect-recovery` and MUST NOT have `:expect-fault` (else `:invalid`, `:reason :invalid-fault-mode-fields`).
       - `:expect-recovery` must be `ax-vec` of exact length `(+ 1 (- N inject-at))` (else `:invalid`, `:reason :invalid-recovery-length`).
       - Validate every element via `validate-outcome!`. (Note: matching healthy at `inject-at` is permitted for `:tolerate-fault` because fault masking / safe idempotent retry legitimately preserves healthy replies/states.)
   - **Architecture / component ownership binding:**
     - Let `inject-input = (nth inputs (1- inject-at))`.
     - If `:component` is present on scenario: must be valid `axv:id-val-p` (`1..128` chars).
     - If `arch-index` is non-nil (i.e. harness declares `:architecture`):
       - Let `routed-owner-id` = component ID owning `inject-input` in `arch-index`.
       - If `:component` is present: it MUST exist in `arch-index` AND equal `routed-owner-id` (else `:invalid`, `:reason :fault-component-mismatch`, `:scenario`, `:component`, `:input`, `:expected-component`).
       - Mark `routed-owner-id` in `covered-components`.
   - Record `:fault-kind` in `covered-fault-kinds`.
6. **Campaign coverage gates:**
   - If `:require-component-coverage?` is `axv:+true+`:
     - Require `arch-index` non-nil (else `:invalid`, `:reason :missing-architecture`).
     - Collect declared component IDs (in `:architecture` declaration order) not in `covered-components`. If non-empty -> fail closed `:invalid`, `:reason :uncovered-fault-component`, `:uncovered-components <ax-vec>`.
   - If `:required-fault-kinds` is present:
     - Collect listed fault kinds (in declaration order) not in `covered-fault-kinds`. If non-empty -> fail closed `:invalid`, `:reason :missing-fault-kind`, `:missing-fault-kinds <ax-vec>`.

### 3.3 Deterministic Digest-Bound Evaluation (`axfault:check-fault-injection`)

Signature: `(check-fault-injection system campaign contract subject rows &optional arch-index)`.

1. Run `validate-fault-campaign!`, validate `contract` (`axsys:digest!`), and validate `subject` when non-nil (`axsys:digest!`).
2. **Pre-staleness wire validation (`fault-receipt!`):**
   - `axsys:single-receipt!` (`<= 1` receipt in `rows`).
   - When receipt present:
     - 3-tuple `[contract-digest subject-digest runs]`, `axsys:digest!` on indices `0` and `1`, `runs` is `ax-vec`.
     - Enforce uniform step row arity (`4` or `5`) across the receipt (matching Spec 0020 `bound-model-receipt!` discipline so stale 4-tuple receipts against a new 5-tuple `:effects` contract return `:defer :stale-contract` instead of exit `4`!).
     - Each run entry must be 3-tuple `[scenario-id variant steps]`:
       - `scenario-id`: `axsys:label!` (`1..256` non-blank text, preserving pre-staleness tolerance for old contract IDs).
       - `variant`: `"baseline"` or `"injected"` (else `:invalid`, `:reason :invalid-fault-variant`).
       - Duplicate `(scenario-id . variant)` -> `:invalid`, `:reason :duplicate-fault-run`.
       - `steps`: `ax-vec` with `1 <= len <= 32`; sum of step lengths across `runs` `<= 4096` (`:invalid`, `:reason :fault-step-budget-exceeded`).
       - Validate `axsys:label!` on `0..3` (and unique label vector on `4` if 5-tuple).
3. **Staleness checks (when any holds -> no fresh domain checks; all scenarios marked `:missing`, `:missing` contains all `2 * M` `[scenario-id "baseline"|"injected"]` pairs in scenario declaration order with `"baseline"` before `"injected"`, `:observed 0`, result `:defer`):**
   - `(null subject)` -> `:missing-subject`
   - `(null receipt)` -> `:missing-fault-runs`
   - `(not (axv:ax-equal (item receipt 0) contract))` -> `:stale-contract`
   - `(not (axv:ax-equal (item receipt 1) subject))` -> `:stale-subject`
4. **Fresh evaluation (when `(null stale)`):**
   - Verify every `(scenario-id . variant)` key in `runs` belongs to a declared scenario (else `:invalid`, `:reason :unexpected-fault-run`).
   - For each declared scenario (in declaration order):
     - Validate present `baseline` / `injected` runs against exact scenario length (`:fault-run-length-mismatch`), exact row arity (`5` if `has-effects-p` else `4`, `:invalid-transition-arity`), declared domains (`states`, `inputs`, `outputs`, `effects`), and exact input sequence at every step `1..N` (`:fault-run-input-mismatch`).
     - **Baseline verification:** walk `i = 1..N` from `spec.initial` against declared `table`. First mismatch -> failure `:baseline-mismatch` at step `i`, `:variant "baseline"`, `:expected healthy-row`, `:actual row_i`, `:steps (subseq baseline 0 i)`.
     - **Injected verification:** walk `i = 1..N` from `spec.initial`:
       - For `i < inject-at`: must match declared healthy transition `healthy-row = table[(state, inputs[i-1])]` from current `state`; mismatch -> `:wrong-fault-symptom` at step `i` with `:expected healthy-row`. Advance `state = healthy.next`.
       - At `i == inject-at`:
         - If `:detect-fault`:
           - Build `healthy-row` and `expected-fault-row` from `[state inputs[i-1] expect-fault...]`.
           - If `(axv:ax-equal actual-row healthy-row)` -> `:fault-survived` at step `i` (`:expected expected-fault-row`, `:actual actual-row`).
           - Else if `(not (axv:ax-equal actual-row expected-fault-row))` -> `:wrong-fault-symptom` at step `i` (`:expected expected-fault-row`, `:actual actual-row`).
           - Else (matched `:expect-fault`): advance `state = (item expected-fault-row 3)` (guaranteed in `states`) and for every trailing step `k = inject-at + 1 .. N`, compute `expected-post-row = (gethash (axsys:pair-key state inputs[k-1]) table)` (total because `table` is total over `states x inputs`). If `(not (axv:ax-equal row_k expected-post-row))` -> fail closed `:deny :wrong-fault-symptom` at step `k` with `:expected expected-post-row`, `:actual row_k`, `:steps (subseq injected 0 k)`! Otherwise advance `state = (item expected-post-row 3)`.
         - If `:tolerate-fault`:
           - For each `k = inject-at .. N`, look up `exp = (nth expect-recovery (- k inject-at))`, build `expected-rec-row` from `[state inputs[k-1] exp...]`. If `(not (axv:ax-equal actual-row expected-rec-row))` -> `:recovery-failed` at step `k` (`:expected expected-rec-row`, `:actual actual-row`, `:steps (subseq injected 0 k)`)! Advance `state = (item exp 1)`.
     - **Per-scenario status:**
       - `baseline-err` -> `:baseline-mismatch`
       - `injected-err` -> `(field injected-err "reason")` (`:fault-survived` | `:wrong-fault-symptom` | `:recovery-failed`)
       - `(null injected)` -> `:missing`
       - `(null baseline)` -> `:no-baseline` (applies to BOTH `:detect-fault` and `:tolerate-fault`!)
       - `:detect-fault` -> `:detected` (increment `detected`)
       - `:tolerate-fault` -> `:tolerated` (increment `tolerated`).
     - **Failure selection:** track `best-problem`; replace only when `err.step < best-problem.step` (strictly shorter step wins; ties broken in declaration order, baseline before injected).
5. **Report construction & exact sub-schemas:**
   - Verdict precedence: `best-problem` -> `:deny` (reason = `best-problem.reason`) > `(or stale missing)` -> `:defer` (reason = `stale` or `:missing-fault-runs`) > `:allow` (`:fault-campaign-verified`).
   - Top-level report map keys: `:mode :fault-injection`, `:result`, `:reason`, `:contract-digest`, `:subject-digest`, `:observed`, `:expected` (`2 * count(scenarios)`), `:detected`, `:expected-detect`, `:tolerated`, `:expected-tolerate`, `:scenarios`, `:missing`, and (when `best-problem` non-nil) `:counterexample`.
   - **`:missing` entry schema:** 2-element vector `[scenario-id variant]` where `variant` is `"baseline"` or `"injected"` (all `2 * M` pairs when `stale` is non-nil).
   - **`:scenarios` entry schema:** `{:id <str> :fault-kind <kw> :mode <kw> :inject-at <int> :status <kw>}` plus optional `:component <str>` (resolved from explicit `:component` or `arch-index` owner of `inputs[inject-at - 1]`).
   - **`:counterexample` schema (present iff `:result == :deny`):**
     `{:scenario-id <str> :fault-kind <kw> :mode <kw> :variant <"baseline"|"injected"> :inject-at <int> :step <int> :reason <kw> :inputs <vec> :expected <row> :actual <row> :steps <vec>}` plus optional `:component <str>`.

### 3.4 Harness Integration (`src/harness.lisp`)

- Add `"architecture"` to `+allowed-harness-top-keys+`, conditionally append `"architecture"` in `canonical-contract-basis` and `evaluate-harness` output ONLY when present.
- Update `finite-system-binding!` (`src/harness.lisp:268-270`) to include `"reason" (axv:kw "legacy-binding-forbidden")` alongside `"obligation" id` whenever a referenced `:finite-system` obligation explicitly sets `:binding :legacy`.
- **Two-pass `validate-harness!` ordering (zero `exit 5` risk):**
  1. Validate unique IDs (`spec-ids`, `task-ids`, `ob-ids`, `inv-ids`, rules, gates).
  2. **Pass 1 over `ob-list`:** validate every `:finite-system` obligation upfront (`canonical-source-p`, `finite-obligation-shape!`, `axsys:validate-system!`) so every `:finite-system` `:system` map is guaranteed valid before anything inspects it—even if `:fault-injection` appears before `:finite-system` in `:obligations`.
  3. **Validate optional `:architecture`** via `(axarch:validate-architecture! arch harness)` -> `arch-index` (now guaranteed to see already-validated `:finite-system` obligations and valid `ob-ids`).
  4. **Pass 2 over `ob-list`:** validate all remaining obligations (including `:fault-injection` via `fault-injection-obligation-shape!`, `referenced-system`, and `(axfault:validate-fault-campaign! system campaign arch-index)`), enforce receipt observation-kind uniqueness across `("finite-system" "contract-review" "history-suite" "finite-refinement" "fault-injection")`, and force referenced `:finite-system` obligations to `:binding :bound` via `referenced-finite-system-ids`.
- In `evaluate-system-obligation`: dispatch `"fault-injection"` to `axfault:check-fault-injection` (passing `arch-index` when `:architecture` is present and honoring `incomplete-obs`).
- `classify-obligation-evidence`: `"fault-injection"` -> `(values (axv:kw "bounded-observation") axv:+true+)`.
- Update `lang-spec-value`: add `"fault-injection"`, `"review"` CLI command, `"html"` on `"evaluate"`, Spec 0021 limits (`max-components`, `max-fault-scenarios`, `max-fault-steps-per-scenario`, `max-fault-campaign-steps`), and `"fault-kinds"`.

---

## 4. Pillar 3 — Common Lisp DSL, CLI, Markdown & Self-Contained Offline HTML

### 4.1 Pure Common Lisp DSL Verbs (`src/packages.lisp`, `src/dsl.lisp`)

Export 6 new pure verbs from `#:axiom.dsl` (inherited by `#:axiom.dsl.user`):

1. **`(defcomponent id &rest args)`**:
   - Allowed keys: `:name`, `:purpose`, `:caller`, `:relationship`, `:inputs`, `:obligations`, `:code` (reject unknown keys fail-closed).
   - Required `:inputs` coerced via `%coerce-strict-seq->ax-vec`; optional `:obligations` coerced via `%coerce-strict-seq->ax-vec` (rejecting CL `nil`, maps, sets, scalars).
2. **`(defarchitecture &rest args)`**:
   - Allowed keys: `:system`, `:container`, `:components`, `:model` (reject unknown keys fail-closed).
   - `:components` coerced via `%coerce-strict-seq->ax-vec`.
3. **`(deffault-scenario id &rest args)`**:
   - Allowed keys: `:fault-kind`, `:mode`, `:inputs`, `:inject-at`, `:component`, `:expect-fault`, `:expect-recovery`, `:description` (reject unknown keys fail-closed).
   - `:inputs`, optional `:expect-fault`, and optional `:expect-recovery` coerced via `%coerce-strict-seq->ax-vec`.
4. **`(deffault-campaign &rest args)`**:
   - Allowed keys: `:scenarios`, `:require-component-coverage?`, `:required-fault-kinds` (reject unknown keys fail-closed).
   - `:scenarios` and optional `:required-fault-kinds` coerced via `%coerce-strict-seq->ax-vec`.
   - When `:require-component-coverage?` is supplied, require `(axv:ax-bool-p val)` (rejecting CL `nil`/`+ax-nil+`, ints, strings, maps fail-closed!).
5. **`(fault-injection-gate project-id system fault-campaign &key (architecture nil arch-p) (inputs :from-blobs inputs-p))`**:
   - Fail-closed `supplied-p` guards: if `arch-p` is true and `(ax-nil? architecture)` -> `axv:invalid!` (never silently drop `:architecture nil`); if `inputs-p` is true and `(ax-nil? inputs)` -> `axv:invalid!` (never coerce explicit `:inputs nil` into `:from-blobs`).
   - Constructs a v2 harness with `"behavior"` (`:finite-system`, `:binding :bound`, `:observation-kind :system/model`), `"faults"` (`:fault-injection`, `:model "behavior"`, `:campaign fault-campaign`, `:observation-kind :system/faults`), optional `:architecture` (when `arch-p`), and declarative `:blob-bindings` (`subject`, `model`, `faults`) when `(eq inputs :from-blobs)` (or materialized events via `validate-blob-inputs` when `inputs` map is supplied).
6. **`(visual-fault-gate project-id system architecture fault-campaign &key (reviewer nil rev-p) (history-campaign nil hist-p) (concrete nil conc-p) (formal-suite nil suite-p) (exclusions nil excl-p) (inputs :from-blobs inputs-p))`**:
   - Fail-closed `supplied-p` guards on ALL optional `&key` arguments: passing explicit `nil`/`+ax-nil+` for any supplied key (`:reviewer`, `:history-campaign`, `:concrete`, `:formal-suite`, `:exclusions`, `:inputs`) fails closed with `:invalid` (`exit 4`).
   - **Refinement prerequisite consistency (`check-refinement-links!` in `src/harness.lisp:210-242`):**
     - If `conc-p` is true, BOTH `rev-p` and `hist-p` MUST be true (else fail closed `:invalid`, `:reason :refinement-requires-review-and-histories`).
     - If `rev-p` is true: emit `:specs [(defspec "system" "r1" :review-required)]`, `"review"` (`:contract-review`, `:reviewer reviewer`, `:observation-kind :system/review`), and the 2-task DAG `"review-design"` (`:obligations #{"review"}`) -> `"check-system"` (`:depends-on #{"review-design"}`, `:obligations <all-ob-ids>`).
     - If `rev-p` is false: emit `:specs [(defspec "system" "r1" :accepted)]` and single task `"check-system"` (`:obligations <all-ob-ids>`).
   - **History campaign hygiene:** if `hist-p` is true and `history-campaign` contains `:reviewer`, fail closed (`:invalid`, `:reason :unexpected-history-campaign-reviewer`) rather than leaking `:reviewer` into `campaign-shape!` (`src/histories.lisp:8`).
   - **Formal proof handling:** if `suite-p` is true, add `(defobligation "proofs" :formal-proof :suite formal-suite)` to `:obligations` and task `"check-system"`, and do **NOT** add a `:json-row` entry for `"proofs"` in `:blob-bindings` (formal proofs run via `--z3` or `:evidence-recorded`, never `:observation-recorded` `:json-row`).
   - **Exclusions & blobs:** if `excl-p` is true, coerce `:exclusions` via `%coerce-strict-seq->ax-vec`; build `:blob-bindings` for `"subject"` (`:subject-json`) plus only the active receipt streams (`"model"`, `"faults"`, plus `"review"` if `rev-p`, `"runs"` if `hist-p`, `"concrete"` if `conc-p`) when `(eq inputs :from-blobs)`, or materialize events when an `inputs` map is supplied.
- Update `defharness` to accept optional `:architecture` (rejecting explicit `nil`/non-map fail-closed!), update `contract-digest` to include `"architecture"` ONLY when present, and update `inspect-markdown` to render `## Declared Architecture` and `## Fault Injection Campaigns` when present (all values escaped via `%md-code`).

### 4.2 Pure Self-Contained Offline HTML & Enhanced Markdown (`src/review.lisp`)

Export from `#:axiom.review`:
- `visual-review-html (harness decision)`
- `diagnostic-html (error-data)`
- `review-markdown (harness decision)`

#### HTML Security & Offline Guarantees
- **Content Security Policy:**
  `<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; base-uri 'none'">`
- **Zero external resources:** zero `http://`, `https://`, protocol-relative `//`, `<link`, `<img src=`, or CDN fonts/scripts.
- **Server-side HTML entity escaping (`html-escape`):** ANY server-rendered text outside `<script type="application/json">` in `visual-review-html` (such as `<title>`, static fallback heading/verdict) AND all output in `diagnostic-html` MUST escape `&`, `<`, `>`, `"`, `'` via `html-escape`!
- **Script-safe JSON serialization (`json-script-safe`):**
  Encode projection map via `axc:json-str`, then escape every `<` -> `\u003c`, `>` -> `\u003e`, `&` -> `\u0026`, `U+2028` -> `\u2028`, `U+2029` -> `\u2029` before embedding inside `<script type="application/json" id="axiom-review-data">...</script>`.
- **Zero unsafe DOM sinks:** embedded JS NEVER contains `.innerHTML`, `.outerHTML`, `insertAdjacentHTML`, `document.write`, `eval(`, or `new Function` — all text is inserted via `document.createElement` + `.textContent`.
- **Advisory boundary banner:** visibly rendered at the top of the page:
  `Verdicts are computed exclusively by Axiom's offline evaluator; this visual view is advisory.`
- **Interactive features:**
  1. Verdict badge, `project/id`, `contract/digest`, `decision/id`.
  2. Interactive C4 Architecture graph (Context / Container / Components switcher) highlighting failed components in alert red and the selected replay step's owning component.
  3. Failed-rule selector (all `:violated` obligations across `:finite-system`, `:history-suite`, `:finite-refinement`, `:fault-injection`, `:relation-table`, `:formal-proof`) + full obligation table.
  4. Step-by-step **Shortest Witnessed Disagreement Player** (Prev / Play / Pause / Next / Reset + clickable step rows + scrubber) showing `inject-at` + `fault-kind` + `mode` badge for `:fault-injection` and `unreachable-from-initial` banner when applicable.
  5. Expected vs Actual diff panel (reply, next state, ordered effects when present, concrete-to-abstract projection for `:finite-refinement`).
  6. Responsible Component & Code Pointer panel (component ID/name, caller, relationship, `:code` `file` + `symbol` + `lines`, declared transition rules for the failing input, affected requirements, related obligations).
  7. Fault-Injection Campaign summary table (scenario ID, fault kind, mode, inject-at, component, status).
- **`diagnostic-html`:** renders a minimal, strictly `html-escape`d offline error document with the same CSP header when `--format html` fails with exit `4` or `5`.

#### Enhanced Markdown (`harness-markdown` & `review-markdown`)
- Preserves 100% of existing Spec `0014`–`0020` output when `:architecture` and `:fault-injection` are absent.
- When `:architecture` is present: renders `## C4 Architecture` with system/container metadata, component ownership table (ID, Component, Caller, Inputs, Code pointer, Status), and a sanitized Mermaid `flowchart LR` using **synthetic sequential node IDs** (`U0..Uk` for callers, `C0..Cm` for components, `class C<i> failed` for failed components — never raw `:id`/`:caller` tokens like `"end"`, `"click"`, or `"router/v1.0"`), with all visible labels sanitized via `diagram-label` + `show-aliases` (matching `src/review.lisp:248-255`), omitted gracefully above 16 components.
- When `:fault-injection` obligations are present: renders under `## Bounded observations` via `show-fault-injection` showing observed/expected runs, `detected / expected-detect`, `tolerated / expected-tolerate`, shortest failing prefix table + expected last step (if failed), and per-scenario summary table.
- When `:architecture` or `:fault-injection` is present and any obligation is `:violated` (and always in `review-markdown` when any failure exists): renders `## Shortest witnessed failures` with per-failure Mermaid `sequenceDiagram` (`<= 12` steps, labels via `diagram-label` + `show-aliases`), expected-vs-actual step table (with `inject-at` marker), and responsible C4 component + `:code` pointer (`file`, `symbol`, `lines`), all escaped via `system-text`.

### 4.3 CLI Surface (`src/cli.lisp`)

- Extend `extract-format-flag` to recognize `--format html` -> `:html`.
- Permit `--format html` on `"evaluate"` and `"review"` only (reject on other commands with exit `4`).
- Permit `--format markdown` on `"evaluate"`, `"prove"`, and `"review"`.
- In `cmd-evaluate`: when `(eq fmt :html)`, reject v1 scenarios (`"HTML evaluation requires a v2 harness"`, exit `4`), otherwise return `(values code (axreview:visual-review-html val dec) t)`.
- Add `cmd-review`:
  - Signature: `axiom review --input PATH [--blob name=path ...] [--z3 PATH] [--require-z3-version VER] [--timeout-ms MS] [--max-steps N] [--format edn|json|markdown|html]`
  - Calls `(reject-lisp-source! input-path)` **before** `(load-blobs! blob-specs)` (matching `src/cli.lisp:450-451`, symlink-aware fail-closed non-execution guard).
  - Rejects v1 scenarios (`"Review requires a v2 harness"`, exit `4`).
  - Evaluates the v2 harness identically to `cmd-evaluate`, then:
    - `:html` -> `(values 0 (axreview:visual-review-html val dec) t)`
    - `:markdown` -> `(values 0 (axreview:review-markdown val dec) t)`
    - `:json` / `:edn` -> `(values 0 (axarch:project-failure-review val dec))`
  - Returns exit `0` on any valid v2 harness (like `status`, `next`, `explain`), `4` on invalid input / `.lisp` / v1 scenario, `5` on operational error—while preserving the exact `verdict` and `decision/id` inside the review payload!
- In `run-args`: when `(eq fmt :html)` and `(not raw?)` (error path), render via `(axreview:diagnostic-html out)`.
