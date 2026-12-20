# 0009 — Design: Developer & Agent Workflow Bridges

Status: Accepted (`2026-12-20`) — design recorded prior to implementation.
See [requirements.md](requirements.md), [tasks.md](tasks.md), and
[acceptance.md](acceptance.md).

## Architecture & Pure-Core Package Boundaries

Spec `0009` strictly preserves Axiom's split between the pure deterministic
core (`:cl` only; zero I/O, FFI, sockets, subprocesses, or host `eval`) and
explicit side-effecting adapters/CLI orchestration:

| Module / Path | Package / Role | Boundary | Responsibility |
| --- | --- | --- | --- |
| `src/ingest.lisp` *(new)* | `axiom.ingest` (`:axing`) | **Pure core (`:cl` only)** | Bounded deterministic parsers for JUnit XML, Go `test -json`, and JSONL trace facts producing Canonical v1 events |
| `src/harness.lisp` *(extend)* | `axiom.harness` (`:axh`) | **Pure core (`:cl` only)** | Add `state-machine`, `api-authz`, and `db-migration` templates in `scaffold-template`; export template catalog in `lang-spec-value`; pure `project-agent-gate` helper |
| `src/packages.lisp` *(extend)* | — | **Pure core metadata** | Declare `#:axiom.ingest` package and exports |
| `src/execute.lisp` *(review)* | `axiom.execute` (`:axexec`) | **Pure core (`:cl` only)** | Add `"src/ingest.lisp"` to `+kernel-paths+` so standard tasks cannot weaken evidence ingestion boundaries |
| `src/cli.lisp` *(extend)* | `axiom.cli` (`:axcli`) | **Explicit CLI adapter** | Bounded file reads (`+max-ingest-bytes+`), `sha256-bytes` artifact digesting, optional SQLite ledger append (`--ledger`), and `ingest` / `agent-gate` subcommand dispatch |
| `test/spec-0004-github-test.lisp` *(extend)* | `axiom.test` | **Static purity test** | Include `"ingest.lisp"` in `spec0004-static-get-only-and-zero-socket-scans` pure-core forbidden-primitive scan |
| `test/spec-0009-bridges-test.lisp` *(new)* | `axiom.test` | **Test suite** | Unit, adversarial parser, `agent-gate`, and scaffold-template validation tests |
| `integrations/` *(new)* | Consumer templates | **Docs / templates** | Copyable `claude-code` `Stop` hook + `SKILL.md` and portable `agent-skill/SKILL.md` |
| `action.yml` *(new)* | GitHub Action | **Composite workflow** | Checksum-verified binary download, `validate`/`evaluate`/`gate` execution, Markdown `$GITHUB_STEP_SUMMARY` |

`build.lisp` and `test/test-helper.lisp` will compile `src/ingest.lisp`
immediately after `src/harness.lisp` (before adapters), keeping zero external
Lisp or Quicklisp dependencies.

## R1 Design — Pure Ingestors (`axiom.ingest`)

### Bounds & Input Safety

- `+max-ingest-bytes+ = 4194304` (4 MiB) enforced in `src/cli.lisp` before
  decoding UTF-8 via `axiom.reader:decode-strict-utf8!`.
- Every ingestor function takes `(raw-text raw-digest raw-size-bytes opts)`
  where `raw-digest` is computed by `axiom.canonical:sha256-bytes` over the
  exact raw file octets in `src/cli.lisp`, keeping `src/ingest.lisp` 100% pure.
- Trust mark is hardcoded to `:trust/local-diagnostic` and cannot be overridden
  by caller flags or input payloads.

### Canonical v1 Output Shapes

1. **`ingest-junit-xml` -> `:evidence-recorded` event**:
   - Deterministic hand-written XML tokenizer/parser (no host XML C library, no
     external entity resolver).
   - Fail-closed rejection (`:invalid`, exit `4`) on any `<!DOCTYPE`,
     `<!ENTITY`, unclosed tags, malformed attributes, or invalid numeric counts.
   - Extracts `<testsuite>` / `<testsuites>` totals (`tests`, `failures`,
     `errors`, `skipped`) and failing testcase names/messages (bounded to 50
     counterexample entries, each message capped at 512 chars).
   - Non-vacuity rule: if total executed non-skipped testcases is `0` (or
     `<testsuite tests="0">`), sets `:passed? false`, `:result :inconclusive`,
     and `:reason :empty-test-suite`.
   - Canonical event shape:
     ```edn
     {:id "ev-ingest-<sha256-prefix-16>"
      :type :evidence-recorded
      :trust :trust/local-diagnostic
      :payload {:obligation "<obligation-id>"
                :producer "<producer-or-axiom-ingest-junit>"
                :observed-at <epoch-seconds>
                :fresh? true
                :complete? true
                :passed? <true|false>
                :result <:passed|:failed|:inconclusive>
                :reason <:verified-evidence|:evidence-failed|:empty-test-suite>
                :contract-digest "<optional-digest-or-auto>"
                :artifact/digest "sha256:<64-hex>"
                :artifact/size-bytes <int>
                :artifact/media-type "application/xml"
                :ingest/kind :junit-xml
                :summary {:tests <int> :failures <int> :errors <int> :skipped <int>}
                :counterexamples [...]}}
     ```

