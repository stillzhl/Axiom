# 0011 — Acceptance gates

- [x] A green candidate replacing a passing test is denied. Cover skips,
  failures, errors, empty runs, all-skipped runs and a broken baseline.
  Identical or extended green suites pass and repeat decisions match.
- [x] Missing, invalid, inconsistent, duplicate, truncated, unsafe and oversized
  inputs fail closed. An unavailable or malfunctioning binary cannot approve.
  Diagnostics are bounded and JSON excludes raw report strings.
- [x] Exercise the adapter on actual pytest output and the v0.2.0 release.
  Document the case where both pytest runs exit zero but Axiom exits two.
- [x] Run `./scripts/check` including offline adapter tests, and check whitespace.
  Preserve the existing kernel, benchmark semantics and MIT license.
