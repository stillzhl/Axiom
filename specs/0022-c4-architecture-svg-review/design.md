# 0022 — Design

## 1. Architecture, Purity & Backward Compatibility

Spec 0022 extends Axiom's existing pure Common Lisp architecture, DSL, and visual review modules (`src/architecture.lisp`, `src/dsl.lisp`, `src/review.lisp`, `src/harness.lisp`, `src/packages.lisp`) without introducing any new files into `+kernel-paths+` or altering any Spec `0001`–`0021` contracts that omit `:depends-on`.

```text
  Owner Contract (.lisp -> scripts/axiom-dsl-emit -> canonical .edn)
    └── :architecture
          ├── :system / :container / :model
          └── :components [
                {:id ... :name ... :purpose ... :caller ... :relationship ...
                 :inputs [...] :obligations [...] :code {...}
                 :depends-on [{:target <comp-id> :relationship <str>} ...]}  ;; NEW (optional, 0..64)
              ]
                                        │
                                        ▼
  Pure Offline Core (:use #:cl only, zero I/O, zero host eval)
    ├── src/architecture.lisp  (axiom.architecture / axarch)
    │     ├── arch-component-shape! (+ optional "depends-on")
    │     ├── arch-dep-shape! ("target" "relationship")
    │     ├── validate-architecture! (2-pass component validation, 4+ fail-closed reasons)
    │     └── project-failure-review (projects :depends-on with resolved :target-name when present)
    ├── src/dsl.lisp           (axiom.dsl / axdsl)
    │     ├── (c4-dep target relationship)
    │     ├── defcomponent (+ optional :depends-on coerced via %coerce-strict-seq->ax-vec)
    │     └── inspect-markdown (+ Component Dependencies table when present)
    ├── src/harness.lisp       (axiom.harness / axh)
    │     └── lang-spec-value (updated review CLI help + max-component-dependencies limit)
    └── src/review.lisp        (axiom.review / axreview)
          ├── review-markdown (# C4 architecture & failure-injection review for <project>)
          ├── show-architecture-markdown (Mermaid dashed C<i> -.->|"..."| C<j> + deps table)
          └── visual-review-html (retitled + <svg id="c4-svg-ns"> probe + <noscript> static SVG
                                  + interactive SVG Context/Container/Components & Inspector)
```

### Backward-Compatibility Guarantees

| Surface | Contract without `:depends-on` | Contract with `:depends-on` |
| --- | --- | --- |
| `canonical-contract-basis` & `contract/digest` | Byte-for-byte identical to Spec 0021 (`:architecture` unchanged). | `:depends-on` is inside `:architecture`, which is already pinned in `canonical-contract-basis`; adding/editing/removing `:depends-on` changes `contract/digest`. |
| `axarch:project-failure-review` component entries | Omits `"depends-on"` key when absent on declared component — byte-for-byte identical to Spec 0021. | Projects `"depends-on"` as vector of `{:target <id> :target-name <name> :relationship <str>}` in declaration order. |
| `axreview:harness-markdown` | `# Correctness review for <project>` unchanged; existing C4 table & Mermaid unchanged. | Appends dashed `C<i> -.->|"..."| C<j>` Mermaid edges and `### Component dependencies` table. |
| `axreview:review-markdown` | Retitled to `# C4 architecture & failure-injection review for <project>`. | Retitled + dashed Mermaid edges + `### Component dependencies` table. |
| `axreview:visual-review-html` | Retitled + interactive SVG across all 3 C4 zoom levels + `<noscript>` static SVG (when `:architecture` present); zero `http://`/`https://` and zero unsafe DOM sinks. | Same, plus dashed inter-component `:depends-on` Bezier arrows in Components SVG, `<noscript>` SVG, and synchronized Component Inspector. |

---

## 2. Pillar 1 — Optional Inter-Component C4 Dependencies (`src/architecture.lisp`, `src/dsl.lisp`, `src/packages.lisp`)

### 2.1 Constants & Closed Schemas (`src/architecture.lisp`, `src/packages.lisp`)

Export from `#:axiom.architecture` (`#:axarch`):
- `+max-component-dependencies+ = 64`
- `arch-dep-shape!`

Update/register closed schemas via `axv:defschema` (automatically published in `lang-spec` `:schemas`):
```lisp
(defconstant +max-component-dependencies+ 64)

(axv:defschema arch-component-shape! "architecture component"
    ("id" "name" "purpose" "caller" "relationship" "inputs")
    ("obligations" "code" "depends-on"))

(axv:defschema arch-dep-shape! "architecture component dependency"
    ("target" "relationship"))
```

