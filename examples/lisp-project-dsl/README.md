# Spec 0019 — Native Common Lisp Project DSL (`axiom.dsl`)

This directory contains:

1. **Runnable Common Lisp contracts (`contracts/`)** demonstrating [Spec 0019](../../specs/0019-lisp-project-dsl/requirements.md) (Roadmap Order 2: *"Write a project DSL in Common Lisp & deprecate `.axl`"*). Each contract is authored directly in `AXIOM.DSL.USER` (no `(in-package ...)`), expands once on a reviewed revision via `scripts/axiom-dsl-emit` into static Canonical v1 `.edn` data with pure declarative `:blob-bindings`, and reproduces the exact `contract/digest`, obligations, `input/digest`, `blob-digests`, verdict, exit code, and `decision/id` of its `.axl` equivalence oracle.
2. **Pre-implementation three-stage `.axl` verification models (`01`–`03`)** sharing the exact same `defspec0019-harness` macro verbatim byte-for-byte (`46,109` bytes).

> **Trust boundary & `.axl` deprecation:** `.axl` is **deprecated** in favor of native Common Lisp (`axiom.dsl` + `scripts/axiom-dsl-emit` -> Canonical v1 `.edn`). `scripts/axiom-dsl-emit` executes host Common Lisp and **must only run on reviewed, protected contract revisions**—never on untrusted candidate PRs. The offline `axiom` evaluator accepts only pure data (`.edn`, plus deprecated `.axl` during the transition window), rejects `.lisp`/`.lsp`/`.cl` paths and symlinks fail-closed with exit `4`, and resolves candidate `--blob` receipts purely through declarative `:blob-bindings`.

## Common Lisp Contracts Walkthrough (`contracts/`)

| Contract | `.axl` equivalence oracle | Declared `:blob-bindings` |
| --- | --- | --- |
| [`contracts/pool.lisp`](contracts/pool.lisp) | `axiom scaffold --template project-dsl --project-id synth-pool` | `observations` (`:json-tuple-rows`, event `"run"`, `:pool/steps`, fields `#(:op :limit :active :next)`) |
| [`contracts/service.lisp`](contracts/service.lisp) | [`examples/system-completeness/service.axl`](../system-completeness/service.axl) | `model` (`:json-row`, event `"candidate"`, `:system/model`) |
| [`contracts/pass.lisp`](contracts/pass.lisp) | [`examples/history-checks/pass.axl`](../history-checks/pass.axl) | `subject` (`:subject-json`), `review` (`:system/review`), `model` (`:system/model`), `runs` (`:system/runs`) |
| [`contracts/refined.lisp`](contracts/refined.lisp) | [`examples/history-checks/refined.axl`](../history-checks/refined.axl) | `subject`, `review`, `model`, `runs`, plus `concrete` (`:system/concrete`) |

### 1. Worker pool (`contracts/pool.lisp`)

Expand the reviewed Common Lisp contract once (zero candidate blobs) into static Canonical v1 `.edn` and inspect the reviewer-oriented Markdown expansion (showing verbatim Lisp source, canonical `contract/digest`, obligations summary, and exact expanded EDN):

```sh
mkdir -p .cache/lisp-dsl

# Emit static Canonical v1 EDN (preserving :blob-bindings, zero candidate blobs)
./scripts/axiom-dsl-emit \
  --input examples/lisp-project-dsl/contracts/pool.lisp \
  --format edn \
  --output .cache/lisp-dsl/pool.edn

# Inspect side-by-side Lisp source, contract/digest, obligations & canonical EDN
./scripts/axiom-dsl-emit \
  --input examples/lisp-project-dsl/contracts/pool.lisp \
  --format markdown > .cache/lisp-dsl/pool-review.md

# Validate and evaluate the pure .edn offline
./scripts/axiom validate --input .cache/lisp-dsl/pool.edn --format json
./scripts/axiom evaluate --input .cache/lisp-dsl/pool.edn --format json   # exit 3 (:defer, missing observations)

# Feed buggy probe rows as a --blob receipt -> exit 2 (:deny)
python3 -I examples/project-dsl/observe.py --buggy > .cache/lisp-dsl/pool-buggy.json
./scripts/axiom evaluate --input .cache/lisp-dsl/pool.edn \
  --blob observations=.cache/lisp-dsl/pool-buggy.json --format json

# Feed healthy probe rows (with pinned Z3 -> exit 0 :allow; without Z3 -> exit 3 :defer on formal-proof)
python3 -I examples/project-dsl/observe.py > .cache/lisp-dsl/pool-good.json
./scripts/axiom evaluate --input .cache/lisp-dsl/pool.edn \
  --blob observations=.cache/lisp-dsl/pool-good.json --format json
```

### 2. Finite-system completeness (`contracts/service.lisp`)

```sh
./scripts/axiom-dsl-emit \
  --input examples/lisp-project-dsl/contracts/service.lisp \
  --format edn \
  --output .cache/lisp-dsl/service.edn

./scripts/axiom-dsl-emit \
  --input examples/lisp-project-dsl/contracts/service.lisp \
  --format markdown > .cache/lisp-dsl/service-review.md

./scripts/axiom evaluate --input .cache/lisp-dsl/service.edn --format json                                                      # exit 3 (:defer)
./scripts/axiom evaluate --input .cache/lisp-dsl/service.edn --blob model=examples/system-completeness/broken.json --format json # exit 2 (:deny)
./scripts/axiom evaluate --input .cache/lisp-dsl/service.edn --blob model=examples/system-completeness/good.json   --format json # exit 0 (:allow)
```

