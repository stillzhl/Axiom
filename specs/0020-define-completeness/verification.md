# 0020 — Verification Record

Status: **T1 authored (`gemini-4-neon-high`, family `:neon`) and independently APPROVED in Round 2 by a distinct frontier model family (`carbon-reviewer-0020`, `gemini-4-carbon-high`, family `:carbon`, board post `#41`); `T2`–`T4` implementation authorized and in progress.**

## T1 Pre-Implementation Modeling & Documentation (2026-12-31)

- **Authoring model:** **`gemini-4-neon-high`** (family `:neon`, worker `spec0020-author`) on branch `feat/spec-0020-define-completeness` (branched from merged `main` at `16e3f05`, PR #64).
- **Implementation files modified during T1:** None (`git diff --stat` at T1 gate approval contained zero edits to `src/`, `test/`, or `scripts/check`).
- Synced [`docs/roadmap.md`](../../docs/roadmap.md) (marked Spec 0019 / Order 2 merged via PR #64 `16e3f05`, added Spec 0020 / Order 3 as `Proposed` / `In progress`, updated immediate next slice to Order 3) and recorded PR #64 merge + 4/4 Ubuntu/macOS CI status in [`specs/0019-lisp-project-dsl/verification.md`](../0019-lisp-project-dsl/verification.md).
- Authored Spec 0020 documents:
  - [`requirements.md`](requirements.md)
  - [`design.md`](design.md)
  - [`tasks.md`](tasks.md)
  - [`acceptance.md`](acceptance.md)
  - [`verification.md`](verification.md)
- Authored native Common Lisp pre-implementation verification models (dogfooding Spec 0019) and emitted static Canonical v1 EDN via `./scripts/axiom-dsl-emit`:
  - [`examples/define-completeness/models/01-bootstrap-defer.lisp`](../../examples/define-completeness/models/01-bootstrap-defer.lisp) -> [`examples/define-completeness/01-bootstrap-defer.edn`](../../examples/define-completeness/01-bootstrap-defer.edn)
  - [`examples/define-completeness/models/02-adversarial-counterexamples-deny.lisp`](../../examples/define-completeness/models/02-adversarial-counterexamples-deny.lisp) -> [`examples/define-completeness/02-adversarial-counterexamples-deny.edn`](../../examples/define-completeness/02-adversarial-counterexamples-deny.edn)
  - [`examples/define-completeness/models/03-verified-target-allow.lisp`](../../examples/define-completeness/models/03-verified-target-allow.lisp) -> [`examples/define-completeness/03-verified-target-allow.edn`](../../examples/define-completeness/03-verified-target-allow.edn)
  - [`examples/define-completeness/README.md`](../../examples/define-completeness/README.md)

## Independent Frontier Model Review Gate (CLEARED Before T2–T4)

### Round 1 Cross-Family Audit — `CHANGES_REQUESTED` (`carbon-reviewer-0020`, `gemini-4-carbon-high`, `:carbon`)
- **Reviewer:** `carbon-reviewer-0020` pinned to **`gemini-4-carbon-high`** (distinct model family `:carbon` from authoring model `gemini-4-neon-high` `:neon`, board post `#37`).
- **Findings reported and remediated before Round 2:**
  - **P0 #1 (Completeness-mode `:rejections` / `:strict?` / `:no-rejections` consistency):** Updated `requirements.md` §2, `design.md` §2.1 & §2.3, `tasks.md` T2, `acceptance.md` §1, and `defspec0020-harness` so EVERY `(completeness-mode-p system)` contract requires `:rejections` (`:invalid :missing-rejection-rules`), `:strict? false` combined with any completeness field fails closed (`:invalid :contradictory-strict-flag`), and non-empty `:rejections` combined with `:category :no-rejections` fails closed (`:invalid :contradictory-no-rejections-exclusion`).
  - **P0 #2 (CL `nil` vs `false` override & strict sequence coercion in `src/dsl.lisp`):** Updated `design.md` §5, `tasks.md` T3, and `acceptance.md` §4/§5 so `defcompleteness` (`"strict?"`) and `defproof-law` (`"premise-witness?"`) require `(eq val axv:+true+)` whenever the key is present (rejecting `nil`/`+ax-nil+`, `+ax-false+`, and non-booleans), and specified `%coerce-strict-seq->ax-vec` (rejecting `nil`/`+ax-nil+`, maps, sets, scalars) for explicit `performs` `effects`, `:assumptions`, and `defharness` `:exclusions`.
  - **P1 #3 (4 live red-team bypasses on `03-verified-target-allow.edn`):** Added allow-listed `#(:known-frontier-model ?model ?family)` binding exact model strings to their true family (closing model-family spoofing, whitespace strings, and non-string integers simultaneously) and pinned exact `:reason` keywords (`:invalid-transition-arity`, `:unknown-effect`, `:duplicate-effect`) across `design.md` §2.4, `acceptance.md` §1, and both `r-eff-*` and `h-eff-*` (removing the `?_` wildcard).
  - **P1 #4 (Vacuous candidate invariant premise -> `:candidate-status :vacuous`):** Updated `requirements.md` §4, `design.md` §2.6, `tasks.md` T2, `acceptance.md` §3, and `defspec0020-harness` to track `cand-matched` in `axsys:check` and emit `:candidate-status :proved` only when `(plusp cand-matched)`, `:vacuous` when complete/fresh with `(zerop cand-matched)`, `:violated` on counterexample, and `:unproved` otherwise.
  - **P1 #5 (Markdown empty-sorts witness, literal escaping & `together` grouping):** Updated `requirements.md` §7, `design.md` §4.2 & §5, `tasks.md` T3, `acceptance.md` §4/§5, and `defspec0020-harness`: format empty `{}` witness as `` `(no variables)` `` (never `` `` ``); escape all `:assumptions`, invariant expressions, and exclusion cells via `system-text` (`:literal t`) and harden `%md-code` in `src/dsl.lisp`; include `"assumptions"` in `show-declarations`'s `together` check; render `- **Premise witness**` for both live runs and verified offline proof evidence.
  - **P2 #1–3:** Explicitly documented ordered unique effect vectors (`["wal" "reply"] != ["reply" "wal"]`) + `performs` usage for `:effects` systems; permitted `:is-rejection?` directly in `:bool` positions while enforcing distinct domain sorts (rejecting cross-domain field comparisons and unanchored literal-to-literal string comparisons); passed `eff-model` in `(make-classification "continue" "premise-sat" eff-model)` and included `"premise-witness" axv:+nil+` in the unpinned S7 branch; added `Evaluated over observed trace facts only.` under `## Trace invariants` and added `src/smt.lisp` and `src/relation.lisp` to `axexec:+kernel-paths+`.

### Round 2 Cross-Family Audit — **`APPROVED`** (`carbon-reviewer-0020`, `gemini-4-carbon-high`, `:carbon`)
- **Reviewer:** `carbon-reviewer-0020` pinned to **`gemini-4-carbon-high`** (distinct model family `:carbon`, board post `#41`, strictly read-only).
- **Verdict:** **`APPROVED`** — all `8/8` Round-1 findings closed with zero regressions or new bypasses; pre-implementation review gate cleared for `T2`–`T4`.
- **Independent machine-validation & red-team evidence (read-only in `/tmp`):**
  - **Shared helper & re-emission parity:** `defspec0020-harness` verified verbatim byte-for-byte identical (`64,328` bytes) across all 3 `.lisp` files; `./scripts/axiom-dsl-emit` re-emission matched checked-in `01`/`02`/`03.edn` byte-for-byte (`exit 0`, empty stdout).
  - **`./scripts/axiom validate`:** exit `0` (`valid?: true`) on all three emitted `.edn` models.
  - **Stage 1 (`01-bootstrap-defer.edn`):** `evaluate` exit `3` (`:defer`), `26/26` obligations `:unknown`, `1` quarantined `:claim-asserted` event, `next` eligible = `["T2-completeness-kernel"]`, waiting = `["T3-dsl-and-review", "T4-examples-and-gates"]`, `agent-gate` `"block"`, `decision/id = sha256:b21c30ea8a698b732d63989632312c97e6d5887a30332e3b3d0e058cfbc1f49a`.
  - **Stage 2 (`02-adversarial-counterexamples-deny.edn`):** `evaluate` exit `2` (`:deny`), `16` violated / `10` satisfied overriding all `10` green checkboxes, **`186/186` (`108` `r-*` defect + `78` `m-*` missing-coverage) Horn rules verified firing** via `./scripts/axiom query` (`0` missing, `0` extra), `agent-gate` `"block"`, `decision/id = sha256:f23fd0a6c836048b12d824e674c7d9dfb1dd0d052d6d66176806d64a89092e4d`.
  - **Stage 3 (`03-verified-target-allow.edn`):** `evaluate` exit `0` (`:allow`), `26/26` obligations `:satisfied`, `1` quarantined `:claim-asserted` event ignored, `agent-gate --protocol claude-stop-hook` `"approve"`, `decision/id = sha256:4b48726719e6b63272876f874fee0cc32a7892fa6ecd600ab651ba81dff46450`.
  - **Exhaustive Stage-3 red-team probes (`501/501` blocked, `0` false accepts):** `83/83` exhaustive single-fact-drop probes blocked (`droppable=[]`) + `391/391` exhaustive per-argument mutations across every non-probe-ID argument of all `83` Stage-3 facts blocked (`escaped=[]`) + `27/27` targeted Round-1 & Round-2 red-team attacks blocked.

## T2–T4 Implementation & Verification

- In progress following Round-2 cross-family approval (`#41`).
