# Design

The public helper is `(history-gate project-id system campaign *inputs*)`. The closed campaign has `:reviewer` (nonblank text), `:through` (integer 1–32) and a nonempty vector `:controls`. Each control is `{:id "jam" :inputs ["start" "stop"] :expect ["stuck" "running"]}`. The final reply and next state must be in the vocabulary and differ as a pair from the model. IDs are unique and "candidate" is reserved.

The helper builds a review task and a dependent implementation task. A `:contract-review` observation is a single JSON blob `review` containing [reviewer, contractDigest]. Compare against the configured reviewer and the canonical v2 contract independent of events and target. The implementation task also requires that review, the existing `:finite-system` check with its independent `model` blob, and a `:history-suite` obligation. Do not count a missing review as spec acceptance. A controlled runner must source the contract, review, subject and raw observations independently of the candidate, enforce reviewer identity and record when review occurred. A matching string is a consistency check only.

`subject` is a JSON string containing the independently expected sha256 digest of the tested subject. The `runs` blob is [contractDigest, subjectDigest, runs]. Each run is [variant, steps] with nonempty steps [before, input, output, after]. Each run starts fresh. Variant "candidate" identifies an ordinary run. Other variants are exact control IDs. Expose a `plan` of [variant, inputs] pairs in the obligation report, without expected answers. Deduplicate candidate words, sort by length then declared input order and append controls in declaration order. At most 2,048 total planned steps, including controls, and 32 steps per word. Reject oversized products before materialization. Existing reader budgets also apply.

For each word, compare each observed row to the declared transition from the prior expected state. The candidate must match at every step. For a control only its final outcome is replaced by the specified bad pair. Any earlier discrepancy, wrong symptom or surviving control denies. Require a healthy counterpart on the same input. Reordered runs are fine. Unknown and duplicated runs, unexpected fields, ill-typed labels and malformed data are invalid. Stale receipts defer. For current receipts, scan all runs before deciding. A concrete disagreement outranks missing runs. Return a shortest failing prefix with expected and actual data and the number of covered controls. Missing observations and explicitly incomplete records cannot allow.

Full equality of finite tables still proves equality between those tables. Observations on bounded histories establish pointwise agreement only on the supplied histories. Changing the bound or a fault changes the contract and invalidates prior review. Controls exercise specified symptoms, without proving a real defect was injected.

## Design review decisions

GPT-6.3 (gpt-6.3-astra) flagged a potential circular review digest, unchecked observation aliases, an unavailable blob input on the task planner and inconsistent owner requirements. Use a fixed `:review-required` spec state. Both tasks reference the contract-review obligation. Its result governs acceptance at evaluation time without mutating the contract or accepting an existing draft. Use an explicit reference to the finite obligation, validate each owner trace against its own model and read proof-independent blobs on the planning commands. A missing or conflicting pin blocks eligibility. This review addresses the proposed design only.

## Exact claim

Write Σ for the finite input alphabet. Let C be the named controls and
T the input projections of the required and forbidden traces. Each c in C
declares a nonempty input word w(c) and a faulty final pair b(c). The healthy
domain W is the union of all words of lengths one through d, T and the set
of w(c). For the total deterministic model, M(w) is its ordered row trace
from the declared start. Validation checks every named requirement on M.
It rejects b(c) equal to the final output and state of M(w(c)).

For a complete current receipt, the history obligation allows exactly when

- for every w in W the candidate rows equal M(w), and
- for each c in C the control rows equal M(w(c)) up to the last row, whose
  original source state and input must be retained with b(c) as its outcome.

Each planned pair of variant and word is unique. The checker indexes each
observed run by this pair, rejects duplicates and unknown pairs, and scans
the entire plan. At step one it looks up the model row at the initial state.
If the first j rows agree then the declared state for step j+1 equals the
previous observed successor, so comparing the whole row checks continuity
as well as the reply. The final control comparison changes only the last
pair. This proves the equivalence by induction on word length for the checked
rows. The outer gate separately requires finite-table equality and a matching
review. Extending this claim to arbitrary implementation states would require
a separate refinement argument.
