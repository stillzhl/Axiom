#!/usr/bin/env sh
set -eu

STRICT_EXIT=0
HARNESS="${AXIOM_HARNESS:-axiom.axl}"

fail_closed() {
  fc_rc="$1"
  printf '{"decision":"block","reason":"Axiom verification gate failed closed (exit %s); fix harness or operational error before stopping."}\n' "$fc_rc"
  if [ "$STRICT_EXIT" -eq 1 ]; then
    exit "$fc_rc"
  fi
  exit 2
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --strict-exit)
      STRICT_EXIT=1
      shift
      ;;
    --input)
      if [ "$#" -lt 2 ]; then
        fail_closed 4
      fi
      HARNESS="$2"
      shift 2
      ;;
    *)
      fail_closed 4
      ;;
  esac
done

if [ -z "$HARNESS" ]; then
  fail_closed 4
fi

AXIOM_CMD=""
if [ -n "${AXIOM_BIN:-}" ]; then
  case "$AXIOM_BIN" in
    */*)
      if [ -f "$AXIOM_BIN" ] && [ -x "$AXIOM_BIN" ]; then
        AXIOM_CMD="$AXIOM_BIN"
      fi
      ;;
    *)
      if command -v "$AXIOM_BIN" >/dev/null 2>&1; then
        AXIOM_CMD="$AXIOM_BIN"
      fi
      ;;
  esac
else
  if command -v axiom >/dev/null 2>&1; then
    AXIOM_CMD="axiom"
  elif [ -f "./scripts/axiom" ] && [ -x "./scripts/axiom" ]; then
    AXIOM_CMD="./scripts/axiom"
  fi
fi

if [ -z "$AXIOM_CMD" ]; then
  fail_closed 5
fi

set +e
OUT="$("$AXIOM_CMD" agent-gate --input "$HARNESS" --protocol claude-stop-hook --format json)"
rc=$?
set -e

case "$rc" in
  0)
    if [ -z "$OUT" ]; then
      fail_closed 5
    fi
    printf '%s\n' "$OUT"
    exit 0
    ;;
  2|3)
    if [ -z "$OUT" ]; then
      fail_closed "$rc"
    fi
    printf '%s\n' "$OUT"
    if [ "$STRICT_EXIT" -eq 1 ]; then
      exit "$rc"
    fi
    exit 0
    ;;
  *)
    fail_closed "$rc"
    ;;
esac
