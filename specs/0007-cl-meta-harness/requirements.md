# 0007 — Common Lisp Meta-Harness & Native Runtime

Status: Verified (`2026-12-16`).

Authority: The repository owner's 2026-12-16 instructions authorize transitioning Axiom into an ergonomic, Java-free meta-harness language (`.axl` Lisp) and native runtime implemented in **Common Lisp (SBCL)**, pivoted from the preserved Zig `0.17.1` prototype (`feat/0007-zig-meta-harness`), with the unchanged Clojure implementation (`src/axiom/**`) serving as the differential oracle and supervised governance harness for full `0001`–`0006` + `0007` parity.

## Repository boundary

Axiom remains strictly consumer-agnostic. Consumer-specific contracts, policies, cluster topologies, failure scenarios, and verification evidence belong in consumer repositories (for example, distributed storage systems), never in Axiom. All fixtures, examples, templates, and tests under this spec are synthetic (`synth-*`, `synthetic-project`).

## Requirements

- **R1 — Java-free native SBCL runtime & zero Quicklisp dependencies**:
  Axiom builds into a standalone native executable via SBCL (`sb-ext:save-lisp-and-die :executable t :save-runtime-options t`) invoked through pinned wrapper scripts (`scripts/sbcl`, `scripts/axiom`, `cl/build.lisp`) using only SBCL built-ins (`asdf`/`uiop`, `sb-posix`, `sb-alien`, `sb-thread`, `sb-ext`) and system `libsqlite3.so.0` + `/usr/bin/git` + `/usr/bin/curl`, with zero JVM runtime requirement and zero Quicklisp dependencies.
- **R2 — Tagged immutable AST, Canonical v1 digests, & strict bounded reader parity**:
  Preserve byte-identical Clojure Canonical v1 AST encoding (`[:axiom/canonical-v1 ...]`), UTF-16 code-unit map/set ordering, strict EDN escaping, raw-byte `sha256-bytes`, and structured `digest` parity. Separate tagged structs ensure Axiom `nil`, `false`, `[]`, `()`, `#{}`, and `{}` are never conflated with `CL:NIL`. Strict EDN reading enforces `max-bytes = 262144`, `max-depth = 32`, `max-nodes = 20000`, strict UTF-8 / unpaired-surrogate rejection, character literal rejection, and `#` tag/dispatch rejection (other than `#{...}`).
- **R3 — Compile-time closed schema validation (`defschema`) & `lang-spec`**:
  Define closed-world data schemas with compile-time duplicate-key detection and machine-readable catalog introspection exposed via `axiom lang-spec --format edn|json`.
- **R4 — Pure bounded homoiconic `.axl` Meta-Harness Lisp & macro DSL**:
  Never call host `cl:read` or `cl:eval` on consumer inputs (`*read-eval* nil` everywhere). Parse `.axl` modules via a custom bounded reader (`cl/src/reader.lisp`) supporting quote, quasiquote, unquote, unquote-splicing, symbols, and lists alongside strict EDN data structures. Evaluate `.axl` modules and stdlib macros (`defspec`, `defobligation`, `deffault-matrix`, `deftask`, `defrule`, `definvariant`, `defgate`, `defharness`, `lower-v1-scenario`) inside a pure, step-bounded interpreter (`max-steps = 100000`, `max-macro-depth = 64`, `max-call-depth = 64`, `max-eval-depth = 512`), lowering every module strictly to Canonical v1 data (`check-strict-data!`).
- **R5 — Kleene $K_3$ 3-valued stratified Horn-clause & invariant engine**:
  Provide a 3-valued logic (`:satisfied` / `:unknown` / `:violated`), pattern unification over `:?var` terms, compile-time stratification checking rejecting negative recursion cycles (`:invalid` exit `4`), open-world `:required-observations` guards, non-vacuous `:forall` domain checks (`:missing-domain-observations`), structured proof/counterexample trees, claim quarantine, and 7 obligation kinds (`:test-suite`, `:simulation`, `:property`, `:fault-matrix`, `:trace-invariant`, `:horn-goal`, `:model-check`).
