# 0012 — Verification Log

## Pre-Implementation `.axl` Review Gate

- All three synthetic meta-harness models in `examples/formal-meta-capabilities/` (`01-bootstrap-defer.axl`, `02-adversarial-counterexamples-deny.axl`, `03-verified-target-allow.axl`) were validated and evaluated before Lisp implementation began.
- Reviewed and approved by `axl-reviewer` pinned to `claude-opus-5-5-high` (recorded in swarm status and board post `#8`):
  - `01-bootstrap-defer.axl`: validate `0`, evaluate `3` (`:defer`), `next` eligible = `["T1-logic-grounded-builtins"]`, 1 quarantined claim.
  - `02-adversarial-counterexamples-deny.axl`: evaluate `2` (`:deny`), 7 counterexamples, all 24 non-goal rules verified fired via `axiom query`.
  - `03-verified-target-allow.axl`: evaluate `0` (`:allow`), `agent-gate` `"approve"`, 1 quarantined claim.
  - 24/24 `.axl` event-only mutation probes blocked with exit `2` during pre-implementation review.

## Implemented Modules & Integration

- `src/packages.lisp`: Added `#:axiom.relation` (`:use #:cl`), `#:axiom.smt` (`:use #:cl`), and `#:axiom.adapters.z3` (`:use #:cl`), plus `#:*max-step-budget*` export on `#:axiom.axl`.
- `src/logic.lisp`: Grounded `[:is ?out expr]` (`:+`, `:-` unary/n-ary, `:*`, truncating `:quot`/`:rem`, `:abs`, `:min`, `:max`, `:count`), `:subset?`, and `:majority` with K3 `:unknown` propagation and fail-closed `axv:invalid!` on division/remainder by zero and `int64` overflow/underflow.
- `src/relation.lisp`: Pure finite Cartesian relation-table engine (`+max-cases+` = `4096`), canonical UTF-16 row/column sorting, upfront `observed > expected` rejection, duplicate-tuple/out-of-domain rejection, and `:deny` > `:defer` > `:allow` precedence.
- `src/smt.lisp`: Pure SMT-LIB2 compiler and bounded S-expression response/model parser, full sort/operator matrix (no implicit `:int`/`:real` coercion), size caps, scope-safe DAG subterm sharing, lexical `let` shadowing mangling, two-step `(check-sat)` / `(get-model)` / `(get-info :reason-unknown)` protocol, authoritative decision table & suite precedence (`:deny` 2 > `:operational` 5 > `:defer` 3 > `:allow` 0), suite evaluator, and offline digest-bound evidence verifier (`verify-proof-evidence`).
- `src/adapters/z3.lisp`: Explicit bounded Z3 subprocess runner exclusively through `axproc:run-bounded-program`, private temp file cleanup in `unwind-protect`, exact `X.Y.Z` version pinning, strict UTF-8 decoding, and two-step followup execution detecting second-run status disagreement (`:nondeterministic-solver`).
- `src/axl.lisp` & `stdlib/prelude.axl`: Configurable `*max-step-budget*` / `:max-steps`, pure `json-parse` (4 MiB byte cap, nesting depth cap `64`; note strict EDN output cap `axv:+max-depth+` remains `32`), pure `sha256-text`, `*inputs*` immutable map binding, and prelude helpers (`defrelation`, `defproof`, `defwitness`, `defmutant`, `defformal-suite`).
- `src/harness.lisp`: `:relation-table` and `:formal-proof` obligation kinds (live `:solve-fn` requiring CLI `z3-version` pin + offline digest-bound evidence path), M3 rule-head spoofing rejection in `collect-replay-state` (enforced on both `:observation-recorded` and top-level `:facts` with zero regressions across all existing examples/tests/benchmarks), `:operational` propagation (exit `5`, precedence `:deny` > `:operational` > `:defer` > `:allow`), per-phase `:script-digest` / `:blob-digests` / `:z3-version` inclusion in `decision/id` basis when present, and updated `lang-spec-value`.
- `src/cli.lisp`: `axiom prove`, `axiom check-relation`, repeated `--blob name=path` (duplicate/malformed/>4 MiB -> exit `4`, missing/unreadable -> exit `5`), `--z3`, `--require-z3-version`, `--timeout-ms`, `--max-steps` on `prove`, `evaluate`, and `agent-gate`.
- `build.lisp`, `test/test-helper.lisp`, `scripts/check-ledger-helper.lisp`, `test/run-tests.lisp`: Wired `src/relation.lisp`, `src/smt.lisp`, `src/adapters/z3.lisp`, and all 5 `test/spec-0012-*.lisp` suites.
- `test/spec-0004-github-test.lisp`: Extended static purity scans to include `relation.lisp` and `smt.lisp` (forbidding `with-open-file`, `(open `, `probe-file`, `delete-file`, `(load `, `uiop:`, `sb-ext:`, `intern`, unguarded `read-from-string`, and asserting `defpackage` `:use (:cl)` only in both `src/packages.lisp` and live image).
- `scripts/check`: Added consumer-neutral Spec 0012 gates (examples `01`/`02`/`03`, `next`, `agent-gate`, 31 event-only M1/M2/M3/M5 mutation probes, `axiom check-relation` `0`/`3`/`2`/`4`, and live Z3 `axiom prove` when `AXIOM_Z3_BIN` or `z3` on `PATH` is present).

