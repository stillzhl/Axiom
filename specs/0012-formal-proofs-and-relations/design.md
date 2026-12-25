# 0012 — Design

## Architecture & Purity Boundaries

Spec 0012 extends Axiom along its existing strict separation between the pure Common Lisp core and explicit side-effecting adapters:

```text
Pure Core (:cl only, zero I/O, zero eval)
  src/logic.lisp      — grounded :is arithmetic, :count, :subset?, :majority (K3)
  src/relation.lisp   — finite Cartesian domain compiler & deterministic row-invariant evaluator
  src/smt.lisp        — typed symbolic AST validator, DAG-shared SMT-LIB2 emitter, bounded parser
  src/axl.lisp        — pure json-parse & sha256 builtins, configurable step budget, *inputs* map
  src/harness.lisp    — :formal-proof/:relation-table obligations, rule-head anti-spoofing, lang-spec
  stdlib/prelude.axl  — defproof, defwitness, defmutant, defformal-suite, defrelation

Explicit Adapters & Orchestration
  src/adapters/z3.lisp — bounded z3 -smt2 subprocess runner via axproc:run-bounded-program
  src/cli.lisp         — `axiom prove`, `axiom check-relation`, `--blob`, `--require-z3-version`
  build.lisp           — compile order updated for relation.lisp, smt.lisp, adapters/z3.lisp
```

`src/relation.lisp` and `src/smt.lisp` MUST declare `defpackage` with `(:use #:cl)` only. Static scans in `test/spec-0004-github-test.lisp` reject `with-open-file`, `(open `, `probe-file`, `delete-file`, `(load `, `uiop:`, `sb-ext:`, `intern`, and `read-from-string` unless `*read-eval*` is lexically bound to `nil` (in addition to existing socket/FFI/`cl:eval` bans).

## 1. Grounded Arithmetic & Set/Quorum Builtins (`axiom.logic`)

### Syntax & Binding Order
- `[:is ?out expr]` — computes `expr` when all variables inside `expr` are already grounded by **earlier positive literals** in the rule body, then binds `?out` (if unbound) or unifies against `?out`'s existing ground value.
  - `?out` counts as bound **only after** the `[:is ?out expr]` clause (it cannot ground variables inside its own `expr`).
  - Integer expressions (`int64` checked): `[:+ a b ...]`, `[:- a]`, `[:- a b ...]`, `[:* a b ...]`, `[:quot a b]`, `[:rem a b]`, `[:abs a]`, `[:min a b ...]`, `[:max a b ...]`.
  - `:quot` and `:rem` are **truncating** toward zero (matching Common Lisp `truncate`, so `(:quot -7 3) = -2`, `(:rem -7 3) = -1`, and `a = b * quot + rem`).
  - Cardinality expression: `[:count coll]` where `coll` is an `ax-set` or `ax-vec`.
- `[:subset? a b]` — boolean predicate over two `ax-set` values (true iff every element of `a` is in `b`).
- `[:majority voters acked]` — boolean predicate over two `ax-set` values (true iff `2 * |voters ∩ acked| > |voters|`, using exact integer arithmetic without floating point).

### Kleene K3 & Fail-Closed Semantics
- If any variable in `expr` or any operand to `:subset?`/`:majority` is ungrounded, return `:unknown` without binding `?out` (preserving Kleene K3 monotonicity).
- **Runtime arithmetic errors NEVER return `:violated`**: if a divisor in `:quot`/`:rem` is `0`, or any intermediate/output integer falls outside `[+int64-min+, +int64-max+]` — explicitly including `[:abs int64-min]`, `[:- int64-min]`, and `[:quot int64-min -1]` — signal `:invalid` (exit `4`). Returning `:violated` would allow a surrounding `(not ...)` clause to flip an error into `:satisfied` and approve unsafe traces.
- `[:is ...]`, `:subset?`, and `:majority` are registered in `+builtin-ops+` so stratification rejects them in rule heads and skips them cleanly when computing predicate dependency strata.

## 2. Finite Cartesian Relation-Table Engine (`axiom.relation`)

