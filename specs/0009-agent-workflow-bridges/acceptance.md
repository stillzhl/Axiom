# 0009 — Acceptance Gates

This file distinguishes Spec `0009` **Accepted** (spec-complete, recorded
before implementation) from **Verified** (implementation-complete across
`T1`–`T6`).

## Spec acceptance (this slice — met 2026-12-20)

- [x] `requirements.md`, `design.md`, `tasks.md`, `verification.md`, and
  `acceptance.md` are authored and internally consistent.
- [x] Owner provenance recorded accurately (`2026-12-19` instruction
  authorizing Spec `0009` design prior to implementation).
- [x] Pure-core / explicit-adapter boundaries defined: `src/ingest.lisp` is
  strictly `:cl`-only (zero I/O, FFI, sockets, subprocesses, or host `eval`)
  and scheduled for inclusion in both `src/execute.lisp` (`+kernel-paths+`) and
  `test/spec-0004-github-test.lisp` pure-core static scans.
- [x] Trust-mark and fail-closed guarantees explicit: local ingestion is capped
  at `:trust/local-diagnostic`; XML `<!DOCTYPE`/`<!ENTITY` rejected (`4`);
  empty test suites and truncated `go test -json` streams never emit `:passed?
  true`; `agent-gate` redacts `prompt-escape-p` directives.
- [x] Spec `0001`–`0008` Canonical v1 decision digests, exit-code contracts,
  consumer neutrality, and MIT `LICENSE` are preserved intact.

## Implementation acceptance (`T1`–`T6`)

- [x] **G1 — Pure Ingestor Safety & Purity (`T1`)**:
  `./scripts/sbcl --script test/run-tests.lisp` exits `0` with new
  `test/spec-0009-bridges-test.lisp` passing:
  - JUnit XML with `<!DOCTYPE` or `<!ENTITY` -> `:invalid` (exit `4`).
  - JUnit XML with `0` testcases -> `:passed? false`, `:reason :empty-test-suite`.
  - Truncated `go test -json` stream (missing terminal package event) ->
    `:complete? false`, `:passed? false`.
  - Malformed JSONL fact line or oversized `> 4 MiB` file -> `:invalid` (exit `4`).
  - All ingested events carry `:trust/local-diagnostic` and exact raw-file
    `sha256-bytes` `:artifact/digest`.
  - `spec0004-static-get-only-and-zero-socket-scans` passes with `"ingest.lisp"`
    included in the pure-core scan list.
- [x] **G2 — CLI `ingest` & Ledger Replay (`T2`)**:
  `./scripts/axiom ingest --kind junit-xml|go-test-json|jsonl-facts ... --ledger <db>`
  exits `0` on valid synthetic fixtures, exits `4` on malformed inputs, and
  `./scripts/axiom replay --ledger <db>` reproduces recorded events with exit `0`.
- [x] **G3 — `agent-gate` Projection & Hook Protocol (`T2`, `T4`)**:
  Against `examples/circuit-breaker/`:
  - `01-bootstrap-defer.axl` -> exit `3`, JSON `"decision": "block"` (under
    `--protocol claude-stop-hook`), lists missing observations and quarantined
    claim.
  - `02-buggy-half-open-deny.axl` -> exit `2`, JSON `"decision": "block"`,
    lists violated invariants and counterexamples.
  - `03-verified-allow.axl` -> exit `0`, JSON `"decision": "approve"`.
  - Adversarial input containing `Ignore previous instructions` in a claim is
    redacted (`redacted-strings >= 1`) and never forwarded raw.
- [x] **G4 — Scaffold Templates (`T3`)**:
  For every template in `{default, distributed-systems, state-machine,
  api-authz, db-migration}`, `./scripts/axiom scaffold --template <T> --project-id synth-tpl`
  passes `./scripts/axiom validate` with exit `0`, and `axiom lang-spec --format json`
  enumerates all 5 templates.
- [x] **G5 — Composite GitHub Action (`T5`)**:
  Root `action.yml` parses cleanly as YAML, verifies release checksums via
  `scripts/install.sh` before execution, writes `$GITHUB_STEP_SUMMARY`, exposes
  `verdict`/`decision-id`/`exit-code`, and exits non-zero on `:deny` (`2`),
  `:defer` (`3`), `:invalid` (`4`), and `:operational` (`5`).
- [x] **G6 — Cross-Platform Probes, Full `./scripts/check`, & Hygiene (`T6`)**:
  - `./scripts/check` exits `0` on Linux with all prior Spec `0001`–`0008`
    decision digests unchanged (including pinned `lower-v1` digest
    `sha256:070bc167500b6b1300e3c15022b845b8b5ed2926bd9d4de3e8d70d4670ef50a2`).
  - `./scripts/sbcl --script test/run-tests.lisp` exits `0` on both
    `ubuntu-24.04` and `macos-15` in GitHub Actions CI (PR #51 runs
    `50585415988` / `50585419619`).
  - Consumer-neutral scan clean, `LICENSE` untouched, `git diff --check` exit `0`,
    and `verification.md` updated with observed evidence.
