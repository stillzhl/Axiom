# Can a spent pass buy another ride?

A tap spends one ride. A reload restores it. The [contract](pass.axl)
requires another ride after a reload and forbids two admissions in a row.
The [reader](pass_reader.py) also counts retries. A faulty reader gives a
free ride on the third retry, even though its visible state stays `spent`.

Run from the repository root with Python 3 and the local Axiom CLI.

```sh
d=examples/history-checks
python3 -I "$d/run.py" evaluate --format markdown
python3 -I "$d/run.py" evaluate --broken --format markdown
python3 -I "$d/run.py" agent-gate --surviving-control
```

| Mode | Fourth tap on candidate | Fourth tap on control | Verdict |
| --- | --- | --- | --- |
| Default | rejected | admitted | allow (0) |
| `--broken` | admitted | admitted | deny (2) |
| `--surviving-control` | rejected | rejected | deny (2) |

All three modes pass the same four model checks. Each probe starts fresh
and tries one operation either immediately or after one tap. No probe
reaches the third retry.

The [runner](run.py) first calls `evaluate` with only the synthetic
[review fixture](review.json). A stale review stops the runner before any probes.
Axiom supplies all six nonempty input sequences through length two, the
three-step reload sequence and four taps on both candidate and control.
Each of these nine runs gets a fresh process. The reader receives its mode,
variant and commands. Axiom checks all 21 steps against the contract.

Add `--out .cache/fare` to keep `subject.json`, `model.json` and `runs.json`
in a new or empty directory. The subject hashes the mode, a zero byte and the exact
reader source bytes executed. Use `--review PATH` to supply a separate pin.

The fixture simulates review. The demo runs trusted local Python code.
Real use requires a trusted controller to isolate untrusted code,
authenticate the reviewer, protect the contract and evaluator and measure
the tested build independently. Matching receipts alone cannot prove code
ran or establish behavior beyond the checked sequences.

## Review before running an agent

Inspect [the contract](pass.axl) with no observations. The first command
exits 3 and shows the required outcomes, fault and contract digest. The
second puts `check-system` in the waiting list. The third shows how an
independently supplied record unlocks that task in the demo.

```sh
d=examples/history-checks
./scripts/axiom evaluate --input "$d/pass.axl" --format markdown
./scripts/axiom next --input "$d/pass.axl" --format json
./scripts/axiom next --input "$d/pass.axl" --blob review="$d/review.json" --format json
```

`next` is advisory. Check the task lists before dispatch. Its exit code only
says whether it produced a report. Enforce the final result with
`agent-gate`. For a real project the controller should do the following.

1. Load the model, adapter, acceptance policy and evaluator from protected
   revisions. Generate the design without candidate input. An independent
   reviewer checks what the model leaves out and whether the chosen faults
   would expose those omissions.
2. Authenticate the reviewer and record the reviewed contract digest outside
   the candidate checkout. Enforce the timing and reviewer policy there.
   Never copy the digest from a proposed change into its own review record.
3. Measure the target, run the isolated probes and collect their raw replies.
   Keep the expected identity and observations inaccessible to the candidate.
   Recheck the same contract, targeted build and trusted probe versions in CI.

## Connect an implementation

Supply JSON files with repeated `--blob name=path` flags. A missing receipt
defers. Changing a requirement, input order, bound, reviewer or control
changes the contract digest and invalidates previous review.

| Blob name | JSON value | Source |
| --- | --- | --- |
| `review` | `[reviewer, contractDigest]` | The protected approval record |
| `subject` | A quoted `sha256:` digest of the target | The controller's independent measurement |
| `model` | `[contractDigest, subjectDigest, initial, [[before, input, reply, after], …]]` | Bound visible transition table for that contract and subject |
| `runs` | `[contractDigest, subjectDigest, [[variant, steps], …]]` | Independent runs against that subject |

Take the `plan` from the `history-suite` obligation report in the JSON
evaluation. Every request contains just `[variant, inputs]`. Start from
reset for each request. Feed the inputs in order and record one
`[before, input, reply, after]` row per step. Include rejected commands.
Never build replies from the model. The variant `candidate` runs the
unchanged implementation. Each other variant identifies a deliberate fault
in a separate copy. The receipts bind the visible model table and history
campaign to the reviewed contract and measured subject; the controller must
still authenticate that measurement and bind the fault builds to that run.

Axiom deduplicates ordinary inputs and also tries the inputs of forbidden
traces. An ordinary run follows the model even if its inputs came from a
forbidden trace. For a control, all steps before the last must match the
model. The last must show precisely the declared bad outcome. A crash,
missing run, different symptom or healthy control cannot satisfy that check.

A campaign permits 1–32 steps per word and at most 2,048 planned steps.
For `k` input labels, the cost through depth `d` is
$\sum_{i=1}^d i k^i$, plus extra distinct healthy words and every fault run.
Other input limits in `lang-spec` also apply. Pick a small input vocabulary
and name longer sequences that exercise hidden state. A depth limit
cannot establish agreement on arbitrary runs.