### Canonical v1 Data Schema
```clojure
{:schema/version 1
 :id "synth-grid"
 :domains {:mode [:a :b] :replica [1 2 3]}
 :observations {:quorum :bool :voters :ids :acked :ids :label :text}
 :invariants [{:id "inv-quorum-valid"
               :assert [:implies :quorum [:majority :voters :acked]]}]}
```

- **Column types**: `:nat`, `:int`, `:bool`, `:text`, `:kw`, `:ids` (set of `:nat`), `:names` (set of `:text`). Empty sets are compatible with `:ids` and `:names`. Every column referenced in an invariant MUST be declared in `:domains` or `:observations` (else `:invalid`, exit `4`).
- **Bounds**: `expected = product(|d| for d in domains) <= 4096`. Each domain vector must be non-empty, homogeneous, and duplicate-free.
- **Expression typing**: Type-checked at compile time before inspecting any row. Operators: `:and`, `:or`, `:not`, `:implies`, `:=`, `:not=`, `:<`, `:<=`, `:>`, `:>=`, `:+`, `:-`, `:*`, `:member`, `:subset?`, `:majority`, `:count`. Arithmetic checks `int64` bounds and raises `:invalid` (exit `4`) on overflow/underflow.
- **Deterministic evaluation order**:
  1. Validate model and reject `observed > expected` **upfront** before evaluating any invariant (`:invalid`, exit `4`).
  2. Validate every observation row against declared column schemas and finite domains; reject out-of-domain values or duplicate domain tuples (`:invalid`, exit `4`).
  3. Sort validated rows canonically by their domain tuple key, and evaluate compiled invariants in declaration order (column scans in declaration order). On the first failure, return `:deny` (exit `2`) with `{:rule rule-id :witness row}` (outranks incomplete coverage and guarantees a deterministic witness).
  4. If no invariant fails and `observed < expected`, return `:defer` (exit `3`) with `:reason :incomplete-coverage`.
  5. Otherwise (`observed == expected` and zero violations) return `:allow` (exit `0`).
- **Report fields**: `:mode :bounded-observation`, `:model`, `:model-digest`, `:rows-digest`, `:expected`, `:observed`, `:result`, `:rules`, optional `:counterexample` (`{:rule ... :witness ...}`), optional `:reason`.
- **Harness integration**: Obligation kind `:relation-table` references inline `:relation` or table ID plus observation `:rows` (or observation-event facts) and maps `:allow` -> `:satisfied`, `:defer` -> `:unknown`, `:deny` -> `:violated`.

## 3. Pure SMT-LIB2 Compiler & Response Parser (`axiom.smt`)

### Canonical v1 Declaration Schemas
```clojure
(defproof "synth-inductive-step"
  :sorts {:x :int :y :int :rate :real :mask [:bitvec 8]}
  :premise [:and [:>= :x 0] [:>= :y 0]]
  :conclusion [:>= [:+ :x :y] 0])

(defwitness "synth-reachable"
  :sorts {:x :int}
  :premise [:>= :x 0]
  :conclusion [:= :x 3])

(defmutant "synth-broken-bound"
  :sorts {:x :int}
  :premise [:>= :x 0]
  :conclusion [:> :x 5])

(defformal-suite "synth-suite"
  :declarations [...]
  :timeout-ms 20000)
```

### Exact Sort & Operator Matrix

Implicit `:int`/`:real` coercion is **forbidden**; mixing `:int` and `:real` without explicit `to_real`/`to_int` MUST signal `:invalid` (exit `4`). Unknown sorts, arity mismatches, or out-of-range bitvector widths MUST signal `:invalid` (exit `4`).

