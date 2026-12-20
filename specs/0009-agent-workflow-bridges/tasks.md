# 0009 — Tasks

Status: Accepted (`2026-12-20`) — spec complete; implementation slices `T1`–`T6`
pending.

- [x] **T0 — Author Spec 0009 (`requirements.md`, `design.md`, `tasks.md`, `acceptance.md`, `verification.md`) to Accepted**:
  Record requirements, pure-core/adapter design, wire contracts, acceptance
  gates, and inert baseline verification evidence prior to any semantic code
  edits.
- [ ] **T1 — Pure Test & Trace Ingestors (`src/ingest.lisp`) + Adversarial Parser Unit Tests**:
  Implement `axiom.ingest` (`ingest-junit-xml`, `ingest-go-test-json`,
  `ingest-jsonl-facts`) using `:cl` only; wire into `src/packages.lisp`,
  `build.lisp`, `test/test-helper.lisp`, `src/execute.lisp` (`+kernel-paths+`),
  and `test/spec-0004-github-test.lisp` pure-core static scan; add unit and
  adversarial tests (XXE/`<!DOCTYPE`, empty 0-test suites, truncated Go JSON
  streams, malformed JSONL, trust-mark ceiling) in
  `test/spec-0009-bridges-test.lisp`.
- [ ] **T2 — CLI `ingest` & `agent-gate` Subcommands (`src/cli.lisp` & `src/harness.lisp`)**:
  Implement bounded file reading (`+max-ingest-bytes+ = 4194304`), raw-byte
  `sha256-bytes` digest binding, optional `--ledger` recording for `axiom ingest`,
  and read-only `axiom agent-gate` with `--protocol generic|claude-stop-hook`
  and `prompt-escape-p` redaction.
- [ ] **T3 — Additional `.axl` Scaffold Templates (`state-machine`, `api-authz`, `db-migration`)**:
  Extend `axiom.harness:scaffold-template` and `axiom.harness:lang-spec-value`,
  and add validation + evaluation tests for all 5 templates in
  `test/spec-0009-bridges-test.lisp` and `scripts/check`.
- [ ] **T4 — Coding-Agent Hook & Skill Integration Templates (`integrations/`)**:
  Add consumer-neutral templates under `integrations/claude-code/` (`Stop` hook
  config + `SKILL.md`) and `integrations/agent-skill/SKILL.md`, with offline
  smoke verification driving `axiom agent-gate --protocol claude-stop-hook`
  against `examples/circuit-breaker/`.
- [ ] **T5 — Root Composite GitHub Action (`action.yml`) & Smoke Workflow**:
  Implement root `action.yml` using `scripts/install.sh` checksum verification,
  `$GITHUB_STEP_SUMMARY` Markdown reporting, structured outputs, and
  fail-closed exit propagation, plus a synthetic CI smoke check.
- [ ] **T6 — Cross-Platform Probe Path Normalization, macOS CI Parity & Spec 0009 Verification**:
  Normalize synthetic probe executables in `resources/axiom/run-registry.edn`
  and `test/spec-0003-observations-test.lisp`, enable `macos-15` test execution
  in `.github/workflows/ci.yml`, run full `./scripts/check`, and record complete
  evidence in `verification.md`.
