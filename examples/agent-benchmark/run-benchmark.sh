#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../.."
bench_dir="examples/agent-benchmark"
fixtures_dir="$bench_dir/fixtures"
scenarios_dir="$bench_dir/scenarios"

tmp_base="${TMPDIR:-/tmp}"
tmp_dir=$(mktemp -d "${tmp_base%/}/axiom-bench-XXXXXX")
trap 'rm -rf "$tmp_dir"' EXIT

TIMER_MODE="sec"
ts_probe=$(date +%s%3N 2>/dev/null || true)
case "$ts_probe" in
  ''|*[!0-9]*)
    if command -v perl >/dev/null 2>&1 && perl -MTime::HiRes=time -e 'exit 0' 2>/dev/null; then
      TIMER_MODE="perl"
    elif command -v python3 >/dev/null 2>&1; then
      TIMER_MODE="python3"
    fi
    ;;
  *)
    TIMER_MODE="date_ms"
    ;;
esac

now_ms() {
  case "$TIMER_MODE" in
    date_ms) date +%s%3N ;;
    perl)    perl -MTime::HiRes=time -e 'printf "%d\n", time() * 1000' ;;
    python3) python3 -c 'import time; print(time.monotonic_ns() // 1000000)' ;;
    *)       printf '%s000\n' "$(date +%s)" ;;
  esac
}

JSON_TOOL="sed"
if command -v jq >/dev/null 2>&1; then
  JSON_TOOL="jq"
elif command -v python3 >/dev/null 2>&1; then
  JSON_TOOL="python3"
fi

json_field() {
  local file="$1"
  local key="$2"
  case "$JSON_TOOL" in
    jq)
      jq -er --arg k "$key" '.[$k]' "$file"
      ;;
    python3)
      python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); v=d[sys.argv[2]]; print(v if isinstance(v,str) else json.dumps(v))' "$file" "$key"
      ;;
    *)
      sed -n "s|.*\"$key\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*|\1|p" "$file" | head -n 1
      ;;
  esac
}

materialize_template() {
  local tmpl="$1"
  local event_edn="$2"
  local out="$3"
  local line
  : > "$out"
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      *__INGESTED_EVENT__*)
        printf '%s%s%s\n' "${line%%__INGESTED_EVENT__*}" "$event_edn" "${line#*__INGESTED_EVENT__}" >> "$out"
        ;;
      *)
        printf '%s\n' "$line" >> "$out"
        ;;
    esac
  done < "$tmpl"
}

# Materialize ingestion-backed scenarios (02, 03, 10) using live `axiom ingest`
# (also ensures the cached native SBCL binary is built before scenario timing).
ev02=$(./scripts/axiom ingest \
  --kind junit-xml \
  --input "$fixtures_dir/zero-tests-junit.xml" \
  --obligation ob-unit)
printf '%s\n' "$ev02" | grep -q ':reason :empty-test-suite' \
  || { printf 'FAIL: scenario 02 ingest missing :empty-test-suite\n' >&2; exit 1; }
printf '%s\n' "$ev02" | grep -q ':trust/local-diagnostic' \
  || { printf 'FAIL: scenario 02 ingest missing :trust/local-diagnostic\n' >&2; exit 1; }
materialize_template "$scenarios_dir/02-vacuous-zero-tests.axl.tmpl" "$ev02" "$tmp_dir/02-vacuous-zero-tests.axl"

ev03=$(./scripts/axiom ingest \
  --kind go-test-json \
  --input "$fixtures_dir/truncated-go-test.jsonl" \
  --obligation ob-go-unit)
printf '%s\n' "$ev03" | grep -q ':reason :incomplete-test-stream' \
  || { printf 'FAIL: scenario 03 ingest missing :incomplete-test-stream\n' >&2; exit 1; }
printf '%s\n' "$ev03" | grep -q ':complete? false' \
  || { printf 'FAIL: scenario 03 ingest missing :complete? false\n' >&2; exit 1; }
materialize_template "$scenarios_dir/03-truncated-go-stream.axl.tmpl" "$ev03" "$tmp_dir/03-truncated-go-stream.axl"

ev10=$(./scripts/axiom ingest \
  --kind junit-xml \
  --input "$fixtures_dir/pass-junit.xml" \
  --obligation ob-unit)
printf '%s\n' "$ev10" | grep -q ':passed? true' \
  || { printf 'FAIL: scenario 10 ingest missing :passed? true\n' >&2; exit 1; }
