# Axiom

[![axiom-check](https://github.com/stillzhl/Axiom/actions/workflows/ci.yml/badge.svg)](https://github.com/stillzhl/Axiom/actions/workflows/ci.yml)
[![release](https://img.shields.io/github/v/release/stillzhl/Axiom?include_prereleases&label=release)](https://github.com/stillzhl/Axiom/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

**Check what a coding agent actually verified before accepting its work.**

Axiom is a local CLI that checks test reports, execution traces and repository
changes against explicit rules. It can also prove properties of behavior you
model in `.axl`. Your agent, CI job and reviewer see the same decision and
evidence. No LLM or API key required.

Axiom returns **allow** (0) when the required checks pass, **deny** (2) on a
violation or **defer** (3) when required evidence is missing or inconclusive.

## What symbolic AI can guarantee beyond tests

When an agent writes both a patch and its tests, the same mistaken assumption
can slip into both. Suppose the agent starts a worker with
`if active <= limit: active += 1`. With a limit of two, tests for `0 → 1` and
`1 → 2` pass. What happens when the pool is already full?

Write the requirement independently of the patch. **One atomic update must
keep the active count at or below the limit.** In this symbolic proof, `limit`
stands for any positive integer and `active` for any count from zero through
that limit.

For a `defproof`, Axiom first asks the Z3 solver whether the assumptions can
hold at all. It then asks whether any allowed step could produce `next > limit`.
If Z3 proves that no such step exists, the rule holds for every input in the
model.

| Agent's guard | Result for one atomic step |
| --- | --- |
| `active <= limit` | **Deny** (2). One counterexample is `active = 1`, `limit = 1`, `next = 2`. |
| `active < limit` | **Allow** (0). The count stays within the limit even when the pool is full. |

<details>
<summary>Run the proof and change the guard</summary>

Use the [source checkout](#from-source-zero-jvm-zero-quicklisp) with
[Z3](https://github.com/Z3Prover/z3/releases) on your `PATH`. The `v0.2.0`
binary predates `prove`. From the repository root, run the following.

```sh
mkdir -p .cache
cat > .cache/worker-limit.axl <<'AXL'
(let [can-start [:<= :active :limit]]
  (defproof "synth-worker-limit"
    :sorts {:active :int :limit :int :next :int}
    :premise [:and [:> :limit 0] [:>= :active 0] [:<= :active :limit]
               [:= :next [:ite can-start [:+ :active 1] :active]]]
    :conclusion [:<= :next :limit]))
AXL
./scripts/axiom prove --input .cache/worker-limit.axl --format json
```

The first run exits 2. Look for `counterexample-found` and the values in
`declarations[0].model`. Change only the first line of the file to
`(let [can-start [:< :active :limit]]` and rerun the last command. The same
property now returns `proved` (exit 0).

</details>

**The guarantee depends on how faithfully the model describes the code.**
Axiom doesn't automatically translate the agent's source into a proof. If
two workers can check the count before either increments it, the atomicity
assumption fails. Review how the code enforces it, turn the counterexample
into a regression test, and check [execution traces](examples/circuit-breaker/README.md)
for concurrent starts.

## Two green pytest runs. One missing regression test.

An agent runs a different subset of tests after a change. Both runs say
`2 passed`. The second run added a public document test but dropped the
cross-tenant access check. The [pytest guard](integrations/pytest/README.md)
compares the identities of the tests that passed.

```text
DENY  1/2 previously passing tests still pass
  missing: 'examples.pytest-retention.test_access'::'test_cross_tenant'

ALLOW  2/2 previously passing tests still pass
```

Reproduce the denial and then the full-suite recovery with Python 3.9+ and
pytest installed. On [supported platforms](#install-axiom), run the following
in a fresh shell. The installer verifies the release archive and keeps the
binary inside the checkout.

```sh
git clone https://github.com/stillzhl/Axiom.git
cd Axiom
./scripts/install.sh --version v0.2.0 --install-dir "$PWD/.cache/bin"
AXIOM_BIN="$PWD/.cache/bin/axiom" ./examples/pytest-retention/run-demo.sh
```

**Compare your own reports** using a trusted baseline and a fresh candidate from
`python3 -m pytest --junitxml=...`. Keep the pytest exit check too. A test can
keep its name while losing an assertion.

```sh
AXIOM_BIN="$PWD/.cache/bin/axiom" python3 -I integrations/pytest/guard.py before.xml after.xml --json
```

[Set up pytest in your repo](integrations/pytest/README.md) ·
[Block a premature agent stop](integrations/claude-code/README.md) ·
[Try the circuit breaker bug](examples/circuit-breaker/README.md) ·
[Run 10 offline scenarios](examples/agent-benchmark/README.md)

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

## Install Axiom

### Prebuilt Binary (`linux-x86_64`, `linux-arm64`, `darwin-arm64`)

Prebuilt `v0.1.0`+ native binaries for `linux-x86_64`, `linux-arm64`, and
`darwin-arm64` are live on [GitHub Releases](https://github.com/stillzhl/Axiom/releases)
and verified fail-closed against `SHA256SUMS`. Requires system `libsqlite3`,
`git`, and `curl` (preinstalled on macOS and standard Linux distributions):

```sh
curl -fsSL https://raw.githubusercontent.com/stillzhl/Axiom/main/scripts/install.sh | sh
```

Pin an exact release tag in CI or team scripts with `--version`:

```sh
curl -fsSL https://raw.githubusercontent.com/stillzhl/Axiom/main/scripts/install.sh | sh -s -- --version v0.2.0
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

## Wire Axiom Into Your Agent Workflow

### 1. Ingest Real Test & Trace Outputs

An `ingest` exit of 0 means the report was parsed. Even a failed or empty suite
can produce a valid event. Include that event in the harness's `:events` before
running `evaluate` or `agent-gate`. Neither command reads a separate ingestion
ledger automatically. The [pytest guard](integrations/pytest/guard.py) handles
that step for a pair of pytest reports.

Convert JUnit XML reports, `go test -json` streams, or JSONL trace tuples into
SHA-256-digested Canonical v1 events capped strictly at `:trust/local-diagnostic`
(4 MiB bound, fail-closed `<!DOCTYPE`/`<!ENTITY` rejection, non-vacuous `0`-test
and truncated-stream detection):

```sh
axiom ingest --kind junit-xml --input build/junit.xml --obligation ob-unit-tests --ledger .axiom/ledger.db --format json
axiom ingest --kind go-test-json --input build/go-test.jsonl --obligation ob-go-tests --ledger .axiom/ledger.db --format json
axiom ingest --kind jsonl-facts --input build/trace-facts.jsonl --observation-kind sm/transition-trace --format json
```

### 2. Block Premature Agent Stops (Claude Code / Codex / Antigravity / Cursor)

Evaluate the harness read-only and emit a bounded, prompt-escape-redacted stop
decision before an agent declares victory:

```sh
axiom agent-gate --input axiom.axl --protocol claude-stop-hook --format json
# exits 0 -> {"decision":"approve", ...}
# exits 2 (:deny) or 3 (:defer) -> {"decision":"block", "reason":"...", "axiom":{...}}
```

Drop-in templates: [Claude Code `Stop` Hook](integrations/claude-code/README.md)
and [Portable Coding-Agent Skill (`SKILL.md`)](integrations/agent-skill/SKILL.md)
for Claude Code, Codex CLI, Antigravity, and Cursor.

### 3. Gate Pull Requests with GitHub Actions

Use Axiom's root composite action ([`action.yml`](action.yml)) to install a
`SHA256SUMS`-verified release binary, publish a verdict summary to
`$GITHUB_STEP_SUMMARY`, and fail closed on `:deny`, `:defer`, or invalid inputs:

```yaml
- uses: stillzhl/Axiom@v0.2.0
  with:
    version: v0.2.0
    command: evaluate
    input: axiom.axl
```

### 4. Scaffold Domain Harnesses in 1 Second

Generate a validated starter `.axl` contract from any of the 5 built-in
templates (`default`, `distributed-systems`, `state-machine`, `api-authz`,
`db-migration`):

```sh
axiom scaffold --template state-machine --project-id synth-service > axiom.axl
axiom validate --input axiom.axl --format json
```

## Reproducible 10-Scenario Agent Verification Benchmark

Run the offline, zero-network synthetic benchmark suite
([`examples/agent-benchmark/README.md`](examples/agent-benchmark/README.md)):

```sh
./examples/agent-benchmark/run-benchmark.sh
```

Exercises `axiom ingest`, `axiom evaluate`, and
`axiom agent-gate --protocol claude-stop-hook` across 9 coding-agent failure
modes and 1 verified clean baseline:

- **`0/9` false accepts** across bluffed `:claim-asserted` completions, `0`-test
  JUnit suites, truncated `go test -json` streams, missing `:required-observations`
  domain traces, `HALF_OPEN` concurrency stampedes, cross-tenant authz leaks,
  unguarded destructive DDL migrations, consensus split-brain, and out-of-scope
  edits.
- **`1/1` true accept** on the verified clean candidate (complete traces +
  ingested passing JUnit report, with self-claims still quarantined).
- **`10/10` deterministic `:decision/id` replay** across repeated runs and
  100% Claude Code `Stop` hook alignment (`block` on `01`–`09`, `approve` on
  `10`).

## How Axiom Works

Axiom ships as a native Common Lisp (SBCL) binary. Its `.axl` language defines
contracts, tasks and invariants. The optional pytest integration uses Python.

The Nomos rules subsystem uses stratified Datalog and three-valued Kleene
$K_3$ logic to distinguish missing evidence from a demonstrated violation.
In the [access control example](examples/agent-benchmark/scenarios/06-cross-tenant-authz-leak.axl),
the unit tests pass. Axiom still derives `tenant-leak` from a recorded grant
on request `req-2` because the actor and resource belong to different tenants.

For formal proofs, Axiom compiles the property to SMT-LIB and runs Z3 through
a separate adapter. To require a live proof before accepting an agent's work,
add a `:formal-proof` obligation to the harness and pass
`--z3 PATH --require-z3-version X.Y.Z` to `evaluate` or `agent-gate`.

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
| Symbolic checks | `prove`, `check-relation` | Prove properties with Z3 or check coverage and invariants over a finite table |
| Meta-harness & Nomos | `lang-spec`, `scaffold`, `validate`, `evaluate`, `status`, `next`, `explain`, `query`, `macroexpand`, `lower-v1` | Author, validate, plan, query, and evaluate `.axl` harnesses and Spec-0001 `.edn` scenarios |
| Agent & test bridges | `ingest`, `agent-gate` | Parse JUnit XML, `go test -json`, and JSONL traces into digested events; emit prompt-escape-safe stop-gate decisions |
| Local observations | `observe-git`, `digest`, `run` | Capture symlink-safe Git state, raw-byte SHA-256 artifact digests, and pinned bounded probes |
| GitHub & PR gate | `observe-github`, `check-pr`, `gate`, `publish-check`, `policy-approve` | GET-only PR observation, policy digest pinning, bypass-resistant gate evaluation, and governance approvals |
| Ledger & replay | `replay`, `export-bundle` | Read-only deterministic decision replay from hash-chained SQLite ledgers or portable bundles |
| Supervised execution | `run-task` | Run `:fake` or `:process` coding-agent workers inside isolated worktrees with leases, outbox, and digest checks |

**Deterministic exit codes:**

- `0` — `:allow`, valid schema/report, or valid replay
- `2` — `:deny` (violated obligation, counterexample, or impossible proof premise)
- `3` — `:defer` (missing, stale, incomplete, or untrusted evidence, or solver `unknown`)
- `4` — Invalid input (malformed EDN/AXL, non-stratified negation, missing/bad CLI flags)
- `5` — Operational failure (tampered ledger/bundle, incomplete provider pagination, subprocess timeout)

## Honest Guarantees & Limits

- **No consumer code as policy:** Policies and `.axl` modules execute inside a
  step-bounded pure interpreter (`*read-eval* nil`, zero host `eval`, zero I/O,
  zero FFI).
- **Tests and trace rules** cover observed executions. A successful `defproof`
  covers the stated property for all inputs satisfying its premises.
  Axiom rejects impossible premises (`deny`), defers on solver `unknown` and
  treats timeouts as operational failures. None of these outcomes grants approval.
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
- [Agent Workflow Bridges Spec (0009 — Verified)](specs/0009-agent-workflow-bridges/requirements.md) & [Verification Record](specs/0009-agent-workflow-bridges/verification.md)
- [Agent Verification Benchmark Spec (0010)](specs/0010-agent-verification-benchmark/requirements.md) & [10-Scenario Benchmark](examples/agent-benchmark/README.md)
- [Pytest Guard](integrations/pytest/README.md) & [Test Retention Spec (0011)](specs/0011-pytest-retention/requirements.md)
- [Formal Proofs and Relation Tables (0012)](specs/0012-formal-proofs-and-relations/design.md) & [Verification Record](specs/0012-formal-proofs-and-relations/verification.md)
- [Changelog](CHANGELOG.md), [Contributing Guide](CONTRIBUTING.md), [Contributor Instructions](AGENTS.md), & [MIT License](LICENSE)
