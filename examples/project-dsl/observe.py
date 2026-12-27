"""Exercise a synthetic worker pool and emit [operation, limit, active, next]."""

import argparse
import json


def start(active, limit):
    return active + 1 if active < limit else active


def buggy_start(active, limit):
    return active + 1 if active <= limit else active


def finish(active, limit):
    return max(0, active - 1)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--buggy", action="store_true", help="start even when full")
    args = parser.parse_args()
    operations = {"start": buggy_start if args.buggy else start, "finish": finish}
    limit = 2
    rows = [
        [name, limit, active, operation(active, limit)]
        for name, operation in operations.items()
        for active in range(limit + 1)
    ]
    print(json.dumps(rows))


if __name__ == "__main__":
    main()
