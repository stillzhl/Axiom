#!/usr/bin/env python3
"""Deterministic synthetic candidate probe for examples/define-completeness/contracts/queue_gate.lisp.

Emits JSON candidate receipts (`model.json` for the 5-tuple `:finite-system`
obligation and `samples.json` for the bounded `:relation-table` obligation)
with zero network I/O.
"""

import argparse
import json
from pathlib import Path


def healthy_model_rows():
    return [
        ["empty", "enqueue", "enqueued", "queued", ["wal-append", "reply"]],
        ["empty", "dequeue", "rejected", "empty", []],
        ["empty", "drain", "draining", "draining", ["reply"]],
        ["empty", "reset", "rejected", "empty", []],
        ["queued", "enqueue", "rejected", "queued", []],
        ["queued", "dequeue", "dequeued", "empty", ["wal-append", "dispatch", "reply"]],
        ["queued", "drain", "draining", "draining", ["wal-append", "reply"]],
        ["queued", "reset", "reset-ok", "empty", ["wal-append", "reply"]],
        ["draining", "enqueue", "rejected", "draining", []],
        ["draining", "dequeue", "rejected", "draining", []],
        ["draining", "drain", "rejected", "draining", []],
        ["draining", "reset", "reset-ok", "empty", ["wal-append", "reply"]],
    ]


def healthy_sample_rows():
    rows = []
    cap = 2
    for op in ("enqueue", "dequeue"):
        for depth in (0, 1, 2):
            if op == "enqueue":
                nxt = depth + 1 if depth < cap else depth
            else:
                nxt = depth - 1 if depth > 0 else depth
            rows.append([op, cap, depth, nxt])
    return rows


def build_receipts(mode):
    rows = healthy_model_rows()
    samples = healthy_sample_rows()

    if mode == "broken-effect":
        # Swap causal order ["wal-append", "dispatch", "reply"] -> ["dispatch", "wal-append", "reply"]
        for row in rows:
            if row[0] == "queued" and row[1] == "dequeue":
                row[4] = ["dispatch", "wal-append", "reply"]
    elif mode == "broken-rejection":
        # Rejection mutates state and emits an effect (violates both rejection invariants)
        for row in rows:
            if row[0] == "empty" and row[1] == "dequeue":
                row[3] = "queued"
                row[4] = ["wal-append"]
    elif mode == "vacuous-rejections":
        # Replace every rejection output with a non-rejection output so candidate has 0 rejection rows
        for row in rows:
            if row[2] == "rejected":
                row[2] = "enqueued"
    elif mode == "broken-bounded":
        # Healthy finite-system model, but bounded relation-table sample overflows capacity
        for srow in samples:
            if srow[0] == "enqueue" and srow[2] == 2:
                srow[3] = 3

    return ["empty", rows], samples


def main():
    parser = argparse.ArgumentParser(
        description="Emit synthetic candidate receipts for queue_gate.lisp."
    )
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--broken-effect", action="store_true", help="Reorder effects on queued/dequeue")
    group.add_argument("--broken-rejection", action="store_true", help="Mutate state and emit effect on rejection")
    group.add_argument("--vacuous-rejections", action="store_true", help="Eliminate all rejection outputs in candidate")
    group.add_argument("--broken-bounded", action="store_true", help="Inject capacity overflow into bounded samples")
    parser.add_argument("--emit", choices=("model", "samples"), help="Print one receipt JSON to stdout")
    parser.add_argument("--out-dir", type=Path, help="Write model.json and samples.json into directory")
    args = parser.parse_args()

    mode = "healthy"
    if args.broken_effect:
        mode = "broken-effect"
    elif args.broken_rejection:
        mode = "broken-rejection"
    elif args.vacuous_rejections:
        mode = "vacuous-rejections"
    elif args.broken_bounded:
        mode = "broken-bounded"

    model_receipt, sample_rows = build_receipts(mode)

    if args.out_dir is not None:
        args.out_dir.mkdir(parents=True, exist_ok=True)
        (args.out_dir / "model.json").write_text(json.dumps(model_receipt) + "\n", encoding="utf-8")
        (args.out_dir / "samples.json").write_text(json.dumps(sample_rows) + "\n", encoding="utf-8")
    elif args.emit == "samples":
        print(json.dumps(sample_rows))
    else:
        print(json.dumps(model_receipt))


if __name__ == "__main__":
    main()
