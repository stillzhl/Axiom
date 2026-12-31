# 0019 — Design

## 1. Architecture & Trust Split

Spec 0019 separates **authoring-time contract expansion** (programmable, human-readable Common Lisp run **once** on reviewed/protected revisions with zero candidate blobs) from **offline policy evaluation** (bounded, deterministic evaluation of pure Canonical v1 `.edn` data + candidate `--blob` receipts with zero host Lisp execution at CI time):

```text
  Reviewed contract revision (trusted)                 Untrusted PR / candidate build
  ------------------------------------                 ------------------------------
  project/contract.lisp                                probe outputs (JSON receipts)
         │                                                      │
         ▼                                                      │
  scripts/axiom-dsl-emit  (SBCL + pure axiom.dsl)               │
    - --noinform --no-sysinit --no-userinit --non-interactive   │
    - reads ALL top-level forms upfront (*read-eval* = nil,     │
      fresh standard readtable) BEFORE evaluating form 1        │
    - enforces axv:check-strict-data!                           │
    - emits raw Canonical v1 EDN (preserving :auto digests      │
      & pure declarative :blob-bindings) / JSON / Markdown      │
         │                                                      │
         ▼                                                      ▼
  contract.edn (static, inspectable, pinned by         --blob name=path ...
                contract/digest, zero candidate data)  (SHA-256 measured by CLI)
         │                                                      │
         └──────────────────────────┬───────────────────────────┘
                                    ▼
  axiom validate | evaluate | status | next | explain | prove | query | agent-gate
    - PURE DATA ONLY (.edn; deprecated .axl during transition)
    - Rejects .lisp / .lsp / .cl paths AND symlinks -> .lisp/.lsp/.cl
      BEFORE load-blobs! or file reads (exit 4, :invalid)
    - Pure src/harness.lisp resolves declarative :blob-bindings fail-closed
      and strips :blob-bindings prior to input/digest hashing
    - Rejects --blob flags on .edn harnesses without matching :blob-bindings
    - NEVER calls cl:eval / cl:load / cl:compile on user inputs
```

### Why the offline evaluator never runs `.lisp`

`AGENTS.md` and PR #62 Order 2 both mandate: *"Policies are declarative data; never evaluate consumer code as policy"* / *"Never run arbitrary host Lisp as policy."* Putting `cl:load` or `cl:eval` inside the `axiom` evaluator binary would collapse that boundary—any CI pipeline invoking `axiom evaluate --input <path>` on a PR file would execute arbitrary host code. By emitting a static Canonical v1 `contract.edn` (carrying optional pure declarative `:blob-bindings`) strictly on reviewed revisions and evaluating candidate `--blob` receipts purely as data inside `axiom`, **zero host Lisp runs during candidate CI evaluation**, and `contract/digest`, `input/digest`, `blob-digests`, obligations, verdicts, and `decision/id` match the `.axl` oracle 100% identically.

---

## 2. Pure Common Lisp Authoring Library (`src/dsl.lisp`, package `axiom.dsl` / `#:axdsl`)

`axiom.dsl` uses only `#:cl`, imports pure constructors from `axiom.value`, `axiom.canonical`, `axiom.harness`, `axiom.smt`, `axiom.relation`, and `axiom.kernel-v1`, and performs zero I/O and zero `cl:eval`/`cl:load`/`cl:compile`.

### 2.1 Unambiguous Value Mapping, 6-Way Disjointness, 5 Canonical v1 Digests & `:/` Round-Trip

Common Lisp conflates `nil`, boolean false, and the empty list. Axiom keeps all six empty/null/boolean values strictly disjoint under `axv:ax-equal` and `axc:edn-str` (`nil`, `false`, `[]`, `()`, `#{}`, `{}`), while **Canonical v1 strict data** intentionally admits exactly **5** of those (`+ax-nil+`, `+ax-false+`, `#()`, `(set-of)`, `(dict)`) with 5 distinct Canonical v1 encodings & SHA-256 digests and **fails closed (`:invalid`)** on `(lst ...)` and `(sym ...)` in `axv:check-strict-data!`, `emit-edn`, `emit-json`, and `axc:digest` (Canonical v1 strict data is NOT weakened to admit lists or symbols).

`axiom.dsl` enforces explicit, fail-closed mapping via `->ax`:

