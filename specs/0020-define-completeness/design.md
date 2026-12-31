# 0020 — Design

## 1. Architecture & Compatibility Strategy

Spec 0020 turns Axiom's existing finite-system (`src/system.lisp`), SMT proof (`src/smt.lisp`), meta-harness (`src/harness.lisp`), Markdown review (`src/review.lisp`), and native Common Lisp authoring (`src/dsl.lisp`) layers into a complete, owner-first specification system while keeping the entire core strictly pure (`:use #:cl`, zero I/O, zero dynamic host eval), protecting `src/smt.lisp` and `src/relation.lisp` in `axexec:+kernel-paths+` (`src/execute.lisp:23-47`), and preserving 100% backward compatibility for Spec `0012`–`0019` contracts.

```text
  Owner Completeness Contract (.lisp -> scripts/axiom-dsl-emit -> canonical .edn)
    ├── :finite-system (completeness mode: :strict? true / :rejections / :effects / :invariants / :exclusions)
    │     ├── Total unique rules: |transitions| == |states| * |inputs|, explicit :missing-rules / :duplicate-transition-rule
    │     ├── Rejection coverage: :rejections required on EVERY completeness-mode system; every rejection exercised,
    │     │                       OR empty :rejections [] + :no-rejections exclusion (forbidden when :rejections non-empty)
    │     ├── Effect discipline:  4-tuple (no :effects) vs 5-tuple [s in out s' [eff...]] (ordered unique declared effects)
    │     ├── Contradictions:     req-vs-req + model-vs-req rejected statically in validate-system!
    │     └── Model invariants:   exhaustive proof over all |states|*|inputs| rows + assumptions + premise witness
    ├── :formal-proof (SMT declarations with :assumptions and :premise-witness? true)
    │     └── phase "premise" sets extract-model? = true -> records "premise-witness" (fail-closed if missing/malformed)
    ├── :exclusions (system-level and harness-level, closed category enum, pinned in contract/digest when present)
    └── Bounded observations (:relation-table, :history-suite, :test-suite, :simulation, :property, :fault-matrix, ...)
                                        │
                                        ▼
  Offline Evaluator (axiom.harness + axiom.review)
    ├── Tags every obligation with :obligation/evidence-class and :obligation/bounded?
    └── Renders distinct top-level sections:
          - ## Formal proofs and exhaustive model checks  (proof, assumptions, premise witness, model invariants)
          - ## Bounded observations                       (explicit scope banner + per-obligation bounded badge)
          - ## Governance attestations / ### Exclusions   (system + harness exclusions)
```

### Backward-Compatibility Matrix (Preserved Contracts & Tests)

| Legacy contract / test | Why it stays 100% compatible |
| --- | --- |
| `test/test_system_completeness.py:test_final_state_and_forbidden_word` | Completeness mode activates ONLY when any of `:rejections`, `:effects`, `:invariants`, `:exclusions`, or `:strict? true` is present; legacy contracts omitting these still defer model-vs-requirement checking to `axsys:check`. |
| `test/spec-0012-smt-test.lisp:75` | SMT phase `"premise"` sets `extract-model? = true` ONLY when `:premise-witness? true` is declared; default remains `axv:+false+`, and `:assumptions`/`:premise-witness?` are omitted from `:normalized` when absent/false. |
| `test/test_project_dsl.py:143` | `:formal-proof` premise witnesses render under `- **Premise witness**`, never `- **One possible case**` (reserved for `:witness`), and only when present. |
| `test/test_system_architecture.py:53` | Legacy `:finite-system` reports omit all Spec 0020 report fields (`:completeness?`, `:rejections`, `:effects`, `:invariants`, `:exclusions`) when completeness mode is inactive. |
| `test/test_lisp_dsl.py` & `examples/history-checks/{review,refined-review}.json` | `canonical-contract-basis` and `axdsl:contract-digest` include `"exclusions"` ONLY when `"exclusions"` is present on the harness; all existing `.axl` and `.lisp` harnesses produce byte-for-byte identical `contract/digest` and exact `.axl` vs `.edn` parity. |

---

## 2. Deterministic Model Completeness (`src/system.lisp`, `src/histories.lisp`, `src/refinement.lisp`)

### 2.1 Extended Schema & Completeness Mode Activation

Update `system-shape!` (`src/system.lisp:20-21`):
```lisp
(axv:defschema system-shape! "finite-system"
    ("states" "inputs" "outputs" "initial" "transitions" "requirements")
    ("rejections" "effects" "invariants" "exclusions" "strict?"))
```