2. **`ingest-go-test-json` -> `:evidence-recorded` event**:
   - Splits input on `\n` (ignoring trailing empty line), parses each line with
     `axiom.canonical:json-parse` (rejecting malformed lines with `:invalid`,
     exit `4`).
   - Tracks per-package and per-test events (`"Action"`, `"Package"`,
     `"Test"`).
   - Completeness check: every observed `"Package"` must receive a terminal
     package-level event (`"Action"` in `{"pass", "fail", "skip"}` with no
     `"Test"` key). If any package lacks a terminal event (truncated stream) or
     zero packages/tests ran, emits `:complete? false`, `:passed? false`,
     `:result :inconclusive`, and `:reason :incomplete-test-stream` (or
     `:empty-test-suite`).
   - Failing tests populate bounded `:counterexamples` (`package/test` entries)
     and set `:passed? false`, `:result :failed`.
   - Emits the same Canonical v1 `:evidence-recorded` envelope shape as
     `ingest-junit-xml` with `:ingest/kind :go-test-json` and
     `:artifact/media-type "application/x-ndjson"`.

3. **`ingest-jsonl-facts` -> `:observation-recorded` event**:
   - Parses each non-empty line with `axiom.canonical:json-parse`.
   - Accepts either a JSON array tuple `["pred", arg1, ...]` (predicate string
     converted to keyword `:pred`, remaining scalar JSON strings/ints/bools
     preserved as Canonical v1 values) or a closed JSON object
     `{"atom": [...], "complete": true|false}`. Rejects floats, nested objects,
     empty tuples, or unknown keys (`:invalid`, exit `4`).
   - Enforces a maximum fact count (`+max-ingest-facts+ = 10000`) to stay
     within bounded Datalog evaluation limits.
   - Canonical event shape:
     ```edn
     {:id "ev-obs-<sha256-prefix-16>"
      :type :observation-recorded
      :trust :trust/local-diagnostic
      :payload {:kind :<observation-kind>
                :producer "<producer-or-axiom-ingest-jsonl>"
                :observed-at <epoch-seconds>
                :complete? <true|false>
                :artifact/digest "sha256:<64-hex>"
                :artifact/size-bytes <int>
                :artifact/media-type "application/x-ndjson"
                :ingest/kind :jsonl-facts
                :facts [[<kw-pred> <arg> ...] ...]}}
     ```

## R2 Design — `axiom agent-gate` Wire Contract

`axiom agent-gate` evaluates the input once through the pure v1 or v2
evaluator and projects a bounded summary (default `--max-items 20`). Any
untrusted string field (e.g., quarantined claim text or external counterexample
descriptor) matching `axiom.execute:prompt-escape-p` is redacted to
`"[redacted:prompt-escape]"` and counted under `:redacted-strings`.

### `--protocol generic` (EDN or JSON)

```json
{
  "protocol": "generic",
  "verdict": "deny",
  "exit-code": 2,
  "decision/id": "sha256:...",
  "blocking-obligations": [
    {"id": "ob-single-flight-probe", "kind": "trace-invariant", "truth": "violated", "reason": "invariant-violated"}
  ],
  "counterexamples": [
    {"source": "single-flight-probe", "goal": ["half-open-stampede", "win-2"]}
  ],
  "missing-observations": [],
  "next-tasks": ["t-2-half-open-guard"],
  "quarantined-claims": 1,
  "redacted-strings": 0,
  "limitations": ["unauthenticated-inputs", "test-evidence-is-not-proof", "no-execution-authorization"]
}
```

### `--protocol claude-stop-hook --format json`

Maps Axiom's deterministic exit contract directly to Claude Code's `Stop` hook
schema while preserving Axiom exit codes (`0` allow, `2` deny, `3` defer, `4`
invalid, `5` operational):

- **On `:allow` (exit `0`)**:
  ```json
  {
    "decision": "approve",
    "reason": "Axiom gate allowed (decision/id=sha256:...)",
    "axiom": {
      "verdict": "allow",
      "decision/id": "sha256:...",
      "quarantined-claims": 0
    }
  }
  ```
