# 0021 — Verification Record

Status: **T1 pre-implementation spec and native Common Lisp / Canonical EDN models authored by `gemini-4-neon-high` (`:neon`, worker `spec0021-author`) and independently APPROVED in Round 2 by `carbon-reviewer-0021` (`gemini-4-carbon-high`, `:carbon`, board post `#56`); `T2`–`T4` implemented, verified locally (`AXIOM_REQUIRE_Z3=1 ./scripts/check` exit `0`), and independently audited (`PASS_WITH_MINOR_NOTES`, `0 P0`, `0 P1`) by `impl-verifier-0021` (`gemini-4-carbon-high`, `:carbon`, `#64`); ready for remote GitHub Actions CI & merge.**

## T1 Pre-Implementation Modeling & Documentation (2026-12-31)

- **Authoring model:** **`gemini-4-neon-high`** (family `:neon`, worker `spec0021-author`) on branch `feat/spec-0021-visual-failure-review` (branched from merged `main` at `5394b7a`, PR #65).
- **Implementation files modified during T1:** None (`git status -s` contains zero edits to `src/`, `test/`, or `scripts/`).
- Synced [`docs/roadmap.md`](../../docs/roadmap.md) (marked Spec 0020 / Order 3 merged via PR #65 `5394b7a`, added Spec 0021 / Order 4 as `Proposed` / `In progress`, updated immediate next slice to Order 4) and appended PR #65 merge + 4/4 Ubuntu/macOS CI status to [`specs/0020-define-completeness/verification.md`](../0020-define-completeness/verification.md).
- Authored Spec 0021 documents:
  - [`requirements.md`](requirements.md)
  - [`design.md`](design.md)
  - [`tasks.md`](tasks.md)
  - [`acceptance.md`](acceptance.md)
  - [`verification.md`](verification.md)
- Authored native Common Lisp pre-implementation verification models (dogfooding Spec 0019) and emitted static Canonical v1 EDN via `./scripts/axiom-dsl-emit`:
  - [`examples/visual-failure-review/models/01-bootstrap-defer.lisp`](../../examples/visual-failure-review/models/01-bootstrap-defer.lisp) -> [`examples/visual-failure-review/01-bootstrap-defer.edn`](../../examples/visual-failure-review/01-bootstrap-defer.edn)
  - [`examples/visual-failure-review/models/02-adversarial-counterexamples-deny.lisp`](../../examples/visual-failure-review/models/02-adversarial-counterexamples-deny.lisp) -> [`examples/visual-failure-review/02-adversarial-counterexamples-deny.edn`](../../examples/visual-failure-review/02-adversarial-counterexamples-deny.edn)
  - [`examples/visual-failure-review/models/03-verified-target-allow.lisp`](../../examples/visual-failure-review/models/03-verified-target-allow.lisp) -> [`examples/visual-failure-review/03-verified-target-allow.edn`](../../examples/visual-failure-review/03-verified-target-allow.edn)
  - [`examples/visual-failure-review/README.md`](../../examples/visual-failure-review/README.md)

## Independent Frontier Model Review Gate (CLEARED Before T2–T4)

### Round 1 Cross-Family Audit — `CHANGES_REQUESTED` (`carbon-reviewer-0021`, `gemini-4-carbon-high`, `:carbon`, `#53`)
- **Reviewer:** `carbon-reviewer-0021` pinned to **`gemini-4-carbon-high`** (distinct model family `:carbon` from authoring model `gemini-4-neon-high` `:neon`, strictly read-only, board post `#53`).
- **Independent Round-1 red-team result:** `556/556` Stage-3 probes blocked (`0` false accepts); `119/119` Stage-2 rules firing; verbatim helper & `.edn` re-emission parity verified.
- **Findings reported (`2 P0`, `3 P1`, `2 P2`) and remediated before Round 2:**
  - **`P0 #1` (Standalone module loaders, `spec-0004-github-test.lisp`, `axsys:` exports, and `T2` `:scope`):** Updated `requirements.md`, `design.md` §1, `tasks.md` T2, `acceptance.md` §4, and `defspec0021-harness` `T2-architecture-and-faults` `:scope` to register `src/architecture.lisp` and `src/faults.lisp` across all 4 loaders (`build.lisp`, `test/test-helper.lisp`, `scripts/axiom-dsl-emit`, `scripts/check-ledger-helper.lisp`) and `test/spec-0004-github-test.lisp` (`core-mod`, `strict-mod`, `:use #:cl` checks), and to export shared pure helpers (`label!`, `single-receipt!`, `pair-key`, `in-domain!`, `transition-outcome`, `outcome`, `tuple!`, `item`) from `src/system.lisp`.
  - **`P0 #2` (`:detect-fault` trailing steps `inject-at < len(inputs)` — Option A):** Updated `requirements.md` §4, `design.md` §2.3 & §3.3, `tasks.md` T2, `acceptance.md` §3, and `defspec0021-harness` (`:detect-fault-trailing-mismatch` case) so trailing steps `k = inject-at + 1 .. N` in `:detect-fault` MUST match the declared healthy transition `table[(state, inputs[k-1])]` from post-fault `state` (mismatch -> `:deny :wrong-fault-symptom` at step `k` with exact `expected` from `table`), closing both the trailing-step soundness hole and undefined replay `expected` outcome.
  - **`P1 #3` (Two-pass `validate-harness!` ordering):** Updated `design.md` §2.2 & §3.4 and `tasks.md` T2 to run a first pass validating every `:finite-system` obligation (`finite-obligation-shape!` + `axsys:validate-system!`) before `axarch:validate-architecture!` and Pass-2 obligations (`:fault-injection`), plus explicit `axsys:validate-system!` inside `validate-architecture!`, eliminating any `exit 5` risk on malformed `:finite-system` or out-of-order obligations.
  - **`P1 #4` (`visual-fault-gate` / `fault-injection-gate` guards, `check-refinement-links!`, and `:formal-proof` blobs):** Updated `design.md` §4.1, `tasks.md` T3, and `acceptance.md` §4 with fail-closed `supplied-p` guards against explicit `nil`/`+ax-nil+` on all optional `&key` args (defaulting `(inputs :from-blobs inputs-p)`), requiring `:reviewer` + `:history-campaign` whenever `:concrete` is supplied (`:reason :refinement-requires-review-and-histories`), emitting the 2-task `:review-required` DAG whenever `:reviewer` is supplied, rejecting `:reviewer` inside `:history-campaign`, and omitting `"proofs"` from `:json-row` `:blob-bindings`.
  - **`P1 #5` (`:finite-system` `requirement-violated` replay diff & `:reason :legacy-binding-forbidden`):** Updated `design.md` §2.3 & `tasks.md` T2 to look up failing `req` by `counterexample.id` in `system.requirements` for accurate `:output-mismatch` / `:end-mismatch` / `:trace-matched` diffs, and updated `requirements.md` §4, `design.md` §3.4, `tasks.md` T2, and `acceptance.md` §3 to add `"reason" (axv:kw "legacy-binding-forbidden")` to `finite-system-binding!` (`src/harness.lisp:268-270`).
  - **`P2 #1` (`axv:id-val-p` `1..128` cap, explicit `check-fault-injection` report sub-schemas, `:tolerate-fault` `:no-baseline`):** Aligned component/scenario IDs in `requirements.md` & `design.md` to `axv:id-val-p` (`1..128`), pinned exact schemas for `:missing` (all `2*M` pairs when `stale`), `:scenarios`, and `:counterexample` in `design.md` §3.3, and stated explicitly that both `:detect-fault` and `:tolerate-fault` require a healthy baseline (`:no-baseline`, `:defer`).
  - **`P2 #2` (Synthetic Mermaid node IDs, server-side `html-escape`, `cmd-review` guard ordering):** Updated `design.md` §4.2–4.3, `tasks.md` T3, and `acceptance.md` §4 to require synthetic sequential Mermaid IDs (`U0..Uk`, `C0..Cm`, `class C<i> failed`) + `diagram-label` + `show-aliases`, server-side `html-escape` for all non-JSON HTML text in `visual-review-html` and `diagnostic-html`, and `(reject-lisp-source! input-path)` strictly before `(load-blobs! blob-specs)` in `cmd-review`.

### Round-2 Author Re-Validation Evidence (2026-12-31, `gemini-4-neon-high`)

- **Shared helper & re-emission parity:** `defspec0021-harness` verified verbatim byte-for-byte identical (`44,723` bytes) across `01`/`02`/`03.lisp`; `./scripts/axiom-dsl-emit` re-emission matched checked-in `01`/`02`/`03.edn` byte-for-byte (`exit 0`, empty stdout).
- **`./scripts/axiom validate`:** exit `0` (`valid?: true`) on all three emitted `.edn` models.
- **Stage 1 (`01-bootstrap-defer.edn`):**
  - `evaluate` exit `3` (`:defer`), `26/26` obligations `:unknown`, `1` quarantined `:claim-asserted` event.
  - `next` eligible = `["T2-architecture-and-faults"]`, waiting = `["T3-dsl-cli-and-html-review", "T4-examples-and-gates"]`.
  - `agent-gate --protocol claude-stop-hook` -> `"block"`.
  - `contract/digest = sha256:86763ad070ffcff51ae71b959db12a56503c3e30035f6c09fd5e84146ed3c7f7`
  - `decision/id = sha256:9b15e8edb264809857af1306a7646f1e6ae3b9624eb40c6f59ee4e37e6814c0e`
- **Stage 2 (`02-adversarial-counterexamples-deny.edn`):**
  - `evaluate` exit `2` (`:deny`), `16` `:violated` / `10` `:satisfied` overriding all `10` green test/property/fault-matrix checkboxes, `1` quarantined `:claim-asserted` event.
  - **`120/120` (`47` `r-*` defect + `73` `m-*` missing-coverage) Horn rules verified firing** via `./scripts/axiom query` (`0` missing, `0` extra).
  - `agent-gate --protocol claude-stop-hook` -> `"block"`.
  - `contract/digest = sha256:f1bcd0bf89f61109216843e8a75fdc35789cc09511829d6fb83b931f140472b0`
  - `decision/id = sha256:46e22acfa670bfac12c3883300d4fc590f1bc32c77e9b66a90eb0b10a10b1168`
- **Stage 3 (`03-verified-target-allow.edn`):**
  - `evaluate` exit `0` (`:allow`), `26/26` obligations `:satisfied`, `1` quarantined `:claim-asserted` event ignored.
  - `agent-gate --protocol claude-stop-hook` -> `"approve"`.
  - `contract/digest = sha256:e80509a5700d9a9c598b029c1e3b4cb4175deda2e581efacf114e85fd85e0d19`
  - `decision/id = sha256:91e876e3c0e8a43e20a7074db695a509dba3d2fde4e2d4cbf2570d0c5a3a081f`
- **Exhaustive Stage-3 red-team probes (`459/459` blocked, `0` false accepts):**
  - `78/78` exhaustive single-fact-drop probes blocked (`0` droppable).
  - `370/370` exhaustive per-argument mutations across every non-probe-ID argument of all `78` Stage-3 facts blocked (`0` escaped).
  - `11/11` targeted red-team attacks blocked (passed=false, fresh=false, contract-digest tamper, low seed-count, spoofed derived rule-head, same-model review, same-family review, spoofed family label, whitespace model string, integer-as-model, incomplete observation).

### Round 2 Cross-Family Audit — **`APPROVED`** (`carbon-reviewer-0021`, `gemini-4-carbon-high`, `:carbon`, `#56`)
- **Reviewer:** `carbon-reviewer-0021` pinned to **`gemini-4-carbon-high`** (distinct model family `:carbon`, strictly read-only, board post `#56`).
- **Verdict:** **`APPROVED`** (`0 P0`, `0 P1`, `0 P2` open — all `7/7` Round-1 findings verified closed; pre-implementation review gate cleared for `T2`–`T4`).
- **Independent Round-2 machine verification & red-team summary (read-only in `/tmp`):**
  - Verbatim `defspec0021-harness` parity (`44,723` bytes) and byte-for-byte `./scripts/axiom-dsl-emit` re-emission parity verified across `01`/`02`/`03.edn`; `validate` exit `0` on all 3.
  - Stage 1 exit `3` (`:defer`, `next` eligible `["T2-architecture-and-faults"]`), Stage 2 exit `2` (`:deny`, `120/120` `47 r-* + 73 m-*` Horn rules verified firing via `axiom query`), Stage 3 exit `0` (`:allow`, `agent-gate` `"approve"`).
  - **`537/537` Stage-3 red-team probes blocked (`0` false accepts):** `78/78` single-fact drops + `448/448` per-argument & predicate-head mutations + `11/11` targeted co-existence/rule-head-spoof/evidence-tampering attacks.

## T2–T4 Implementation & Verification (2026-12-31)

- **T2 (Pure Architecture & Declarative Failure Injection Kernel):** Implemented `src/architecture.lisp` (`#:axiom.architecture` / `#:axarch`) and `src/faults.lisp` (`#:axiom.faults` / `#:axfault`), registered across `src/packages.lisp`, `build.lisp`, `test/test-helper.lisp`, `scripts/axiom-dsl-emit`, `scripts/check-ledger-helper.lisp`, `src/execute.lisp` (`+kernel-paths+`), and `test/spec-0004-github-test.lisp`; integrated into `src/harness.lisp` and `src/system.lisp`; covered by `test/spec-0021-arch-faults-test.lisp`.
- **T3 (Common Lisp DSL Verbs, CLI `review` / `--format html`, Self-Contained Offline HTML & Enhanced Markdown):** Implemented `defcomponent`, `defarchitecture`, `deffault-scenario`, `deffault-campaign`, `fault-injection-gate`, and `visual-fault-gate` in `src/dsl.lisp`; implemented pure offline `visual-review-html`, `diagnostic-html`, `review-markdown`, and enhanced `harness-markdown` in `src/review.lisp`; wired `evaluate --format html` and read-only `review` in `src/cli.lisp`; documented in `docs/meta-harness.md`; covered by `test/spec-0021-dsl-review-test.lisp`.
- **T4 (Runnable Example, E2E Acceptance Suite & CI Gate Wiring):**
  - Authored consumer-neutral runnable example [`examples/visual-failure-review/contracts/failover_service.lisp`](../../examples/visual-failure-review/contracts/failover_service.lisp) and deterministic offline probe [`examples/visual-failure-review/contracts/probe.py`](../../examples/visual-failure-review/contracts/probe.py) (`healthy`, `--broken-promotion`, `--surviving-fault`, `--trailing-fault-mismatch`, `--recovery-failed`, `--effect-leak`, `--stale-receipt`, `--missing-baseline`), and added runnable walkthrough to [`examples/visual-failure-review/README.md`](../../examples/visual-failure-review/README.md).
  - Authored [`test/test_visual_failure_review.py`](../../test/test_visual_failure_review.py) (`11/11` E2E unittest methods passing) covering the runnable failover example, BFS shortest replay + unreachable-state direct replay + C4 component/code routing, `:architecture` static validation & conditional `contract/digest` pinning, all 8 `:fault-injection` kinds & static/runtime contracts (including pre-staleness 4-tuple stale receipt against 5-tuple `:effects`), offline HTML CSP/advisory/JSON-escaping/zero-`innerHTML`/zero-external-URL & XSS/Mermaid escaping, `axiom review` `.lisp`/symlink non-execution before `load-blobs!`, `--format html` guards, `lang-spec`, and CL DSL fail-closed `nil` `&key` guards via `axiom-dsl-emit`.
  - Wired Spec 0021 static purity (`9` core modules + `:use #:cl`), `test/test_visual_failure_review.py`, verbatim `defspec0021-harness` + live `./scripts/axiom-dsl-emit` re-emission parity, `01`/`02`/`03` CLI gates, and `11/11` Stage-3 mutation probes into [`scripts/check`](../../scripts/check), and added `test/test_visual_failure_review.py` to `verify-macos` in [`.github/workflows/ci.yml`](../../.github/workflows/ci.yml).
- **Local Verification Results (2026-12-31):**
  - `AXIOM_REQUIRE_Z3=1 ./scripts/check` — **exit `0`** (pinned live Z3 `4.8.12`):
    - Common Lisp suite (`./scripts/sbcl --script test/run-tests.lisp`): **`122` passed, `0` failed (`3,371` assertions)**.
    - Python E2E & unit suites: **`112/112` tests passed** (`11/11` in `test/test_visual_failure_review.py`, `101/101` across Spec `0011`–`0020` suites) plus `1,527` refinement oracle cases and `68,544` legacy + `612` bound oracle cases.
    - Spec 0021 static purity (`9` core modules + `:use #:cl`): passed.
    - Spec 0021 CL/EDN meta-harness gates (`defspec0021-harness` verbatim parity, `./scripts/axiom-dsl-emit` byte-for-byte parity on `01`/`02`/`03.edn`, `defer=3/next`, `deny=2`, `allow=0/approve`, `11/11` Stage-3 mutation probes): passed.
  - Simulated macOS Z3-free `PATH`: `python3 -I test/test_visual_failure_review.py -v` exited **`0`** when `AXIOM_REQUIRE_Z3` is unset, and failed closed (**exit `1`**) when `AXIOM_REQUIRE_Z3=1`.

## Independent Post-Implementation Audit (`impl-verifier-0021`, `gemini-4-carbon-high`, `:carbon`, `#64`)

- **Auditor:** `impl-verifier-0021` pinned to **`gemini-4-carbon-high`** (distinct model family `:carbon`, strictly read-only, board post `#64`).
- **Verdict:** **`PASS_WITH_MINOR_NOTES`** (`0 P0`, `0 P1`, `2` non-blocking `P2` notes: optional multi-model `:fault-injection` advisory routing tightening when two `:finite-system` obligations share input names, and cleaning untracked `test/__pycache__/` before committing).
- **Independent verification & red-team summary:** audited all 19 modified and 7 added files, confirmed `AXIOM_REQUIRE_Z3=1 ./scripts/check` (`exit 0`, `122/122` CL tests / `3,371` assertions, `112/112` Python tests, `9`-module pure `:use #:cl` scans), verified C4 `:architecture` 64/65 component bounds, `:code` boundaries, diamond-graph BFS tie-breaking, unreachable-state direct replay, `requirement-violated` diffs, all 8 `:fault-injection` kinds & 32/4096 step budgets, Option-A `:detect-fault` post-fault state-branching trailing-step checks, `:tolerate-fault` continuity, pre-staleness 4-tuple `:stale-contract`, two-pass `validate-harness!` ordering, HTML CSP/advisory/JSON escaping/zero-`innerHTML`/zero-external-URL, synthetic Mermaid IDs, 2-hop `.lisp` symlink rejection before `load-blobs!`, and simulated macOS Z3-free `PATH`.
- **Remote CI / Merge:** Pushed for GitHub Actions Ubuntu + macOS CI and merge upon green CI per owner authorization.
