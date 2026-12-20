# 0009 — Developer & Agent Workflow Bridges

Status: Implemented (`2026-12-20`) — `T1`–`T6` implemented and locally verified;
remote `macos-15` CI parity check pending on PR #51. See
[acceptance.md](acceptance.md) and [verification.md](verification.md).

Authority: The repository owner's `2026-12-19` instructions ("All these 3 in
sequence" and `"/swarm on the operation of this repo as you suggested
previously autonomously"`) authorize drafting and implementing Spec `0009` to
deliver Phase 2 developer and coding-agent workflow bridges (pure test/trace
ingestion, coding-agent stop-gate projection and integration packs, reusable
composite GitHub Action, practical `.axl` domain scaffold templates, and
cross-platform POSIX probe portability) while preserving Axiom's pure-core
boundary and Spec `0001`–`0008` verification contracts.

## Repository boundary

Axiom remains strictly consumer-agnostic. Consumer-specific contracts,
policies, CI workflows, repositories, and evidence stay in consumer
repositories, never in Axiom. All fixtures, templates, integration examples,
and tests under this spec are synthetic (`synth-*`, `synthetic-*`). The MIT
[LICENSE](../../LICENSE) is preserved untouched.

## Requirements

- **R1 — Pure Deterministic Test & Trace Ingestors (`axiom.ingest` + `axiom ingest`)**:
  Provide pure `:cl`-only parsers in `src/ingest.lisp` (zero file I/O, zero
  subprocesses, zero sockets, zero FFI, zero host `eval`) and explicit CLI
  file/ledger wiring in `src/cli.lisp` exposing:

  ```sh
  axiom ingest --kind junit-xml|go-test-json|jsonl-facts \
    --input PATH \
    --obligation ID | --observation-kind KEYWORD \
    [--producer ID] [--observed-at EPOCH] [--contract-digest DIGEST] \
    [--ledger PATH] [--format edn|json]
  ```

  Invariants:
  - Enforce a strict bounded input read cap `+max-ingest-bytes+ = 4194304`
    (4 MiB); oversized or non-UTF-8 inputs fail closed with `:invalid` (exit `4`).
  - **JUnit XML (`--kind junit-xml`)**: Reject any `<!DOCTYPE` or `<!ENTITY`
    declarations fail-closed (`:invalid`, exit `4`) to prevent entity-expansion
    or XXE attacks. Emit a Canonical v1 `:evidence-recorded` event bound to the
    raw file's `sha256-bytes` digest (`:artifact/digest`) and byte size
    (`:artifact/size-bytes`). A suite with `0` testcases **must never** emit
    `:passed? true`—it emits `:passed? false` / `:result :inconclusive` with
    reason `:empty-test-suite` to prevent vacuous `:allow`.
  - **Go `test -json` (`--kind go-test-json`)**: Parse line-delimited JSON
    objects using `axiom.canonical:json-parse`. Treat any truncated stream that
    lacks a terminal package event (`"Action"` in `{"pass", "fail", "skip"}`
    without `"Test"`) or contains malformed lines as incomplete
    (`:complete? false`, `:result :inconclusive` / `:unknown` -> `:defer`, or
    `:invalid` exit `4` on malformed JSON), never admitting a partial stream as
    `:passed? true`. Require at least one executed test or explicit non-empty
    package pass; empty streams cannot discharge obligations.
  - **JSONL Trace Facts (`--kind jsonl-facts`)**: Parse line-delimited JSON
    objects/arrays representing declarative trace tuples into a Canonical v1
    `:observation-recorded` event keyed by `--observation-kind`, rejecting
    arbitrary code, unparsed trailing tokens, or schema-invalid values
    (`:invalid`, exit `4`).
  - **Trust-mark ceiling**: Every locally ingested event is tagged strictly at
    `:trust/local-diagnostic`. Local file ingestion **must never** mint or
    forge `:trust/remote-ci`, `:trust/provider-observed`, or
    `:trust/provider-authenticated`.
  - **Optional ledger persistence**: When `--ledger PATH` is provided, append
    the validated Canonical v1 event via `axiom.adapters.store` and record the
    raw input artifact digest without mutating any existing Spec `0002`–`0006`
    hash-chain rules.