- **R6 — Spec `0001` offline kernel CLI parity**:
  Support `validate`, `evaluate` (`0` allow, `2` deny, `3` defer; works on `.edn` v1 scenarios, `.axl` lowered v1 scenarios, and `.axl`/`.edn` v2 meta-harnesses), `status`, `next`, and `explain` with `--format edn|json` and exact Clojure exit codes (`0`/`2`/`3`/`4`/`5`).
- **R7 — Spec `0002` durable SQLite store & hash-chained ledger parity**:
  Implement SQLite3 access via `sb-alien` (`libsqlite3.so.0`), `PRAGMA busy_timeout=5000`, `PRAGMA journal_mode=WAL`, forward-only schema migrations `v1..v5`, exact `chain-digest` (`(digest (dissoc stored-env :prev/hash))`), snapshot equivalence verification & fallback, `replay` (`--ledger`/`--bundle`/`--through`), and `export-bundle`, maintaining bidirectional SQLite DB read/write compatibility with Clojure.
- **R8 — Spec `0003` local Git, raw artifact digest, & diagnostic runner parity**:
  Implement `observe-git` (`git -C` subprocess sequence with `NOFOLLOW_LINKS` `sb-posix:lstat` / `sb-posix:readlink`, lexical path-traversal and unsafe symlink classification), `digest` (raw bytes + media type validation), and `run` (embedded `resources/axiom/run-registry.edn`, typed slots, shell-metachar rejection, timeout/output-cap enforcement).
- **R9 — Spec `0004` GET-only GitHub observer & advisory `check-pr` parity**:
  Implement `observe-github` and `check-pr` with closed-map schema validation, producer/trust coupling, `Link` pagination completeness invariants, bounded retries, SHA-bound ETag caching, offline `AXIOM_GITHUB_FIXTURES` support, and GET-only live `/usr/bin/curl` transport (no redirect following).
- **R10 — Spec `0005` enforced gate, check publication, & governance parity**:
  Implement `gate`, `publish-check`, and `policy-approve` with R8 capability gating, policy digest pinning, candidate-branch source rejection, anti-bypass/title-independence checks, forged `:trust/remote-ci` detection, offline `AXIOM_GATE_FIXTURES` + `fake-checks-api`, and `AXIOM_GATE_LEDGER` recording.
- **R11 — Spec `0006` supervised execution (`run-task`) parity**:
  Implement `run-task --task TASK-EDN --adapter fake|process` with `BEGIN IMMEDIATE` leases/fencing, transactional outbox, prompt-escape quarantine, filesystem worktree confinement & diff, credential env scrubbing, post-step raw byte `sha256-bytes` content-digest verification, pinned-recipe execution, patch admission, and fake PR publication authorization.
- **R12 — Untouched Clojure oracle, parity suite, & self-hosting governance**:
  Keep `src/axiom/**` untouched and preserve `LICENSE`. Verify parity against Clojure via unit tests (`cl/test/run-tests.lisp`), differential tests (`test/axiom/cl_parity_test.clj`), `./scripts/check` gates, and a genuine Clojure-supervised `run-task --adapter process` governance artifact (`docs/self-hosting/spec-0007-cl-governance.md`).
- **R13 — Circuit Breaker Meta-Harness Development Showcase (`examples/circuit-breaker/`, Amendment A1)**:
  Authorized by owner instruction (`2026-12-16`): provide an end-to-end runnable showcase in `examples/circuit-breaker/` demonstrating custom project `.axl` domain macro authoring (`defcb-harness`), topological task planning (`next`/`status`), Kleene $K_3$ trace invariants and symbolic counterexample querying (`:defer` -> `:deny` -> `:allow`), claim quarantine, Spec-0001 lowering (`lower-v1`), and Spec-0006 supervised process execution (`run-task --adapter process`) over a dependency-free circuit breaker reference implementation.

## Explicit boundaries

- Pure core Common Lisp packages never perform file I/O, spawn subprocesses, make network calls, or call SQLite; all side effects reside in explicit adapters, `supervisor.lisp`, and `cli.lisp`.
- Simulation/test/trace obligations summarize supplied evidence; they do not claim formal theorem-proving completeness beyond bounded verification.
- The Clojure implementation (`src/axiom/**`) remains side-by-side in this spec as the verification oracle until full transition acceptance.
