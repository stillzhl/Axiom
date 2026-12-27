# 0013 — Local verification

Tested with SBCL 2.5.2.debian and Z3 4.13.3 on Linux.

- `./scripts/check` exited 0 with the live solver enabled. All six templates
  validated and appeared in `lang-spec`. The 86 Common Lisp tests passed
  (2,093 assertions), as did 7 pytest guard tests, 7 project DSL tests, the
  existing 10-scenario benchmark and 31 mutation probes.
- `python3 -I test/test_project_dsl.py -v` with Z3 absent passed four tests
  and explicitly skipped three solver-dependent tests.
- Ran the [walkthrough](../../examples/project-dsl/README.md) from the source
  checkout. The faulty implementation returned exit 2 with a `start` witness
  of 2 active, limit 2, next 3. The corrected implementation and pinned proof
  produced `approve` (0). Omitting the rows produced `block` (3).
- Adding `pair` expanded the suite from four to six declarations and increased
  the required rows from six to nine. Six observations deferred. Nine matching
  observations allowed the task. Weakening the guard produced a counterexample.
  Disabling it caused `unreachable-witness`.
- The retry model rejected a decrement from 2 to 1 on success and accepted a
  reset to zero. Both inputs satisfied the numeric bounds.
- `git diff --check` passed. This record covers local checks only.
