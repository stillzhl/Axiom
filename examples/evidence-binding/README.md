# Spec 0018 Meta-Harness Models: Evidence Binding

These three declarative `.axl` meta-harness contracts specify and machine-check
[Spec 0018 (`0018-evidence-binding`)](../../specs/0018-evidence-binding/requirements.md)
(PR #62 Roadmap Item 1 — *Trust the evidence*) before implementation (`T2`–`T4`):

1. [`01-bootstrap-defer.axl`](01-bootstrap-defer.axl) — **Stage 1 (`:defer`, exit `3`)**:
   Defines the 3-task implementation DAG (`T2-pure-bound-model-checker` →
   `T3-harness-prelude-and-review` → `T4-examples-acceptance-and-gates`),
   pins `:candidate {:contract-digest :auto}`, requires all 4 audit observation
   domains (`:binding/receipt-audit`, `:binding/legacy-migration-audit`,
   `:binding/envelope-and-stale-audit`, `:core/purity-scan`), and quarantines an
   unverified `:claim-asserted` event.
2. [`02-adversarial-counterexamples-deny.axl`](02-adversarial-counterexamples-deny.axl) — **Stage 2 (`:deny`, exit `2`)**:
   Supplies concrete single-defect and orphan adversarial traces firing every
   swapped-subject, stale-contract, current-receipt-inconsistency,
   invalid-review, missing-evidence, legacy/bound migration, unknown-tag,
   wire/envelope/raw-harness, valid-build-conflict, row-order-invariance, and
   core-purity leak rule while keeping the top-level Horn goal violated.
3. [`03-verified-target-allow.axl`](03-verified-target-allow.axl) — **Stage 3 (`:allow`, exit `0`)**:
   Supplies complete synthetic observations across two distinct builds sharing an
   identical visible transition table, distinct subject digests, distinct
   `decision/id` values, and matching `:model`/`:runs`/`:concrete` receipts,
   dedicated `:contract-review` checks (valid, `:wrong-reviewer`, `:stale-review`,
   and pre-0018 digest invalidation), row-permutation invariance, all 5
   receipt-tampering fault controls, unit/e2e/differential evidence carrying
   `:contract-digest :auto` (noting that v2 `evaluate-evidence-obligation` checks
   `:contract-digest` on `:evidence-recorded` when supplied as a string, whereas
   bound observation receipts require string digests unconditionally), and a
   quarantined self-claim.

All three files share the exact same `defspec0018-harness` macro definition
byte-for-byte; only the `:events` stream changes across stages.

## Run Locally

Run from the repository root with SBCL available:

```sh
d=examples/evidence-binding

# Validate all three contracts
for f in "$d"/*.axl; do ./scripts/axiom validate --input "$f" --format json; done

# Stage 1: bootstrap defer (exit 3) and ready task DAG
./scripts/axiom evaluate --input "$d/01-bootstrap-defer.axl" --format json
./scripts/axiom next --input "$d/01-bootstrap-defer.axl" --format json

# Stage 2: adversarial counterexamples (exit 2) and Horn proof trees
./scripts/axiom evaluate --input "$d/02-adversarial-counterexamples-deny.axl" --format json
./scripts/axiom query --input "$d/02-adversarial-counterexamples-deny.axl" \
  --goal '[:swapped-subject-admitted ?cid]' --format json
./scripts/axiom query --input "$d/02-adversarial-counterexamples-deny.axl" \
  --goal '[:current-receipt-inconsistency ?cid]' --format json
./scripts/axiom query --input "$d/02-adversarial-counterexamples-deny.axl" \
  --goal '[:invalid-review-admitted ?rid]' --format json
./scripts/axiom query --input "$d/02-adversarial-counterexamples-deny.axl" \
  --goal '[:legacy-boundary-breach ?lid]' --format json
./scripts/axiom query --input "$d/02-adversarial-counterexamples-deny.axl" \
  --goal '[:malformed-or-incomplete-admitted ?eid]' --format json

# Stage 3: target compliant architecture contract (exit 0) and stop gate
./scripts/axiom evaluate --input "$d/03-verified-target-allow.axl" --format json
./scripts/axiom agent-gate --input "$d/03-verified-target-allow.axl" \
  --protocol claude-stop-hook --format json
```

## Status and Scope

- **Review provenance:** Initial `T1` models were authored by Gemini Neon Extra
  High and independently reviewed by Gemini Carbon High (Findings 1–8 addressed
  and verified before `T2`–`T4` implementation; no Claude review was performed).
- **Proof and controller boundary:** These synthetic `.axl` models verify the
  declarative safety invariants, anti-vacuity checks, and task DAG for Spec 0018
  offline. They do not substitute for `T2`–`T4` implementation tests or for a
  trusted controller authenticating reviewer identity, contract revisions,
  measured subject digests, and isolated probe execution.
