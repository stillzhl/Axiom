# Axiom

Axiom is a symbolic supervision layer for coding agents. **Nomos** is its
deterministic rules subsystem: evaluate explicit requirements, repository
observations and test evidence before accepting completion claims.

The first implementation is an **offline advisory evaluator** in Clojure.
It validates supplied snapshots and returns allow, deny or defer with structured
reasons. It does not authenticate those snapshots, execute agents or authorize
merges. Test evidence is not a formal proof of correctness.

## Try it

On Linux with Java 17+, curl and sha256sum:

```sh
./scripts/check
./scripts/clj -m axiom.cli validate --input examples/synthetic-project/allow.edn
./scripts/clj -m axiom.cli evaluate --input examples/synthetic-project/allow.edn
./scripts/clj -m axiom.cli evaluate --input examples/synthetic-project/missing.edn
./scripts/clj -m axiom.cli status --input examples/synthetic-project/allow.edn
./scripts/clj -m axiom.cli next --input examples/synthetic-project/allow.edn
./scripts/clj -m axiom.cli explain --input examples/synthetic-project/allow.edn
```

The launcher downloads checksum-pinned Clojure jars to a local ignored cache.
The examples contain invented test-only producers and approvals. Their expected
evaluation exits are `allow: 0`, `missing: 3`, `stale: 3`, `failed: 2`.
Output is EDN; `:rules` explains each result and `:task-results` explains
dependency support. A validation exit of zero means well-formed input only.

Decisions can be recorded to a local SQLite ledger and replayed
deterministically:

```sh
# (ledgers are written by the runner; scripts/check builds a synthetic one)
./scripts/clj -m axiom.cli replay --ledger /tmp/axiom-ledger.db
./scripts/clj -m axiom.cli replay --ledger /tmp/axiom-ledger.db --through 1
./scripts/clj -m axiom.cli export-bundle --ledger /tmp/axiom-ledger.db --output /tmp/bundle.edn
./scripts/clj -m axiom.cli replay --bundle /tmp/bundle.edn
```

`replay` is read-only and never creates or migrates the ledger: exit 0 on a
valid replay, 4 on invalid input (missing file, bad `--through`, malformed
bundle), 5 on operational failure (tampered bundle, newer schema). Replay
recomputes every recorded decision and reports `:reproduced?`; the ledger is
hash-chained and snapshots are verified before use. The ledger is local and
single-process: it is tamper-evident, not tamper-proof, and inputs are not
authenticated.

Implemented: strict bounded EDN, canonical candidate identity, an in-memory
event reducer, accepted-spec/dependency/scope rules, candidate-bound evidence,
freshness/rerun checks and structured decisions. Claims never satisfy tests.
Read-only `status`/`next` report per-task decisions and eligible work; `explain`
returns a structured per-rule explanation with missing inputs, remediation
suggestions and decision-identity verification.

The goal is eventually to **use Axiom to drive its own development**, starting
with advisory self-evaluation and advancing to guarded agent execution. A
candidate must not replace the trusted evaluator or policy approving it.

## Native Common Lisp Runtime & `.axl` Meta-Harness (Zero JVM)

On Linux with `sbcl` (`libsqlite3`, `git`, `curl`, no Quicklisp or JVM needed):

```sh
./scripts/axiom lang-spec --format json
./scripts/axiom validate --input examples/synthetic-project/allow.edn
./scripts/axiom evaluate --input examples/synthetic-project/allow.edn
./scripts/axiom evaluate --input examples/synthetic-meta-harness/dist-consensus-allow.axl
./scripts/axiom evaluate --input examples/synthetic-meta-harness/dist-consensus-split-brain-deny.axl
./scripts/axiom query --input examples/synthetic-meta-harness/dist-consensus-split-brain-deny.axl \
  --goal '[:two-leaders 7]' --format json
./scripts/axiom scaffold --template distributed-systems --project-id my-proj > starter.axl
./scripts/sbcl --script cl/test/run-tests.lisp
```

`./scripts/axiom` compiles [cl/build.lisp](cl/build.lisp) via `sb-ext:save-lisp-and-die`
into a standalone ELF binary (`.cache/cl-out/bin/axiom`) providing full
Spec `0001`–`0006` CLI/SQLite parity with Clojure plus the step-bounded `.axl`
meta-harness Lisp, stratified Kleene $K_3$ Datalog solver, fault matrices, and
Spec-0001 lowering (`lower-v1`). Try the end-to-end
[Circuit Breaker showcase](examples/circuit-breaker/README.md) via
`./examples/circuit-breaker/run-walkthrough.sh`, or read
[Meta-Harness guide](docs/meta-harness.md) and
[Spec 0007](specs/0007-cl-meta-harness/requirements.md).

- [Roadmap](docs/roadmap.md) and [self-hosting gates](docs/self-hosting.md)
- [Meta-Harness `.axl` DSL](docs/meta-harness.md), [Circuit Breaker showcase](examples/circuit-breaker/README.md), and [Clojure self-hosting proof](docs/self-hosting/spec-0007-cl-governance.md)
- [Architecture](docs/architecture.md) and [offline protocol](docs/protocol.md)
- [Initial implementation spec](specs/0001-offline-kernel/requirements.md)
- [Full proposed design](docs/design-plan.md)
- [Contributor workflow](AGENTS.md)

Consumer-specific contracts, policies and integration evidence stay in their
own repositories. Licensed under the existing [MIT license](LICENSE).
