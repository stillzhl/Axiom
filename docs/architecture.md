# Architecture and trust boundaries

Axiom is a single-binary **Common Lisp (SBCL)** runtime compiled via
[build.lisp](../build.lisp) into `.cache/cl-out/bin/axiom`, preserving a strict
split between a pure deterministic core (`:cl` only; zero I/O, FFI, sockets,
subprocesses, or host `eval`) and explicit side-effecting adapters.

## Pure Core (`src/*.lisp` + `stdlib/prelude.axl`)

| Module | Package | Implemented responsibility |
| --- | --- | --- |
| `src/packages.lisp` | — | Explicit package boundaries separating pure core from adapters |
| `src/value.lisp` | `axiom.value` | Immutable tagged AST structs keeping `nil`, `false`, `[]`, `()`, `#{}`, `{}` disjoint |
| `src/canonical.lisp` | `axiom.canonical` | FIPS 180-4 SHA-256, Canonical v1 encoding, UTF-16 code-unit ordering, JSON serializer/parser |
| `src/reader.lisp` | `axiom.reader` | Bounded strict UTF-8 / EDN / `.axl` readers (`*read-eval* nil`, depth/node/byte limits) |
| `src/kernel-v1.lisp` | `axiom.kernel-v1` | Spec `0001` offline kernel (`validate`, `evaluate`, `status`, `next`, `explain`) |
| `src/axl.lisp` | `axiom.axl` | Step-bounded pure `.axl` Lisp interpreter & hygienic macroexpander lowering to Canonical v1 data |
| `src/logic.lisp` | `axiom.logic` | Stratified Kleene $K_3$ 3-valued Datalog engine with open-world non-vacuity and taint propagation |
| `src/system.lisp` | `axiom.system` | Checks total deterministic finite models and replays required and forbidden traces |
| `src/review.lisp` | `axiom.review` | Renders checked obligations as Markdown, including state and simulation diagrams |
| `src/harness.lisp` | `axiom.harness` | `:schema/version 2` meta-harness validator, `:auto` digests, quarantine, `query`, `lower-v1`, `scaffold`, `lang-spec` |
| `src/git.lisp` | `axiom.git` | Pure Git observation schema, symlink-escape classification, and path safety |
| `src/runner.lisp` | `axiom.runner` | Pinned command registry schema, typed slot validation, shell-metacharacter rejection |
| `src/github.lisp` | `axiom.github` | Pure GitHub PR observation validator, advisory `check-pr`, and staleness tracking |
| `src/policy.lisp` | `axiom.policy` | Policy resolution, approval chain validation, supersession, and revocation |
| `src/capability.lisp` | `axiom.capability` | Provider enforcement capability matrix (`R8`) and honest advisory downgrade |
| `src/gate.lisp` | `axiom.gate` | Enforced PR gate evaluator (`allow`/`deny`/`defer`) and fail-closed bypass resistance |
| `src/ledger.lisp` | `axiom.ledger` | Hash-chained append-only envelope schemas, snapshot verification, replay reports, and export bundles |
| `src/execute.lisp` | `axiom.execute` | Spec `0006` proposal admission, prompt-escape quarantine, kernel-path protection, leases, outbox, patches, and budgets |
| `stdlib/prelude.axl` | — | Embedded declarative `.axl` macro prelude (`defspec`, `defobligation`, `deffault-matrix`, `defrule`, `definvariant`, `defharness`) |

## Explicit Adapters & Supervisor (`src/adapters/*.lisp`, `src/supervisor.lisp`, `src/cli.lisp`)

| Module | Package | Implemented responsibility |
| --- | --- | --- |
| `src/adapters/fs.lisp` | `axiom.adapters.fs` | Symlink-safe filesystem operations (`lstat`/`readlink`), no-follow recursive delete, attribute-preserving copy |
| `src/adapters/proc.lisp` | `axiom.adapters.proc` | Bounded dual-stream subprocess execution with `SIGKILL` cancellation and byte/time caps |
| `src/adapters/sqlite.lisp` | `axiom.adapters.sqlite` | Thin `sb-alien` FFI bindings to `libsqlite3.so.0` |
| `src/adapters/store.lisp` | `axiom.adapters.store` | Durable SQLite WAL ledger (`v1`–`v5` migrations), artifacts, `BEGIN IMMEDIATE` leases & transactional outbox |
| `src/adapters/git.lisp` | `axiom.adapters.git` | Local Git repository observer (real base/head/tree SHAs, dirty tree reporting, typed symlinks) |
| `src/adapters/runner.lisp` | `axiom.adapters.runner` | Bounded diagnostic command runner executing pinned registry entries without shell interpolation |
| `src/adapters/github.lisp` | `axiom.adapters.github` | GET-only `curl` GitHub PR observer with retries, ETag cache validation, and credential scrubbing |
| `src/adapters/checks.lisp` | `axiom.adapters.checks` | Idempotent Checks API adapter (fake & live-guarded) with external-ID binding |
| `src/adapters/pr.lisp` | `axiom.adapters.pr` | Separately-authorized PR publication guard |
| `src/adapters/worktree.lisp` | `axiom.adapters.worktree` | Isolated, lexically confined worktree create/diff/destroy adapter |
| `src/adapters/agent.lisp` | `axiom.adapters.agent` | Bounded `:fake` and one-shot `:process` worker adapter with credential environment scrubbing |
| `src/supervisor.lisp` | `axiom.supervisor` | End-to-end Spec `0006` guarded task supervisor |
| `src/cli.lisp` | `axiom.cli` | Standalone CLI entrypoint (`0`/`2`/`3`/`4`/`5`, `--format edn\|json`) |

## Trust Boundaries

- **Normative vs. observed vs. claims**: Requirements and approved policies come
  from outside candidate control; observations carry explicit trust marks
  (`:trust/local-diagnostic`, `:trust/provider-observed`,
  `:trust/provider-authenticated`); `:claim` events are quarantined and never
  discharge obligations.
- **No consumer code as policy**: `.axl` modules execute inside a deterministic,
  step-bounded pure interpreter without host `eval`, I/O, or FFI access.
- **Kernel-path protection**: Standard tasks cannot modify trust-critical
  Common Lisp kernel modules (`src/*.lisp`, `src/adapters/store.lisp`,
  `stdlib/prelude.axl`, `build.lisp`) without `:task-class/self-modifying` and a
  pinned previous evaluator.
- **Evidence is not formal proof**: Deterministic evaluation and test/simulation
  evidence verify explicit declared obligations; they do not establish formal
  proof beyond the checked properties.
