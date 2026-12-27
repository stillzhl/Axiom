# 0014 — Acceptance checks

- A reader can identify a project's assumptions, guarantees, required
  witness and finite sample domain in the generated source.
- A changed guard or guarantee changes the rendered expression. A weakened
  guard exposes a counterexample, and a disabled operation fails its witness.
- Distinguish missing or unpinned evidence, incomplete coverage and observed
  failures from live proof results. Standalone negative controls stay distinct.
- Compare report identities and exit codes with JSON. Keep data inert in
  Markdown and reject unsupported format combinations.
- Run both example languages, `./scripts/check` and `git diff --check`.
