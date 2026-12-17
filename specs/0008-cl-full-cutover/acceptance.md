# 0008 — Acceptance Gates

Status: Verified (`2026-12-17`). All 5 acceptance gates passed; see [verification.md](verification.md).

All gates must pass cleanly in `/home/antigravity/stillzhl/Axiom`:

1. **Zero Clojure / Zero Java Artifacts**:
   - `find . -not -path './.git/*' -not -path './.cache/*' \( -name '*.clj' -o -name 'deps.edn' -o -name '.java-version' -o -name 'dependencies.lock' \)` -> empty.
   - `! test -e scripts/clj` and `! test -d cl`.
   - Zero `./scripts/clj` invocations in `scripts/` or `.github/` and zero `setup-java` in `.github/`.
2. **Root Common Lisp Layout & Native Binary**:
   - `build.lisp`, `src/*.lisp`, `src/adapters/*.lisp`, `stdlib/prelude.axl`, and `test/run-tests.lisp` exist at top-level.
   - `rm -f .cache/cl-out/bin/axiom && ./scripts/axiom lang-spec --format json > /dev/null` succeeds cleanly; `file .cache/cl-out/bin/axiom` reports ELF 64-bit executable.
3. **Full Modular Common Lisp Test Suite (`test/run-tests.lisp`)**:
   - `./scripts/sbcl --script test/run-tests.lisp` exits `0` with 0 failures across all 7 spec suites (`spec-0001` through `spec-0007`), including all 41 `examples/synthetic-gate/adversarial-corpus.edn` cases, multi-threaded SQLite lease/outbox race tests, async SIGKILL cancellation, static GET-only & zero-socket checks, and Common Lisp kernel-path protection.
4. **100% Java-Free `./scripts/check`**:
   - Running `./scripts/check` under a `PATH` excluding any `java` binary exits `0` across all Specs `0001`–`0008` CLI, ledger, observation, GitHub fixture, gate, supervisor, `.axl` meta-harness, and circuit-breaker walkthrough gates.
5. **Native Self-Hosting Proof & Repository Hygiene**:
   - `docs/self-hosting/spec-0008-cl-cutover.md` produced and verified via native `./scripts/axiom run-task --task ... --adapter process`.
   - `LICENSE` preserved untouched relative to `main`.
   - Consumer-neutral scan across all Spec `0008` deliverables -> `0` matches.
   - `git diff --check` -> exit `0`.