| Common Lisp input | Axiom value | Notes |
| --- | --- | --- |
| Existing `axv` struct (`ax-nil`, `ax-bool`, ..., `ax-map`) | Returned unchanged | Idempotent |
| `nil` or `+ax-nil+` or `:ax/nil` | `axv:+nil+` | Never silently coerced to `false` or `[]` |
| `t` or `+ax-true+` or `:ax/true` | `axv:+true+` | Explicit boolean true |
| `+ax-false+` or `:ax/false` or `(bool nil)` | `axv:+false+` | Explicit boolean false (distinct from `nil`) |
| `(bool x)` | `axv:+true+` if `x` else `axv:+false+` | Total explicit boolean constructor |
| `integer` within signed int64 bounds | `axv:make-ax-int` | Out-of-range integers fail closed (`:invalid`) |
| `string` | `axv:make-ax-str` | Exact UTF-8 text preserved; validated via `axv:valid-text!` |
| CL keyword `:foo`, `:schema/version`, `:>=`, `:/` | `axv:kw` (lowercased) | Special case: `:/` -> `(axv:make-kw nil "/")` (2-arg constructor). Otherwise splits on single interior `/` into `ns` and `name`. Rejects leading/trailing/multiple `/` fail-closed. |
| `(kw name)` / `(kw ns name)` | `axv:kw` / `axv:make-kw` (exact case) | Preserves exact case without downcasing; rejects malformed `/` |
| `(sym name)` / `(sym ns name)` | `axv:sym` / `axv:make-sym` (exact case) | Explicit Axiom symbol constructor; rejected by `check-strict-data!` / `emit-edn` / `axc:digest` |
| CL simple-vector `#(a b c)` or `(vec a b c)` | `axv:ax-vec` | `#()` and `(vec)` produce empty vector `[]` (disjoint from `nil`). `->ax` coerces nested CL simple-vectors recursively (e.g., `#(#("tap" "admitted") #("reload" "loaded"))`). |
| `(lst a b c)` | `axv:ax-list` | `(lst)` produces empty list `()` (disjoint under `ax-equal`/`edn-str`; rejected fail-closed by `check-strict-data!` / `emit-edn` / `axc:digest`) |
| `(set-of a b c)` | `axv:ax-set` | `(set-of)` produces empty set `#{}`; deduplicated canonically |
| `(dict k1 v1 k2 v2 ...)` | `axv:ax-map` | Rejects odd arity and duplicate keys fail-closed (`:invalid`) |
| Raw CL `cons`, `function`, `hash-table`, `float`, `ratio`, `pathname`, unknown object | **Error (`:invalid`)** | Fail-closed: prevents ambiguous list/vector coercions and host-object leakage |

**`:/` EDN reader round-trip (`src/reader.lisp:204`):** `axc:edn-str` prints `(axv:make-kw nil "/")` as `:/` (used in SMT division forms such as `[:= [:/ :a :b] [:rat 1 1]]`), so `src/reader.lisp:204` must be updated in `T2` to match symbol parsing at line 230:
```lisp
(unless (or (string= body "/") (valid-kw-or-sym-part-p body))
  (axv:invalid! "Invalid EDN syntax" nil))
```
with a dedicated `T2` unit test verifying `:/` round-trips cleanly through `emit-edn` -> `axr:read-strict-data` and `axiom prove`.

### 2.2 Domain Verbs, Exact Macro Grammar & `stdlib/prelude.axl` Defaults Parity

`axiom.dsl` provides direct, idiomatic Common Lisp equivalents matching every digest-critical default of `stdlib/prelude.axl`:

