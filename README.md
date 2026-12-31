# Axiom

[![axiom-check](https://github.com/stillzhl/Axiom/actions/workflows/ci.yml/badge.svg)](https://github.com/stillzhl/Axiom/actions/workflows/ci.yml)
[![release](https://img.shields.io/github/v/release/stillzhl/Axiom?include_prereleases&label=release)](https://github.com/stillzhl/Axiom/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

**Check what a coding agent actually verified before accepting its work.**

Axiom is a local CLI that checks test reports, execution traces and repository
changes against explicit rules. It can also prove properties of behavior you
model in Common Lisp ([`axiom.dsl`](examples/lisp-project-dsl/README.md),
expanded into Canonical v1 `.edn`; legacy `.axl` remains supported during
transition). Your agent, CI job and reviewer see the same decision and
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
cat > .cache/worker-limit.lisp <<'LISP'
(let ((can-start #(:<= :active :limit)))
  (defproof "synth-worker-limit"
    :sorts (dict :active :int :limit :int :next :int)
    :premise (vec :and #(:> :limit 0) #(:>= :active 0) #(:<= :active :limit)
                  (vec := :next (vec :ite can-start #(:+ :active 1) :active)))
    :conclusion #(:<= :next :limit)))
LISP
./scripts/axiom-dsl-emit --input .cache/worker-limit.lisp --output .cache/worker-limit.edn
./scripts/axiom prove --input .cache/worker-limit.edn --format json
```

The first run exits 2. Look for `counterexample-found` and the values in
`declarations[0].model`. Change only the first line of `.cache/worker-limit.lisp`
to `(let ((can-start #(:< :active :limit)))`, re-emit `.cache/worker-limit.edn`,
and rerun `prove`. The same property now returns `proved` (exit 0).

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

## Define correctness in project terms

Axiom is a **meta-harness** for building your own correctness checks. Project
harnesses must be both **human-readable and programmable** in your team's domain
vocabulary—authored in **native Common Lisp (`axiom.dsl`)** and expanded once on
reviewed revisions via `scripts/axiom-dsl-emit` into static, inspectable
Canonical v1 `.edn` data (with declarative `:blob-bindings` for candidate
`--blob` receipts). The offline `axiom` evaluator **never executes host Common
Lisp as policy**; developers, agents, and CI evaluate pure canonical data with
no LLM or API key required.

> **`.axl` Deprecation Notice:** `.axl` is **deprecated** in favor of native
> Common Lisp (`axiom.dsl` + `scripts/axiom-dsl-emit` -> Canonical v1 `.edn`;
> see [Spec 0019](specs/0019-lisp-project-dsl/requirements.md) and the
> [Common Lisp Project DSL walkthrough](examples/lisp-project-dsl/README.md)).
> Existing `.axl` examples and commands below remain supported intact during the
> transition window as the regression and equivalence oracle.

In a worker pool, the reviewer needs to know which states are allowed,
what an operation must preserve and whether it can ever change the count.

```lisp
(defparameter *assume*           (vec :and (vec :> :limit 0) (within-limit :active)))
(defparameter *must-always*      (within-limit :next))
(defparameter *must-be-possible* (vec :not (vec := :next :active)))

(defparameter *operations*
  (list (reserve "start" 1)
        (release "finish" 1)))
```

The project defines `within-limit`, `reserve` and `release`. Run
`scripts/axiom-dsl-emit --format markdown` on reviewed `.lisp` contracts to
inspect the Lisp source alongside its canonical `.edn` expansion and digest, or
`axiom evaluate --format markdown` on emitted `.edn` (or legacy `.axl`) with
candidate `--blob` inputs to see each rule expanded alongside its evidence. For
example, the generated review for `start` distinguishes three questions.

| Review question | What the check establishes |
| --- | --- |
| Can starting a worker exceed capacity? | One atomic update preserves `0 ≤ next ≤ limit` for every valid count and positive integer limit. |
| Could the rule simply prevent every start? | A witness shows a start from zero to one at capacity one. |
| Does the code follow the rule? | At the sample capacity of two, six observed calls must match the model. A third worker triggers a denial even when the proof passes. |

[Build a Common Lisp project DSL (Recommended)](examples/lisp-project-dsl/README.md) ·
[Legacy `.axl` project DSL oracle](examples/project-dsl/README.md) ·
[Define a system and replay a failed handover](examples/system-completeness/README.md) ·
[Catch a hidden counter bug](examples/history-checks/README.md#what-happens-on-tap-five) ·
[Meta-harness & `.axl` deprecation guide](docs/meta-harness.md)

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

### 4. Define a project language

From a source checkout, generate a starter in a fresh directory and validate
its structure. The [walkthrough](examples/project-dsl/README.md) shows how
to run the proof, supply observations and add a new operation.

```sh
mkdir -p .cache/pool
./scripts/axiom scaffold --template project-dsl --project-id synth-pool > .cache/pool/axiom.axl
./scripts/axiom validate --input .cache/pool/axiom.axl --format json
```

Other templates include `default`, `distributed-systems`, `state-machine`,
`api-authz` and `db-migration`.

### 5. Define what counts as a complete system

A service that **never promotes a replacement** can pass a check that forbids
two owners writing after promotion. Require successful recovery too. The
[write authority example](examples/system-completeness/README.md) declares
every state and input, including rejections, and names both sequences.

```sh
d=examples/system-completeness
./scripts/axiom evaluate --input "$d/service.axl" --blob model="$d/broken.json" --format markdown
```

Expect a denial at step three (exit 2). The report draws the required
transitions and replays the candidate up to the first wrong reply. An
[optional C4 map](examples/system-completeness/README.md#review-the-architecture)
connects that step to its caller, component, source and affected requirements.
The guarantee covers the submitted atomic model. Relating that model to
running code requires separate evidence.

### 6. Check whether the gate catches a known bug

A fare reader can pass every state/input check and still admit a fourth tap
on a spent pass. Its retry counter survives between calls. Declare a case
that exposes that hidden state, then require the gate to catch it.

```clojure
(history-gate "synth-transit" single-ride-pass
  {:reviewer "synthetic-fare-reviewer"
   :through 2
   :controls [{:id "retry-credit"
               :inputs ["tap" "tap" "tap" "tap"]
               :expect ["admitted" "spent"]}]}
  *inputs*)
```

The control describes the **faulty** last step. The healthy reader must
reject the fourth tap. Axiom checks all shorter inputs through length two,
the named requirements and the control sequence on both readers.

```sh
python3 -I examples/history-checks/run.py --format markdown
python3 -I examples/history-checks/run.py --broken --format markdown
python3 -I examples/history-checks/run.py agent-gate --surviving-control
```

The first run allows. The second catches the free ride. The third denies
because the fault injection stopped working. All three pass the original
four table checks. Without a matching review record, `axiom next` keeps
the implementation task waiting. The example uses a synthetic record.
The [walkthrough and adapter format](examples/history-checks/README.md)
show how to protect the review and replay observations in your own project.

### 7. Check every reachable state, including hidden ones

Move the free ride to tap five. The same tests now pass. The reader still
has a bug, but its visible state, `spent`, hides how many times it retried.

```sh
python3 -I examples/history-checks/run.py --late --format markdown
python3 -I examples/history-checks/run.py --refine --late --format markdown
python3 -I examples/history-checks/run.py --refine --format markdown
```

The first run allows. The second denies and draws the shortest failing
sequence. The third checks the healthy reader and allows all ten transitions.

In the [refinement contract](examples/history-checks/refined.axl), four counter
states map to `spent`. For every reachable state and input, Axiom checks
both the reply and where the next state maps. If the starts agree and every
step matches, [induction](examples/history-checks/proof/Refinement.lean)
establishes agreement for **every finite input sequence** of the supplied
deterministic machine. Applying that result to code depends on capturing
all state that can affect a reply or successor and measuring each step
faithfully. [Walk through the failure and proof](examples/history-checks/README.md#what-happens-on-tap-five).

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

Axiom ships as a native Common Lisp (SBCL) binary. Reviewed Common Lisp
contracts (`axiom.dsl`) expand once via `scripts/axiom-dsl-emit` into static
Canonical v1 `.edn` harnesses (with declarative `:blob-bindings` for candidate
`--blob` inputs), while deprecated `.axl` modules remain supported during the
transition window as an equivalence oracle. The offline evaluator never executes
host Common Lisp as policy. The optional pytest integration uses Python.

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
    Contracts["Contracts & Policies<br/>(.edn from axiom.dsl; deprecated .axl)"] --> Ledger["Hash-Chained<br/>SQLite Ledger"]
    Obs["Observations<br/>(Git, GitHub, Traces, Digested Runs)"] --> Ledger
    Ledger --> Eval["Nomos + Kleene K3<br/>Pure Evaluator"]
    Eval -->|"0 :allow"| Sup["Guarded Worktree<br/>Supervisor (run-task)"]
    Eval -->|"2 :deny + proof trees"| Feedback["Actionable Counterexamples<br/>& Blockers"]
    Eval -->|"3 :defer"| Feedback
```

## CLI Commands & Exit-Code Contract

All machine-readable commands support `--format edn` (default) and `--format json`.
For a [human review](examples/project-dsl/README.md#review-the-proof),
`evaluate` on v2 harnesses and `prove` also accept `--format markdown`.

| Area | Commands | Purpose |
| --- | --- | --- |
| Authoring emitter (reviewed revisions only) | `scripts/axiom-dsl-emit` | Expand reviewed Common Lisp (`axiom.dsl`) contracts into static Canonical v1 `.edn`, `.json`, or side-by-side Markdown review documents |
| Symbolic checks | `prove`, `check-relation` | Prove properties with Z3 or check coverage and invariants over a finite table |
| Meta-harness & Nomos | `lang-spec`, `scaffold`, `validate`, `evaluate`, `status`, `next`, `explain`, `query`, `macroexpand`, `lower-v1` | Validate, plan, query, and evaluate Canonical v1 `.edn` harnesses (and deprecated `.axl` transition oracles) and Spec-0001 `.edn` scenarios |
| Agent & test bridges | `ingest`, `agent-gate` | Parse JUnit XML, `go test -json`, and JSONL traces into digested events; emit prompt-escape-safe stop-gate decisions |
| Local observations | `observe-git`, `digest`, `run` | Capture symlink-safe Git state, raw-byte SHA-256 artifact digests, and pinned bounded probes |
| GitHub & PR gate | `observe-github`, `check-pr`, `gate`, `publish-check`, `policy-approve` | GET-only PR observation, policy digest pinning, bypass-resistant gate evaluation, and governance approvals |
| Ledger & replay | `replay`, `export-bundle` | Read-only deterministic decision replay from hash-chained SQLite ledgers or portable bundles |
| Supervised execution | `run-task` | Run `:fake` or `:process` coding-agent workers inside isolated worktrees with leases, outbox, and digest checks |

**Deterministic exit codes:**

- `0` — `:allow`, valid schema/report, or valid replay
- `2` — `:deny` (violated obligation, counterexample, or impossible proof premise)
- `3` — `:defer` (missing, stale, incomplete, or untrusted evidence, or solver `unknown`)
- `4` — Invalid input (malformed EDN/AXL, `.lisp`/`.lsp`/`.cl` source or symlink passed to offline evaluator, non-stratified negation, missing/bad CLI flags)
- `5` — Operational failure (tampered ledger/bundle, incomplete provider pagination, subprocess timeout)

## Honest Guarantees & Limits

- **No consumer code as policy:** The offline `axiom` evaluator **never
  executes host Common Lisp as policy** (`.lisp`/`.lsp`/`.cl` paths and symlinks
  fail closed with exit `4`). Reviewed Common Lisp contracts (`axiom.dsl`)
  expand once via `scripts/axiom-dsl-emit` on trusted/protected revisions into
  static Canonical v1 `.edn` data with pure declarative `:blob-bindings`, while
  deprecated `.axl` transition modules execute inside a step-bounded pure
  interpreter (`*read-eval* nil`, zero host `eval`, zero I/O, zero FFI).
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

- [Native Common Lisp Project DSL Walkthrough](examples/lisp-project-dsl/README.md) & [Spec 0019 (`axiom.dsl` & `.axl` Deprecation)](specs/0019-lisp-project-dsl/requirements.md)
- [Meta-Harness Language Reference (Native CL & Deprecated `.axl`)](docs/meta-harness.md) & [Circuit Breaker Showcase](examples/circuit-breaker/README.md)
- [Architecture & Trust Boundaries](docs/architecture.md) & [Offline Protocol](docs/protocol.md)
- [Delivery Roadmap](docs/roadmap.md) & [Self-Hosting Stages](docs/self-hosting.md)
- [Native CL Full Cutover Spec (0008)](specs/0008-cl-full-cutover/requirements.md) & [Native Self-Hosting Proof](docs/self-hosting/spec-0008-cl-cutover.md)
- [Agent Workflow Bridges Spec (0009 — Verified)](specs/0009-agent-workflow-bridges/requirements.md) & [Verification Record](specs/0009-agent-workflow-bridges/verification.md)
- [Agent Verification Benchmark Spec (0010)](specs/0010-agent-verification-benchmark/requirements.md) & [10-Scenario Benchmark](examples/agent-benchmark/README.md)
- [Pytest Guard](integrations/pytest/README.md) & [Test Retention Spec (0011)](specs/0011-pytest-retention/requirements.md)
- [Formal Proofs and Relation Tables (0012)](specs/0012-formal-proofs-and-relations/design.md) & [Verification Record](specs/0012-formal-proofs-and-relations/verification.md)
- [Changelog](CHANGELOG.md), [Contributing Guide](CONTRIBUTING.md), [Contributor Instructions](AGENTS.md), & [MIT License](LICENSE)
