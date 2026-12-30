# 0016 — Local verification

Development checks on Axiom `e6f2a30`. Tested with SBCL 2.5.2, Python 3 and Z3 4.13.3.
No human approval, hosted CI result or production deployment is claimed.

## Local checks

- `./scripts/check` passed 86 Common Lisp tests with 2,142 assertions,
  ten benchmark cases, seven retention tests, all 31 formal mutation
  probes and live Z3 checks. The project DSL, finite system and architecture
  suites passed 12, 13 and five tests respectively.
- `python3 -I test/test_history_checks.py` passed 13 tests, also included
  in the full check. Cases cover the review dependency, changes to reviewed
  inputs, a draft that stays blocked, correct and faulty probes, stale
  subjects, missing twins, contradictory requirements, confused observation
  sources, renderer escaping, maximum plan size and CLI agreement.
- The fare reader returned allow for the healthy subject and denial for
  both the faulty subject and the surviving control. All three passed the
  four finite table checks. Their histories first differed at tap four.
  JSON, Markdown and the agent verdict referred to the same decision in
  each mode.

## Independent review

The requested GPT-6.3 reviewer (`gpt-6.3-astra`) reviewed the design
before coding and the implementation after the first build. It found that
mixed event envelopes could hide an incomplete observation and that different
keyword identities could name the same source. These cases now return
invalid. The review also led to strict ID validation, consistent treatment
of optional digest fields and a check against conflicting candidate pins.

On the revised local CLI the reviewer reported 89 mathematical checks,
141 evidence and validation cases and 34 additional composition cases.
Fourteen input domains agreed with a separate Python enumerator. The
review accepted the 2,048-step boundary and rejected a 2,049-step plan.
These were finite checks on a prebuilt local CLI. The implementing team ran
the full suite separately. No remaining blocker was found for this increment.

## Limits

A trusted controller still owns reviewer identity, ordering, isolation,
binary provenance and actual fault injection. The legacy table blob has
no subject identity of its own. Passing bounded observations leaves any
universal runtime refinement, concurrency and liveness claims open.
