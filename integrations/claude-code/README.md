# Claude Code `Stop` Hook Integration

Wire Claude Code's `Stop` hook to Axiom's deterministic `agent-gate` so a coding
agent cannot declare a task finished while obligations are violated (`:deny`) or
required observations are missing (`:defer`).

## 60-Second Setup

1. **Install or build `axiom`**:
   - Prebuilt binary: `curl -fsSL https://raw.githubusercontent.com/stillzhl/Axiom/main/scripts/install.sh | sh`
   - Or from an Axiom source checkout: `./scripts/axiom lang-spec --format json`
2. **Scaffold a `.axl` verification harness in your project root**:
   ```sh
   axiom scaffold --template state-machine --project-id synth-project > axiom.axl
   axiom validate --input axiom.axl --format json
   ```
3. **Copy `settings.example.json` into `.claude/settings.json`** (and copy
   `stop-hook.sh` into your repository if you are configuring a separate
   consumer repository):
   ```json
   {
     "hooks": {
       "Stop": [
         {
           "hooks": [
             {
               "type": "command",
               "command": "./integrations/claude-code/stop-hook.sh"
             }
           ]
         }
       ]
     }
   }
   ```
4. **Configure optional environment variables**:
   - `AXIOM_HARNESS`: path to your `.axl` or `.edn` harness (default: `axiom.axl`).
   - `AXIOM_BIN`: explicit path or binary name for `axiom` (default: `axiom` on `PATH`, falling back to `./scripts/axiom` when unset).

## Smoke Test Locally

Test the hook directly against the synthetic Circuit Breaker walkthrough:

```sh
# Missing observations + quarantined claim -> JSON {"decision":"block",...}
AXIOM_HARNESS=examples/circuit-breaker/01-bootstrap-defer.axl \
  ./integrations/claude-code/stop-hook.sh

# Violated invariants -> JSON {"decision":"block",...} (exit 2 with --strict-exit)
AXIOM_HARNESS=examples/circuit-breaker/02-buggy-half-open-deny.axl \
  ./integrations/claude-code/stop-hook.sh --strict-exit

# Verified allow -> JSON {"decision":"approve",...} (exit 0)
AXIOM_HARNESS=examples/circuit-breaker/03-verified-allow.axl \
  ./integrations/claude-code/stop-hook.sh --strict-exit
```

## Fail-Closed Hook Contract

| Axiom `agent-gate` Exit | Meaning | Hook Stdout | Default Exit | `--strict-exit` |
| --- | --- | --- | --- | --- |
| `0` | `:allow` | `{"decision":"approve",...}` | `0` | `0` |
| `2` | `:deny` (violated invariant/obligation) | `{"decision":"block",...}` | `0` | `2` |
| `3` | `:defer` (missing/incomplete observation) | `{"decision":"block",...}` | `0` | `3` |
| `4` / `5` / missing binary | Invalid harness or operational error | Fail-closed `{"decision":"block","reason":"Axiom verification gate failed closed ..."}` | `2` | Raw code (`4` / `5`) |

Per Claude Code's `Stop` hook JSON protocol, returning exit `0` with
`{"decision":"block","reason":"..."}` prevents stopping and feeds the bounded
reason back to the model. Invalid inputs (`4`), operational errors (`5`), or a
missing binary never silently approve; they emit a fail-closed block payload and
exit `2`.

## Why `:claim-asserted` Never Bypasses Verification

- **Claim quarantine**: Any `:claim-asserted` event written by an agent is kept
  in `:quarantined-claims` for auditability and *never* discharges test,
  simulation, property, fault-matrix, or trace-invariant obligations.
- **Open-world $K_3$ non-vacuity**: Missing `:required-observations` evaluate to
  `:unknown` (`:defer`, exit `3`), never vacuously `:allow`.
- **Prompt-escape redaction**: Untrusted strings matching Axiom's
  `prompt-escape-p` detector are redacted to `"[redacted:prompt-escape]"` before
  hook output is returned to the coding agent.

Pair this hook with the portable coding-agent workflow instructions in
[`../agent-skill/SKILL.md`](../agent-skill/SKILL.md). Keep project-specific
harnesses, policies, and evidence in your consumer repository rather than inside
Axiom.
