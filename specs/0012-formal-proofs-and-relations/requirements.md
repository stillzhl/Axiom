# 0012 — Formal Symbolic Proofs, Grounded Logic Builtins, and Finite Relation Tables

## Provenance & Scope

- **Authorized by**: Repository owner (`stillzhl`) as a bounded meta-capability extension to Axiom.
- **Consumer neutrality**: All specifications, source modules, tests, and example models in this repository MUST remain strictly domain-neutral and synthetic (`synth-*`, `spec-0012-*`). Consumer-specific theorems, schemas, domain protocols, and evidence live exclusively in consumer repositories.
- **Workflow gate**: Per project workflow rules, declarative `.axl` meta-harness models (`examples/formal-meta-capabilities/{01-bootstrap-defer,02-adversarial-counterexamples-deny,03-verified-target-allow}.axl`) are authored and machine-validated before any Lisp implementation edits begin, and reviewed by Claude Opus 5.5 prior to transitioning into implementation.
- **Status**: Draft specification revised per `.axl` review feedback; awaiting re-audit and Claude Opus 5.5 approval.

## Problem Statement

Axiom currently evaluates stratified Kleene K3 Horn rules with basic comparisons, finite trace invariants, and local/CI evidence envelopes. Consumers needing (1) unbounded symbolic verification (inductive invariants, rational timing inequalities, bitvector/integer equivalence), (2) arithmetic or quorum/cardinality calculations inside Horn rules, or (3) finite Cartesian table completeness checks currently have to maintain external Python scripts or duplicated Lisp checkers outside Axiom.

Spec 0012 adds those three domain-neutral **meta-capabilities** directly to Axiom while preserving Axiom's core invariants: pure `:cl`-only core packages, explicit bounded subprocess adapters, zero consumer-code `eval`, and fail-closed exit codes.

## Functional & Safety Requirements

### R1 — Pure Core Boundary & Static Purity Enforcement

- All expression validation, type-checking, SMT-LIB2 lowering, solver S-expression response/model parsing, Kleene K3 arithmetic/set evaluation, and finite Cartesian relation evaluation MUST live in pure `:cl`-only core packages:
  - `axiom.logic` (`src/logic.lisp`)
  - `axiom.relation` (`src/relation.lisp`)
  - `axiom.smt` (`src/smt.lisp`)
  - `axiom.axl` (`src/axl.lisp`)
  - `axiom.harness` (`src/harness.lisp`)
- Core modules MUST contain zero file I/O, zero subprocesses, zero sockets, zero FFI, and zero `cl:eval` (`*read-eval* nil` everywhere).
- Static scans in `test/spec-0004-github-test.lisp` MUST be extended incrementally as each new core module is added (`src/relation.lisp` in `T2`, `src/smt.lisp` in `T3`) and cover all 5 core modules. For `src/relation.lisp` and `src/smt.lisp`, static scans MUST additionally forbid `with-open-file`, `(open `, `probe-file`, `delete-file`, `(load `, `uiop:`, `sb-ext:`, `intern`, and `read-from-string` unless `*read-eval*` is lexically bound to `nil`, and MUST assert their `defpackage` `:use`s only `:cl`.

### R2 — Declarative Symbolic Proofs, Witnesses, and Mutants

