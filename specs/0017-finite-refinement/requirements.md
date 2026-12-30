# 0017 — Finite refinement

**Proposed.** The owner requested mathematical refinement verification in the same PR as the history and review safeguards in 0016. This increment covers deterministic finite machines with atomic, terminating steps, using 0015 and 0016. It does not certify arbitrary binaries or grant merge authority.

1. A reviewer defines the concrete state vocabulary, one concrete initial state and a total function from concrete to abstract states. The reviewed contract fixes the abstract system, input and output alphabets and the projection. Hidden implementation states may share one visible state.
2. Check the initial condition and the step condition for every input from each reachable concrete state, without a trace length bound. Include rejected commands and their state effects. Missing reachable edges, stale evidence or a missing review cannot allow.
3. Keep the finite model, bounded histories, named fault controls and review prerequisite. Attach concrete evidence to the same contract and independently measured subject. Preserve existing contracts.
4. Return a shortest witnessed disagreement, including the path through hidden states. Report the coverage and scope to people and agents. A matching finite mapping is conditional on a complete and faithful account of the implementation.
5. Give a runnable example with a defect beyond the history plan. Check the mathematical implication independently in Lean and compare finite decisions with a second algorithm.