- **Harness & Spec core (exact `prelude.axl` defaults):**
  - `(defspec id &rest args)` — accepts BOTH positional `(defspec id rev state &rest kv-opts)` (when `(>= (length args) 2)` and `(not (keywordp (first args)))`) and keyword `(defspec id &rest kv-opts)` forms; always supplies default `:approval axv:+nil+` before merging `opts`.
  - `(deftask id &rest args)` — converts `:depends-on`, `:scope`, `:obligations` to `ax-set` with empty-set `(set-of)` defaults when absent.
  - `(defobligation id kind &rest args)` — merges `{:id id :kind kind}` with `kv-pairs->map`.
  - `(defgate id &rest args)` — merges `{:gate/id id :gate/required axv:+true+}` with `kv-pairs->map`.
  - `(defharness project-id &rest args)` — supplies `:schema/version 2`, `:project/id project-id`, empty vectors `[]` for `:specs`, `:tasks`, `:obligations`, `:rules`, `:invariants`, `:gates`, `:events`, and empty set `#{}` for `:required-observations` when omitted, while preserving optional keys (`:candidate`, `:policy`, `:changes`, `:task`, `:now`, `:facts`, `:blob-bindings`). When `axdsl:*blobs-supplied-p*` is true (i.e., `scripts/axiom-dsl-emit` was invoked with `--blob` flags), `defharness` immediately runs `(axh:resolve-blob-bindings! harness axdsl:*inputs*)` — so a single static `.lisp` contract (`pool.lisp`, `service.lisp`, `pass.lisp`, `refined.lisp`) emits raw Canonical v1 `.edn` with `:blob-bindings` when invoked with zero `--blob` flags, and automatically emits pre-embedded blob-free `.edn` (failing closed on undeclared, malformed, or float blobs) when invoked with `--blob` for standalone authoring debugging.
  - `(deffault-matrix prefix spec)` — exact Cartesian expansion of `:faults`, `:topologies`, `:durations` with `:id "<prefix>-<idx>"`, `:kind :fault-matrix`, omitting `:required-observations` when absent/`nil`.
  - `(lower-v1-scenario &rest args)` — exact parity with `stdlib/prelude.axl:135-160`, resolving `:auto` digests via `axc:digest`.
- **Formal proofs & relations:**
  - `(defrelation id &rest args)`, `(defproof id &rest args)`, `(defwitness id &rest args)`, `(defmutant id &rest args)`, `(defformal-suite id &rest args)` — exact `:schema/version 1`, `:kind`, and vector coercion parity with `stdlib/prelude.axl:162-183`.
- **Horn rules & invariants (exact CL macro semantics):**
  - `(defrule rname head &body body)` (accepting optional `:-` separator after `head`) and `(definvariant iname expr &rest opts)` (accepting `&rest opts` rather than strict CL `&key` so unknown/odd/duplicate options signal `axv:invalid!` instead of `CL:PROGRAM-ERROR`):
    - **Clause grammar (`rewrite-cl-clause`):**
      - All special non-keyword symbol names (`not`, `and`, `or`, `forall`, `set-of`, `dict`, `vec`, `kw`, `bool`, `val`, `+ax-nil+`, `+ax-true+`, `+ax-false+`) are matched case-insensitively by `symbol-name` across caller packages so symbols interned in `AXIOM.DSL.USER` or another user package behave identically.
      - CL simple-vectors `#(...)` represent Horn atoms and builtin expressions (e.g. `#(bad ?x)`, `#(:not= ?x 0)`, `#(:prefix? ?c "sha256:")`, `#(:in ?exit (set-of 1 2 3 4 5))`). Each element is recursively lowered.
      - CL lists are permitted for:
        1. Logical connectives `(not sub)`, `(and c1 ...)`, `(or c1 ...)`, `(forall #(?v dom) body)` — lowered to `ax-vec` with head keyword `:not`, `:and`, `:or`, `:forall`.
        2. Value/collection constructors `(set-of e1 ...)`, `(dict k1 v1 ...)`, `(vec e1 ...)`, `(kw ...)` (exact-case keyword), `(bool expr)` — recursively lowered into `ax-set`, `ax-map`, `ax-vec`, `ax-kw`, `ax-bool` so set/map literals and `:in`/`:subset?`/`:majority` clauses work naturally in Common Lisp.
        3. Explicit runtime value splicing `(val expr)` — evaluates `expr` in the lexical environment and lowers the result via `->ax` (allowing Lisp constants/parameters like `(val sample-limit)` inside rules and invariants without colliding with bare symbol-to-keyword rewriting).
        - Any other raw CL list inside a clause fails closed (`:invalid`).
      - **Explicit literal preservation (never rewritten to keywords):**
        - `cl:nil` or symbol named `+ax-nil+` -> `axv:+nil+` (never `:nil`)
        - `cl:t` or symbol named `+ax-true+` -> `axv:+true+` (never `:t`)
        - symbol named `+ax-false+` -> `axv:+false+` (never `:false`)
        - Keywords, integers, strings, `axv` values -> lowered via `->ax` (preserving `:/` -> `(axv:make-kw nil "/")`)
      - **Unqualified CL symbols (e.g., `?x`, `?_`, `dsl/audit`, `bad`):** lowercased and passed through the exact same slash splitter/validator as keywords (`/` splits single interior `ns/name`; leading/trailing/multiple `/` fails closed `:invalid`; produces `(axv:make-kw ns name)` matching `axv:kw`).
    - `rname` / `iname`: downcased via `string-downcase` into `(axv:make-kw nil name)` (validating non-empty name without malformed slashes).
    - `definvariant` parses `opts` via `kv-pairs->map` (admitting only `:severity` and `:required-observations`, failing closed `:invalid` on unknown keys or odd arity), **evaluates** `:severity` (default `:deny`) and `:required-observations` (default `nil`) as normal Common Lisp expressions at runtime (never rewriting them as unevaluated AST), and **omits** `:required-observations` from the emitted map when absent, `cl:nil`, or `axv:+nil+` (exact parity with `stdlib/prelude.axl:101-108`).