- Support pure Canonical v1 formal declarations (`defproof`, `defwitness`, `defmutant`, `defformal-suite`) and v2 meta-harness obligation kind `:formal-proof`.
- Supported sorts: `:int`, `:real`, `:bool`, and `[:bitvec N]` (`1 <= N <= 256`). Implicit `:int`/`:real` coercion is forbidden and MUST fail with `:invalid` (exit `4`); conversions require explicit `to_real` / `to_int` / `is_int`, and bitvector-integer equivalence uses explicit `bv2nat` / `[:int2bv N x]`.
- Exact supported operator matrix and size caps (`:bigint` digits, `:pow2` exponent, AST nodes, emitted SMT-LIB2 bytes, JSON `--blob` depth/size) are defined authoritatively in [design.md §3](design.md#3-pure-smt-lib2-compiler--response-parser-axiomsmt).
- Supported pure expression constructors include:
  - Exact arbitrary-precision integer constructors: `[:pow2 k]`, `[:bigint "..."]`.
  - Exact rationals: `[:rat num den]` (`den > 0`).
  - Typed Boolean, `:int`, `:real`, conversion, and `[:bitvec N]` operators over matching sorts, plus `[:ite c t e]` and lexically shadowed `[:let [[v expr] ...] body]`.
  - Cardinality helpers: `[:count-true e1 ...]`, `[:at-least k e1 ...]`, `[:majority e1 ...]`.
  - **Unbounded first-order quantifiers**: `[:forall [[v sort] ...] body]` and `[:exists [[v sort] ...] body]`. Because these quantifiers are unbounded (not bounded finite loops), Z3 may legitimately return `unknown`, which MUST fail closed as `:defer` (`:reason :solver-unknown`, exit `3`).
- External structural inputs (for AST/schema equivalence suites) are supplied explicitly via CLI `--blob name=path`, exposed to AXL as pure immutable maps (`*inputs*` mapping `name` to `{:text "..." :sha256 "sha256:..."}`), together with pure `json-parse` (with bounded depth and byte caps), a pure `sha256` text builtin (so frame digests can be pinned over file slices), and a configurable AXL evaluation step budget so equivalence models remain 100% I/O-free.
- **Check discipline & `:formal-proof` execution paths**:
  - `:proof`: (1) premise non-vacuity (`premise` -> `sat`), (2) negated conclusion (`(and premise (not conclusion))` -> `unsat`).
  - `:witness`: reachability (`(and premise conclusion)` -> `sat`).
  - `:mutant` (adversarial negative control): (1) premise non-vacuity (`premise` -> `sat`), (2) negated conclusion (`(and premise (not conclusion))` -> `sat`).
  - Exact verdict, reason, and exit code for every `(declaration kind × check phase × solver outcome)` combination MUST follow the single authoritative decision table in [design.md §3](design.md#authoritative-decision-table--suite-precedence).
  - Each `(check-sat)` check executes as a separate standalone SMT-LIB2 script expecting exactly one status token; the verdict comes strictly from the first `(check-sat)` run. `(get-model)` is executed ONLY in a second bounded query after `sat` when model extraction is requested, and `(get-info :reason-unknown)` is queried ONLY after `unknown`; if a second run returns a different status, classify it as `:operational` (`:reason :nondeterministic-solver`, exit `5`). Note: SMT-LIB2 `div`/`mod` are Euclidean and division by zero is total-but-unspecified (`bvudiv` by `0` returns all-ones), differing from `axiom.logic`'s truncating `:quot`/`:rem` (`:invalid`); specs SHOULD add explicit divisor `!= 0` premises.
  - Harness `:formal-proof` evaluation supports two explicit paths:
    - **(a) Live solver path**: CLI commands (`axiom prove`, `axiom evaluate`, `axiom agent-gate`) construct the bounded Z3 adapter when `--z3` is configured and pass an explicit `solve-fn` into the harness evaluator.
    - **(b) Offline evidence path**: When no live `solve-fn` is supplied, `:formal-proof` evidence is accepted ONLY when it carries matching canonical digests over `(declaration AST, emitted SMT-LIB2 script, exact pinned Z3 version)`; missing version pin -> `:defer` (`:unpinned-solver`, exit `3`), stale or mismatched digest -> `:defer` (`:stale-evidence`, exit `3`), malformed evidence record -> `:invalid` (exit `4`).
- Duplicate declaration IDs within a suite MUST raise `:invalid` (exit `4`).

### R3 — Explicit Bounded Z3 Subprocess Adapter

- `axiom.adapters.z3` (`src/adapters/z3.lisp`) executes `z3 -smt2` exclusively through `axproc:run-bounded-program`.
- Enforce strict per-query solver timeout (`:timeout-ms`), outer process wall-clock timeout, stdout/stderr byte caps, `(get-info :reason-unknown)` capture on `unknown`, and exact solver version pin (`--require-z3-version`).
- **Unpinned Z3 runs CANNOT reach `:allow` in `axiom evaluate` or `axiom agent-gate`.** If `--require-z3-version` is omitted on an admission gate evaluation, the proof obligation fails closed as `:defer` (`:reason :unpinned-solver`, exit `3`). If a pin is supplied and does not match Z3's reported `X.Y.Z` version, it fails closed as `:operational` (`:reason :version-mismatch`, exit `5`).
- Support an injectable `solve-fn` parameter for deterministic offline unit tests without requiring a live solver binary.
- Missing binary, solver version mismatch, solver timeout, process timeout, cancellation, output-cap breach, non-zero exit, malformed SMT-LIB2 solver output, or unsupported model value forms (`lambda`, `as-array`) MUST fail closed as `:operational` (exit `5`) and MUST NEVER admit a proof or action. Non-timeout `unknown` results fail closed as `:defer` (`:reason :solver-unknown`, exit `3`).

### R4 — Grounded Arithmetic & Set/Quorum Builtins in `axiom.logic`

- Add grounded evaluation form `[:is ?out expr]` in stratified Kleene K3 Horn rules and trace invariants:
  - `?out` counts as bound ONLY **after** the `[:is ?out expr]` literal; all variables referenced inside `expr` MUST be bound by earlier positive literals.
  - `int64` arithmetic: `:+`, `:-` (unary and n-ary), `:*`, `:quot` (truncating toward zero), `:rem` (truncating remainder matching `:quot`), `:abs`, `:min`, `:max`.
  - Collection cardinality: `[:count coll]` over sets and vectors.
- Add boolean set builtins:
  - `[:subset? a b]` over sets.
  - `[:majority voters acked]` where `2 * |voters ∩ acked| > |voters|` (exact integer arithmetic).
- Soundness and fail-closed rules:
  - Any ungrounded input argument yields `:unknown` (preserving Kleene K3 monotonicity) without binding `?out`.
  - Division or remainder by zero, or `int64` arithmetic overflow/underflow (explicitly including `:abs`, unary `:-`, and `[:quot int64-min -1]` on `+int64-min+`), MUST signal `:invalid` (exit `4`) — **NEVER `:violated`** (so surrounding `(not ...)` can never flip an arithmetic error into `:satisfied` or approval) and NEVER wrapping silently.

### R5 — Finite Cartesian Relation-Table Engine

- `axiom.relation` (`src/relation.lisp`) compiles and validates finite homogeneous distinct `:domains` (Cartesian product bounded by `<= 4096` cases), typed `:observations` (`:nat`, `:int`, `:bool`, `:text`, `:kw`, `:ids`, `:names`), and typed boolean `:invariants` over `and`, `or`, `not`, `implies`, `=`, `not=`, `<`, `<=`, `>`, `>=`, `+`, `-`, `*`, `member`, `subset?`, `majority`, and `count`.
- Exact validation and decision precedence:
  - Schema mismatch, unknown column, non-homogeneous/duplicate domain values, out-of-domain observation value, duplicate domain tuple, `observed > expected`, or Cartesian product `> 4096` MUST raise `:invalid` (exit `4`) **before evaluating any invariant**.
  - Scan rows in canonical deterministic order and invariants in declaration order so the reported `:witness` is deterministic.
  - Any row violating an invariant returns `:deny` (exit `2`) with `{:rule <id> :witness <row>}` — concrete violations ALWAYS outrank incomplete coverage.
  - Missing domain tuples (`observed < expected`) with no row violations return `:defer` (`:reason :incomplete-coverage`, exit `3`).
  - Complete valid domain coverage (`observed == expected` and zero violations) returns `:allow` (exit `0`).
- Exposed both as standalone CLI command `axiom check-relation` and as v2 meta-harness obligation kind `:relation-table` (prelude helper `defrelation`).

### R6 — Anti-Spoofing, Deterministic Digests, Exit Codes & `lang-spec`

- **Rule-head spoofing rejection in `axiom.harness`**: `collect-replay-state` MUST reject with `:invalid` (exit `4`) any `:observation-recorded` fact (or top-level `:facts` entry) whose predicate matches a derived rule head defined in `:rules`. This domain-neutral guard prevents untrusted observation payloads from injecting pre-proved derived goals as `:proof/rule :fact` and bypassing `:claim-asserted` quarantine.
- **Deterministic Canonical v1 digests**: Reports and decision digests MUST cover declarations, inputs, all `--blob` SHA-256 digests, exact Z3 version string (when formal proofs are evaluated), and verdicts; identical inputs produce byte-identical reports.
- **Suite precedence & standard Axiom exit codes**:
  - `:invalid` (exit `4`) fails upfront during validation, schema/domain checking, rule-head anti-spoofing, or runtime `:is` arithmetic errors.
  - Across evaluated obligations and declarations in a suite, precedence is strictly: **`:deny` (`2`) > `:operational` (`5`) > `:defer` (`3`) > `:allow` (`0`)**.
  - Exit code meanings:
    - `0`: `:allow` / valid / query success
    - `2`: `:deny` (proof counterexample, vacuous premise, unreachable witness, failed mutant control, or relation invariant violation)
    - `3`: `:defer` (missing observations, incomplete relation coverage, non-timeout solver `unknown`, or unpinned Z3 run in `evaluate`/`agent-gate`)
    - `4`: `:invalid` (malformed input, duplicate IDs, unsupported sort/op, mixed `:int`/`:real` coercion, size-cap breach, domain/count violation, rule-head spoofing, or runtime `:is` arithmetic error)
    - `5`: `:operational` (missing Z3 binary, version pin mismatch, solver timeout, process timeout, output-cap exceeded, non-zero exit, malformed solver output, or unparseable model value such as `lambda`/`as-array`)
- `axiom lang-spec` enumerates all new logic builtins, prelude macros (`defproof`, `defwitness`, `defmutant`, `defformal-suite`, `defrelation`), obligation kinds (`:formal-proof`, `:relation-table`), `json-parse`/`sha256` AXL builtins, and CLI subcommands.
