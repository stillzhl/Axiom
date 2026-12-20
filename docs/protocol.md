# Offline protocol v1

The checked-in scenario files under `examples/synthetic-project/` are executable
examples of the Spec `0001` offline protocol v1 subset. Spec `0007` `.axl`
meta-harness files (`:schema/version 2`) can also lower directly to this exact
v1 schema via `./scripts/axiom lower-v1`.

Input fields are strict: `:schema/version`, `:contract`, `:policy`, `:candidate`,
`:events`, `:changes`, `:task`, `:now`. Every field is required. Unknown keys,
unknown enum values and unsupported input versions are invalid, not ignored.
The implementation schema lives in `src/kernel-v1.lisp` (`axiom.kernel-v1`) and
`src/reader.lisp` (`axiom.reader`). IDs are bounded strings; keywords are field
names and fixed states. Machine output supports EDN (default) and JSON
(`--format json`).

- Contracts contain specs, tasks and nonempty test-suite obligations. Task scope
  is a set of normalized directory prefixes, not general globs.
- Spec revision digests are supplied declarations in this slice; reconciliation
  against actual Markdown/source bytes is outside offline v1. Approval
  references in offline snapshots are unauthenticated.
- Candidates bind repository, base, head, tested commit/tree, contract, policy
  and recipe digests. Contract/policy hashes use `axiom.canonical:digest`.
- Events are ordered, uniquely identified claims or evidence records. Evidence
  holds the complete candidate, obligation, producer, suite, profile, recipe,
  monotonic synthetic attempt, result and observed epoch second.
- Changes explicitly declare completeness and old/new paths and modes. Both
  sides of renames count. Unsupported modes defer; invalid paths are errors.
- Evaluation time is an explicit epoch second. An age equal to the policy limit
  remains fresh; future-dated evidence is unknown.

Decisions carry `:allow`, `:deny` or `:defer`, named rules with
`:satisfied`/`:violated`/`:unknown`, reasons and support references. Dependency
support refers to task IDs in `:task-results`; evidence support refers to event
IDs. Unrelated task results are diagnostic and do not block the selected task.
No decision authorizes side effects. The original snapshot plus engine version
is required to reproduce a decision; the digest alone is not a replay bundle.

Canonical v1 encodes types explicitly, recursively sorts map keys/set elements
by UTF-16 code-unit order, preserves vector order, and hashes UTF-8 with
SHA-256. It accepts only nil, booleans, signed 64-bit integers, strings,
keywords, maps, sets and vectors. Limits are 256 KiB UTF-8 input, 32 nesting
levels and 20,000 data nodes. Unknown EDN tags, dispatch forms, reader
evaluation (`*read-eval* nil`) and trailing values are rejected.

| Exit | Meaning |
| --- | --- |
| 0 | Valid input (`validate`) or allow (`evaluate`) |
| 2 | Deny: at least one mandatory rule violated |
| 3 | Defer: unknown required input, with no violated rule |
| 4 | Invalid input or usage; no admission decision |
| 5 | File I/O, ledger, or adapter operational failure |

Machine output is one EDN (or JSON with `--format json`) value on stdout.
Build and runtime diagnostics go to stderr. The native launcher
`./scripts/axiom` builds `.cache/cl-out/bin/axiom` via SBCL (`build.lisp`) and
requires `sbcl`, `libsqlite3`, `git`, `curl`, and `sha256sum` on Linux (zero
JVM or Quicklisp dependencies). Run the full Common Lisp test suite via
`./scripts/sbcl --script test/run-tests.lisp` or `./scripts/check`.