### 3. Reviewed history checks & finite refinement (`contracts/pass.lisp`, `contracts/refined.lisp`)

```sh
# Expand both contracts once with zero candidate blobs
./scripts/axiom-dsl-emit \
  --input examples/lisp-project-dsl/contracts/pass.lisp \
  --format edn \
  --output .cache/lisp-dsl/pass.edn

./scripts/axiom-dsl-emit \
  --input examples/lisp-project-dsl/contracts/refined.lisp \
  --format edn \
  --output .cache/lisp-dsl/refined.edn

# Inspect reviewer Markdown expansion for the refinement contract
./scripts/axiom-dsl-emit \
  --input examples/lisp-project-dsl/contracts/refined.lisp \
  --format markdown > .cache/lisp-dsl/refined-review.md

# Collect fresh blobs with the existing synthetic fare-reader harness and evaluate emitted .edn offline
python3 -I examples/history-checks/run.py --out .cache/lisp-dsl/pass-blobs >/dev/null
./scripts/axiom evaluate --input .cache/lisp-dsl/pass.edn \
  --blob review=examples/history-checks/review.json \
  --blob subject=.cache/lisp-dsl/pass-blobs/subject.json \
  --blob model=.cache/lisp-dsl/pass-blobs/model.json \
  --blob runs=.cache/lisp-dsl/pass-blobs/runs.json \
  --format json   # exit 0 (:allow), identical decision/id to pass.axl

python3 -I examples/history-checks/run.py --refine --out .cache/lisp-dsl/refined-blobs >/dev/null
./scripts/axiom evaluate --input .cache/lisp-dsl/refined.edn \
  --blob review=examples/history-checks/refined-review.json \
  --blob subject=.cache/lisp-dsl/refined-blobs/subject.json \
  --blob model=.cache/lisp-dsl/refined-blobs/model.json \
  --blob runs=.cache/lisp-dsl/refined-blobs/runs.json \
  --blob concrete=.cache/lisp-dsl/refined-blobs/concrete.json \
  --format json   # exit 0 (:allow), identical decision/id to refined.axl
```

For standalone authoring inspection, `scripts/axiom-dsl-emit` also accepts optional `--blob name=path` flags to pre-embed blobs immediately and strip `:blob-bindings` (the resulting pre-embedded `.edn` then rejects `--blob` flags at `axiom evaluate` time with exit `4`). Passing any `.lisp`, `.lsp`, or `.cl` path (or symlink to one) directly to `axiom` always fails closed with exit `4` (`:invalid`).

---

## Pre-Implementation Spec 0019 Verification Models (`.axl`)

| File | Expected verdict | Exit | Purpose |
| --- | --- | --- | --- |
| [`01-bootstrap-defer.axl`](01-bootstrap-defer.axl) | `:defer` | `3` | Open-world bootstrap contract with 5 `:required-observations` domains, 24 unknown obligations (including per-domain task-DAG coverage guards on `T2`, `T3`, and `T4`), 1 quarantined self-claim, and the `T2 -> T3 -> T4` task DAG (`next` eligible: `T2-pure-lisp-dsl`) |
| [`02-adversarial-counterexamples-deny.axl`](02-adversarial-counterexamples-deny.axl) | `:deny` | `2` | Adversarial counterexample traces overriding 9 green test/property/fault checkboxes (`15` violated / `9` satisfied obligations) and firing all `120/120` defect and missing-coverage rules (verified via `axiom query`) |
| [`03-verified-target-allow.axl`](03-verified-target-allow.axl) | `:allow` | `0` | Complete target evidence across all 5 observation domains (4 pure-core modules + CLI evaluator, all 11 CLI non-execution commands, 4 extensions/symlinks, 3 `.edn` `--blob` anti-spoofing probes, 6 emitter attacks, 11 flagship verdict scenarios, 2 bound mutation controls, checked 64-hex digests, and cross-family `:neon` vs `:carbon` review), `24/24` obligations satisfied, 1 quarantined self-claim, `agent-gate` `"approve"`, with `48/48` adversarial mutation probes blocked |

### Reproduce the Spec 0019 meta-harness models locally

```sh
./scripts/axiom validate --input examples/lisp-project-dsl/01-bootstrap-defer.axl --format json
./scripts/axiom evaluate --input examples/lisp-project-dsl/01-bootstrap-defer.axl --format json   # exit 3 (:defer)
./scripts/axiom next     --input examples/lisp-project-dsl/01-bootstrap-defer.axl --format json   # eligible: ["T2-pure-lisp-dsl"]

./scripts/axiom evaluate --input examples/lisp-project-dsl/02-adversarial-counterexamples-deny.axl --format json  # exit 2 (:deny)
./scripts/axiom query    --input examples/lisp-project-dsl/02-adversarial-counterexamples-deny.axl \
  --goal '[:host-lisp-exec ?pid ?why]' --format json

./scripts/axiom evaluate   --input examples/lisp-project-dsl/03-verified-target-allow.axl --format json   # exit 0 (:allow)
./scripts/axiom agent-gate --input examples/lisp-project-dsl/03-verified-target-allow.axl \
  --protocol claude-stop-hook --format json
```
