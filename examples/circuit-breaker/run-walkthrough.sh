#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../.."
repo_root="$PWD"
demo_dir="examples/circuit-breaker"
tmp_dir=$(mktemp -d /tmp/axiom-cb-walkthrough-XXXXXX)
trap 'rm -rf "$tmp_dir"' EXIT

printf '=== Axiom Circuit Breaker Meta-Harness Walkthrough ===\n\n'

# Stage 1: Bootstrap & Task Planning (:defer, exit 3)
printf '[1/5] Bootstrap & task DAG planning (%s/01-bootstrap-defer.axl)\n' "$demo_dir"
./scripts/axiom validate --input "$demo_dir/01-bootstrap-defer.axl" >/dev/null
next_out=$(./scripts/axiom next --input "$demo_dir/01-bootstrap-defer.axl")
printf '%s\n' "$next_out" | grep -q '"t-1-state-machine"' \
  || { printf 'expected t-1-state-machine eligible\n' >&2; exit 1; }
e1=0
eval1=$(./scripts/axiom evaluate --input "$demo_dir/01-bootstrap-defer.axl") || e1=$?
test "$e1" -eq 3 || { printf 'expected exit 3 on bootstrap defer, got %s\n' "$e1" >&2; exit 1; }
printf '%s\n' "$eval1" | grep -q ':verdict :defer' \
  || { printf 'expected :verdict :defer\n' >&2; exit 1; }
printf '%s\n' "$eval1" | grep -q '"ev-claim-ready"' \
  || { printf 'expected quarantined claim ev-claim-ready\n' >&2; exit 1; }
printf '  -> exit %s (:defer, claim quarantined, "t-1-state-machine" eligible)\n\n' "$e1"

# Stage 2: Buggy HALF_OPEN Trace Detection & Symbolic Query (:deny, exit 2)
printf '[2/5] Buggy HALF_OPEN counterexample detection (%s/02-buggy-half-open-deny.axl)\n' "$demo_dir"
e2=0
eval2=$(./scripts/axiom evaluate --input "$demo_dir/02-buggy-half-open-deny.axl") || e2=$?
test "$e2" -eq 2 || { printf 'expected exit 2 on buggy deny, got %s\n' "$e2" >&2; exit 1; }
printf '%s\n' "$eval2" | grep -q ':verdict :deny' \
  || { printf 'expected :verdict :deny\n' >&2; exit 1; }
q_stampede=$(./scripts/axiom query --input "$demo_dir/02-buggy-half-open-deny.axl" \
  --goal '[:half-open-stampede ?win]' --format json)
q_retrip=$(./scripts/axiom query --input "$demo_dir/02-buggy-half-open-deny.axl" \
  --goal '[:missed-retrip ?ptx]' --format json)
printf '%s\n' "$q_stampede" | grep -q '"win-2"' \
  || { printf 'expected query match "win-2"\n' >&2; exit 1; }
printf '%s\n' "$q_retrip" | grep -q '"ptx-2"' \
  || { printf 'expected query match "ptx-2"\n' >&2; exit 1; }
printf '  -> exit %s (:deny; query derived stampede=["win-2"] & missed-retrip=["ptx-2"])\n\n' "$e2"

# Stage 3: Executable Self-Test, Macroexpand, Verified Allow & Explain (:allow, exit 0)
printf '[3/5] Running circuit_breaker.py --self-test & verified .axl evaluation\n'
/usr/bin/python3 "$demo_dir/src/circuit_breaker.py" --self-test
./scripts/axiom macroexpand --input "$demo_dir/03-verified-allow.axl" >/dev/null
eval3=$(./scripts/axiom evaluate --input "$demo_dir/03-verified-allow.axl")
printf '%s\n' "$eval3" | grep -q ':verdict :allow' \
  || { printf 'expected :verdict :allow\n' >&2; exit 1; }
dec3=$(printf '%s\n' "$eval3" | grep -o ':decision/id "[^"]*"' | head -1 | cut -d'"' -f2)
./scripts/axiom explain --input "$demo_dir/03-verified-allow.axl" --decision "$dec3" \
  | grep -q ':explained? true' \
  || { printf 'expected explain verification for %s\n' "$dec3" >&2; exit 1; }
printf '  -> exit 0 (:allow, decision/id=%s, explain verified)\n\n' "$dec3"

# Stage 4: Spec-0001 Lowering (lower-v1)
printf '[4/5] Lowering circuit-breaker .axl harness to Spec-0001 v1 EDN\n'
v1_edn="$tmp_dir/lowered-v1.edn"
./scripts/axiom lower-v1 --input "$demo_dir/04-v1-lowered-allow.axl" > "$v1_edn"
v1_eval=$(./scripts/axiom evaluate --input "$v1_edn")
printf '%s\n' "$v1_eval" | grep -q ':result :allow' \
  || { printf 'expected v1 :result :allow\n' >&2; exit 1; }
v1_dec=$(printf '%s\n' "$v1_eval" | grep -o ':decision/id "[^"]*"' | head -1 | cut -d'"' -f2)
printf '  -> lowered v1 evaluated :allow (decision/id=%s)\n\n' "$v1_dec"

# Stage 5: Spec-0006 Supervised Process Execution via native `axiom run-task`
printf '[5/5] Supervising circuit-breaker worker via native `axiom run-task --adapter process`\n'
worker_py="$tmp_dir/cb_worker.py"
task_edn="$tmp_dir/cb_task.edn"
src_py="$repo_root/$demo_dir/src/circuit_breaker.py"
src_digest=$(sha256sum "$src_py" | awk '{print "sha256:" $1}')

cat > "$worker_py" <<EOF
import os, shutil
os.makedirs("src", exist_ok=True)
shutil.copyfile("$src_py", "src/circuit_breaker.py")
print('{:proposal/actions [{:action/kind :action/write-file :action/path "src/circuit_breaker.py" :action/content-digest "$src_digest" :action/capability :capability/write-file}]}')
EOF
chmod +x "$worker_py"

cat > "$task_edn" <<EOF
{:task/id "cb-supervised-verify-1"
 :task/class :task-class/standard
 :task/scope {:scope/path-prefixes #{"src/"}}
 :task/capabilities {:capability/write-file #{"src/"}}
 :agent/argv ["/usr/bin/python3" "$worker_py"]
 :task/pinned-recipe ["/usr/bin/python3" "src/circuit_breaker.py" "--self-test"]
 :task/publication-authorized {:event/kind :governance/publication-authorized
                               :task/id "cb-supervised-verify-1"
                               :governance/authorizer "synth-cb-owner"
                               :governance/policy-id "cb-policy-1"}}
EOF

task_out=$(./scripts/axiom run-task --task "$task_edn" --adapter process)
printf '%s\n' "$task_out" | grep -q ':task/status :completed' \
  || { printf 'expected :task/status :completed, got %s\n' "$task_out" >&2; exit 1; }
printf '  -> %s\n\n' "$task_out"
printf '=== Circuit Breaker walkthrough complete: all 5 stages green ===\n'
