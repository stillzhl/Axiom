# 0010 — Tasks

Status: Verified (`2026-12-20`) — `T0`–`T2` complete and verified on Ubuntu and macOS CI.

- [x] **T0 — Author Spec 0010 (`requirements.md`, `design.md`, `tasks.md`, `acceptance.md`, `verification.md`) to Accepted**:
  Recorded requirements, benchmark design, acceptance gates, and honesty
  boundaries prior to implementation.
- [x] **T1 — Author 10-Scenario Synthetic Benchmark Corpus & Runner (`examples/agent-benchmark/`)**:
  Created `fixtures/`, `scenarios/` (`01`–`10`), `run-benchmark.sh`, and
  `README.md` exercising live `ingest`, dual `evaluate` determinism, and
  `agent-gate --protocol claude-stop-hook` alignment (`0/9` false accepts,
  `1/1` true accept, `10/10` deterministic).
- [x] **T2 — Wire Benchmark into `scripts/check` & Update Public Documentation**:
  Wired `./examples/agent-benchmark/run-benchmark.sh >/dev/null` into
  `scripts/check`, updated `README.md`, `CHANGELOG.md` (`v0.2.0`), and
  `docs/roadmap.md`, and recorded observed results in `verification.md`.
