# 0013 — Project-defined correctness languages

The owner wants developers to use Axiom as a meta-harness and define a formal
or modeling language for each project. This proposal implements a starter
using the existing AXL interpreter (0007), scaffolding (0009) and symbolic
proofs and relation tables (0012).

1. Generate a self-contained project file with `scaffold --template project-dsl`.
   Keep the project's vocabulary, model and invariants in that file.
2. Translate each operation into both a symbolic safety check and an
   independent check of observed implementation outputs. Detect operations
   that can never change the state.
3. Use the existing CLI, solver adapter and verdicts. Missing evidence,
   unpinned live proofs and malformed rows must never allow a change.
4. Document a runnable synthetic example and how a developer can extend the
   language without modifying Axiom. Preserve all five existing templates.
