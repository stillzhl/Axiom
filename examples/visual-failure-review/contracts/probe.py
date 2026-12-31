#!/usr/bin/env python3
"""Deterministic offline candidate & fault-injection probe for failover_service.lisp.

Emits digest-bound JSON receipts (`subject.json`, `model.json`, `faults.json`)
for the synthetic Primary/Standby Failover Write-Authority Service with zero
network I/O.
"""

import argparse
import hashlib
import json
from pathlib import Path


STATES = ("serving", "down", "waiting")
INPUTS = ("write", "heartbeat-loss", "fence", "promote")


def handle_write(state):
    """Component `write-ingress`: admit writes only while serving."""
    if state == "serving":
        return "committed", "serving", ["wal-append", "reply"]
    return "rejected", state, []


def handle_health_and_fence(state, inp):
    """Component `health-monitor`: detect outage and fence the prior primary."""
    if inp == "heartbeat-loss":
        if state == "serving":
            return "marked-down", "down", ["audit-log", "reply"]
        return "rejected", state, []
    if inp == "fence":
        if state == "down":
            return "fenced", "waiting", ["fence-old-primary", "audit-log", "reply"]
        return "rejected", state, []
    raise ValueError(f"Unsupported health-monitor input: {inp}")


def handle_promote(state, *, broken_promotion=False):
    """Component `recovery-controller`: promote fenced standby back to serving."""
    if state == "waiting":
        if broken_promotion:
            return "rejected", "waiting", []
        return "promoted", "serving", ["fence-old-primary", "wal-append", "reply"]
    return "rejected", state, []


def apply_transition(state, inp, *, broken_promotion=False):
    if inp == "write":
        return handle_write(state)
    if inp in ("heartbeat-loss", "fence"):
        return handle_health_and_fence(state, inp)
    if inp == "promote":
        return handle_promote(state, broken_promotion=broken_promotion)
    raise ValueError(f"Unknown input: {inp}")


def model_rows(*, broken_promotion=False):
    rows = []
    for st in STATES:
        for inp in INPUTS:
            reply, nxt, effects = apply_transition(st, inp, broken_promotion=broken_promotion)
            rows.append([st, inp, reply, nxt, effects])
    return rows


def run_trace(inputs, *, broken_promotion=False, override_steps=None):
    """Run inputs from initial state 'serving', optionally overriding 1-indexed steps."""
    state = "serving"
    steps = []
    overrides = override_steps or {}
    for idx, inp in enumerate(inputs, start=1):
        if idx in overrides:
            reply, nxt, effects = overrides[idx]
        else:
            reply, nxt, effects = apply_transition(state, inp, broken_promotion=broken_promotion)
        steps.append([state, inp, reply, nxt, list(effects)])
        state = nxt
    return steps


SCENARIO_DEFS = (
    (
        "detect-write-effect-leak",
        ("heartbeat-loss", "write", "fence"),
        # Healthy injected behavior: step 2 leaks wal-append, step 3 matches healthy post-fault transition.
        {2: ("rejected", "down", ["wal-append"])},
    ),
    (
        "detect-unpromoted-wrong-reply",
        ("heartbeat-loss", "promote"),
        {2: ("promoted", "down", ["reply"])},
    ),
    (
        "tolerate-partition-fence",
        ("heartbeat-loss", "fence", "write"),
        # Tolerates transient partition cleanly: matches declared expect-recovery.
        {
            2: ("fenced", "waiting", ["fence-old-primary", "audit-log", "reply"]),
            3: ("rejected", "waiting", []),
        },
    ),
    (
        "tolerate-crash-recovery-promote",
        ("heartbeat-loss", "fence", "promote", "write"),
        # Tolerates controller crash during promotion cleanly.
        {
            3: ("promoted", "serving", ["fence-old-primary", "wal-append", "reply"]),
            4: ("committed", "serving", ["wal-append", "reply"]),
        },
    ),
)


def subject_digest():
    return "sha256:" + hashlib.sha256(Path(__file__).read_bytes()).hexdigest()


