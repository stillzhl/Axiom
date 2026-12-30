# Design and proof obligation

Let A be the declared total deterministic system with start a₀. Let C be the
reported concrete machine with observed start c₀. Both use the same
nonempty input and output alphabets. The owner fixes the concrete state set,
expected start and projection α. The gate requires c₀ to equal that start,
α(c₀) = a₀, and for every reachable c and input i,

    C(c, i) = (r, c′)   implies   A(α(c), i) = (r, α(c′)).

The concrete step must exist and be unique. An absent row is unknown.
Induct on the input list. The empty list preserves the projected start with
no replies. At a nonempty list the step condition gives the same first
reply and a related successor. Reachability is closed under that step, so
the induction hypothesis applies to the tail. Thus all finite input lists
give equal ordered replies and projected end states. This is a forward
simulation. It says nothing about termination, concurrency or effects omitted
from either machine. A separate adapter must justify that state capture,
dispatch, inputs and measured transitions faithfully represent the code.

## Interface

Use `(refinement-gate project-id system campaign concrete *inputs*)`. The
helper extends the 0016 gate with a `:finite-refinement` obligation that
references the same `:finite-system` by ID. Its closed `:concrete` map
contains `:states`, `:initial` and `:projection` (exactly one
[concrete abstract] pair per concrete state). State labels are opaque.
Check the model's named requirements before accepting review. Enforce the
same label and transition budgets as 0015 and the global reader bounds.

The JSON blob `concrete` contains [contractDigest, subjectDigest, start, rows].
Each row is [before, input, reply, after]. Use the 0016 receipt discipline.
Check shape and uniqueness before trusting identities. Outdated receipts
cannot contribute a counterexample. Check domain membership for all current
rows, including disconnected states. Missing evidence defers. An initial
or reachable step discrepancy denies, including when a different step is
missing. Duplicate rows, malformed inputs and out-of-domain labels are invalid.

Start at the observed concrete start. Visit each discovered state once in
breadth-first order. Look up every declared input in declaration order,
retain the discovery edge and compare replies and projected successors.
The first failure has a shortest witnessed prefix. Never fabricate a missing
transition. Report every missing pair on the discovered frontier. A complete
frontier proves closure. Well-formed rows outside that closure carry no
reachable behavior claim. If the frontier is incomplete, additional states
might still be reachable. Machine certificates report the scope and actual
evidence separately from the outer gate decision.

## Example and independent assurance

Extend the synthetic fare reader with a saturating retry counter. Project
`ready` to `valid` and `spent0` through `spent3` to `spent`. Tap consumes
the ride. Reload restores a spent ride and clears the counter. A late bug
admits a fifth consecutive tap at spent3, returning to spent0. Every earlier
observation and the designated fault at tap four still match 0016. Enumerate
the implementation transitions separately from the owner projection. Check
the general inductive implication in Lean and calibrate its example tables
against the runnable reader. The Lean reference cannot grant a gate verdict.

## Decisions from design review

A malformed owner mapping, including a start that projects incorrectly,
is invalid before dispatch. A measured start different from the reviewed
start denies at step zero even if both project to the same abstract label.
Raw v2 declarations must also include the review dependency, the linked
model and the matching history suite on a reviewed task. Every referenced
source uses the strict 0016 receipt boundary. The planner verifies owner
traces independently of receipts. Permuting transition rows preserves the
semantic witness, while decision IDs also bind the actual bytes.
