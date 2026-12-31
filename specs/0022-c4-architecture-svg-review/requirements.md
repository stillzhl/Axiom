# 0022 — C4 Architecture & Failure Injection SVG Review

**Proposed.** Builds directly on Spec 0021 (*Visual Failure Review & Declarative Failure Injection*) to elevate Axiom's visual review surface into a first-class **C4 Architecture & Failure Injection Review** featuring interactive offline vector SVG C4 diagrams across all three C4 zoom levels (`Context`, `Container`, `Components`), optional inter-component C4 dependencies (`:depends-on`) with fail-closed validation and Mermaid dashed edges, a deterministic server-side `<noscript>` static HTML5 `<svg>` diagram, and 100% preservation of Axiom's pure `:cl` offline security guarantees and Spec `0001`–`0021` backward compatibility.

## Requirements

### `REQ-C4R-001` — C4 Architecture & Failure Injection Review Framing & Pure Offline Security

1. **Retitled Markdown & HTML Review Surfaces (`src/review.lisp`):**
   - `axreview:review-markdown` MUST emit the top-level heading:
     `# C4 architecture & failure-injection review for <project>`
     (retaining `axreview:harness-markdown`'s `# Correctness review for <project>` unchanged for full Spec `0014`–`0021` compatibility, and retaining the explicit advisory blockquote).
   - `axreview:visual-review-html` MUST emit:
     - Server-side `<title>`: `<title>Axiom C4 Architecture &amp; Failure Injection Review — <project> (<verdict>)</title>`
     - Server-side fallback `<h1>`: `<h1>Axiom C4 Architecture &amp; Failure Injection Review: <project></h1>`
     - Client-side JS `renderHeader` `<h1>` (via `.textContent`): `Axiom C4 Architecture & Failure Injection Review: <project>`
2. **CLI Help / Language Catalog Description (`src/harness.lisp`):**
   - Update the `"review"` CLI command description in `axh:lang-spec-value` to describe C4 architecture & failure-injection review (with offline vector SVG C4 diagrams, shortest witnessed replays, and C4 component ownership).
   - Surface Spec 0022 limits (`"max-component-dependencies"` = `64`) and the closed `arch-dep-shape!` schema automatically in `axiom lang-spec`.
3. **Pure Core & Offline HTML Security Invariants:**
   - Maintain 100% pure `:cl` core (`:use #:cl` only across all 9 pure core modules `src/system.lisp`, `src/histories.lisp`, `src/refinement.lisp`, `src/architecture.lisp`, `src/faults.lisp`, `src/smt.lisp`, `src/harness.lisp`, `src/review.lisp`, `src/dsl.lisp`; zero filesystem/network/process I/O; zero `eval`/`load`/`compile`).
   - Maintain strict Content Security Policy on both `visual-review-html` and `diagnostic-html`:
     `default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; base-uri 'none'`.
   - Zero external URLs or protocol tokens (`http://`, `https://`, `<link`, `<img`) anywhere in rendered HTML, CSS, SVG, or embedded JS.
   - Zero unsafe DOM sinks (`innerHTML`, `outerHTML`, `insertAdjacentHTML`, `document.write`, `eval(`, `new Function`).
   - Preserve the explicit advisory boundary banner (`Verdicts are computed exclusively by Axiom's offline evaluator; this visual view is advisory.`) and script-safe JSON escaping (`<`, `>`, `&`, `U+2028`, `U+2029`).

### `REQ-C4R-002` — Interactive Offline Vector SVG C4 Model Architecture Diagrams

1. **Zero-`http://` HTML5 SVG Namespace Resolution (`src/review.lisp`):**
   - Emit a hidden HTML5 SVG probe element `<svg id="c4-svg-ns" ...></svg>` outside `#axiom-app` so HTML5 natively assigns it the SVG namespace without placing any literal `http://` string in the document.
   - Client-side JS MUST resolve `SVG_NS` from `document.getElementById('c4-svg-ns').namespaceURI` and construct every SVG node strictly via `document.createElementNS(SVG_NS, tag)`, `setAttribute(...)`, and `.textContent` (100% XSS-safe).
2. **Explicit Vector Arrowhead Markers:**
   - Every rendered `<svg class="c4-svg" role="img" ...>` MUST declare `<defs>` with explicit `<marker>` arrowheads:
     - `c4-arrow` — solid caller-to-system/container/component edges
     - `c4-arrow-dep` — dashed inter-component `:depends-on` edges
     - `c4-arrow-fail` — highlighted edges incident to a failed, active-step-owner, or selected component
3. **All Three Interactive C4 Zoom Levels (`renderC4`):**
   - **Context view (`context`):** Caller nodes (`[Person / Caller]`) → directed labeled arrows → Software System node (`[Software System]`, name, purpose, verdict & component count).
   - **Container view (`container`):** Caller nodes → dashed System Boundary containing the Container node (`[Container: <technology>]`, name, purpose, component count) with directed labeled arrows from each caller into the container.
   - **Components view (`components`):** Caller nodes → dashed System Boundary → dashed Container Boundary containing clickable SVG Component nodes (`[Component]`, name, ID, status badge, input count, code pointer) connected from callers by solid curved Bezier arrows with relationship labels, PLUS inter-component dashed curved Bezier arrows with relationship labels for every declared `:depends-on` edge.
   - **Interactive Selection & Synchronization:** Clicking (or keyboard-activating via Enter/Space) any SVG component node MUST select that component, highlight its node and incident edges (and switch the failure replay player to a failure owned by that component when present), and update both the synchronized **Component Inspector** panel (showing purpose, caller, owned inputs, outgoing `:depends-on` edges, incoming dependents, and `:code` pointer) and the synchronized accessible component cards below.
4. **Deterministic Server-Side `<noscript>` Static HTML5 `<svg>` C4 Diagram:**
   - When `:architecture` is declared on the harness, `axreview:visual-review-html` MUST emit a deterministic server-side `<noscript>` static HTML5 `<svg class="c4-svg c4-svg-noscript" ...>` (with zero `xmlns="http://..."` attribute, zero `http://`/`https://`, and 100% `html-escape` applied to every dynamic text label and attribute) rendering callers, system/container boundaries, component nodes, caller arrows, and dashed `:depends-on` arrows so the C4 diagram remains visible when JavaScript is disabled.

### `REQ-C4R-003` — Optional Inter-Component C4 Dependencies (`:depends-on`) (100% Backwards-Compatible)

1. **Closed Schema & Bounds (`src/architecture.lisp`, `src/packages.lisp`):**
   - Extend `axarch:arch-component-shape!` with optional `"depends-on"` (keeping all existing keys unchanged).
   - Register and export `axarch:arch-dep-shape!` (`("target" "relationship")`, closed) and `axarch:+max-component-dependencies+` (`64`).
   - Existing harnesses and contracts without `:depends-on` MUST remain 100% valid and produce byte-for-byte identical `canonical-contract-basis`, `contract/digest`, `decision/id`, and `project-failure-review` outputs.
   - When `:depends-on` is present on an architecture-declared harness, because `:architecture` is pinned in `canonical-contract-basis`, any change to `:depends-on` MUST change `contract/digest`.
2. **Fail-Closed Validation (`exit 4`, `:invalid`) in `axarch:validate-architecture!`:**
   - `:depends-on`, when present, MUST be an `ax-vec` of `0..64` dependency maps (else `:invalid`, `:reason :invalid-component-dependencies`).
   - Each dependency entry MUST satisfy `arch-dep-shape!` (closed map with required `:target` and `:relationship`; malformed shape, non-map, missing key, or extra key -> `:invalid`).
   - Forward references to components declared later in `:components` and mutual dependencies between distinct components (`A -> B` and `B -> A`) MUST be accepted via two-pass component validation.
   - Reject with explicit fail-closed reasons:
     - Unknown or invalid `:target` component ID -> `:invalid`, `:reason :unknown-dependency-target`
     - Self-dependency (`target == component.id`) -> `:invalid`, `:reason :self-dependency-forbidden`
     - Duplicate `:target` within the same component's `:depends-on` -> `:invalid`, `:reason :duplicate-dependency-target`
     - Blank, non-string, or `> 256`-char `:relationship` -> `:invalid`, `:reason :invalid-dependency-relationship`
3. **Failure Review Projection (`axarch:project-failure-review`):**
   - When `:depends-on` is present on a component, project `:depends-on` into that component's record as a vector of `{:target <target-id> :target-name <target-name> :relationship <relationship>}` maps in declaration order (omitting `:depends-on` when absent on the declared component to preserve 100% backward compatibility).
4. **Common Lisp DSL (`src/dsl.lisp`, `src/packages.lisp`):**
   - Export `(c4-dep target relationship)` from `#:axiom.dsl` (inherited by `#:axiom.dsl.user`), rejecting `nil`/`+ax-nil+` for either argument fail-closed.
   - Extend `defcomponent` to accept optional `:depends-on`, coercing via `%coerce-strict-seq->ax-vec` (rejecting CL `nil`, maps, sets, scalars fail-closed).
   - Surface declared `:depends-on` edges (escaped via `%md-code`) in `axdsl:inspect-markdown` when present.
5. **Markdown Mermaid Dashed Edges (`src/review.lisp:show-architecture-markdown`):**
   - Emit dashed Mermaid edges `C<i> -.->|"<escaped-relationship>"| C<j>` inside the C4 `flowchart LR` diagram for every declared `:depends-on` edge, strictly using synthetic sequential node IDs `C0..Cm`, sanitizing all relationship labels via `diagram-label` + `show-aliases`, and honoring the existing 16-component diagram cap.
   - When any component declares non-empty `:depends-on`, also render an escaped `### Component dependencies` table under `## C4 Architecture`.

### `REQ-C4R-004` — Example Adoption, Comprehensive Unit/E2E Tests & Documentation

1. **Example Adoption (`examples/visual-failure-review/contracts/failover_service.{lisp,edn}`):**
   - Update `examples/visual-failure-review/contracts/failover_service.lisp` to declare realistic `:depends-on` C4 edges using `c4-dep` across `write-ingress`, `health-monitor`, and `recovery-controller`, and emit static Canonical v1 `examples/visual-failure-review/contracts/failover_service.edn` via `./scripts/axiom-dsl-emit` while preserving all existing scenarios, fault controls, SMT proofs, and verdicts.
2. **Unit & E2E Test Coverage:**
   - Update review heading assertions in `test/spec-0021-dsl-review-test.lisp` and `test/test_visual_failure_review.py`.
   - Add pure Common Lisp unit test suite `test/spec-0022-c4-svg-review-test.lisp` (registered in `test/run-tests.lisp`) covering valid forward/mutual `:depends-on`, all fail-closed `:depends-on` error reasons, `c4-dep` & `defcomponent :depends-on` DSL guards, conditional `contract/digest` sensitivity & legacy compatibility, Mermaid dashed edges & 16-component cap, interactive SVG JS generation markers/views/inspector, `<noscript>` static HTML5 `<svg>`, zero `http://`/`https://`, and XSS escaping across `:depends-on`/`:relationship`/`:caller`/`:name`.
   - Add end-to-end tests in `test/test_visual_failure_review.py` verifying CLI `evaluate --format html`, `review --format html|markdown|json`, `failover_service.{lisp,edn}` re-emission parity and `:depends-on` projection, all 4 fail-closed `:depends-on` CLI exit-`4` reasons, Mermaid dashed edges, `<svg>` + `<noscript>` SVG + zero `http://`/`https://` + XSS escaping across `:depends-on`/`:relationship`/`:caller`/`:name`, and `axiom lang-spec`.
   - Wire Spec 0022 model parity, CLI gates, and Stage-3 mutation probes into `scripts/check`, and pass full `AXIOM_REQUIRE_Z3=1 ./scripts/check`.
3. **Documentation & Verification Record:**
   - Update `docs/roadmap.md` and `specs/0022-c4-architecture-svg-review/verification.md` with honest provenance and exact verification evidence.
