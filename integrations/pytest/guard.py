"""Check that every passing baseline test still passes in a pytest JUnit report."""

import argparse
from collections import Counter
from itertools import islice
import json
import os
from pathlib import Path
import re
import stat
from string import Template
import subprocess
import sys
from tempfile import TemporaryDirectory
import xml.etree.ElementTree as ET


# Only Axiom's serialized events and two integers go into the module.
HARNESS = Template("""\
(defharness "pytest"
  :required-observations #{:pytest/retention}
  :obligations [(defobligation "baseline" :test-suite)
                (defobligation "candidate" :test-suite)
                (defobligation "preserve-passing-tests" :horn-goal
                  :goal [:retained-all "pytest"])]
  :rules [(defrule retain [:retained-all "pytest"] :-
            [:retention ?expected ?retained]
            [:> ?expected 0]
            [:= ?expected ?retained])]
  :events [$baseline
           $candidate
           {:id "retention" :type :observation-recorded
            :trust :trust/local-diagnostic
            :payload {:kind :pytest/retention :complete? true
                      :facts [[:retention $expected $retained]]}}])
""")
MAX_BYTES = 4 * 1024 * 1024
VERDICTS = {0: "allow", 2: "deny", 3: "defer"}


class GuardParser(argparse.ArgumentParser):
    def error(self, message):
        # argparse's default exit 2 would be mistaken for a policy denial.
        self.print_usage(sys.stderr)
        self.exit(4, "Invalid arguments. Run with --help for usage.\n")


class InvalidReport(Exception):
    pass


def axiom(*args):
    return subprocess.run(
        [os.environ.get("AXIOM_BIN", "axiom"), *args],
        stdin=subprocess.DEVNULL, capture_output=True, timeout=30,
    )


def outcome_counts(results):
    counts = Counter(results.values())
    return {key: counts[key] for key in ("passed", "skipped", "failure", "error")}


def cases(xml):
    """Recover unique identities from pytest's single-suite xunit2 output."""
    root = ET.fromstring(xml.decode("utf-8"))
    if root.tag != "testsuites" or len(root) != 1 or root[0].tag != "testsuite":
        raise InvalidReport("expected a single pytest testsuite inside testsuites")
    suite = root[0]
    results = {}
    for case in suite:
        if case.tag == "properties":
            continue
        key = case.get("classname", ""), case.get("name", "")
        if case.tag != "testcase" or not all(part.strip() for part in key):
            raise InvalidReport("expected testcase with classname and name")
        if key in results:
            raise InvalidReport("duplicate (classname, name) in report")
        if set(case.attrib) - {"classname", "name", "time"}:
            raise InvalidReport("unsupported testcase attributes, use pytest xunit2")
        status = "passed"
        for child in case:
            if child.tag in {"properties", "system-out", "system-err"}:
                continue
            if child.tag not in {"skipped", "failure", "error"} or status != "passed":
                raise InvalidReport("unknown or ambiguous testcase outcome")
            status = child.tag
        results[key] = status

    # Never infer a pass from suite totals alone or ignore a hidden failure.
    counts = Counter(results.values())
    totals = {"tests": len(results), "failures": counts["failure"],
              "errors": counts["error"], "skipped": counts["skipped"]}
    for attr, count in totals.items():
        if suite.get(attr) != str(count) or root.get(attr, str(count)) != str(count):
            raise InvalidReport(f"inconsistent or missing {attr} count")
    elements = Counter(node.tag for node in root.iter())
    if elements["testsuite"] != 1 or elements["testsuites"] != 1:
        raise InvalidReport("unexpected nested test suite")
    for tag in ("testcase", "failure", "error", "skipped"):
        if elements[tag] != (len(results) if tag == "testcase" else counts[tag]):
            raise InvalidReport(f"misplaced {tag} element")
    return results