- **Finite systems & reviewed gates (exact parity + unified static/pre-embedded `:blob-bindings`):**
  - `(responds input output &optional successor)` -> 2- or 3-element `ax-vec`
  - `(rejects input)` -> `(responds input "rejected")`
  - `(on-state state &rest responses)` -> `ax-vec` of `[state input output next]` rows (rejecting empty responses or malformed tuples)
  - `(must-run id trace &rest opts)` / `(must-not-run id trace &rest opts)` -> requirement maps accepting only optional `:end <state>`
  - `(defsystem &rest args)` — accepts `(&rest args)` (either a single `ax-map` OR alternating keyword/value pairs) instead of strict CL `&key`, so explicit `:transitions` or unknown/malformed arguments always signal `axv:invalid!` instead of CL `PROGRAM-ERROR`. Expands `:behavior` groups into flat `:transitions` while rejecting explicit `:transitions` or empty `:behavior` groups.
  - `(system-gate project-id system &optional (model-blob :from-blobs))`:
    - When `model-blob` is `:from-blobs` (default for static reviewed `.lisp` contracts): passes `:events []` and `:blob-bindings [{:blob "model" :mode :json-row :event-id "candidate" :observation-kind :system/model}]` to `defharness` (which keeps `:blob-bindings` when `*blobs-supplied-p*` is `nil`, or resolves and strips them immediately when `*blobs-supplied-p*` is `t`).
    - When `model-blob` is an explicit blob map (e.g., `(blob-get *inputs* "model")` in unit tests): embeds `{:id "candidate" :type :observation-recorded :payload {:kind :system/model :rows [(json-parse (blob-text model-blob))]}}` with no `:blob-bindings`.
    - When `model-blob` is `nil`: emits `:events []` with no `:blob-bindings`.
  - `(bound-system-gate project-id system &optional (inputs :from-blobs))`:
    - When `inputs` is `:from-blobs` (default): passes `:candidate nil`, `:events []`, and `:blob-bindings [{:blob "subject" :mode :subject-json} {:blob "model" :mode :json-row :event-id "model" :observation-kind :system/model}]` to `defharness` (resolved immediately if `*blobs-supplied-p*` is `t`).
    - When `inputs` is an explicit map: validates via `validate-blob-inputs` and embeds `:candidate` + event `:id "model"` directly (exact parity with `stdlib/prelude.axl:251-268`).
  - `(history-gate project-id system campaign &optional (inputs :from-blobs))`:
    - When `inputs` is `:from-blobs` (default): passes `:candidate nil`, `:events []`, and `:blob-bindings` in exact order `["subject" (:subject-json), "review" (:system/review), "model" (:system/model), "runs" (:system/runs)]` (with `:event-id` matching `"review"`, `"model"`, `"runs"`) to `defharness`.
    - When `inputs` is an explicit map: validates via `validate-blob-inputs` and embeds `:candidate` + events in exact order `["review" "model" "runs"]` (`stdlib/prelude.axl:272-298`).
  - `(refinement-gate project-id system campaign concrete &optional (inputs :from-blobs))`:
    - Same as `history-gate` plus `"concrete"` (`:event-id "concrete"`, `:observation-kind :system/concrete`) appended after `"runs"` (`stdlib/prelude.axl:300-303`).
