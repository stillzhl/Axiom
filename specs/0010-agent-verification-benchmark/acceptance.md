# 0010 — Acceptance Gates

## Spec acceptance (met 2026-12-20)

- [x] `requirements.md`, `design.md`, `tasks.md`, `acceptance.md`, and
  `verification.md` authored and internally consistent before code/fixture edits.
- [x] Zero kernel modifications required (`src/`, `stdlib/`, `build.lisp`,
  `resources/` untouched).
- [x] Consumer neutrality and honest analytical baseline framing explicitly
  specified.

## Implementation acceptance (`T1`–`T2`)

- [x] **G1 — Complete 10-Scenario Benchmark Execution**:
  `./examples/agent-benchmark/run-benchmark.sh` exits `0` offline with zero
  network calls, verifying `0/9` false accepts (`01`–`09`), `1/1` true accept
  (`10`), `10/10` identical repeat `:decision/id` digests, and `10/10`
  `agent-gate --protocol claude-stop-hook` alignment (`block` on `01`–`09`,
  `approve` on `10`).
- [x] **G2 — Full `./scripts/check` & CI Integration**:
  `./scripts/check` invokes `./examples/agent-benchmark/run-benchmark.sh` and
  exits `0` across all `0001`–`0010` checks on `ubuntu-24.04`, and
  `verify-macos` (`macos-15`) passes on PR #52 CI (runs `50586290157` /
  `50586294484`).
- [x] **G3 — Hygiene & Honesty**:
  Zero files modified under `src/`, `stdlib/`, `build.lisp`, or `LICENSE`;
  `git diff --check` exits `0`; consumer-neutral scan clean; `M0`/`M6` not
  falsely marked `Verified`.
