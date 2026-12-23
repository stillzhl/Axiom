# Changelog

All notable changes to Axiom are documented in this file.

## [Unreleased]

- The optional [pytest guard](integrations/pytest/README.md) compares two
  JUnit reports with Axiom v0.2.0. It flags previously passing tests that
  disappeared, were skipped or failed, even when the pass count stayed flat.

## [v0.2.0] — 2026-12-20

Developer and coding-agent workflow bridges (Spec `0009`) plus the reproducible
10-scenario Agent Verification Benchmark (Spec `0010`), built on the pure
Common Lisp native runtime with zero JVM and zero Quicklisp dependencies.

### Added

- **Pure Deterministic Test & Trace Ingestors (`src/ingest.lisp`, `axiom ingest`)**:
  Pure `:cl`-only parsers (`--kind junit-xml|go-test-json|jsonl-facts`)
  converting JUnit XML reports, `go test -json` streams, and declarative JSONL
  trace tuples into Canonical v1 `:evidence-recorded` and
  `:observation-recorded` events bound to raw-file `sha256-bytes` digests.
  Enforces a `4 MiB` input cap, fail-closed XML `<!DOCTYPE`/`<!ENTITY`
  rejection, non-vacuous handling of `0`-test suites and truncated streams
  (`:passed? false`, `:result :inconclusive`), a strict `:trust/local-diagnostic`
  ceiling, and optional `--ledger` persistence. `src/ingest.lisp` is protected
  under `+kernel-paths+` and the pure-core static purity scan.
- **Coding-Agent Stop-Gate & Integration Packs (`axiom agent-gate`, `integrations/`)**:
  Deterministic, read-only stop-gate projection (`--protocol generic|claude-stop-hook`,
  `--format json|edn`) with `prompt-escape-p` redaction
  (`[redacted:prompt-escape]`), copyable Claude Code `Stop` hook
  ([integrations/claude-code/README.md](integrations/claude-code/README.md),
  `stop-hook.sh`, `settings.example.json`), and a portable coding-agent skill
  ([integrations/agent-skill/SKILL.md](integrations/agent-skill/SKILL.md)) for
  Claude Code, Codex CLI, Antigravity, and Cursor.
- **Reusable Composite GitHub Action (`action.yml`)**:
  Root composite GitHub Action that installs a version-pinned Axiom release
  binary verified fail-closed against `SHA256SUMS` (rejecting blank or `latest`
  pins), runs `validate`, `evaluate`, or `gate`, writes a deterministic
  Markdown verdict table to `$GITHUB_STEP_SUMMARY`, exposes `verdict`,
  `decision-id`, and `exit-code` outputs, and preserves Axiom's fail-closed
  exit codes.
- **Domain `.axl` Scaffold Templates (`axiom scaffold`, `axiom lang-spec`)**:
  Added three consumer-neutral starter templates (`state-machine`, `api-authz`,
  `db-migration`) alongside `default` and `distributed-systems`, cataloged in
  `axiom lang-spec`.
- **10-Scenario Reproducible Agent Verification Benchmark (`examples/agent-benchmark/`)**:
  Self-contained, offline synthetic benchmark (`./examples/agent-benchmark/run-benchmark.sh`,
  wired into `./scripts/check`) exercising `axiom ingest`, `axiom evaluate`,
  and `axiom agent-gate --protocol claude-stop-hook` across 9 coding-agent
  failure modes (bluffed claims, `0`-test JUnit suites, truncated
  `go test -json` streams, missing domain traces, `HALF_OPEN` stampedes,
  cross-tenant authz leaks, unsafe DDL migrations, consensus split-brain, and
  out-of-scope edits) plus 1 verified clean candidate (`0/9` false accepts,
  `1/1` true accept, `10/10` deterministic `:decision/id` replay).

### Changed

- **Cross-Platform POSIX Probe Portability & macOS CI Parity (`resources/axiom/run-registry.edn`, `.github/workflows/ci.yml`)**:
  Normalized synthetic runner probe executables to `/usr/bin/true` and
  `/usr/bin/false` for Ubuntu 24.04 and macOS 15 compatibility without altering
  Spec `0001`–`0008` Canonical v1 decision digests, and added a `verify-macos`
  (`macos-15`) CI job running the full Common Lisp test suite.

