# Axiom Meta-Harness Language & Native Common Lisp Runtime

> **`.axl` Deprecation Notice ([Spec 0019](../specs/0019-lisp-project-dsl/requirements.md)):**
> `.axl` is **deprecated** in favor of **native Common Lisp (`axiom.dsl`)** paired
> with the separate authoring-time emitter (`scripts/axiom-dsl-emit`), which
> expands reviewed `.lisp` contracts into static, inspectable Canonical v1 `.edn`
> data (with pure declarative `:blob-bindings` for candidate `--blob` receipts)
> for the offline `axiom` evaluator.
>
> Project harnesses must be both **human-readable and programmable** in your
> team's domain vocabulary, while preserving Axiom's strict trust boundary:
> **the offline `axiom` evaluator never executes host Common Lisp as policy**
> (passing `.lisp`, `.lsp`, `.cl`, or symlinks resolving to them fails closed
> with exit `4`). Run `scripts/axiom-dsl-emit` only on reviewed, protected
> contract revisions—never on untrusted candidate PRs. Start with the
> [Native Common Lisp Project DSL walkthrough](../examples/lisp-project-dsl/README.md).
> Existing `.axl` evaluation, scaffolds, and examples remain supported intact
> during the transition window as the regression and equivalence oracle
> (`./scripts/axiom lang-spec --format json` publishes the machine-readable
> `axl-deprecation` status and retirement criteria).

Axiom runs as a **Java-free standalone native executable** compiled with SBCL
(`.cache/cl-out/bin/axiom`, zero JVM / zero Quicklisp dependencies). Teams can
author project-specific verification harnesses in native Common Lisp
(`axiom.dsl` -> static Canonical v1 `.edn`) or maintain existing `.axl`
harnesses during transition—capturing specifications, required
runtime/simulation observations, stratified Horn-clause invariants, finite
systems, formal proofs, and fault-injection matrices—without the offline
evaluator ever executing arbitrary host code as policy.

## Native Common Lisp Project DSL (`axiom.dsl`, Recommended)

Author contracts directly in `AXIOM.DSL.USER` (using standard Common Lisp
`defun`, `defmacro`, `defparameter`, and `axiom.dsl` verbs such as `defharness`,
`defspec`, `deftask`, `defobligation`, `defproof`, `defwitness`, `defrelation`,
`defsystem`, `system-gate`, `history-gate`, `refinement-gate`, `defrule`, and
`definvariant`), expand them once on a reviewed revision with
`scripts/axiom-dsl-emit`, and evaluate the emitted static Canonical v1 `.edn`
offline with `--blob` receipts:

```sh
# 1. Expand a reviewed Common Lisp contract into static Canonical v1 EDN (zero candidate blobs)
./scripts/axiom-dsl-emit \
  --input examples/lisp-project-dsl/contracts/service.lisp \
  --format edn \
  --output .cache/service.edn

# 2. Emit a reviewer-friendly Markdown document showing source, contract/digest, obligations & EDN
./scripts/axiom-dsl-emit \
  --input examples/lisp-project-dsl/contracts/service.lisp \
  --format markdown

# 3. Validate and evaluate the pure Canonical v1 EDN offline with candidate blobs
./scripts/axiom validate --input .cache/service.edn --format json
./scripts/axiom evaluate --input .cache/service.edn \
  --blob model=examples/system-completeness/good.json --format json
```

See the [Native Common Lisp Project DSL walkthrough](../examples/lisp-project-dsl/README.md)
for all four flagship contracts (`pool.lisp`, `service.lisp`, `pass.lisp`, and
`refined.lisp`), pure declarative `:blob-bindings`, and exact equivalence with
the existing `.axl` oracles.

### Define completeness (`axiom.dsl`, Spec 0020)

Use the pure completeness verbs exported by `AXIOM.DSL` (imported into
`AXIOM.DSL.USER`) when you want Axiom to verify explicit rejections, ordered
effects, non-vacuous model invariants, non-vacuous SMT premise witnesses, and
explicit exclusions fail-closed:

- `(defcompleteness &rest kvs)` — constructs a strict completeness-mode
  `:finite-system` (`:strict? true`, rejecting `:strict? false`, `nil`, or
  non-boolean overrides fail-closed). Requires total unique `(state, input)`
  rules, declared `:rejections` (every declared rejection exercised, or
  `:rejections (vec)` paired with a `:no-rejections` exclusion), and static
  requirement consistency (rejecting conflicting `:possible`/`:forbidden`
  requirements and model-vs-requirement contradictions at validation time).
