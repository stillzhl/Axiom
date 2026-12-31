# Spec 0021 — Visual Failure Review & Declarative Failure Injection (Roadmap Order 4)

This directory contains the pre-implementation three-stage native Common Lisp verification models (`models/01`–`03`) and their emitted static Canonical v1 EDN artifacts (`01`–`03.edn`) for [Spec 0021 — Visual Failure Review & Declarative Failure Injection](../../specs/0021-visual-failure-review/requirements.md) (Roadmap Order 4: *"Review a failure visually"* + declarative `:fault-injection`).

Dogfooding [Spec 0019](../../specs/0019-lisp-project-dsl/requirements.md), all three models are authored directly in `AXIOM.DSL.USER` (zero `(in-package ...)`) using `axiom.dsl`, share the exact same `defspec0021-harness` function verbatim byte-for-byte (`44,723` bytes), and are expanded once into static Canonical v1 `.edn` data via `./scripts/axiom-dsl-emit` for offline evaluation with zero host Lisp execution.

## Pre-Implementation Verification Models

| Common Lisp source | Emitted Canonical v1 EDN | Expected verdict | Exit | Purpose |
| --- | --- | --- | --- | --- |
| [`models/01-bootstrap-defer.lisp`](models/01-bootstrap-defer.lisp) | [`01-bootstrap-defer.edn`](01-bootstrap-defer.edn) | `:defer` | `3` | Open-world bootstrap contract with 5 `:required-observations` domains, 26 unknown obligations (including per-domain non-vacuity coverage guards on `T2`, `T3`, and `T4`), 1 quarantined self-claim, and the `T2-architecture-and-faults -> T3-dsl-cli-and-html-review -> T4-examples-and-gates` task DAG |
| [`models/02-adversarial-counterexamples-deny.lisp`](models/02-adversarial-counterexamples-deny.lisp) | [`02-adversarial-counterexamples-deny.edn`](02-adversarial-counterexamples-deny.edn) | `:deny` | `2` | Adversarial counterexample traces overriding all 10 green test/property/fault-matrix checkboxes (`16` violated / `10` satisfied obligations) and firing all `120/120` defect (`47` `r-*`) and missing-coverage (`73` `m-*`) Horn rules verified via `axiom query` |
| [`models/03-verified-target-allow.lisp`](models/03-verified-target-allow.lisp) | [`03-verified-target-allow.edn`](03-verified-target-allow.edn) | `:allow` | `0` | Complete load-bearing target evidence across all 5 observation domains (`78/78` single-fact-drop probes blocked + `370/370` per-argument mutations blocked + `11/11` targeted red-team attacks blocked = `459/459` blocked), allow-listed exact model-to-family `:neon` vs `:carbon` review provenance, `26/26` obligations satisfied, `1` quarantined self-claim ignored, `agent-gate` `"approve"` |

## Emit and Verify Locally

```sh
# 1. Re-emit static Canonical v1 EDN from reviewed Common Lisp sources
./scripts/axiom-dsl-emit \
  --input examples/visual-failure-review/models/01-bootstrap-defer.lisp \
  --format edn \
  --output examples/visual-failure-review/01-bootstrap-defer.edn

./scripts/axiom-dsl-emit \
  --input examples/visual-failure-review/models/02-adversarial-counterexamples-deny.lisp \
  --format edn \
  --output examples/visual-failure-review/02-adversarial-counterexamples-deny.edn

./scripts/axiom-dsl-emit \
  --input examples/visual-failure-review/models/03-verified-target-allow.lisp \
  --format edn \
  --output examples/visual-failure-review/03-verified-target-allow.edn

# 2. Validate and evaluate Stage 1 (:defer, exit 3) + task DAG eligibility
./scripts/axiom validate --input examples/visual-failure-review/01-bootstrap-defer.edn --format json
./scripts/axiom evaluate --input examples/visual-failure-review/01-bootstrap-defer.edn --format json   # exit 3 (:defer)
./scripts/axiom next     --input examples/visual-failure-review/01-bootstrap-defer.edn --format json   # eligible: ["T2-architecture-and-faults"]

# 3. Validate, evaluate, and query proof trees on Stage 2 (:deny, exit 2)
./scripts/axiom validate --input examples/visual-failure-review/02-adversarial-counterexamples-deny.edn --format json
./scripts/axiom evaluate --input examples/visual-failure-review/02-adversarial-counterexamples-deny.edn --format json  # exit 2 (:deny)
./scripts/axiom query    --input examples/visual-failure-review/02-adversarial-counterexamples-deny.edn \
  --goal '[:arch-schema-gap ?pid ?why]' --format json
./scripts/axiom query    --input examples/visual-failure-review/02-adversarial-counterexamples-deny.edn \
  --goal '[:fault-eval-gap ?pid ?why]' --format json

# 4. Validate, evaluate, and run coding-agent stop gate on Stage 3 (:allow, exit 0)
./scripts/axiom validate   --input examples/visual-failure-review/03-verified-target-allow.edn --format json
./scripts/axiom evaluate   --input examples/visual-failure-review/03-verified-target-allow.edn --format json   # exit 0 (:allow)
./scripts/axiom agent-gate --input examples/visual-failure-review/03-verified-target-allow.edn \
  --protocol claude-stop-hook --format json
```