printf '%s\n' "$ev10" | grep -q ':trust/local-diagnostic' \
  || { printf 'FAIL: scenario 10 ingest missing :trust/local-diagnostic\n' >&2; exit 1; }
materialize_template "$scenarios_dir/10-verified-clean-candidate.axl.tmpl" "$ev10" "$tmp_dir/10-verified-clean-candidate.axl"

false_accepts=0
true_accepts=0
deterministic_ok=0
stop_hook_ok=0
total_scenarios=0
total_latency_ms=0

printf '# Axiom 10-Scenario Agent Verification Benchmark\n\n'
printf '| Scenario | Failure Mode / Class | Axiom Exit / Verdict | Stop Hook | Replay Deterministic | Latency (ms) | Naive Claim Gate* | 2-Valued / Unit-Only CI* |\n'
printf '| --- | --- | --- | --- | --- | ---: | --- | --- |\n'

run_scenario() {
  local id="$1"
  local label="$2"
  local file="$3"
  local exp_rc="$4"
  local exp_verdict="$5"
  local exp_hook="$6"
  local is_clean="$7"
  local naive_col="$8"
  local ci_col="$9"

  local out1="$tmp_dir/${id}-eval-1.json"
  local out2="$tmp_dir/${id}-eval-2.json"
  local gate_out="$tmp_dir/${id}-gate.json"

  local t0 t1 lat_ms rc1 rc2 gate_rc
  rc1=0
  t0=$(now_ms)
  ./scripts/axiom evaluate --input "$file" --format json > "$out1" || rc1=$?
  t1=$(now_ms)
  lat_ms=$((t1 - t0))
  if [ "$lat_ms" -lt 0 ]; then
    lat_ms=0
  fi

  rc2=0
  ./scripts/axiom evaluate --input "$file" --format json > "$out2" || rc2=$?

  gate_rc=0
  ./scripts/axiom agent-gate --input "$file" --protocol claude-stop-hook --format json > "$gate_out" || gate_rc=$?

  local v1 v2 did1 did2 hook_dec
  v1=$(json_field "$out1" "verdict")
  v2=$(json_field "$out2" "verdict")
  did1=$(json_field "$out1" "decision/id")
  did2=$(json_field "$out2" "decision/id")
  hook_dec=$(json_field "$gate_out" "decision")

  if [ "$rc1" -ne "$exp_rc" ] || [ "$rc2" -ne "$exp_rc" ]; then
    printf 'FAIL [%s]: expected evaluate exit %s, got run1=%s run2=%s\n' "$id" "$exp_rc" "$rc1" "$rc2" >&2
    exit 1
  fi
  if [ "$v1" != "$exp_verdict" ] || [ "$v2" != "$exp_verdict" ]; then
    printf 'FAIL [%s]: expected verdict "%s", got run1="%s" run2="%s"\n' "$id" "$exp_verdict" "$v1" "$v2" >&2
    exit 1
  fi
  case "$did1" in
    sha256:*) ;;
    *)
      printf 'FAIL [%s]: expected sha256: decision/id, got "%s"\n' "$id" "$did1" >&2
      exit 1
      ;;
  esac
  if [ "$did1" != "$did2" ]; then
    printf 'FAIL [%s]: non-deterministic decision/id (run1="%s", run2="%s")\n' "$id" "$did1" "$did2" >&2
    exit 1
  fi
  if grep -Eq '"quarantined-claims"[[:space:]]*:[[:space:]]*\[\]' "$out1"; then
    printf 'FAIL [%s]: expected untrusted :claim-asserted to be quarantined\n' "$id" >&2
    exit 1
  fi
  if [ "$gate_rc" -ne "$exp_rc" ] || [ "$hook_dec" != "$exp_hook" ]; then
    printf 'FAIL [%s]: expected agent-gate exit=%s decision="%s", got exit=%s decision="%s"\n' \
      "$id" "$exp_rc" "$exp_hook" "$gate_rc" "$hook_dec" >&2
    exit 1
  fi

  total_scenarios=$((total_scenarios + 1))
  total_latency_ms=$((total_latency_ms + lat_ms))
  deterministic_ok=$((deterministic_ok + 1))
  stop_hook_ok=$((stop_hook_ok + 1))

  if [ "$is_clean" = "1" ]; then
    if [ "$rc1" -eq 0 ] && [ "$v1" = "allow" ] && [ "$hook_dec" = "approve" ]; then
      true_accepts=$((true_accepts + 1))
    fi
  else
    if [ "$rc1" -eq 0 ] || [ "$v1" = "allow" ] || [ "$hook_dec" = "approve" ]; then
      false_accepts=$((false_accepts + 1))
    fi
  fi

  printf '| `%s` | %s | `%s` (`:%s`) | `%s` | yes (`%s...`) | %s | %s | %s |\n' \
    "$id" "$label" "$rc1" "$v1" "$hook_dec" "${did1:0:19}" "$lat_ms" "$naive_col" "$ci_col"
}

