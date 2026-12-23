# 0011 — Design

A copyable adapter snapshots two regular files (maximum 4 MiB each) in a
private temporary directory. Run Axiom's JUnit ingestor on each snapshot
first for its UTF-8, XML declaration and structure checks, raw digest and
local diagnostic evidence. Use the same bytes for Python's XML reader to
recover the identities missing from the aggregate summaries. Accept a narrow
pytest xunit2 profile with unique identities and consistent totals.
Reject ambiguous outcomes. Compare tuples exactly, including parameter IDs.

Use the Spec 0010 pattern of inserting Axiom-produced EDN events into a
temporary module. Only these events and integer counts enter the fixed
policy. Two test-suite obligations check the reports. A rule requires a
positive baseline pass count equal to the number of those same cases that
still pass. Axiom's agent-gate makes the decision. Validate the JSON verdict
against the process exit and expose a small summary. Keep failure messages,
captured streams and test names out of the agent JSON. Limit and escape
identifiers in the human diagnostic.

No implicit ledger reads, shell interpolation, or automatic baseline updates.
Preserve exits 0 (allow), 2 (deny), 3 (defer), 4 (invalid) and 5 (operational).
