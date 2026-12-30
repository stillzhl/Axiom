"""One synthetic fare reader per process. No contract or expected replies."""

import json
import sys


class Reader:
    def __init__(self, retry_credit):
        self.rides = 1
        self.retries = 0
        self.retry_credit = retry_credit

    @property
    def state(self):
        return "valid" if self.rides else "spent"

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
            self.retries += 1
            if not self.retry_credit or self.retries < 3:
                return "rejected"
            self.rides += 1  # Fault steers a third retry into a free ride.
        self.rides -= 1
        self.retries = 0
        return "admitted"


def observe(mode, variant, inputs):
    if variant == "candidate":
        reader = Reader(retry_credit=mode == "broken")
    elif variant == "retry-credit":
        reader = Reader(retry_credit=mode != "surviving-control")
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
