"""Check the Lean proof and compare its finite examples with the local fare reader."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory


HERE = Path(__file__).resolve().parent


def same(label, actual, expected):
    if actual != expected:
        raise ValueError(f"{label} was {actual!r}, expected {expected!r}")


def check_lean(tmp):
    def lean(*args):
        result = subprocess.run(
            ["lean", "-DwarningAsError=true", *args], cwd=tmp, text=True,
            env={**os.environ, "LEAN_PATH": str(tmp)}, stdout=subprocess.PIPE, timeout=60,
        )
        if result.returncode:
            sys.exit(result.stdout or "Lean failed")
        return result.stdout.strip()

    for name in ("Refinement.lean", "Audit.lean"):
        shutil.copyfile(HERE / name, tmp / name)
    print(lean("--version"))
    lean("-o", "Refinement.olean", "Refinement.lean")
    audit = lean("Audit.lean")
    print(audit)
    names = ["Refinement.all_words", "Fare.healthy", "Fare.shorter", "Fare.late_fails",
             "Fare.covers_states", "Fare.covers_concrete", "Fare.covers_inputs"]
    same("axiom audit", audit.splitlines(),
         [f"'{name}' does not depend on any axioms" for name in names])
    return json.loads(lean("--run", "Refinement.lean"))


def replay(rows, state, word):
    table = {(row[0], row[1]): row for row in rows}
    path = []
    for command in word:
        row = table[state, command]
        path.append(row)
        state = row[3]
    return path


def compare(tmp, formal, mode, verdict, code):
    out = tmp / mode
    command = [sys.executable, "-I", HERE.parent / "run.py", "evaluate", "--refine", "--out", out]
    if mode == "late":
        command.append("--late")
    result = subprocess.run(command, stdout=subprocess.PIPE, text=True, timeout=120)
    same(mode + " exit", result.returncode, code)
    decision = json.loads(result.stdout)
    same(mode + " verdict", decision["verdict"], verdict)
    obligations = {o["obligation/kind"]: o for o in decision["obligations"]}
    for kind in ("contract-review", "finite-system", "history-suite"):
        same(kind, obligations[kind]["obligation/report"]["result"], "allow")
    system = obligations["finite-system"]["obligation/system"]
    report = obligations["finite-refinement"]["obligation/report"]
    same("refinement", report["result"], verdict)
    same("projection", sorted(report["projection"]), sorted(formal["projection"]))
    same("reported start", report["initial"], formal["start"])
    same("inputs", system["inputs"], formal["inputs"])
    same("outputs", sorted(system["outputs"]), sorted({row[2] for row in formal["contract"]}))
    same("declared start", system["initial"], formal["initial"])
    same("declared rows", sorted(system["transitions"]), sorted(formal["contract"]))

    def blob(name):
        return json.loads((out / f"{name}.json").read_text(encoding="utf-8"))

    m_contract, m_subject, initial, model = blob("model")
    contract, subject, start, rows = blob("concrete")
    same("model receipt", [m_contract, m_subject], [decision["contract/digest"], blob("subject")])
    same("receipt", [contract, subject], [decision["contract/digest"], blob("subject")])
    same("observed starts", [initial, start], [formal["initial"], formal["start"]])
    same("model", sorted(model), sorted(formal["contract"]))
    same(mode + " rows", sorted(rows), sorted(formal[mode]))
    if mode == "late":
        failure = report["counterexample"]
        word = formal["witness"]
        same("witness", failure["inputs"], word)
        steps = replay(formal[mode], start, word)
        _, _, reply, after = steps[-1]
        same("path", failure["steps"], steps)
        same("expected", failure["expected"], replay(formal["contract"], initial, word)[-1][2:])
        same("actual", failure["actual"], [reply, dict(formal["projection"])[after]])
    print(mode, verdict, decision["decision/id"])


if __name__ == "__main__":
    with TemporaryDirectory() as directory:
        root = Path(directory)
        reference = check_lean(root)
        compare(root, reference, "healthy", "allow", 0)
        compare(root, reference, "late", "deny", 2)
