# 0015 — Project-defined system completeness

Define a finite, deterministic system in project terms. Let reviewers inspect the requirements, counterexamples and proof boundaries through the CLI and simulation diagrams. This extends 0007, 0009, 0012, 0013 and 0014.

1. Specify a closed vocabulary, one initial state, exact outcomes for every state/input and named required or forbidden nonempty traces. Include rejections and their state effects explicitly. Allow projects to define new AXL verbs.
2. Independently check a candidate finite model against that fixed definition. Validate the full product, trace continuity from the initial state and final states. Expose replayable evidence and the limits of any claim. Do not infer the contract from the candidate.
3. Integrate with the existing v2 harness, CLI catalog, scaffold, agent stop gate, Markdown and canonical digests. Missing evidence blocks approval. Only the pure checker decides.
4. Render state and trace diagrams and a text equivalent from checked data. Escape untrusted text. Distinguish expected and actual results. Preserve prior workflows.
5. Keep Axiom consumer-neutral. A synthetic example and tests may live here. Theorem transfer to a deployed implementation, liveness, solver certification, policy approval and CI installation remain separate.

Provide an optional C4 example that maps operations to their owners. Include a standalone Lean reference for the conditions under which per-component contracts imply agreement on all finite runs. Neither the map nor the reference can grant or change a gate verdict.
