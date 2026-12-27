# 0014 — Human review of project correctness

The owner asked for readable project DSLs so reviewers can judge the model
and understand exactly what was proved. This extends the 0013
scaffold and the 0012 proof and relation reports.

1. Show the editable project contract before the harness machinery. Keep
   operations, state assumptions, safety properties, reachability and sample
   limits visible in the executable file.
2. Let reviewers read the checked expressions, verdict and evidence together
   in Markdown. Separate universal proofs, existence witnesses, negative
   controls and finite observations. State the limits of each check.
3. Use actual evaluated declarations and reports. Avoid a second evaluator,
   free-form claims of success or treating missing proof results as passes.
4. Preserve existing JSON, EDN, decision identity and exit semantics.
