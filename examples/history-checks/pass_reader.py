"""One synthetic fare reader per process. No contract or expected replies."""

from copy import copy
import json
import sys


class Reader:
    def __init__(self, free_on_retry):
        self.rides = 1
        self.retries = 0
        self.free_on_retry = free_on_retry

    @property
    def state(self):
        return "valid" if self.rides else "spent"

    @property
    def concrete(self):
        # With a fixed mode, these labels distinguish every reachable
        # combination of ride count and retries.
        return "ready" if self.rides else f"spent{self.retries}"

    def operate(self, command):
        if command == "reload":
            if self.rides:
                return "rejected"
            self.rides = 1
            self.retries = 0
            return "loaded"
        if command != "tap":
            raise ValueError(command)
        if not self.rides:
            if self.retries + 1 != self.free_on_retry:
                self.retries = min(self.retries + 1, 3)
                return "rejected"
            self.rides += 1  # Fault grants another ride.
        self.rides -= 1
        self.retries = 0
        return "admitted"


def concrete_machine(reader, inputs):
    # Fork the real reader at each newly discovered state, including states
    # hidden by the visible "spent" label. No expected transitions are read.
    pending = [reader]
    seen = {reader.concrete}
    rows = []
    for current in pending:
        for command in inputs:
            child = copy(current)
            reply = child.operate(command)
            rows.append([current.concrete, command, reply, child.concrete])
            if child.concrete not in seen:
                pending.append(child)
                seen.add(child.concrete)
    return [reader.concrete, rows]


def observe(mode, variant, inputs):
    if variant in ("candidate", "concrete"):
        reader = Reader({"broken": 3, "late": 4}.get(mode))
        if variant == "concrete":
            return concrete_machine(reader, inputs)
    elif variant == "retry-credit":
        reader = Reader(None if mode == "surviving-control" else 3)
    else:
        raise ValueError(variant)
    steps = []
    for command in inputs:
        before = reader.state
        reply = reader.operate(command)
        steps.append([before, command, reply, reader.state])
    return steps


if __name__ == "__main__":
    print(json.dumps(observe(sys.argv[1], *json.load(sys.stdin))))