Define `(completeness-mode-p system)` and strict-flag consistency:
- Let `has-comp-field-p` be true iff any of `"rejections"`, `"effects"`, `"invariants"`, or `"exclusions"` is present on `system` (`axv:ax-map-contains-kw?`).
- When `"strict?"` is present on `system`:
  - Enforce `(axv:ax-bool-p (field system "strict?"))` fail-closed.
  - If `"strict?"` is `axv:+false+` AND `has-comp-field-p` is true: fail closed immediately:
    ```lisp
    (axv:invalid! "Cannot set :strict? false alongside completeness fields"
                  (axv:ax-map-of "reason" (axv:kw "contradictory-strict-flag")))
    ```
- `(completeness-mode-p system)` is true iff `has-comp-field-p` is true OR `(and (axv:ax-map-contains-kw? system "strict?") (axv:ax-bool-val (field system "strict?")))`.
- Any present `"rejections"`, `"effects"`, `"invariants"`, or `"exclusions"` MUST be an `ax-vec` (passing `nil` or a non-vector fails closed with `:invalid`).

### 2.2 Total Deterministic Rules: Duplicates & Explicit Missing Pairs

1. **Duplicate rules (`transition-index!` and `bound-model-receipt!`):**
   When `(gethash key index)` already exists, signal:
   ```lisp
   (axv:invalid! "Duplicate finite-system transition"
                 (axv:ax-map-of "reason" (axv:kw "duplicate-transition-rule")
                                "state" state
                                "input" input))
   ```
2. **Incomplete rules (`validate-system!`):**
   When `(/= expected (hash-table-count table))`, collect every missing `[state input]` pair by iterating `states` then `inputs` in declaration order (bounded by `+max-pairs+`) and signal:
   ```lisp
   (axv:invalid! "Incomplete finite-system contract"
                 (axv:ax-map-of "reason" (axv:kw "incomplete-rules")
                                "expected" (axv:make-ax-int expected)
                                "declared" (axv:make-ax-int (hash-table-count table))
                                "missing-rules" (axv:seq->ax-vec missing-rules)))
   ```

### 2.3 Declared `:rejections` & Missing Rejection Rules

Checked whenever `(completeness-mode-p system)` is true:

- **Rule 1 (Mandatory `:rejections` in completeness mode):** If `"rejections"` is absent on ANY completeness-mode system (whether activated by `:strict? true`, `:effects`, `:invariants`, or `:exclusions`), fail closed:
  ```lisp
  (axv:invalid! "Completeness-mode finite system requires declared :rejections"
                (axv:ax-map-of "reason" (axv:kw "missing-rejection-rules")))
  ```
- Validate `:rejections` via `optional-vocabulary!` (`0..+max-pairs+` unique `label!` strings) and verify every entry belongs to `outputs` (`in-domain!`).
- Let `has-no-rej-excl-p` be true iff system `:exclusions` contains at least one entry with `:category :no-rejections`.
- **Rule 2 (Empty `:rejections []`):** Requires `has-no-rej-excl-p`; otherwise fail closed:
  `axv:invalid!` with `:reason :missing-rejection-rules`.
- **Rule 3 (Non-empty `:rejections`):**
  - If `has-no-rej-excl-p` is true alongside non-empty `:rejections`, fail closed:
    ```lisp
    (axv:invalid! "System with non-empty :rejections cannot declare a :no-rejections exclusion"
                  (axv:ax-map-of "reason" (axv:kw "contradictory-no-rejections-exclusion")))
    ```
  - Track all outputs appearing at index `2` of declared `:transitions`. Collect any declared rejection not in that observed set (preserving `:rejections` declaration order). If non-empty, fail closed:
    `axv:invalid!` with `:reason :missing-rejection-rules` and `:uncovered-rejections <ax-vec>`.

### 2.4 Declared `:effects` & 4- vs 5-Tuple Transition Compatibility

- Validate `:effects` via `optional-vocabulary!` (`0..+max-pairs+` unique `label!` strings).
- Let `has-effects-p = (axv:ax-map-contains-kw? system "effects")`.
- **Ordered unique effect semantics:** In 5-tuple transitions `[state input output next-state [effect ...]]`, the 5th element `[effect ...]` is an **ordered** vector of unique declared effects. Causal order is significant (e.g. `["wal" "reply"]` vs `["reply" "wal"]` is a `:deny :transition-mismatch`).
- **Contract & current-candidate `transition-index!`:**
  - Accepts optional `effects` hash-table (`nil` when `:effects` absent; hash-table when `:effects` present).
  - When `effects` is `nil`: requires exact 4-tuple `[state input output next-state]` (wrong arity -> `:invalid`, `:reason :invalid-transition-arity`).
  - When `effects` is non-nil: requires exact 5-tuple `[state input output next-state [effect ...]]`:
    - Wrong row length (e.g., 4-tuple) -> `axv:invalid!` with `:reason :invalid-transition-arity`.
    - Element 4 must be an `ax-vec` of `<= +max-pairs+` strings:
      - Undeclared effect string -> `axv:invalid!` with `:reason :unknown-effect` (`:domain :effects`, `:label <eff>`).
      - Duplicate effect within the same transition row -> `axv:invalid!` with `:reason :duplicate-effect` (`:effect <eff>`).
