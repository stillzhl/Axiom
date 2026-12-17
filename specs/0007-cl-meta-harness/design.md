# 0007 — Design: Common Lisp Meta-Harness & Native Runtime

Status: Verified (`2026-12-16`).

## Architecture Overview

Axiom cleanly separates a **pure, immutable Common Lisp core** from **explicit OS/DB/process/network adapters**, compiled via SBCL into a single standalone native binary (`.cache/cl-out/bin/axiom`).

### Package Separation

- **Pure Core (`cl/src/*.lisp`, zero I/O / zero FFI / zero host `eval`)**:
  - `axiom.value`: Condition hierarchy (`axiom-error`), tagged immutable AST structs (`ax-nil`, `ax-bool`, `ax-int`, `ax-str`, `ax-kw`, `ax-sym`, `ax-vec`, `ax-list`, `ax-set`, `ax-map`), order-independent hashing/equality, structural limits (`max-bytes`, `max-depth`, `max-nodes`), and compile-time `defschema` macro + introspection catalog.
  - `axiom.canonical`: Pure-CL FIPS 180-4 SHA-256 (`sha256-bytes`, `digest`), Clojure-identical Canonical v1 encoder with UTF-16 code-unit sorting, strict single-line `edn-str` (no `#:ns{}` maps), deterministic RFC 8259 `json-str`, and strict `json-parse`.
  - `axiom.reader`: Strict UTF-8 decoder (rejecting overlongs and surrogate codepoints), bounded Spec-0001 EDN reader (`read-strict-data`), and bounded `.axl` module reader (`read-axl-module`).
  - `axiom.kernel-v1`: Pure port of `axiom.{contract,world,prover,nomos}` (`evaluate`, `status-report`, `next-report`, `explain-decision`, iterative Kahn DAG check, path/scope/claim rules).
  - `axiom.axl`: Pure step-bounded Lisp interpreter & macroexpander over `ax` values, loading embedded `cl/stdlib/prelude.axl` (`defspec`, `defobligation`, `deffault-matrix`, `deftask`, `defrule`, `definvariant`, `defgate`, `defharness`, `lower-v1-scenario`).
  - `axiom.logic`: Kleene $K_3$ truth algebra, `:?var` pattern unification, stratification cycle detector, open-world vacuous-truth guard, bounded fixpoint solver, and proof tree builder.
  - `axiom.harness`: Spec-0007 `:schema/version 2` meta-harness validator, `:auto` digest binder, claim quarantine, 3-valued evaluation/status/next/explain/query, v1 scenario lowering, `scaffold`, and `lang-spec`.
  - `axiom.git`, `axiom.runner`, `axiom.github`, `axiom.policy`, `axiom.capability`, `axiom.gate`, `axiom.ledger`, `axiom.execute`: Pure ports of Specs `0002`–`0006` over `ax` values.
- **Explicit Adapters & Orchestration (`cl/src/adapters/*.lisp`, `supervisor.lisp`, `cli.lisp`)**:
  - `axiom.adapters.fs`: Symlink-safe filesystem primitives (`sb-posix:lstat`, `sb-posix:readlink`, no-follow copy/delete trees).
  - `axiom.adapters.proc`: Bounded subprocess execution (`sb-ext:run-program :search nil`, `:iso-8859-1` dual pump threads, monotonic deadline timer, `SIGKILL` on timeout/cap overflow).
  - `axiom.adapters.sqlite` & `axiom.adapters.store`: Thin `sb-alien` bindings to `libsqlite3.so.0` + transactional SQLite store (WAL, `busy_timeout=5000`, `BEGIN IMMEDIATE` leases/outbox, migrations `v1..v5`).
  - `axiom.adapters.git`, `axiom.adapters.runner`, `axiom.adapters.github`, `axiom.adapters.checks`, `axiom.adapters.pr`, `axiom.adapters.worktree`, `axiom.adapters.agent`: Explicit I/O adapters enforcing capability/credential/path/timeout boundaries before returning core-validated values.
  - `axiom.supervisor` & `axiom.cli`: Bounded `run-task` loop, CLI flag parsing, EDN/JSON emission, and exact Clojure exit codes (`0`/`2`/`3`/`4`/`5`).

