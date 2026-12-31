# Design

## Problem

Specs 0016 and 0017 bind `runs` (`[contractDigest, subjectDigest, runs]`) and `concrete` (`[contractDigest, subjectDigest, start, rows]`) to the canonical v2 contract digest and the independently supplied `subject` digest (`candidate :source-digest`), and bind `review` (`[reviewer, contractDigest]`) to the contract digest. However, `:finite-system` still accepts an unbound legacy 2-tuple `[initial, transitions]` for `model`.

Because `model` carries neither `contractDigest` nor `subjectDigest`:
- Swapping `model.json` between two builds with identical visible transition tables and different measured `subject` digests still allows (`exit 0`).
- Changing `subject` or omitting `subject` defers `:history-suite` and `:finite-refinement` while `:finite-system` still reports `:allow`.
- Changing the contract defers `review`, `runs` and `concrete`, while `:finite-system` can still report `:allow` if the visible table happens to match.

## Receipt Format and Binding Modes

Extend the closed `:finite-system` obligation schema (`finite-obligation-shape!` in `src/harness.lisp`) with one optional key `:binding`, whose value (when present) must be the unqualified keyword `:bound` or `:legacy`. Any other value (including `:binding nil`, `"bound"`, or namespaced keywords) is `:invalid` (exit `4`).

| Mode | When active | Accepted `model` receipt | Rejected wire shapes (`:invalid`, exit `4`) |
| --- | --- | --- | --- |
| `:bound` | `:binding :bound` on `:finite-system`, OR any `:finite-system` referenced by `:history-suite` / `:finite-refinement` | `[contractDigest, subjectDigest, initial, transitions]` | Legacy 2-tuple `[initial, transitions]` (explicit migration error `{:reason :legacy-model-receipt}`), wrong arity, malformed digests/labels, duplicate `(state, input)` rows |
| `:legacy` | Standalone `:finite-system` with `:binding :legacy` or `:binding` omitted | `[initial, transitions]` | Bound 4-tuple `[contractDigest, subjectDigest, initial, transitions]` (never silently ignore digests), wrong arity, malformed labels, duplicate rows |

### Raw-harness protection and validation order (`src/harness.lisp`)

Use a shared pure helper `(referenced-finite-system-ids harness)` (collecting `(axv:ax-str-val ref)` only when `(axv:ax-str-p ref)` from the `:model` field of every `:history-suite` and `:finite-refinement` obligation, leaving omitted or non-string `:model` values to fail closed as `:invalid` in `history-obligation-shape!` / `refinement-obligation-shape!` / `referenced-system` rather than raising a host `TYPE-ERROR`) and `(bound-finite-system-p ob referenced-ids)` identically in both `validate-harness!` and `evaluate-system-obligation`:

1. **Order-independent obligation validation**: Pre-collect `referenced-finite-system-ids` before iterating over obligations so declaration order (`:history-suite` before `:finite-system` or vice versa) cannot weaken checks.
2. **No silent downgrade**: If a `:finite-system` obligation's ID is in `referenced-finite-system-ids`, explicitly setting `:binding :legacy` signals `:invalid` (exit `4`), and its effective binding is always `:bound` (even when `:binding` is omitted in a raw harness).
3. **Unique `:observation-kind` across system/receipt obligations (no late mutation)**: Reject duplicate `:observation-kind` values across all `("finite-system" "contract-review" "history-suite" "finite-refinement")` obligations (`:invalid`, exit `4`). Register each obligation's own `:observation-kind` **once** in the main loop (setting `:receipt` when `(or (not (string= ks "finite-system")) (bound-finite-system-p ob referenced-ids))` and `:model` otherwise), and **remove** the legacy post-lookup `model-sources` write (`src/harness.lisp:401-402`) so declaring `:history-suite` or `:finite-refinement` before `:finite-system` never triggers a false-positive collision. Because bound `:finite-system` and `:finite-refinement` share the 4-tuple shape `[contractDigest, subjectDigest, initial, transitions]`, forbidding source aliasing guarantees one blob can never discharge both obligations or cause `:model`/`:receipt` mode collisions.
4. **Closed receipt envelopes**: Both standalone `:binding :bound` and referenced `:finite-system` obligations register their `:observation-kind` as `:receipt` in `model-sources`, enforcing `receipt-event-shape!`, `receipt-payload-shape!`, canonical keyword source, no envelope/payload mixing, and at most one receipt event.
5. **Candidate shape and digest checks (hoisted once per harness)**:
   - At the top level of `validate-harness!`, if `:candidate` is present and not `axv:+nil+`, require `(axv:ax-map-p candidate)` (`:invalid`, exit `4`, preventing non-map values from silently degrading to `:missing-subject` on any v2 harness). Keep `:candidate` an open map for v1/v2 compatibility.
   - Whenever any obligation in the harness requires bound receipts (`bound-finite-system-p`, `:contract-review`, `:history-suite`, or `:finite-refinement`), validate `:candidate` digests once (hoisted out of the `:history-suite`/`:finite-refinement` branch so standalone `:finite-system :binding :bound` and `:contract-review` cannot skip it):
     - If `:source-digest` is present (including `axv:+nil+` from JSON `null`), validate `(axsys:digest! subject)`.
     - If `:contract-digest` is present (including `axv:+nil+`), validate `(axsys:digest! pin)` and require exact equality with `(axc:digest (canonical-contract-basis harness))`.

