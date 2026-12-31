# 0019 — Verification Record

Status: **T1–T4 implemented and locally verified via `./scripts/check` (pre-implementation cross-family review gate cleared by `carbon-reviewer` `gemini-4-carbon-high` `:carbon`; push CI and human PR approval remain separate).**

## T1 Pre-Implementation Modeling & Documentation

- **Authoring model:** **`gemini-4-neon-high`** (family `:neon`, coordinator + `spec0019-author`) on branch `feat/spec-0019-lisp-project-dsl` (branched from merged `main` at `8b6f05d`, PR #63).
- Updated [`docs/roadmap.md`](../../docs/roadmap.md) with accurate commit/PR dates and consistent honest status labels for Specs `0011`–`0018`, both `v0.1.0` and `v0.2.0` release tags, the consumer-neutral 2027 Product Roadmap (Orders 1–6), the human-readable & programmable harness principle, and the `.axl` deprecation / Common Lisp pivot.
- Authored Spec 0019 documents:
  - [`requirements.md`](requirements.md)
  - [`design.md`](design.md)
  - [`tasks.md`](tasks.md)
  - [`acceptance.md`](acceptance.md)
  - [`verification.md`](verification.md)

## Independent Frontier Model Review Gate (Cleared Before T2–T4)

### Round 1 — `CHANGES_REQUESTED` -> `APPROVED_WITH_MINOR_NOTES` (`spec0019-reviewer`, `gemini-4-neon-xhigh`)
- Reviewer: `spec0019-reviewer` pinned to **`gemini-4-neon-xhigh`** (distinct model tier, same `:neon` family as author `gemini-4-neon-high`; recorded honestly).
- Findings reported (board post `#2`):
  - **P0 #1–#4:** `--blob`/`blob-digests` `decision/id` equivalence vs trust-split contradiction + `inspect-markdown` round-trip bug; 6-way disjointness vs 5 Canonical v1 strict-data digests + fail-closed `(lst)`/`(sym)` rejection; `:/` EDN reader round-trip (`src/reader.lisp:204`) + `(axv:make-kw nil "/")`; `defrule`/`definvariant` CL macro semantics.
  - **P1 #5–#9:** `scripts/axiom-dsl-emit` upfront read-all-before-eval / `--noinform` / `sb-ext:*posix-argv*` / module load list / atomic `--output`; symlink-aware `reject-lisp-source!` before `load-blobs!` + `check-relation` + native `.edn` `cmd-query`; `json-parse` / `blob-get` / `stdlib/prelude.axl` defaults parity; 12 adversarial bypasses in `03-verified-target-allow.axl`; `docs/roadmap.md` dates, status labels, `v0.2.0` tag, and consumer neutrality.
  - **P2 notes:** non-v2 `inspect-markdown` behavior and raw harness emission (`:contract-digest :auto` preserved).
- Round-1 remediation re-checked by `spec0019-reviewer` (`gemini-4-neon-xhigh`, board post `#6`: `APPROVED_WITH_MINOR_NOTES`, plus 2 non-blocking P3 notes: `axrel:compile-model` typo fix in `design.md` and calling `validate-blob-bindings!` inside `axh:validate-harness!`).

### Round 2 Cross-Family Audit — `CHANGES_REQUESTED` -> **`APPROVED`** (`carbon-reviewer`, `gemini-4-carbon-high`)
- Reviewer: `carbon-reviewer` pinned to **`gemini-4-carbon-high`** (distinct model family `:carbon` from authoring model `gemini-4-neon-high` `:neon`).
- Initial cross-family findings reported (board post `#7`), all remediated in `#9`:
  - **P0 #1 (Provenance honesty):** Corrected mislabeled author model (`gemini-carbon-high` -> `gemini-4-neon-high`, family `:neon`) in `verification.md` and `02`/`03` `:review-gate-eval` facts, and added explicit distinct model-family enforcement (`:neon` vs `:carbon`) in `:review-gate-eval`.
  - **P0 #2 (`defrule`/`definvariant` clause grammar):** Extended `rewrite-cl-clause` to permit `(set-of ...)`, `(dict ...)`, `(vec ...)`, `(kw ...)`, `(bool ...)`, and `(val expr)` with cross-package case-insensitive symbol-name matching, and changed `definvariant` to `(&rest opts)` (failing closed `:invalid` on unknown/odd options).
  - **P0 #3 (Unified `:from-blobs` vs `--blob` pre-embedding):** Added `axdsl:*blobs-supplied-p*` so `defharness` resolves `:blob-bindings` automatically when `scripts/axiom-dsl-emit` is invoked with `--blob`, while keeping declarative `:blob-bindings` during zero-blob static emission.
  - **P1 #4 (Trust boundary & kernel protection):** Specified relative symlink resolution against `(dirname current-path)` + fail-closed exit `4` on symlink loops / >16 hops; rejected `--blob` on ALL non-`.axl` inputs lacking matching `:blob-bindings` (including non-v2 `.edn` suites/scenarios); invoked `validate-blob-bindings!` inside `axh:validate-harness!` (also closing `#6` P3 #2); added `src/dsl.lisp` and `scripts/axiom-dsl-emit` to `+kernel-paths+` in `src/execute.lisp`.
  - **P1 #5 (CL struct truthiness & string helpers):** Exported `ax-keys`, `ax-vals`, `ax-contains?`, `ax-truthy?`, `ax-str`, `ax-string-val`, `ax-int-val`, `dsl-error`, and recursive `->ax` over nested CL simple-vectors.
  - **P1 #6 (12 fresh red-team `.axl` bypasses):** Closed all 12 bypasses in `examples/lisp-project-dsl/{01,02,03}-*.axl` (4 `:pure-core` modules `dsl`/`reader`/`harness`/`kernel-v1` + `:offline-evaluator` `cli`; all 11 allow-listed CLI commands; `:two-form-read-eval` + 3 `.edn` `--blob` anti-spoof probes; all 11 flagship verdict scenarios + 2 bound mutation controls; `sha256-digest-checked` 64-hex verification + `sha256:` hex-start prefix check; cross-verdict `decision/id` disjointness, `contract/digest != decision/id`, cross-example `contract/digest` distinctness; distinct model-family + non-blank review gate).
  - **P2/P3 notes:** Fixed `axrel:compile-model` (`#6` P3 #1), documented `query` usage/catalog update (`src/cli.lisp:76`, `src/harness.lisp:1747`), and documented upfront read-all in `AXIOM.DSL.USER` without top-level `(in-package ...)`.
- **Final cross-family verdict (board post `#10`): `APPROVED` — pre-implementation review gate CLEARED for `T2`–`T4`.**

### Independently Confirmed T1 Machine-Validation Results (Author + `carbon-reviewer`)
- **Macro parity:** `defspec0019-harness` verified byte-for-byte identical (`46,109 bytes` / `46,110` with trailing newline) across `01-bootstrap-defer.axl`, `02-adversarial-counterexamples-deny.axl`, and `03-verified-target-allow.axl`.
- **`axiom validate`:** exit `0` (`valid?: true`) on all three models.
- **Stage 1 (`01-bootstrap-defer.axl`):** `evaluate` exit `3` (`:defer`), `24/24` obligations `:unknown`, `1` quarantined `:claim-asserted` event, `next` eligible = `["T2-pure-lisp-dsl"]`, waiting = `["T3-non-exec-and-emitter", "T4-equivalence-and-ci"]`, `decision/id = sha256:7bb1e8fbd19cd3cc6e299b551ba7fefc82060c0ead4dcdfa9d07d54e9be87234`.
- **Stage 2 (`02-adversarial-counterexamples-deny.axl`):** `evaluate` exit `2` (`:deny`), `15` violated obligations (`14` trace invariants + `ob-spec0019-gate-proved`) overriding `9` green test/property/fault checkboxes, **`120/120` defect & missing-coverage rules verified firing by exact `proof/rule`** via `axiom query` (`0` missing, `0` vacuous), `decision/id = sha256:ea3118e52780f8e1f1e812ae69fccc798846eaa2d2b266f4473e01fb6e05a610`.
- **Stage 3 (`03-verified-target-allow.axl`):** `evaluate` exit `0` (`:allow`), `24/24` obligations `:satisfied`, `1` quarantined `:claim-asserted` event, `agent-gate --protocol claude-stop-hook` `"approve"`, deterministic replay `decision/id = sha256:b9fcc800b13e2e78257c9c80a9163133c76f79f21e62ad178b43e84bc84c09cc`.
- **Independent red-team mutation verification against Stage 3 (`carbon-reviewer`, `#10`):** **`86/86` adversarial mutations blocked** — **`70/70` exhaustive single-fact-drop probes blocked** (`droppable = []`, proving every single Stage-3 fact is load-bearing) + **`16/16` targeted red-team mutation probes blocked** (covering all 12 Round-2 bypass scenarios, rule-head spoof -> exit `4`, and empty Domain-1 `:facts []` -> `T2` `:deny`). Author also verified `48/48` probes and `./scripts/check` exit `0` (`86` CL suites / `2,162` assertions + all `0001`–`0018` gates green).

## T2–T4 Implementation & Local Verification (2026-12-31)

- **Scope delivered on branch `feat/spec-0019-lisp-project-dsl`:**
  - **T2 (`src/packages.lisp`, `src/reader.lisp`, `src/dsl.lisp`, `build.lisp`, `test/spec-0019-dsl-test.lisp`):** Pure Common Lisp authoring package `#:axiom.dsl` (`#:axdsl`, `:use #:cl` only, zero I/O, zero host `eval`/`load`/`compile`), `#:axiom.dsl.user`, `:/` EDN reader round-trip fix, 6-way value disjointness / 5 Canonical v1 strict-data digests + fail-closed `(lst)`/`(sym)` rejection, full `stdlib/prelude.axl`-parity domain verbs & `defrule`/`definvariant` CL macros, `*blobs-supplied-p*` pre-embedding mode, and pure `emit-edn`/`emit-json`/`contract-digest`/`inspect-markdown` (for both v2 harnesses and non-v2 strict data).
  - **T3 (`src/harness.lisp`, `src/cli.lisp`, `src/execute.lisp`, `scripts/axiom-dsl-emit`, `docs/meta-harness.md`, `README.md`):** Static `validate-blob-bindings!` and pure `resolve-blob-bindings!` (stripping `:blob-bindings` prior to `input/digest` hashing and failing closed exit `4` on undeclared/spoofed `--blob` flags on both v2 and non-v2 `.edn` inputs); symlink-aware `reject-lisp-source!` running BEFORE `load-blobs!` across all 11 offline evaluator commands (including `check-relation --model/--rows`) plus `read-input-text`; native `.edn` support in `cmd-query`; `src/dsl.lisp` and `scripts/axiom-dsl-emit` protected in `+kernel-paths+`; hardened authoring emitter `scripts/axiom-dsl-emit` (upfront read-all under `*read-eval* nil` + fresh readtable in `AXIOM.DSL.USER` before form 1, `--noinform`/`--end-toplevel-options`, bounded regular-file/UTF-8 reads, atomic symlink-refusing `--output`); structured `:axl-deprecation` metadata in `axiom lang-spec` and `.axl` deprecation docs in `docs/meta-harness.md` and `README.md`.
  - **T4 (`examples/lisp-project-dsl/contracts/{pool,service,pass,refined}.lisp`, `examples/lisp-project-dsl/README.md`, `test/test_lisp_dsl.py`, `scripts/check`):** All four flagship Common Lisp contracts, walkthrough documentation, comprehensive 22-test equivalence/security/inspectability/hardening Python suite, and CI gate wiring in `scripts/check`.
- **Local verification evidence (Ubuntu 24.04 VM, SBCL 2.2.9, Z3 4.8.12, Python 3.12):**
  - `./scripts/sbcl --script test/run-tests.lisp`: **95 passed, 0 failed (2,384 assertions)**, **0 SBCL compiler warnings** (including all 9 new `SPEC0019-*` CL test suites).
  - `./scripts/sbcl --script build.lisp`: `.cache/cl-out/bin/axiom` compiled cleanly (exit `0`).
  - `python3 -I test/test_lisp_dsl.py -v`: **22 passed, 0 failed** with live Z3 `4.8.12`, plus Z3-absent `PATH` verification of `test_03_slash_keyword_roundtrip_and_prove` (`exit 5`, `reason: "missing-solver"` confirming clean `:/` EDN parse/validation without Z3).
  - `./scripts/check`: exit `0` across all Spec `0001`–`0019` gates, including static purity (`src/dsl.lisp`, `src/reader.lisp`, `src/harness.lisp`, `src/kernel-v1.lisp`) and CLI non-execution (`src/cli.lisp`) scans, `examples/lisp-project-dsl/{01,02,03}-*.axl` (`defer=3`, `deny=2`, `allow=0`, verbatim `46,111`-byte macro parity), and `10/10` Stage-3 mutation probes blocked.
  - **Post-implementation verifier & CI remediation:**
    - `impl-verifier` (`#25`): fixed P0 symlinked directory component + `..` hop bypass in `reject-lisp-source!` (`src/cli.lisp`, POSIX component-by-component resolution), P2 CL wildcard (`[`/`]`/`*`/`?`) native path handling in `scripts/axiom-dsl-emit` (`sb-ext:parse-native-namestring`), and P2 explicit-blob `system-gate`/`bound-system-gate`/`%reviewed-system` handling under `--blob` (`src/dsl.lisp`).
    - GitHub CI (`verify` / `verify-macos` on `9a711fb`): fixed macOS `/var -> /private/var` false-positive symlink loop in `reject-lisp-source!` (`src/cli.lisp`, keying `seen-symlinks` on `(cand-path . remaining)` with Linux-reproducible prefix-alias + true-loop regression tests in `test/spec-0019-dsl-test.lisp`) and fixed the Z3-absent branch of `test_03_slash_keyword_roundtrip_and_prove` in `test/test_lisp_dsl.py` to expect standalone `axiom prove` exit `5` (`missing-solver`).
- **Separate / remaining gates:** Push CI on GitHub Actions (`ubuntu-24.04` + `macos-15`) and independent human PR review/approval remain separate from local verification.