- `(performs input output next-state &optional effects)` — declares a 5-tuple
  transition response inside `on-state` for systems declaring `:effects`. Pass
  `nil` for `next-state` to preserve the enclosing state, omit `effects` (or
  pass `(vec)` / `#()`) for zero effects, or pass an ordered vector of unique
  declared effects (causal order is significant; `nil`, maps, sets, and scalars
  fail closed).
- `(defsystem-invariant id :when pred :assert pred [:assumptions (vec ...)])` —
  declares a closed, domain-sorted transition-row invariant checked exhaustively
  across all `|states| * |inputs|` declared rows, failing closed on vacuous
  premises or violations and recording a concrete `:premise-witness` plus
  candidate verification status (`:proved`, `:violated`, `:vacuous`, `:unproved`).
- `(rejections-preserve-state &key id assumptions)` and
  `(rejections-have-no-effects &key id assumptions)` — convenience constructors
  for common completeness invariants (`[:is-rejection]` => `[:= :next :state]`
  and `[:is-rejection]` => `[:no-effects]`).
- `(defexclusion id category reason &key scope)` — declares an explicit
  out-of-scope boundary under the closed category vocabulary (`:no-rejections`,
  `:concurrency`, `:timing`, `:hardware`, `:environment`, `:unmodeled-input`,
  `:bounded-depth`, `:trust-boundary`, `:other`). Valid on both
  `defcompleteness` systems and top-level `defharness` contracts (pinned into
  `contract/digest` when present so exclusion edits invalidate prior reviews).
- `(defproof-law id &rest kvs)` — constructs a `:proof` SMT declaration with
  `:premise-witness? true` (failing closed on `nil`/`false`/non-boolean
  overrides) and optional `:assumptions` vector, extracting and checking a
  concrete `"premise-witness"` model on live Z3 runs and offline proof evidence
  (formatting zero-variable `{}` witnesses as `` `(no variables)` ``).

### Visual failure review & declarative failure injection (`axiom.dsl`, Spec 0021)

Declare C4 component ownership (`:architecture`) and digest-bound failure
injection campaigns (`:fault-injection`) alongside your finite system so any
failed rule or obligation routes directly to the shortest witnessed disagreement,
responsible component, and relative code pointer — rendered offline as JSON,
Markdown, or self-contained HTML:

- `(defcomponent id &rest kvs)` — declares a C4 component (`:name`, `:purpose`,
  `:caller`, `:relationship`, required `:inputs`, optional `:obligations`, and
  optional `:code` map `{:file :symbol [:lines]}` with safe relative paths and
  `L<n>` / `L<start>-L<end>` line ranges). Unknown keys or `nil` sequences fail
  closed.
- `(defarchitecture &rest kvs)` — declares top-level `:architecture` (`:system`,
  `:container`, `:components`, optional `:model`), enforcing total, unambiguous
  input routing against the target `:finite-system` and pinning `:architecture`
  into `contract/digest` ONLY when present (preserving 100% backward
  compatibility for contracts without `:architecture`).
- `(deffault-scenario id &rest kvs)` — declares a `:fault-injection` scenario
  with closed 8-kind `:fault-kind` (`:wrong-reply`, `:state-corruption`,
  `:effect-leak`, `:effect-omission`, `:stale-state`, `:crash-recovery`,
  `:partition`, `:invariant-breach`), `:mode` (`:detect-fault` with non-noop
  `:expect-fault`, or `:tolerate-fault` with `:expect-recovery` covering
  `inject-at..N`), `:inputs`, `:inject-at`, and optional `:component` /
  `:description`.
- `(deffault-campaign &rest kvs)` — groups `:scenarios` with optional
  `:require-component-coverage?` (strict boolean; `nil` rejected fail-closed)
  and `:required-fault-kinds` coverage gates.
- `(fault-injection-gate project-id system fault-campaign &key architecture inputs)`
  — constructs a v2 harness binding `:finite-system` (`:binding :bound`) and
  `:fault-injection` (`:system/faults`), rejecting explicit `nil` on supplied
  optional keyword arguments.
