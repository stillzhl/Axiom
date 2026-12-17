# Circuit Breaker Meta-Harness Showcase (`examples/circuit-breaker/`)

This directory demonstrates how a coding agent uses **Axiom**'s Java-free Common
Lisp native runtime (`./scripts/axiom`) and `.axl` symbolic meta-harness DSL to
specify, plan, debug, verify, and supervise the development of a concurrency-safe
**circuit breaker** state machine (`CLOSED` -> `OPEN` -> `HALF_OPEN`).

## Quick Start

Run the self-contained 5-stage walkthrough (no JVM or network required):

```sh
./examples/circuit-breaker/run-walkthrough.sh
```

## Files in This Showcase

| File | Role in the Development Loop |
| --- | --- |
| [`01-bootstrap-defer.axl`](01-bootstrap-defer.axl) | Defines the project-specific `defcb-harness` `.axl` macro, 3-task DAG (`t-1-state-machine` -> `t-2-half-open-guard` -> `t-3-fault-campaign`), $K_3$ rules, and 4 `:forall` invariants. Only a raw `:claim-asserted` exists -> agent claim is quarantined and `evaluate` exits `3` (`:defer`) while `next` unlocks `"t-1-state-machine"`. |
| [`02-buggy-half-open-deny.axl`](02-buggy-half-open-deny.axl) | Feeds trace facts captured from a buggy `HALF_OPEN` implementation (`max_half_open_probes` stampede of `3 > 1` on `"win-2"` and failed probe `"ptx-2"` staying `:half-open` instead of re-tripping to `:open`). `"t-1-state-machine"` passes, while `"t-2-half-open-guard"` is blocked with exit `2` (`:deny`) and concrete proof trees queryable via `axiom query`. |
| [`03-verified-allow.axl`](03-verified-allow.axl) | Supplies verified single-flight trace facts (`1 <= 1`, failed probe -> `:open`), 250-seed simulation evidence, 120-seed randomized property evidence, and both `deffault-matrix` fault campaigns (`:timeout-burst`, `:intermittent-503`). Evaluates to exit `0` (`:allow`) while still quarantining untrusted `:claim-asserted` events. |
| [`04-v1-lowered-allow.axl`](04-v1-lowered-allow.axl) | Uses `(lower-v1-scenario ...)` to lower circuit-breaker evidence into a Spec-0001 v1 scenario EDN verifiable by both `./scripts/axiom evaluate` and `./scripts/clj -m axiom.cli evaluate`. |
| [`src/circuit_breaker.py`](src/circuit_breaker.py) | Dependency-free Python 3.12 `CircuitBreaker` reference implementation, trace exporter (`--emit-facts verified\|buggy`), and self-test suite (`--self-test`: unit, 250-seed simulation, 120-seed property checks, and 2 fault campaigns). |
| [`run-walkthrough.sh`](run-walkthrough.sh) | Executes all five stages sequentially, including Spec-0006 `axiom run-task --adapter process` supervising a real subprocess writing `src/circuit_breaker.py` inside an isolated worktree and running its pinned `--self-test` recipe. |

## How a Coding Agent Uses This Pattern on Any Project

1. **Author a project macro in `.axl`**: Wrap `(defharness ...)` in a domain macro
   such as `defcb-harness` parameterizing timing thresholds, concurrency bounds,
   and `deffault-matrix` failure dimensions.
2. **Plan work from `next` / `status`**: Depend on verified specs (`deftask` DAG)
   so downstream fault campaigns cannot launch before core state invariants hold.
3. **Never trust self-claims; log real traces**: Unverified `:claim-asserted`
   events remain in `:quarantined-claims`; only `:observation-recorded` facts
   and digested `:evidence-recorded` events discharge obligations.
4. **Query symbolic counterexamples**: When `evaluate` returns exit `2` (`:deny`),
   run `axiom query --goal '[:half-open-stampede ?win]' --format json` (or inspect
   `:counterexamples`) to obtain exact bindings and derivation trees for the fix.
5. **Supervise execution**: Run worker edits under `axiom run-task --adapter process`
   so worktree scopes, byte-for-byte `:action/content-digest` checks, and pinned
   verification recipes gate completion.
