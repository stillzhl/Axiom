# 0011 — Local verification

On 2026-12-23 the implementing agent tested the changes against
`73bc93e1f3a492aad00567d8ddcef0ce5a18e3c5` (v0.2.0) on Debian Linux x86-64
with SBCL 2.5.2, Python 3.12.14 and pytest 9.2.0.

- `./scripts/check` exited 0 before and after implementation. The latter
  run passed all 44 Common Lisp suites (1,315 assertions), the existing
  10-scenario benchmark and the seven new offline tests in
  [test_pytest_guard.py](../../test/test_pytest_guard.py).
- `./examples/pytest-retention/run-demo.sh` exited 0 with both the source CLI
  and the Linux x86-64 release installed with `scripts/install.sh --version
  v0.2.0`. The two different selections each gave pytest exit 0 with two
  passes. Axiom reported one of two retained, named `test_cross_tenant` and
  exited 2. The full suite gave three pytest passes and Axiom exit 0.
- Separate synthetic runs with a parameterized pytest suite and the release
  binary gave the following results. The expected failure used pytest's
  non-strict xfail marker and was reported as skipped in JUnit.

| Candidate | pytest exit | Axiom exit | Baseline passes retained |
| --- | ---: | ---: | ---: |
| Same report | 0 | 0 | 4/4 |
| Newly skipped | 0 | 2 | 3/4 |
| Newly expected failure | 0 | 2 | 3/4 |
| Assertion failure | 1 | 2 | 3/4 |
| Fixture setup error | 1 | 2 | 3/4 |

`git diff --cached --check` and shell syntax checks passed. The adapter tests
run from `scripts/check` when Python 3 is present. Generating the demo reports
requires pytest and is separate from that offline suite.

These are local, synthetic results. No independent review, consumer holdout,
platform parity or M6 completion is claimed. The comparison cannot authenticate
the input reports or detect weakened assertions under unchanged identifiers.