- `(visual-fault-gate project-id system architecture fault-campaign &key reviewer history-campaign concrete formal-suite exclusions inputs)`
  — constructs a full visual-review harness combining `:architecture`,
  `:finite-system`, `:fault-injection`, optional `:contract-review` (emitting
  a 2-task `:review-required` DAG whenever `:reviewer` is supplied), optional
  `:history-suite`, optional `:finite-refinement` (requiring both `:reviewer`
  and `:history-campaign`), optional `:formal-proof` (omitted from `:json-row`
  `:blob-bindings`), and optional `:exclusions`.

```sh
# Evaluate with gate exit codes (0 allow / 2 deny / 3 defer / 4 invalid / 5 operational)
./scripts/axiom evaluate --input contract.edn --blob subject=subject.json \
  --blob model=model.json --blob faults=faults.json --format html > review.html

# Read-only visual failure review projection (exits 0 on any valid v2 harness; preserves verdict & decision/id)
./scripts/axiom review --input contract.edn --blob subject=subject.json \
  --blob model=model.json --blob faults=faults.json --format json
./scripts/axiom review --input contract.edn --blob subject=subject.json \
  --blob model=model.json --blob faults=faults.json --format markdown
./scripts/axiom review --input contract.edn --blob subject=subject.json \
  --blob model=model.json --blob faults=faults.json --format html > review.html
```

## Build a language for your project

For the legacy `.axl` transition oracle, see the
[project DSL walkthrough](../examples/project-dsl/README.md); for the
recommended native Common Lisp equivalent, see
[`examples/lisp-project-dsl/contracts/pool.lisp`](../examples/lisp-project-dsl/README.md).
The generated file contains both the language definition and a model written
in it. Keep these in the project repository so reviewers can inspect changes
to the rules separately from changes to the implementation.

| What the project defines | What Axiom checks |
| --- | --- |
| A verb such as `reserve` expressed as a pure `defn` returning a transition | An integer bound with `defproof` / `defproof-law` (with `:assumptions` and `:premise-witness?`) and a reachable change with `defwitness` |
| A finite set of cases and the expected relation between inputs and outputs | Missing cases and concrete disagreements with `defrelation` |
| A deterministic system with explicit rejections, effects, invariants, exclusions, and named traces | Every state/input response, successor, ordered effects, exhaustive model invariants, and required or forbidden traces with `defsystem` / `defcompleteness` |
| A reader whose retries affect the next call | Reviewed histories and fault controls with `history-gate`, then every reachable concrete step with `refinement-gate` |
| Recorded events and the facts they imply | Derived goals and trace invariants with `defrule` and `definvariant` |
| Which checks a task requires | The combined verdict with `defharness`, `deftask` and `defobligation` |

Use `defn` to build data from evaluated arguments. Use `defmacro` when the
language needs to transform unevaluated syntax, as in the [circuit breaker
example](../examples/circuit-breaker/02-buggy-half-open-deny.axl). Keep the
expected behavior independent of observation data. Pass external inputs
explicitly with `--blob name=path` to `evaluate`, `agent-gate` or `prove`.
AXL reads the supplied text from `(get-in *inputs* ["name" :text])`.

### Review what was checked

