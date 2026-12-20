# Delivery roadmap

See [the full proposed design](design-plan.md) and
[the first bounded spec](../specs/0001-offline-kernel/requirements.md).

| Milestone | State | Next acceptance work |
| --- | --- | --- |
| M0 — Bootstrap | In progress | Pure-CL CI (`./scripts/check`) and cross-platform release packaging workflow (`.github/workflows/release.yml`) added; pinned Common Lisp lint/formatter tooling and independent review remain open |
| M1 — Pure offline kernel | **Complete** (2026-09-20) | M1 gate review [docs/gate-reviews/m1-offline-kernel.md](gate-reviews/m1-offline-kernel.md): all design-listed M1 deliverables and gate conditions satisfied by spec 0001 (T1–T7). Deferred, not papered over: source digest/approval provenance reconciliation, richer evidence schemas, public schema export, pinned lint/formatter — JSON interchange since delivered in spec 0007 |
| M2 — Durable local state | **Complete** (2026-09-20) | M2 gate review [docs/gate-reviews/m2-durable-local-state.md](gate-reviews/m2-durable-local-state.md): all design-listed M2 deliverables and gate conditions satisfied by Verified specs 0002 and 0003 |
| M3 — GitHub observations | **Complete** (2026-09-20) | M3 gate review [docs/gate-reviews/m3-github-observations.md](gate-reviews/m3-github-observations.md): all design-listed M3 deliverables and gate conditions satisfied by Verified spec 0004; open item is a documented `--pr` spec-compliance amendment |
| M4 — Enforced gate | **Complete** (2026-09-20) | M4 gate review [docs/gate-reviews/m4-enforced-gate.md](gate-reviews/m4-enforced-gate.md): all design-listed M4 deliverables and gate conditions satisfied by Verified spec 0005; M4 deferred ergonomics remain tracked separately |
| M5 — Supervised execution | **Complete** (2026-09-21) | Verified (0006): supervised agent execution — context projection, proposal protocol, fake + process agent adapters, isolated workers, capability dispatch, leases/fencing, action outbox, patch admission, post-action verification, separately-authorized PR publication, self-development policy promotion gates (the 0002 `leases`/`action_outbox` items and the 0005-deferred promotion gates are in scope); automatic merge remains out of scope; M5 gate review [docs/gate-reviews/m5-supervised-execution.md](gate-reviews/m5-supervised-execution.md): all design-listed M5 deliverables and gate conditions satisfied by Verified spec 0006 |
| Spec 0007 — Native CL Meta-Harness | **Verified** (2026-12-16) | Verified (0007): Java-free SBCL standalone ELF binary (`.cache/cl-out/bin/axiom`), step-bounded `.axl` meta-harness Lisp & pure prelude, Kleene $K_3$ stratified Datalog engine, fault matrices, claim quarantine, Spec-0001 v1 lowering, full `0001`–`0006` CLI & bidirectional SQLite parity, and Clojure-governed self-hosting proof ([spec-0007-cl-governance.md](self-hosting/spec-0007-cl-governance.md)) |
| Spec 0008 — Full Common Lisp Cutover | **Verified** (2026-12-17) | Verified (0008): Retired all Clojure/JVM code (`src/axiom/`, `test/axiom/`, `deps.edn`, `.java-version`, `scripts/clj`, `scripts/dependencies.lock`, `actions/setup-java`); promoted pure Common Lisp to root (`src/`, `stdlib/`, `test/`, `build.lisp`); ported full Spec `0001`–`0007` test suites (40 suites, 1,016 assertions); verified `./scripts/check` under a Java-free `PATH`; and recorded native Common Lisp self-hosting proof ([spec-0008-cl-cutover.md](self-hosting/spec-0008-cl-cutover.md)) |
| Spec 0009 — Developer & Agent Workflow Bridges | **Accepted** (2026-12-20) | Accepted ([specs/0009-agent-workflow-bridges/requirements.md](../specs/0009-agent-workflow-bridges/requirements.md)): pure test/trace ingestors (`junit-xml`, `go-test-json`, `jsonl-facts`), coding-agent stop-gate projection (`agent-gate`) & integration templates, reusable composite GitHub Action (`action.yml`), 2027 `.axl` scaffold templates (`state-machine`, `api-authz`, `db-migration`), and cross-platform POSIX probe portability + macOS CI parity; implementation (`T1`–`T6`) pending |
| M6 — Pilot and release | In progress | `v0.1.0` cross-platform release workflow (`.github/workflows/release.yml`), checksum-verified installer (`scripts/install.sh`), and `CHANGELOG.md` prepared; remaining M6 gates are Spec 0009 implementation, holdout benchmark evaluation, measurable reliability thresholds, and release support |

**Self-hosting is an explicit goal.** Progress from advisory evaluation of Axiom
PRs to guarded development after the M2–M5 gates; see [self-hosting](self-hosting.md).
A candidate version cannot govern its own policy or evaluator upgrade.

Immediate next slice: implement Spec 0009 slices (`T1`–`T6`) for test/trace
ingestion, coding-agent stop-hook bridges, and the reusable GitHub Action, then
build the `M6` holdout evaluation benchmark. Keep live merge and execution
privileges strictly separated from offline evaluation.
