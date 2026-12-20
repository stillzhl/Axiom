# 0007 — Verification Record

Status: Verified (`2026-12-16`).

Implementation followed `specs/0001-offline-kernel/requirements.md` and `specs/0007-cl-meta-harness/{requirements,design,tasks,acceptance}.md`. The Clojure oracle implementation under `src/axiom/**` remained completely unmodified throughout development and verification.

## Native Binary & Build Verification

- Toolchain: SBCL `2.2.9.debian` (zero Quicklisp packages, zero JVM runtime dependency), system `libsqlite3.so.0` loaded at runtime via `sb-alien`, `/usr/bin/git`, `/usr/bin/curl`.
- Build command: `./scripts/axiom lang-spec --format json > /dev/null`
- Artifact check:
  - `file .cache/cl-out/bin/axiom` -> `.cache/cl-out/bin/axiom: ELF 64-bit LSB pie executable, x86-64, version 1 (SYSV), dynamically linked, interpreter /lib64/ld-linux-x86-64.so.2, BuildID[sha1]=f29b38989e533d92cea14762a2e70adf094f5da0, for GNU/Linux 3.2.0, stripped`
  - Size: `46,341,120` bytes
  - SHA-256: `sha256:bed492de98fb51051b1636e6da2068a4759059498b0ba766cb37810ff1e9c0d3`

## Latency Comparison (Warm `evaluate --input examples/synthetic-project/allow.edn`)

- Common Lisp native binary (`.cache/cl-out/bin/axiom`, 5 runs): median `8.19 ms` (min `8.05 ms`, max `9.01 ms`; runs `[8.76, 9.01, 8.19, 8.05, 8.1]`)
- Clojure JVM (`./scripts/clj -m axiom.cli`, 3 runs): median `3581.16 ms` (min `3567.03 ms`, max `3688.94 ms`; runs `[3567.03, 3581.16, 3688.94]`)
- Median speedup: `437.3x`

## Automated Test & Differential Parity Suites

- Common Lisp test suite (`./scripts/sbcl --script cl/test/run-tests.lisp`): exit `0`, `11 passed, 0 failed`:
  - `TEST-CANONICAL-SHA256-AND-UTF16`, `TEST-V1-ALLOW-SCENARIO-DIGEST`, `TEST-STRICT-READER-BOUNDS`, `TEST-AXL-BOUNDS-AND-QUASIQUOTE`, `TEST-K3-LOGIC-STRATIFICATION-AND-TAINT`, `TEST-V2-SYNTHETIC-EXAMPLES-QUARANTINE-AND-LOWERING`, `TEST-PURE-GIT-CAPABILITY-GATE-EXECUTE`, `TEST-SQLITE-STORE-LIFECYCLE`, `TEST-GIT-AND-RUNNER-ADAPTERS`, `TEST-GITHUB-AND-CHECKS-ADAPTERS`, `TEST-SUPERVISOR-FAKE-AND-PROCESS-PATHS`.
- Full Clojure + differential parity suite (`./scripts/clj -m axiom.test-runner`, including `axiom.cl-parity-test`): exit `0`, `Ran 320 tests containing 3017 assertions. 0 failures, 0 errors.`
  - Covers Spec `0001` (`validate`, `evaluate`, `status`, `next`, `explain`, error exits `4`/`5`, `--format json`), Spec `0002` bidirectional SQLite ledger + snapshot + bundle round-trips, Spec `0003` (`observe-git`, `digest`, `run` timeouts), Spec `0004` (`observe-github`, `check-pr`, `fixtures-pagination-failure.edn`), Spec `0005` (`gate`, `publish-check`, `policy-approve` supersede/duplicate), Spec `0006` (`run-task --adapter fake|process`, kernel-path guard, prompt-escape block), and Spec `0007` (`lang-spec`, `macroexpand`, `evaluate` `0`/`2`/`3`, `query`, `scaffold` -> `validate`, `lower-v1` -> Clojure `evaluate` matching `:decision/id "sha256:070bc167500b6b1300e3c15022b845b8b5ed2926bd9d4de3e8d70d4670ef50a2"`).
