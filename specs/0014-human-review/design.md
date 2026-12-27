# 0014 — Design

Keep the model in ordinary AXL. Named predicates and operation constructors
feed both the symbolic suite and the relation model. Bind assumptions and
claims once. Provide a short review section above the lowering functions.

Project a Markdown view from the same in-memory input and decision in
`evaluate` for v2 harnesses and `prove` for formal suites. Render familiar
logical and arithmetic expressions in infix notation. Use explicit grouping
and preserve unfamiliar forms as data. Show counterexamples, solver phases,
coverage and digests. Keep user data inside escaped code spans.

The renderer is a pure formatter. It cannot run the solver, read a file,
modify a decision or promote a witness into a safety proof. Existing
command paths and machine formats remain available.