- **On `:deny` (exit `2`) or `:defer` (exit `3`)**:
  ```json
  {
    "decision": "block",
    "reason": "Axiom gate deny (exit 2): 2 violated invariants [single-flight-probe, retrip-on-probe-fail]; run `axiom query` to inspect derivation proofs.",
    "axiom": {
      "verdict": "deny",
      "decision/id": "sha256:...",
      "blocking-obligations": [...],
      "counterexamples": [...],
      "missing-observations": [...],
      "next-tasks": [...],
      "quarantined-claims": 1
    }
  }
  ```
- **On invalid input (exit `4`) or operational error (exit `5`)**:
  Fails closed with standard error JSON and non-zero exit (`4` / `5`); hook
  wrappers must never treat exit `4`/`5` as approval.

## R3 Design — Root Composite GitHub Action (`action.yml`)

### Inputs

| Input | Required | Default | Description |
| --- | --- | --- | --- |
| `version` | yes | — | Exact Axiom release tag (e.g. `v0.1.0`; never floating `latest` by default) |
| `command` | no | `evaluate` | Subcommand to run: `validate`, `evaluate`, or `gate` |
| `input` | conditional | `""` | Path to `.axl` or `.edn` module (required for `validate` / `evaluate`) |
| `repo` | conditional | `${{ github.repository }}` | `OWNER/NAME` slug (used for `gate`) |
| `pr` | conditional | `""` | Pull request number (required for `gate`) |
| `policy` | no | `""` | Optional pinned `sha256:...` policy digest for `gate` |
| `format` | no | `json` | Output format (`json` or `edn`) |
| `sha256sums-url` | no | `""` | Optional override base URL for offline/mirror testing |

### Outputs

- `verdict`: `allow`, `deny`, `defer`, `valid`, or `error`
- `decision-id`: Deterministic `sha256:...` decision digest (when emitted)
- `exit-code`: Raw Axiom process exit code (`0`, `2`, `3`, `4`, or `5`)

### Execution Flow

1. Invoke `scripts/install.sh --version "$INPUT_VERSION" --install-dir "$RUNNER_TEMP/axiom-bin"` so the exact release tarball is SHA-256 verified against `SHA256SUMS` before execution.
2. Execute `"$RUNNER_TEMP/axiom-bin/axiom" ... --format "$INPUT_FORMAT"` capturing stdout and exact exit code without masking failures.
3. Parse key verdict fields via `jq` (when `json`) and append a deterministic Markdown table (verdict, `decision/id`, missing observations, quarantined claims, violated invariants) to `$GITHUB_STEP_SUMMARY`.
4. Set `verdict`, `decision-id`, and `exit-code` in `$GITHUB_OUTPUT`, then exit with Axiom's original exit code so `2`/`3`/`4`/`5` fail the check fail-closed.

## R4 Design — 2027 `.axl` Scaffold Templates

Extend `axiom.harness:scaffold-template` with:
- `"state-machine"`: declares `:sm/transition-trace`, illegal-transition rule
  `[:illegal-transition ?tx ?from ?to]`, `:forall` invariant
  `valid-transitions-only`, simulation obligation (`:min-seeds 100`), and
  2-cell `deffault-matrix` (`:timeout`, `:duplicate-delivery`).
- `"api-authz"`: declares `:authz/access-trace`, cross-tenant access rule
  `[:tenant-leak ?req ?actor-tenant ?resource-tenant]`, `:forall` invariant
  `strict-tenant-isolation`, and property-test obligation (`:min-seeds 100`).
- `"db-migration"`: declares `:db/migration-trace`, unguarded destructive-op
  rule `[:unsafe-ddl ?step ?op]`, rollback rehearsal `:horn-goal`
  `[:rollback-verified "mig-1"]`, and `:test-suite` obligation.

Update `axiom.harness:lang-spec-value` to include a `"scaffold-templates"`
vector listing all 5 template names and one-line descriptions.

## R5 Design — Cross-Platform POSIX Probe Portability

- On macOS (`macos-15`), `/usr/bin/true` and `/usr/bin/false` exist while
  `/bin/true` and `/bin/false` do not (whereas Ubuntu 24.04 provides both
  `/bin/*` and `/usr/bin/*` via usr-merge).
- Update `resources/axiom/run-registry.edn` and `test/spec-0003-observations-test.lisp`
  to use `/usr/bin/true` and `/usr/bin/false` (keeping `/bin/sleep`,
  `/bin/echo`, and `/usr/bin/seq`, all present on both Ubuntu 24.04 and macOS 15).
- Verify all Spec `0001`–`0008` Canonical v1 decision digests remain identical
  and add a `macos-15` job running `./scripts/sbcl --script test/run-tests.lisp`
  to `.github/workflows/ci.yml`.
