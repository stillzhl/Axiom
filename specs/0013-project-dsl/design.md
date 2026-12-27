# 0013 — Design

The scaffold emits ordinary AXL. In the synthetic model, `reserve` and
`release` construct named transition predicates. Each predicate describes
both an enabled update and the unchanged state when the guard is false.

- A `:formal-proof` suite reuses each predicate to prove the bounds for one
  atomic step over mathematical integers and to find a state-changing witness.
- A `:relation-table` reuses the same predicate to check each observed next
  count. Its domain comes from the model's operations and a small sample
  capacity. A separate probe supplies rows through `--blob observations=...`.
  Input data cannot select the checks or shrink the domain.
- One task requires both obligations. An empty input yields no observations.
  Bad types, duplicate tuples and out-of-domain tuples are invalid. A concrete
  violation outranks incomplete coverage.

No new evaluator, host callbacks or file access in the interpreter. The
project supplies its own trusted probe and reviews the correspondence between
the model and the implementation. Rows alone cannot establish provenance or
atomicity.