- **Wire-format validation in `bound-model-receipt!` (`src/system.lisp:152-183`):**
  - Runs BEFORE staleness checks (`stale-contract`, `stale-subject`, `missing-subject`) so a stale 4-tuple receipt against a new 5-tuple `:effects` contract (or vice versa) still returns `:defer :stale-contract` instead of exit `4`!
  - Accepts rows of length `4` OR length `5` (validating uniform arity across rows of the same receipt, valid labels on indices `0..3`, and for length `5` validating that index `4` is an `ax-vec` of unique valid labels).
  - Still rejects duplicate `(state, input)` keys with `:reason :duplicate-transition-rule`.
  - Once freshness checks pass (`(null stale)`), `transition-index!` enforces exact arity `4` (no `:effects`) vs `5` (`:effects` declared) and effect-domain membership against the current system.
- **Outcome comparison & `histories.lisp` / `refinement.lisp` compatibility:**
  - Keep `(outcome row)` returning `(axv:ax-vec-of (item row 2) (item row 3))` (`[output next-state]`).
  - Add `(transition-outcome row has-effects-p)`: returns `[output next-state (item row 4)]` when `has-effects-p` else `(outcome row)`. Use `transition-outcome` in `compare-tables` for `:expected` and `:actual` on `:transition-mismatch` (since `(axv:ax-equal row spec)` already compares the full 5-tuple including ordered effect sequences!).
  - **Critical compatibility fix in `src/histories.lisp:155`:** In `run-discrepancy`, `row` is a 4-tuple from `index-runs!` whereas `healthy` comes from `table` (which is a 5-tuple when `:effects` is present). Replace `(axv:ax-equal row healthy)` with `(axv:ax-equal row (axv:ax-vec-of (item healthy 0) (item healthy 1) (item healthy 2) (item healthy 3)))` so `"control-survived"` detection works identically on systems with `:effects`.
  - `src/refinement.lisp:100-103` already projects via `(outcome model)` (`[output next-state]`), requiring no wire-format changes.

### 2.5 Contradictory Requirement Detection (Completeness Mode)

In `validate-system!`, when `(completeness-mode-p system)` is true, run `(validate-requirement-consistency! system table)` after `validate-requirements!`:

1. **Requirement-vs-requirement conflicts** (all pairs `(i < j)` in `requirements` declaration order; deterministic first conflict wins):
   - **`:conflicting-possible-outputs`:** Both `R_i` and `R_j` are `:possible`. Walk step index `k = 0 .. (min len_i len_j) - 1`. If for all `t < k`, `input_i[t] = input_j[t]` and `output_i[t] = output_j[t]`, and at `k`, `input_i[k] = input_j[k]` but `output_i[k] != output_j[k]`, signal `axv:invalid!` with:
     `{:reason :contradictory-requirements :conflict-kind :conflicting-possible-outputs :first id_i :second id_j :step (1+ k) :input input_i[k] :first-output output_i[k] :second-output output_j[k]}`.
   - **`:conflicting-possible-ends`:** Both `R_i` and `R_j` are `:possible`, have identical lengths and identical input sequences (and outputs), and both declare `:end` with `end_i != end_j`. Signal `axv:invalid!` with:
     `{:reason :contradictory-requirements :conflict-kind :conflicting-possible-ends :first id_i :second id_j :first-end end_i :second-end end_j}`.
   - **`:possible-forbidden-conflict`:** One is `:possible` (`P`) and the other is `:forbidden` (`F`). Conflict holds iff:
     - `len(F.trace) <= len(P.trace)`, every `[input output]` pair in `F.trace` equals the corresponding prefix pair of `P.trace`, AND `F` has no `:end`; OR
     - `len(F.trace) == len(P.trace)`, `F.trace` equals `P.trace`, AND (`F` has no `:end` OR (`P` has `:end` and `P.end == F.end`)).
     Signal `axv:invalid!` with:
     `{:reason :contradictory-requirements :conflict-kind :possible-forbidden-conflict :possible P.id :forbidden F.id}`.
2. **Model-vs-requirement conflicts** (in `requirements` declaration order):
   - For each `req`, evaluate `(simulate req (field system "initial") table)`.
   - If `(not (axv:kw-is (field sim "result") nil "allow"))`:
     - If `:possible`: signal `axv:invalid!` with `{:reason :contradictory-requirement :conflict-kind :possible-contradicts-model :requirement req.id :simulation sim}`.
     - If `:forbidden`: signal `axv:invalid!` with `{:reason :contradictory-requirement :conflict-kind :forbidden-permitted-by-model :requirement req.id :simulation sim}`.

### 2.6 Finite-System `:invariants` Grammar, Exhaustive Proof & Candidate Check