- **Blob, error & pure data helpers (no internal `axv:` reach-through or CL struct truthiness/formatting traps in user contracts):**
  - Special variables `*inputs*` (defaulting to empty `ax-map`) and `*blobs-supplied-p*` (defaulting to `cl:nil`; bound to `cl:t` by `scripts/axiom-dsl-emit` when any `--blob` flag is passed).
  - `(blob-get inputs name)`: validates `inputs` is an `ax-map` and `name` is a string (`cl:string` or `ax-str`); returns the blob `ax-map` `{:text <ax-str> :sha256 <ax-str>}` when present, or **`cl:nil`** when absent (so CL `(if (blob-get *inputs* "model") ...)` behaves idiomatically).
  - `(blob-text blob)`: extracts the `ax-str` `:text` field from a blob map (failing closed `:invalid` if malformed).
  - `(validate-blob-inputs caller inputs)`: enforces identical Spec 0018 fail-closed check (map of string keys -> maps with string `:text`; `nil` values rejected `:invalid`).
  - `(json-parse text)`: mirrors `src/axl.lisp:950-959` exactly — accepts `cl:string` or `axv:ax-str`, enforces 4 MiB byte limit and nesting depth <= 64, wraps `axc:json-parse` converting any `axv:axiom-error` into `:invalid` (exit `4`), and recursively rejects `json-float` / non-strict-data values fail-closed (`:invalid`).
  - `(dsl-error msg &optional details)`: signals `axv:invalid!` (exit `4`) so user contracts like `pool.lisp` report domain validation errors consistently with `.axl`'s `(error ...)`.
  - Pure value/collection/scalar helpers exported by `axiom.dsl`:
    - `ax-get`, `ax-keys`, `ax-vals`, `ax-contains?`, `ax-items`, `ax-count`, `ax-assoc`, `ax-dissoc`, `ax-merge`, `ax-into`, `ax-concat`
    - `ax-truthy?` (returns `cl:nil` for `cl:nil`, `axv:+nil+`, and `axv:+false+`; `cl:t` otherwise — eliminating CL struct truthiness bugs where `axv:+nil+` / `axv:+false+` are truthy in `cl:if`)
    - `ax-str` (`.axl`-compatible string concatenation over CL/Axiom scalars: `ax-str` unwraps to its string value, `ax-int` formats decimal, `ax-bool` formats `"true"`/`"false"`, `ax-kw` formats `":name"`/`":ns/name"`, `cl:nil`/`axv:+nil+` formats `""`; never prints `#S(AXIOM.VALUE::AX-STR ...)`!), `ax-string-val` (unwraps `ax-str` or `cl:string` to CL `string`, failing closed `:invalid` otherwise), `ax-int-val` (unwraps `ax-int` or `cl:integer` to CL `integer`, failing closed `:invalid` otherwise)
    - Type/equality predicates: `ax-vec?`, `ax-map?`, `ax-set?`, `ax-str?`, `ax-int?`, `ax-nil?`, `ax-equal?`.

### 2.3 Pure Declarative `:blob-bindings` Validation & Resolution (`src/harness.lisp`)

To preserve both **zero Lisp execution on candidate PRs** and **100% `decision/id` / `input/digest` / `blob-digests` equivalence with `.axl`**:

1. Add `"blob-bindings"` to `+allowed-harness-top-keys+` in `src/harness.lisp`. `canonical-contract-basis` keeps its exact existing 9 keys (`"schema/version"`, `"project/id"`, `"specs"`, `"tasks"`, `"obligations"`, `"rules"`, `"invariants"`, `"gates"`, `"required-observations"`), so `contract/digest` is 100% unaffected.
2. **Static validation in `axh:validate-harness!` (`validate-blob-bindings!`):** Whenever `:blob-bindings` is present on a v2 harness (whether called via `axiom validate`, `inspect-markdown`, `.axl`, or direct `axh:validate-harness!`), `validate-harness!` calls `(validate-blob-bindings! harness)` enforcing:
   - `:blob-bindings` must be an `ax-vec` of binding `ax-map`s with **closed allowed keys per mode** (unknown keys fail closed `:invalid`):
     - `{:blob "<name>" :mode :subject-json}` — at most ONE `:subject-json` entry per harness; static `:candidate` on the harness MUST be `nil` or absent when `:subject-json` is declared.
     - `{:blob "<name>" :mode :json-row :event-id "<id>" :observation-kind :<ns/kind>}`
     - `{:blob "<name>" :mode :json-tuple-rows :event-id "<id>" :observation-kind :<ns/kind> :fields [:k1 ... :kn]}` — `:fields` must be a non-empty `ax-vec` of unique `ax-kw` keys.
   - Unique non-empty string `:blob` names across all entries.
   - Valid, unique non-empty string `:event-id`s across all event bindings, **disjoint** from static `:events` IDs on the harness.
   - `:observation-kind` must satisfy `canonical-source-p` (matching existing observation-kind rules).
