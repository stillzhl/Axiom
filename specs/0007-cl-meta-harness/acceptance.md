# 0007 — Acceptance Gates

Status: Verified (`2026-12-16`).

All gates must pass cleanly in `/home/antigravity/stillzhl/Axiom`:

1. **Native SBCL Binary & Introspection**:
   - `./scripts/axiom lang-spec --format json` -> exit `0`, valid JSON naming special forms, builtins, DSL macros, 7 obligation kinds, truth values, and schemas.
   - `file .cache/cl-out/bin/axiom` -> ELF 64-bit LSB executable (runs without JVM).
2. **Spec 0001 Differential Parity**:
   - `./scripts/axiom validate --input examples/synthetic-project/allow.edn` -> exit `0`.
   - `./scripts/axiom evaluate` on `allow.edn` (`0`), `missing.edn` (`3`), `stale.edn` (`3`), `failed.edn` (`2`) -> identical `:decision/id` to `./scripts/clj -m axiom.cli evaluate`.
   - `./scripts/axiom status`, `next`, `explain` (match and mismatch) -> exit `0`, matching Clojure outputs.
3. **Spec 0007 Meta-Harness & Symbolic Logic**:
   - `./scripts/axiom evaluate --input examples/synthetic-meta-harness/dist-consensus-allow.axl` -> exit `0` (`:allow`).
   - `./scripts/axiom evaluate --input examples/synthetic-meta-harness/dist-consensus-split-brain-deny.axl` -> exit `2` (`:deny` with counterexample proof tree).
   - `./scripts/axiom evaluate --input examples/synthetic-meta-harness/dist-consensus-missing-trace-defer.axl` -> exit `3` (`:defer` with `:missing-domain-observations`).
   - `./scripts/axiom lower-v1 --input examples/synthetic-meta-harness/v1-lowered-allow.axl` validated & evaluated by Clojure `./scripts/clj -m axiom.cli evaluate` -> exit `0` with `:decision/id` matching `examples/synthetic-project/allow.edn`.
   - `./scripts/axiom query --input examples/synthetic-meta-harness/dist-consensus-split-brain-deny.axl --goal '[:two-leaders 7]' --format json` -> exit `0`.
   - `./scripts/axiom scaffold --template distributed-systems --project-id synth-scaffold-1` -> exit `0`.
4. **Specs 0002–0006 CLI & Bidirectional SQLite Parity**:
   - `replay --ledger` / `replay --bundle` / `export-bundle` -> identical `:world/digest`, `:head/hash`, `:bundle/digest`, and exit codes (`0`/`4`/`5`) against Clojure.
   - `observe-git`, `digest`, `run` (`true-probe` exit `0`, `sleep-probe` timeout exit `5`) -> matching schema and exit codes.
   - `observe-github`, `check-pr` under `AXIOM_GITHUB_FIXTURES` (`fixtures.edn` exit `0`, `fixtures-pagination-failure.edn` exit `5`) -> identical canonical digests to Clojure.
   - `gate`, `publish-check`, `policy-approve` under `AXIOM_GATE_FIXTURES` (`fixtures-advisory.edn` & `fixtures-enforcement.edn`) -> identical verdicts and Clojure-readable ledger SQLite records.
   - `run-task --adapter fake|process` -> identical `:patch/digest` and `:patch/evidence-digest` across CL and Clojure.
5. **Test Suites & Boundary Purity**:
   - `./scripts/sbcl --script cl/test/run-tests.lisp` -> exit `0`.
   - `./scripts/check` -> exit `0` with `0 failures, 0 errors` (including `axiom.cl-parity-test`).
   - `git diff main -- src/axiom/` -> empty.
   - Consumer-neutral repository scan across all Spec 0007 deliverables (`cl/`, `examples/synthetic-meta-harness/`, `examples/circuit-breaker/`, `test/`, `docs/`, `specs/0007-cl-meta-harness/`) -> `0` matches.
   - `git diff --check` -> exit `0`.
6. **Circuit Breaker Meta-Harness Showcase (`examples/circuit-breaker/`)**:
   - `./scripts/axiom evaluate` on `01-bootstrap-defer.axl` (`3`), `02-buggy-half-open-deny.axl` (`2`), and `03-verified-allow.axl` (`0`).
   - `./scripts/axiom next --input examples/circuit-breaker/01-bootstrap-defer.axl` -> exit `0` (`"t-1-state-machine"` eligible, `"t-2-half-open-guard"` and `"t-3-fault-campaign"` waiting).
   - `./scripts/axiom query --input examples/circuit-breaker/02-buggy-half-open-deny.axl --goal '[:half-open-stampede ?win]' --format json` -> exit `0` (`"win-2"` derived).
   - `./scripts/axiom lower-v1 --input examples/circuit-breaker/04-v1-lowered-allow.axl` evaluated by `./scripts/clj -m axiom.cli evaluate` -> exit `0` (`:result :allow`, matching CL `:decision/id`).
   - `./examples/circuit-breaker/run-walkthrough.sh` -> exit `0`.