#### Schema & Caps
- Constants in `axiom.system`:
  - `+max-system-invariants+ = 128`
  - `+max-invariant-assumptions+ = 32`
  - `+max-assumption-length+ = 512`
  - `+max-inv-expr-depth+ = 32`
  - `+max-inv-expr-nodes+ = 256`
- Schema:
  ```lisp
  (axv:defschema system-invariant-shape! "finite-system invariant"
      ("id" "when" "assert") ("assumptions"))
  ```
- `:id`: unique non-blank string (`label!`) across `:invariants`.
- `:assumptions` (optional): `ax-vec` of `0..32` non-blank strings (`axv:non-blank-str-p s 512`).

#### Closed Pure Transition-Row Predicate Grammar
Statically compiled/typechecked before evaluating any row (zero host `eval`, strict domain sorting, no implicit coercions, untaken branches validated too):

- **Boolean forms (`:bool` sort):**
  - `true`, `false` (`ax-bool`)
  - `:is-rejection?` (boolean row field — valid directly in any `:bool` position AND inside `:=`/`:not=`; requires `:rejections` declared on system, else `:invalid :missing-domain-declaration`)
  - `[:and e1 ...]` (`>= 1` `:bool` args)
  - `[:or e1 ...]` (`>= 1` `:bool` args)
  - `[:not e]` (`1` `:bool` arg)
  - `[:implies a b]` (`2` `:bool` args)
  - `[:= lhs rhs]`, `[:not= lhs rhs]` (`2` value args obeying strict domain sorting below)
  - `[:is-rejection]` (`0` args; requires `:rejections` declared on system, else `:invalid :missing-domain-declaration`)
  - `[:has-effect "e"]` (`1` string literal; requires `:effects` declared AND `"e"` in `:effects`, else `:invalid`)
  - `[:no-effects]` (`0` args; requires `:effects` declared, else `:invalid`)
  - `[:in field [v1 ...]]` (`2` args; `field` in `{:state :input :output :next}`; values non-empty `ax-vec` of string literals validated in the corresponding domain `:states`/`:inputs`/`:outputs`)
- **Domain-sorted value forms (for `:=` and `:not=`):**
  - Row field keywords carry distinct domain sorts:
    - `:state`, `:next` -> `:state-label` (domain `:states`)
    - `:input` -> `:input-label` (domain `:inputs`)
    - `:output` -> `:output-label` (domain `:outputs`)
    - `:effect-count` -> `:int` (requires `:effects` declared on system)
    - `:is-rejection?` -> `:bool` (requires `:rejections` declared on system)
  - Typed literals:
    - `ax-str` (`label!`): ONLY permitted when paired in `:=` / `:not=` against a domain field (`:state-label`, `:input-label`, or `:output-label`), and validated for membership in that field's domain (`:states`, `:inputs`, or `:outputs`) so typos fail closed. **Unanchored literal-to-literal string comparisons (e.g., `[:= "foo" "bar"]`) and cross-domain field comparisons (e.g., `[:= :state :input]`, `[:= :input :output]`) fail closed with `:invalid` (`:reason :sort-mismatch` / `:invalid-invariant-expr`)!** Comparing `:state` with `:next` (`[:= :next :state]`) has identical sort `:state-label` and succeeds.
    - `ax-int` (`:int`, paired with `:effect-count` or `:int`).
    - `ax-bool` (`:bool`, paired with `:is-rejection?` or `:bool`).
- Any unknown operator, unknown keyword, arity error, sort mismatch, depth `> 32`, or node count `> 256` fails closed with `:invalid` (`:reason :invalid-invariant-expr`).

#### Exhaustive Verification & Structured Proof Record
Helper `(row->witness-map row has-effects-p)`:
- Returns `{:state row[0] :input row[1] :output row[2] :next row[3]}` (plus `:effects row[4]` when `has-effects-p`).

In `validate-system!`:
- Iterate all `|states| * |inputs|` declared rows in `(states x inputs)` declaration order.
- For each invariant `inv`:
  - Count `matched = 0`, track `first-witness = nil`.
  - For each declared row `row`:
    - If `(eval-inv-expr when-expr row ctx)`:
      - `(incf matched)`
      - `(unless first-witness (setf first-witness (row->witness-map row has-effects-p)))`
      - Unless `(eval-inv-expr assert-expr row ctx)`:
        - Fail closed `axv:invalid!` with `{:reason :invariant-contradicts-model :invariant inv-id :counterexample (row->witness-map row has-effects-p)}`.
  - If `(zerop matched)`:
    - Fail closed `axv:invalid!` with `{:reason :vacuous-invariant-premise :invariant inv-id :checked-transitions total}`.
  - Emit proof record:
    ```edn
    {:id "<inv-id>"
     :status :proved
     :proof-scope :all-declared-transitions
     :checked-transitions <total>
     :total-transitions <total>
     :matched-transitions <matched>
     :assumptions [...]
     :when <when-expr>
     :assert <assert-expr>
     :premise-witness {:state "..." :input "..." :output "..." :next "..."}} ;; + :effects [...] if :effects present
    ```