3. **Pure resolution & fail-closed anti-spoofing (`resolve-blob-bindings!`):** Runs on non-`.axl` inputs inside `load-scenario-or-harness!` (and inside `defharness` when `axdsl:*blobs-supplied-p*` is true):
   - **Non-v2 and missing-bindings anti-spoofing:** If `inputs` is non-empty (`--blob` passed) on **ANY** non-`.axl` input — including v1 scenarios, `defformal-suite` in `axiom prove`, `defrelation` in `axiom check-relation`, or a v2 harness without `:blob-bindings` (or empty `:blob-bindings`) — immediately signal `axv:invalid!` (exit `4`). This prevents `blob-digests` spoofing on both static/pre-embedded v2 `.edn` harnesses and non-v2 `.edn` suites/scenarios.
   - Validates `:blob-bindings` via `validate-blob-bindings!`.
   - If `inputs` contains any blob name not declared in `:blob-bindings`, immediately signal `axv:invalid!` (exit `4`).
   - Resolves present declared blobs in declared `:blob-bindings` vector order (using the bounded fail-closed JSON parser: 4 MiB, depth 64, rejecting floats), preserving exact event `:id`, `:kind`, and order.
   - **Strips `:blob-bindings`** from the returned harness map BEFORE `bind-auto-digests`, `validate-harness!`, and `input/digest` hashing.
   - Result: evaluating `contract.edn --blob ...` produces the exact same post-binding harness map, `contract/digest`, `input/digest`, `blob-digests`, obligations, verdicts, and `decision/id` as evaluating `contract.axl --blob ...`.

### 2.4 Pure Inspection & Canonical Emission

`axiom.dsl` exposes pure inspection functions (zero I/O):
- `(emit-edn value)`: validates `axv:check-strict-data!` (rejecting `(lst)` / `(sym)` / host objects) and returns `(axc:edn-str value)`.
- `(emit-json value)`: validates `axv:check-strict-data!` and returns `(axc:json-str value)`.
- `(contract-digest harness)`: validates `(axh:validate-harness! (axh:bind-auto-digests (axh:resolve-blob-bindings! harness (axv:ax-map-of))))` (with `validate-harness!` also validating static `:blob-bindings`) and returns the canonical `contract/digest` string (`sha256:...`) matching `axiom validate` / `axiom evaluate`.
- `(inspect-markdown source-text value &key source-path)`: renders a deterministic, reviewer-readable Markdown document for BOTH v2 harnesses and non-v2 strict Canonical v1 outputs (never crashing by assuming `:schema/version 2`):
  - **For v2 meta-harnesses (`axh:is-v2-harness-p`):** validates via `axh:validate-harness!` (which validates `:blob-bindings` statically as well as all contract schemas), and renders:
    1. Contract summary (`project/id`, canonical `contract/digest`, declared `:blob-bindings` if any, specs, tasks, obligations table; note: `inspect-markdown` does not evaluate candidate evidence and does not emit `decision/id`).
    2. Verbatim Common Lisp source block (`` ```lisp ``).
    3. Exact expanded Canonical v1 EDN block (`` ```edn ``).
  - **For non-v2 strict Canonical v1 values (`defformal-suite`, `defrelation`, v1 scenarios, or general strict data):** validates `axv:check-strict-data!` (plus `axsmt:validate-suite!` / `axrel:compile-model` / `axk1:validate-scenario!` when recognized), and renders:
    1. Artifact summary (detected artifact kind, `:id` if present, canonical data digest `(axc:digest value)`, declaration/invariant/task summary if present).
    2. Verbatim Common Lisp source block (`` ```lisp ``).
    3. Exact expanded Canonical v1 EDN block (`` ```edn ``).

---

## 3. Explicit Authoring-Time Emitter (`scripts/axiom-dsl-emit`)

`scripts/axiom-dsl-emit` is an explicit SBCL authoring tool strictly separate from the offline `axiom` evaluator binary:

```sh
./scripts/axiom-dsl-emit --input path/to/contract.lisp \
  [--blob name=path ...] \
  [--format edn|json|markdown] \
  [--output path/to/out.edn]
```