Use `--format markdown` on `evaluate`, `prove`, or `review`, and `--format html`
on `evaluate` or `review` for a v2 harness. `evaluate` keeps its gate exit codes
(`0` allow, `2` deny, `3` defer, `4` invalid, `5` operational), while `review`
exits `0` on any valid v2 harness (preserving exact `verdict` and `decision/id`)
and fails closed with exit `4` on `.lisp`/`.lsp`/`.cl` sources or v1 scenarios.
HTML output is strictly self-contained and offline (strict CSP, zero external
URLs, zero `.innerHTML`, server-side HTML escaping, script-safe JSON escaping,
and an explicit advisory boundary banner). The
[worked example](../examples/project-dsl/README.md#review-the-proof) includes
a short argument for each branch of a worker pool update.

- **Separate evidence boundaries:** Every evaluated obligation carries
  `:obligation/evidence-class` and `:obligation/bounded?`, and `evaluate --format markdown`
  separates `## Governance attestations`, `## Formal proofs and exhaustive model checks`,
  and `## Bounded observations` (with an explicit scope banner and per-obligation
  evidence-class badge, plus `Evaluated over observed trace facts only.` under
  `## Trace invariants`).
- **Visual C4 architecture, shortest witnessed failures & fault injection:**
  Harnesses declaring `:architecture` or `:fault-injection` render
  `## C4 Architecture` (with synthetic sequential Mermaid IDs `U0..Uk`/`C0..Cm`
  and `show-aliases`), `## Shortest witnessed failures` (deterministic BFS
  shortest reachability path or failing prefix with expected-vs-actual diffs,
  `inject-at` markers, responsible C4 component, and relative code pointer), and
  per-scenario `:fault-injection` summaries under `## Bounded observations`.
- **Assumptions, premise witnesses, model invariants, and exclusions:** Formal
  proofs display declared `:assumptions` and `- **Premise witness**` (distinct
  from `:witness`'s `- **One possible case**`) for both live runs and verified
  offline proof evidence. Completeness-mode finite systems display declared
  rejections, effects (including an `Effects` column and effect disagreements),
  `### Model invariants`, and `### Exclusions`, alongside harness-level
  `## Declared exclusions` (`### Exclusions`).
- The report uses the evaluated expressions. Check the assumptions first.
  A weaker conclusion or a narrower premise may make the wrong claim easy
  to prove. Expressions without a readable shorthand retain their AXL form.
- A proof asks whether **any** allowed case violates the conclusion. A
  witness asks whether **one** case satisfies it. A negative control asks
  for a counterexample to a deliberately false property.
- Check the observed domain and any failing row separately. For the same
  inputs and solver, match the decision ID or proof report digest with JSON.
  With no solver or saved evidence, a harness still shows its unchecked
  claims. A live gate needs an explicit solver path and version pin.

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
  - `dsl.lisp` (`axiom.dsl`): pure native Common Lisp authoring library
    (`:cl` only, zero I/O, zero `cl:eval`/`cl:load`/`cl:compile`) providing
    familiar project verbs, macros, and pure inspection/emission helpers
    (`emit-edn`, `emit-json`, `contract-digest`, `inspect-markdown`) paired
    with the separate authoring-time emitter `scripts/axiom-dsl-emit` (never
    invoked by the offline `axiom` evaluator binary).
  - `axl.lisp` + embedded `stdlib/prelude.axl` *(deprecated; retained during
    transition as equivalence oracle)*: step-bounded pure Lisp interpreter &
    hygienic macroexpander (`max-steps = 100000`, `max-macro-depth = 64`,
    `max-call-depth = 64`, `max-eval-depth = 512`) lowering modules strictly to
    Canonical v1 data (`check-strict-data!`).
  - `logic.lisp`: Kleene $K_3$ 3-valued stratified Datalog engine.
  - `system.lisp`: finite deterministic model comparison and trace replay.
  - `histories.lisp` and `refinement.lisp` check observed runs, fault controls and reachable concrete transitions.
  - `architecture.lisp` and `faults.lisp`: pure declarative C4 architecture
    validation, deterministic BFS shortest witnessed disagreement & component
    routing (`project-failure-review`), and digest-bound `:fault-injection`
    campaign evaluation (`check-fault-injection`).
  - `review.lisp`: pure enhanced Markdown (`harness-markdown`, `review-markdown`)
    and self-contained offline HTML (`visual-review-html`, `diagnostic-html`).
  - `harness.lisp`: `:schema/version 2` validator, pure declarative
    `:blob-bindings` validator/resolver, `:auto` digest binding, claim
    quarantine, obligation evaluator, counterexample explainer, query engine,
    Spec-0001 lowering, templates (`scaffold`), and machine-readable catalog
    (`lang-spec`, including structured `:axl-deprecation` metadata).
  - `git.lisp`, `runner.lisp`, `github.lisp`, `policy.lisp`, `capability.lisp`,
    `gate.lisp`, `ledger.lisp`, `execute.lisp`: pure Spec `0002`–`0006` kernel
    modules (protecting `src/architecture.lisp`, `src/faults.lisp`, `src/dsl.lisp`,
    `scripts/axiom-dsl-emit`, `src/axl.lisp`, and `stdlib/prelude.axl` in
    `+kernel-paths+`).
- **Explicit adapters & CLI (`src/adapters/*.lisp`, `src/supervisor.lisp`, `src/cli.lisp`)**:
  - Symlink-safe filesystem primitives (`lstat`/`readlink`), bounded dual-stream
    subprocesses with `SIGKILL` deadlines, thin `sb-alien` FFI bindings to
    `libsqlite3.so.0` (WAL + `BEGIN IMMEDIATE` leases/outbox + forward schema
    migrations `v1..v5`), GET-only `curl` GitHub observer, isolated worktrees,
    process supervisor, and CLI (`0`/`2`/`3`/`4`/`5`, `--format edn|json|markdown|html`,
    `review`, failing closed with exit `4` on `.lisp`/`.lsp`/`.cl` paths or symlinks).

## `.axl` Language Reference *(Deprecated — Transition Oracle)*

> `.axl` is deprecated in favor of native Common Lisp (`axiom.dsl` +
> `scripts/axiom-dsl-emit` -> Canonical v1 `.edn`). Existing `.axl` modules
> remain supported during the transition window as the regression and
> equivalence oracle; see [examples/lisp-project-dsl/README.md](../examples/lisp-project-dsl/README.md).

Introspect the live schema, forms, bounds, and `:axl-deprecation` status directly from the binary:

```sh
./scripts/axiom lang-spec --format json
```

### Bounded Interpreter Forms & Pure Builtins

- **Special forms**: `quote`, `quasiquote` (with `~expr` unquote and `~@expr`
  unquote-splicing), `if`, `do`, `let`, `fn`, `def`, `defn`, `defmacro`, `cond`,
  `and`, `or`, `for`, `macroexpand-1`, `macroexpand`.
- **Pure builtins**: `+`, `-`, `*`, `=`, `not=`, `<`, `<=`, `>`, `>=`, `not`,
  `nil?`, `boolean?`, `integer?`, `string?`, `keyword?`, `symbol?`, `vector?`,
  `list?`, `set?`, `map?`, `coll?`, `seq?`, `empty?`, `count`, `first`,
  `second`, `rest`, `nth`, `conj`, `assoc`, `dissoc`, `get`, `get-in`,
  `contains?`, `keys`, `vals`, `merge`, `into`, `concat`, `vec`, `set`,
  `map`, `mapcat`, `range`, `filter`, `reduce`, `some`, `every?`, `str`, `subs`,
  `starts-with?`, `ends-with?`, `name`, `namespace`, `keyword`, `symbol`,
  `canonical-digest`, `json-parse`, `sha256-text`, `error`.

### Standard Meta-Harness DSL (`stdlib/prelude.axl`)

- `(defspec id revision status & kvs)` — declares a versioned specification
  unit (`:verified`, `:draft`, etc.).
- `(defobligation id kind & kvs)` — declares a requirement under one of the
  **14 obligation kinds**:
  1. `:test-suite` — bounded unit/integration test suite run evidence.
  2. `:simulation` — deterministic simulation suite profile & pass count.
  3. `:property` — property-based / fuzzing campaign evidence.
  4. `:fault-matrix` — discrete fault-injection scenario matrix (requiring
     explicit `:scenarios` vector of scenario tokens).
  5. `:trace-invariant` — safety invariant evaluated over recorded trace facts.
  6. `:horn-goal` — derived goal queried under the $K_3$ logic engine.
  7. `:model-check` — bounded state-space model check evidence.
  8. `:formal-proof` — one `:declaration` or a `:suite` of proofs, witnesses
     or negative controls. A live gate requires a pinned Z3 version.
  9. `:relation-table` — check a `:relation` over inline `:rows` or rows
     from an `:observation-kind` event. The model fixes the required cases.
  10. `:finite-system` — compare a closed `:system` with a separately
      recorded candidate model from the named `:observation-kind`.
  11. `:contract-review` — match a reviewer and a digest of the declared contract.
  12. `:history-suite` — compare ordered observations and named fault controls
      with a referenced finite system.
  13. `:finite-refinement` — check the start, replies and projected successors
      across every reachable concrete state of that system.
  14. `:fault-injection` — digest-bound declarative failure injection campaign
      checking healthy baselines, negative-control fault detection, and
      fault-tolerance recovery against a referenced finite system.
- `(defproof id & opts)`, `(defwitness id & opts)` and `(defmutant id & opts)`
  declare a property to prove, a reachable example or a deliberately false
  property. Group them with `(defformal-suite id :declarations [...])`.
- `(defrelation id & opts)` defines finite domains, typed observations and
  invariants. See the [operator and type reference](../specs/0012-formal-proofs-and-relations/design.md)
  before sharing expressions between proof and relation checks.
- `(deffault-matrix prefix opts)` — expands fault scenarios cleanly (e.g.,
  generating `:fault-matrix` obligations from parameterized dimensions such as
  partitions, restarts, and message reorderings).
- `(deftask id & kvs)` — binds specifications, changed file scopes, and
  obligations to candidate changes.
- `(defrule name head :- body...)` and `(definvariant name expr & opts)`
  define logic rules and safety invariants over observed facts.
- `(defgate id & kvs)` — binds pre-merge / task policy gates.
- `(defharness project-id & kvs)` — constructs a normalized `:schema/version 2`
  meta-harness map (supports `:digest :auto` for deterministic input digests).
- `(lower-v1-scenario m)` — lowers declarative `.axl` structures directly to
  Spec-0001 v1 candidate/world EDN.

### Specify the system before collecting observations

Start with `axiom scaffold --template system-completeness --project-id synth-service`.
The [example](../examples/system-completeness/README.md) supplies a complete
contract, model producer, C4 ownership map and replay diagrams.

- `defsystem` takes a map with `:initial`, `:states`, `:inputs`, `:outputs`,
  `:behavior` and `:requirements`. Each vocabulary is a nonempty vector of
  distinct nonblank strings. Each `on-state` group expands its `responds`
  clauses into rows of `[state input reply next]`. Omitting the successor
  preserves state. `(rejects input)` uses the reply `"rejected"`.
- Every declared state/input pair must have exactly one rule, including
  unreachable pairs. Give each `must-run` or `must-not-run` a unique name,
  a nonempty ordered vector of `[input reply]` pairs and an optional
  `:end state`. Supply at least one such requirement. Every trace starts
  at the candidate initial state, which is also checked separately.
- `(system-gate project-id system (get *inputs* "model"))` builds a v2
  harness with one task. Supply `--blob model=FILE` as JSON
  `[initial, [[state,input,reply,next], ...]]`. In a larger harness, use
  `(defobligation "behavior" :finite-system :system service :observation-kind :system/model)`
  and record one model in that observation's `:rows` vector. Require the
  obligation on the relevant tasks alongside any proofs or tests.
- Malformed, repeated and out-of-domain transitions are invalid. A known
  mismatch or trace violation denies. Missing models, missing transitions
  and observations marked incomplete defer in the absence of violations.
  An absent step cannot rule out a forbidden word. An earlier mismatched
  reply can. The remainder is then unchecked in that trace.
- Each system permits at most 4,096 state/input pairs, 4,096 total trace
  steps and 256 characters per label. General reader and AXL limits also
  apply. `validate` checks structure. `evaluate` checks the candidate and
  the trace requirements.

Within the declared deterministic, atomic model, equal starts and identical
transition functions imply agreement for every finite input sequence.
Induct on its length. The empty run starts in the same state. From equal
states the next input gives the same reply and successor, so the induction
continues. A declaration can still omit a real input, effect or interleaving.
Review the contract and observation producer separately from candidate
changes. An architecture map can help locate those review boundaries.

### Check code that keeps hidden state

Use `(history-gate project-id system campaign *inputs*)` to require a
matching review before `next` offers the implementation task. The campaign
sets `:reviewer`, the input depth `:through` and named `:controls`.
Each control specifies the exact symptom a deliberately faulty variant
must exhibit. The controller supplies `review`, `subject`, `model` and
`runs` blobs. [See the receipt formats and replay commands](../examples/history-checks/README.md#connect-an-implementation).

Use `(refinement-gate project-id system campaign concrete *inputs*)`
when a finite state description captures all behavior relevant to the
contract. The `concrete` declaration fixes `:initial`, `:states` and
`:projection`. The additional `concrete` blob supplies the measured start
and concrete steps. A reachable mismatch denies, a missing reachable step
defers in the absence of violations, and duplicate steps are invalid.
The [fare reader](../examples/history-checks/refined.axl) demonstrates
how to distinguish hidden counter states with identical visible labels.

In a custom v2 harness, require the refinement, its `:finite-system` model,
a `:history-suite` referring to that model and the contract review on the
same task. Use a `:review-required` spec. For each required review the task
must directly depend on a task requiring that review under the same spec.
The controller must authenticate reviewers and protect the measurements.
Always enforce the final gate verdict, even if an individual check passes.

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
- **Claim Quarantine**: events typed `:claim-asserted` are retained in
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