## Automated Verification Results

Command: `AXIOM_Z3_BIN=<path-to-z3-4.13.3> ./scripts/check` (exit `0`, SBCL `2.2.9.debian`, live Z3 `4.13.3`):

- Native image compilation (`build.lisp`) and test compilation (`test/test-helper.lisp`): 0 warnings, 0 errors.
- Full Common Lisp test suite (`test/run-tests.lisp`, Specs `0001`–`0012`):
  - `CL Test Summary: 84 passed, 0 failed (1990 assertions)`
  - Includes all `spec-0012-logic-test.lisp` (5 tests), `spec-0012-relation-test.lisp` (8 tests), `spec-0012-smt-test.lisp` (13 tests), `spec-0012-z3-test.lisp` (7 tests, including live Z3 smoke), and `spec-0012-integration-test.lisp` (7 tests).
- Existing Spec `0001`–`0011` gates: all passed with zero regressions (including pinned Spec `0001` `decision/id` `sha256:070bc167500b6b1300e3c15022b845b8b5ed2926bd9d4de3e8d70d4670ef50a2`, 5-stage circuit-breaker showcase, 10-scenario agent verification benchmark `0/9` false accepts / `1/1` true accept / `10/10` deterministic, and `7` Python pytest-guard tests).
- Spec `0012` CLI & meta-harness gates:
  - `0012 evaluate 01-bootstrap-defer.axl: exit 3 (expected)` (`eligible == ["T1-logic-grounded-builtins"]`)
  - `0012 evaluate 02-adversarial-counterexamples-deny.axl: exit 2 (expected)`
  - `0012 evaluate 03-verified-target-allow.axl: exit 0 (expected)` (`agent-gate` `"decision": "approve"`)
  - `0012 mutation probes: 31/31 passed (event-only)`:
    - 11 M1 probes: exit `2`
    - 6 M2 deleted-check probes + 1 empty `:core/purity-scan` + 5 omitted core-module probes: exit `2`
    - 2 M3 rule-head spoofing probes (`run-1`, `run-2` injected into `:observation-recorded`): exit `4`
    - 6 M5 undeclared orphan check probes: exit `2`
  - `0012 check-relation allow: exit 0 (expected)`
  - `0012 check-relation defer: exit 3 (expected)`
  - `0012 check-relation deny: exit 2 (expected)`
  - `0012 check-relation invalid: exit 4 (expected)`
  - `0012 live Z3 (4.13.3): allow=0, deny=2, version-mismatch=5, blob+json-parse+sha256-text=0`

## Hygiene & Purity Scans

- `rg -in 'with-open-file|\(open |probe-file|delete-file|\(load |uiop:|sb-ext:|intern|read-from-string' src/relation.lisp src/smt.lisp src/logic.lisp src/axl.lisp src/harness.lisp`: 0 matches.
- `rg -i` scan for consumer-specific repository/protocol identifiers across `src stdlib test scripts specs/0012-formal-proofs-and-relations examples/formal-meta-capabilities`: 0 matches. *(Note: the live Z3 binary path was passed only via the `AXIOM_Z3_BIN` environment variable at invocation time; no solver path is hardcoded in repository files.)*
- `git diff --check`: clean (exit `0`).

## README worker limit example

Running the [README proof](../../README.md#what-symbolic-ai-can-guarantee-beyond-tests)
with Z3 4.13.3 returned `counterexample-found` (exit `2`) for `active <= limit`.
The solver found `active = 1`, `limit = 1`, `next = 2`. Changing only the
`can-start` guard to `active < limit` returned `proved` (exit `0`) for the
same property under the single atomic update assumption.