| Category | Sorts / Domain | Supported Operators & Forms |
| --- | --- | --- |
| Sorts | Declarations | `:int`, `:real`, `:bool`, `[:bitvec N]` (`1 <= N <= 256`) |
| Core / Boolean | `:bool` / polymorphic | `and`, `or`, `not`, `implies`, `iff`, `=`, `not=`, `distinct`, `[:ite c t e]`, `[:let [[v expr] ...] body]` |
| Integer | `:int` | literals, `[:pow2 k]`, `[:bigint "..."]`, unary/n-ary `+`, `-`, `*`, `div`, `mod`, `abs`, `<`, `<=`, `>`, `>=` |
| Rational / Real | `:real` | `[:rat num den]` (`den > 0`), unary/n-ary `+`, `-`, `*`, `/`, `<`, `<=`, `>`, `>=` |
| Int/Real Conversion | `:int` ↔ `:real` | `to_real` (`:int -> :real`), `to_int` (`:real -> :int`), `is_int` (`:real -> :bool`) |
| Bitvector | `[:bitvec N]` (`1 <= N <= 256`) | `[:bv val width]`, `bvadd`, `bvsub`, `bvmul`, `bvudiv`, `bvurem`, `bvsdiv`, `bvsrem`, `bvshl`, `bvlshr`, `bvashr`, `bvand`, `bvor`, `bvxor`, `bvnot`, `bvneg`, `extract` (`[:extract hi lo x]`), `concat`, `zero_extend` (`[:zero_extend k x]`), `sign_extend` (`[:sign_extend k x]`), unsigned compares (`bvult`, `bvule`, `bvugt`, `bvuge`), signed compares (`bvslt`, `bvsle`, `bvsgt`, `bvsge`), `bv2nat` (`[:bitvec N] -> :int`), `[:int2bv N x]` (`:int -> [:bitvec N]`) |
| Cardinality | `:bool` args -> `:int` / `:bool` | `[:count-true e1 ...]`, `[:at-least k e1 ...]`, `[:majority e1 ...]` |
| Quantifiers | **Unbounded** first-order | `[:forall [[v sort] ...] body]`, `[:exists [[v sort] ...] body]` (may return `unknown` -> `:defer`, exit `3`) |

> **Division semantics difference (`axiom.smt` vs `axiom.logic`)**: In SMT-LIB2, integer `div`/`mod` are **Euclidean** (`0 <= mod < |b|`), integer division by `0` is total-but-unspecified, and `bvudiv`/`bvurem` by `0` return all-ones / the dividend. This differs from `axiom.logic`'s **truncating** `:quot`/`:rem` (which signal `:invalid` on divisor `0`). Formal specs SHOULD guard every divisor with an explicit `[:not= d 0]` premise (and `axiom.smt` may emit a diagnostic lint when a divisor is unguarded).

### Size Caps (Fail Closed with `:invalid`, exit `4`)

| Limit | Maximum |
| --- | --- |
| `[:bigint "..."]` decimal digits | `4096` digits (optional leading `-`) |
| `[:pow2 k]` exponent | `0 <= k <= 1024` |
| Normalized AST nodes per declaration | `65536` nodes |
| Emitted SMT-LIB2 script size per query | `4194304` bytes (`4 MiB`) |
| `--blob` raw file size | `4194304` bytes (`4 MiB`) |
| `json-parse` nesting depth | `64` levels |
| `[:bitvec N]` width | `1 <= N <= 256` |

### Safe, Subterm-Shared SMT-LIB2 Lowering (Injection-Free)
- All identifiers (declaration names, variables, `let`-bindings, quantifier variables) are validated against a strict ASCII identifier pattern and deterministically mangled into safe SMT-LIB2 symbols (`sym_<hex-or-safe>`). Arbitrary raw SMT-LIB2 strings are NEVER interpolated into commands.
- **Lexical `let` shadowing**: Each `let`-bound variable is mangled with a fresh monotonic scope counter (`sym_<name>_<n>`) so nested `let` bindings cleanly shadow globals or outer bindings of the same name without aliasing.
- **Subterm sharing**: Repeated AST subterms (common in multi-step symbolic transition traces, e.g. ~18+ steps) are factored once via SMT-LIB2 `let` / `define-fun` bindings before emitting assertions, preventing exponential script blowup while preserving AST node caps.
- Literal encodings:
  - Negative integer `-n` -> `(- n)`.
  - `[:pow2 k]` (`0 <= k <= 1024`) -> exact decimal integer `(expt 2 k)` without overflow.
  - `[:bigint "digits"]` -> validated optional-sign base-10 integer literal.
  - `[:rat num den]` (`den > 0`) -> `(/ num den)` (negative numerator encoded as `(/ (- abs) den)`).
  - Bitvector literals `[:bv val width]` -> `(_ bv<val> <width>)`.