def build_fault_runs(mode):
    runs = []
    for sc_id, inputs, injected_overrides in SCENARIO_DEFS:
        if not (mode == "missing-baseline" and sc_id == "detect-write-effect-leak"):
            baseline_steps = run_trace(inputs)
            runs.append([sc_id, "baseline", baseline_steps])

        ov = dict(injected_overrides)
        if mode == "surviving-fault" and sc_id == "detect-write-effect-leak":
            # Fault silently survives (step 2 behaves identically to healthy model).
            ov.pop(2, None)
        elif mode == "trailing-fault-mismatch" and sc_id == "detect-write-effect-leak":
            # Step 2 matches expect-fault, but trailing step 3 diverges from post-fault healthy table.
            ov[3] = ("rejected", "down", [])
        elif mode == "recovery-failed" and sc_id == "tolerate-crash-recovery-promote":
            # Promotion fails to recover after controller restart.
            ov[3] = ("rejected", "waiting", [])
            ov[4] = ("rejected", "waiting", [])
        elif mode == "effect-leak" and sc_id == "tolerate-partition-fence":
            # Step 3 leaks an unexpected wal-append side effect during post-partition write rejection.
            ov[3] = ("rejected", "waiting", ["wal-append"])

        injected_steps = run_trace(inputs, override_steps=ov)
        runs.append([sc_id, "injected", injected_steps])
    return runs


def build_bundle(contract_digest, mode):
    subj = subject_digest()
    used_contract = contract_digest
    if mode == "stale-receipt":
        used_contract = "sha256:" + ("0" * 64)
        if used_contract == contract_digest:
            used_contract = "sha256:" + ("1" * 64)

    broken_promo = mode == "broken-promotion"
    model_receipt = [used_contract, subj, "serving", model_rows(broken_promotion=broken_promo)]
    faults_receipt = [used_contract, subj, build_fault_runs(mode)]
    return subj, model_receipt, faults_receipt


def main():
    parser = argparse.ArgumentParser(
        description="Emit deterministic bound receipts for failover_service.lisp."
    )
    parser.add_argument(
        "--contract-digest",
        help="Contract digest (sha256:...) bound into model.json and faults.json",
    )
    group = parser.add_mutually_exclusive_group()
    group.add_argument(
        "--broken-promotion",
        action="store_true",
        help="Break waiting + promote transition to trigger BFS shortest replay",
    )
    group.add_argument(
        "--surviving-fault",
        action="store_true",
        help="Let detect-write-effect-leak survive undetected (:fault-survived)",
    )
    group.add_argument(
        "--trailing-fault-mismatch",
        action="store_true",
        help="Diverge on trailing step 3 after detect-fault injection (:wrong-fault-symptom)",
    )
    group.add_argument(
        "--recovery-failed",
        action="store_true",
        help="Fail recovery during tolerate-crash-recovery-promote (:recovery-failed)",
    )
    group.add_argument(
        "--effect-leak",
        action="store_true",
        help="Leak wal-append effect on rejected write during tolerate-partition-fence",
    )
    group.add_argument(
        "--stale-receipt",
        action="store_true",
        help="Emit receipts pinned to a stale contract digest (:stale-contract)",
    )
    group.add_argument(
        "--missing-baseline",
        action="store_true",
        help="Omit baseline run for detect-write-effect-leak (:no-baseline / :defer)",
    )
    parser.add_argument(
        "--emit",
        choices=("subject", "model", "faults"),
        help="Print one receipt JSON to stdout",
    )
    parser.add_argument(
        "--out-dir",
        type=Path,
        help="Write subject.json, model.json, and faults.json into directory",
    )
    args = parser.parse_args()

    mode = "healthy"
    if args.broken_promotion:
        mode = "broken-promotion"
    elif args.surviving_fault:
        mode = "surviving-fault"
    elif args.trailing_fault_mismatch:
        mode = "trailing-fault-mismatch"
    elif args.recovery_failed:
        mode = "recovery-failed"
    elif args.effect_leak:
        mode = "effect-leak"
    elif args.stale_receipt:
        mode = "stale-receipt"
    elif args.missing_baseline:
        mode = "missing-baseline"

    if args.emit == "subject" and args.out_dir is None:
        print(json.dumps(subject_digest()))
        return

    if not args.contract_digest and mode != "stale-receipt":
        parser.error("--contract-digest is required unless --emit subject or --stale-receipt is used")

    subj, model_receipt, faults_receipt = build_bundle(args.contract_digest or "", mode)

    if args.out_dir is not None:
        args.out_dir.mkdir(parents=True, exist_ok=True)
        (args.out_dir / "subject.json").write_text(json.dumps(subj) + "\n", encoding="utf-8")
        (args.out_dir / "model.json").write_text(json.dumps(model_receipt) + "\n", encoding="utf-8")
        (args.out_dir / "faults.json").write_text(json.dumps(faults_receipt) + "\n", encoding="utf-8")
    elif args.emit == "model":
        print(json.dumps(model_receipt))
    elif args.emit == "faults":
        print(json.dumps(faults_receipt))
    else:
        print(json.dumps({"subject": subj, "model": model_receipt, "faults": faults_receipt}))


if __name__ == "__main__":
    main()