Execution & hardening rules:
1. **Clean SBCL invocation (no banner corruption, no shell/Lisp injection):** launches SBCL with `--noinform --no-sysinit --no-userinit --non-interactive` (preventing SBCL 2.2.9's startup banner on stdout), loads modules with `:verbose nil :print nil`, and passes CLI arguments strictly via `sb-ext:*posix-argv*` after `--end-toplevel-options "$@"` — NEVER interpolating `--input`, `--blob`, or `--output` paths into `--eval` strings.
2. **Complete explicit module load list:** loads `(require :sb-posix)`, `(require :uiop)`, `src/packages.lisp`, `src/value.lisp`, `src/canonical.lisp`, `src/reader.lisp`, `src/adapters/fs.lisp`, `src/kernel-v1.lisp`, `src/logic.lisp`, `src/relation.lisp`, `src/smt.lisp`, `src/axl.lisp`, `src/system.lisp`, `src/histories.lisp`, `src/refinement.lisp`, `src/harness.lisp`, `src/dsl.lisp`.
3. **Bounded `--input` and `--blob` reading:** enforces the exact same bounds as `src/cli.lisp` on BOTH `--input` and optional `--blob name=path` files (regular file check, `<= 4 MiB` byte cap, strict UTF-8 decoding via `axr:decode-strict-utf8!`, SHA-256 digest, duplicate blob-name rejection), binding `axdsl:*inputs*` and setting `axdsl:*blobs-supplied-p*` to `t` iff any `--blob` flag was supplied (`nil` otherwise). Normal static emission runs with zero `--blob` flags (retaining `:blob-bindings`); supplying `--blob` causes `defharness` to immediately resolve and strip `:blob-bindings`, producing pre-embedded `.edn` for standalone authoring debugging/inspection (which rejects `--blob` at `axiom` evaluation time).
4. **Read-all-before-eval hardening:** reads **ALL** top-level forms from `--input` upfront in one pass inside `(let ((*read-eval* nil) (*readtable* (copy-readtable nil)) (*package* (find-package :axiom.dsl.user))) ...)` in a fresh `AXIOM.DSL.USER` package (`(:use #:cl #:axiom.dsl)`) **BEFORE** evaluating form 1. Because all forms are read upfront in `AXIOM.DSL.USER`, `.lisp` contracts are authored directly in `AXIOM.DSL.USER` without top-level `(in-package ...)` forms, and form 1 cannot run `(setf *read-eval* t)` to re-enable `#.(...)` for form 2. Fails closed (non-zero exit, zero output written) on `#.(...)`, reader errors, empty files, or runtime errors.
5. **Raw canonical validation & emission:** evaluates the pre-read forms sequentially, captures the final form's value, enforces `axv:check-strict-data!` (rejecting leaked closures, hash tables, floats, raw conses, `ax-list`, `ax-sym`), and when the result is a v2 harness validates both static `:blob-bindings` via `(axh:validate-harness! (axh:bind-auto-digests val))` and post-resolution validity via `(axh:validate-harness! (axh:bind-auto-digests (axh:resolve-blob-bindings! val (axv:ax-map-of))))` **without mutating** the emitted value — emitting the **raw** harness (preserving `:contract-digest :auto` placeholders and `:blob-bindings` verbatim so downstream `axiom` binds digests deterministically, matching `.axl` output).
6. **Atomic `--output` write:** writes `--format edn` (default), `--format json`, or `--format markdown` to stdout, or when `--output` is given writes to a unique temporary file in the target directory (refusing if `--output` is a symlink) and atomically commits via `sb-posix:rename` (cleaning up the temp file on error).

### Trust & Provenance Boundary for `scripts/axiom-dsl-emit`

Because `scripts/axiom-dsl-emit` executes host Common Lisp forms inside `--input`:
- **Controller / CI rule:** Only run `scripts/axiom-dsl-emit` on **reviewed, protected revisions** (never on untrusted PR edits to `.lisp` files) to generate static `contract.edn` pinned by `contract/digest`.
- **Candidate data separation:** At candidate evaluation time, `scripts/axiom-dsl-emit` is NOT run at all; candidate `--blob` receipts enter strictly as SHA-256-measured UTF-8 data bound declaratively via `:blob-bindings` in pure `src/harness.lisp`.
- **Evaluator isolation & kernel path protection:** The compiled `axiom` binary NEVER invokes `scripts/axiom-dsl-emit`, `cl:load`, `cl:eval`, or `cl:compile-file`, and both `src/dsl.lisp` and `scripts/axiom-dsl-emit` are protected in `src/execute.lisp`'s `+kernel-paths+` alongside `src/axl.lisp` and `stdlib/prelude.axl`.

---

## 4. Offline Evaluator Fail-Closed Guard & Native `.edn` Query (`src/cli.lisp`)

1. **`reject-lisp-source!` (`src/cli.lisp`):**
   - Checks case-insensitive `.lisp`, `.lsp`, and `.cl` suffixes on BOTH the supplied path AND every hop of any symlink target chain via `axfs:lstat-kind` + `axfs:readlink-raw`:
     - At each symlink hop, if `readlink-raw` returns a relative target, resolve it against `(dirname current-path)` (the symlink's parent directory, NOT CWD!) before inspecting the next hop.
     - Track visited paths to detect symlink loops and enforce a bounded hop cap (16 hops); **fail closed with `axv:invalid!` (exit `4`)** if a symlink loop or hop-limit overflow occurs (never stopping early and falling through to `with-open-file`).
     - Therefore `evil.axl -> hostile.lisp` and relative chains like `/tmp/sub/evil.axl -> ../dir2/l2 -> hostile.lisp` always fail closed with exit `4` (`:invalid`) before opening or parsing the file.
   - Signals `axv:invalid!` (exit `4`) with:
     - `:error :invalid`
     - `:message "Offline evaluator never executes Common Lisp source as policy; expand reviewed .lisp contracts into canonical .edn data with scripts/axiom-dsl-emit"`
2. **Guard execution order & complete command coverage:**
   - Call `(reject-lisp-source! input-path)` **BEFORE** `load-blobs!` in `cmd-evaluate`, `cmd-report`, `cmd-agent-gate`, `cmd-prove`, `cmd-query`, `cmd-validate`, `cmd-lower-v1`, `cmd-macroexpand`, and `cmd-check-relation` (checking BOTH `--model` and `--rows`), so `--input evil.lisp --blob x=/missing` always exits `4` (`:invalid`), never `5`.
   - ALSO invoke `(reject-lisp-source! path)` at the entry of `read-input-text`, automatically protecting `run-task`, `policy-approve`, `replay --bundle`, and every other file-reading command.
3. **Native `.edn` support in `cmd-query` (`src/cli.lisp:413-422`) & CLI help/catalog updates:**
   - Update `cmd-query` to use `parse-multi-flag-pairs` (accepting `--input`, `--goal`, and optional multi `--blob`) and `load-scenario-or-harness!` (after `reject-lisp-source!`), instead of hardcoding `axl:eval-module-to-data`. Emitted Canonical v1 `.edn` harnesses then work natively with `axiom query` without burning `.axl` VM steps.
   - Update `usage-0007` (`src/cli.lisp:76`) and `cli-commands-catalog` (`src/harness.lisp:1747`) for `query` from `MODULE.axl` to `PATH [--blob name=path ...]`.

---

## 5. `.axl` Deprecation & Retirement Plan

1. **Immediate (Spec 0019):**
   - `axiom lang-spec` includes a top-level `:axl-deprecation` map (additive, preserving all existing keys and tests):
     ```edn
     {:status :deprecated
      :replacement :common-lisp-dsl
      :authoring-package "axiom.dsl"
      :authoring-emitter "scripts/axiom-dsl-emit"
      :offline-evaluator-format :canonical-edn-v1
      :sunset-criteria ["All scaffold templates have Common Lisp equivalents"
                        "All examples and self-hosting harnesses migrate to Common Lisp + canonical EDN"
                        "Real consumer pilot (Order 6) validates the Common Lisp authoring workflow"
                        "Maintainer approves a follow-up cutover spec retiring src/axl.lisp and stdlib/prelude.axl"]}
     ```
   - `docs/roadmap.md`, `docs/meta-harness.md`, and `README.md` prominently state that `.axl` is deprecated in favor of native Common Lisp (`axiom.dsl`) and link to `examples/lisp-project-dsl/README.md`.
   - Existing `.axl` evaluation, `evaluate`/`validate`/`agent-gate` stdout schemas, and all Spec `0007`–`0018` tests remain 100% intact during the transition window so `.axl` serves as the regression and equivalence oracle.
2. **Follow-up Cutover Spec (`0020+`, after Order 6):**
   - Port remaining scaffolds (`distributed-systems`, `default`, `state-machine`, `api-authz`, `db-migration`), remaining examples, and self-hosting harnesses to `axiom.dsl` + canonical `.edn`.
   - Retire `src/axl.lisp`, `stdlib/prelude.axl`, and `.axl` branches in `src/cli.lisp` once all four sunset criteria above are verified.