- Cardinality helpers lower directly to standard SMT-LIB2:
  - `[:count-true e1 ... en]` -> `(+ (ite e1 1 0) ... (ite en 1 0))` (or `0` when empty).
  - `[:at-least k e1 ... en]` -> `(>= (+ ...) k)`.
  - `[:majority e1 ... en]` -> `(> (* 2 (+ ...)) n)`.
- Every emitted script is deterministic and carries a `canonical-digest` over `(normalized declaration AST, emitted SMT-LIB2 script, exact pinned Z3 version)`.

### Two-Step Query Protocol (One `(check-sat)` per Script)
- Every check phase emits its own standalone SMT-LIB2 script containing **exactly ONE `(check-sat)`**:
  - `(set-option :timeout <ms>)` (when configured)
  - `(declare-const ...)` / `(define-fun ...)`
  - `(assert <formula>)`
  - `(check-sat)`
  - `(exit)`
- `(get-model)` is **never** emitted in the initial `(check-sat)` script, so `unsat` never triggers `(error "model is not available")`.
- The declaration verdict is determined strictly from the **first** `(check-sat)` run. If a second bounded run returns a different `(check-sat)` status than the first run, classify the outcome as `:operational` (`:reason :nondeterministic-solver`, exit `5`).
- **On `sat` when model extraction is requested** (`:proof` negated conclusion, or `:witness` reachability): execute a **second bounded solver invocation** using the same script with `(set-option :produce-models true)` and `(get-model)` appended immediately before `(exit)`.
- **On `unknown`**: execute a **second bounded solver invocation** appending `(get-info :reason-unknown)` immediately before `(exit)` to capture the solver's reason string (e.g. `"timeout"` vs quantifier incompleteness). If `:reason-unknown` reports a solver timeout, classify the outcome as `solver-timeout` (`:operational`, exit `5`); otherwise classify it as `unknown` (`:defer`, exit `3`).

### Fail-Closed Response & Model Parser
- Parses Z3 stdout as strict bounded S-expressions (`*read-eval* nil`, depth/node caps, no Lisp package interning).
- Requires exactly one status token (`sat`, `unsat`, `unknown`) on the initial `(check-sat)` run. Any `error` response, trailing unexpected status, empty output, non-zero exit, or unparseable response fails closed as `:operational` (exit `5`).
- Supported model value encodings in `(get-model)`:
  - Decimal integers `n` and negated integers `(- n)`.
  - Exact rationals `(/ a b)` and `(/ (- a) b)`.
  - Booleans `true`, `false`.
  - Bitvectors `#x...` (hex), `#b...` (binary), and `(_ bvN w)`.
- Any `lambda`, `as-array`, or unsupported/unparseable model value form MUST fail closed as `:operational` (exit `5`).

### Authoritative Decision Table & Suite Precedence

