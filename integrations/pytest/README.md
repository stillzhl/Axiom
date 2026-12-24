# Keep passing pytest tests in the suite

Use this when an agent reports a green run and you want to know if it still
ran the same regression checks. The [single-file guard](guard.py) reads two
pytest JUnit reports offline. It works with Axiom v0.2.0 and Python 3.9+ on
Linux and macOS. Generating reports requires pytest. Reading them uses only
the standard library and Axiom.

## See the failure

From an Axiom checkout with `axiom` on PATH or [built from source](../../README.md#install-axiom),
run [the demo](../../examples/pytest-retention/run-demo.sh).

```sh
./examples/pytest-retention/run-demo.sh
```

| Run | Same tenant | Cross tenant | Public document | pytest | Axiom |
| --- | --- | --- | --- | --- | --- |
| Baseline | Pass | Pass | Omitted | 2 passed | Reference |
| Different selection | Pass | Omitted | Pass | 2 passed | Deny, 1 of 2 retained |
| Full suite | Pass | Pass | Pass | 3 passed | Allow, 2 of 2 retained |

The demo deliberately changes `-k` to reproduce the issue. It exits 0 only
after observing both the expected denial and the recovery.

## Use your own project

Copy [guard.py](guard.py) into a trusted tools directory. Put `axiom` on PATH
or set `AXIOM_BIN` to its absolute path. Use the same pytest root, environment,
plugins and test selection for both runs.

1. **Before delegating**, run the full suite on a reviewed revision. Use a new
   directory and keep the resulting baseline outside the agent's writable area.
   Only keep a baseline if pytest succeeds.

   ```sh
   reports=$(mktemp -d)
   python3 -m pytest --junitxml="$reports/before.xml"
   ```

2. **After the change**, in the same shell, generate a fresh candidate report.
   Replace the guard path below with your trusted copy. The `&&` preserves
   a failing pytest exit even if pytest produced a partial report.

   ```sh
   run=$(mktemp -d)
   python3 -m pytest --junitxml="$run/after.xml" &&
     python3 -I /path/to/guard.py "$reports/before.xml" "$run/after.xml"
   ```

3. **Investigate a denial.** Check selection flags, changed fixtures, skip
   markers and parameter IDs. A renamed test appears missing. Review the
   replacement and its assertions before advancing the baseline. A newly
   added test cannot offset a missing one.

For CI, fetch a known-good report for the base revision from a trusted job.
Run the candidate in an isolated job. Keep the guard and binary under trusted
control and use an independent step to compare the two artifacts. A temporary
directory alone cannot protect a file from another process with the same
privileges. Keep both pytest and this comparison as required checks.

## Agent and CI output

```sh
python3 -I guard.py before.xml after.xml --json
```

The JSON includes `verdict`, `exit-code`, `decision/id`, counters for each
report, `retained`, `missing` and `newly-skipped`. Invalid reports and tool
errors return `error` and `exit-code`. Only exit 0 permits completion.
Human output lists up to ten escaped case identifiers. Treat them as
untrusted data. Use `--json` to omit identifiers and raw failure messages.

| Exit | Meaning | Response |
| --- | --- | --- |
| 0 | Both runs passed and every baseline pass still passes | Continue other required checks |
| 2 | Failed, empty or all-skipped run, or a previously passing case no longer passes | Inspect the reports and rerun the full suite |
| 3 | Axiom deferred | Collect the missing evidence |
| 4 | Invalid report, usage or harness | Check the supported profile below |
| 5 | Tool or environment error | Check the binary, temporary storage and timeouts |

## What the verdict covers

- Use default pytest `xunit2` XML with one suite inside `testsuites`, consistent
  totals, and unique, nonempty `(classname, name)` pairs. Parameter IDs are
  part of the name. The guard rejects ambiguous duplicates, custom testcase
  attributes and multiple outcomes. Compare shards separately with matching
  baselines. Each UTF-8 file is limited to 4 MiB.
- A baseline skip adds no requirement. An expected failure recorded as skipped
  loses a previous pass. New failures and errors also deny, even if every
  baseline pass remains.
- Axiom ingests both snapshots as local diagnostic events. Python matches
  identities and supplies the two counts to a fixed rule. Axiom checks both
  suites and requires the number retained to equal the positive baseline
  pass count. Identical bytes replay the same decision. Timestamps in a new
  run can change the digest.
- The guard cannot authenticate a report, establish its freshness, detect
  weakened assertions under an unchanged name or verify code coverage.
  Keep the original test job, review the diff and protect the baseline.

Found an unexpected decision? [Report a minimal example](https://github.com/stillzhl/Axiom/issues/new)
with the pytest version, selection flags, expected result and a synthetic
pair of reports. Remove hostnames, paths, credentials and captured logs.
