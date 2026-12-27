# 0013 — Acceptance checks

1. All six templates validate, are discoverable and defer without evidence.
2. Generated transition checks depend only on the project model. Adding a
   third operation extends the proof suite and the required observation set.
3. Missing rows defer, a wrong result denies, and malformed or duplicate rows
   are invalid. A live pinned solver with complete, correct observations
   permits the modeled task. An unpinned solver cannot approve it.
4. A weakened guard produces a proof counterexample. A disabled operation
   fails its witness. Verify the stop decision and the CLI exit codes.
5. Run `./scripts/check`, the documented probe and `git diff --check`.
   Record which checks used a live solver.
