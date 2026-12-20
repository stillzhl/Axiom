# 0009 — Verification Record

Status: Verified (`2026-12-20`) — all implementation gates `G1`–`G6` passed
across `ubuntu-24.04` and `macos-15` CI.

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
- Cross-platform GitHub Actions `axiom-release` dry run (`workflow_dispatch`,
  run `50582501906`, `v0.1.0-rc1`) after adding portable `mkdir` build-lock
  fallback to `scripts/axiom`:
  - `ubuntu-24.04` (`linux-x86_64`) — passed (`./scripts/check` + packaged archive + SHA-256).
  - `ubuntu-24.04-arm` (`linux-arm64`) — passed (`./scripts/check` + packaged archive + SHA-256).
  - `macos-15` (`darwin-arm64`) — passed (standalone SBCL build + `lang-spec` + Circuit Breaker `:allow`/`:deny`/`query` + SQLite `replay` + packaged archive + SHA-256).
- Spec acceptance gates in [acceptance.md](acceptance.md) — all checked;
  implementation gates `G1`–`G6` remain unchecked/pending.

## Implementation verification evidence — 2026-12-20 (`T1`–`T6`)

Implemented under the owner's `2026-12-19` autonomous swarm instruction
(`feat/0009-agent-workflow-bridges`):

- **Cold rebuild + full `./scripts/check` (Ubuntu 24.04, `SBCL 2.2.9.debian`, `libsqlite3-0`)**:
  - `rm -rf .cache/cl-test-fasl .cache/cl-fasl .cache/cl-out && ./scripts/check` -> exit `0`, zero SBCL warnings/style-warnings.
  - `CL Test Summary: 44 passed, 0 failed (1315 assertions)` (40 prior Spec `0001`–`0008` suites + 4 new Spec `0009` suites in `test/spec-0009-bridges-test.lisp`).
  - Pinned Spec `0001` `lower-v1` decision digest (`sha256:070bc167500b6b1300e3c15022b845b8b5ed2926bd9d4de3e8d70d4670ef50a2`) unchanged.
  - `spec0004-static-get-only-and-zero-socket-scans` passed with `"ingest.lisp"` in the pure-core scan list; `axexec:kernel-path-p` protects `"src/ingest.lisp"`.
  - Spec `0009` CLI `ingest` (`junit-xml`, `go-test-json`, `jsonl-facts`, `--ledger` + `replay`), `agent-gate` (`generic` and `claude-stop-hook` JSON with `directive-match-p` redaction), all 5 `scaffold` templates + `lang-spec`, `integrations/claude-code/stop-hook.sh`, `integrations/claude-code/settings.example.json`, and `action.yml` YAML validation all passed.
- **Offline `action.yml` & `stop-hook.sh` smoke tests**:
  - Verified `action.yml` Step 1 + Step 2 against a local `file://` mirror archive + `SHA256SUMS` across blank/`latest`/tampered failures and `validate`/`evaluate`/`gate` runs (`$GITHUB_OUTPUT` + `$GITHUB_STEP_SUMMARY`).
  - Verified `integrations/claude-code/stop-hook.sh` across exits `0`/`2`/`3`/`4`/`5`/missing-binary in default and `--strict-exit` modes.
- **Remote GitHub Actions CI (`axiom-check`, PR #51 runs `50585415988` & `50585419619`)**:
  - `verify` (`ubuntu-24.04`, full `./scripts/check`) — **pass** (33s / 39s).
  - `verify-macos` (`macos-15`, `./scripts/sbcl --script test/run-tests.lisp`, 44 suites / 1,315 assertions) — **pass** (17s / 22s).
- **Repository hygiene**:
  - `git diff LICENSE` — empty (MIT license preserved intact).
  - `git diff --check` — exit `0`.
  - Consumer-neutral scan across all Spec `0009` files — clean.

## Honest Limits

- No independent human review is claimed from automated execution.
- Broader milestones `M0` and `M6` remain `In progress` and are not claimed
  `Complete` or `Verified`.
