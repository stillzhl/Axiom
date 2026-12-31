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

## Runnable Visual Failure & Fault-Injection Example (`contracts/`, T4)

Planned in `T4` (after independent cross-family review gate approval): `contracts/failover_service.lisp` and `contracts/probe.py` demonstrating C4 `:architecture`, completeness (`defcompleteness` + 5-tuple `:effects` + `:rejections` + model invariants), `:fault-injection` (`:detect-fault` and `:tolerate-fault` campaigns), `:formal-proof` (`defproof-law`), and offline visual HTML/Markdown/JSON review (`axiom evaluate --format html`, `axiom review --format html|markdown|json`).
