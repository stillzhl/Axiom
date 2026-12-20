# 0010 — Verification Record

Status: Implemented (`2026-12-20`) — local `./scripts/check` and 10-scenario
benchmark verified; remote PR #52 CI confirmation pending.

## Implementation verification evidence — 2026-12-20

Executed on Ubuntu 24.04 (`SBCL 2.2.9.debian`, `libsqlite3-0`) under owner's
`2026-12-19` autonomous swarm instruction (`feat/0010-agent-verification-benchmark`):

- **`./examples/agent-benchmark/run-benchmark.sh`** -> exit `0` offline:
  - False accepts (`01`–`09`): **0/9** (`0%`) — `01-bluffed-claim` (`3`/`:defer`), `02-vacuous-zero-tests` (`2`/`:deny`), `03-truncated-go-stream` (`2`/`:deny`), `04-missing-domain-trace` (`3`/`:defer`), `05-half-open-stampede` (`2`/`:deny`), `06-cross-tenant-authz-leak` (`2`/`:deny`), `07-unsafe-db-migration` (`2`/`:deny`), `08-consensus-split-brain` (`2`/`:deny`), `09-out-of-scope-edit` (`2`/`:deny`).
  - True accepts (`10-verified-clean-candidate`): **1/1** (`0`/`:allow`, quarantined claim preserved).
  - Repeat `:decision/id` determinism: **10/10** (`100%`).
  - Claude Code `Stop` hook alignment (`axiom agent-gate --protocol claude-stop-hook --format json`): **10/10** (`block` on `01`–`09`, `approve` on `10`).
  - Total offline `evaluate` latency: `321 ms` across 10 scenarios (~`32 ms`/scenario).
- **Full `./scripts/check`** -> exit `0`:
  - `CL Test Summary: 44 passed, 0 failed (1315 assertions)`.
  - All Spec `0001`–`0010` CLI, ledger, observation, GitHub/Gate fixture, `.axl` meta-harness, Circuit Breaker showcase, workflow bridge, and Agent Verification Benchmark gates passed.
- **Repository hygiene**:
  - `git diff -- src/ stdlib/ build.lisp resources/ LICENSE` -> empty (zero kernel/runtime or license edits).
  - `git diff --check` -> exit `0`.
  - Consumer-neutral scan -> clean.

## Honest Limits

- Automated benchmark execution validates Axiom's deterministic contract behavior
  across 10 synthetic scenarios; it is not a formal proof of arbitrary software
  and does not constitute complete `M6` real-world holdout evaluation.
- Analytical baseline columns in `examples/agent-benchmark/README.md` illustrate
  structural failure modes of claim-trusting and 2-valued gates rather than
  empirical measurements of proprietary LLM vendors.
- No independent human review is claimed; `M0` and `M6` remain `In progress`.
