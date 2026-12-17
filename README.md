# Axiom

Axiom is a symbolic supervision and meta-harness language for coding agents,
implemented in pure **Common Lisp (SBCL)** with zero JVM or Quicklisp
dependencies. **Nomos** is its deterministic rules subsystem: evaluate explicit
requirements, repository observations, stratified logic invariants, and
digested test evidence before accepting completion claims.

Axiom compiles [build.lisp](build.lisp) via `sb-ext:save-lisp-and-die` into a
standalone native ELF executable (`.cache/cl-out/bin/axiom`). Policies and
`.axl` meta-harnesses are declarative data evaluated inside a step-bounded pure
interpreter; consumer code is never evaluated as policy. Test evidence is not a
formal proof of correctness.

## Try it

On Linux with `sbcl`, `libsqlite3`, `git`, `curl`, and `sha256sum` (no Java
required):

```sh
./scripts/check
./scripts/axiom lang-spec --format json
./scripts/axiom validate --input examples/synthetic-project/allow.edn
./scripts/axiom evaluate --input examples/synthetic-project/allow.edn
./scripts/axiom evaluate --input examples/synthetic-project/missing.edn
./scripts/axiom status --input examples/synthetic-project/allow.edn
./scripts/axiom next --input examples/synthetic-project/allow.edn
./scripts/axiom explain --input examples/synthetic-project/allow.edn
```

The examples contain invented test-only producers and approvals. Their expected
evaluation exits are `allow: 0`, `missing: 3`, `stale: 3`, `failed: 2`.
Machine output is EDN (or JSON with `--format json`); `:rules` explains each
result and `:task-results` explains dependency support. A validation exit of
zero means well-formed input only.

## `.axl` Meta-Harness Language & Circuit Breaker Showcase

Coding agents can author project-specific verification harnesses declaratively
in `.axl`—capturing specifications, required observations, stratified Kleene
$K_3$ Horn-clause invariants, and fault matrices:

```sh
./scripts/axiom evaluate --input examples/synthetic-meta-harness/dist-consensus-allow.axl
./scripts/axiom evaluate --input examples/synthetic-meta-harness/dist-consensus-split-brain-deny.axl
./scripts/axiom query --input examples/synthetic-meta-harness/dist-consensus-split-brain-deny.axl \
  --goal '[:two-leaders 7]' --format json
./scripts/axiom scaffold --template distributed-systems --project-id my-proj > starter.axl
./scripts/axiom lower-v1 --input examples/synthetic-meta-harness/v1-lowered-allow.axl
./scripts/sbcl --script test/run-tests.lisp
```

Try the end-to-end [Circuit Breaker showcase](examples/circuit-breaker/README.md)
via `./examples/circuit-breaker/run-walkthrough.sh`.

## Durable SQLite Ledger, Observations, Gate & Supervised Execution

Decisions, Git/GitHub observations, bounded diagnostic runs, gate evaluations,
leases, and outbox intents can be recorded to a local hash-chained SQLite
ledger and replayed deterministically:

```sh
./scripts/axiom replay --ledger /tmp/axiom-ledger.db
./scripts/axiom replay --ledger /tmp/axiom-ledger.db --through 1
./scripts/axiom export-bundle --ledger /tmp/axiom-ledger.db --output /tmp/bundle.edn
./scripts/axiom replay --bundle /tmp/bundle.edn
./scripts/axiom run-task --task /path/to/task.edn --adapter process
```

`replay` is read-only and never creates or migrates the ledger: exit `0` on a
valid replay, `4` on invalid input (missing file, bad `--through`, malformed
bundle), `5` on operational failure (tampered bundle, newer schema). Replay
recomputes every recorded decision and reports `:reproduced?`; the ledger is
hash-chained and snapshots are verified before use. The local SQLite ledger is
tamper-evident, not tamper-proof.

## Documentation & Specifications

- [Roadmap](docs/roadmap.md) and [self-hosting gates](docs/self-hosting.md)
- [Meta-Harness `.axl` DSL](docs/meta-harness.md) and [Circuit Breaker showcase](examples/circuit-breaker/README.md)
- [Architecture & trust boundaries](docs/architecture.md) and [offline protocol](docs/protocol.md)
- [Native CL full cutover spec (0008)](specs/0008-cl-full-cutover/requirements.md) and [native self-hosting proof](docs/self-hosting/spec-0008-cl-cutover.md)
- [Initial implementation spec (0001)](specs/0001-offline-kernel/requirements.md) and [meta-harness spec (0007)](specs/0007-cl-meta-harness/requirements.md)
- [Full proposed design](docs/design-plan.md)
- [Contributor workflow](AGENTS.md)

Consumer-specific contracts, policies and integration evidence stay in their
own repositories. Licensed under the existing [MIT license](LICENSE).
