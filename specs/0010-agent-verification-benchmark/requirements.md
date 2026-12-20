# 0010 — Reproducible Agent Verification Benchmark

Status: Implemented (`2026-12-20`) — `T1`–`T2` implemented and locally verified
via `./scripts/check`; awaiting PR #52 CI confirmation on `ubuntu-24.04` and
`macos-15`. See [acceptance.md](acceptance.md) and [verification.md](verification.md).

Authority: The repository owner's `2026-12-19` instruction (`"/swarm on the
operation of this repo as you suggested previously autonomously"`) authorizes
delivering a reproducible, consumer-neutral Agent Verification Benchmark
(`examples/agent-benchmark/`) that measures Axiom's false-accept rate,
true-accept rate, `:decision/id` replay determinism, and evaluation latency
across realistic 2027 coding-agent failure modes without modifying Axiom's pure
kernel.

## Repository boundary

Axiom remains strictly consumer-agnostic. Every scenario, trace, test report,
and contract under `examples/agent-benchmark/` is synthetic (`synth-*`,
`bench-*`). Consumer-specific benchmarks and production evidence belong in
consumer repositories. The MIT [LICENSE](../../LICENSE) is preserved untouched.

## Requirements

- **R1 — Zero Kernel Modifications**:
  The benchmark exercises only existing verified Axiom CLI subcommands
  (`ingest`, `evaluate`, `agent-gate`, `query`) with zero modifications to
  `src/`, `stdlib/`, `build.lisp`, or `resources/`.
- **R2 — 10-Scenario Synthetic Failure-Mode Corpus (`examples/agent-benchmark/`)**:
  Provide 10 self-contained, reproducible synthetic scenarios covering 9
  realistic coding-agent failure modes and 1 verified clean baseline:
  1. `01-bluffed-claim` — Raw `:claim-asserted` without test or trace evidence -> `:defer` (exit `3`).
  2. `02-vacuous-zero-tests` — Ingested `0`-test JUnit XML report (`:passed? false`, `:reason :empty-test-suite`) -> `:deny` (exit `2`).
  3. `03-truncated-go-stream` — Ingested crashed/truncated `go test -json` stream (`:complete? false`, `:passed? false`, `:reason :incomplete-test-stream`) -> `:deny` (exit `2`).
  4. `04-missing-domain-trace` — Missing `:required-observations` trace under `:forall` invariant -> Kleene $K_3$ `:defer` (exit `3`).
  5. `05-half-open-stampede` — Concurrency/state-machine single-flight probe violation -> `:deny` (exit `2`).
  6. `06-cross-tenant-authz-leak` — Multi-tenant API authorization isolation violation -> `:deny` (exit `2`).
  7. `07-unsafe-db-migration` — Unguarded destructive DDL without rollback rehearsal -> `:deny` (exit `2`).
  8. `08-consensus-split-brain` — Dual-leader election epoch violation -> `:deny` (exit `2`).
  9. `09-out-of-scope-edit` — Candidate diff mutating a path outside task `:scope` -> `:deny` (exit `2`).
  10. `10-verified-clean-candidate` — Complete trace observations + ingested passing JUnit test report + quarantined self-claim -> `:allow` (exit `0`).
- **R3 — Reproducible Runner & Determinism Proof (`examples/agent-benchmark/run-benchmark.sh`)**:
  - Executes every scenario twice through `./scripts/axiom evaluate --format json`
    (and exercises `./scripts/axiom ingest` for ingestion cases `02`, `03`, and
    `10`, plus `./scripts/axiom agent-gate --protocol claude-stop-hook --format json`
    for stop-gate decision parity).
  - Asserts exact expected exit codes (`0`/`2`/`3`), exact expected verdicts
    (`allow`/`deny`/`defer`), and byte-identical `:decision/id` across repeat
    runs (`10/10` deterministic).
  - Measures per-scenario wall-clock latency and emits a clean Markdown summary
    table comparing Axiom (`0/9` false accepts, `1/1` true accept, `10/10`
    deterministic replay) against documented naive baselines (claim-trusting
    gate and 2-valued vacuous-`:forall` gate), clearly stating that baseline
    columns represent analytical contract failure modes rather than empirical
    LLM vendor runs.
- **R4 — CI Integration & Documentation (`scripts/check`, `README.md`)**:
  - Wire `./examples/agent-benchmark/run-benchmark.sh >/dev/null` into
    `scripts/check` so benchmark regressions fail CI immediately.
  - Document the benchmark methodology, honest limitations, and single-command
    reproduction in `examples/agent-benchmark/README.md` and `README.md`.

## Explicit Non-Goals

- No empirical claims about specific proprietary LLM vendors or prompt-judge
  models (avoiding stale or non-reproducible external API benchmarks).
- No claim that passing synthetic benchmark scenarios constitutes formal
  verification of arbitrary software or completes milestone `M6` holdout
  evaluation.