### Prelude helpers and explicit migration path (`stdlib/prelude.axl`, `src/axl.lisp`)

- `validate-blob-inputs`: shared internal helper in `stdlib/prelude.axl` called by both `bound-system-gate` and `reviewed-system` (`history-gate`, `refinement-gate`). Because `axiom.axl` always initializes `*inputs*` to `{}` (never `nil`, `src/axl.lisp:601-603`), short-circuit `(not (map? inputs))` before calling `(keys inputs)` and validate each supplied blob entry:
  ```clojure
  (defn validate-blob-inputs [caller inputs]
    (if (and (map? inputs)
             (every? string? (keys inputs))
             (every? (fn [v] (and (map? v) (string? (:text v))))
                     (vals inputs)))
        inputs
        (error (str caller " expects *inputs* map of string blob names to {:text ...} maps"))))
  ```
  This rejects `nil` (catching `(bound-system-gate id sys (get *inputs* "model"))` or `(history-gate id sys camp (get *inputs* "model"))` even at `axiom validate` time when no `--blob` flags are passed), single-blob maps `{:text "..." :sha256 "..."}`, non-maps (`"bogus"`, `[1 2]`, `false`, `42`), nil blob values (`{"model" nil}`, `{"subject" nil}`), and string-keyed maps with non-blob values fail-closed with `:invalid` (exit `4`).
- In `src/axl.lisp`, guard `keys` and `vals` with exact arity 1 (`(= (length a) 1)`) and `(or (axv:ax-nil-p x) (axv:ax-map-p x))`, preserving `(keys nil) -> []` / `(vals nil) -> []` compatibility while signaling `:invalid` (exit `4`) instead of `TYPE-ERROR` (exit `5`) on wrong arity or non-map arguments.
- `system-gate`: `(system-gate project-id system model-blob)` remains unchanged for legacy Spec 0015 replay (`[initial, transitions]`, `:specs [(defspec "system" "r1" :accepted)]`, effective `:binding :legacy`).
- `bound-system-gate`: `(bound-system-gate project-id system inputs)` provides a direct standalone migration path from `system-gate` without requiring a history campaign:
  - Calls `(validate-blob-inputs "bound-system-gate" inputs)`.
  - Emits `:specs [(defspec "system" "r1" :accepted)]`, `:tasks [(deftask "check-system" :spec "system" :scope #{"src/"} :obligations #{"behavior"})]`, `:obligations [(defobligation "behavior" :finite-system :binding :bound :system system :observation-kind :system/model)]`.
  - Sets `:candidate (if subject {:contract-digest :auto :source-digest (json-parse (:text subject))} nil)` where `subject` is `(get inputs "subject")`, so `axiom validate` succeeds when `*inputs*` is `{}` and rejects malformed `subject` JSON when supplied.
  - Emits `:events` containing `{:id "model" :type :observation-recorded :payload {:kind :system/model :rows [(json-parse (:text model))]}}` when `(get inputs "model")` is present, else `[]`.
