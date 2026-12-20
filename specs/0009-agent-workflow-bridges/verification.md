# 0009 — Verification Record

Status: Accepted (`2026-12-20`) — spec-acceptance baseline verified;
implementation gates `G1`–`G6` remain pending.

## Spec acceptance evidence — 2026-12-20

This slice authored Spec `0009` (`specs/0009-agent-workflow-bridges/`) to
`Accepted`, alongside Phase 1 documentation polish (`README.md`,
`docs/roadmap.md`, `CONTRIBUTING.md`, `.gitattributes`, `CHANGELOG.md`) and
release/installer tooling (`.github/workflows/release.yml`,
`scripts/install.sh`, portable locale fallback in `scripts/sbcl`). No files
under `src/`, `test/`, `stdlib/`, `build.lisp`, or
`resources/axiom/run-registry.edn` were modified.

Observed verification results (Ubuntu 24.04, `SBCL 2.2.9.debian`,
`libsqlite3-0`):

- `./scripts/check` — exit `0` (zero Clojure/Java artifacts, `CL Test Summary: 40 passed, 0 failed (1016 assertions)`, and all Spec `0001`–`0008` CLI, SQLite ledger, Git/GitHub/Gate fixture, `.axl` meta-harness, and 5-stage Circuit Breaker walkthrough gates green).
- `./scripts/sbcl --script test/run-tests.lisp` — `CL Test Summary: 40 passed, 0 failed (1016 assertions)`.
- `./examples/circuit-breaker/run-walkthrough.sh` — all 5 stages green.
- `bash -n scripts/sbcl` and `sh -n scripts/install.sh` — exit `0`.
- Offline `scripts/install.sh` test against packaged `.cache/cl-out/bin/axiom`
  tarball:
  - Positive install -> verified SHA-256, installed binary, ran
    `axiom evaluate --input examples/circuit-breaker/03-verified-allow.axl` ->
    exit `0` (`:verdict :allow`).
  - Negative tampered `SHA256SUMS` -> rejected fail-closed (exit `1`), binary
    not installed.
- `.github/workflows/release.yml` YAML validation — valid.
- `git diff LICENSE` — empty (MIT license preserved intact).
- `git diff --check` — exit `0`.
- Spec acceptance gates in [acceptance.md](acceptance.md) — all checked;
  implementation gates `G1`–`G6` remain unchecked/pending.

## Honest Limits

- Spec `0009` implementation (`T1`–`T6`) has not begun; no `G1`–`G6` gate is
  claimed satisfied.
- Cross-platform GitHub Actions runners (`linux-arm64`, `darwin-arm64`) in
  `.github/workflows/release.yml` have not yet executed remotely; they will be
  verified upon pushing/tagging on GitHub Actions.
- Broader milestones `M0` and `M6` remain `In progress` and are not claimed
  `Complete` or `Verified`.
