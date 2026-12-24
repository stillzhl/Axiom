# 0011 — Keep previously passing pytest tests green

The owner asked for practical value for developers working with coding agents.
This slice is an implementation choice informed by the pytest use case in
[#53](https://github.com/stillzhl/Axiom/issues/53) and the
[workflow bridges](../0009-agent-workflow-bridges/requirements.md).
It covers pytest's built-in JUnit output. CTRF ingestion remains open.
No separate design approval, consumer trial or milestone sign-off is claimed.

- Compare a trusted baseline with a fresh candidate, offline, using Python's
  standard library and the released Axiom v0.2.0 CLI. No kernel changes,
  repository writes, policy authoring, test execution or API keys required.
- Require two successful, nonempty runs. Every previously passing
  `(classname, name)` pair must still pass. Extra passes cannot compensate
  for a lost one. Previously skipped cases may stay skipped.
- Explain regressions to the developer. Provide a bounded machine result for
  agents and CI with deterministic decision identity and fail-closed exits.
- Limit the claim to local reports. The caller controls provenance, runner
  status and freshness. Test identity cannot establish assertion strength.