- `reviewed-system` (`history-gate` and `refinement-gate`): calls `(validate-blob-inputs "reviewed-system" inputs)` and sets `:binding :bound` explicitly on the `"behavior"` `:finite-system` obligation. Because `:obligations` is part of `canonical-contract-basis`, this intentionally changes `contract/digest` on `pass.axl` and `refined.axl` and invalidates pre-0018 unbound review fixtures (`examples/history-checks/{review,refined-review}.json` are updated to the new digests; pre-0018 digests defer with `:stale-review`).

## Pure Evaluation Semantics (`src/system.lisp`, `src/histories.lisp`)

Move `digest!` and `single-receipt!` from `src/histories.lisp` into `src/system.lisp` (both files share `(in-package #:axiom.system)`). This ensures `src/system.lisp` compiles cleanly with zero forward-reference warnings (`build.lisp` and `test/test-helper.lisp` compile `system.lisp` before `histories.lisp`, and `test/system_reference.py` loads `system.lisp` standalone without `histories.lisp`).

Keep `(axsys:check system models &key contract subject bound)` backward-compatible for legacy 2-argument callers (`bound` defaults to `nil`).

When `bound` is true:
1. Validate the owner system (`validate-system! system`).
2. Validate direct-caller binding inputs:
   - `(digest! contract)` unconditionally (a bound check can never proceed with missing or malformed `contract`).
   - `(when subject (digest! subject))` (absent CL `nil` yields `"missing-subject"`; `axv:+nil+` or any malformed string fails closed as `:invalid`).
3. Validate the receipt wire format (`bound-model-receipt! models`) **before** checking staleness or subject presence:
   - Call `(axv:check-strict-data! models)`.
   - Require at most one receipt (`single-receipt!`).
   - If the receipt is a 2-element vector (`(and (axv:ax-vec-p receipt) (= (axv:ax-count receipt) 2))`), signal `:invalid` (exit `4`) with `:reason :legacy-model-receipt` and a clear migration message naming `[contract-digest subject-digest initial transitions]`.
   - Require a 4-tuple `[contractDigest, subjectDigest, initial, transitions]`.
   - Validate `digest!` on items 0 and 1, `label!` on item 2, vector length `<= +max-pairs+` on item 3, 4-tuple of `label!` strings per row, and no duplicate `(state, input)` keys.
   - Defer vocabulary membership (`in-domain!`) until after staleness checks so an outdated receipt from an older contract vocabulary defers cleanly (`:stale-contract`) rather than failing as `:invalid`, while structurally malformed or duplicate-row receipts still fail closed (`:invalid`).
4. Check staleness and missing inputs in the same order as `src/histories.lisp` and `src/refinement.lisp`:
   - `(null subject)` -> `"missing-subject"`
   - `(null receipt)` -> `"missing-model"`
   - `(not (axv:ax-equal contract (item receipt 0)))` -> `"stale-contract"`
   - `(not (axv:ax-equal subject (item receipt 1)))` -> `"stale-subject"`
5. If `stale` is non-nil:
   - Set `initial` to `nil` and `table` to an empty hash table (do **not** inspect outdated rows).
   - Report `:result :defer`, `:reason (axv:kw stale)`, `:initial axv:+nil+`, `:model-digest axv:+nil+`, `:reachable []` (empty vector), `:observed 0`, `:missing` = all declared `(state, input)` pairs, and omit `:counterexample`.
   - Pass `(or stale "missing-model")` as an optional `missing-reason` parameter to `simulate` (keeping existing 3-argument callers like `src/histories.lisp:110` compatible) so each requirement entry truthfully reports `:result :defer`, `:reason (axv:kw (or stale "missing-model"))`, `:steps []`, `:end nil`.
6. If current (both `contract` and `subject` match):
   - Validate `in-domain!` for `initial` and all transition rows (including unreachable states).
   - Run the existing `compare-tables`, `simulate` and `reachable` checks (concrete disagreement outranks missing rows; row order does not alter semantic report or `model-digest`).
7. Defensive verdict precedence:
   - `reason`: `(cond (stale stale) (bad-start "initial-mismatch") (mismatch "transition-mismatch") (failure "requirement-violated") ((null initial) "missing-model") ((not (axv:ax-empty-p missing)) "incomplete-coverage") (t "system-complete"))`
   - `result`: `(cond (counterexample "deny") ((or stale (not (axv:ax-empty-p missing))) "defer") (t "allow"))`
