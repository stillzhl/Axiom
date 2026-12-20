# Axiom Spec 0007 — Clojure-Governed Common Lisp Self-Hosting Proof

This artifact was written and admitted by a real worker subprocess driven
end-to-end through the unmodified Clojure supervisor CLI:
`./scripts/clj -m axiom.cli run-task --task <task.edn> --adapter process`.

## Task

- Task ID: `spec-0007-cl-governance-1`
- Agent argv: `["/usr/bin/python3", "<worker.py>"]` (validated at admission per A1)
- Scope: `docs/self-hosting/` only (`:capability/write-file`)
- Task class: `:task-class/standard` (trust-critical Clojure kernel `src/axiom/**` untouched)
- Pinned recipe: `["/bin/sh", "<verify.sh>"]` verifying `docs/self-hosting/spec-0007-cl-governance.md` exists in the worktree, running `.cache/cl-out/bin/axiom evaluate` on `examples/synthetic-meta-harness/dist-consensus-allow.axl`, and running `./scripts/sbcl --script cl/test/run-tests.lisp`
- Publication: authorized via `:governance/publication-authorized` (`:governance/authorizer "synth-owner"`, `:governance/policy-id "owner-spec-0007"`)

## Governance Sequence Enforced by Clojure Supervisor

1. Task admission — `:task/accepted` with validated `:agent/argv` and `:task/pinned-recipe`
2. Publication authorization — `:governance/publication-authorized` recorded in SQLite ledger
3. Lease acquisition — `:lease/acquired` with single-holder fencing token
4. Proposal admission — worker wrote `docs/self-hosting/spec-0007-cl-governance.md` in an isolated worktree and claimed its exact SHA-256 content digest, cross-checked byte-for-byte
5. Patch admission — worktree diff admitted under the fencing token
6. Post-action verification — pinned recipe executed the Common Lisp test suite and native SBCL binary inside the worktree (`11 passed, 0 failed`, `dist-consensus-allow` exit `0`)
7. Completion & synthetic publication — `:task/completed` and synthetic PR reference (`:pr/published true`) without automatic merge

## Native Runtime & Benchmark Measurements (2026-12-16)

- Native image: `.cache/cl-out/bin/axiom` (`46,341,120` bytes, `sha256:bed492de98fb51051b1636e6da2068a4759059498b0ba766cb37810ff1e9c0d3`, ELF 64-bit LSB PIE executable built with SBCL `2.2.9.debian`, zero Quicklisp/JVM runtime dependency)
- Evaluation latency (`evaluate --input examples/synthetic-project/allow.edn`):
  - Native Common Lisp (SBCL binary, 5 runs): median `8.19 ms` (min `8.05 ms`, max `9.01 ms`)
  - Reference Clojure JVM (`./scripts/clj -m axiom.cli`, 3 runs): median `3581.16 ms` (min `3567.03 ms`, max `3688.94 ms`)
  - Measured median speedup: `437.3x`

## Honest Limits

- The `:process` adapter enforces worktree path confinement, scrubbed environment variables, content-digest cross-checks, and wall-clock timeouts; it is process isolation, not a formal VM sandbox proof.
- Synthetic PR publication records a ledger-bound fake reference (`:pr/kind :fake`); human review gates repository integration and merging.
- This document records the governed run parameters rather than a self-referential `:patch/digest`; ledger digests and full command evidence live in `specs/0007-cl-meta-harness/verification.md`.