| Declaration Kind | Check Phase | Solver / Adapter Outcome | Verdict | Reason | Exit Code |
| --- | --- | --- | --- | --- | --- |
| `:proof` | `premise` | `sat` | continue to phase 2 | `:premise-sat` | — |
| `:proof` | `premise` | `unsat` | `:deny` | `:vacuous-premise` | `2` |
| `:proof` | `premise` | `unknown` (non-timeout) | `:defer` | `:solver-unknown` | `3` |
| `:proof` | `premise` | `solver-timeout` / `process-timeout` / `error` / `malformed` / `nondeterministic-solver` | `:operational` | exact cause | `5` |
| `:proof` | `(and premise (not conclusion))` | `unsat` | `:allow` | `:proved` | `0` |
| `:proof` | `(and premise (not conclusion))` | `sat` (model parsed) | `:deny` | `:counterexample-found` | `2` |
| `:proof` | `(and premise (not conclusion))` | `sat` (model error / `lambda` / `as-array`) | `:operational` | `:malformed-model` | `5` |
| `:proof` | `(and premise (not conclusion))` | `sat` (second-run status mismatch) | `:operational` | `:nondeterministic-solver` | `5` |
| `:proof` | `(and premise (not conclusion))` | `unknown` (non-timeout) | `:defer` | `:solver-unknown` | `3` |
| `:proof` | `(and premise (not conclusion))` | `solver-timeout` / `process-timeout` / `error` / `malformed` / `nondeterministic-solver` | `:operational` | exact cause | `5` |
| `:witness` | `(and premise conclusion)` | `sat` (model parsed or omitted) | `:allow` | `:witness-sat` | `0` |
| `:witness` | `(and premise conclusion)` | `sat` (model error / `lambda` / `as-array`) | `:operational` | `:malformed-model` | `5` |
| `:witness` | `(and premise conclusion)` | `sat` (second-run status mismatch) | `:operational` | `:nondeterministic-solver` | `5` |
| `:witness` | `(and premise conclusion)` | `unsat` | `:deny` | `:unreachable-witness` | `2` |
| `:witness` | `(and premise conclusion)` | `unknown` (non-timeout) | `:defer` | `:solver-unknown` | `3` |
| `:witness` | `(and premise conclusion)` | `solver-timeout` / `process-timeout` / `error` / `malformed` / `nondeterministic-solver` | `:operational` | exact cause | `5` |
| `:mutant` | `premise` | `sat` | continue to phase 2 | `:premise-sat` | — |
| `:mutant` | `premise` | `unsat` | `:deny` | `:vacuous-premise` | `2` |
| `:mutant` | `premise` | `unknown` (non-timeout) | `:defer` | `:solver-unknown` | `3` |
| `:mutant` | `premise` | `solver-timeout` / `process-timeout` / `error` / `malformed` / `nondeterministic-solver` | `:operational` | exact cause | `5` |
| `:mutant` | `(and premise (not conclusion))` | `sat` | `:allow` | `:mutant-falsified` | `0` |
| `:mutant` | `(and premise (not conclusion))` | `unsat` | `:deny` | `:mutant-survived` | `2` |
| `:mutant` | `(and premise (not conclusion))` | `unknown` (non-timeout) | `:defer` | `:solver-unknown` | `3` |
| `:mutant` | `(and premise (not conclusion))` | `solver-timeout` / `process-timeout` / `error` / `malformed` / `nondeterministic-solver` | `:operational` | exact cause | `5` |
| any (admission gate) | version check | `--require-z3-version` omitted (`evaluate` / `agent-gate`) | `:defer` | `:unpinned-solver` | `3` |
| any | version / binary check | missing binary / version mismatch / cap breach | `:operational` | exact cause | `5` |
| any | validation / AST / schema | invalid AST, duplicate ID, bad sort/op, mixed `:int`/`:real`, cap exceeded | `:invalid` | exact cause | `4` |

- **Suite precedence** (when aggregating multiple declarations/obligations): `:deny` (`2`) > `:operational` (`5`) > `:defer` (`3`) > `:allow` (`0`). Any `:invalid` (`4`) error fails upfront before verdict aggregation.
- **Harness `:formal-proof` K3 mapping**: `:allow` -> `:satisfied`, `:defer` -> `:unknown`, `:deny` -> `:violated`. `:operational` propagates directly as operational exit `5` (never coerced to `:satisfied`).

### `:formal-proof` Harness Execution Paths
- **(a) Live CLI path**: `axiom prove`, `axiom evaluate`, and `axiom agent-gate` instantiate the bounded `z3` adapter when `--z3` is configured and inject an explicit `:solve-fn` into the harness evaluator.
- **(b) Offline evidence path**: When no live `:solve-fn` is supplied, `:formal-proof` evidence MUST carry matching canonical digests over `(declaration AST, emitted SMT-LIB2 script, exact pinned Z3 version)`:
  - Missing version pin -> `:defer` (`:reason :unpinned-solver`, exit `3`).
  - Stale or mismatched digest (declaration/script/Z3-version drift) -> `:defer` (`:reason :stale-evidence`, exit `3`).
  - Malformed evidence record or unparseable digest format -> `:invalid` (exit `4`).

## 4. Explicit Bounded Z3 Subprocess Adapter (`axiom.adapters.z3`)

