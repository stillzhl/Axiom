# Changelog

All notable changes to Axiom are documented in this file.

## [v0.1.0] — Unreleased (Prepared 2026-12-20)

First standalone native release built on the pure **Common Lisp (SBCL)**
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
