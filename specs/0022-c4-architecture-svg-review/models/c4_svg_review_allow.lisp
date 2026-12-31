;;; Spec 0022 Stage 3: C4 Architecture & Failure Injection SVG Review
;;; Verified target architecture contract expecting :allow (exit 0).
;;; Every Stage-3 fact is load-bearing across all 4 observation domains, with
;;; allow-listed cross-family (:neon vs :carbon) frontier-model review provenance.

(defun defspec0022-harness (project-id events)
  (defharness project-id
    :specs (vec (defspec "spec-0022-arch-deps-and-dsl" "r1" :accepted)
                (defspec "spec-0022-c4-svg-and-review" "r1" :accepted))
    :candidate (dict :contract-digest :auto)
    :required-observations
    (set-of :c4r/arch-deps-and-dsl-audit
            :c4r/svg-and-framing-audit
            :c4r/example-and-tests-audit
            :c4r/review-provenance-audit)
    :obligations
    (ax-into
     (vec (defobligation "ob-unit-arch-deps-and-dsl" :test-suite
            :suite "spec0022-arch-deps-and-dsl"
            :profile "depends-on-schema-validation-projection-dsl")
          (defobligation "ob-unit-c4-svg-and-review" :test-suite
            :suite "spec0022-c4-svg-and-review"
            :profile "c4-framing-offline-svg-noscript-mermaid")
          (defobligation "ob-prop-c4-deps-and-svg-bounds" :property
            :suite "spec0022-c4-bounds"
            :profile "depends-on-64-cap-and-svg-escaping"
            :min-seeds 100)
          (defobligation "ob-e2e-c4-svg-review" :test-suite
            :suite "spec0022-e2e-c4-svg-review"
            :profile "failover-example-cli-svg-xss-and-check")
          (defobligation "ob-no-core-impurity" :trace-invariant
            :invariant :no-core-impurity)
          (defobligation "ob-no-dep-schema-or-dsl-gap" :trace-invariant
            :invariant :no-dep-schema-or-dsl-gap)
          (defobligation "ob-no-svg-or-framing-gap" :trace-invariant
            :invariant :no-svg-or-framing-gap)
          (defobligation "ob-no-example-or-compat-gap" :trace-invariant
            :invariant :no-example-or-compat-gap)
          (defobligation "ob-no-self-review" :trace-invariant
            :invariant :no-self-review)
          (defobligation "ob-no-missing-t2-coverage" :trace-invariant
            :invariant :no-missing-t2-coverage)
          (defobligation "ob-no-missing-t3-coverage" :trace-invariant
            :invariant :no-missing-t3-coverage)
          (defobligation "ob-no-missing-t4-coverage" :trace-invariant
            :invariant :no-missing-t4-coverage)
          (defobligation "ob-no-missing-review-coverage" :trace-invariant
            :invariant :no-missing-review-coverage)
          (defobligation "ob-spec0022-gate-proved" :horn-goal
            :goal #(:spec0022-c4-svg-review-verified "run-1")))
     (deffault-matrix "fm-c4r"
       (dict :faults #(:unknown-dependency-target
                       :self-dependency-forbidden
                       :duplicate-dependency-target
                       :svg-http-namespace-leak
                       :xss-in-dep-relationship)
             :topologies #(:offline-c4-svg-review-gate)
             :durations #(1)
             :suite "spec0022-c4-svg-review-faults"
             :profile "fail-closed")))
    :rules
    (vec
     ;; -----------------------------------------------------------------
     ;; 1. Allow-listed lookup tables (closed-world domain defense)
     (defrule k-mod-system #(:known-pure-mod "src/system.lisp") :-
       #(:c4r/arch-deps-and-dsl-audit ?_))
     (defrule k-mod-histories #(:known-pure-mod "src/histories.lisp") :-
       #(:c4r/arch-deps-and-dsl-audit ?_))
     (defrule k-mod-refinement #(:known-pure-mod "src/refinement.lisp") :-
       #(:c4r/arch-deps-and-dsl-audit ?_))
     (defrule k-mod-architecture #(:known-pure-mod "src/architecture.lisp") :-
       #(:c4r/arch-deps-and-dsl-audit ?_))
     (defrule k-mod-faults #(:known-pure-mod "src/faults.lisp") :-
       #(:c4r/arch-deps-and-dsl-audit ?_))
     (defrule k-mod-smt #(:known-pure-mod "src/smt.lisp") :-
       #(:c4r/arch-deps-and-dsl-audit ?_))
     (defrule k-mod-harness #(:known-pure-mod "src/harness.lisp") :-
       #(:c4r/arch-deps-and-dsl-audit ?_))
     (defrule k-mod-review #(:known-pure-mod "src/review.lisp") :-
       #(:c4r/arch-deps-and-dsl-audit ?_))
     (defrule k-mod-dsl #(:known-pure-mod "src/dsl.lisp") :-
       #(:c4r/arch-deps-and-dsl-audit ?_))
     (defrule exp-dep-unknown #(:expected-dep-case :unknown-target 4 :invalid :unknown-dependency-target) :-
       #(:c4r/arch-deps-and-dsl-audit ?_))
     (defrule exp-dep-self #(:expected-dep-case :self-dep 4 :invalid :self-dependency-forbidden) :-
       #(:c4r/arch-deps-and-dsl-audit ?_))
     (defrule exp-dep-dup #(:expected-dep-case :duplicate-target 4 :invalid :duplicate-dependency-target) :-
       #(:c4r/arch-deps-and-dsl-audit ?_))
     (defrule exp-dep-blank-rel #(:expected-dep-case :blank-relationship 4 :invalid :invalid-dependency-relationship) :-
       #(:c4r/arch-deps-and-dsl-audit ?_))
     (defrule exp-dep-malformed #(:expected-dep-case :malformed-entry 4 :invalid :invalid-shape) :-
       #(:c4r/arch-deps-and-dsl-audit ?_))
     (defrule exp-dep-over-cap #(:expected-dep-case :exceeds-64-deps 4 :invalid :invalid-component-dependencies) :-
       #(:c4r/arch-deps-and-dsl-audit ?_))
     (defrule exp-dep-valid #(:expected-dep-case :valid-forward-and-mutual 0 :allow :projected-with-target-name) :-
       #(:c4r/arch-deps-and-dsl-audit ?_))
     (defrule exp-dep-compat #(:expected-dep-case :absent-depends-on-compat 0 :allow :unchanged-digest-and-projection) :-
       #(:c4r/arch-deps-and-dsl-audit ?_))
     (defrule k-dep-case #(:known-dep-case ?c) :-
       #(:expected-dep-case ?c ?_ ?_ ?_))
     (defrule k-dsldep-helper #(:known-dsl-dep-feature :c4-dep-helper) :-
       #(:c4r/arch-deps-and-dsl-audit ?_))
     (defrule k-dsldep-defcomp #(:known-dsl-dep-feature :defcomponent-depends-on) :-
       #(:c4r/arch-deps-and-dsl-audit ?_))
     (defrule k-dsldep-langspec #(:known-dsl-dep-feature :arch-dep-shape-in-lang-spec) :-
       #(:c4r/arch-deps-and-dsl-audit ?_))
     (defrule k-frame-md #(:known-framing-target :review-markdown-heading) :-
       #(:c4r/svg-and-framing-audit ?_))
     (defrule k-frame-html #(:known-framing-target :visual-html-title-and-h1) :-
       #(:c4r/svg-and-framing-audit ?_))
     (defrule k-frame-js #(:known-framing-target :client-js-header) :-
       #(:c4r/svg-and-framing-audit ?_))
     (defrule k-frame-cli #(:known-framing-target :cli-lang-spec-review-help) :-
       #(:c4r/svg-and-framing-audit ?_))
     (defrule k-svg-context #(:known-svg-view :context-svg) :-
       #(:c4r/svg-and-framing-audit ?_))
     (defrule k-svg-container #(:known-svg-view :container-svg) :-
       #(:c4r/svg-and-framing-audit ?_))
     (defrule k-svg-components #(:known-svg-view :components-svg-and-deps) :-
       #(:c4r/svg-and-framing-audit ?_))
     (defrule k-svg-inspector #(:known-svg-view :clickable-node-inspector-sync) :-
       #(:c4r/svg-and-framing-audit ?_))
     (defrule k-svg-noscript #(:known-svg-view :noscript-static-svg) :-
       #(:c4r/svg-and-framing-audit ?_))
     (defrule k-secmd-svg-ns #(:known-sec-md-check :svg-ns-probe-zero-http) :-
       #(:c4r/svg-and-framing-audit ?_))
     (defrule k-secmd-csp #(:known-sec-md-check :strict-csp-zero-unsafe-sinks) :-
       #(:c4r/svg-and-framing-audit ?_))
     (defrule k-secmd-xss #(:known-sec-md-check :xss-escaped-across-dep-fields) :-
       #(:c4r/svg-and-framing-audit ?_))
     (defrule k-secmd-mermaid #(:known-sec-md-check :mermaid-dashed-dep-edges) :-
       #(:c4r/svg-and-framing-audit ?_))
     (defrule k-secmd-cap #(:known-sec-md-check :mermaid-16-comp-cap-and-aliases) :-
       #(:c4r/svg-and-framing-audit ?_))
     (defrule k-ex-lisp #(:known-example-case :failover-lisp-deps-declared) :-
       #(:c4r/example-and-tests-audit ?_))
     (defrule k-ex-edn #(:known-example-case :failover-edn-reemit-parity) :-
       #(:c4r/example-and-tests-audit ?_))
     (defrule k-ex-verdicts #(:known-example-case :failover-all-verdicts-preserved) :-
       #(:c4r/example-and-tests-audit ?_))
     (defrule k-ex-docs #(:known-example-case :roadmap-and-verification-synced) :-
       #(:c4r/example-and-tests-audit ?_))
     (defrule k-suite-0022 #(:known-suite-case :spec-0022-cl-unit-suite) :-
       #(:c4r/example-and-tests-audit ?_))
     (defrule k-suite-0021 #(:known-suite-case :spec-0021-dsl-review-updated) :-
       #(:c4r/example-and-tests-audit ?_))
     (defrule k-suite-e2e #(:known-suite-case :test-visual-failure-review-e2e) :-
       #(:c4r/example-and-tests-audit ?_))
     (defrule k-suite-check #(:known-suite-case :full-scripts-check-gate) :-
       #(:c4r/example-and-tests-audit ?_))
     (defrule k-fm-neon-hi #(:known-frontier-model "gemini-4-neon-high" :neon) :-
       #(:c4r/review-provenance-audit ?_))
     (defrule k-fm-neon-xhi #(:known-frontier-model "gemini-4-neon-xhigh" :neon) :-
       #(:c4r/review-provenance-audit ?_))
     (defrule k-fm-carbon-hi #(:known-frontier-model "gemini-4-carbon-high" :carbon) :-
       #(:c4r/review-provenance-audit ?_))
     (defrule k-fm-claude-op #(:known-frontier-model "claude-4-opus" :claude) :-
       #(:c4r/review-provenance-audit ?_))
     (defrule k-fm-gpt-5 #(:known-frontier-model "gpt-5-high" :openai) :-
       #(:c4r/review-provenance-audit ?_))

     ;; -----------------------------------------------------------------
     ;; 2. Defect rules (32 rules; zero wildcards on expected fields/reasons)
     ;; 2a. Pure :cl core invariants
     (defrule r-pure-unlisted #(:core-impurity ?mod :unlisted-module) :-
       #(:core-purity-scan ?_ ?mod ?_ ?_ ?_) (not #(:known-pure-mod ?mod)))
     (defrule r-pure-use-cl #(:core-impurity ?mod :non-cl-use-list) :-
       #(:core-purity-scan ?_ ?mod ?ucl ?_ ?_) #(:not= ?ucl :yes))
     (defrule r-pure-io #(:core-impurity ?mod :io-call-in-core) :-
       #(:core-purity-scan ?_ ?mod ?_ ?io ?_) #(:not= ?io 0))
     (defrule r-pure-eval #(:core-impurity ?mod :host-eval-in-core) :-
       #(:core-purity-scan ?_ ?mod ?_ ?_ ?ev) #(:not= ?ev 0))
     ;; 2b. Optional :depends-on schema, validation, projection & DSL
     (defrule r-dep-unknown-case #(:dep-schema-or-dsl-gap ?pid :unknown-dep-case) :-
       #(:dep-validation-probe ?_ ?pid ?c ?_ ?_ ?_) (not #(:known-dep-case ?c)))
     (defrule r-dep-wrong-exit #(:dep-schema-or-dsl-gap ?pid :wrong-exit-code) :-
       #(:dep-validation-probe ?_ ?pid ?c ?ex ?_ ?_) #(:expected-dep-case ?c ?eex ?_ ?_) #(:not= ?ex ?eex))
     (defrule r-dep-wrong-verdict #(:dep-schema-or-dsl-gap ?pid :wrong-verdict) :-
       #(:dep-validation-probe ?_ ?pid ?c ?_ ?v ?_) #(:expected-dep-case ?c ?_ ?ev ?_) #(:not= ?v ?ev))
     (defrule r-dep-wrong-reason #(:dep-schema-or-dsl-gap ?pid :wrong-reason) :-
       #(:dep-validation-probe ?_ ?pid ?c ?_ ?_ ?rsn) #(:expected-dep-case ?c ?_ ?_ ?ersn) #(:not= ?rsn ?ersn))
     (defrule r-dsldep-unknown #(:dep-schema-or-dsl-gap ?pid :unknown-dsl-dep-feature) :-
       #(:dsl-dep-probe ?_ ?pid ?f ?_ ?_) (not #(:known-dsl-dep-feature ?f)))
     (defrule r-dsldep-missing #(:dep-schema-or-dsl-gap ?pid :dsl-feature-not-exported) :-
       #(:dsl-dep-probe ?_ ?pid ?_ ?exp ?_) #(:not= ?exp :yes))
     (defrule r-dsldep-unguarded #(:dep-schema-or-dsl-gap ?pid :dsl-missing-fail-closed-guard) :-
       #(:dsl-dep-probe ?_ ?pid ?_ ?_ ?grd) #(:not= ?grd :yes))
     ;; 2c. C4 review framing, offline vector SVG diagrams & Markdown security
     (defrule r-frame-unknown #(:svg-or-framing-gap ?pid :unknown-framing-target) :-
       #(:framing-probe ?_ ?pid ?t ?_ ?_) (not #(:known-framing-target ?t)))
     (defrule r-frame-not-retitled #(:svg-or-framing-gap ?pid :framing-not-retitled) :-
       #(:framing-probe ?_ ?pid ?_ ?ret ?_) #(:not= ?ret :yes))
     (defrule r-frame-unsafe #(:svg-or-framing-gap ?pid :framing-unsafe-escape) :-
       #(:framing-probe ?_ ?pid ?_ ?_ ?safe) #(:not= ?safe :yes))
     (defrule r-svg-unknown #(:svg-or-framing-gap ?pid :unknown-svg-view) :-
       #(:svg-view-probe ?_ ?pid ?v ?_ ?_ ?_) (not #(:known-svg-view ?v)))
     (defrule r-svg-not-rendered #(:svg-or-framing-gap ?pid :svg-view-not-rendered) :-
       #(:svg-view-probe ?_ ?pid ?_ ?ren ?_ ?_) #(:not= ?ren :yes))
     (defrule r-svg-no-markers #(:svg-or-framing-gap ?pid :svg-missing-markers-or-arrows) :-
       #(:svg-view-probe ?_ ?pid ?_ ?_ ?mrk ?_) #(:not= ?mrk :yes))
     (defrule r-svg-not-interactive #(:svg-or-framing-gap ?pid :svg-not-interactive-or-escaped) :-
       #(:svg-view-probe ?_ ?pid ?_ ?_ ?_ ?int) #(:not= ?int :yes))
     (defrule r-secmd-unknown #(:svg-or-framing-gap ?pid :unknown-sec-md-check) :-
       #(:security-and-md-probe ?_ ?pid ?c ?_ ?_) (not #(:known-sec-md-check ?c)))
     (defrule r-secmd-failed #(:svg-or-framing-gap ?pid :sec-md-check-failed) :-
       #(:security-and-md-probe ?_ ?pid ?_ ?ver ?_) #(:not= ?ver :yes))
     (defrule r-secmd-xss-or-http #(:svg-or-framing-gap ?pid :xss-or-http-leak-detected) :-
       #(:security-and-md-probe ?_ ?pid ?_ ?_ ?cln) #(:not= ?cln :yes))
     ;; 2d. Example adoption, unit/E2E suites & compatibility
     (defrule r-ex-unknown #(:example-or-compat-gap ?pid :unknown-example-case) :-
       #(:example-probe ?_ ?pid ?c ?_ ?_) (not #(:known-example-case ?c)))
     (defrule r-ex-not-verified #(:example-or-compat-gap ?pid :example-not-verified) :-
       #(:example-probe ?_ ?pid ?_ ?ver ?_) #(:not= ?ver :yes))
     (defrule r-ex-verdict-drift #(:example-or-compat-gap ?pid :example-scenarios-drifted) :-
       #(:example-probe ?_ ?pid ?_ ?_ ?pres) #(:not= ?pres :yes))
     (defrule r-suite-unknown #(:example-or-compat-gap ?pid :unknown-suite-case) :-
       #(:suite-probe ?_ ?pid ?s ?_ ?_) (not #(:known-suite-case ?s)))
     (defrule r-suite-failed #(:example-or-compat-gap ?pid :suite-failed) :-
       #(:suite-probe ?_ ?pid ?_ ?pass ?_) #(:not= ?pass :yes))
     (defrule r-suite-regression #(:example-or-compat-gap ?pid :suite-regression-detected) :-
       #(:suite-probe ?_ ?pid ?_ ?_ ?noreg) #(:not= ?noreg :yes))
     ;; 2e. Independent cross-family frontier-model review provenance
     (defrule r-rev-unknown-author #(:self-review-breach ?rid :unlisted-author-model-or-family) :-
       #(:review-gate-eval ?_ ?rid ?am ?af ?_ ?_ ?_) (not #(:known-frontier-model ?am ?af)))
     (defrule r-rev-unknown-reviewer #(:self-review-breach ?rid :unlisted-reviewer-model-or-family) :-
       #(:review-gate-eval ?_ ?rid ?_ ?_ ?rm ?rf ?_) (not #(:known-frontier-model ?rm ?rf)))
     (defrule r-rev-same-model #(:self-review-breach ?rid :same-model-self-review) :-
       #(:review-gate-eval ?_ ?rid ?am ?_ ?rm ?_ ?_) #(:= ?am ?rm))
     (defrule r-rev-same-family #(:self-review-breach ?rid :same-family-review) :-
       #(:review-gate-eval ?_ ?rid ?_ ?af ?_ ?rf ?_) #(:= ?af ?rf))
     (defrule r-rev-not-approved #(:self-review-breach ?rid :review-not-approved) :-
       #(:review-gate-eval ?_ ?rid ?_ ?_ ?_ ?_ ?v) #(:not= ?v :approved))

     ;; -----------------------------------------------------------------
     ;; 3. Positive coverage helpers (strictly pinned to expected tuples)
     (defrule h-pure-scan #(:has-pure-scan ?r ?mod) :-
       #(:core-purity-scan ?r ?mod :yes 0 0) #(:known-pure-mod ?mod))
     (defrule h-dep-case #(:has-dep-check ?r ?c) :-
       #(:dep-validation-probe ?r ?_ ?c ?ex ?v ?rsn) #(:expected-dep-case ?c ?ex ?v ?rsn))
     (defrule h-dsldep #(:has-dsl-dep ?r ?f) :-
       #(:dsl-dep-probe ?r ?_ ?f :yes :yes) #(:known-dsl-dep-feature ?f))
     (defrule h-frame #(:has-framing ?r ?t) :-
       #(:framing-probe ?r ?_ ?t :yes :yes) #(:known-framing-target ?t))
     (defrule h-svg #(:has-svg-view ?r ?v) :-
       #(:svg-view-probe ?r ?_ ?v :yes :yes :yes) #(:known-svg-view ?v))
     (defrule h-secmd #(:has-sec-md ?r ?c) :-
       #(:security-and-md-probe ?r ?_ ?c :yes :yes) #(:known-sec-md-check ?c))
     (defrule h-example #(:has-example ?r ?c) :-
       #(:example-probe ?r ?_ ?c :yes :yes) #(:known-example-case ?c))
     (defrule h-suite #(:has-suite ?r ?s) :-
       #(:suite-probe ?r ?_ ?s :yes :yes) #(:known-suite-case ?s))
     (defrule h-indep-rev #(:has-independent-review ?r) :-
       #(:review-gate-eval ?r ?_ ?am ?af ?rm ?rf :approved)
       #(:known-frontier-model ?am ?af)
       #(:known-frontier-model ?rm ?rf)
       #(:not= ?am ?rm)
       #(:not= ?af ?rf))

     ;; -----------------------------------------------------------------
     ;; 4. Per-domain non-vacuity missing-coverage rules (43 checks)
     ;; Domain 1 (T2): purity, :depends-on validation/projection, DSL (20 checks)
     (defrule m-pure-system #(:missing-t2-coverage ?r :pure-system) :-
       #(:c4r/arch-deps-and-dsl-audit ?r) (not #(:has-pure-scan ?r "src/system.lisp")))
     (defrule m-pure-histories #(:missing-t2-coverage ?r :pure-histories) :-
       #(:c4r/arch-deps-and-dsl-audit ?r) (not #(:has-pure-scan ?r "src/histories.lisp")))
     (defrule m-pure-refinement #(:missing-t2-coverage ?r :pure-refinement) :-
       #(:c4r/arch-deps-and-dsl-audit ?r) (not #(:has-pure-scan ?r "src/refinement.lisp")))
     (defrule m-pure-architecture #(:missing-t2-coverage ?r :pure-architecture) :-
       #(:c4r/arch-deps-and-dsl-audit ?r) (not #(:has-pure-scan ?r "src/architecture.lisp")))
     (defrule m-pure-faults #(:missing-t2-coverage ?r :pure-faults) :-
       #(:c4r/arch-deps-and-dsl-audit ?r) (not #(:has-pure-scan ?r "src/faults.lisp")))
     (defrule m-pure-smt #(:missing-t2-coverage ?r :pure-smt) :-
       #(:c4r/arch-deps-and-dsl-audit ?r) (not #(:has-pure-scan ?r "src/smt.lisp")))
     (defrule m-pure-harness #(:missing-t2-coverage ?r :pure-harness) :-
       #(:c4r/arch-deps-and-dsl-audit ?r) (not #(:has-pure-scan ?r "src/harness.lisp")))
     (defrule m-pure-review #(:missing-t2-coverage ?r :pure-review) :-
       #(:c4r/arch-deps-and-dsl-audit ?r) (not #(:has-pure-scan ?r "src/review.lisp")))
     (defrule m-pure-dsl #(:missing-t2-coverage ?r :pure-dsl) :-
       #(:c4r/arch-deps-and-dsl-audit ?r) (not #(:has-pure-scan ?r "src/dsl.lisp")))
     (defrule m-dep-unknown #(:missing-t2-coverage ?r :dep-unknown-target) :-
       #(:c4r/arch-deps-and-dsl-audit ?r) (not #(:has-dep-check ?r :unknown-target)))
     (defrule m-dep-self #(:missing-t2-coverage ?r :dep-self) :-
       #(:c4r/arch-deps-and-dsl-audit ?r) (not #(:has-dep-check ?r :self-dep)))
     (defrule m-dep-dup #(:missing-t2-coverage ?r :dep-duplicate-target) :-
       #(:c4r/arch-deps-and-dsl-audit ?r) (not #(:has-dep-check ?r :duplicate-target)))
     (defrule m-dep-blank-rel #(:missing-t2-coverage ?r :dep-blank-relationship) :-
       #(:c4r/arch-deps-and-dsl-audit ?r) (not #(:has-dep-check ?r :blank-relationship)))
     (defrule m-dep-malformed #(:missing-t2-coverage ?r :dep-malformed-entry) :-
       #(:c4r/arch-deps-and-dsl-audit ?r) (not #(:has-dep-check ?r :malformed-entry)))
     (defrule m-dep-over-cap #(:missing-t2-coverage ?r :dep-exceeds-64) :-
       #(:c4r/arch-deps-and-dsl-audit ?r) (not #(:has-dep-check ?r :exceeds-64-deps)))
     (defrule m-dep-valid #(:missing-t2-coverage ?r :dep-valid-forward-mutual) :-
       #(:c4r/arch-deps-and-dsl-audit ?r) (not #(:has-dep-check ?r :valid-forward-and-mutual)))
     (defrule m-dep-compat #(:missing-t2-coverage ?r :dep-absent-compat) :-
       #(:c4r/arch-deps-and-dsl-audit ?r) (not #(:has-dep-check ?r :absent-depends-on-compat)))
     (defrule m-dsldep-helper #(:missing-t2-coverage ?r :dsldep-c4-dep) :-
       #(:c4r/arch-deps-and-dsl-audit ?r) (not #(:has-dsl-dep ?r :c4-dep-helper)))
     (defrule m-dsldep-defcomp #(:missing-t2-coverage ?r :dsldep-defcomponent) :-
       #(:c4r/arch-deps-and-dsl-audit ?r) (not #(:has-dsl-dep ?r :defcomponent-depends-on)))
     (defrule m-dsldep-langspec #(:missing-t2-coverage ?r :dsldep-lang-spec) :-
       #(:c4r/arch-deps-and-dsl-audit ?r) (not #(:has-dsl-dep ?r :arch-dep-shape-in-lang-spec)))
     ;; Domain 2 (T3): C4 framing, offline vector SVG views & security/Mermaid (14 checks)
     (defrule m-frame-md #(:missing-t3-coverage ?r :frame-review-markdown) :-
       #(:c4r/svg-and-framing-audit ?r) (not #(:has-framing ?r :review-markdown-heading)))
     (defrule m-frame-html #(:missing-t3-coverage ?r :frame-html-title-h1) :-
       #(:c4r/svg-and-framing-audit ?r) (not #(:has-framing ?r :visual-html-title-and-h1)))
     (defrule m-frame-js #(:missing-t3-coverage ?r :frame-js-header) :-
       #(:c4r/svg-and-framing-audit ?r) (not #(:has-framing ?r :client-js-header)))
     (defrule m-frame-cli #(:missing-t3-coverage ?r :frame-cli-lang-spec) :-
       #(:c4r/svg-and-framing-audit ?r) (not #(:has-framing ?r :cli-lang-spec-review-help)))
     (defrule m-svg-context #(:missing-t3-coverage ?r :svg-context) :-
       #(:c4r/svg-and-framing-audit ?r) (not #(:has-svg-view ?r :context-svg)))
     (defrule m-svg-container #(:missing-t3-coverage ?r :svg-container) :-
       #(:c4r/svg-and-framing-audit ?r) (not #(:has-svg-view ?r :container-svg)))
     (defrule m-svg-components #(:missing-t3-coverage ?r :svg-components-deps) :-
       #(:c4r/svg-and-framing-audit ?r) (not #(:has-svg-view ?r :components-svg-and-deps)))
     (defrule m-svg-inspector #(:missing-t3-coverage ?r :svg-clickable-inspector) :-
       #(:c4r/svg-and-framing-audit ?r) (not #(:has-svg-view ?r :clickable-node-inspector-sync)))
     (defrule m-svg-noscript #(:missing-t3-coverage ?r :svg-noscript-static) :-
       #(:c4r/svg-and-framing-audit ?r) (not #(:has-svg-view ?r :noscript-static-svg)))
     (defrule m-secmd-svg-ns #(:missing-t3-coverage ?r :secmd-svg-ns-zero-http) :-
       #(:c4r/svg-and-framing-audit ?r) (not #(:has-sec-md ?r :svg-ns-probe-zero-http)))
     (defrule m-secmd-csp #(:missing-t3-coverage ?r :secmd-csp-zero-sinks) :-
       #(:c4r/svg-and-framing-audit ?r) (not #(:has-sec-md ?r :strict-csp-zero-unsafe-sinks)))
     (defrule m-secmd-xss #(:missing-t3-coverage ?r :secmd-xss-dep-fields) :-
       #(:c4r/svg-and-framing-audit ?r) (not #(:has-sec-md ?r :xss-escaped-across-dep-fields)))
     (defrule m-secmd-mermaid #(:missing-t3-coverage ?r :secmd-mermaid-dashed) :-
       #(:c4r/svg-and-framing-audit ?r) (not #(:has-sec-md ?r :mermaid-dashed-dep-edges)))
     (defrule m-secmd-cap #(:missing-t3-coverage ?r :secmd-mermaid-cap-aliases) :-
       #(:c4r/svg-and-framing-audit ?r) (not #(:has-sec-md ?r :mermaid-16-comp-cap-and-aliases)))
     ;; Domain 3 (T4): example adoption, unit/E2E suites & docs (8 checks)
     (defrule m-ex-lisp #(:missing-t4-coverage ?r :ex-failover-lisp) :-
       #(:c4r/example-and-tests-audit ?r) (not #(:has-example ?r :failover-lisp-deps-declared)))
     (defrule m-ex-edn #(:missing-t4-coverage ?r :ex-failover-edn-parity) :-
       #(:c4r/example-and-tests-audit ?r) (not #(:has-example ?r :failover-edn-reemit-parity)))
     (defrule m-ex-verdicts #(:missing-t4-coverage ?r :ex-failover-verdicts) :-
       #(:c4r/example-and-tests-audit ?r) (not #(:has-example ?r :failover-all-verdicts-preserved)))
     (defrule m-ex-docs #(:missing-t4-coverage ?r :ex-roadmap-verification) :-
       #(:c4r/example-and-tests-audit ?r) (not #(:has-example ?r :roadmap-and-verification-synced)))
     (defrule m-suite-0022 #(:missing-t4-coverage ?r :suite-spec-0022-cl) :-
       #(:c4r/example-and-tests-audit ?r) (not #(:has-suite ?r :spec-0022-cl-unit-suite)))
     (defrule m-suite-0021 #(:missing-t4-coverage ?r :suite-spec-0021-updated) :-
       #(:c4r/example-and-tests-audit ?r) (not #(:has-suite ?r :spec-0021-dsl-review-updated)))
     (defrule m-suite-e2e #(:missing-t4-coverage ?r :suite-visual-e2e) :-
       #(:c4r/example-and-tests-audit ?r) (not #(:has-suite ?r :test-visual-failure-review-e2e)))
     (defrule m-suite-check #(:missing-t4-coverage ?r :suite-scripts-check) :-
       #(:c4r/example-and-tests-audit ?r) (not #(:has-suite ?r :full-scripts-check-gate)))
     ;; Domain 4: distinct-family independent frontier model review (1 check)
     (defrule m-indep-rev #(:missing-review-coverage ?r :independent-review) :-
       #(:c4r/review-provenance-audit ?r) (not #(:has-independent-review ?r)))

     ;; -----------------------------------------------------------------
     ;; 5. Top-level verification goal (bound to all 4 observation domains)
     (defrule spec0022-gate-verified #(:spec0022-c4-svg-review-verified ?r) :-
       #(:c4r/arch-deps-and-dsl-audit ?r)
       #(:c4r/svg-and-framing-audit ?r)
       #(:c4r/example-and-tests-audit ?r)
       #(:c4r/review-provenance-audit ?r)
       (not #(:core-impurity ?_ ?_))
       (not #(:dep-schema-or-dsl-gap ?_ ?_))
       (not #(:svg-or-framing-gap ?_ ?_))
       (not #(:example-or-compat-gap ?_ ?_))
       (not #(:self-review-breach ?_ ?_))
       (not #(:missing-t2-coverage ?r ?_))
       (not #(:missing-t3-coverage ?r ?_))
       (not #(:missing-t4-coverage ?r ?_))
       (not #(:missing-review-coverage ?r ?_))))
    :invariants
    (vec
     (definvariant no-core-impurity
       (not #(:core-impurity ?mod ?why))
       :severity :deny
       :required-observations (set-of :c4r/arch-deps-and-dsl-audit))
     (definvariant no-dep-schema-or-dsl-gap
       (not #(:dep-schema-or-dsl-gap ?pid ?why))
       :severity :deny
       :required-observations (set-of :c4r/arch-deps-and-dsl-audit))
     (definvariant no-svg-or-framing-gap
       (not #(:svg-or-framing-gap ?pid ?why))
       :severity :deny
       :required-observations (set-of :c4r/svg-and-framing-audit))
     (definvariant no-example-or-compat-gap
       (not #(:example-or-compat-gap ?pid ?why))
       :severity :deny
       :required-observations (set-of :c4r/example-and-tests-audit))
     (definvariant no-self-review
       (not #(:self-review-breach ?rid ?why))
       :severity :deny
       :required-observations (set-of :c4r/review-provenance-audit))
     (definvariant no-missing-t2-coverage
       (and #(:c4r/arch-deps-and-dsl-audit "run-1") (not #(:missing-t2-coverage ?r ?why)))
       :severity :deny
       :required-observations (set-of :c4r/arch-deps-and-dsl-audit))
     (definvariant no-missing-t3-coverage
       (and #(:c4r/svg-and-framing-audit "run-1") (not #(:missing-t3-coverage ?r ?why)))
       :severity :deny
       :required-observations (set-of :c4r/svg-and-framing-audit))
     (definvariant no-missing-t4-coverage
       (and #(:c4r/example-and-tests-audit "run-1") (not #(:missing-t4-coverage ?r ?why)))
       :severity :deny
       :required-observations (set-of :c4r/example-and-tests-audit))
     (definvariant no-missing-review-coverage
       (and #(:c4r/review-provenance-audit "run-1") (not #(:missing-review-coverage ?r ?why)))
       :severity :deny
       :required-observations (set-of :c4r/review-provenance-audit)))
    :tasks
    (vec
     (deftask "T2-arch-deps-and-dsl"
       :spec "spec-0022-arch-deps-and-dsl"
       :depends-on (set-of)
       :scope (set-of "src/packages.lisp" "src/architecture.lisp"
                      "src/dsl.lisp" "src/harness.lisp")
       :obligations (set-of "ob-unit-arch-deps-and-dsl"
                            "ob-prop-c4-deps-and-svg-bounds"
                            "ob-no-core-impurity"
                            "ob-no-dep-schema-or-dsl-gap"
                            "ob-no-missing-t2-coverage"))
     (deftask "T3-c4-svg-and-review"
       :spec "spec-0022-c4-svg-and-review"
       :depends-on (set-of "T2-arch-deps-and-dsl")
       :scope (set-of "src/review.lisp" "src/harness.lisp")
       :obligations (set-of "ob-unit-c4-svg-and-review"
                            "ob-no-svg-or-framing-gap"
                            "ob-no-missing-t3-coverage"))
     (deftask "T4-example-tests-and-docs"
       :spec "spec-0022-c4-svg-and-review"
       :depends-on (set-of "T3-c4-svg-and-review")
       :scope (set-of "examples/visual-failure-review/contracts/failover_service.lisp"
                      "examples/visual-failure-review/contracts/failover_service.edn"
                      "test/spec-0021-dsl-review-test.lisp"
                      "test/spec-0022-c4-svg-review-test.lisp"
                      "test/run-tests.lisp"
                      "test/test_visual_failure_review.py"
                      "scripts/check"
                      "docs/roadmap.md"
                      "specs/0022-c4-architecture-svg-review/verification.md")
       :obligations (set-of "ob-e2e-c4-svg-review"
                            "ob-no-example-or-compat-gap"
                            "ob-no-self-review"
                            "ob-no-missing-t4-coverage"
                            "ob-no-missing-review-coverage"
                            "ob-spec0022-gate-proved"
                            "fm-c4r-0" "fm-c4r-1" "fm-c4r-2"
                            "fm-c4r-3" "fm-c4r-4")))
    :events events))

(defspec0022-harness "spec-0022-c4-svg-review-allow"
  (vec
       (dict :id "ev-claim-allow"
             :type :claim-asserted
             :payload (dict :actor "coding-agent"
                            :statement #(:spec0022-c4-svg-review-verified "run-1")))
       (dict :id "ev-ev-unit-t2"
             :type :evidence-recorded
             :payload (dict :obligation "ob-unit-arch-deps-and-dsl"
                            :contract-digest :auto
                            :passed? +ax-true+
                            :fresh? +ax-true+))
       (dict :id "ev-ev-unit-t3"
             :type :evidence-recorded
             :payload (dict :obligation "ob-unit-c4-svg-and-review"
                            :contract-digest :auto
                            :passed? +ax-true+
                            :fresh? +ax-true+))
       (dict :id "ev-ev-prop-bounds"
             :type :evidence-recorded
             :payload (dict :obligation "ob-prop-c4-deps-and-svg-bounds"
                            :contract-digest :auto
                            :passed? +ax-true+
                            :fresh? +ax-true+
                            :seed-count 200))
       (dict :id "ev-ev-e2e-t4"
             :type :evidence-recorded
             :payload (dict :obligation "ob-e2e-c4-svg-review"
                            :contract-digest :auto
                            :passed? +ax-true+
                            :fresh? +ax-true+))
       (dict :id "ev-ev-fm-0"
             :type :evidence-recorded
             :payload (dict :obligation "fm-c4r-0"
                            :contract-digest :auto
                            :passed? +ax-true+
                            :fresh? +ax-true+))
       (dict :id "ev-ev-fm-1"
             :type :evidence-recorded
             :payload (dict :obligation "fm-c4r-1"
                            :contract-digest :auto
                            :passed? +ax-true+
                            :fresh? +ax-true+))
       (dict :id "ev-ev-fm-2"
             :type :evidence-recorded
             :payload (dict :obligation "fm-c4r-2"
                            :contract-digest :auto
                            :passed? +ax-true+
                            :fresh? +ax-true+))
       (dict :id "ev-ev-fm-3"
             :type :evidence-recorded
             :payload (dict :obligation "fm-c4r-3"
                            :contract-digest :auto
                            :passed? +ax-true+
                            :fresh? +ax-true+))
       (dict :id "ev-ev-fm-4"
             :type :evidence-recorded
             :payload (dict :obligation "fm-c4r-4"
                            :contract-digest :auto
                            :passed? +ax-true+
                            :fresh? +ax-true+))
       (dict :id "ev-obs-t2-ok"
             :type :observation-recorded
             :payload (dict :kind :c4r/arch-deps-and-dsl-audit
                            :complete? +ax-true+
                            :facts (vec #(:c4r/arch-deps-and-dsl-audit "run-1")
                                    #(:core-purity-scan "run-1" "src/system.lisp" :yes 0 0)
                                    #(:core-purity-scan "run-1" "src/histories.lisp" :yes 0 0)
                                    #(:core-purity-scan "run-1" "src/refinement.lisp" :yes 0 0)
                                    #(:core-purity-scan "run-1" "src/architecture.lisp" :yes 0 0)
                                    #(:core-purity-scan "run-1" "src/faults.lisp" :yes 0 0)
                                    #(:core-purity-scan "run-1" "src/smt.lisp" :yes 0 0)
                                    #(:core-purity-scan "run-1" "src/harness.lisp" :yes 0 0)
                                    #(:core-purity-scan "run-1" "src/review.lisp" :yes 0 0)
                                    #(:core-purity-scan "run-1" "src/dsl.lisp" :yes 0 0)
                                    #(:dep-validation-probe "run-1" "p-dep-unk" :unknown-target 4 :invalid :unknown-dependency-target)
                                    #(:dep-validation-probe "run-1" "p-dep-self" :self-dep 4 :invalid :self-dependency-forbidden)
                                    #(:dep-validation-probe "run-1" "p-dep-dup" :duplicate-target 4 :invalid :duplicate-dependency-target)
                                    #(:dep-validation-probe "run-1" "p-dep-blank" :blank-relationship 4 :invalid :invalid-dependency-relationship)
                                    #(:dep-validation-probe "run-1" "p-dep-shape" :malformed-entry 4 :invalid :invalid-shape)
                                    #(:dep-validation-probe "run-1" "p-dep-cap" :exceeds-64-deps 4 :invalid :invalid-component-dependencies)
                                    #(:dep-validation-probe "run-1" "p-dep-valid" :valid-forward-and-mutual 0 :allow :projected-with-target-name)
                                    #(:dep-validation-probe "run-1" "p-dep-compat" :absent-depends-on-compat 0 :allow :unchanged-digest-and-projection)
                                    #(:dsl-dep-probe "run-1" "p-dsldep-helper" :c4-dep-helper :yes :yes)
                                    #(:dsl-dep-probe "run-1" "p-dsldep-defcomp" :defcomponent-depends-on :yes :yes)
                                    #(:dsl-dep-probe "run-1" "p-dsldep-langspec" :arch-dep-shape-in-lang-spec :yes :yes))))
       (dict :id "ev-obs-t3-ok"
             :type :observation-recorded
             :payload (dict :kind :c4r/svg-and-framing-audit
                            :complete? +ax-true+
                            :facts (vec #(:c4r/svg-and-framing-audit "run-1")
                                    #(:framing-probe "run-1" "p-fr-md" :review-markdown-heading :yes :yes)
                                    #(:framing-probe "run-1" "p-fr-html" :visual-html-title-and-h1 :yes :yes)
                                    #(:framing-probe "run-1" "p-fr-js" :client-js-header :yes :yes)
                                    #(:framing-probe "run-1" "p-fr-cli" :cli-lang-spec-review-help :yes :yes)
                                    #(:svg-view-probe "run-1" "p-svg-ctx" :context-svg :yes :yes :yes)
                                    #(:svg-view-probe "run-1" "p-svg-cont" :container-svg :yes :yes :yes)
                                    #(:svg-view-probe "run-1" "p-svg-comp" :components-svg-and-deps :yes :yes :yes)
                                    #(:svg-view-probe "run-1" "p-svg-insp" :clickable-node-inspector-sync :yes :yes :yes)
                                    #(:svg-view-probe "run-1" "p-svg-ns" :noscript-static-svg :yes :yes :yes)
                                    #(:security-and-md-probe "run-1" "p-sm-ns" :svg-ns-probe-zero-http :yes :yes)
                                    #(:security-and-md-probe "run-1" "p-sm-csp" :strict-csp-zero-unsafe-sinks :yes :yes)
                                    #(:security-and-md-probe "run-1" "p-sm-xss" :xss-escaped-across-dep-fields :yes :yes)
                                    #(:security-and-md-probe "run-1" "p-sm-mmd" :mermaid-dashed-dep-edges :yes :yes)
                                    #(:security-and-md-probe "run-1" "p-sm-cap" :mermaid-16-comp-cap-and-aliases :yes :yes))))
       (dict :id "ev-obs-t4-ok"
             :type :observation-recorded
             :payload (dict :kind :c4r/example-and-tests-audit
                            :complete? +ax-true+
                            :facts (vec #(:c4r/example-and-tests-audit "run-1")
                                    #(:example-probe "run-1" "p-ex-lisp" :failover-lisp-deps-declared :yes :yes)
                                    #(:example-probe "run-1" "p-ex-edn" :failover-edn-reemit-parity :yes :yes)
                                    #(:example-probe "run-1" "p-ex-verd" :failover-all-verdicts-preserved :yes :yes)
                                    #(:example-probe "run-1" "p-ex-docs" :roadmap-and-verification-synced :yes :yes)
                                    #(:suite-probe "run-1" "p-su-0022" :spec-0022-cl-unit-suite :yes :yes)
                                    #(:suite-probe "run-1" "p-su-0021" :spec-0021-dsl-review-updated :yes :yes)
                                    #(:suite-probe "run-1" "p-su-e2e" :test-visual-failure-review-e2e :yes :yes)
                                    #(:suite-probe "run-1" "p-su-chk" :full-scripts-check-gate :yes :yes))))
       (dict :id "ev-obs-rev-ok"
             :type :observation-recorded
             :payload (dict :kind :c4r/review-provenance-audit
                            :complete? +ax-true+
                            :facts (vec #(:c4r/review-provenance-audit "run-1")
                                    #(:review-gate-eval "run-1" "rev-spec0022-carbon" "gemini-4-neon-high" :neon "gemini-4-carbon-high" :carbon :approved))))))