- Default executable lookup uses explicit configured path or `PATH` resolution without shell interpolation (`sb-ext:run-program` with `:search nil` after explicit resolution, matching existing adapter conventions).
- Query script is passed via a private temp file cleaned up in `unwind-protect` (no shell command string assembly).
- `--require-z3-version <ver>` runs `z3 --version` via `axproc:run-bounded-program`, parses exact version string `X.Y.Z`, and raises `:operational` (exit `5`) on mismatch. Without `--require-z3-version`, the run records `:version-state :unpinned` and **cannot reach `:allow` in `axiom evaluate` or `axiom agent-gate`**.
- Enforces:
  - Per-query solver `:timeout-ms`
  - Outer wall-clock process timeout (`timeout-ms + grace-ms`)
  - Bounded `stdout-cap-bytes` and `stderr-cap-bytes`
  - Second bounded `(get-model)` call only on `sat` (when requested), and second bounded `(get-info :reason-unknown)` call only on `unknown`.
- Accepts injectable `:solve-fn` so unit tests in `test/spec-0012-*.lisp` cover `sat`, `unsat`, `unknown` (non-timeout and timeout), malformed output, `lambda`/`as-array` model rejection, vacuous premise, counterexample model extraction, and surviving mutant controls completely offline.

## 5. Pure External Inputs (`--blob`), `json-parse`, `sha256`, & Step Budget

- `src/axl.lisp` gains:
  - Pure `json-parse` builtin delegating to `axc:json-parse` with explicit depth cap (`64`) and byte cap (`4 MiB`).
  - Pure `sha256` text builtin (`sha256-text` / `sha256`) delegating to `axc:sha256-octets` over UTF-8 bytes so frame digests can be pinned over slices of a file rather than only whole-file blobs.
  - Configurable AXL step budget (`:max-steps` / CLI `--max-steps`) to accommodate deep symbolic equivalence checks without unbounded looping.
  - Optional `:inputs` immutable map parameter on `eval-module-to-data`, bound to `*inputs*` as `{name {:text "..." :sha256 "sha256:..."}}`.
- `src/cli.lisp` parses repeated `--blob name=path` flags explicitly (rejecting duplicate names or oversized files with exit `4`, unreadable files with exit `5`), reads bytes outside the pure core, computes SHA-256 via `axc:sha256-octets`, and passes the immutable map into the AXL VM.
- Decision digests computed by `axiom prove` / `evaluate` / `agent-gate` include all `--blob` digests and the exact Z3 version string.

## 6. CLI Commands & Exit Codes

- `axiom prove --input PATH [--blob name=path ...] [--z3 PATH] [--require-z3-version VER] [--timeout-ms MS] [--max-steps N] [--format edn|json]`
  - Exit codes follow the authoritative decision table and suite precedence in §3: `0` (`:allow`), `2` (`:deny`), `3` (`:defer` — non-timeout `unknown` or unpinned when admission mode applies), `4` (`:invalid`), `5` (`:operational` — missing Z3 binary, version mismatch, solver/process timeout, output-cap exceeded, malformed solver output/model).
- `axiom check-relation --model PATH --rows PATH [--format edn|json]`
  - Exit `0` (`:allow`), `2` (`:deny`), `3` (`:defer` `:incomplete-coverage`), `4` (`:invalid`).
- `axiom evaluate` / `axiom agent-gate`: accepts optional `--z3 PATH`, `--require-z3-version VER`, `--blob name=path`, and `--max-steps N`; integrates `:relation-table` and `:formal-proof` obligations using the exact §3 decision table and suite precedence (unpinned Z3 runs cannot reach `:allow`).

## 7. Anti-Spoofing Guard in `axiom.harness` (`collect-replay-state`)

- In `src/harness.lisp`, `collect-replay-state` collects the set of all derived rule-head predicates defined in `:rules` before processing `:facts` or `:events`.
- Any `:observation-recorded` fact (or top-level `:facts` tuple) whose predicate matches a derived rule head MUST be rejected immediately with `:invalid` (exit `4`).
- This domain-neutral check guarantees that observation payloads cannot assert pre-proved Horn goals as `:proof/rule :fact` to bypass `:claim-asserted` quarantine.