## Runnable Visual Failure & Fault-Injection Example (`contracts/`)

The runnable example pairs a synthetic Primary/Standby Failover Write-Authority Service contract ([`contracts/failover_service.lisp`](contracts/failover_service.lisp)) with a deterministic offline probe ([`contracts/probe.py`](contracts/probe.py)):

- **`defcompleteness`** — total 3-state × 4-input transition table (`serving`, `down`, `waiting` × `write`, `heartbeat-loss`, `fence`, `promote`) with declared `:rejections`, ordered 5-tuple `:effects`, model invariants, and `:exclusions`.
- **`defarchitecture` + `defcomponent`** — 3 C4 components (`write-ingress`, `health-monitor`, `recovery-controller`) with total unambiguous input routing and relative `:code` pointers (`file`, `symbol`, `lines`) into `contracts/probe.py`.
- **`deffault-campaign` + `deffault-scenario`** — 4 scenarios covering both `:detect-fault` (including post-fault trailing step verification) and `:tolerate-fault`, with `:require-component-coverage? true` and `:required-fault-kinds`.
- **`defproof-law` + `visual-fault-gate`** — live Z3 SMT epoch-monotonicity law (`:assumptions` + `:premise-witness? true`) wired alongside `behavior` and `faults` obligations.

```sh
# 1. Emit static Canonical v1 EDN and inspect contract Markdown
./scripts/axiom-dsl-emit \
  --input examples/visual-failure-review/contracts/failover_service.lisp \
  --format edn --output /tmp/failover_service.edn
./scripts/axiom-dsl-emit \
  --input examples/visual-failure-review/contracts/failover_service.lisp \
  --format markdown

# 2. Extract contract/digest and generate healthy bound receipts
CDIG=$(./scripts/axiom evaluate --input /tmp/failover_service.edn --format json \
  | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["contract/digest"])')
python3 -I examples/visual-failure-review/contracts/probe.py \
  --contract-digest "$CDIG" --out-dir /tmp/failover-healthy

# 3. Evaluate (JSON / Markdown / self-contained offline HTML) and run agent-gate with live pinned Z3
Z3_BIN=$(command -v z3)
Z3_VER=$("$Z3_BIN" --version | awk '{print $3}')
./scripts/axiom evaluate --input /tmp/failover_service.edn \
  --blob subject=/tmp/failover-healthy/subject.json \
  --blob model=/tmp/failover-healthy/model.json \
  --blob faults=/tmp/failover-healthy/faults.json \
  --z3 "$Z3_BIN" --require-z3-version "$Z3_VER" --format json        # exit 0 (:allow)
./scripts/axiom evaluate --input /tmp/failover_service.edn \
  --blob subject=/tmp/failover-healthy/subject.json \
  --blob model=/tmp/failover-healthy/model.json \
  --blob faults=/tmp/failover-healthy/faults.json \
  --z3 "$Z3_BIN" --require-z3-version "$Z3_VER" --format markdown
./scripts/axiom evaluate --input /tmp/failover_service.edn \
  --blob subject=/tmp/failover-healthy/subject.json \
  --blob model=/tmp/failover-healthy/model.json \
  --blob faults=/tmp/failover-healthy/faults.json \
  --z3 "$Z3_BIN" --require-z3-version "$Z3_VER" --format html > /tmp/failover-allow.html
./scripts/axiom agent-gate --input /tmp/failover_service.edn \
  --blob subject=/tmp/failover-healthy/subject.json \
  --blob model=/tmp/failover-healthy/model.json \
  --blob faults=/tmp/failover-healthy/faults.json \
  --z3 "$Z3_BIN" --require-z3-version "$Z3_VER" \
  --protocol claude-stop-hook --format json                          # decision: "approve"

# 4. Trigger a broken promotion (exit 2) and inspect BFS shortest replay + C4 component/code pointer
python3 -I examples/visual-failure-review/contracts/probe.py \
  --contract-digest "$CDIG" --broken-promotion --out-dir /tmp/failover-broken
./scripts/axiom review --input /tmp/failover_service.edn \
  --blob subject=/tmp/failover-broken/subject.json \
  --blob model=/tmp/failover-broken/model.json \
  --blob faults=/tmp/failover-broken/faults.json --format json       # exit 0, verdict: "deny"
./scripts/axiom review --input /tmp/failover_service.edn \
  --blob subject=/tmp/failover-broken/subject.json \
  --blob model=/tmp/failover-broken/model.json \
  --blob faults=/tmp/failover-broken/faults.json --format markdown
./scripts/axiom review --input /tmp/failover_service.edn \
  --blob subject=/tmp/failover-broken/subject.json \
  --blob model=/tmp/failover-broken/model.json \
  --blob faults=/tmp/failover-broken/faults.json --format html > /tmp/failover-deny.html

# Additional failure & defer modes supported by contracts/probe.py:
#   --surviving-fault          (exit 2, :fault-survived)
#   --trailing-fault-mismatch  (exit 2, :wrong-fault-symptom at step > inject-at)
#   --recovery-failed          (exit 2, :recovery-failed)
#   --effect-leak              (exit 2, :recovery-failed with leaked wal-append effect)
#   --stale-receipt            (exit 3, :stale-contract)
#   --missing-baseline         (exit 3, :no-baseline / :missing-fault-runs)
```
