# Axiom

[![axiom-check](https://github.com/stillzhl/Axiom/actions/workflows/ci.yml/badge.svg)](https://github.com/stillzhl/Axiom/actions/workflows/ci.yml)
[![release](https://img.shields.io/github/v/release/stillzhl/Axiom?include_prereleases&label=release)](https://github.com/stillzhl/Axiom/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

**Code generation is cheap; trusting autonomous completion claims is the bottleneck.**

**Axiom** is a single-binary, zero-JVM deterministic verification gate and `.axl`
meta-harness language for coding agents, compiled to native code with Common Lisp
(SBCL). Its **Nomos** rules subsystem and stratified Kleene $K_3$ Datalog engine
check explicit contracts, repository observations, trace invariants, and digested
test/simulation evidence before admitting actions or completion claims.

## What Axiom Stops

- **Unverified "Done!" claims (`:claim-asserted` quarantine):** Agent self-reports
  are kept in `:quarantined-claims` for auditability and *never* discharge
  obligations, fault-matrix cells, or logic rules.
- **Vacuous passes when traces or tests are missing (Kleene $K_3$ 3-valued logic):**
  Rules and `:forall` invariants evaluate to `:satisfied`, `:unknown`, or
  `:violated` under open-world `:required-observations` guards—missing evidence
  exits `3` (`:defer`), never `0` (`:allow`).
- **Out-of-scope edits & silent rule rewriting:** Isolated worktree execution
  (`axiom run-task`), symlink-safe `lstat` checks, raw-byte
  `:action/content-digest` verification, and kernel-path protection prevent a
  candidate agent from mutating files outside its granted scope or rewriting the
  evaluator or policy judging it.

## Install & 30-Second Quickstart

### Prebuilt Binary (`linux-x86_64`, `linux-arm64`, `darwin-arm64`)

Requires system `libsqlite3`, `git`, and `curl` (preinstalled on macOS and
standard Linux distributions). Once `v0.1.0` is published on GitHub Releases,
install the checksum-verified binary to `~/.local/bin/axiom`:

```sh
curl -fsSL https://raw.githubusercontent.com/stillzhl/Axiom/main/scripts/install.sh | sh
```

### From Source (Zero JVM, Zero Quicklisp)

Requires `sbcl`, `libsqlite3`, `git`, `curl`, and `sha256sum`:

```sh
./scripts/check
./examples/circuit-breaker/run-walkthrough.sh
```

`./scripts/axiom` compiles [build.lisp](build.lisp) via `sb-ext:save-lisp-and-die`
into a standalone native executable at `.cache/cl-out/bin/axiom` on first run.

## 60-Second Walkthrough: Catching a Buggy Agent Trace

The runnable [Circuit Breaker showcase](examples/circuit-breaker/README.md)
demonstrates an agent building a `CLOSED -> OPEN -> HALF_OPEN` state machine
under a declarative `.axl` meta-harness (`./examples/circuit-breaker/run-walkthrough.sh`).

### 1. Bootstrap: Quarantine an Unverified Claim (`:defer`, exit `3`)

The agent asserts `[:full-recovery-proved "cycle-1"]` without submitting real
trace observations or test evidence:

```sh
./scripts/axiom evaluate --input examples/circuit-breaker/01-bootstrap-defer.axl --format json
# exits 3 (:defer)
#   "verdict": "defer"
#   "decision/id": "sha256:fd5936a85f83f530af5e546f057a0faf5b88850873736ea7b1f4aefc1ab236d5"
#   "missing-observations": ["cb/state-trace", "cb/fault-log"]
#   "quarantined-claims": [{"id": "ev-claim-ready", "type": "claim-asserted", ...}]

./scripts/axiom next --input examples/circuit-breaker/01-bootstrap-defer.axl --format json
# eligible: ["t-1-state-machine"]
# waiting:  ["t-2-half-open-guard" (depends on "t-1-state-machine"), "t-3-fault-campaign"]
```

### 2. Buggy Trace Detection: Exact Symbolic Counterexample (`:deny`, exit `2`)

Recorded runtime facts show a `HALF_OPEN` stampede (`3 > 1` concurrent probes on
`"win-2"`) and a failed probe (`"ptx-2"`) staying `:half-open` instead of
re-tripping to `:open`. Axiom blocks admission and produces machine-readable
proof trees:

```sh
./scripts/axiom evaluate --input examples/circuit-breaker/02-buggy-half-open-deny.axl --format json
# exits 2 (:deny)
#   "verdict": "deny"
#   "decision/id": "sha256:611a108b21b527e5d174dd9718ab3a4e9d76d438c53a611b967b9282d754fb82"
#   "counterexamples": [{"source": "single-flight-probe", ...}, {"source": "retrip-on-probe-fail", ...}]

./scripts/axiom query \
  --input examples/circuit-breaker/02-buggy-half-open-deny.axl \
  --goal '[:half-open-stampede ?win]' \
  --format json
```

```json
{
  "query/goal": ["half-open-stampede", "?win"],
  "query/truth": "satisfied",
  "query/matches": [
    {
      "goal": ["half-open-stampede", "win-2"],
      "truth": "satisfied",
      "proof": {
        "proof/rule": "probe-stampede",
        "proof/goal": ["half-open-stampede", "win-2"],
        "proof/truth": "satisfied",
        "proof/children": [
          {"proof/rule": "fact", "proof/goal": ["half-open-window", "win-2", 3], "proof/truth": "satisfied"},
          {"proof/rule": "builtin", "proof/goal": [">", 3, 1], "proof/truth": "satisfied"}
        ]
      }
    }
  ]
}
```

### 3. Verified Admission (`:allow`, exit `0`)

Once the implementation passes unit tests, single-flight trace checks, 250-seed
deterministic simulation, 120-seed randomized properties, and both
`deffault-matrix` fault campaigns (`:timeout-burst`, `:intermittent-503`):

```sh
./scripts/axiom evaluate --input examples/circuit-breaker/03-verified-allow.axl --format json
# exits 0 (:allow)
#   "verdict": "allow"
#   "decision/id": "sha256:0aa00225ec7c42c7bed0a2cc6c4b0ddf330ee8e63bd8499eccdc2194abefbebd"
#   "missing-observations": []
#   "obligations": 10 (all satisfied), "quarantined-claims": 1 (still quarantined)
```

## How Axiom Works

```mermaid
flowchart LR
    Contracts["Contracts & Policies<br/>(.axl / .edn)"] --> Ledger["Hash-Chained<br/>SQLite Ledger"]
    Obs["Observations<br/>(Git, GitHub, Traces, Digested Runs)"] --> Ledger
    Ledger --> Eval["Nomos + Kleene K3<br/>Pure Evaluator"]
    Eval -->|"0 :allow"| Sup["Guarded Worktree<br/>Supervisor (run-task)"]
    Eval -->|"2 :deny + proof trees"| Feedback["Actionable Counterexamples<br/>& Blockers"]
    Eval -->|"3 :defer"| Feedback
```

## CLI Commands & Exit-Code Contract

All machine-readable commands support `--format edn` (default) and `--format json`.

| Area | Commands | Purpose |
| --- | --- | --- |
| Meta-harness & Nomos | `lang-spec`, `scaffold`, `validate`, `evaluate`, `status`, `next`, `explain`, `query`, `macroexpand`, `lower-v1` | Author, validate, plan, query, and evaluate `.axl` harnesses and Spec-0001 `.edn` scenarios |
| Local observations | `observe-git`, `digest`, `run` | Capture symlink-safe Git state, raw-byte SHA-256 artifact digests, and pinned bounded probes |
| GitHub & PR gate | `observe-github`, `check-pr`, `gate`, `publish-check`, `policy-approve` | GET-only PR observation, policy digest pinning, bypass-resistant gate evaluation, and governance approvals |
| Ledger & replay | `replay`, `export-bundle` | Read-only deterministic decision replay from hash-chained SQLite ledgers or portable bundles |
| Supervised execution | `run-task` | Run `:fake` or `:process` coding-agent workers inside isolated worktrees with leases, outbox, and digest checks |

**Deterministic exit codes:**

- `0` — `:allow`, valid schema/report, or valid replay
- `2` — `:deny` (policy, invariant, or test obligation violated)
- `3` — `:defer` (missing, stale, incomplete, or untrusted observations/evidence)
- `4` — Invalid input (malformed EDN/AXL, non-stratified negation, missing/bad CLI flags)
- `5` — Operational failure (tampered ledger/bundle, incomplete provider pagination, subprocess timeout)

## Honest Guarantees & Limits

- **No consumer code as policy:** Policies and `.axl` modules execute inside a
  step-bounded pure interpreter (`*read-eval* nil`, zero host `eval`, zero I/O,
  zero FFI).
- **Evidence is not formal proof:** Passing tests, simulations, property
  campaigns, and bounded trace invariants verify explicit declared obligations
  for observed executions—they do **not** establish universal formal correctness.
- **Tamper-evident, not tamper-proof:** `axiom replay` verifies SHA-256 hash
  chains and snapshots across the local SQLite WAL ledger, but cannot stop a
  local superuser from rewriting disk state outside Axiom's trust boundary.
- **Consumer neutrality:** Consumer-specific contracts, policies, and evidence
  stay in consumer repositories; Axiom ships only synthetic examples and
  reusable verification infrastructure.

## Documentation & Specifications

- [Meta-Harness `.axl` Language Reference](docs/meta-harness.md) & [Circuit Breaker Showcase](examples/circuit-breaker/README.md)
- [Architecture & Trust Boundaries](docs/architecture.md) & [Offline Protocol](docs/protocol.md)
- [Delivery Roadmap](docs/roadmap.md) & [Self-Hosting Stages](docs/self-hosting.md)
- [Native CL Full Cutover Spec (0008)](specs/0008-cl-full-cutover/requirements.md) & [Native Self-Hosting Proof](docs/self-hosting/spec-0008-cl-cutover.md)
- [Agent Workflow Bridges Spec (0009 — Accepted)](specs/0009-agent-workflow-bridges/requirements.md)
- [Changelog](CHANGELOG.md), [Contributing Guide](CONTRIBUTING.md), [Contributor Instructions](AGENTS.md), & [MIT License](LICENSE)
