#!/usr/bin/env sh
set -eu
cd "$(dirname "$0")/../.."
if [ -z "${AXIOM_BIN:-}" ] && ! command -v axiom >/dev/null 2>&1; then
  export AXIOM_BIN="$PWD/scripts/axiom"
fi
tmp=$(mktemp -d "${TMPDIR:-/tmp}/axiom-pytest-XXXXXX")
trap 'rm -rf "$tmp"' EXIT

report() {
  python3 -B -m pytest -q -p no:cacheprovider examples/pytest-retention/test_access.py \
    --junitxml="$tmp/$1.xml" -k "$2"
}

printf 'Baseline and candidate each run two tests. Only the baseline checks tenant isolation.\n'
report baseline 'not public_document'
report candidate 'not cross_tenant'
status=0
python3 -I integrations/pytest/guard.py "$tmp/baseline.xml" "$tmp/candidate.xml" || status=$?
if [ "$status" -ne 2 ]; then
  printf 'Expected deny (2), got %s\n' "$status" >&2
  exit 1
fi

printf '\nRerun the full suite including the missing test.\n'
report full 'test'
python3 -I integrations/pytest/guard.py "$tmp/baseline.xml" "$tmp/full.xml"
