"""Spec 0015 differential check. Run python3 -I test/system_reference.py.

Uses the standard library and scripts/sbcl. A single Lisp process handles
each [system models] data pair on stdin and emits its JSON report on stdout.
The oracle checks all report fields and digest stability across cases.

Differential test of axsys:check against an independent Python oracle.
Exhaust all two-state, one-input tables with two response symbols. Every
candidate edge may be missing. Require or forbid all words through length
three, with and without a specified final state. Each check uses one trace
so the overall decision cannot hide a single incorrect obligation.
"""
import collections
import itertools
import json
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
DRIVER = r'''
(dolist (name '("packages" "value" "canonical" "reader" "system"))
  (load (format nil "src/~A.lisp" name) :verbose nil :print nil))
(loop for line = (read-line *standard-input* nil nil)
      while line
      do (handler-case
             (let ((pair (axv:ax-vec-items (axr:read-strict-data line))))
               (write-line (axc:json-str (axsys:check (svref pair 0) (svref pair 1)))))
           (axv:axiom-error (e)
             (write-line (axc:json-str
                           (axv:ax-map-of "invalid" (axv:make-ax-str (axv:axiom-error-message e)))))))
         (finish-output))
'''
STATES, OUTPUTS = ['s0', 's1'], ['a', 'b']
OUTCOMES = list(itertools.product(OUTPUTS, STATES))
WORDS = [list(seq) for n in range(1, 4) for seq in itertools.product(OUTPUTS, repeat=n)]
KINDS = ['possible', 'forbidden']
ENDS = [None] + STATES


def rows(table):
    return [[s, 'tick', *outcome] for s, outcome in table.items() if outcome]


def declare(reference, trace, kind, end):
    final = '' if end is None else ' :end ' + json.dumps(end)
    pairs = [['tick', out] for out in trace]
    return ('{:states ["s0" "s1"] :inputs ["tick"] :outputs ["a" "b"] '
            ':initial "s0" :transitions %s :requirements '
            '[{:id "example" :kind :%s :trace %s%s}]}'
            % (json.dumps(rows(reference)), kind, json.dumps(pairs), final))


def claim(table, start, word, kind, target):
    # A connected path must emit every requested reply in order.
    # Compute the whole available path first and compare its output prefix.
    path = []
    cursor = start
    for _ in word:
        transition = table.get(cursor)
        if transition is None:
            break
        out, successor = transition
        path.append([cursor, 'tick', out, successor])
        cursor = successor
    emitted = [row[2] for row in path]
    mismatch = next((i for i, (a, b) in enumerate(zip(word, emitted)) if a != b), None)
    if mismatch is not None:
        path = path[:mismatch + 1]
        status = 'output-mismatch'
    elif len(path) < len(word):
        status = 'missing-model' if start is None else 'missing-transition'
    elif target is not None and cursor != target:
        status = 'end-mismatch'
    else:
        status = 'trace-matched'
    matches = status == 'trace-matched'
    result = 'allow' if matches == (kind == 'possible') else 'deny'
    if status.startswith('missing'):
        result = 'defer'
    return {'id': 'example', 'kind': kind, 'result': result, 'steps': path,
            'end': path[-1][3] if path else start, 'reason': status}


def oracle(reference, table, start, word, kind, target):
    req = claim(table, start, word, kind, target)
    missing = [[s, 'tick'] for s in STATES if table.get(s) is None]
    wrong = [s for s in STATES if table.get(s) and reference[s] != table[s]]
    reachable = []
    state = start
    while state and state not in reachable:
        reachable.append(state)
        state = table[state][1] if table[state] else None
    report = {'expected': len(STATES), 'observed': len(STATES) - len(missing),
              'reachable': reachable,
              'requirements': [req], 'missing': missing, 'initial': start, 'mode': 'finite-system'}
    if start is not None and start != 's0':
        report.update(reason='initial-mismatch', counterexample={'expected': 's0', 'actual': start})
    elif wrong:
        s = wrong[0]
        report.update(reason='transition-mismatch', counterexample={
            'state': s, 'input': 'tick', 'expected': list(reference[s]), 'actual': list(table[s])})
    elif req['result'] == 'deny':
        report.update(reason='requirement-violated', counterexample=req)
    else:
        report['reason'] = ('missing-model' if not start else 'incomplete-coverage' if missing
                            else 'system-complete')
    report['result'] = 'deny' if 'counterexample' in report else ('defer' if missing else 'allow')
    return report


def run(proc):
    # Every state has four possible outcomes or a missing edge. Include
    # absence of the whole model as a separate case.
    candidates = [(None, {})]
    for outcomes in itertools.product([None] + OUTCOMES, repeat=len(STATES)):
        for start in STATES:
            candidates.append((start, dict(zip(STATES, outcomes))))

    counts = collections.Counter()
    model_digests = {}
    system_digests = {}
    for allowed in itertools.product(OUTCOMES, repeat=len(STATES)):
        reference = dict(zip(STATES, allowed))
        for word, kind, end in itertools.product(WORDS, KINDS, ENDS):
            system = declare(reference, word, kind, end)
            for start, table in candidates:
                # Exercise declaration-order reporting when candidate order differs.
                models = [] if start is None else [[start, rows(table)[::-1]]]
                data = '[' + system + ' ' + json.dumps(models) + ']'
                proc.stdin.write(data + '\n')
                proc.stdin.flush()
                actual = json.loads(proc.stdout.readline())
                expected = oracle(reference, table, start, word, kind, end)
                for key, record, history in [('system-digest', system, system_digests),
                                             ('model-digest', json.dumps(models), model_digests)]:
                    if key not in actual:
                        raise AssertionError((data, actual))
                    digest = actual.pop(key)
                    if key == 'model-digest' and not models:
                        if digest is not None:
                            raise AssertionError((data, digest))
                    elif not re.fullmatch(r'sha256:[0-9a-f]{64}', digest or ''):
                        raise AssertionError((data, key, digest))
                    if digest != history.setdefault(record, digest):
                        raise AssertionError((data, 'unstable digest', key, digest))
                if actual != expected:
                    raise AssertionError((data, expected, actual))
                counts[actual['result']] += 1
    total = sum(counts.values())
    if total != 16 * 51 * 14 * 2 * 3:
        raise AssertionError((total, counts))
    for history in (system_digests, model_digests):
        if len(set(history.values())) != len(history):
            raise AssertionError('Distinct systems or models have the same digest')
    print(f'{total} cases agree with the Python oracle. {dict(counts)}')


if __name__ == '__main__':
    with tempfile.TemporaryDirectory() as directory:
        driver = Path(directory) / 'check.lisp'
        driver.write_text(DRIVER, encoding='utf-8')
        cmd = [ROOT / 'scripts/sbcl', '--disable-debugger', '--script', driver]
        with subprocess.Popen(cmd, cwd=ROOT,
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as proc:
            try:
                run(proc)
            finally:
                proc.stdin.close()
                proc.wait(timeout=10)
        if proc.returncode:
            raise SystemExit(proc.returncode)
