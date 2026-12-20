# Axiom `.axl` Meta-Harness Language & Native Common Lisp Runtime

Axiom runs as a **Java-free standalone native executable** compiled with SBCL
(`.cache/cl-out/bin/axiom`, zero JVM / zero Quicklisp dependencies) and
provides the homoiconic **`.axl` symbolic meta-harness DSL**. Coding agents can
author project-specific verification harnesses declaratively in `.axl`—capturing
specifications, required runtime/simulation observations, stratified Horn-clause
invariants, and fault-injection matrices—without ever evaluating arbitrary host
code as policy.

## Architecture & Pure-Core Boundary

The Common Lisp runtime strictly enforces Axiom's trust split:

- **Pure core (`src/*.lisp`, `:cl` only, zero I/O or host `eval`)**:
  - `value.lisp`, `canonical.lisp`, `reader.lisp`: immutable tagged AST structs
    (keeping `nil`, `false`, `[]`, `()`, `#{}`, and `{}` disjoint), FIPS 180-4
    SHA-256, Canonical v1 encoding with UTF-16 code-unit set/map sorting, and
    strict bounded EDN/AXL readers (`*read-eval* nil` everywhere; character
    literals and non-set `#` dispatches rejected).
  - `kernel-v1.lisp`: Spec `0001` evaluator (`validate`, `evaluate`, `status`,
    `next`, `explain`) producing canonical deterministic `:decision/id` hashes.
  - `axl.lisp` + embedded `stdlib/prelude.axl`: step-bounded pure Lisp
    interpreter & hygienic macroexpander (`max-steps = 100000`,
    `max-macro-depth = 64`, `max-call-depth = 64`, `max-eval-depth = 512`)
    lowering modules strictly to Canonical v1 data (`check-strict-data!`).
  - `logic.lisp`: Kleene $K_3$ 3-valued stratified Datalog engine.
  - `harness.lisp`: `:schema/version 2` validator, `:auto` digest binding, claim
    quarantine, obligation evaluator, counterexample explainer, query engine,
    Spec-0001 lowering, templates (`scaffold`), and machine-readable catalog
    (`lang-spec`).
  - `git.lisp`, `runner.lisp`, `github.lisp`, `policy.lisp`, `capability.lisp`,
    `gate.lisp`, `ledger.lisp`, `execute.lisp`: pure Spec `0002`–`0006` kernel
    modules.
- **Explicit adapters & CLI (`src/adapters/*.lisp`, `src/supervisor.lisp`, `src/cli.lisp`)**:
  - Symlink-safe filesystem primitives (`lstat`/`readlink`), bounded dual-stream
    subprocesses with `SIGKILL` deadlines, thin `sb-alien` FFI bindings to
    `libsqlite3.so.0` (WAL + `BEGIN IMMEDIATE` leases/outbox + forward schema
    migrations `v1..v5`), GET-only `curl` GitHub observer, isolated worktrees,
    process supervisor, and CLI (`0`/`2`/`3`/`4`/`5`, `--format edn|json`).

## `.axl` Language Reference

Introspect the live schema, forms, and bounds directly from the binary:

```sh
./scripts/axiom lang-spec --format json
```

### Bounded Interpreter Forms & Pure Builtins

- **Special forms**: `quote`, `quasiquote` (with `~expr` unquote and `~@expr`
  unquote-splicing), `if`, `do`, `let`, `fn`, `def`, `defmacro`, `cond`, `and`,
  `or`, `when`, `case`.
- **Pure builtins**: `+`, `-`, `*`, `=`, `not=`, `<`, `<=`, `>`, `>=`, `not`,
  `nil?`, `boolean?`, `integer?`, `string?`, `keyword?`, `symbol?`, `vector?`,
  `list?`, `set?`, `map?`, `coll?`, `seq?`, `empty?`, `count`, `first`,
  `second`, `rest`, `nth`, `conj`, `assoc`, `dissoc`, `get`, `get-in`,
  `contains?`, `keys`, `vals`, `merge`, `into`, `concat`, `vec`, `set`,
  `map`, `filter`, `reduce`, `some`, `every?`, `str`, `subs`, `starts-with?`,
  `ends-with?`, `name`, `namespace`, `keyword`, `symbol`, `sha256`.

### Standard Meta-Harness DSL (`stdlib/prelude.axl`)

- `(defspec id revision status & kvs)` — declares a versioned specification
  unit (`:verified`, `:draft`, etc.).