- **R2 — Coding-Agent Stop-Gate Projection & Integration Packs (`axiom agent-gate` + `integrations/`)**:
  Provide a deterministic, read-only CLI subcommand:

  ```sh
  axiom agent-gate --input MODULE.axl|SCENARIO.edn \
    [--protocol generic|claude-stop-hook] \
    [--max-items N] [--format json|edn]
  ```

  Invariants:
  - Evaluates the input through the existing pure v1/v2 evaluator (`axiom.harness`
    or `axiom.kernel-v1`) without executing consumer code or mutating repository
    state.
  - Projects a bounded, deterministic blocker summary containing `:verdict`,
    `:decision/id`, `:blocking-obligations`, `:counterexamples`, `:next-tasks`,
    and `:quarantined-claims`.
  - Scrubs or flags prompt-injection directives inside untrusted strings
    (reusing `axiom.execute:prompt-escape-p`) so untrusted agent claims or test
    messages cannot smuggle control directives into downstream agent prompts.
  - Under `--protocol claude-stop-hook --format json`, outputs a minimal
    hook-compatible JSON envelope (`decision: "approve"` on `:allow` exit `0`;
    `decision: "block"` with structured `reason` and blocker summary on `:deny`
    exit `2` or `:defer` exit `3`; fail-closed error on exit `4`/`5`).
  - Provide copyable, consumer-neutral integration templates under:
    - `integrations/claude-code/` (`Stop` hook settings snippet + `SKILL.md`)
    - `integrations/agent-skill/SKILL.md` (portable coding-agent skill for
      Codex CLI, Antigravity, and Cursor teaching agents how to run
      `axiom lang-spec`, `axiom scaffold`, `axiom ingest`, `axiom evaluate`,
      and `axiom query` while respecting claim quarantine).

- **R3 — Reusable Composite GitHub Action (`action.yml`)**:
  Provide a root composite GitHub Action (`action.yml`) so consumer
  repositories can gate pull requests with a pinned Axiom release:
  - Downloads a checksum-pinned `axiom` release archive for `linux-x86_64`,
    `linux-arm64`, or `darwin-arm64` and verifies `SHA256SUMS` before executing
    (fail-closed on checksum mismatch or missing version pin).
  - Supports `command` in `{validate, evaluate, gate}` and `format` in
    `{json, edn}`.
  - Writes a concise, deterministic Markdown summary (verdict, `:decision/id`,
    quarantined claims, missing observations, failing obligations, and
    counterexample derivations) to `$GITHUB_STEP_SUMMARY`.
  - Preserves Axiom's fail-closed exit-code semantics (`0` passes the workflow
    step; `2`, `3`, `4`, and `5` fail the workflow step) and exposes structured
    outputs (`verdict`, `decision-id`, `exit-code`).

- **R4 — Practical 2027 `axiom scaffold` Domain Templates**:
  Extend `axiom.harness:scaffold-template` with three synthetic,
  consumer-neutral starter templates alongside `default` and
  `distributed-systems`:
  1. `state-machine`: transition invariants, illegal-transition counterexamples,
     simulation and fault-matrix obligations.
  2. `api-authz`: tenant/role isolation rules, fail-closed missing-audit-trace
     guards, and property-test obligations.
  3. `db-migration`: forward/rollback rehearsal checks, destructive-DDL guard
     rules, and trace-invariant non-vacuity checks.
  All 5 templates must pass `axiom validate` cleanly on generation, and
  `axiom lang-spec` must list the full catalog of supported scaffold templates.

- **R5 — Cross-Platform POSIX Probe Portability & macOS CI Parity**:
  Normalize synthetic runner probe executables in
  `resources/axiom/run-registry.edn` (`/usr/bin/true`, `/usr/bin/false`—or
  verified cross-platform POSIX locations present on both Ubuntu 24.04 and
  macOS 15) and add macOS (`macos-15`) execution of
  `./scripts/sbcl --script test/run-tests.lisp` to `.github/workflows/ci.yml`,
  without altering any Spec `0001`–`0008` Canonical v1 decision digests or
  pinned test expectations.

## Explicit Non-Goals

- No LLM inference, prompt evaluation, or external AI API calls inside Axiom.
- No host `cl:eval`, shell interpolation, or execution of untrusted consumer
  code as policy.
- No automatic pull request merge or bypass of branch-protection rules.
- No elevation of locally ingested test or trace files to `:trust/remote-ci` or
  `:trust/provider-authenticated`.
- No consumer-specific schemas, private hostnames, or repository policies
  embedded inside Axiom.
