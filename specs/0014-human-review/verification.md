# 0014 — Local verification

Linux with SBCL 2.5.2.debian and Z3 4.13.3.

- `./scripts/check` passed with live Z3. The run included 86 Common Lisp
  tests (2,093 assertions), seven pytest guard tests, 12 project DSL and
  review tests, all 31 mutation probes and all ten benchmark cases.
- With Z3 off `PATH`, seven project tests passed and five live solver tests
  were skipped. The Markdown preview showed the claims as unchecked.
- Ran the [walkthrough](../../examples/project-dsl/README.md). Validation
  succeeded, missing evidence deferred, the faulty pool returned a failed
  row and the corrected implementation received an agent gate approval.
- Compared six Markdown runs to their JSON reports. All decision IDs,
  contract digests and available solver phase digests matched. Both healthy
  examples allowed. The unsafe guard failed its proof. Starting a third
  worker or decrementing on success failed the observation check even with
  the model proved. No observations or solver yielded a deferral.
- The CLI tests cover a vacuous premise, unreachable witness, deliberately
  false control, edited guarantee, malformed input, missing solver pin,
  version mismatch and Markdown escaping. `git diff --check` passed.

These checks validate formatting and consistency with the evaluator.
Independent checking of solver certificates is outside this change.