- `(defobligation id kind & kvs)` — declares a requirement under one of the
  **7 obligation kinds**:
  1. `:test-suite` — bounded unit/integration test suite run evidence.
  2. `:simulation` — deterministic simulation suite profile & pass count.
  3. `:property` — property-based / fuzzing campaign evidence.
  4. `:fault-matrix` — discrete fault-injection scenario matrix (requiring
     explicit `:scenarios` vector of scenario tokens).
  5. `:trace-invariant` — safety invariant evaluated over recorded trace facts.
  6. `:horn-goal` — derived goal queried under the $K_3$ logic engine.
  7. `:model-check` — bounded state-space model check evidence.
- `(deffault-matrix id & kvs)` — expands fault scenarios cleanly (e.g.,
  generating `:fault-matrix` obligations from parameterized dimensions such as
  partitions, restarts, and message reorderings).
- `(deftask id & kvs)` — binds specifications, changed file scopes, and
  obligations to candidate changes.
- `(defrule id & kvs)` / `(definvariant id & kvs)` — defines logic rules
  (`:head`, `:body`, `:strata`) and `:forall` quantified safety invariants
  yielding concrete counterexamples on violation.
- `(defgate id & kvs)` — binds pre-merge / task policy gates.
- `(defharness project-id & kvs)` — constructs a normalized `:schema/version 2`
  meta-harness map (supports `:digest :auto` for deterministic input digests).
- `(lower-v1-scenario m)` — lowers declarative `.axl` structures directly to
  Spec-0001 v1 candidate/world EDN.

## Kleene $K_3$ Stratified Logic, Open-World Guards & Quarantine

- **3-Valued Algebra**: rules, invariants, and goals evaluate to
  `:satisfied` (`TRUE`), `:unknown` (`INDETERMINATE`), or `:violated` (`FALSE`)
  over `:?var` pattern terms.
- **Compile-Time Stratification**: dependency graphs containing negative
  recursion cycles (`not` / `:not` across mutually recursive predicates) are
  rejected fail-closed with `:invalid` (exit `4`) before evaluation.
- **Open-World Non-Vacuity Guards**: `:forall` invariants and quantified goals
  must match observed domain facts declared under `:required-observations`. If
  required domain facts are absent, the verdict is `:defer` (`:missing-domain-observations`,
  exit `3`) rather than vacuously `:allow`.
- **Claim Quarantine**: events typed `:claim` are retained in
  `:quarantined-claims` for auditability and **never** discharge obligations,
  fault-matrix cells, or logic rules.
- **Fault Matrices & Proof Trees**: violations of `:invariant` rules or
  `:horn-goal` checks yield `:deny` (exit `2`) together with structured proof /
  counterexample derivation trees.

## CLI Workflow Examples

```sh
# 1. Inspect runtime language specification as JSON
./scripts/axiom lang-spec --format json

# 2. Scaffold a distributed-systems starter harness & validate it
./scripts/axiom scaffold --template distributed-systems --project-id my-dist-proj > starter.axl
./scripts/axiom validate --input starter.axl

# 3. Inspect macroexpanded AST forms
./scripts/axiom macroexpand --input examples/synthetic-meta-harness/dist-consensus-allow.axl

# 4. Evaluate .axl modules (exits: 0 allow, 2 deny, 3 defer, 4 invalid, 5 operational)
./scripts/axiom evaluate --input examples/synthetic-meta-harness/dist-consensus-allow.axl
./scripts/axiom evaluate --input examples/synthetic-meta-harness/dist-consensus-split-brain-deny.axl
./scripts/axiom evaluate --input examples/synthetic-meta-harness/dist-consensus-missing-trace-defer.axl

# 5. Query derivations directly with proof trees
./scripts/axiom query --input examples/synthetic-meta-harness/dist-consensus-split-brain-deny.axl \
  --goal '[:two-leaders 7]' --format json

# 6. Lower an .axl module to Spec-0001 v1 EDN and evaluate it with the v1 kernel
./scripts/axiom lower-v1 --input examples/synthetic-meta-harness/v1-lowered-allow.axl > lowered.edn
./scripts/axiom evaluate --input lowered.edn
```

## End-to-End Example: Circuit Breaker (`examples/circuit-breaker/`)

For a complete, runnable project walkthrough showing how coding agents pair
custom domain macros (`defcb-harness`), task DAG planning (`next`), symbolic
trace debugging (`query` over $K_3$ counterexamples), verified admission,
Spec-0001 lowering (`lower-v1`), and supervised worker execution
(`run-task --adapter process`), run:

```sh
./examples/circuit-breaker/run-walkthrough.sh
```

See [examples/circuit-breaker/README.md](../examples/circuit-breaker/README.md)
for details of each stage and `src/circuit_breaker.py`.