8. Report fields:
   - Always include `:binding` (`(axv:kw (if bound "bound" "legacy"))`).
   - When `bound` is true, also include `:contract-digest` (`contract`) and `:subject-digest` (`(or subject axv:+nil+)`), matching `:history-suite` and `:finite-refinement`.
   - In `evaluate-system-obligation` (`src/harness.lisp`), compute `contract` for all bound `:finite-system`, `:contract-review`, `:history-suite` and `:finite-refinement` obligations, call `(axsys:check system rows :contract contract :subject subject :bound bound-p)`, and preserve `:complete? false` -> `:incomplete-observation` demotion.

## Compatibility, Review Rendering, and Catalog

- **Legacy Spec 0015 example (`examples/system-completeness/`)**: `service.axl` (protected in `+kernel-paths+`), `architecture.py`, and `review.template.html` remain untouched as the legacy `:binding :legacy` Spec 0015 example (`missing-model` and `missing-transition` remain the only defer reasons produced by legacy mode). Adding `:binding :legacy` to the `:finite-system` report updates `decision/id` on legacy runs while preserving `contract/digest` and all verdicts (`allow` `0`, `deny` `2`, `defer` `3`).
- **`src/review.lisp` (`show-system`)**:
  - Escape `contract-digest` and `subject-digest` via `system-text`, guarding `(field report "subject-digest")` with `(when ...)` so `axv:+nil+` renders safely.
  - For `:binding :bound`: show contract digest, expected subject digest (when supplied), and note that the controller must authenticate the subject measurement and probe provenance. When `initial` is absent due to `:stale-contract`, `:stale-subject`, or `:missing-subject`, lead with `"**0 of ~A current transitions checked.** Required start ~A. No current bound model observation was used."` rather than claiming zero transitions were supplied; when `:missing-model` or current, preserve the supplied-transitions lead line.
  - For `:binding :legacy`: explicitly state that this is a legacy unbound model receipt with no contract or subject pin and document the migration target (`bound-system-gate` / `[contractDigest, subjectDigest, initial, transitions]`).
- **`lang-spec` & static purity (`src/harness.lisp`, `src/axl.lisp`, `test/spec-0004-github-test.lisp`)**:
  - `finite-obligation-shape!` publishes optional `:binding` in `lang-spec["schemas"]`.
  - Add `bound-system-gate` to `dsl-macros-catalog` and clarify 2-tuple legacy vs 4-tuple bound wire shapes in `system-gate`, `history-gate`, `refinement-gate`, and `obligation-kinds-catalog`.
  - Extend `spec0004-static-get-only-and-zero-socket-scans` in `test/spec-0004-github-test.lisp` to verify `AXIOM.SYSTEM` `:use`s only `COMMON-LISP` (checking the live package list AND reading `(defpackage #:axiom.system ...)` from `src/system.lisp`, where it is defined, rather than `src/packages.lisp`).
- **Example calibration & impacted tests**:
  - `examples/history-checks/run.py` emits `[contract_digest, subject, rows[0][0], rows]` for `model`.
  - `examples/history-checks/proof/calibrate.py` unpacks the 4-tuple `model` blob and asserts `[m_contract, m_subject] == [decision["contract/digest"], blob("subject")]`.
  - `test/test_history_checks.py:217` (`blobs["model"][0]`) and `test/test_finite_refinement.py:144` (`data["model"][0]`) re-pin the bound model contract digest alongside `review`/`runs`/`concrete` so those tests isolate `:draft` and `concrete-start-mismatch` cleanly.
  - `test/system_reference.py` adds `"binding": "legacy"` to its legacy oracle and adds differential checks for bound mode; wire `test/system_reference.py` into `scripts/check`.

## Controller Trust Boundary (What Axiom Cannot Establish Offline)

Offline receipt comparison establishes cryptographic consistency across `review`, `subject`, `model`, `runs` and `concrete` for one canonical contract digest and one subject digest. A trusted controller outside Axiom MUST independently authenticate and supply:

