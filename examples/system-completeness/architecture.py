"""Join Axiom evaluate JSON with this example's C4 map for offline review."""

import argparse
import ast
import json
from pathlib import Path

HERE = Path(__file__).resolve().parent


def read(path):
    return path.read_text(encoding="utf-8")


def index_operations(architecture, system, link_source):
    """Check total, unambiguous routing. Read the implementation as text only."""
    if link_source:
        source = read(HERE / "simulator.py")
        functions = [node for node in ast.parse(source).body if isinstance(node, ast.FunctionDef)]
    names, operations, snippets = set(), {}, {}
    for component in architecture["components"]:
        name, symbol = component["name"], component.get("symbol")
        if name in names or not component["inputs"]:
            raise ValueError(f"duplicate or empty component {name}")
        names.add(name)
        location = None
        if link_source:
            matches = [fn for fn in functions if fn.name == symbol]
            if len(matches) != 1:
                raise ValueError(f"expected one top-level function for {symbol}")
            fn = matches[0]
            snippets[symbol] = ast.get_source_segment(source, fn)
            location = f"simulator.py:L{fn.lineno}-L{fn.end_lineno}"
        for action in component["inputs"]:
            if action in operations:
                raise ValueError(f"ambiguous ownership of {action}")
            if action not in system["inputs"]:
                raise ValueError(f"unknown operation {action}")
            operations[action] = {
                "owner": name, "caller": component["caller"], "symbol": symbol,
                "source": location,
                "rules": [row for row in system["transitions"] if row[1] == action],
                # Use the full declaration even if replay ended before this input.
                "requirements": [req["id"] for req in system["requirements"]
                                 if any(pair[0] == action for pair in req["trace"])],
            }
    missing = sorted(set(system["inputs"]) - operations.keys())
    if missing:
        raise ValueError(f"missing owner for {missing}")
    return operations, snippets


def project(paths):
    architecture = json.loads(read(HERE / "architecture.json"))
    runs = []
    for path in paths:
        decision = json.loads(read(path))
        if decision["project/id"] != architecture["project"]:
            raise ValueError(f"wrong project in {path}")
        matches = [ob for ob in decision["obligations"]
                   if ob["obligation/id"] == architecture["obligation"]
                   and ob["obligation/kind"] == "finite-system"]
        if len(matches) != 1:
            raise ValueError(f"expected one matching finite-system obligation in {path}")
        ob = matches[0]
        report = ob["obligation/report"]
        if not runs:
            system = ob["obligation/system"]
            digest = decision["contract/digest"]
        if decision["contract/digest"] != digest or ob["obligation/system"] != system:
            raise ValueError("compare runs of the same contract")
        ids = [(req["id"], req["kind"]) for req in system["requirements"]]
        if [(req["id"], req["kind"]) for req in report["requirements"]] != ids:
            raise ValueError(f"requirements do not match in {path}")
        runs.append({"name": path.stem, "decision/id": decision["decision/id"],
                     "verdict": decision["verdict"], "report": report})
    link_source = any(run["report"]["reason"] != "missing-model" for run in runs)
    operations, snippets = index_operations(architecture, system, link_source)
    return {"advisory": True, "architecture": architecture, "contract/digest": digest,
            "operations": operations, "sources": snippets, "system": system, "runs": runs}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("decisions", type=Path, nargs="+", help="evaluate --format json output")
    parser.add_argument("--format", choices=("json", "html"), default="json")
    args = parser.parse_args()
    try:
        result = project(args.decisions)
        if args.format == "json":
            print(json.dumps(result, indent=2))
        else:
            # A decision, path or source comment can contain a closing script tag.
            data = json.dumps(result, allow_nan=False).replace("<", "\\u003c")
            print(read(HERE / "review.template.html").replace("%%AXIOM_DATA%%", data))
    except (OSError, SyntaxError, ValueError, KeyError, TypeError, IndexError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