### 2.2 Two-Pass Dependency Validation (`axarch:validate-architecture!`)

Inside `validate-architecture!`, keep Pass 1 over `comps-vec` unchanged so `by-id` and `comp-list` contain every declared component ID and map before any `:depends-on` target is resolved. This naturally supports forward references (`C0` depending on `C2`) and mutual dependencies between distinct components (`A -> B` and `B -> A`).

After Pass 1 (and after reversing `comp-list` / `comp-id-list` to declaration order), run **Pass 2** over `comp-list`:

```lisp
(dolist (comp comp-list)
  (when (axv:ax-map-contains-kw? comp "depends-on")
    (let* ((comp-id-v (field comp "id"))
           (comp-id-str (axv:ax-str-val comp-id-v))
           (deps-v (field comp "depends-on"))
           (seen-targets (make-hash-table :test #'equal)))
      (unless (and (axv:ax-vec-p deps-v)
                   (<= (axv:ax-count deps-v) +max-component-dependencies+))
        (axv:invalid! "Architecture component :depends-on must be a vector of at most 64 dependencies"
                      (axv:ax-map-of "reason" (axv:kw "invalid-component-dependencies")
                                     "component" comp-id-v)))
      (loop for dep across (axv:ax-vec-items deps-v)
            do (arch-dep-shape! dep)
               (let ((target-v (field dep "target"))
                     (rel-v (field dep "relationship")))
                 (unless (and (axv:id-val-p target-v)
                              (gethash (axv:ax-str-val target-v) by-id))
                   (axv:invalid! "Unknown architecture component dependency :target"
                                 (axv:ax-map-of "reason" (axv:kw "unknown-dependency-target")
                                                "component" comp-id-v
                                                "target" (or target-v axv:+nil+))))
                 (let ((target-str (axv:ax-str-val target-v)))
                   (when (string= target-str comp-id-str)
                     (axv:invalid! "Architecture component cannot depend on itself"
                                   (axv:ax-map-of "reason" (axv:kw "self-dependency-forbidden")
                                                  "component" comp-id-v
                                                  "target" target-v)))
                   (when (gethash target-str seen-targets)
                     (axv:invalid! "Duplicate dependency :target in architecture component"
                                   (axv:ax-map-of "reason" (axv:kw "duplicate-dependency-target")
                                                  "component" comp-id-v
                                                  "target" target-v)))
                   (setf (gethash target-str seen-targets) t)
                   (unless (and (axv:ax-str-p rel-v)
                                (axv:non-blank-str-p (axv:ax-str-val rel-v)
                                                     +max-arch-label-length+))
                     (axv:invalid! "Architecture dependency :relationship must be nonblank text <= 256 chars"
                                   (axv:ax-map-of "reason" (axv:kw "invalid-dependency-relationship")
                                                  "component" comp-id-v
                                                  "target" target-v
                                                  "relationship" (or rel-v axv:+nil+))))))))))
```

Error-reason contract summary (all exit `4`, `:error :invalid`):
- Non-vector or `> 64` entries in `:depends-on` -> `:invalid-component-dependencies`
- Non-map entry, missing `:target`/`:relationship`, or extra unknown key -> closed `arch-dep-shape!` schema rejection (`:invalid`)
- Invalid ID syntax or undeclared `:target` -> `:unknown-dependency-target`
- `:target` equals owning component `:id` -> `:self-dependency-forbidden`
- Repeated `:target` within the same component's `:depends-on` -> `:duplicate-dependency-target`
- Blank, non-string, or `> 256`-char `:relationship` -> `:invalid-dependency-relationship`

### 2.3 Failure Review Projection (`axarch:project-failure-review`)

In `project-failure-review`, when constructing each component entry `cm` in `comp-entries`:
```lisp
(when (axv:ax-map-contains-kw? comp "depends-on")
  (let ((proj-deps
          (loop for dep across (axv:ax-vec-items (field comp "depends-on"))
                for t-id = (field dep "target")
                for t-comp = (gethash (axv:ax-str-val t-id) (arch-index-by-id arch-index))
                collect (axv:ax-map-of
                         "target" t-id
                         "target-name" (field t-comp "name")
                         "relationship" (field dep "relationship")))))
    (setf cm (axv:ax-map-assoc-kw cm "depends-on" (axv:seq->ax-vec proj-deps)))))
```
Because `validate-architecture!` has already verified every `t-id` exists in `by-id`, `t-comp` is guaranteed non-nil. When `:depends-on` is absent on `comp`, `"depends-on"` is omitted from `cm`, keeping Spec 0021 payloads byte-for-byte unchanged.

