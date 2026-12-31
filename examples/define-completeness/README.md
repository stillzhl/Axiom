# Spec 0020 — Define Completeness (Roadmap Order 3)

This directory contains the pre-implementation three-stage native Common Lisp verification models (`models/01`–`03`) and their emitted static Canonical v1 EDN artifacts (`01`–`03.edn`) for [Spec 0020 — Define Completeness](../../specs/0020-define-completeness/requirements.md) (Roadmap Order 3: *"Define completeness"*).

Dogfooding [Spec 0019](../../specs/0019-lisp-project-dsl/requirements.md), all three models are authored directly in `AXIOM.DSL.USER` (zero `(in-package ...)`) using `axiom.dsl`, share the exact same `defspec0020-harness` function verbatim byte-for-byte (`64,328` bytes), and are expanded once into static Canonical v1 `.edn` data via `./scripts/axiom-dsl-emit` for offline evaluation with zero host Lisp execution.

## Pre-Implementation Verification Models

| Common Lisp source | Emitted Canonical v1 EDN | Expected verdict | Exit | Purpose |
| --- | --- | --- | --- | --- |
| [`models/01-bootstrap-defer.lisp`](models/01-bootstrap-defer.lisp) | [`01-bootstrap-defer.edn`](01-bootstrap-defer.edn) | `:defer` | `3` | Open-world bootstrap contract with 5 `:required-observations` domains, 26 unknown obligations (including per-domain non-vacuity coverage guards on `T2`, `T3`, and `T4`), 1 quarantined self-claim, and the `T2-completeness-kernel -> T3-dsl-and-review -> T4-examples-and-gates` task DAG |
| [`models/02-adversarial-counterexamples-deny.lisp`](models/02-adversarial-counterexamples-deny.lisp) | [`02-adversarial-counterexamples-deny.edn`](02-adversarial-counterexamples-deny.edn) | `:deny` | `2` | Adversarial counterexample traces overriding all 10 green test/property/fault checkboxes (`16` violated / `10` satisfied obligations) and firing all `186/186` defect (`108`) and missing-coverage (`78`) Horn rules verified via `axiom query` |
| [`models/03-verified-target-allow.lisp`](models/03-verified-target-allow.lisp) | [`03-verified-target-allow.edn`](03-verified-target-allow.edn) | `:allow` | `0` | Complete load-bearing target evidence across all 5 observation domains (`83/83` single-fact-drop probes blocked + `20/20` targeted red-team mutations blocked = `103/103` blocked), allow-listed exact model-to-family `:neon` vs `:carbon` review provenance, `26/26` obligations satisfied, `1` quarantined self-claim ignored, `agent-gate` `"approve"` |

## Emit and Verify Locally

```sh
# 1. Re-emit static Canonical v1 EDN from reviewed Common Lisp sources
./scripts/axiom-dsl-emit \
  --input examples/define-completeness/models/01-bootstrap-defer.lisp \
  --format edn \
  --output examples/define-completeness/01-bootstrap-defer.edn

./scripts/axiom-dsl-emit \
  --input examples/define-completeness/models/02-adversarial-counterexamples-deny.lisp \
  --format edn \
  --output examples/define-completeness/02-adversarial-counterexamples-deny.edn

./scripts/axiom-dsl-emit \
  --input examples/define-completeness/models/03-verified-target-allow.lisp \
  --format edn \
  --output examples/define-completeness/03-verified-target-allow.edn

# 2. Validate and evaluate Stage 1 (:defer, exit 3) + task DAG eligibility
./scripts/axiom validate --input examples/define-completeness/01-bootstrap-defer.edn --format json
./scripts/axiom evaluate --input examples/define-completeness/01-bootstrap-defer.edn --format json   # exit 3 (:defer)
./scripts/axiom next     --input examples/define-completeness/01-bootstrap-defer.edn --format json   # eligible: ["T2-completeness-kernel"]

# 3. Validate, evaluate, and query proof trees on Stage 2 (:deny, exit 2)
./scripts/axiom validate --input examples/define-completeness/02-adversarial-counterexamples-deny.edn --format json
./scripts/axiom evaluate --input examples/define-completeness/02-adversarial-counterexamples-deny.edn --format json  # exit 2 (:deny)
./scripts/axiom query    --input examples/define-completeness/02-adversarial-counterexamples-deny.edn \
  --goal '[:rule-rejection-gap ?pid ?why]' --format json
./scripts/axiom query    --input examples/define-completeness/02-adversarial-counterexamples-deny.edn \
  --goal '[:smt-witness-gap ?pid ?why]' --format json

# 4. Validate, evaluate, and run coding-agent stop gate on Stage 3 (:allow, exit 0)
./scripts/axiom validate   --input examples/define-completeness/03-verified-target-allow.edn --format json
./scripts/axiom evaluate   --input examples/define-completeness/03-verified-target-allow.edn --format json   # exit 0 (:allow)
./scripts/axiom agent-gate --input examples/define-completeness/03-verified-target-allow.edn \
  --protocol claude-stop-hook --format json
```

