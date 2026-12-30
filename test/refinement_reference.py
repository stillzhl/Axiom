"""Spec 0017 differential check. Run python3 -I test/refinement_reference.py.

Enumerate words through length |C|, including the empty word. Every discovered
state has a simple path of length at most |C|-1. One more input tests each
outgoing edge. A shortest failing word also needs no repeated state before
the last step, since each agreeing prefix ends at the projected state.
"""
from collections import Counter
from itertools import combinations, product
import json
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
DRIVER = r'''
(dolist (name '("packages" "value" "canonical" "reader" "system" "histories" "refinement"))
  (load (format nil "src/~A.lisp" name) :verbose nil :print nil))
(loop for line = (read-line *standard-input* nil nil)
      while line
      do (let ((args (axv:ax-vec-items (axr:read-strict-data line))))
           (write-line (axc:json-str (apply #'axsys:check-refinement (coerce args 'list))))))
'''
INPUTS = ['z', 'a']
OUTPUTS = ['yes', 'no']
CONTRACT, SUBJECT = ['sha256:' + digit * 64 for digit in '12']


def model(target):
    return {('s0', 'z'): ('no', target), ('s0', 'a'): ('yes', 's0'),
            ('s1', 'z'): ('yes', 's0'), ('s1', 'a'): ('no', 's1')}


def cases():
    # Exhaust all partial two-state tables under two projections.
    for target in ('s0', 's1'):
        projection = {'c0': 's0', 'c1': target}
        spec = model(target)
        outcomes = [None, *product(OUTPUTS, projection)]
        for cells in product(outcomes, repeat=4):
            yield spec, projection, dict(zip(product(projection, INPUTS), cells))

    # A diamond with two paths to c3. Mutate up to two edges independently,
    # including ties, missing evidence beside a failure and successor-only errors.
    spec = model('s1')
    projection = {'c0': 's0', 'c1': 's0', 'c2': 's1', 'c3': 's1'}
    successors = ['c2', 'c1', 'c3', 'c0', 'c0', 'c3', 'c1', 'c2']
    healthy = {}
    choices = {}
    for (c, op), after in zip(product(projection, INPUTS), successors):
        reply, dest = spec[projection[c], op]
        healthy[c, op] = reply, after
        wrong = 'c0' if dest == 's1' else 'c2'
        choices[c, op] = [None, ('yes' if reply == 'no' else 'no', after), (reply, wrong)]
    for n in range(3):
        for keys in combinations(healthy, n):
            for edits in product(*(choices[k] for k in keys)):
                yield spec, projection, {**healthy, **dict(zip(keys, edits))}


def oracle(spec, projection, table):
    reachable, missing, witness = [], [], None
    for n in range(len(projection) + 1):
        for word in product(INPUTS, repeat=n):
            c, s = 'c0', 's0'
            actual, expected, steps = [], [], []
            for op in word:
                if table[c, op] is None:
                    if [c, op] not in missing:
                        missing.append([c, op])
                    break
                steps.append([c, op, *table[c, op]])
                reply, c = table[c, op]
                actual.append(reply)
                reply, s = spec[s, op]
                expected.append(reply)
            else:
                if c not in reachable:
                    reachable.append(c)
                if witness is None and (actual != expected or projection[c] != s):
                    witness = {'inputs': list(word), 'steps': steps, 'step': n,
                               'expected': [expected[-1], s], 'actual': [actual[-1], projection[c]]}
    result = 'deny' if witness is not None else 'defer' if missing else 'allow'
    size = len(reachable) * len(INPUTS)
    return result, reachable, missing, size, size - len(missing), witness


def encode(spec, projection, table):
    def rows(machine):
        return [[*key, *value] for key, value in machine.items() if value][::-1]

    system = ('{:states ["s0" "s1"] :initial "s0" :inputs %s :outputs %s :transitions %s '
              ':requirements [{:id "reject" :kind :possible :trace [["z" "no"]]}]}'
              % (json.dumps(INPUTS), json.dumps(OUTPUTS), json.dumps(rows(spec))))
    concrete = ('{:states %s :initial "c0" :projection %s}'
                % (json.dumps(list(reversed(projection))), json.dumps(list(projection.items()))))
    receipt = [CONTRACT, SUBJECT, 'c0', rows(table)]
    return '[%s %s %s %s %s]' % (system, concrete, json.dumps(CONTRACT),
                                 json.dumps(SUBJECT), json.dumps([receipt]))


def run():
    data = [encode(*case) for case in cases()]
    with tempfile.TemporaryDirectory() as directory:
        driver = Path(directory) / 'check.lisp'
        driver.write_text(DRIVER, encoding='utf-8')
        cmd = [ROOT / 'scripts/sbcl', '--disable-debugger', '--script', driver]
        proc = subprocess.run(cmd, cwd=ROOT, text=True, input='\n'.join(data) + '\n',
                              stdout=subprocess.PIPE, check=True)
    reports = proc.stdout.splitlines()
    if len(reports) != len(data) or len(data) != 2 * 5**4 + 1 + 24 + 28 * 9:
        raise AssertionError((len(reports), len(data)))
    counts = Counter()
    for case, line, report in zip(cases(), data, reports):
        expected = oracle(*case)
        obj = json.loads(report)
        actual = (obj['result'], obj['reachable'], obj['missing'], obj['expected'],
                  obj['observed'], obj.get('counterexample'))
        if actual != expected:
            raise AssertionError((line, expected, obj))
        counts[obj['result']] += 1
    print(f'{len(data)} refinement cases agree with word enumeration. {dict(counts)}')


if __name__ == '__main__':
    run()