## Replay the same evidence

```sh
d=examples/history-checks
out=$(mktemp -d)
python3 -I "$d/run.py" --out "$out"
./scripts/axiom agent-gate --input "$d/pass.axl" --format json \
  --blob review="$d/review.json" --blob subject="$out/subject.json" \
  --blob model="$out/model.json" --blob runs="$out/runs.json"
```

Compare the two decision IDs. With the same files, `status`, `next` and
`explain` also accept these blob flags. A current discrepancy denies even
if another required run is absent. Malformed or duplicated runs are invalid.
Stale observations are excluded from the evidence count.

## What happens on tap five?

Give the candidate a free ride on the **fourth** retry. Keep the control
fault on the third retry. The history plan still catches its control and
the candidate passes every run in that plan.

```sh
d=examples/history-checks
python3 -I "$d/run.py" --late --format markdown
python3 -I "$d/run.py" --refine --late --format markdown
python3 -I "$d/run.py" --refine --format markdown
```

| Candidate | Check | Result |
| --- | --- | --- |
| Late fault | Nine runs, 21 steps | Allow (0) |
| Late fault | Same plan plus all ten reachable concrete steps | Deny (2) on tap five |
| Healthy | Same plan plus all ten reachable concrete steps | Allow (0) |

The [refinement contract](refined.axl) adds a map from implementation
states to model states. The reviewer decides which distinctions the
public contract can hide. In this case the reader remembers retries even
though riders see the same spent pass each time.

```lisp
(refinement-gate "synth-transit" single-ride-pass campaign
  {:states ["ready" "spent0" "spent1" "spent2" "spent3"]
   :initial "ready"
   :projection [["ready"  "valid"]
                ["spent0" "spent"]
                ["spent1" "spent"]
                ["spent2" "spent"]
                ["spent3" "spent"]]}
  *inputs*)
```

Here `campaign` stands for the same review and control settings as before.
Changing the projection changes the contract digest and requires a new
review. The example uses a separate [synthetic review](refined-review.json).

```mermaid
flowchart LR
    ready -->|1. admitted| spent0
    spent0 -->|2. rejected| spent1
    spent1 -->|3. rejected| spent2
    spent2 -->|4. rejected| spent3
    spent3 -->|5. healthy reader rejects| spent3
    spent3 -->|5. faulty reader admits| spent0
```

Each arrow represents a tap. Both possible outcomes of tap five project
to `spent`. Comparing only the end states would miss the free ride.
Axiom compares replies too. It visits states in breadth-first order and
tries inputs in declaration order, so the report shows a shortest observed
failure. The checker also tries `reload` from every reachable state.

### What the proof establishes

Let $A$ be the declared system, $C$ the measured transition table and
$\alpha$ the reviewed projection. Check that reset gives the exact
reviewed concrete start and that it maps to the model start. Then for
every reachable state $c$ and every declared input $i$, require a unique
concrete step with a matching model step.

$$
\exists r,c'.\quad C(c,i)=(r,c') \quad\land\quad
A(\alpha(c),i)=(r,\alpha(c')).
$$

With no inputs, the starts agree under the projection and there are no
replies. Each additional input preserves agreement and produces the same
reply. By induction, **every finite input sequence** gives the same
ordered replies and a matching projected final state. This includes
rejected requests that change hidden state.

The [Lean proof](proof/Refinement.lean) checks this argument, the healthy
machine, agreement of the faulty machine on **all** shorter words and the
failure on five taps. With Lean 4.8.0 on `PATH`, run the optional check.

```sh
python3 -I examples/history-checks/proof/calibrate.py
```

This checks the theorem dependencies, compares the Lean tables with the
contract and actual reader measurements, and replays the counterexample.
The proof covers the mathematical implication. The Lisp checker, Python
adapter and deployed code remain separate verification obligations.

### Supply the concrete observations

Use `--refine --out DIR` to see the extra `concrete.json` blob. Supply it
with `--blob concrete=DIR/concrete.json` alongside the four other blobs for
`refined.axl`. Its shape is
`[contractDigest, subjectDigest, observedStart, rows]`. Each row records
`[concreteBefore, input, reply, concreteAfter]`. A stale receipt defers.
Duplicate transitions or malformed rows are invalid. A known disagreement
denies even when another reachable step is missing. Otherwise a missing
reachable step defers. Unreachable rows do not increase the checked count.

The [reader](pass_reader.py) copies a reset instance, tries both commands
on independent copies and repeats for each newly reached state. For a
fixed mode, one ride bit and a counter capped at three determine every
reply and successor. A real adapter must justify that its snapshots are
complete, that the inputs cover the intended operations and that steps
are deterministic, atomic and terminating. If a clock, another client or
external storage can affect a step, account for that dependency before
using this argument. The proof makes no liveness or concurrency claim.