### Verification Baseline

- Full Common Lisp suite (`./scripts/sbcl --script test/run-tests.lisp`):
  44 suites, 1,315 assertions, 0 failures (Specs `0001`–`0009`) passing on both
  `ubuntu-24.04` and `macos-15` CI.
- Spec `0009` verification recorded in
  [specs/0009-agent-workflow-bridges/verification.md](specs/0009-agent-workflow-bridges/verification.md);
  Spec `0010` benchmark verification tracked in
  [specs/0010-agent-verification-benchmark/verification.md](specs/0010-agent-verification-benchmark/verification.md).

## [v0.1.0] — 2026-12-20

First standalone native release published on GitHub Releases (`linux-x86_64`,
`linux-arm64`, `darwin-arm64`) built on the pure **Common Lisp (SBCL)**
runtime verified across Specs `0001`–`0008` (zero JVM, zero Quicklisp
dependencies).

### Added

- **Standalone Native Common Lisp Runtime (`build.lisp`, `src/`, `stdlib/prelude.axl`)**:
  Compiles via `sb-ext:save-lisp-and-die` into a single native binary with
  strict package separation between the pure deterministic core (`:cl` only, zero
  I/O/FFI/host `eval`) and explicit side-effecting adapters.
- **`.axl` Meta-Harness DSL & Kleene $K_3$ Stratified Datalog Engine (`src/axl.lisp`, `src/logic.lisp`, `src/harness.lisp`)**:
  Step-bounded homoiconic Lisp interpreter and hygienic macroexpander
  (`defspec`, `defobligation`, `deffault-matrix`, `deftask`, `defrule`,
  `definvariant`, `defgate`, `defharness`), 3-valued Kleene $K_3$ logic with
  compile-time stratification, open-world `:required-observations` non-vacuity
  guards, `:claim-asserted` quarantine, `query` derivation proof trees,
  `macroexpand`, `scaffold`, `lang-spec`, `--format edn|json`, and Spec-0001
  lowering (`lower-v1`).
- **Offline Nomos Kernel & Deterministic Replay (`validate`, `evaluate`, `status`, `next`, `explain`, `replay`, `export-bundle`)**:
  Canonical v1 SHA-256 digests, deterministic exit codes (`0`/`2`/`3`/`4`/`5`),
  and a hash-chained SQLite WAL ledger (`v1`–`v5` forward migrations, verified
  snapshots, portable export bundles).
- **Local Observations, GET-Only GitHub Observer, & Enforced PR Gate (`observe-git`, `digest`, `run`, `observe-github`, `check-pr`, `gate`, `publish-check`, `policy-approve`)**:
  Symlink-safe `lstat`/`readlink` repository observation, raw-byte artifact
  digests, pinned bounded diagnostic probes, GET-only paginated GitHub PR
  observation, policy digest pinning, bypass resistance, and R8 capability
  downgrade honesty.
- **Guarded Isolated-Worktree Execution (`run-task`)**:
  `BEGIN IMMEDIATE` SQLite leases with fencing tokens, transactional action
  outbox, prompt-escape quarantine, kernel-path protection, raw-byte
  `:action/content-digest` cross-checking, and separately authorized PR
  publication.
- **End-to-End Circuit Breaker Showcase (`examples/circuit-breaker/`)**:
  5-stage runnable walkthrough covering `:defer` claim quarantine, `:deny`
  symbolic counterexample querying, verified `:allow`, Spec-0001 lowering, and
  supervised `:process` execution.
- **Release Packaging & Installer (`.github/workflows/release.yml`, `scripts/install.sh`)**:
  Multi-architecture native release pipeline (`linux-x86_64`, `linux-arm64`,
  `darwin-arm64`) with `SHA256SUMS` verification and fail-closed POSIX `sh`
  installer.

### Verification Baseline

- Full Common Lisp suite (`./scripts/sbcl --script test/run-tests.lisp`):
  40 suites, 1,016 assertions, 0 failures (Specs `0001`–`0008`, including all
  41 `adversarial-corpus.edn` bypass cases).
- Native Common Lisp self-hosting governance proof recorded in
  [docs/self-hosting/spec-0008-cl-cutover.md](docs/self-hosting/spec-0008-cl-cutover.md).
