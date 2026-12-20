# 0009 — Tasks

Status: Implemented (`2026-12-20`) — `T0`–`T6` implemented locally; awaiting
remote `macos-15` CI run on PR #51 before marking Verified.

- [x] **T0 — Author Spec 0009 (`requirements.md`, `design.md`, `tasks.md`, `acceptance.md`, `verification.md`) to Accepted**:
  Recorded requirements, pure-core/adapter design, wire contracts, acceptance
  gates, and inert baseline verification evidence prior to semantic code edits.
- [x] **T1 — Pure Test & Trace Ingestors (`src/ingest.lisp`) + Adversarial Parser Unit Tests**:
  Implemented pure `:cl`-only `axiom.ingest` (`ingest-junit-xml`,
  `ingest-go-test-json`, `ingest-jsonl-facts`, `validate-ingested-event!`),
  wired into `src/packages.lisp`, `build.lisp`, `test/test-helper.lisp`,
  `scripts/check-ledger-helper.lisp`, `src/execute.lisp` (`+kernel-paths+`),
  and `test/spec-0004-github-test.lisp` pure-core static scan; added synthetic
  fixtures in `examples/synthetic-ingest/` and unit/adversarial suites in
  `test/spec-0009-bridges-test.lisp`.
- [x] **T2 — CLI `ingest` & `agent-gate` Subcommands (`src/cli.lisp`, `src/harness.lisp`, `src/ledger.lisp`)**:
  Implemented bounded file reading (`+max-ingest-bytes+ = 4194304`), raw-byte
  `sha256-bytes` digest binding, `:ingested-event` ledger recording & replay
  (`record-ingested-event`), and read-only `axiom agent-gate` (`generic` and
  `claude-stop-hook` protocols with `directive-match-p` redaction).
- [x] **T3 — Additional `.axl` Scaffold Templates (`state-machine`, `api-authz`, `db-migration`)**:
  Extended `axiom.harness:scaffold-template` and `axiom.harness:lang-spec-value`
  (`scaffold-templates`), with validation and semantic evaluation tests in
  `test/spec-0009-bridges-test.lisp` and `scripts/check`.
- [x] **T4 — Coding-Agent Hook & Skill Integration Templates (`integrations/`)**:
  Added consumer-neutral `integrations/claude-code/{stop-hook.sh,settings.example.json,README.md}`
  and `integrations/agent-skill/SKILL.md`, with automated approve/block smoke
  checks in `scripts/check`.
- [x] **T5 — Root Composite GitHub Action (`action.yml`) & Smoke Checks**:
  Implemented root `action.yml` using `scripts/install.sh` SHA-256 verification,
  `$GITHUB_STEP_SUMMARY` Markdown reporting, structured outputs, and fail-closed
  exit propagation, verified offline and via YAML check in `scripts/check`.
- [x] **T6 — Cross-Platform Probe Path Normalization & macOS CI Parity**:
  Normalized synthetic probe executables in `resources/axiom/run-registry.edn`
  (`/usr/bin/true`, `/usr/bin/false`), `test/spec-0003-observations-test.lisp`,
  and `test/spec-0006-execution-test.lisp` (`/bin/test`, portable `shasum`
  fallback), and added `verify-macos` (`macos-15`) to `.github/workflows/ci.yml`.
