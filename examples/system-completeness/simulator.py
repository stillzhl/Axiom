"""Enumerate a deterministic service independently of its AXL contract."""

import argparse
import json

STATES = ("serving", "down", "waiting", "transferred")
RECOVERY = ("crash", "reboot", "promote")
WRITES = ("oldWrite", "newWrite")


def recovery(state, request, broken=False):
    """Crash the old owner, reboot into standby and promote its replacement."""
    if state == "serving" and request == "crash":
        return "stopped", "down"
    if state == "down" and request == "reboot":
        return "reopened", "waiting"
    if state == "waiting" and request == "promote" and not broken:
        return "promoted", "transferred"
    return "rejected", state


def write_guard(state, request):
    """Accept writes only from the current owner."""
    owner = {"serving": "oldWrite", "transferred": "newWrite"}.get(state)
    return ("written" if owner == request else "rejected"), state


def model(broken=False):
    rows = []
    for state in STATES:
        for request in RECOVERY:
            rows.append([state, request, *recovery(state, request, broken)])
        for request in WRITES:
            rows.append([state, request, *write_guard(state, request)])
    return ["serving", rows]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--broken", action="store_true", help="refuse promotion in standby")
    args = parser.parse_args()
    initial, rows = model(args.broken)
    # Keep one transition per line for easy fixture diffs.
    print('[\n  ' + json.dumps(initial) + ',\n  [')
    print(',\n'.join('    ' + json.dumps(row) for row in rows))
    print('  ]\n]')


if __name__ == "__main__":
    main()