## Runnable Synthetic Completeness Example (`contracts/`)

[`contracts/queue_gate.lisp`](contracts/queue_gate.lisp) is a self-contained, consumer-neutral Common Lisp completeness contract demonstrating every Spec 0020 capability together:

- `defcompleteness` with declared `:states`, `:inputs`, `:outputs`, `:rejections`, and ordered `:effects` (12 total 5-tuple `performs` transitions).
- Exhaustively proved model invariants (`rejections-preserve-state`, `rejections-have-no-effects`, and custom `defsystem-invariant` `"dequeued-writes-wal-and-dispatches"` with `:assumptions` and concrete `:premise-witness`).
- Required (`must-run`) and forbidden (`must-not-run`) scenario checks verified statically for contradiction freedom.
- An SMT formal proof suite combining `defproof-law` (`:assumptions` + live Z3 `:premise-witness? true`) and `defwitness` (rendered separately as `- **Premise witness**` vs `- **One possible case**`).
- A bounded `:relation-table` observation (`depth-samples`, `cap = 2`) bound via declarative `:blob-bindings` and separated from formal/exhaustive checks in both JSON (`obligation/evidence-class`, `obligation/bounded?`) and Markdown (`## Formal proofs and exhaustive model checks` vs `## Bounded observations`).
- Explicit system-level and harness-level `defexclusion` records pinned into `contract/digest`.

[`contracts/probe.py`](contracts/probe.py) emits deterministic offline JSON candidate receipts (`model.json` and `samples.json`) for healthy and mutated candidates (`--broken-effect`, `--broken-rejection`, `--vacuous-rejections`, `--broken-bounded`).

```sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# 1. Emit static Canonical v1 EDN and reviewer Markdown expansion
./scripts/axiom-dsl-emit \
  --input examples/define-completeness/contracts/queue_gate.lisp \
  --format edn --output "$tmp/queue_gate.edn"

./scripts/axiom-dsl-emit \
  --input examples/define-completeness/contracts/queue_gate.lisp \
  --format markdown > "$tmp/queue_gate-inspect.md"

# 2. Generate healthy candidate receipts and evaluate (JSON + Markdown + agent-gate)
python3 -I examples/define-completeness/contracts/probe.py --out-dir "$tmp/good"
z3_bin="$(command -v z3)"
z3_ver="$("$z3_bin" --version | awk '{print $3}')"

./scripts/axiom evaluate --input "$tmp/queue_gate.edn" \
  --blob "model=$tmp/good/model.json" \
  --blob "samples=$tmp/good/samples.json" \
  --z3 "$z3_bin" --require-z3-version "$z3_ver" \
  --format json > "$tmp/decision.json"      # exit 0 (:allow)

./scripts/axiom evaluate --input "$tmp/queue_gate.edn" \
  --blob "model=$tmp/good/model.json" \
  --blob "samples=$tmp/good/samples.json" \
  --z3 "$z3_bin" --require-z3-version "$z3_ver" \
  --format markdown > "$tmp/review.md"      # Formal proofs vs Bounded observations

./scripts/axiom agent-gate --input "$tmp/queue_gate.edn" \
  --blob "model=$tmp/good/model.json" \
  --blob "samples=$tmp/good/samples.json" \
  --z3 "$z3_bin" --require-z3-version "$z3_ver" \
  --protocol claude-stop-hook --format json # exit 0 ("approve")

# 3. Exercise mutated candidates (all exit 2, :deny)
for flag in --broken-effect --broken-rejection --vacuous-rejections --broken-bounded; do
  python3 -I examples/define-completeness/contracts/probe.py "$flag" --out-dir "$tmp/$flag"
  ./scripts/axiom evaluate --input "$tmp/queue_gate.edn" \
    --blob "model=$tmp/$flag/model.json" \
    --blob "samples=$tmp/$flag/samples.json" \
    --z3 "$z3_bin" --require-z3-version "$z3_ver" \
    --format json || printf '%s -> exit %s (:deny expected)\n' "$flag" "$?"
done
```
