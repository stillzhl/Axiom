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
             (let* ((args (axv:ax-vec-items (axr:read-strict-data line)))
                    (res (if (= (length args) 2)
                             (axsys:check (svref args 0) (svref args 1))
                             (let ((subj (svref args 3)))
                               (axsys:check (svref args 0) (svref args 1)
                                            :contract (svref args 2)
                                            :subject (if (axv:ax-nil-p subj) nil subj)
                                            :bound t)))))
               (write-line (axc:json-str res)))
           (axv:axiom-error (e)
             (let ((reason (when (axv:ax-map-p (axv:axiom-error-details e))
                             (axv:ax-map-get-kw (axv:axiom-error-details e) "reason"))))
               (write-line (axc:json-str
                            (if reason
                                (axv:ax-map-of "invalid" (axv:make-ax-str (axv:axiom-error-message e))
                                               "reason" reason)
                                (axv:ax-map-of "invalid" (axv:make-ax-str (axv:axiom-error-message e)))))))))
         (finish-output))
'''
STATES, OUTPUTS = ['s0', 's1'], ['a', 'b']
OUTCOMES = list(itertools.product(OUTPUTS, STATES))
WORDS = [list(seq) for n in range(1, 4) for seq in itertools.product(OUTPUTS, repeat=n)]
KINDS = ['possible', 'forbidden']
ENDS = [None] + STATES
DIG_C1 = 'sha256:' + '1' * 64
DIG_C2 = 'sha256:' + '2' * 64
DIG_SA = 'sha256:' + 'a' * 64
DIG_SB = 'sha256:' + 'b' * 64


def rows(table):
    return [[s, 'tick', *outcome] for s, outcome in table.items() if outcome]


def declare(reference, trace, kind, end):
    final = '' if end is None else ' :end ' + json.dumps(end)
    pairs = [['tick', out] for out in trace]
    return ('{:states ["s0" "s1"] :inputs ["tick"] :outputs ["a" "b"] '
            ':initial "s0" :transitions %s :requirements '
            '[{:id "example" :kind :%s :trace %s%s}]}'
            % (json.dumps(rows(reference)), kind, json.dumps(pairs), final))


def claim(table, start, word, kind, target, missing_reason='missing-model'):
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
        status = missing_reason if start is None else 'missing-transition'
    elif target is not None and cursor != target:
        status = 'end-mismatch'
    else:
        status = 'trace-matched'
    matches = status == 'trace-matched'
    result = 'allow' if matches == (kind == 'possible') else 'deny'
    if start is None or status == 'missing-transition':
        result = 'defer'
    return {'id': 'example', 'kind': kind, 'result': result, 'steps': path,
            'end': path[-1][3] if path else start, 'reason': status}


def oracle(reference, table, start, word, kind, target, *, binding='legacy',
           contract=None, subject=None, stale=None):
    eff_start = None if stale else start
    eff_table = {} if stale else table
    missing_reason = stale or 'missing-model'
    req = claim(eff_table, eff_start, word, kind, target, missing_reason=missing_reason)
    missing = [[s, 'tick'] for s in STATES if eff_table.get(s) is None]
    wrong = [s for s in STATES if eff_table.get(s) and reference[s] != eff_table[s]]
    reachable = []
    state = eff_start
    while state and state not in reachable:
        reachable.append(state)
        state = eff_table[state][1] if eff_table[state] else None
    report = {'expected': len(STATES), 'observed': len(STATES) - len(missing),
              'reachable': reachable, 'binding': binding,
              'requirements': [req], 'missing': missing, 'initial': eff_start, 'mode': 'finite-system'}
    if binding == 'bound':
        report['contract-digest'] = contract
        report['subject-digest'] = subject
    if stale:
        report['reason'] = stale
    elif eff_start is not None and eff_start != 's0':
        report.update(reason='initial-mismatch', counterexample={'expected': 's0', 'actual': eff_start})
    elif wrong:
        s = wrong[0]
        report.update(reason='transition-mismatch', counterexample={
            'state': s, 'input': 'tick', 'expected': list(reference[s]), 'actual': list(eff_table[s])})
    elif req['result'] == 'deny':
        report.update(reason='requirement-violated', counterexample=req)
    else:
        report['reason'] = ('missing-model' if not eff_start else 'incomplete-coverage' if missing
                            else 'system-complete')
    report['result'] = 'deny' if 'counterexample' in report else ('defer' if (stale or missing) else 'allow')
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
                expected = oracle(reference, table, start, word, kind, end, binding='legacy')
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

    # Spec 0018 bound-mode differential checks across current, missing, stale, and invalid receipts.
    bound_counts = collections.Counter()
    bound_systems = [
        (dict(zip(STATES, OUTCOMES[:2])), ['a'], 'possible', 's0'),
        (dict(zip(STATES, [OUTCOMES[1], OUTCOMES[2]])), ['a', 'b'], 'forbidden', None),
        (dict(zip(STATES, [OUTCOMES[3], OUTCOMES[0]])), ['b', 'a'], 'possible', 's1'),
    ]
    scenarios = [
        (DIG_C2, DIG_SA, DIG_C2, DIG_SA, None),
        (DIG_C2, None,   DIG_C2, DIG_SA, 'missing-subject'),
        (DIG_C2, DIG_SA, DIG_C1, DIG_SA, 'stale-contract'),
        (DIG_C2, DIG_SB, DIG_C2, DIG_SA, 'stale-subject'),
    ]
    for reference, word, kind, end in bound_systems:
        system = declare(reference, word, kind, end)
        for start, table in candidates:
            for exp_c, exp_s, got_c, got_s, stale in scenarios:
                if start is None:
                    models = []
                    eff_stale = 'missing-subject' if exp_s is None else 'missing-model'
                else:
                    models = [[got_c, got_s, start, rows(table)[::-1]]]
                    eff_stale = stale
                subj_edn = 'nil' if exp_s is None else json.dumps(exp_s)
                data = f'[{system} {json.dumps(models)} {json.dumps(exp_c)} {subj_edn}]'
                proc.stdin.write(data + '\n')
                proc.stdin.flush()
                actual = json.loads(proc.stdout.readline())
                expected = oracle(reference, table, start, word, kind, end,
                                  binding='bound', contract=exp_c, subject=exp_s, stale=eff_stale)
                actual.pop('system-digest')
                mdig = actual.pop('model-digest')
                if eff_stale:
                    if mdig is not None:
                        raise AssertionError(('stale must have nil model-digest', data, mdig))
                elif not re.fullmatch(r'sha256:[0-9a-f]{64}', mdig or ''):
                    raise AssertionError(('bad bound model-digest', data, mdig))
                if actual != expected:
                    raise AssertionError((data, expected, actual))
                bound_counts[actual['result']] += 1

        # Verify legacy 2-tuple, old-vocab stale, and duplicate-row stale directly in bound mode.
        legacy_data = f'[{system} [["s0" {json.dumps(rows(reference))}]] {json.dumps(DIG_C2)} {json.dumps(DIG_SA)}]'
        proc.stdin.write(legacy_data + '\n')
        proc.stdin.flush()
        res = json.loads(proc.stdout.readline())
        if res.get('reason') != 'legacy-model-receipt':
            raise AssertionError(('expected legacy-model-receipt', res))

        old_vocab_data = f'[{system} [[{json.dumps(DIG_C1)} {json.dumps(DIG_SA)} "old-s" [["old-s" "old-i" "old-o" "old-s"]]]] {json.dumps(DIG_C2)} {json.dumps(DIG_SA)}]'
        proc.stdin.write(old_vocab_data + '\n')
        proc.stdin.flush()
        res = json.loads(proc.stdout.readline())
        if (res.get('result'), res.get('reason'), res.get('observed')) != ('defer', 'stale-contract', 0):
            raise AssertionError(('expected stale-contract on old vocab', res))

        dup_row = rows(reference)[0]
        dup_stale_data = f'[{system} [[{json.dumps(DIG_C1)} {json.dumps(DIG_SA)} "s0" {json.dumps([dup_row, dup_row])}]] {json.dumps(DIG_C2)} {json.dumps(DIG_SA)}]'
        proc.stdin.write(dup_stale_data + '\n')
        proc.stdin.flush()
        res = json.loads(proc.stdout.readline())
        if 'invalid' not in res:
            raise AssertionError(('expected invalid on duplicate stale rows', res))

    bound_total = sum(bound_counts.values())
    print(f'{total} legacy + {bound_total} bound cases agree with the Python oracle. legacy={dict(counts)} bound={dict(bound_counts)}')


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
