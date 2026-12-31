# 0022 — Tasks

Implementation DAG: `T1 (spec + pre-implementation models + independent review)` -> `T2-arch-deps-and-dsl` -> `T3-c4-svg-and-review` -> `T4-example-tests-and-docs`.

- [x] **T1 — Spec 0022 documentation & pre-implementation native Common Lisp -> static Canonical v1 `.edn` meta-harness models (`specs/0022-c4-architecture-svg-review/`)**
  - Author `specs/0022-c4-architecture-svg-review/{requirements,design,tasks,verification}.md`.
  - Author and machine-validate 3 native Common Lisp meta-harness models under `specs/0022-c4-architecture-svg-review/models/` sharing the exact same `(defun defspec0022-harness ...)` helper verbatim byte-for-byte across all 3 files, and emit static Canonical v1 `.edn` via `bash scripts/axiom-dsl-emit`:
    - `c4_svg_review_defer.{lisp,edn}` (`:defer`, exit `3`, quarantined `:claim-asserted`, `axiom next` eligible = `["T2-arch-deps-and-dsl"]`).
    - `c4_svg_review_deny.{lisp,edn}` (`:deny`, exit `2`, concrete adversarial counterexamples firing 100% of Stage-2 defect and missing-coverage Horn rules verified via `axiom query`).
    - `c4_svg_review_allow.{lisp,edn}` (`:allow`, exit `0`, allow-listed cross-family `#(:known-frontier-model ?model ?family)` provenance `:neon` vs `:carbon`, zero wildcards on reason keywords, 100% single-fact-drop + per-argument mutation + targeted red-team probes blocked).
  - **Hard Independent Frontier Model Review Gate before `T2`–`T4`:** Obtain independent review and approval from a distinct frontier model family (`gemini-4-carbon-high`, `:carbon`) reviewing `gemini-4-neon-high` (`:neon`) work and record honest provenance in `verification.md` *(cleared by `spec0022-carbon-reviewer` `gemini-4-carbon-high` `:carbon`, verdict `APPROVED` / `APPROVED_WITH_MINOR_NOTES`, `0 P0`, `0 P1`, `3 P2` guardrails `P2-1`–`P2-3`, `#91`, `65/65` red-team probes blocked)*.

- [x] **T2-arch-deps-and-dsl — Optional `:depends-on` Schema, Validation, Projection, DSL & `lang-spec` (`src/packages.lisp`, `src/architecture.lisp`, `src/dsl.lisp`, `src/harness.lisp`)**
  - Export `+max-component-dependencies+` (`64`) and `arch-dep-shape!` from `#:axiom.architecture` (`src/packages.lisp`, `src/architecture.lisp`).
  - Extend `arch-component-shape!` with optional `"depends-on"` and register closed `arch-dep-shape!` (`("target" "relationship")`).
  - Implement two-pass `:depends-on` validation in `axarch:validate-architecture!` supporting forward & mutual references and failing closed (`exit 4`) with `:invalid-component-dependencies`, `:unknown-dependency-target`, `:self-dependency-forbidden`, `:duplicate-dependency-target`, `:invalid-dependency-relationship`, and closed `arch-dep-shape!` rejection.
  - Project `:depends-on` (`{:target :target-name :relationship}`) into `axarch:project-failure-review` component records when present (omitting when absent for 100% backward compatibility).
  - Export `(c4-dep target relationship)` from `#:axiom.dsl` (`src/packages.lisp`, `src/dsl.lisp`), extend `defcomponent` with optional `:depends-on` coerced via `%coerce-strict-seq->ax-vec`, and emit `### Component Dependencies` in `inspect-markdown` when present.
  - Update `axh:lang-spec-value` in `src/harness.lisp` with `"max-component-dependencies"` and the updated `"review"` CLI description for C4 architecture & failure-injection review.

- [x] **T3-c4-svg-and-review — C4 Framing, Interactive Offline Vector SVG C4 Diagrams, `<noscript>` Static SVG & Mermaid Dashed Edges (`src/review.lisp`)**
  - Retitle `axreview:review-markdown` (`# C4 architecture & failure-injection review for <project>`) and `axreview:visual-review-html` (`<title>` & server/JS `<h1>` for `Axiom C4 Architecture & Failure Injection Review`).
  - Emit hidden HTML5 `<svg id="c4-svg-ns" ...></svg>` namespace probe outside `#axiom-app` (zero `http://`/`https://` literals) and upgrade client JS `renderC4` to render real interactive vector `<svg class="c4-svg" role="img" ...>` diagrams across all 3 C4 zoom levels (`context`, `container`, `components`) using `document.createElementNS(SVG_NS, ...)` + `.textContent`:
    - Explicit `<defs><marker>` arrowheads (`c4-arrow`, `c4-arrow-dep`, `c4-arrow-fail`).
    - Context view (callers -> Software System node), Container view (callers -> dashed System Boundary -> Container node), Components view (callers -> dashed System Boundary -> dashed Container Boundary -> clickable SVG Component nodes + solid caller Bezier arrows + dashed `:depends-on` Bezier arrows).
    - Click/keyboard selection of SVG component nodes updating active highlights, failure player selection, synchronized Component Inspector, and accessible cards below.
  - Emit deterministic server-side `<noscript>` static HTML5 `<svg class="c4-svg c4-svg-noscript" ...>` (100% `html-escape`d, zero `xmlns="http://..."`, bounded at 16 components with compact fallback above 16) when `:architecture` is present.
  - Extend `show-architecture-markdown` to emit dashed Mermaid edges `C<i> -.->|"..."| C<j>` using synthetic sequential IDs + `diagram-label` + `show-aliases` (within the 16-component cap) and an escaped `### Component dependencies` table when present.
  - Preserve strict CSP, zero external URLs, zero unsafe DOM sinks, and pure `:cl` core.

- [x] **T4-example-tests-and-docs — Example Adoption, Comprehensive Unit/E2E Tests, `scripts/check` & Docs (`examples/visual-failure-review/contracts/failover_service.{lisp,edn}`, `test/spec-0021-dsl-review-test.lisp`, `test/spec-0022-c4-svg-review-test.lisp`, `test/run-tests.lisp`, `test/test_visual_failure_review.py`, `scripts/check`, `docs/roadmap.md`, `specs/0022-c4-architecture-svg-review/verification.md`)**
  - Update `examples/visual-failure-review/contracts/failover_service.lisp` to declare realistic `:depends-on` edges via `c4-dep` and emit `examples/visual-failure-review/contracts/failover_service.edn` via `./scripts/axiom-dsl-emit` preserving all existing scenarios and verdicts.
  - Update heading assertions in `test/spec-0021-dsl-review-test.lisp` and `test/test_visual_failure_review.py`.
  - Add pure CL unit suite `test/spec-0022-c4-svg-review-test.lisp` (registered in `test/run-tests.lisp`) and new E2E tests in `test/test_visual_failure_review.py` covering valid `:depends-on`, all 4+ fail-closed `:depends-on` error reasons, Mermaid dashed edges, interactive SVG + `<noscript>` SVG + zero `http://`/`https://` + XSS escaping across `:depends-on`/`:relationship`/`:caller`/`:name`.
  - Wire Spec 0022 model parity, CLI gates, and Stage-3 mutation probes into `scripts/check` and pass `AXIOM_REQUIRE_Z3=1 ./scripts/check`.
  - Update `docs/roadmap.md` and `specs/0022-c4-architecture-svg-review/verification.md`.
