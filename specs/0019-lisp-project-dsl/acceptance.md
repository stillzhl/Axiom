# 0019 — Acceptance Criteria

All acceptance checks below must pass locally via `./scripts/check` before Spec 0019 can be marked verified.

## 1. Pure Common Lisp Authoring, Value Disjointness & `:/` Round-Trip

| Case | Expected outcome |
| --- | --- |
| `src/dsl.lisp` static purity check | `:use #:cl` only; zero I/O packages/calls; zero `cl:eval`, `cl:load`, `cl:compile`, `cl:compile-file`, or reader eval |
| 6-way value disjointness (`+ax-nil+`, `+ax-false+`, `#()`, `(lst)`, `(set-of)`, `(dict)`) | Six mutually unequal values under `axv:ax-equal` and six distinct `axc:edn-str` renderings (`nil`, `false`, `[]`, `()`, `#{}`, `{}`) |
| 5 Canonical v1 strict-data digests & fail-closed list/symbol rejection | `+ax-nil+`, `+ax-false+`, `#()`, `(set-of)`, `(dict)` yield 5 distinct Canonical v1 encodings and 5 distinct SHA-256 digests; `(lst ...)` and `(sym ...)` fail closed (`:invalid`) in `axv:check-strict-data!`, `emit-edn`, `emit-json`, and `axc:digest` |
| Keyword lowering & `:/` EDN round-trip (`:schema/version`, `:/`, `:>=`, `(kw "Exact" "Case")`) | Exact Canonical v1 keyword match (`:/` -> `(axv:make-kw nil "/")`); `[:= [:/ :a :b] [:rat 1 1]]` round-trips cleanly through `emit-edn` -> `axr:read-strict-data` and `axiom prove`; leading/trailing/multi-slash keywords fail closed (`:invalid`) |
| Malformed constructors (odd `dict`, duplicate `dict` keys, raw CL cons, closure/hash-table/float passed to `->ax` or `json-parse`, explicit `:transitions` in `defsystem`) | Fail closed with `:invalid` (never coerced silently, never CL `PROGRAM-ERROR`) |
| `defrule` & `definvariant` CL macros | `#(...)` atoms, `(not/and/or/forall ...)` connectives, `(set-of ...)`, `(dict ...)`, `(vec ...)`, `(kw ...)`, `(bool ...)`, and `(val expr)` splice lower accurately across caller packages; `nil`/`+ax-nil+`, `t`/`+ax-true+`, `+ax-false+` preserve exact literals; slash-containing symbols split/validate identically to keywords; `definvariant` accepts `(&rest opts)` (unknown/odd options -> `:invalid`), evaluates `:severity`/`:required-observations`, and omits `:required-observations` when `nil` |
| Custom project verbs (`defun` / `defmacro`) & scalar helpers | Project-defined verbs compose cleanly with `defsystem`, `defproof`, `defwitness`, `defrelation`, `defrule`, `definvariant`, `defharness`; `ax-truthy?`, `ax-str`, `ax-string-val`, `ax-int-val`, `ax-keys`, `ax-vals`, `ax-contains?`, `dsl-error`, and nested `#(#(...))` coercion work without CL struct truthiness or `#S(...)` formatting bugs |

## 2. Inspectable Source-to-Expansion Review & Pure Declarative `:blob-bindings`

| Case | Expected outcome |
| --- | --- |
| `scripts/axiom-dsl-emit --input <file.lisp> --format edn` (zero `--blob` flags, zero SBCL banner on stdout) | Emits deterministic raw Canonical v1 EDN (preserving `:contract-digest :auto` and `:blob-bindings`) passing `axiom validate --input <out.edn>` with exit `0` |
| `scripts/axiom-dsl-emit --input <file.lisp> --blob name=path --format edn` (pre-embedding debug mode) | Resolves `:blob-bindings` immediately via `*blobs-supplied-p*`, strips `:blob-bindings`, fails closed on undeclared/malformed/float blobs, and emits pre-embedded `.edn` that rejects `--blob` at `axiom evaluate` time |
| `scripts/axiom-dsl-emit --input <file.lisp> --format markdown` (v2 harnesses and non-v2 `defformal-suite`/`defrelation`) | Contains verbatim Lisp source, canonical `contract/digest` (or canonical data digest for non-v2), obligation/task (or artifact) summary, and exact expanded Canonical v1 EDN; never crashes on non-v2 outputs |
| Round-trip expanded EDN extracted from `--format edn` or `--format markdown` | `axiom validate` / `axiom evaluate` reproduces the exact same `contract/digest` and obligations reported in `--format markdown`; evaluating with matching `--blob` flags reproduces the exact same `input/digest`, `blob-digests`, verdict, exit code, and `decision/id` as the `.axl` oracle |
| `--blob` anti-spoofing on `.edn` inputs (v2 and non-v2) | Passing `--blob` with an undeclared name, or passing `--blob` to an `.edn` harness without `:blob-bindings` (including pre-embedded `.edn` from `axiom-dsl-emit --blob`) OR to ANY non-v2 `.edn` input (such as `axiom prove --input suite.edn --blob spoof=a.json`), exits `4` (`:invalid`) |
| `axiom query` on emitted Canonical v1 `.edn` harnesses | Executes natively via `load-scenario-or-harness!` without `.axl` VM steps |

