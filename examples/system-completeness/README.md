# Can this service hand over write authority?

Start with [the project contract](service.axl). A healthy write must succeed.
After a crash, reboot and promotion, the old owner must lose write access
and the new owner must gain it. Every rejection preserves the current state.

```mermaid
flowchart LR
  S[Serving] -->|crash / stopped| D[Down]
  D -->|reboot / reopened| W[Waiting]
  W -->|promote / promoted| T[Transferred]
  W -->|broken model refuses promotion| B[Still waiting]
  T -->|oldWrite / rejected| T
  T -->|newWrite / written| T
```

The [broken model](broken.json) accepts healthy writes and never exhibits
the forbidden trace where both writes succeed after promotion. It refuses
promotion entirely. The **required** failover trace exposes that problem at
step three. The full table also identifies the wrong reply and successor.

## Review the architecture

Use [C4](https://c4model.com/diagrams) to review **who is responsible for
each operation**. The [architecture map](architecture.json) describes a
logical service simulated by a single Python application. Its two external
callers supply inputs. The model abstracts away transport and deployment.

| View | System author | Implementing agent |
| --- | --- | --- |
| [Context](https://c4model.com/diagrams/system-context) | Include recovery requests and writes by both owners. Which callers or effects are missing? | Identify the callers whose behavior a change could affect. |
| [Container](https://c4model.com/diagrams/container) | One in-memory engine owns the state. Can each request really be modeled as atomic? | Check the request boundary and where state changes become visible. |
| [Components](https://c4model.com/diagrams/component) | The recovery controller changes authority. The write guard enforces it. Which component handles each input? | Follow `promote` to `recovery` and both write operations to `write_guard`. |
| [Code](https://c4model.com/diagrams/code) | Compare the stated responsibilities to the source. | Inspect the linked function and rerun all affected checks. |

Keep the context and container views small. Add component detail when it
helps assign work. Here a function link is enough at code level. The
[dynamic view](https://c4model.com/diagrams/dynamic) answers a different
question. What happened, in which order? Axiom replays the candidate table
and records the steps taken for each requirement. A state such as
`waiting` describes the engine at one instant. It has no component of its own.

### Try the offline reviewer

Run from the repository root with Python 3.9 or newer. A system author
can start before an implementation exists. Generate a deferred decision
and open `.cache/service/design.html`. Select a step to inspect the planned
rule and the other requirements that depend on that input. All candidate
steps remain unchecked. No source files or function names are needed.

```sh
d=examples/system-completeness
out=.cache/service
mkdir -p "$out"
./scripts/axiom evaluate --input "$d/service.axl" --format json > "$out/missing.json" || test "$?" -eq 3
python3 -I "$d/architecture.py" "$out/missing.json" --format html > "$out/design.html"
```

Once the implementation exists, link each component to its source symbol.
Compare the broken and corrected candidates. The first evaluation denies
and the second allows.

```sh
./scripts/axiom evaluate --input "$d/service.axl" --blob model="$d/broken.json" \
  --format json > "$out/broken.json" || test "$?" -eq 2
./scripts/axiom evaluate --input "$d/service.axl" --blob model="$d/good.json" \
  --format json > "$out/good.json"
python3 -I "$d/architecture.py" "$out/broken.json" "$out/good.json" \
  --format html > "$out/review.html"
python3 -I "$d/architecture.py" "$out/broken.json" "$out/good.json" > "$out/review.json"
```

Open `.cache/service/review.html` locally. Select **Broken → failover → step 3**.
The supervisor requests promotion in `waiting`. Compare the required
`promoted → transferred` with the observed `rejected → waiting`.
Select **stale-write**. It passes at step three because neither write was
reached. Switch to **Good**. Now promotion works and step four rules out
the forbidden sequence by rejecting the old owner. Inspect the write guard
and the four rules for `oldWrite` below the trace.

An agent can look up `operations.promote` in `review.json` for the component,
source location, all four rules and the two requirements using that input.
Impact comes from the **declared** sequences, including unexecuted steps.
Rerun the full gate after an edit. Other operations can share state.

The example requires one owner per input. When any model is supplied it
checks that each source symbol exists. The map is maintained by hand. A
valid link cannot prove correct
dispatch or authenticate a recorded model. Generate both reports from the
same trusted checkout as the source and compare the original decision IDs.
The optional viewer embeds local source excerpts. Keep it as private as the
source. Only the Axiom evaluator supplies the verdict.

## Run the checks

Run from this source checkout's root. The example uses the built-in finite
checker. The [good](good.json) and [broken](broken.json) models are ready to use.

```sh
d=examples/system-completeness
./scripts/axiom validate --input "$d/service.axl"
./scripts/axiom evaluate --input "$d/service.axl" --blob model="$d/good.json" --format markdown
./scripts/axiom evaluate --input "$d/service.axl" --blob model="$d/broken.json" --format markdown
```

The good model allows (exit 0). The broken one denies (exit 2). Open the
Markdown in a Mermaid-capable viewer to see the simulation diagrams. Omit
the model to see a defer decision (exit 3).

To collect a fresh table, run the independent [Python simulator](simulator.py).
Its `recovery` function handles crashes, reboots and promotion. Its
`write_guard` checks who may write. Add `--broken` to disable promotion.

```sh
mkdir -p .cache/service
python3 -I "$d/simulator.py" > .cache/service/candidate.json
./scripts/axiom agent-gate --input "$d/service.axl" \
  --blob model=.cache/service/candidate.json --format json
```

## Define your own system

```sh
./scripts/axiom scaffold --template system-completeness --project-id synth-service > .cache/service/contract.axl
```

1. Declare the initial state, states, inputs and outputs in `defsystem`.
   Define project verbs such as `accepts-write` with pure AXL functions.
2. Give each `on-state` group one response per input. Use
   `(responds input output next-state)` for a transition. Omitting the
   successor keeps the current state. `(rejects input)` replies `"rejected"`
   without changing state.
3. Specify the paths that matter with `must-run` and `must-not-run`.
   Each names a nonempty sequence of `[input output]` pairs that starts at
   the initial state. Add `:end state` to constrain the final state.
   A forbidden trace excludes that exact sequence. Here the response
   table independently rejects every old-owner write in `transferred`.
4. Supply a separate JSON model as `[initial, transitions]`. Each transition
   is `[state, input, output, nextState]`. Check the owner-approved contract
   with a trusted evaluator and model producer. Review changes to the
   vocabulary and requirements separately from candidate code.

Axiom compares all 20 state/input pairs here, including unreachable
ones. Equal initial states and equal deterministic steps imply equal
responses and states after every finite input sequence by induction.
That guarantee concerns the declared atomic models. Applying it to a
deployed service requires evidence connecting the code to the model.
Timing, concurrency and eventual recovery are outside this example.

## When do component checks compose?

The optional [Lean reference](proof/Routing.lean) proves that all finite
input sequences produce identical replies and final states when the two
atomic deterministic models start alike, every input has a unique owner,
dispatch selects that handler and every assigned handler agrees with the
contract on all states. The diagram declares ownership. Correct dispatch
remains a separate premise. The theorem does not certify the Lisp checker
or the deployed implementation.

With Lean 4.8.0 on PATH, run the reference from the repository root.

```sh
python3 -I examples/system-completeness/proof/calibrate.py
```

This checks the proofs, lists their axiom dependencies and compares the
exported data to freshly evaluated declarations, source mappings and both
fixtures. The comparison runs outside the Lean kernel.
