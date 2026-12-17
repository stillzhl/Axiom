# 0008 — Design: Full Common Lisp Cutover & Clojure Retirement

Status: Verified (`2026-12-17`). See [verification.md](verification.md).

## Cutover Strategy (Verify-Before-Retire)

To guarantee zero regressions when retiring Clojure:

1. **Pre-Cutover Hardening Against the Live Clojure Oracle**:
   Fix all audited behavioral divergences in `cl/src/` and port all 28 Clojure test suites (`0001`–`0006`) plus Spec `0007` tests into modular Common Lisp test files under `cl/test/` while Clojure is still intact. Re-run `test/axiom/cl_parity_test.clj` and the expanded Common Lisp suite to confirm 100% behavioral parity prior to deletion.
2. **Root Layout Promotion & Clojure Retirement**:
   - Move `cl/src/` -> `src/`, `cl/stdlib/` -> `stdlib/`, `cl/test/` -> `test/`, `cl/build.lisp` -> `build.lisp`.
   - Remove `src/axiom/`, `test/axiom/`, `cl/`, `deps.edn`, `.java-version`, `scripts/clj`, `scripts/dependencies.lock`.
   - Update `build.lisp` and `scripts/axiom` to reference `src/`, `stdlib/prelude.axl`, and `build.lisp`.
3. **Common Lisp Kernel Protection (`src/execute.lisp`)**:
   `kernel-path-p` protects Axiom's Common Lisp trust-critical kernel files (`src/packages.lisp`, `src/value.lisp`, `src/canonical.lisp`, `src/reader.lisp`, `src/kernel-v1.lisp`, `src/axl.lisp`, `src/logic.lisp`, `src/harness.lisp`, `src/ledger.lisp`, `src/gate.lisp`, `src/policy.lisp`, `src/capability.lisp`, `src/execute.lisp`, `src/adapters/store.lisp`, `stdlib/prelude.axl`, `build.lisp`) against `:task-class/standard` writes (`:self-modification-requires-promotion`), while preserving recognition of legacy `src/axiom/<kernel-ns>.clj` paths.
4. **Asynchronous Subprocess Cancellation (`src/adapters/{proc,runner,agent}.lisp`)**:
   Add `start-bounded-program` / `cancel-bounded-program` / `wait-bounded-program` in `axiom.adapters.proc` using `sb-ext:run-program :wait nil`, background output drainer threads, an atomic/mutex-protected cancellation flag, and `sb-posix:kill` (`SIGKILL`) on cancel or deadline expiry. Expose `axiom.adapters.runner:start!` + `cancel!` and update `axiom.adapters.agent:start-agent` to return an async handle map with `"agent/cancel!"` and `"agent/wait!"` closures (`run-agent` calls `start-agent` then waits).
5. **Pure-CL Verification Script (`scripts/check` & `scripts/check-ledger-helper.lisp`)**:
   Replace all `./scripts/clj -m axiom.cli ...` invocations with `./scripts/axiom ...`, replace the four inline `./scripts/clj -e` ledger seed/inspection snippets with `scripts/check-ledger-helper.lisp` invoked via `./scripts/sbcl --script`, and test `./scripts/check` under a Java-free `PATH`.
6. **Modular Test Suite (`test/`)**:
   - `test/test-helper.lisp`: builds/loads all 29 modules, shared fixtures, assertion & test runner macros.
   - `test/spec-0001-kernel-test.lisp`
   - `test/spec-0002-ledger-store-test.lisp`
   - `test/spec-0003-observations-test.lisp`
   - `test/spec-0004-github-test.lisp`
   - `test/spec-0005-gate-test.lisp` (executes all 41 cases in `examples/synthetic-gate/adversarial-corpus.edn`)
   - `test/spec-0006-execution-test.lisp` (multi-threaded SQLite `BEGIN IMMEDIATE` races, live SIGKILL cancellation, CL kernel protection)
   - `test/spec-0007-meta-harness-test.lisp`
   - `test/run-tests.lisp`: aggregates and runs all 7 suites.
