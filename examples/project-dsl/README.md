# Build a correctness language for your project

Start with a question a reviewer could ask about a change. Can starting a
worker ever exceed the pool's capacity? In this example the project defines
two verbs, `reserve` and `release`. Axiom uses their definitions to check
both the mathematical model and observations from an implementation.

## Generate the project file

Run the commands from the root of this source checkout with the
[build dependencies](../../README.md#from-source-zero-jvm-zero-quicklisp).
The sample probe uses Python 3 and the live proof uses
[Z3](https://github.com/Z3Prover/z3/releases). The `v0.2.0` binary predates
these proof and scaffold features.

```sh
mkdir -p .cache/pool
./scripts/axiom scaffold --template project-dsl --project-id synth-pool > .cache/pool/axiom.axl
./scripts/axiom validate --input .cache/pool/axiom.axl --format json
```

Start at the top of the generated file. These declarations are executable.
The helper `within-limit` means a count between zero and capacity, inclusive.

```lisp
(def assume           [:and [:> :limit 0] (within-limit :active)])
(def must-always      (within-limit :next))
(def must-be-possible [:not [:= :next :active]])

(def operations
  [(reserve "start" 1)
   (release "finish" 1)])
```

Read `:when` as the guard, `:then` as the next count if it holds, and
`:otherwise` as the next count if it fails. Below the contract, `transition`
turns each operation into one expression shared by `laws` and `matches-model`.

| Question | Check | Scope |
| --- | --- | --- |
| Can the next count fall outside `[0, limit]`? | `defproof` | One atomic step from any valid count, for every positive integer limit |
| Could an operation pass safety checks by doing nothing forever? | `defwitness` | At least one permitted input must change the count for each operation |
| Does the implementation follow the model? | `defrelation` | At capacity 2, both operations at counts 0, 1 and 2 must yield the modeled result |

## Review the proof

Read the model before relying on solver results. You can preview the claims
without a solver or any observations. Expect **defer** (exit 3).

```sh
./scripts/axiom evaluate --input .cache/pool/axiom.axl --format markdown
```

For a quick manual check, let `a` be the current count and `L` the limit.
The model assumes a single atomic update and `0 ≤ a ≤ L` with `L > 0`.

| Operation | When enabled | Otherwise |
| --- | --- | --- |
| Start | `a + 1 ≤ L` is the guard. The result is at least 1 and at most `L`. | The count stays at `a`, already within bounds. |
| Finish | `a ≥ 1` is the guard. Subtracting one leaves at least 0 and cannot raise the count above `L`. | The count stays at `a`. |

The solver checks that the assumptions admit a case (`sat`) and that a
violation under those assumptions is impossible (`unsat`). Expand **Inspect
solver checks and script digests** in a live report to see each result.
A digest identifies the query. The report summarizes Z3's answer and does
not include an independently checkable proof certificate.

Review two things the proof cannot decide for you. Do those rules express
the intended behavior? Does the implementation really perform the check
and update atomically? Two callers could both read the last free slot
before either reserves it.

## Try a broken implementation

The [probe](observe.py) runs Python functions independently of Axiom. Each row
contains `[operation, limit, active, next]`. For the following commands, set
`Z3_VERSION` to the exact version you expect from `z3 --version`. The example
was tested with 4.13.3. In CI, keep that pin under review.

```sh
Z3_VERSION=4.13.3
python3 -I examples/project-dsl/observe.py --buggy > .cache/pool/rows.json
./scripts/axiom evaluate --input .cache/pool/axiom.axl \
  --blob observations=.cache/pool/rows.json \
  --z3 "$(command -v z3)" --require-z3-version "$Z3_VERSION" --format markdown
```

Expect **deny** (exit 2). The model passes. **Observed behavior** reports
`active = 2, limit = 2, next = 3, op = "start"`. The implementation started
a third worker in a full pool. Change `--format markdown` to `--format json`
to check the same decision ID and inspect the full machine report.

Now exercise the corrected implementation and ask the agent gate for a decision.

```sh
python3 -I examples/project-dsl/observe.py > .cache/pool/rows.json
./scripts/axiom agent-gate --input .cache/pool/axiom.axl \
  --blob observations=.cache/pool/rows.json \
  --z3 "$(command -v z3)" --require-z3-version "$Z3_VERSION" \
  --protocol claude-stop-hook --format json
```

Expect **approve** (exit 0). Omit `--blob` to see **block** with a **defer**
verdict (exit 3). A proof alone cannot fill in missing implementation results.
Without Z3 you can still validate the file and detect incorrect rows with
`evaluate` by omitting both solver flags. A matching table then defers while
the proof is outstanding.

## Extend the language

Add `(reserve "pair" 2)` to the operation vector. The existing six rows now
cover only six of nine required cases. The extra operation also gets its own
`pair-bounds` proof and `pair-can-change` witness. Add the corresponding
implementation to your probe and collect fresh outputs for all three starting
counts. An agent cannot make a new operation pass by reusing an old report.

For a different project, consider a retry counter that resets on success.
Change `project-id` to `"synth-retry"` and replace the `def operations`
block with the following project vocabulary and model.

```lisp
(defn failure [] (reserve "failure" 1))
(defn success [] {:op "success" :step [:= :next 0]})
(def operations [(failure) (success)])
```

Here `active` means retries consumed. The new `success` operation resets the
count in one step. A probe that decrements from 2 to 1 on success violates
the model even though the result stays within bounds. Notice where `next = 0`
appears in the report. It is a **premise** of the success model. Z3 proves
that a reset preserves the bounds. To see whether the code actually resets,
review the observations and the implementation.

## Use it in a real repository

1. Keep the generated AXL file with the project. Name the states, operations
   and safety properties in the team's own terms. Review the model separately
   from the agent's implementation. The example assumes an accepted spec.
   Use `:draft` until your team has reviewed its own rules.
2. Run a trusted probe against the candidate revision. Keep the required cases
   in the model. Supply only observations from the probe. Axiom checks the
   submitted values and cannot authenticate their origin.
3. Require both checks in CI. Give the agent the failing operation and witness
   so it can reproduce the problem. Verify assumptions such as atomic updates
   separately. A finite set of runs cannot establish equivalence for every
   input, and a reachable change does not prove eventual progress.

See the [AXL language guide](../../docs/meta-harness.md) for trace rules,
task obligations and other ways to define a project language.
