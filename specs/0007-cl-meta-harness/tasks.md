# 0007 — Tasks

Status: Verified (`2026-12-16`; `T1`–`T11` complete).

- [x] **T1 — Toolchain & Build Pipeline**: Add `scripts/sbcl`, `cl/build.lisp`, `scripts/axiom`, and `cl/src/packages.lisp`; verify SBCL `save-lisp-and-die` produces `.cache/cl-out/bin/axiom`.
- [x] **T2 — Value AST, `defschema`, Canonical v1 & Reader**: Implement `cl/src/value.lisp`, `cl/src/canonical.lisp` (pure-CL SHA-256, Canonical v1, EDN/JSON), and `cl/src/reader.lisp` (strict UTF-8, Spec-0001 EDN, `.axl` reader).
- [x] **T3 — Spec 0001 Kernel Parity**: Implement `cl/src/kernel-v1.lisp` matching `contract`, `world`, `prover`, and `nomos` across `validate`, `evaluate`, `status`, `next`, and `explain`.
- [x] **T4 — Meta-Harness `.axl` Lisp, Kleene $K_3$ Logic & v2 Harness**: Implement `cl/src/axl.lisp`, `cl/stdlib/prelude.axl`, `cl/src/logic.lisp`, `cl/src/harness.lisp`, and synthetic examples under `examples/synthetic-meta-harness/`.
- [x] **T5 — Spec 0002–0006 Pure Core Ports**: Implement `cl/src/{git,runner,github,policy,capability,gate,ledger,execute}.lisp` matching Clojure validation rules and digest formulas.
- [x] **T6 — SQLite3 FFI, Store & OS/Process/Git/Runner Adapters**: Implement `cl/src/adapters/{fs,proc,sqlite,store,git,runner}.lisp`.
- [x] **T7 — GitHub, Checks, PR, Worktree, Agent Adapters & Supervisor**: Implement `cl/src/adapters/{github,checks,pr,worktree,agent}.lisp` and `cl/src/supervisor.lisp`.
- [x] **T8 — Unified CLI**: Implement `cl/src/cli.lisp` exposing `0001`–`0007` subcommands with `--format edn|json` and exact exit codes (`0`/`2`/`3`/`4`/`5`).
- [x] **T9 — CL Unit Tests, Differential Clojure Parity Suite & `scripts/check` Gates**: Write `cl/test/run-tests.lisp`, `test/axiom/cl_parity_test.clj`, wire into `test/axiom/test_runner.clj` and `scripts/check`.
- [x] **T10 — Genuine Clojure Self-Hosting Governance & Verification**: Run Clojure `run-task --adapter process` producing `docs/self-hosting/spec-0007-cl-governance.md`, update `docs/meta-harness.md`, `README.md`, `docs/roadmap.md`, and run final `./scripts/check` to mark `Verified`.
- [x] **T11 — Circuit Breaker Meta-Harness Showcase**: Create `examples/circuit-breaker/` (`.axl` lifecycle stages, `src/circuit_breaker.py`, `run-walkthrough.sh`, `README.md`), document in `README.md` and `docs/meta-harness.md`, and wire verification gates into `scripts/check`.
