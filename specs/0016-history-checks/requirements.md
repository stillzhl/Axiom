# 0016 — Check the histories behind an implementation claim

**Proposed.** The owner requested stronger verification of project-defined gates and a PR combining this work with finite refinement. This extends 0007, 0013, 0014 and 0015.

1. Let a project require a review of the exact contract before the implementation task becomes eligible. A changed contract, missing reviewer or self-claim must leave the task waiting.
2. Generate every nonempty input word up to the declared bound, plus the inputs of every named requirement and every fault case. Check independently observed steps against the owner’s deterministic transition function. Never infer the domain from candidate results.
3. Require a healthy run and a distinct negative control for each named fault. Catch faults that leave the gate green, fail too early or fail for a different reason. Crashes and missing rows cannot stand in for a semantic discrepancy.
4. Bind observations to the reviewed contract and an independently supplied target digest. Expose the input plan, scope, shortest observed discrepancy and fault evidence to people and agents. Preserve old system gates.
5. Keep the decision pure. A trusted controller authenticates review, supplies the target and runs the probes. Offline comparison cannot establish that a reviewer acted, code ran, an implementation refines a model for all histories or that the owner specified everything.