- Spec 0007 CLI gates wired into `./scripts/check` (`cl evaluate dist-consensus-allow: exit 0`, `dist-consensus-split-brain-deny: exit 2`, `dist-consensus-missing-trace-defer: exit 3`, `lower-v1: Clojure evaluator parity verified`, `query`, `scaffold` -> `validate`).

## Genuine Clojure Self-Hosting Governance Proof

- Command: `./scripts/clj -m axiom.cli run-task --task <task.edn> --adapter process` (supervised `/usr/bin/python3` worker writing `docs/self-hosting/spec-0007-cl-governance.md` inside an isolated worktree and running the pinned Common Lisp binary & test suite recipe)
- Recorded output:
  - `:task/id`: `"spec-0007-cl-governance-1"`
  - `:task/status`: `:completed`
  - `:patch/digest`: `"sha256:6b6611b416d18276b24fb5ee7d76cf770bf11ea4836eab88441b17bd19f71ab4"`
  - `:patch/evidence-digest`: `"sha256:c2df18b2e58730d8e64396e579306662576bd38666fbeefb9314319b96c20fbf"`
  - `:proposal/digest`: `"sha256:4c1f5ff0fe46f9bc9ce58724c744f061e15b9b5f8177d308822119536082c8db"`
  - `docs/self-hosting/spec-0007-cl-governance.md` byte content digest: `"sha256:4afab06b9a691b35a7c31cc5f098498a157d85bfef5ac10a3a05360d0a04d2ed"`
  - `:pr/published`: `true`, `:pr/reference`: `"synth-pr-6b6611b4"`

## Amendment A1 — Circuit Breaker Showcase (`examples/circuit-breaker/`)

- Walkthrough script (`./examples/circuit-breaker/run-walkthrough.sh`): exit `0` across all 5 stages:
  - Stage 1 (`01-bootstrap-defer.axl`): exit `3` (`:verdict :defer`), claim `"ev-claim-ready"` quarantined, `"t-1-state-machine"` eligible in `next`.
  - Stage 2 (`02-buggy-half-open-deny.axl`): exit `2` (`:verdict :deny`), `query --goal '[:half-open-stampede ?win]'` -> `"win-2"`, `query --goal '[:missed-retrip ?ptx]'` -> `"ptx-2"`.
  - Stage 3 (`src/circuit_breaker.py --self-test` & `03-verified-allow.axl`): `circuit-breaker self-test OK (unit, sim=250 seeds, prop=120 seeds, fault-matrix=2 campaigns)`, `evaluate` exit `0` (`:verdict :allow`, `:decision/id "sha256:0aa00225ec7c42c7bed0a2cc6c4b0ddf330ee8e63bd8499eccdc2194abefbebd"`), `explain` verified.
  - Stage 4 (`04-v1-lowered-allow.axl`): `lower-v1` evaluated identically by native `./scripts/axiom evaluate` and `./scripts/clj -m axiom.cli evaluate` (`exit 0`, `:decision/id "sha256:0d780575206d8255f508c8435c17fa8712810bdc9c4f9b522a8be644e5a648cd"`).
  - Stage 5 (`axiom run-task --task ... --adapter process`): exit `0`, `:task/id "cb-supervised-verify-1"`, `:task/status :completed`, `:patch/digest "sha256:dbbce107f254a6ac051de94ac46f179cfe8765ca1a80b01f6bdb8f89cae16004"`, `:pr/published true`.

## Boundary & Hygiene Checks

- `git diff main -- src/axiom/`: empty (Clojure reference untouched).
- Consumer-neutral scan across all Spec 0007 deliverables (`cl/`, `examples/synthetic-meta-harness/`, `examples/circuit-breaker/`, `test/axiom/cl_parity_test.clj`, `docs/meta-harness.md`, `docs/roadmap.md`, `docs/self-hosting/spec-0007-cl-governance.md`, `specs/0007-cl-meta-harness/`, `README.md`, `scripts/`): `0` matches.
- `./scripts/check` & `git diff --check`: exit `0` across all Specs `0001`–`0007` gates (`Ran 320 tests containing 3017 assertions. 0 failures, 0 errors.` + `CL Test Summary: 11 passed, 0 failed` + `circuit-breaker showcase: walkthrough & lower-v1 parity verified`).
