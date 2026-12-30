# 0017 — Local verification

Tested on top of the 0016 history and review changes, based on Axiom
`e6f2a30`. These results concern the proposed increment. Human approval
and production adoption remain separate.

## Reproduce the decision

Run `python3 -I examples/history-checks/run.py` with the flags below. Add
`--format markdown` to inspect the shortest failure, states and mapping.

| Flags | History plan | Refinement | Gate |
| --- | --- | --- | --- |
| `--late` | 9 runs, 21 steps pass | Absent | Allow (0) |
| `--refine --late` | Same plan passes | 10 observed steps, failure on tap five | Deny (2) |
| `--refine` | Same plan passes | 10 matching steps from five reachable states | Allow (0) |

Both refined examples passed the review fixture, four abstract table
checks and named fault control. The late fault returned `admitted` at
`spent3` when `rejected` was required. Both successors project to `spent`.
The Markdown walkthrough and the generated late-fault report parsed with
Mermaid, including the step-by-step failure diagram.

## Local checks

- `./scripts/check` passed with SBCL 2.5.2, Python 3.12 and Z3 4.13.3.
  The suite included 86 Common Lisp tests with 2,158 assertions, ten
  benchmark scenarios, 31 formal mutation controls, live Z3 checks,
  seven retention tests, 12 project DSL checks, 13 system checks, five
  architecture checks, 13 history checks and 11 refinement tests.
- `python3 -I test/refinement_reference.py` independently enumerated
  words through the number of concrete states for 1,527 small machines.
  It agreed on reachable states, missing transitions, counts, shortest
  witnesses and decisions (39 allow, 201 defer, 1,287 deny). The cases
  include every partial two-state table for two fixed model/projection
  pairs and selected four-state mutations.
- `python3 -I examples/history-checks/proof/calibrate.py` ran separately
  with Lean 4.8.0 and warnings treated as errors. All seven declarations
  in [the audit](../../examples/history-checks/proof/Audit.lean) reported
  no axiom dependencies. The example's starts, projection, declared and
  observed tables, and shortest failing path agreed with Lean.

## Independent review

GPT-6.3 (`gpt-6.3-astra`) reviewed the design and implementation and
reported 622 local CLI checks. A separate reproduction exposed a custom
harness in which one of two required reviews had no predecessor. The gate
deferred, but the planner could offer the implementation task early. The
validator now requires a dependency covering each required review. The
reviewer reported 54 passing follow-up checks, including the original
bypass, separate review tasks, stale approvals and missing dependencies.
The regression and the 4,096-pair boundary are in the CLI suite.

## Scope

[The theorem](../../examples/history-checks/proof/Refinement.lean) derives
agreement for every finite word from matching starts and agreement at
every reachable step. It does not verify the Lisp implementation, state
capture, Python code, producer identity, concurrency or liveness. The
controller must protect the review and independently bind all observations
to the measured build. In particular, the legacy `model` blob carries no
subject identity. The supplied approvals are synthetic fixtures.