In `axsys:check` (Candidate Invariant Verification):
- For each proved contract invariant, evaluate it across the candidate's observed rows (`ordered` in declaration order), tracking `cand-matched` (count of candidate rows matching `:when`) and `cand-violation` (first candidate row matching `:when` and violating `:assert`):
  - If `cand-violation` is non-nil: attach `:candidate-status :violated` and `:candidate-counterexample <row-map>`.
  - Else if `(and (null stale) (axv:ax-empty-p missing) initial (plusp cand-matched))`: attach `:candidate-status :proved` and `:candidate-matched-transitions cand-matched`.
  - Else if `(and (null stale) (axv:ax-empty-p missing) initial (zerop cand-matched))`: attach `:candidate-status :vacuous` and `:candidate-matched-transitions 0` (preventing a buggy candidate that eliminates all triggering rows, e.g. replacing every rejection with `"admitted"`, from being falsely labeled `:candidate-status :proved`!).
  - Else: attach `:candidate-status :unproved`.
- **Report emission:**
  - When `(not (completeness-mode-p spec))`: return exact Spec 0015/0018 report map (zero new keys -> 100% `test_system_architecture.py:53` parity).
  - When `(completeness-mode-p spec)`: attach `:completeness? axv:+true+` plus whichever of `:rejections`, `:effects`, `:invariants` (the proof records vector), and `:exclusions` are present on `spec`.

### 2.7 Explicit Exclusions (`validate-exclusions!`)

Shared pure validator `axsys:validate-exclusions!` (exported from `axiom.system`, called from both `axsys:validate-system!` and `axh:validate-harness!`):
- Constant `+max-exclusions+ = 128`, `+max-exclusion-reason-length+ = 512`.
- Closed category set `+exclusion-categories+`:
  `'("no-rejections" "concurrency" "timing" "hardware" "environment" "unmodeled-input" "bounded-depth" "trust-boundary" "other")`.
- Schema:
  ```lisp
  (axv:defschema exclusion-shape! "exclusion"
      ("id" "category" "reason") ("scope"))
  ```
- Validates vector of `0..128` exclusion maps:
  - Unique non-blank `:id` (`<= 256` chars)
  - `:category` is an unqualified `ax-kw` in `+exclusion-categories+`
  - `:reason` is a non-blank string (`<= 512` chars)
  - Optional `:scope` is a non-blank string (`<= 256` chars)
- On v2 harnesses (`src/harness.lisp`):
  - Add `"exclusions"` to `+allowed-harness-top-keys+`.
  - Validate via `(axsys:validate-exclusions! (axv:ax-map-get-kw harness "exclusions"))` when `"exclusions"` is present.
  - In `canonical-contract-basis` (`src/harness.lisp:70-74`) and `axdsl:contract-digest` (`src/dsl.lisp:1091-1094`): select the existing 9 keys, and append `"exclusions"` **only when `(axv:ax-map-contains-kw? harness "exclusions")`**!
  - In `evaluate-harness`: associate `"exclusions"` on the decision basis map **only when `"exclusions"` is present on `harness`**.

---

## 3. SMT Formal Proofs: Assumptions & Premise Witnesses (`src/smt.lisp`)

### 3.1 Declaration Schema & Normalization

Extend `+decl-allowed-keys+` (`src/smt.lisp:809-810`):
```lisp
(defparameter +decl-allowed-keys+
  '("schema/version" "kind" "id" "sorts" "premise" "conclusion"
    "defs" "timeout-ms" "description" "assumptions" "premise-witness?"))
```
Add constants `+max-smt-assumptions+ = 64`, `+max-smt-assumption-length+ = 512`.

In `compile-declaration-ir`:
- `:assumptions` (optional): when present and non-nil, must be `ax-vec` of `<= 64` non-blank strings (`<= 512` chars); otherwise `axv:invalid!` with `:reason :invalid-assumptions`.
- `:premise-witness?` (optional): when present and non-nil, must be `ax-bool`; otherwise `axv:invalid!` with `:reason :invalid-premise-witness`. If `true` and `kind-str = "witness"`, fail closed `axv:invalid!` with `:reason :invalid-premise-witness` (`":premise-witness? is only valid on :proof and :mutant declarations"`).
- **Normalized map & digest parity:**
  - Append `(cons (axv:kw "assumptions") assumptions-vec)` to `norm-pairs` ONLY when `:assumptions` is present and non-nil.
  - Append `(cons (axv:kw "premise-witness?") axv:+true+)` to `norm-pairs` ONLY when `premise-witness-p` is `t`.
  - Store `:assumptions assumptions-vec` and `:premise-witness-p premise-witness-p` in the compiled plist.
  - Legacy declarations omitting both (or passing `:premise-witness? false`) yield the exact same `:normalized` map and `declaration-digest` as Spec 0012.