## Key Design Decisions

1. **Tagged Struct AST over Raw CL Conses/Hash-Tables**:
   In Common Lisp, `NIL`, `'()`, and `false` collide, vectors vs lists can confuse EDN readers, and case-sensitive keywords vs uppercase symbols differ. Explicit `ax-*` structs preserve exact Clojure data types, enforce `eq`/`equal` purity, and guarantee 100% byte-identical Canonical v1 SHA-256 digests and EDN/JSON serialization.
2. **UTF-16 Code-Unit Comparator for Canonical v1 Sets & Maps**:
   Clojure sorts encoded Canonical v1 strings with Java `String.compareTo` (UTF-16 code units). `axiom.canonical:utf16<` decodes codepoints above `U+FFFF` into surrogate pairs during comparison so even supplemental Unicode characters sort identically to Clojure/JVM.
3. **Host-Isolated `.axl` Evaluation**:
   Neither `.edn` nor `.axl` files are ever passed to `cl:read` or `cl:eval`. `*read-eval*` is `nil`. Every macro expansion and expression runs inside a bounded AST evaluator (`max-steps = 100000`, `max-macro-depth = 64`, `max-call-depth = 64`, `max-eval-depth = 512`) and must pass `check-strict-data!` before reaching any kernel, logic rule, or CLI serializer.
4. **Runtime-Loaded `libsqlite3` + Native Executable Image**:
   `cl/build.lisp` loads `libsqlite3.so.0` with `:dont-save t` at compile time and calls `ensure-sqlite!` at runtime before `sqlite3_open_v2`, avoiding baked absolute library paths inside `.cache/cl-out/bin/axiom`.
5. **Dual-Stream `:iso-8859-1` Bounded Subprocess Pump**:
   Capturing subprocess stdout/stderr as `:iso-8859-1` characters maps byte-for-byte `0..255` without premature UTF-8 decoding failures, permitting raw SHA-256 digests (`sha256-bytes`) and strict byte caps (`cap + 1` sentinel) under `sb-thread` drainers guarded by monotonic wall-clock timeout.

## Security & Trust Boundaries

- Candidate code/proposals never execute directly inside Axiom (`evaluate-proposal` runs lexical + capability + prompt-escape checks on data only).
- Worker subprocesses scrub inherited and custom environments against `credential-env-pattern`, confine working directories via lexical worktree checks, and cross-check file byte digests (`:content-digest-mismatch`) after execution.
- GitHub adapter uses a single GET-only construction site (zero redirects via `curl` without `--location`) and rejects unauthenticated claims or forged `:trust/remote-ci`.

## Circuit Breaker Showcase (`examples/circuit-breaker/`, Amendment A1)

To demonstrate end-to-end agentic harness development in `.axl` without JVM dependencies:

- **Project-Specific Domain Macro (`defcb-harness`)**: Defined directly inside `.axl` modules using quasiquote/unquote parameterizing `:cooldown-ms`, `:max-half-open-probes`, `:min-sim-seeds`, and `:min-prop-seeds`.
- **3-Task Topological DAG**: `"t-1-state-machine"` -> `"t-2-half-open-guard"` -> `"t-3-fault-campaign"`, surfaced through `./scripts/axiom next` and `./scripts/axiom status`.
- **Stratified $K_3$ Logic & Trace Invariants**: Five Horn rules (`:leaked-open-call`, `:premature-half-open`, `:half-open-stampede`, `:missed-retrip`, `:full-recovery-proved`), four `:forall` trace invariants (`:no-open-leak`, `:cooldown-honored`, `:single-flight-probe`, `:retrip-on-probe-fail`), and a `deffault-matrix` campaign (`:timeout-burst`, `:intermittent-503`).
- **Executable Reference & Walkthrough**: Dependency-free Python 3.12 `CircuitBreaker` state machine + deterministic simulator (`examples/circuit-breaker/src/circuit_breaker.py`) exercised by `examples/circuit-breaker/run-walkthrough.sh` through bootstrap `:defer`, buggy counterexample `:deny` + `query`, verified `:allow`, `lower-v1`, and supervised `run-task --adapter process`.