### 2.4 Common Lisp DSL (`src/packages.lisp`, `src/dsl.lisp`)

1. Export `#:c4-dep` from `#:axiom.dsl` (automatically inherited by `#:axiom.dsl.user`).
2. Implement `c4-dep`:
   ```lisp
   (defun c4-dep (target relationship)
     (when (ax-nil? target)
       (axv:invalid! "c4-dep requires a non-nil target component id" nil))
     (when (ax-nil? relationship)
       (axv:invalid! "c4-dep requires a non-nil relationship description" nil))
     (axv:ax-map-of "target" (->ax target)
                    "relationship" (->ax relationship)))
   ```
3. Extend `defcomponent`:
   - Add `"depends-on"` to the closed allowed key list and `:seq-keys` in `%parse-closed-kv-args`:
     `("name" "purpose" "caller" "relationship" "inputs" "obligations" "code" "depends-on")`
     `:seq-keys '("inputs" "obligations" "depends-on")`
   - Passing `:depends-on nil` or a scalar/map/set fails closed inside `%coerce-strict-seq->ax-vec`.
   - Passing `:depends-on #()` or `:depends-on (vec)` yields an empty `ax-vec` (valid zero-edge declaration).
   - Passing `:depends-on (vec (c4-dep "health-monitor" "Checks liveness"))` yields the canonical dependency vector.
4. Extend `%write-architecture-inspection` in `src/dsl.lisp`:
   - Keep the existing 6-column component table unchanged.
   - When at least one component has non-empty `:depends-on`, emit a `### Component Dependencies` Markdown table (`| Source | Target | Relationship |`) with every value escaped via `%md-code`.

---

## 3. Pillar 2 — C4 Review Framing, Interactive Vector SVG & Markdown Dashed Edges (`src/review.lisp`, `src/harness.lisp`)

### 3.1 Review Framing & CLI Help

- **`src/review.lisp:review-markdown`:**
  - Change heading to `# C4 architecture & failure-injection review for ~A`.
- **`src/review.lisp:visual-review-html`:**
  - `<title>Axiom C4 Architecture &amp; Failure Injection Review — ~A (~A)</title>`
  - Server-side fallback `<h1>Axiom C4 Architecture &amp; Failure Injection Review: ~A</h1>`
  - Client JS `renderHeader`: `mk('h1', null, 'Axiom C4 Architecture & Failure Injection Review: ' + fmtVal(data['project/id']))`
- **`src/harness.lisp:lang-spec-value`:**
  - Update `"review"` entry description in `+cli-commands+` (or `lang-spec-value`) to:
    `"Emit a read-only C4 architecture & failure-injection review projection with interactive offline SVG C4 diagrams, shortest witnessed replays, and C4 component ownership."`
  - Add `"max-component-dependencies" (axv:make-ax-int axarch:+max-component-dependencies+)` to the `"limits"` map in `lang-spec-value`.

### 3.2 Zero-`http://` HTML5 SVG Namespace Probe & Safe DOM Construction

To create real vector SVG elements in client-side JS without placing the literal string `http://www.w3.org/2000/svg` anywhere in the HTML document:

1. In `visual-review-html`, emit an invisible HTML5 `<svg>` probe element **outside** `#axiom-app` (immediately before `<div id="axiom-app">`) so `clear(app)` never destroys it on re-render:
   ```html
   <svg id="c4-svg-ns" width="0" height="0" aria-hidden="true" style="position:absolute;width:0;height:0;overflow:hidden"></svg>
   ```
   Notice: zero `xmlns="http://..."` attribute! HTML5 (`<!DOCTYPE html>`) parses `<svg>` directly in the SVG namespace (`namespaceURI` resolves at runtime in the browser without any `http://` literal in the HTML source).
