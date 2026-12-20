# Contributing to Axiom

Thank you for your interest in contributing to Axiom. Please read
[AGENTS.md](AGENTS.md) before making semantic changes—this guide summarizes the
practical workflow and architecture boundaries.

## Spec-Driven Workflow

Every behavioral or contract change follows a numbered spec under `specs/`:

1. **Read the applicable spec** before editing code.
2. **Record the spec first:** `requirements.md`, `design.md`, `tasks.md`, and
   `acceptance.md` (with clear provenance for scope decisions).
3. **Implement bounded slices** keeping the core pure and adapters explicit.
4. **Verify locally** with `./scripts/check` and update the spec's
   `verification.md` with honest observed evidence before opening a PR.

Do not invent independent review or mark broader milestones (`M0`, `M6`, etc.)
`Verified` from partial evidence.

## Architecture Invariants

- **Pure core (`src/*.lisp`, `:cl` only):** Zero file I/O, zero subprocesses,
  zero sockets, zero FFI, and zero host `eval` (`*read-eval* nil` everywhere).
  Static scans in `test/spec-0004-github-test.lisp` enforce these boundaries.
- **Explicit adapters (`src/adapters/*.lisp`, `src/supervisor.lisp`,
  `src/cli.lisp`):** All filesystem, subprocess, SQLite FFI, Git, and GET-only
  GitHub interactions live here.
- **Declarative policies:** Policies and `.axl` meta-harnesses are evaluated
  inside Axiom's step-bounded interpreter. Consumer code is never evaluated as
  policy.
- **Kernel-path protection:** Trust-critical kernel modules listed in
  `src/execute.lisp` (`+kernel-paths+`) require `:task-class/self-modifying` and
  verification under a pinned previous evaluator.
- **Consumer neutrality & MIT license:** Keep all examples, templates, and tests
  synthetic (`synth-*`, `synthetic-*`, `circuit-breaker`). Consumer-specific
  contracts and evidence belong in consumer repositories. Preserve [LICENSE](LICENSE).

## Local Build & Verification

On Linux with `sbcl`, `libsqlite3`, `git`, `curl`, and `sha256sum` (zero JVM,
zero Quicklisp):

```sh
# Run the full Spec 0001-0008 verification suite (builds binary + runs 40 test suites + CLI/ledger gates)
./scripts/check

# Run just the modular Common Lisp unit/integration/adversarial test suite
./scripts/sbcl --script test/run-tests.lisp

# Run the 5-stage Circuit Breaker meta-harness walkthrough
./examples/circuit-breaker/run-walkthrough.sh

# Check whitespace and patch hygiene
git diff --check
```

## High-Value Contribution Areas

Safe, high-impact places to start (outside the trust-critical kernel):

- **`.axl` scaffold templates:** Synthetic domain starter harnesses (see
  [Spec 0009](specs/0009-agent-workflow-bridges/requirements.md) R4:
  `state-machine`, `api-authz`, `db-migration`).
- **Test & trace format ingestors:** Pure bounded parsers converting standard CI
  and test-runner outputs into Canonical v1 `:evidence-recorded` and
  `:observation-recorded` events (see Spec 0009 R1).
- **Coding-agent integration guides & hooks:** Copyable hook and skill configs
  wiring coding agents to `axiom evaluate` / `axiom query` without elevating
  unverified self-claims.
- **Adversarial & edge-case tests:** Synthetic bypass attempts, malformed inputs,
  and boundary cases strengthening fail-closed guarantees.
