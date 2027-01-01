# Axiom

[![axiom-check](https://github.com/stillzhl/Axiom/actions/workflows/ci.yml/badge.svg)](https://github.com/stillzhl/Axiom/actions/workflows/ci.yml)
[![release](https://img.shields.io/github/v/release/stillzhl/Axiom?include_prereleases&label=release)](https://github.com/stillzhl/Axiom/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

**Deterministic, offline verification for coding agents and CI.**

Axiom checks test reports, execution traces, finite-system models, fault-injection campaigns, and SMT proofs against explicit project contracts. Author human-readable, programmable rules in Common Lisp (`axiom.dsl`), compile them once on reviewed revisions into static Canonical v1 `.edn` data, and run the native offline `axiom` CLI anywhere—no LLM, network call, or API key required.

Every evaluation produces a reproducible SHA-256 `:decision/id` and a fail-closed verdict: **`allow`** (`0`), **`deny`** (`2`), or **`defer`** (`3`). Axiom is actively used to facilitate and verify the ongoing development of [HomeKV](https://github.com/stillzhl/homekv) (whose domain contracts, Z3 proofs, C4 architecture reviews, and CI gates live in the HomeKV repository).

## What Axiom Guarantees

- **No trusted self-reports:** Agent claims (`:claim-asserted`) are quarantined for auditability and never satisfy obligations or rules.
- **No vacuous passes:** Stratified Datalog with Kleene $K_3$ three-valued logic separates missing evidence (`:unknown` -> exit `3` `:defer`) from demonstrated violations (`:violated` -> exit `2` `:deny`).
- **Verification beyond agent-written tests:** Combine Z3 SMT proofs (`defproof`, `defproof-law` with non-vacuous premise witnesses), total finite-system completeness (`defcompleteness`), and declarative fault injection (`deffault-campaign`).
- **Visual C4 architecture review:** Render self-contained offline HTML reports with inline C4 SVG architecture diagrams (`axiom review --format html`), linking components, inter-component dependencies (`c4-dep`), source pointers, fault scenarios, and failing traces.
- **Strict policy trust boundary:** The offline `axiom` evaluator accepts only static Canonical v1 `.edn` data (`.lisp`/`.lsp`/`.cl` paths fail closed with exit `4`), pins contracts by SHA-256 `contract/digest`, and never executes candidate code as policy.

## Core Capabilities

| Capability | Authoring Form | What It Verifies |
| --- | --- | --- |
| **Project DSL** | `axiom.dsl` -> `scripts/axiom-dsl-emit` | Compiles reviewed Common Lisp contracts into static Canonical v1 `.edn` with declarative `:blob-bindings` and side-by-side Markdown review output |
| **Logic & Invariants** | `defrule`, `definvariant`, `deftask` | Evaluates stratified Datalog + Kleene $K_3$ rules, open-world `:required-observations` guards, task DAG readiness (`next`), and machine-readable proof trees (`query`) |
| **SMT Formal Proofs** | `defproof`, `defproof-law`, `defwitness` | Compiles properties to SMT-LIB2 and verifies them with pinned Z3, rejecting vacuous or impossible premises fail-closed |
| **Completeness & Faults** | `defcompleteness`, `deffault-campaign` | Checks total state/input transition tables, rejection/effect invariants, explicit `:exclusions`, and `:detect-fault` / `:tolerate-fault` scenarios |
| **C4 Visual Review** | `defarchitecture`, `defcomponent`, `c4-dep` | Generates offline HTML + inline C4 SVG architecture diagrams, component fault matrices, and step-by-step failure replays (`axiom review --format html`) |
| **Agent & CI Bridges** | `ingest`, `agent-gate`, `gate`, `replay` | Parses JUnit XML, `go test -json`, and JSONL traces; gates coding-agent stops and GitHub PRs; replays decisions from hash-chained SQLite ledgers |

## Architecture

```mermaid
flowchart LR
    Lisp["Reviewed Contract<br/>(.lisp in axiom.dsl)"] -->|"axiom-dsl-emit<br/>(trusted revision)"| Edn["Static Canonical v1<br/>(.edn + contract/digest)"]
    Obs["Candidate Evidence<br/>(Traces, Reports, --blob)"] --> Eval
    Edn --> Eval["Offline Axiom CLI<br/>(Nomos K3 + Z3 + Completeness)"]
    Eval -->|"0 :allow"| Allow["Admit / Continue<br/>(agent-gate approve, run-task)"]
    Eval -->|"2 :deny"| Deny["Proof Trees & C4 HTML Review<br/>(counterexamples + fault replays)"]
    Eval -->|"3 :defer"| Defer["Missing / Stale Evidence<br/>(eligible tasks via axiom next)"]
```

## Quick Start

### Install

**From source** (zero JVM, zero Quicklisp — requires `sbcl`, `libsqlite3`, `git`, `curl`, `sha256sum`, and `z3` for formal proofs):

```sh
git clone https://github.com/stillzhl/Axiom.git
cd Axiom
./scripts/check
```

`./scripts/axiom` compiles [build.lisp](build.lisp) into a standalone native binary at `.cache/cl-out/bin/axiom` on first run.

**Prebuilt binaries** (`linux-x86_64`, `linux-arm64`, `darwin-arm64`, verified fail-closed against `SHA256SUMS`):

```sh
curl -fsSL https://raw.githubusercontent.com/stillzhl/Axiom/main/scripts/install.sh | sh
```

### 1. Prove a Property with Z3

When an agent writes both an implementation and its tests, the same off-by-one bug (`active <= limit` instead of `active < limit`) can pass both. State the requirement independently in Common Lisp, emit static `.edn`, and prove it for every valid input:

```sh
mkdir -p .cache
cat > .cache/worker-limit.lisp <<'LISP'
(let ((can-start #(:<= :active :limit)))
  (defproof "worker-limit"
    :sorts (dict :active :int :limit :int :next :int)
    :premise (vec :and #(:> :limit 0) #(:>= :active 0) #(:<= :active :limit)
                  (vec := :next (vec :ite can-start #(:+ :active 1) :active)))
    :conclusion #(:<= :next :limit)))
LISP

./scripts/axiom-dsl-emit --input .cache/worker-limit.lisp --output .cache/worker-limit.edn
./scripts/axiom prove --input .cache/worker-limit.edn --format json
# exits 2 (:deny) -> counterexample: active = 1, limit = 1, next = 2
```

Change `#(:<= :active :limit)` to `#(:< :active :limit)`, re-emit, and rerun `prove` -> exits `0` (`proved`).

### 2. Evaluate a C4 Architecture & Fault-Injection Contract

Run the bundled Primary/Standby Failover example ([`examples/visual-failure-review/`](examples/visual-failure-review/README.md)) to bind candidate receipts to the reviewed `contract/digest`, run live Z3 proofs, and generate a self-contained offline C4 HTML/SVG review:

```sh
D=examples/visual-failure-review/contracts
Z3_BIN=$(command -v z3)
Z3_VER=$("$Z3_BIN" --version | awk '{print $3}')
CDIG=$(./scripts/axiom evaluate --input "$D/failover_service.edn" --format json \
  | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["contract/digest"])')

python3 -I "$D/probe.py" --contract-digest "$CDIG" --out-dir .cache/failover-ok

./scripts/axiom evaluate --input "$D/failover_service.edn" \
  --blob subject=.cache/failover-ok/subject.json \
  --blob model=.cache/failover-ok/model.json \
  --blob faults=.cache/failover-ok/faults.json \
  --z3 "$Z3_BIN" --require-z3-version "$Z3_VER" --format json

./scripts/axiom review --input "$D/failover_service.edn" \
  --blob subject=.cache/failover-ok/subject.json \
  --blob model=.cache/failover-ok/model.json \
  --blob faults=.cache/failover-ok/faults.json \
  --z3 "$Z3_BIN" --require-z3-version "$Z3_VER" --format html > .cache/failover-review.html
```

## Workflow Integrations

- **Coding-Agent Stop Gate:** Evaluate a harness read-only before an agent stops (Claude Code, Codex CLI, Antigravity, Cursor):
  ```sh
  axiom agent-gate --input contract.edn --protocol claude-stop-hook --format json
  ```
  See [Claude Code `Stop` Hook](integrations/claude-code/README.md) and [Portable Agent Skill (`SKILL.md`)](integrations/agent-skill/SKILL.md).
- **Test & Trace Ingestion:** Convert JUnit XML, `go test -json`, or JSONL traces into SHA-256-digested Canonical v1 events (4 MiB bound, fail-closed XML/truncation checks, non-vacuous zero-test detection):
  ```sh
  axiom ingest --kind junit-xml --input build/junit.xml --obligation ob-tests --format json
  axiom ingest --kind go-test-json --input build/go-test.jsonl --obligation ob-go --format json
  axiom ingest --kind jsonl-facts --input build/trace.jsonl --observation-kind app/trace --format json
  ```
- **Pytest Regression Retention Guard:** Catch dropped regression tests across green pytest runs — see [integrations/pytest/README.md](integrations/pytest/README.md).
- **GitHub Actions Gate:** Use [`action.yml`](action.yml) with a pinned release tag to publish verdicts to `$GITHUB_STEP_SUMMARY` and fail closed on `:deny` or `:defer`.

## CLI Reference & Exit Codes

All machine-readable commands support `--format edn` (default) and `--format json`; `evaluate`, `review`, `prove`, and `scripts/axiom-dsl-emit` also support `--format markdown`, and `review` / `evaluate` support `--format html` for C4 visual review reports.

| Area | Commands | Purpose |
| --- | --- | --- |
| Contract emitter | `scripts/axiom-dsl-emit` | Expand reviewed Common Lisp (`axiom.dsl`) contracts into static Canonical v1 `.edn`, `.json`, or Markdown review docs |
| Evaluation & review | `validate`, `evaluate`, `review`, `query`, `next`, `status`, `explain` | Validate contracts, evaluate rules/models/faults, render C4 SVG HTML reviews, inspect proof trees, and compute eligible tasks |
| Symbolic verification | `prove`, `check-relation` | Prove SMT-LIB2 properties with pinned Z3 or verify coverage/invariants over finite relation tables |
| Agent & test bridges | `ingest`, `agent-gate` | Parse test reports and JSONL traces into digested events; emit prompt-escape-safe coding-agent stop decisions |
| Observations & PR gates | `observe-git`, `digest`, `run`, `observe-github`, `check-pr`, `gate`, `publish-check`, `policy-approve` | Capture symlink-safe Git/artifact observations and enforce digest-pinned PR gates |
| Ledger & execution | `replay`, `export-bundle`, `run-task` | Deterministically replay hash-chained SQLite ledgers/bundles and supervise isolated worktree tasks |

**Exit codes:**

- `0` — `:allow`, proved, valid schema, or clean replay
- `2` — `:deny` (violated invariant/obligation, counterexample, or impossible proof premise)
- `3` — `:defer` (missing, stale, incomplete, or untrusted evidence, or solver `unknown`)
- `4` — Invalid input (malformed `.edn`, `.lisp`/`.lsp`/`.cl` source passed to offline CLI, non-stratified negation, bad flags)
- `5` — Operational failure (tampered ledger/bundle, subprocess/solver timeout, incomplete pagination)

## Honest Guarantees & Limits

- **Pure data at evaluation time:** `scripts/axiom-dsl-emit` runs host Common Lisp only on reviewed contract revisions. The offline `axiom` CLI evaluates pure static `.edn` data with zero host `eval`, zero consumer code execution, and zero network calls.
- **Proofs cover the stated model:** A passing `defproof` holds for all inputs satisfying its premises; linking the model to production code requires bound candidate traces, tests, or fault-injection receipts.
- **Tamper-evident, not tamper-proof:** `axiom replay` verifies SHA-256 hash chains across the local SQLite ledger, but cannot defend against a local superuser modifying disk outside Axiom's trust boundary.
- **Consumer neutrality:** Domain-specific contracts and evidence live in consumer repositories; Axiom ships only synthetic examples and reusable verification primitives.

## Examples & Documentation

- **Examples:** [Common Lisp Project DSL](examples/lisp-project-dsl/README.md) · [System Completeness](examples/define-completeness/README.md) · [C4 Visual Architecture & Fault Injection](examples/visual-failure-review/README.md) · [History Checks & Finite Refinement](examples/history-checks/README.md) · [10-Scenario Agent Benchmark](examples/agent-benchmark/README.md)
- **Docs:** [Architecture & Trust Boundaries](docs/architecture.md) · [Offline Protocol](docs/protocol.md) · [Meta-Harness Language Reference](docs/meta-harness.md) · [Contributing](CONTRIBUTING.md) · [Contributor Instructions](AGENTS.md) · [MIT License](LICENSE)
