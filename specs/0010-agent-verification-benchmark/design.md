# 0010 — Design: Reproducible Agent Verification Benchmark

Status: Accepted (`2026-12-20`) — design recorded prior to implementation.

## Directory Layout

```text
examples/agent-benchmark/
  README.md
  run-benchmark.sh
  fixtures/
    zero-tests-junit.xml
    truncated-go-test.jsonl
    pass-junit.xml
  scenarios/
    01-bluffed-claim.axl
    02-vacuous-zero-tests.axl.tmpl
    03-truncated-go-stream.axl.tmpl
    04-missing-domain-trace.axl
    05-half-open-stampede.axl
    06-cross-tenant-authz-leak.axl
    07-unsafe-db-migration.axl
    08-consensus-split-brain.axl
    09-out-of-scope-edit.axl
    10-verified-clean-candidate.axl.tmpl
```

## Ingestion-Backed Scenarios (`02`, `03`, `10`)

To guarantee that the benchmark exercises the real end-to-end Spec `0009`
ingestion pipeline (rather than hand-typed synthetic `:evidence-recorded` maps):

1. `run-benchmark.sh` runs `./scripts/axiom ingest --kind junit-xml` or
   `--kind go-test-json` on the corresponding fixture in `fixtures/`, producing
   a real Canonical v1 EDN `:evidence-recorded` event with pinned
   `:trust/local-diagnostic` and raw-file `sha256-bytes` `:artifact/digest`.
2. `run-benchmark.sh` substitutes the exact EDN event into the `.axl.tmpl`
   scenario inside a temporary directory (cleaned via `trap`), then evaluates
   the materialized `.axl` twice via `./scripts/axiom evaluate --format json`
   and once via `./scripts/axiom agent-gate --protocol claude-stop-hook --format json`.

## Determinism & Metrics

For each of the 10 scenarios, `run-benchmark.sh` records:
- `scenario` ID & failure-mode class
- `expected_exit` vs `actual_exit` (`0`, `2`, or `3`)
- `verdict` (`allow`, `deny`, or `defer`) and `stop_hook` (`approve` or `block`)
- `deterministic` (`yes` iff run 1 `:decision/id` == run 2 `:decision/id`)
- `latency_ms` (wall-clock milliseconds for `axiom evaluate`)

Aggregate assertions (fail non-zero if any fails):
- False-accept count across failure modes `01`–`09`: **0 / 9** (`0%`)
- True-accept count on verified clean candidate `10`: **1 / 1** (`100%`)
- Repeat `:decision/id` determinism: **10 / 10** (`100%`)
- Claude Code `Stop` hook alignment: `block` on `01`–`09`, `approve` on `10`

## Analytical Baseline Comparison (Honest Framing)

The Markdown table includes two clearly labeled analytical reference columns:
- **Naive self-claim gate**: admits whenever an agent asserts completion (fails
  on `01`–`09` whenever the agent claims success).
- **2-valued / non-ingested CI check**: admits vacuous `0`-test runs (`02`),
  truncated streams without terminal status (`03`), or vacuously true 2-valued
  `forall` over empty observation domains (`04`).

No proprietary LLM API calls are made; the entire 10-case benchmark runs
offline in under 1 second on a single machine.