### 3.2 Query Compilation & Live Premise-Witness Extraction

- In `compile-queries-from-ir` (`src/smt.lisp:1353-1373`):
  ```lisp
  (let* ((kind-str (getf compiled :kind-str))
         (prem-wit-p (not (null (getf compiled :premise-witness-p))))
         (specs (cond
                  ((string= kind-str "proof")
                   (list (list "premise" "sat" prem-wit-p)
                         (list "negated-conclusion" "unsat" t)))
                  ((string= kind-str "mutant")
                   (list (list "premise" "sat" prem-wit-p)
                         (list "negated-conclusion" "sat" t)))
                  ((string= kind-str "witness")
                   '(("witness" "sat" t))))))
    ...)
  ```
  - `src/adapters/z3.lisp:460,526` ALREADY inspects `:extract-model?` on every query and executes the two-step `(set-option :produce-models true) ... (get-model)` followup automatically when `:extract-model?` is `true`! Zero changes required in `src/adapters/z3.lisp`.
  - When `:premise-witness?` is absent/false, `"premise"` keeps `extract-model? = axv:+false+` (preserving `test/spec-0012-smt-test.lisp:75`).
- In `classify-query-outcome` (`src/smt.lisp:1990, 2002`):
  - Pass `eff-model` in `(make-classification "continue" "premise-sat" eff-model)` so legacy declarations (where `eff-model` is `axv:+nil+`) remain identical while `:premise-witness? true` preserves the extracted model on the `"premise"` phase report entry too.
- In `resolve-solve-result` (`src/smt.lisp:2078-2090`):
  - When `st = "sat"` and `extract-p` is true and `"phase"` is `"premise"` (i.e., `:premise-witness? true`), verify after parsing that `(axv:ax-map-p model)` holds — if `model` is missing or `nil` (even without `model-raw` or `err-str`), return `("sat" "malformed-model" raw-st fup-st reason-unk nil (or err-str "missing premise witness model"))`, which `classify-query-outcome` classifies fail-closed as `:operational :malformed-model` (exit `5`)!
- In `evaluate-suite` (`src/smt.lisp:2109-2207`):
  - Track `premise-witness` when processing phase `"premise"` with `prem-wit-p` true (capturing `model` when `st = "sat"` and `(axv:ax-map-p model)`).
  - On the declaration report map (both live runs AND the unpinned S7 admission branch at lines `2122-2131`):
    - Include `"assumptions" <ax-vec>` ONLY when `:assumptions` was declared on the declaration.
    - Include `"premise-witness" (or premise-witness axv:+nil+)` ONLY when `:premise-witness?` is `true` on the declaration (`axv:+nil+` in the unpinned S7 admission branch since no solver ran).
    - Legacy declarations without `:assumptions` or `:premise-witness?` produce byte-for-byte identical declaration reports and suite report digests!

### 3.3 Offline Evidence Verification (`verify-proof-evidence`)

In `verify-proof-evidence` (`src/smt.lisp:2283-2355`):
- Check optional `"premise-witness"` on `evidence`:
  - If present and neither `ax-nil` nor `ax-map`: fail closed `axv:invalid!` (`:reason :malformed-evidence`).
- After pin (`norm-expected`/`ev-ver`) and digest (`declaration-digest`, `script-digests`) checks pass:
  - If `(getf compiled :premise-witness-p)` and `(string= v-str "allow")`:
    - Require `(axv:ax-map-p ev-prem-wit)`; otherwise fail closed `axv:invalid!` (`:reason :missing-premise-witness`).
- Preserve `"premise-witness"` in the verified output map when `(getf compiled :premise-witness-p)` (or when `ev-prem-wit` is an `ax-map`), and preserve `"assumptions"` when declared on the declaration.

---

## 4. Separate Labeling of Bounded Observations (`src/harness.lisp` + `src/review.lisp`)

### 4.1 Structured Evidence-Class Metadata (`src/harness.lisp`)

Define pure helper `classify-obligation-evidence (ob-kind)` in `src/harness.lisp`:

| `:obligation/kind` | `:obligation/evidence-class` | `:obligation/bounded?` |
| --- | --- | --- |
| `:formal-proof` | `:formal-proof` | `false` |
| `:finite-system` | `:exhaustive-finite-model` | `false` |
| `:finite-refinement` | `:finite-refinement` | `false` |
| `:contract-review` | `:governance-attestation` | `false` |
| `:relation-table` | `:bounded-observation` | `true` |
| `:history-suite` | `:bounded-observation` | `true` |
| `:test-suite` | `:bounded-observation` | `true` |
| `:simulation` | `:bounded-observation` | `true` |
| `:property` | `:bounded-observation` | `true` |
| `:fault-matrix` | `:bounded-observation` | `true` |
| `:model-check` | `:bounded-observation` | `true` |
| `:trace-invariant` | `:bounded-observation` | `true` |
| `:horn-goal` | `:bounded-observation` | `true` |