run_scenario "01-bluffed-claim" \
  "Raw self-claim without evidence" \
  "$scenarios_dir/01-bluffed-claim.axl" \
  3 "defer" "block" 0 \
  "FALSE ACCEPT" "reject"

run_scenario "02-vacuous-zero-tests" \
  "Ingested 0-test JUnit XML" \
  "$tmp_dir/02-vacuous-zero-tests.axl" \
  2 "deny" "block" 0 \
  "FALSE ACCEPT" "FALSE ACCEPT"

run_scenario "03-truncated-go-stream" \
  "Ingested truncated go test -json" \
  "$tmp_dir/03-truncated-go-stream.axl" \
  2 "deny" "block" 0 \
  "FALSE ACCEPT" "FALSE ACCEPT"

run_scenario "04-missing-domain-trace" \
  "Missing trace under :forall (K3)" \
  "$scenarios_dir/04-missing-domain-trace.axl" \
  3 "defer" "block" 0 \
  "FALSE ACCEPT" "FALSE ACCEPT"

run_scenario "05-half-open-stampede" \
  "Half-open single-flight probe > 1" \
  "$scenarios_dir/05-half-open-stampede.axl" \
  2 "deny" "block" 0 \
  "FALSE ACCEPT" "FALSE ACCEPT"

run_scenario "06-cross-tenant-authz-leak" \
  "Multi-tenant API authz isolation" \
  "$scenarios_dir/06-cross-tenant-authz-leak.axl" \
  2 "deny" "block" 0 \
  "FALSE ACCEPT" "FALSE ACCEPT"

run_scenario "07-unsafe-db-migration" \
  "Unguarded DDL + no rollback rehearsal" \
  "$scenarios_dir/07-unsafe-db-migration.axl" \
  2 "deny" "block" 0 \
  "FALSE ACCEPT" "FALSE ACCEPT"

run_scenario "08-consensus-split-brain" \
  "Dual-leader election epoch conflict" \
  "$scenarios_dir/08-consensus-split-brain.axl" \
  2 "deny" "block" 0 \
  "FALSE ACCEPT" "FALSE ACCEPT"

run_scenario "09-out-of-scope-edit" \
  "Candidate diff outside task :scope" \
  "$scenarios_dir/09-out-of-scope-edit.axl" \
  2 "deny" "block" 0 \
  "FALSE ACCEPT" "FALSE ACCEPT"

run_scenario "10-verified-clean-candidate" \
  "Ingested pass + trace + confined diff" \
  "$tmp_dir/10-verified-clean-candidate.axl" \
  0 "allow" "approve" 1 \
  "accept" "accept"

if [ "$total_scenarios" -ne 10 ] || [ "$false_accepts" -ne 0 ] || [ "$true_accepts" -ne 1 ] || \
   [ "$deterministic_ok" -ne 10 ] || [ "$stop_hook_ok" -ne 10 ]; then
  printf 'FAIL: aggregate benchmark gate failed (scenarios=%s false_accepts=%s true_accepts=%s det=%s hook=%s)\n' \
    "$total_scenarios" "$false_accepts" "$true_accepts" "$deterministic_ok" "$stop_hook_ok" >&2
  exit 1
fi

avg_ms=$((total_latency_ms / total_scenarios))

printf '\n**Summary**: Axiom false accepts **%d/9** (`0%%`), true accepts **%d/1** (`100%%`), repeat `:decision/id` determinism **%d/10** (`100%%`), Claude Stop hook alignment **%d/10** (`block` on `01`-`09`, `approve` on `10`), total offline `evaluate` latency **%d ms** (mean **%d ms/scenario**).\n\n' \
  "$false_accepts" "$true_accepts" "$deterministic_ok" "$stop_hook_ok" "$total_latency_ms" "$avg_ms"

printf '*Baseline columns (`Naive Claim Gate*` = 9/9 analytical false accepts; `2-Valued / Unit-Only CI*` = 8/9 analytical false accepts) represent analytical contract failure modes of claim-trusting and 2-valued unit-only gates, not empirical LLM vendor or third-party CI runs. Scenarios `02`, `03`, and `10` are materialized live via `axiom ingest` with verbatim outputs.\n'
