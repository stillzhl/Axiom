# 0015 — Local verification

Linux with SBCL 2.5.2.debian, Python 3 and Z3 4.13.3. This records local
development checks. No independent approval or production use is claimed.

## Evaluator and CLI

- `./scripts/check` passed. It ran 86 Common Lisp tests with 2,126
  assertions, the ten agent benchmark cases, the pytest retention guard,
  all 31 formal mutation probes, live Z3 checks, 12 earlier DSL tests,
  13 finite system tests and five architecture tests.
- `python3 -I test/system_reference.py` compared the pure checker with a
  separate Python procedure on 68,544 cases. The Cartesian product had
  16 reference tables, 51 candidates including absent and partial models,
  14 output words of lengths one through three, two requirement kinds
  and three choices of final-state constraint. All results agreed, with
  672 allows, 63,024 denials and 4,848 deferrals. This covers two states,
  one input, two replies and one requirement per case. It also checks
  digest stability. An additional local set of 53 boundary cases passed.
- Recomputed the example decisions with both `agent-gate` and `evaluate`.
  The good candidate allowed (0), refusal to promote denied (2), and no
  model deferred (3). Decision IDs agreed with the Markdown reports.
  The tests check invalid input (4), unreachable rules, ambiguity,
  incomplete observations, composition with a test obligation,
  untrusted assertions, wrong sources, trace endpoints and escaped labels.

## Reviewer and agent views

- Parsed the Markdown state and sequence diagrams for the three decisions
  with Mermaid. Only actual candidate steps enter the sequence diagrams.
- Verified the offline design and comparison pages with headless Chromium
  at viewport widths 1,240, 390 and 320 pixels. Checked the C4 views, trace
  selection, rule and source details, candidate switching, incomplete paths,
  absence of horizontal page overflow and absence of network requests.
- The broken candidate stops both handover simulations at step three.
  The required trace fails. The forbidden trace passes for that exact word.
  The map associates promotion with the recovery controller and both
  requirement IDs. The corrected candidate rules out the forbidden trace
  at the old owner's write. Maps with missing, conflicting or stale
  references fail the projection. No source is needed to review a system
  without a candidate.

## Scope

The diagram and source index remain advisory. A project must establish
that its dispatcher, state abstraction, model producer and runtime effects
match the declaration. These checks do not certify the Lisp implementation
of the checker or establish that a real system has no omitted behaviors.

The optional `python3 -I examples/system-completeness/proof/calibrate.py`
check passed using Lean 4.8.0. The exported five owner assignments, 20
declarations, two candidate tables and three requirements matched the
Axiom example. The proof assumes dispatch implements the ownership function.
This comparison does not verify a translator or a real dispatcher.