2. In `+visual-review-js+`:
   ```js
   var svgProbe = document.getElementById('c4-svg-ns');
   var SVG_NS = (svgProbe && svgProbe.namespaceURI) ? svgProbe.namespaceURI : null;
   function mkSvg(tag, attrs, text) {
     var el = SVG_NS ? document.createElementNS(SVG_NS, tag) : document.createElement(tag);
     if (attrs) {
       Object.keys(attrs).forEach(function(k) {
         if (attrs[k] !== undefined && attrs[k] !== null) {
           el.setAttribute(k, String(attrs[k]));
         }
       });
     }
     if (text !== undefined && text !== null) { el.textContent = String(text); }
     return el;
   }
   ```
3. Every dynamic text string (system/container/component names, callers, relationships, code pointers, statuses) is written ONLY via `.textContent` (both on `<text>` and `<title>` hover tooltips). Zero `innerHTML`, `outerHTML`, `insertAdjacentHTML`, `document.write`, `eval(`, or `new Function`.

### 3.3 Vector SVG Layout & Arrowhead Markers Across All 3 C4 Zoom Levels

Inside `renderC4`, build a shared `<defs>` helper emitting three deterministic `<marker>` arrowheads:
- `c4-arrow` — fill `#60a5fa` (solid caller relationships)
- `c4-arrow-dep` — fill `#a78bfa` (dashed inter-component `:depends-on` edges)
- `c4-arrow-fail` — fill `#f87171` (edges incident to failed, active-step-owner, or selected components)

Add a shared `svgClip(text, maxLen)` helper (truncating with `...` for visual fit while putting the full untruncated string inside an SVG `<title>` element via `.textContent`).

1. **Context view (`state.c4View === 'context'`):**
   - Left column (`x = 24`, width `220`, height `68`, vertical gap `20`): Caller boxes (`[Person / Caller]`, caller name).
   - Right column (`x = 460`, width `360`, height `140`, vertically centered): Software System node (`[Software System]`, `arch.system.name`, wrapped/clipped `arch.system.purpose`, summary pill `<N> components · <VERDICT>`, stroke color reflecting overall verdict/health).
   - Solid curved cubic Bezier arrows (`marker-end="url(#c4-arrow)"`, or `#c4-arrow-fail` if any component owned by that caller is failed) from each caller's right edge to the Software System node's left edge, with a midpoint relationship label `<text>`.
2. **Container view (`state.c4View === 'container'`):**
   - Left column: Caller boxes (`[Person / Caller]`).
   - Right side: Dashed System Boundary (`<rect class="c4-svg-boundary-sys" stroke-dasharray="7 4" ...>` titled `[Software System] <system.name>`) enclosing the Container box (`[Container: <technology>]`, `container.name`, `container.purpose`, `<N> components · <failed> failed`).
   - Solid curved cubic Bezier arrows from each caller across the System Boundary into the Container node, labeled with caller relationships.
3. **Components view (`state.c4View === 'components'`):**
   - Left column (`x = 24`, width `210`): Caller boxes (`[Person / Caller]`).
   - Right side: Dashed System Boundary enclosing Dashed Container Boundary (`[Container: <technology>] <container.name>`) enclosing clickable SVG Component nodes (`<g class="c4-node c4-comp-node status-<st> [active-owner] [selected]" role="button" tabindex="0" data-comp-id="...">`).
   - **Scalable Layout (`1..64` components):**
     - For `<= 6` components: 1 vertical column inside the Container Boundary (`width = 300`, `height = 92`, `gap = 22`), leaving a dedicated right-hand dependency lane (`+240px`) for clean non-overlapping cubic Bezier `:depends-on` arcs with staggered lane offsets and readable relationship labels!
     - For `> 6` components: deterministic 2-column grid inside the Container Boundary with clean right/outer routing lanes and dynamic `viewBox` width/height so all `1..64` components remain legible and bounded.
   - Each SVG Component node renders:
     - Rounded `<rect>` styled by status (`status-healthy` emerald, `status-deferred` amber, `status-failed` crimson, `active-owner` sky highlight ring, `selected` crisp white/blue halo)
     - Top row: `[Component]` stereotype + status pill (`HEALTHY` / `DEFERRED` / `FAILED`)
     - Title row: `comp.name` + `(comp.id)`
     - Meta row: `<k> input(s)` + code pointer (`file:lines` or `symbol` when declared)
     - `<title>` tooltip with full untruncated `name`, `id`, `purpose`, `caller`, `relationship`, and `code`.
   - **Caller-to-Component edges:** solid cubic Bezier `<path>` (`marker-end="url(#c4-arrow)"` or `url(#c4-arrow-fail)` when component is failed/active-owner) with centered relationship `<text>`.
   - **Inter-Component `:depends-on` edges:** for every component `src` and each `dep` in `(src['depends-on'] || [])`, locate target node `dst` by `dep.target` and emit a dashed cubic Bezier `<path class="c4-edge c4-edge-dep ..." stroke-dasharray="6 4" marker-end="url(#c4-arrow-dep)">` (upgraded to `c4-arrow-fail` and `.edge-highlight` when `src` or `dst` is selected, failed, or active-owner) routed cleanly via staggered right-hand arcs (offset by arc index so multiple dependency edges never overlap), with a background pill + `<text>` label showing `dep.relationship` and full `<title>` tooltip (`src.name -> dst.name: relationship`).
   - **Interactive Selection & Synchronized Inspector:**
     - Clicking or pressing Enter/Space on any SVG component node calls `selectComponent(comp.id)`: sets `state.selectedCompId = comp.id`, jumps the failure replay player (`stopPlay()`, `state.failIdx = i`, `state.stepIdx = 0`) if a failure routes to `comp.id`, and re-renders.
     - Below the SVG canvas, render:
       1. A **Component Inspector** panel (`div.c4-inspector`) whenever `state.selectedCompId` (or `activeStepOwnerId()`) is set, displaying component name/ID/status, purpose, caller + relationship, owned inputs, outgoing `:depends-on` targets + relationships, incoming dependents, and `:code` pointer.
       2. The synchronized accessible **Component Cards** grid (`div.c4-cards`), highlighting `.active-owner`, `.selected`, and `.status-<st>`, and displaying outgoing `:depends-on` chips when present.