1. **Contract, prelude and evaluator provenance**: load the `.axl` contract, `stdlib/prelude.axl` and the pinned `axiom` binary from protected/reviewed revisions outside candidate control.
2. **Reviewer identity and review timing**: authenticate the reviewer named in `review` (`[reviewer, contractDigest]`) and enforce that review occurred before implementation dispatch.
3. **Independent target measurement (`subject`)**: hash the exact tested build artifacts and execution configuration outside candidate control and pass `subject` directly to Axiom.
4. **Isolated probe execution and receipt stamping**: execute the visible-table, history, control and concrete-step probes against that measured build (and separate fault-injected builds for named controls), stamp `[contractDigest, subjectDigest, ...]` from controller-owned values, and keep receipts unmodifiable by the candidate.
5. **Proof boundary**: the finite-system and finite-refinement implications remain scoped strictly to the reported deterministic finite machine. Applying them to deployed software still requires faithful state capture, atomic terminating steps and complete input dispatch; they make no liveness, concurrency or unmodeled-effect claims.

## Design review decisions

Spec 0018 and its `.axl` models were initially authored by **Gemini Neon Extra High** (including two self-audit rounds), then independently reviewed by a distinct frontier model (**Gemini Carbon High**) under the updated Independent Frontier Model Review Gate (no Claude review was performed):

- **Author self-audit Rounds 1–2 (Gemini Neon Extra High — C1–C3, H1–H6, M1–M5, L1–L3, R2-H1–H2, R2-M1–M4, R2-L1–L2)**:
  - Unique `:observation-kind` across system/receipt obligations (C1), removal of late `model-sources` write at `src/harness.lisp:401-402` (R2-H1), explicit `:candidate` map-or-nil check (C2), and moving `digest!` and `single-receipt!` to `src/system.lisp` (C3).
  - Order-independent `bound-finite-system-p` with `(axv:ax-str-p ref)` guard (H1, R2-M1), unambiguous stale report fields & per-requirement stale reasons (H2), direct-caller `check-strict-data!`/`digest!` guards (H3), and `bound-system-gate` exact shape (H4).
  - `:candidate {:contract-digest :auto}` in `.axl` (R2-H2), non-vacuous Horn-goal anchoring (H5), `[:not= ?verdict :defer]` leak rules (H6), live + `src/system.lisp` `defpackage` purity scan (R2-M3), re-pinning `model[0]` in existing tests (R2-M4), and wiring `test/system_reference.py` into `scripts/check` (R2-L1).
- **Independent distinct-model review (Gemini Carbon High — Findings 1–8)**:
  - **Finding 1 & 2**: Added fail-closed current-receipt consistency rules (`:current-receipt-inconsistency`), valid-build multi-obligation (`:model`/`:runs`/`:concrete`) + distinct `decision/id` anchoring, catch-all unknown-tag leak rules for `:migration-eval` and `:envelope-eval`, and conflict rules across all case types in `.axl`.
  - **Finding 3**: Specified exact arity-1 and `(or (axv:ax-nil-p x) (axv:ax-map-p x))` guard on `keys`/`vals` in `src/axl.lisp` to preserve `(keys nil) -> []` / `(vals nil) -> []` while rejecting 0-arg, multi-arg, and non-map calls as `:invalid` (exit `4`).
  - **Finding 4 (tightened in PR #63 review)**: Added shared `validate-blob-inputs` helper in `stdlib/prelude.axl` used by both `bound-system-gate` and `reviewed-system` (`history-gate`, `refinement-gate`), verifying every supplied blob value is a `{:text string}` map (rejecting `{"model" nil}` / `{"subject" nil}` fail-closed with exit `4`).
  - **Finding 5**: Hoisted non-nil `:candidate` map check to top-level `validate-harness!` and ran `:source-digest`/`:contract-digest` validation once whenever any bound/review/history/refinement obligation is present.
  - **Finding 6**: Modeled `:contract-review` with its true `(reviewer, contract-digest)` schema (`:review-case`/`:review-eval`), flagged self-equal `swap-case`/`stale-contract-case` facts, and added the 5 remaining `acceptance.md` cases (row-order invariance, reordered obligations, oversized stale rows, non-string `:model`, null candidate digests) to `.axl`.
  - **Finding 7 & 8**: Documented v2 `:evidence-recorded` optional `:contract-digest` kernel semantics accurately, clarified `show-system` stale-receipt wording in `src/review.lisp`, and noted both lines 83 and 92–93 of `examples/history-checks/README.md` for `T4`.