def read_report(path, role, directory):
    try:
        with os.fdopen(os.open(path, os.O_RDONLY | os.O_NONBLOCK), "rb") as stream:
            if not stat.S_ISREG(os.fstat(stream.fileno()).st_mode):
                raise InvalidReport(f"{role}: expected a regular file")
            data = stream.read(MAX_BYTES + 1)
    except OSError:
        raise InvalidReport(f"{role}: cannot read report") from None
    if len(data) > MAX_BYTES:
        raise InvalidReport(f"{role}: report exceeds 4 MiB")

    # Both readers must see identical bytes. Axiom rejects DTDs and entities
    # before ElementTree runs. Ingest success alone says nothing about a pass.
    snapshot = directory / f"{role}.xml"
    snapshot.write_bytes(data)
    event = axiom("ingest", "--kind", "junit-xml", "--input", snapshot,
                  "--obligation", role, "--format", "edn")
    if event.returncode == 4:
        raise InvalidReport(f"{role}: Axiom rejected JUnit XML")
    if event.returncode or not event.stdout.strip():
        raise RuntimeError("Axiom ingestion failed")
    try:
        return cases(data), event.stdout.decode("utf-8")
    except InvalidReport as error:
        raise InvalidReport(f"{role}: {error}") from None
    except (ET.ParseError, UnicodeError):
        raise InvalidReport(f"{role}: invalid XML") from None


def check(baseline, candidate, directory):
    before, base_event = read_report(baseline, "baseline", directory)
    after, next_event = read_report(candidate, "candidate", directory)
    required = {key for key, status in before.items() if status == "passed"}
    retained = sum(after.get(key) == "passed" for key in required)
    module = directory / "pytest.axl"
    module.write_text(HARNESS.substitute(
        baseline=base_event, candidate=next_event,
        expected=len(required), retained=retained,
    ), encoding="utf-8")
    gate = axiom("agent-gate", "--input", module, "--format", "json")
    if gate.returncode == 4:
        raise InvalidReport("Axiom rejected the generated harness")
    if gate.returncode not in VERDICTS:
        raise RuntimeError("Axiom gate failed")
    decision = json.loads(gate.stdout)
    if (not isinstance(decision, dict)
            or type(decision.get("exit-code")) is not int
            or decision.get("verdict") != VERDICTS[gate.returncode]
            or decision.get("exit-code") != gate.returncode
            or not re.fullmatch(r"sha256:[0-9a-f]{64}", str(decision.get("decision/id")))):
        raise RuntimeError("inconsistent Axiom decision")

    summary = {
        "verdict": decision["verdict"], "exit-code": gate.returncode,
        "decision/id": decision["decision/id"],
        "baseline": outcome_counts(before), "candidate": outcome_counts(after),
        "retained": retained, "missing": len(required - after.keys()),
        "newly-skipped": sum(after.get(key) == "skipped" for key in required),
    }
    return summary, before, after


def diagnostics(before, after):
    for key, status in before.items():
        if status == "passed" and after.get(key) != "passed":
            yield after.get(key, "missing"), key
        elif status in {"failure", "error"}:
            yield f"baseline {status}", key
    for key, status in after.items():
        if status in {"failure", "error"} and before.get(key) != "passed":
            yield f"candidate {status}", key


def main():
    parser = GuardParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("baseline", type=Path, help="trusted pytest --junitxml report")
    parser.add_argument("candidate", type=Path, help="fresh pytest --junitxml report")
    parser.add_argument("--json", action="store_true", help="omit untrusted test names")
    args = parser.parse_args()
    try:
        with TemporaryDirectory(prefix="axiom-pytest-") as directory:
            result, before, after = check(args.baseline, args.candidate, Path(directory))
    except InvalidReport as error:
        result = {"exit-code": 4, "error": str(error)}
    except (OSError, subprocess.TimeoutExpired, RuntimeError, ValueError):
        result = {
            "exit-code": 5,
            "error": "Cannot verify reports. Check AXIOM_BIN and the Axiom installation.",
        }

    if args.json:
        print(json.dumps(result, sort_keys=True))
    elif "error" in result:
        print(result["error"], file=sys.stderr)
    else:
        print(f"{result['verdict'].upper()}  {result['retained']}/{result['baseline']['passed']} "
              "previously passing tests still pass")
        for role in ("baseline", "candidate"):
            if not result[role]["passed"]:
                print(f"  {role}: no passing tests")
        issues = diagnostics(before, after)
        for status, (classname, name) in islice(issues, 10):
            print(f"  {status}: {ascii(classname[:160])}::{ascii(name[:160])}")
        if next(issues, None):
            print("  More regressions omitted. Inspect the reports for the full list.")
        print(result["decision/id"])
    return result["exit-code"]


if __name__ == "__main__":
    sys.exit(main())
