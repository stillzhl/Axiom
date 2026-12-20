# Axiom Spec 0008 — Pure Common Lisp Native Self-Hosting Proof

This artifact was written and admitted by a real worker subprocess driven
end-to-end through the native Common Lisp supervisor CLI:
`./scripts/axiom run-task --task <task.edn> --adapter process` (zero Clojure,
zero JVM).

## Task

- Task ID: `spec-0008-cl-cutover-1`
- Agent argv: `["/usr/bin/python3", "<worker.py>"]` (validated at admission)
- Scope: `docs/self-hosting/` only (`:capability/write-file`)
- Task class: `:task-class/standard` (trust-critical Common Lisp kernel paths under `src/`, `stdlib/prelude.axl`, and `build.lisp` untouched)
- Pinned recipe: `["/bin/sh", "<verify.sh>"]` verifying `docs/self-hosting/spec-0008-cl-cutover.md` exists in the isolated worktree, running `./scripts/sbcl --script test/run-tests.lisp` (all 40 modular Spec `0001`–`0007` suites), and running `./examples/circuit-breaker/run-walkthrough.sh`
- Publication: authorized via `:governance/publication-authorized` (`:governance/authorizer "synth-owner"`, `:governance/policy-id "owner-spec-0008"`)

## Governance Sequence Enforced by Native Common Lisp Supervisor

1. Task admission — `:task/accepted` with validated `:agent/argv` and `:task/pinned-recipe`
2. Publication authorization — `:governance/publication-authorized` recorded in SQLite ledger
3. Lease acquisition — `:lease/acquired` with single-holder fencing token
4. Proposal admission — worker wrote `docs/self-hosting/spec-0008-cl-cutover.md` in an isolated worktree and claimed its exact SHA-256 content digest, cross-checked byte-for-byte
5. Patch admission — worktree diff admitted under the fencing token
6. Post-action verification — pinned recipe executed the full modular Common Lisp test suite (`40 passed, 0 failed`, `1,016` assertions) and the 5-stage circuit-breaker walkthrough
7. Completion & synthetic publication — `:task/completed` and synthetic PR reference (`:pr/published true`) without automatic merge

## Native Runtime Measurements (2026-12-17)

- Native image: `.cache/cl-out/bin/axiom` (`46,472,200` bytes, `sha256:5917cf18a376a329340f5e7805f7df4df5c00cbc765a9150ff6c105f69ba23f9`, ELF 64-bit LSB PIE executable built from root `build.lisp` with `SBCL 2.2.9.debian`, zero JVM / zero Quicklisp dependency)
- Evaluation latency (`evaluate --input examples/synthetic-project/allow.edn`, 5 runs): median `9.09 ms` (min `8.83 ms`, max `9.17 ms`)

## Honest Limits

- The `:process` adapter enforces worktree path confinement, scrubbed environment variables, content-digest cross-checks, and wall-clock timeouts; it is process isolation, not a formal VM sandbox proof.
- Synthetic PR publication records a ledger-bound fake reference (`:pr/kind :fake`); human review gates repository integration and merging.
- This document records the governed run parameters rather than a self-referential `:patch/digest`; ledger digests and full command evidence live in `specs/0008-cl-full-cutover/verification.md`.