### 3.4 Deterministic Server-Side `<noscript>` Static HTML5 `<svg>` (`src/review.lisp`)

Add a pure CL helper `render-noscript-c4-svg (out proj)`:
- Invoked inside `visual-review-html` between `<noscript>` and `</noscript>` whenever `(axv:ax-map-p (field proj "architecture"))` is true (when `:architecture` is absent, emit the clean fallback `<noscript><p class="muted">...</p></noscript>`).
- Generates deterministic, strictly `html-escape`d HTML5 `<svg class="c4-svg c4-svg-noscript" role="img" aria-label="..." viewBox="0 0 W H">` (ZERO `xmlns="http://..."` attribute, ZERO `http://` or `https://`):
  - `<defs>` with `<marker id="c4-ns-arrow">`, `<marker id="c4-ns-arrow-dep">`, `<marker id="c4-ns-arrow-fail">`.
  - When `(<= (length comps) 16)`: renders every unique caller box on the left, dashed System Boundary and Container Boundary on the right, every component box (with status color, name, ID, status badge, input count, code pointer), solid caller -> component Bezier paths with labels, and dashed inter-component `:depends-on` Bezier paths with staggered right-hand arcs and labels.
  - When `(> (length comps) 16)`: renders a compact System + Container summary SVG (callers -> System Boundary -> Container node showing `<N> components`) plus a `<p class="muted">` note so HTML size remains strictly bounded even at the 64-component cap.
- **Strict Escaping Rule:** Every single dynamic value interpolated into SVG attributes (`aria-label`) or SVG elements (`<title>`, `<text>`) MUST pass through `(html-escape ...)` (which escapes `&`, `<`, `>`, `"`, `'`, and invisible/bidi/line-separator codepoints `U+200B..U+200F`, `U+2028..U+202E`, `U+2060..U+206F`, `U+FEFF`).

### 3.5 Markdown Mermaid Dashed Edges & Dependencies Table (`src/review.lisp:show-architecture-markdown`)

In `show-architecture-markdown`:
1. Keep the existing `## C4 Architecture` heading, System/Container/Model bullets, and 6-column component table unchanged.
2. Collect all declared component dependencies `(src-comp . dep)` across `comps` in declaration order. When non-empty, emit:
   ```markdown
   ### Component dependencies

   | Source | Target | Relationship |
   | --- | --- | --- |
   | `write-ingress` | `health-monitor` (`Health & Fence Monitor`) | `Checks primary serving authority` |
   ```
   (Every cell escaped via `system-text`.)
