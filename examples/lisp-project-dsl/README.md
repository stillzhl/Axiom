# Spec 0019 — Native Common Lisp Project DSL Meta-Harness Models

This directory contains the pre-implementation three-stage `.axl` verification models for [Spec 0019](../../specs/0019-lisp-project-dsl/requirements.md) (Roadmap Order 2: *"Write a project DSL in Common Lisp & deprecate `.axl`"*). All three files share the exact same `defspec0019-harness` macro verbatim byte-for-byte (`46,109` bytes).

> **Note on `.axl` deprecation:** Spec 0019 uses Axiom's existing `.axl` meta-harness workflow to specify and gate the Common Lisp DSL implementation before code is written. Once `T2`–`T4` land, runnable static Common Lisp contracts (`contracts/pool.lisp`, `contracts/service.lisp`, `contracts/pass.lisp`, `contracts/refined.lisp`) will live under `contracts/`, expand once via `scripts/axiom-dsl-emit` into static Canonical v1 `.edn` harnesses with declarative `:blob-bindings`, and be verified offline with `--blob` flags for exact equivalence against their `.axl` counterparts.

## Models

| File | Expected verdict | Exit | Purpose |
| --- | --- | --- | --- |
| [`01-bootstrap-defer.axl`](01-bootstrap-defer.axl) | `:defer` | `3` | Open-world bootstrap contract with 5 `:required-observations` domains, 24 unknown obligations (including per-domain task-DAG coverage guards on `T2`, `T3`, and `T4`), 1 quarantined self-claim, and the `T2 -> T3 -> T4` task DAG (`next` eligible: `T2-pure-lisp-dsl`) |
| [`02-adversarial-counterexamples-deny.axl`](02-adversarial-counterexamples-deny.axl) | `:deny` | `2` | Adversarial counterexample traces overriding 9 green test/property/fault checkboxes (`15` violated / `9` satisfied obligations) and firing all `120/120` defect and missing-coverage rules (verified via `axiom query`) |
| [`03-verified-target-allow.axl`](03-verified-target-allow.axl) | `:allow` | `0` | Complete target evidence across all 5 observation domains (4 pure-core modules + CLI evaluator, all 11 CLI non-execution commands, 4 extensions/symlinks, 3 `.edn` `--blob` anti-spoofing probes, 6 emitter attacks, 11 flagship verdict scenarios, 2 bound mutation controls, checked 64-hex digests, and cross-family `:neon` vs `:carbon` review), `24/24` obligations satisfied, 1 quarantined self-claim, `agent-gate` `"approve"`, with `48/48` adversarial mutation probes blocked |

## Reproduce locally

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
