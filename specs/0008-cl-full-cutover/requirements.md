# 0008 — Full Common Lisp Cutover & Clojure Retirement

Status: Verified (`2026-12-17`). See [verification.md](verification.md).

Authority: The repository owner's `2026-12-17` instruction ("Continue until all clojure code replaced by Common Lisp") authorizes retiring the Clojure/JVM implementation (`src/axiom/**`, `test/axiom/**`, `deps.edn`, `.java-version`, `scripts/clj`, `scripts/dependencies.lock`, and CI Java setup) after closing every audited core/adapter parity gap and porting all Spec `0001`–`0006` test suites to Common Lisp so zero test coverage or trust invariants are lost.

## Repository boundary

Axiom remains strictly consumer-agnostic. Consumer-specific contracts, policies, cluster topologies, failure scenarios, and evidence stay in consumer repositories. All fixtures, examples, and tests remain synthetic (`synth-*`, `synthetic-*`, `circuit-breaker`). Historical specs (`0001`–`0007`), gate reviews, historical self-hosting records, and the MIT `LICENSE` are preserved intact.

## Requirements

- **R1 — Zero Clojure / Zero JVM Runtime & Build**:
  Remove every `.clj` source and test file (`src/axiom/**`, `test/axiom/**`), `deps.edn`, `.java-version`, `scripts/clj`, `scripts/dependencies.lock`, and `actions/setup-java` from `.github/workflows/ci.yml`. Axiom builds, tests, and executes exclusively with Common Lisp (SBCL), `libsqlite3`, `/usr/bin/git`, and `/usr/bin/curl`.
- **R2 — First-Class Root Common Lisp Layout**:
  Promote the Common Lisp implementation from `cl/` to top-level repository layout: `src/` (29 pure core & explicit adapter `.lisp` modules), `stdlib/prelude.axl`, `build.lisp`, and `test/` (modular Spec `0001`–`0007` test suites + `test/run-tests.lisp`). Remove the transitional `cl/` directory.
- **R3 — Close All Audited Core & Adapter Edge-Case Gaps**:
  Before retiring Clojure, resolve every behavioral divergence audited against the Spec `0001`–`0006` Clojure test suites:
  - `canonical.lisp`: validate `sha256-bytes` input type (`:invalid` on non-octet-vector).
  - `store.lisp`: include `"head/hash"` in `ledger-identity`, validate `read-range` bounds (`start < 0` or `start > end` -> `:invalid`), align `record-artifact!` defaults/retention normalization/duplicate-before-cap/cap error details (`:bound`, `:actual`, `:digest`), include `:column` on tampered artifact row errors, align `expire-leases!` input support, return `"outbox/intent"` from `record-intent!`/`transition-intent!`, and fix `acquire-lease!` duplicate fallback to return only the single task lease.
  - `proc.lisp`, `adapters/runner.lisp`, `adapters/agent.lisp`: add true asynchronous process `start!`/`cancel!` (runner) and `start-agent` returning `:agent/cancel!` & `:agent/wait!` with live `SIGKILL` cancellation yielding `:cancelled`.
  - `github.lisp` & `adapters/github.lisp`: export `report-status` (`:current`/`:stale`), honor `:clock-fn` and `:env` in `observe!`, accept both `"fetch/url"` and `"url"` in `fixture-fetch`, propagate terminal HTTP (`403`/`404`/single-resource retry exhaustion), stale `304` ETag cache hits, and malformed provider fields (missing PR `"title"`, PR `"number"` mismatch, duplicate run ID, run/job attempt mismatch, job `"run_id"` mismatch, bad file `status`, bad run `head_sha`, bad artifact `digest`/`expires_at`) as `:operational` instead of swallowing them in pagination.
  - `execute.lisp`: wrap obligations in `{:context/kind :obligation :context/obligation ob}` inside `project-context`, return `{idempotency-key plan}` `ax-map` from `reconcile-outbox`, enforce all 3 required keys (`:budget/cost`, `:budget/attempts`, `:budget/wall-seconds`) in `check-budgets`, ignore unknown `:outbox/*` kinds in `outbox-intents`, and extend `kernel-path-p` to protect Common Lisp trust-critical kernel files (`src/packages.lisp`, `src/value.lisp`, `src/canonical.lisp`, `src/reader.lisp`, `src/kernel-v1.lisp`, `src/axl.lisp`, `src/logic.lisp`, `src/harness.lisp`, `src/ledger.lisp`, `src/gate.lisp`, `src/policy.lisp`, `src/capability.lisp`, `src/execute.lisp`, `src/adapters/store.lisp`, `stdlib/prelude.axl`, `build.lisp`) in addition to legacy `src/axiom/*.clj` paths.
  - `adapters/checks.lisp`: support 3-arity `(external-id-for candidate gate-set policy-digest)` with deduplicated sorted gate IDs, emit `:check/summary`, `:check/owner`, `:check/repo`, `:attempt/body`, `:checks/refusal`/`:checks/mismatch` error details, and clean exported accessors/API keys.
  - `adapters/worktree.lisp`: return `"worktree/ok"` and `"worktree/reason"` from `diff-worktree`.
  - `policy.lisp`: accept both CL strings and `ax-str` in `revoked-p`, `approval-for`, and `approval-chain`.
  - `cli.lisp`: export dynamic test hooks `*gate-fixture-fn*` and `*gate-ledger-env*`.
- **R4 — Complete Common Lisp Test Coverage Across Specs `0001`–`0007`**:
  Port all 28 Clojure unit, integration, concurrency, and adversarial test suites (including all 41 corpus cases in `examples/synthetic-gate/adversarial-corpus.edn`, multi-threaded SQLite `BEGIN IMMEDIATE` lease/outbox races, live subprocess cancellation, static GET-only & zero-socket scans, and CL kernel-path protection) into modular Common Lisp suites under `test/`.
- **R5 — Pure Common Lisp `./scripts/check` & CI**:
  Rewrite `scripts/check` to execute every Spec `0001`–`0008` gate exclusively via `./scripts/sbcl` and `./scripts/axiom` (plus `scripts/check-ledger-helper.lisp` for synthetic ledger seeding/inspection). Update `.github/workflows/ci.yml` to provision SBCL + `libsqlite3-0` without Java.
- **R6 — Native Common Lisp Self-Hosting Proof & Updated Docs**:
  Drive a real worker subprocess through `./scripts/axiom run-task --task <task.edn> --adapter process` producing `docs/self-hosting/spec-0008-cl-cutover.md` with a pinned Common Lisp verification recipe, and update `README.md`, `docs/architecture.md`, `docs/protocol.md`, `docs/meta-harness.md`, `docs/roadmap.md`, and active example docs/comments.