3. Inside the existing `<= 16` component Mermaid `flowchart LR` block:
   - Build `comp-idx-by-id` mapping `(label (field comp "id"))` -> `i` (`0..m-1`).
   - After emitting caller edges `U<k> -->|"..."| C<i>`, emit every `:depends-on` edge using ONLY synthetic sequential node IDs and `diagram-label`:
     ```lisp
     (loop for comp in comps for i from 0
           do (dolist (dep (items (field comp "depends-on")))
                (let ((j (gethash (label (field dep "target")) comp-idx-by-id)))
                  (when j
                    (format out "    C~D -.->|\"~A\"| C~D~%"
                            i (diagram-label (field dep "relationship") aliases) j)))))
     ```
   - `show-aliases` prints `#### Diagram labels` covering any aliased dependency relationships automatically.

---

## 4. Pillar 3 — Example Adoption, Unit/E2E Tests & Gate Integration

### 4.1 Runnable Failover Example (`examples/visual-failure-review/contracts/failover_service.{lisp,edn}`)

Add realistic `:depends-on` edges to `*failover-architecture*` in `failover_service.lisp` using `c4-dep`:
- `write-ingress`:
  - `(c4-dep "health-monitor" "Checks primary serving authority")`
- `recovery-controller`:
  - `(c4-dep "health-monitor" "Verifies old primary is fenced before promotion")`
  - `(c4-dep "write-ingress" "Reopens durable write ingress after promotion")`

Emit `examples/visual-failure-review/contracts/failover_service.edn` via `./scripts/axiom-dsl-emit` and verify byte-for-byte re-emission parity in `test/test_visual_failure_review.py` while confirming all existing healthy, broken-promotion, surviving-fault, trailing-fault-mismatch, recovery-failed, effect-leak, stale-receipt, and missing-baseline scenarios keep their exact verdicts and replays.

### 4.2 Unit & E2E Test Matrix

- **Update Spec 0021 heading assertions:**
  - `test/spec-0021-dsl-review-test.lisp`: `# C4 architecture & failure-injection review for \`cli-vis-proj\``
  - `test/test_visual_failure_review.py`: `# C4 architecture & failure-injection review for`
- **New pure CL unit suite `test/spec-0022-c4-svg-review-test.lisp` (wired into `test/run-tests.lisp`):**
  1. Valid forward, backward, mutual, and empty `:depends-on` validation & `project-failure-review` `:target-name` resolution.
  2. All fail-closed `:depends-on` error reasons (`:unknown-dependency-target`, `:self-dependency-forbidden`, `:duplicate-dependency-target`, `:invalid-dependency-relationship`, `:invalid-component-dependencies` on `> 64`/non-vec, closed `arch-dep-shape!` unknown/missing key).
  3. DSL `c4-dep` & `defcomponent :depends-on` (nil guards, strict seq coercion, `inspect-markdown` `### Component Dependencies` escaping) and conditional `contract/digest` sensitivity vs legacy backward compatibility.
  4. Markdown `review-markdown` heading, `### Component dependencies`, Mermaid dashed edges `C<i> -.->|"..."| C<j>` with synthetic IDs + `diagram-label` + 16-component cap.
  5. Offline HTML `visual-review-html`: retitled `<title>` / `<h1>` / JS header, `<svg id="c4-svg-ns">`, `<defs><marker>` (`c4-arrow`, `c4-arrow-dep`, `c4-arrow-fail`), all 3 C4 zoom levels (`context`/`container`/`components`) & Component Inspector in JS, deterministic `<noscript>` static HTML5 `<svg>`, strict CSP, zero `http://`/`https://`, zero unsafe DOM sinks, and adversarial XSS/bidi/line-separator escaping across `:depends-on`/`:relationship`/`:caller`/`:name`.
  6. `lang-spec-value` updated `"review"` description, `max-component-dependencies`, and `arch-dep-shape!`.
- **Extended E2E suite `test/test_visual_failure_review.py` & `scripts/check`:**
  - E2E tests for `failover_service.{lisp,edn}` parity + `:depends-on` projection, all 4 fail-closed `:depends-on` CLI exit-`4` reasons, Mermaid dashed edges, HTML SVG + `<noscript>` SVG + zero `http://`/`https://` + XSS escaping across `:depends-on`/`:relationship`/`:caller`/`:name`.
  - Spec 0022 model parity (`defspec0022-harness` verbatim across all 3 `.lisp` files + live `./scripts/axiom-dsl-emit` byte-for-byte parity on `specs/0022-c4-architecture-svg-review/models/c4_svg_review_{defer,deny,allow}.edn`), CLI gates, and Stage-3 mutation probes wired into `scripts/check`.