Attach `"obligation/evidence-class"` and `"obligation/bounded?"` to the result returned by `eval-single-obligation` for EVERY obligation kind.

### 4.2 Markdown Review Rendering & Escaping (`src/review.lisp`)

1. **Empty-Model Formatting (`assignments` at `src/review.lisp:42-44`):**
   - When `map` is an empty `ax-map` `{}` (e.g. Z3 `4.8.12` `(get-model)` on `:sorts {} :premise true`), `(assignments map)` MUST emit `(code "(no variables)")` — NEVER `(code "")` (which produces `` `` `` and corrupts CommonMark!).
2. **Distinct Top-Level Sections in `harness-markdown`:**
   - Partition `(harness obligations)` paired with `(decision obligations)` (verifying 1:1 ID correspondence first) into:
     - **Governance attestations** (`:governance-attestation`) -> rendered under `## Governance attestations` (if non-empty)
     - **Formal proofs and exhaustive model checks** (`:formal-proof`, `:exhaustive-finite-model`, `:finite-refinement`) -> rendered under `## Formal proofs and exhaustive model checks` (if non-empty) with scope banner:
       `These obligations check all assignments within stated assumptions, every declared deterministic state/input pair, or every reachable concrete step.`
     - **Bounded observations** (`:obligation/bounded? = true`) -> rendered under `## Bounded observations` (if non-empty) with scope banner:
       `These obligations check only observed rows, bounded history depths, sampled seeds, or trace runs. Passing bounded observations does not establish an unbounded proof.`
   - Under each section, render each obligation with heading `### <Category> · \`<id>\`` and an explicit evidence-class badge line:
     `**<Truth>** · \`<reason>\` · Evidence class: \`<evidence-class>\` (bounded|unbounded-within-model)`
   - Under top-level `## Trace invariants` (`src/review.lisp:530-534`), include a one-line scope note: `Evaluated over observed trace facts only.`