## 3. Exact Equivalence with Existing `.axl` Examples (Zero Lisp Execution at CI Time)

Each `.lisp` contract below is emitted **once** with zero `--blob` flags into a static Canonical v1 `.edn` harness with declarative `:blob-bindings`, then evaluated offline with `--blob` flags. Every pair must yield identical `contract/digest`, identical `input/digest`, identical `blob-digests`, identical canonical obligation definitions, identical `decision/id`, identical verdict, and identical exit code:

| Example family | Common Lisp contract | `.axl` oracle | Scenarios compared |
| --- | --- | --- | --- |
| `project-dsl` (`synth-pool`) | `examples/lisp-project-dsl/contracts/pool.lisp` | `axiom scaffold --template project-dsl --project-id synth-pool` | Missing observations (`:defer`, `3`), buggy probe (`:deny`, `2`), healthy probe with live Z3 (`:allow`, `0`), healthy probe without Z3 (`:defer`, `3`) |
| `system-completeness` (`synth-service`) | `examples/lisp-project-dsl/contracts/service.lisp` | `examples/system-completeness/service.axl` | Missing model (`:defer`, `3`), faulty model (`:deny`, `2`), healthy model (`:allow`, `0`) |
| `history-checks` (`synth-transit`, histories) | `examples/lisp-project-dsl/contracts/pass.lisp` | `examples/history-checks/pass.axl` | Missing review/subject (`:defer`, `3`), swapped model receipt (`:defer`, `3`, `:stale-subject`), stale contract (`:defer`, `3`, `:stale-contract`), healthy (`:allow`, `0`) |
| `history-checks` (`synth-transit`, refinement) | `examples/lisp-project-dsl/contracts/refined.lisp` | `examples/history-checks/refined.axl` | Missing concrete (`:defer`, `3`), late fault (`:deny`, `2` on tap 5), swapped concrete receipt (`:defer`, `3`, `:stale-subject`), healthy (`:allow`, `0`) |

## 4. Strict Non-Execution Trust Boundary & Kernel Path Protection

| Case | Expected outcome |
| --- | --- |
| Hostile `.lisp` (with side-effect file write + `#.(...)` + `(error ...)`) passed to all 11 commands (`axiom validate`, `evaluate`, `status`, `next`, `explain`, `prove`, `query`, `agent-gate`, `macroexpand`, `lower-v1`, `check-relation` on both `--model` and `--rows`) | Exit `4` (`:invalid`) on every command (even when paired with a missing `--blob x=/missing`); sentinel file is NEVER created; zero host Lisp executed |
| Hostile `.lsp`, `.cl`, direct symlink `evil.axl -> hostile.lisp`, relative multi-hop symlink `/tmp/sub/evil.axl -> ../dir2/l2 -> hostile.lisp`, and symlink loop passed to `axiom evaluate` | Exit `4` (`:invalid`) BEFORE `load-blobs!` or file parsing; zero host Lisp executed |
| `#.(...)` read-time eval — including two-form attack where form 1 runs `(setf *read-eval* t)` before form 2 `#.(...)` — in `scripts/axiom-dsl-emit --input` | Fail closed (non-zero exit); sentinel file is NEVER created; zero output emitted |
| Non-data return value (closure, hash-table, float, `(lst)`, `(sym)`) from `.lisp` in `scripts/axiom-dsl-emit` | Fail closed (non-zero exit); zero EDN emitted; `--output` target untouched |
| Malformed `--blob`, float in JSON blob, or `nil` blob value in `scripts/axiom-dsl-emit` / `validate-blob-inputs` / `resolve-blob-bindings!` | Fail closed (non-zero exit / exit `4`) |
| `+kernel-paths+` protection (`src/execute.lisp`) | Includes `src/dsl.lisp` and `scripts/axiom-dsl-emit` alongside `src/axl.lisp` and `stdlib/prelude.axl` |

## 5. `.axl` Deprecation & Non-Regression

| Case | Expected outcome |
| --- | --- |
| `axiom lang-spec --format json` | Includes structured `axl-deprecation` (`status: "deprecated"`, `replacement: "common-lisp-dsl"`, non-empty `sunset-criteria`) |
| Existing `.axl` examples & Spec `0007`–`0018` test suites | All existing suites continue to pass unchanged during the transition window |
| `docs/roadmap.md`, `docs/meta-harness.md`, `README.md` | Explicitly document `.axl` deprecation, native Common Lisp `axiom.dsl`, human-readable & programmable harnesses, and the non-execution trust boundary |
