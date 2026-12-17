# 0008 — Verification Record

Status: Verified (`2026-12-17`).

## Pre-Cutover Parity Oracle (Before Retiring Clojure)

- After closing all audited core/adapter gaps (R3) and before removing any Clojure file:
  - `./scripts/clj -e "(require 'clojure.test 'axiom.cl-parity-test) (let [r (clojure.test/run-tests 'axiom.cl-parity-test)] (System/exit (if (zero? (+ (:fail r) (:error r))) 0 1)))"` -> `Ran 7 tests containing 133 assertions. 0 failures, 0 errors.`
  - `./scripts/sbcl --script cl/test/run-tests.lisp` -> `CL Test Summary: 40 passed, 0 failed (1016 assertions)`.

## Post-Cutover Pure Common Lisp Verification

1. **Zero Clojure / Zero Java Artifacts (R1 & R2)**:
   - `find . -not -path './.git/*' -not -path './.cache/*' \( -name '*.clj' -o -name 'deps.edn' -o -name '.java-version' -o -name 'dependencies.lock' \)` -> empty output (exit `0`).
   - `! test -e scripts/clj && ! test -d cl` -> exit `0`.
   - `rg -n '\./scripts/clj' scripts/ .github/` -> no matches; `rg -n 'setup-java' .github/` -> no matches.
   - Top-level layout confirmed: `build.lisp`, `src/` (18 pure core `.lisp` modules + `src/adapters/` 11 adapter `.lisp` modules + `supervisor.lisp` + `cli.lisp` = 29 `.lisp` modules), `stdlib/prelude.axl`, `test/` (9 `.lisp` files), `scripts/check-ledger-helper.lisp`.
2. **Native Standalone Binary & Latency**:
   - Compiler: `SBCL 2.2.9.debian` (zero Quicklisp, zero JVM).
   - Binary: `.cache/cl-out/bin/axiom` (`46,472,200` bytes, `sha256:5917cf18a376a329340f5e7805f7df4df5c00cbc765a9150ff6c105f69ba23f9`, `ELF 64-bit LSB pie executable, x86-64, version 1 (SYSV)`).
   - 5-run median evaluation latency (`evaluate --input examples/synthetic-project/allow.edn`): `9.09 ms` (`min 8.83 ms`, `max 9.17 ms`).
3. **Full Modular Common Lisp Test Suite (R4)**:
   - Command: `./scripts/sbcl --script test/run-tests.lisp`
   - Result: `CL Test Summary: 40 passed, 0 failed (1016 assertions)` covering:
     - `spec-0001-kernel-test.lisp`: 11 suites (bounded EDN reader, Canonical v1 & `sha256-bytes`, strict schemas, malformed field types, 19-case admission corpus, candidate invalidation, reruns/conflicts, dependency DAG/cycles, path safety, replay/status/next/explain + 50 claim-flooding rounds, CLI exit codes).
     - `spec-0002-ledger-store-test.lisp`: 5 suites (pure chain/tamper, snapshots/out-of-order times/bundles, SQLite open/v1->v5 migrate/schema guards, SQLite append/dedup/stale-range/tamper, deterministic LCG store/replay equivalence).
     - `spec-0003-observations-test.lisp`: 5 suites (pure git & symlink escape, real git repo dirty/symlink/non-repo incomplete, artifacts defaults/bounds/lifecycle/corrupt `:column`, bounded runner + async `SIGKILL` cancel/timeout/cap, observation/evidence ledger & CLI).
     - `spec-0004-github-test.lisp`: 5 suites (pure GitHub semantics & `check-pr` + `report-status`, multi-page pagination/auth/credential safety, retries/backoff/terminal 403/ETag 304 + stale 304 rejection, malformed provider payload validation, static GET-only & zero-socket scans).
     - `spec-0005-gate-test.lisp`: 5 suites (policy resolution/approval chain/revocation, R8 capability matrix & advisory report, Checks API adapter idempotency/summaries/mismatches, gate CLI & `policy-approve`, full 41-case / 12-bypass-class `examples/synthetic-gate/adversarial-corpus.edn` suite).
     - `spec-0006-execution-test.lisp`: 5 suites (CL & legacy kernel-path protection + prompt-escape + `evaluate-proposal` + `project-context`, pure & multi-threaded `sb-thread` SQLite `BEGIN IMMEDIATE` lease race, outbox reconciliation & concurrent race, worktree/budgets/PR/live `SIGKILL` agent cancel & sub-second timeout, fake & real process supervisor + digest tamper detection).
     - `spec-0007-meta-harness-test.lisp`: 4 suites (`.axl` bounds/macros/quasiquote, Kleene $K_3$ logic/stratification/taint, v2 synthetic examples/quarantine/lowering, `scaffold`/`lang-spec`/JSON/4-stage circuit-breaker showcase).
4. **Cold Rebuild + Full `./scripts/check` Under Strictly Java-Free `PATH` (R5)**:
   - Executed under `env -i HOME="$HOME" PATH="$NOJAVA"` (excluding `java`, `javac`, `jar`, `clojure`, `clj`, `lein`, `mvn`, `gradle`), confirmed `! command -v java && ! command -v javac && ! command -v clojure`, deleted `.cache/cl-out`, `.cache/cl-fasl`, and `.cache/cl-test-fasl`, then ran `./scripts/check`.
   - Exit status: `0` — rebuilt `.cache/cl-out/bin/axiom` from root `build.lisp` and passed all Spec `0001`–`0008` CLI, SQLite ledger (`scripts/check-ledger-helper.lisp`), Git/GitHub/Gate fixture, `.axl` meta-harness, and 5-stage circuit-breaker walkthrough gates cleanly.
5. **Native Common Lisp Self-Hosting Governance Proof (R6)**:
   - Command: `./scripts/axiom run-task --task <task.edn> --adapter process` (task `spec-0008-cl-cutover-1`, scope `docs/self-hosting/`, pinned recipe verifying file existence + `./scripts/sbcl --script test/run-tests.lisp` + `./examples/circuit-breaker/run-walkthrough.sh`).
   - Observed supervisor report:
     - `:task/status`: `:completed`
     - `:proposal/digest`: `sha256:8d3a2dd59c4d054deb9ab57f0a717c01e7a780248aa5b056f23757c86e946c99`
     - `:patch/digest`: `sha256:c6892c5dd475fc61b0eb972755d00dd4003762aa6953559b0d3f1cfddd309f27`
     - `:patch/evidence-digest`: `sha256:73a9a48f50161078d1347ae3067313a20107e49378d5ebc78c65dad91214acff`
     - `:pr/published`: `true` (`:pr/reference "synth-pr-c6892c5d"`)
     - Persisted artifact: `docs/self-hosting/spec-0008-cl-cutover.md` (`sha256:10d42cfb5e1bee08eefcb9be9944b34a7db35c484240decb266cc65f2d0b6a6b`, verified byte-identical to admitted worker output).
6. **Repository Hygiene**:
   - `LICENSE` diff against `main`: empty (MIT license preserved intact).
   - Consumer-neutral scan across all Spec `0008` deliverables: `0` matches.
   - `git diff --check`: exit `0`.

## Honest Limits

- Automated execution here verifies all recorded Spec `0008` acceptance gates locally on Linux (`x86_64`, Ubuntu 24.04, `SBCL 2.2.9.debian`, `libsqlite3-0`); independent human code review and GitHub Actions remote runner execution occur when pushed/opened for review.
- No broader milestone (`M6`) is claimed verified by this spec.
