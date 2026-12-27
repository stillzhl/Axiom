"""Check the Lean study in a fresh directory and compare its exports to the Axiom example."""

import json
from pathlib import Path
import os
import shutil
import subprocess
import tempfile
import sys


ROOT = Path(__file__).resolve().parent.parent


def read(path):
    return json.loads((ROOT / path).read_text(encoding="utf-8"))


def same(label, got, expected):
    if got != expected:
        raise ValueError(f"disagreement for {label}: {got!r} and {expected!r}")


def check_lean(tmp):
    def lean(*args):
        return subprocess.check_output(
            ["lean", "-DwarningAsError=true", *args], cwd=tmp, text=True,
            env={**os.environ, "LEAN_PATH": str(tmp)}
        )
    for name in ["Routing.lean", "Audit.lean"]:
        shutil.copyfile(ROOT / "proof" / name, tmp / name)
    print(lean("--version").strip())
    lean("-o", "Routing.olean", "Routing.lean")
    audit = lean("Audit.lean")
    print(audit.strip())
    if "sorryAx" in audit:
        raise ValueError("incomplete proof")
    return json.loads(lean("--run", "Routing.lean"))


with tempfile.TemporaryDirectory() as directory:
    formal = check_lean(Path(directory))
    axiom = ROOT.parents[1] / "scripts" / "axiom"
    paths = []
    decisions = {}
    for fixture, expected in [("good", 0), ("broken", 2)]:
        result = subprocess.run(
            [axiom, "evaluate", "--input", ROOT / "service.axl", "--format", "json",
             "--blob", f"model={ROOT / (fixture + '.json')}"], capture_output=True, text=True)
        same(fixture + " exit", result.returncode, expected)
        decisions[fixture] = json.loads(result.stdout)
        path = Path(directory) / (fixture + ".json")
        path.write_text(result.stdout, encoding="utf-8")
        paths.append(path)
    review = json.loads(subprocess.check_output(
        [sys.executable, "-I", ROOT / "architecture.py", *paths]))
system = review["system"]
same("declaration", review["architecture"], read("architecture.json"))
for key in ["states", "inputs", "initial"]:
    same(key, formal[key], system[key])
same("rules", formal["contract"], system["transitions"])
same("ownership", formal["owners"], [review["operations"][i]["symbol"] for i in system["inputs"]])
same("replies", set(system["outputs"]), {row[2] for row in formal["contract"]})
same("trace requirements", system["requirements"], [
    {"kind": "possible", "id": "healthy-write", "trace": [["oldWrite", "written"]], "end": "serving"},
    {"kind": "possible", "id": "failover", "end": "transferred",
     "trace": list(map(list, zip(formal["handover"], formal["required"])))},
    {"kind": "forbidden", "id": "stale-write",
     "trace": list(map(list, zip(formal["handover"], formal["forbidden"])))},
])
for name, verdict in [("good", "allow"), ("broken", "deny")]:
    same(name, [formal["initial"], formal[name]], read(name + ".json"))
    decision = decisions[name]
    same("declared system", decision["obligations"][0]["obligation/system"], system)
    same("verdict", decision["verdict"], verdict)
    print(name, verdict, decision["decision/id"])
print("Compared five owner assignments, all 20 declared rows, both 20-row models and three traces.")
