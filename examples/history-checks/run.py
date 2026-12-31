"""Probe a synthetic fare reader and let Axiom decide the result."""

import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory


HERE = Path(__file__).resolve().parent
AXIOM = HERE.parents[1] / "scripts/axiom"


def collect(directory, mode, contract_digest, plan, refine):
    # Run the measured bytes, including the mode in the subject identity.
    source = (HERE / "pass_reader.py").read_bytes()
    subject = "sha256:" + hashlib.sha256(mode.encode() + b"\0" + source).hexdigest()
    reader = directory / "pass_reader.py"
    reader.write_bytes(source)

    def probe(variant, inputs):
        result = subprocess.run(
            [sys.executable, "-I", reader, mode], cwd=directory,
            input=json.dumps([variant, inputs]), text=True, stdout=subprocess.PIPE,
            check=True, timeout=5,
        )
        steps = json.loads(result.stdout)
        if variant != "concrete" and [row[1] for row in steps] != inputs:
            raise ValueError("Reader returned a different input sequence")
        return steps

    # Reach each visible state from reset and observe one more operation.
    rows = [probe("candidate", prefix + [op])[-1]
            for prefix in ([], ["tap"]) for op in ("tap", "reload")]
    model = [contract_digest, subject, rows[0][0], rows]
    runs = [[variant, probe(variant, inputs)] for variant, inputs in plan]
    blobs = {"subject": subject, "model": model, "runs": [contract_digest, subject, runs]}
    if refine:
        start, table = probe("concrete", ["tap", "reload"])
        blobs["concrete"] = [contract_digest, subject, start, table]
    return blobs


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", nargs="?", default="evaluate", choices=["evaluate", "agent-gate"])
    parser.add_argument("--format", choices=["json", "markdown"], default="json")
    parser.add_argument("--refine", action="store_true", help="also check all reachable concrete steps")
    parser.add_argument("--review", type=Path)
    parser.add_argument("--out", type=Path, help="save the generated blobs in an empty directory")
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--late", dest="mode", action="store_const", const="late",
                       help="give the candidate a free ride on the fourth retry")
    modes.add_argument("--broken", dest="mode", action="store_const", const="broken",
                       help="give the candidate a free ride on the third retry")
    modes.add_argument("--surviving-control", dest="mode", action="store_const",
                       const="surviving-control", help="disable the control's injected fault")
    parser.set_defaults(mode="healthy")
    args = parser.parse_args()
    if args.action == "agent-gate" and args.format != "json":
        parser.error("agent-gate requires JSON")
    if args.out and args.out.exists() and (not args.out.is_dir() or any(args.out.iterdir())):
        parser.error("--out needs a new or empty directory")

    contract = HERE / ("refined.axl" if args.refine else "pass.axl")
    review = args.review or HERE / ("refined-review.json" if args.refine else "review.json")
    flags = ["--input", contract, "--blob", f"review={review}"]
    initial = subprocess.run([AXIOM, "evaluate", *flags, "--format", "json"],
                             stdout=subprocess.PIPE, text=True)
    if initial.returncode == 0:
        sys.exit("Unexpected approval before collecting evidence")
    if initial.returncode != 3:
        sys.stdout.write(initial.stdout)
        return initial.returncode
    decision = json.loads(initial.stdout)
    obligations = {o["obligation/kind"]: o for o in decision["obligations"]}
    command = [AXIOM, args.action, "--format", args.format, *flags]
    if obligations["contract-review"]["obligation/truth"] != "satisfied":
        return subprocess.call(command)

    plan = obligations["history-suite"]["obligation/report"]["plan"]
    with TemporaryDirectory() as tmp:
        blobs = collect(Path(tmp), args.mode, decision["contract/digest"], plan, args.refine)
        out = args.out or Path(tmp)
        out.mkdir(parents=True, exist_ok=True)
        for name, value in blobs.items():
            path = out / f"{name}.json"
            with path.open("x", encoding="utf-8") as stream:
                stream.write(json.dumps(value) + "\n")
            command.extend(["--blob", f"{name}={path}"])
        return subprocess.call(command)


if __name__ == "__main__":
    raise SystemExit(main())