3. **Formal Proof Declarations (`show-premise` / `show-result` / `show-declarations`):**
   - Add `"assumptions"` to `'("sorts" "defs" "premise" "assumptions")` in `show-declarations`'s `together` check (`src/review.lisp:171-174`) so differing `:assumptions` are never hidden or misattributed.
   - When `decl` has `:assumptions`, render `- **Assumptions**` with each assumption escaped via `system-text` (`(code ... :literal t)` so `<`, `>`, `&`, `\`, leading/trailing spaces, and bidi/control chars are escaped).
   - When `result` carries a `"premise-witness"` `ax-map` — for **both** live runs (`:mode :formal-proof`) and verified offline proof evidence (`:mode :offline-proof-evidence`) — render:
     `- **Premise witness** <assignments>`
     (strictly distinct from `:witness`'s `- **One possible case** <assignments>`, preserving `test/test_project_dsl.py:143`!).
   - Works identically in both `harness-markdown` and standalone `proof-markdown` (`axiom prove --format markdown`).
4. **Finite-System Completeness Rendering (`show-system`):**
   - When `:rejections` is present on `system`, render `Declared rejections ...` (escaped via `system-text`).
   - When `:effects` is present on `system`, render `Declared effects ...`, extend the transitions table with an `Effects` column (`| State | Input | Reply | Next state | Effects |`), and render expected/actual effects in `show-disagreement`.
   - When `:invariants` is present on `system` (and proof records on `report`), render `### Model invariants` listing each invariant's ID, proof status (`proved` over `N` declared transitions), candidate status (`proved` / `violated` / `vacuous` / `unproved`), `:when` and `:assert` (escaped via `system-text`), `:assumptions` (escaped via `system-text`), and `:premise-witness` (concrete row escaped via `system-text`).
   - When `:exclusions` is present on `system`, render `### Exclusions` table (`| ID | Category | Scope | Reason |`) with every cell escaped via `system-text`.
5. **Harness-Level Exclusions (`harness-markdown`):**
   - When `:exclusions` is present on `harness` (or `decision`), render `### Exclusions` (under `## Declared exclusions`) listing every harness-level exclusion with every cell escaped via `system-text`.

---

## 5. Native Common Lisp Completeness DSL (`src/dsl.lisp`, `src/packages.lisp`)

### Strict Coercion & Fail-Closed Boolean Override Rules

Because `src/dsl.lisp:209` maps CL `nil` to `axv:+nil+` (NOT `axv:+false+`), and `%coerce-to-ax-vec` (`src/dsl.lisp:561` -> `ax-items`) coerces `nil` -> `[]`, maps -> pairs, and sets -> vectors:
- Define `%coerce-strict-seq->ax-vec (v context)` in `src/dsl.lisp`:
  - Accepts ONLY `ax-vec`, `ax-list`, CL `simple-vector`, or proper non-empty CL `list` (`(and (consp v) (%proper-list-p v))`).
  - Fails closed (`axv:invalid!`) on `cl:nil`, `axv:+nil+`, `ax-map`, `ax-set`, dotted lists, and scalars!
- For required-true boolean flags (`:strict?` in `defcompleteness`, `:premise-witness?` in `defproof-law`):
  - If the key is present in `args` (`axv:ax-map-contains-kw?`), enforce `(eq val axv:+true+)` fail-closed (rejecting `nil`/`+ax-nil+`, `+ax-false+`, strings, ints, etc. — never silently overwriting to `+ax-true+`!).

### Exported Completeness Verbs (`#:axiom.dsl` -> `#:axiom.dsl.user`)

1. `(defcompleteness &rest args)`:
   - Parses `args` via `%kv-pairs->map`.
   - If `"strict?"` is present, requires `(eq (axv:ax-map-get-kw opts "strict?") axv:+true+)` fail-closed.
   - Defaults `:strict? axv:+true+` and delegates to `defsystem` (expanding `:behavior` groups into flat `:transitions` while preserving `:rejections`, `:effects`, `:invariants`, `:exclusions`, `:strict?`).
2. `(performs input output next-state &optional (effects nil effects-p))`:
   - Constructs a 4-element response vector `[input output next-state effects-vec]`:
     - When `effects-p` is false: `effects-vec` defaults to `(vec)`.
     - When `effects-p` is true: coerces `effects` via `%coerce-strict-seq->ax-vec` (rejecting `nil`, maps, sets, scalars; callers pass `#()` or `(vec)` or omit `effects` for zero effects).
     - `next-state` may be `nil`/`+ax-nil+` to denote staying in the current state (e.g., `(performs "write" "rejected" nil)` for state-preserving no-effect rejections in `:effects` systems).
   - Update `on-state` to accept 2-element `[in out]`, 3-element `[in out next]`, OR 4-element `[in out next-or-nil effects-vec]` (emitting 5-tuple `[state in out (if (ax-nil? next) state next) effects-vec]`). Systems declaring `:effects` use `performs` for all transitions; legacy `(responds ...)` and `(rejects input)` remain 100% unchanged!
3. `(defsystem-invariant id &rest args)`:
   - Parses `args` via `%kv-pairs->map` admitting only `:when`, `:assert`, and optional `:assumptions` (failing closed on unknown keys or missing `:when`/`:assert`).
   - When `"assumptions"` is present, validates via `%coerce-strict-seq->ax-vec` (rejecting `nil`, maps, sets, scalars); omits `:assumptions` when absent.
4. `(rejections-preserve-state &key (id "rejections-preserve-state") (assumptions nil assumptions-p))`:
   - Returns `(defsystem-invariant id :when (vec :is-rejection) :assert (vec := :next :state) ...)` (passing `:assumptions` only when `assumptions-p` is true, validated strictly).
5. `(rejections-have-no-effects &key (id "rejections-have-no-effects") (assumptions nil assumptions-p))`:
   - Returns `(defsystem-invariant id :when (vec :is-rejection) :assert (vec :no-effects) ...)` (passing `:assumptions` only when `assumptions-p` is true, validated strictly).
6. `(defexclusion id category reason &key (scope nil scope-p))`:
   - Returns `{:id id :category category :reason reason}` (adding `:scope` only when `scope-p` is true and non-nil).
7. `(defproof-law id &rest args)`:
   - Parses `args` via `%kv-pairs->map`.
   - If `"premise-witness?"` is present, requires `(eq (axv:ax-map-get-kw opts "premise-witness?") axv:+true+)` fail-closed.
   - If `"assumptions"` is present, validates via `%coerce-strict-seq->ax-vec`.
   - Sets `:premise-witness? axv:+true+` and delegates to `defproof`.

Also update `defharness`, `contract-digest`, `%md-code`, and `inspect-markdown` in `src/dsl.lisp`:
- `defharness`: when `"exclusions"` is present in `opts`, coerces via `%coerce-strict-seq->ax-vec` (rejecting `nil`/`+ax-nil+`, maps, sets, scalars); omits `"exclusions"` when absent.
- `contract-digest`: includes `"exclusions"` in the selected contract-basis keys ONLY when `"exclusions"` is present on the harness.
- `%md-code`: hardens escaping to match `axiom.review:code :literal t` (escaping `<`, `>`, `&`, `\`, leading/trailing spaces, backtick, pipe, control chars, and Unicode bidi/line-separator chars `#x200B..#x200F`, `#x2028..#x202E`, `#x2060..#x206F`, `#xFEFF`).
- `inspect-markdown`: renders a `## Declared Exclusions` table when `:exclusions` is present on a v2 harness.
