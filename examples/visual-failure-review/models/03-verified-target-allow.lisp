;;; Spec 0021 Stage 3: Verified Target Architecture Contract expecting :allow (exit 0).
;;; Authored in native Common Lisp (AXIOM.DSL.USER) sharing the exact verbatim
;;; defspec0021-harness helper with Stages 1 and 2.
;;;
;;; Supplies complete, load-bearing target evidence across all 5 observation
;;; domains (78 facts), all 10 fresh pinned test/property/fault-matrix records,
;;; allow-listed cross-family independent review provenance (gemini-4-neon-high
;;; :neon authored / gemini-4-carbon-high :carbon approved), and 1 quarantined
;;; agent self-claim. Every single fact and every non-probe-ID argument is
;;; load-bearing (100% single-fact-drop and per-argument mutation resistance).

(defun defspec0021-harness (project-id events)
  (defharness project-id
    :specs (vec (defspec "spec-0021-arch-and-faults" "r1" :accepted)
                (defspec "spec-0021-dsl-cli-and-html" "r1" :accepted))
    :candidate (dict :contract-digest :auto)
    :required-observations
    (set-of :vfr/arch-and-purity-audit
            :vfr/replay-and-routing-audit
            :vfr/fault-injection-audit
            :vfr/dsl-cli-and-html-audit
            :vfr/compat-and-review-audit)
    :obligations
    (ax-into
     (vec (defobligation "ob-unit-arch-and-faults" :test-suite
            :suite "spec0021-arch-and-faults"
            :profile "c4-schema-bfs-replay-fault-injection")
          (defobligation "ob-prop-replay-and-fault-bounds" :property
            :suite "spec0021-replay-and-fault-bounds"
            :profile "bfs-shortest-path-and-campaign-budgets"
            :min-seeds 100)
          (defobligation "ob-unit-dsl-cli-html" :test-suite
            :suite "spec0021-dsl-cli-html"
            :profile "verbs-review-cli-offline-html-markdown")
          (defobligation "ob-e2e-visual-failure-review" :test-suite
            :suite "spec0021-e2e-visual-failure-review"
            :profile "cli-live-z3-html-xss-and-legacy-compat")
          (defobligation "ob-no-core-impurity" :trace-invariant
            :invariant :no-core-impurity)
          (defobligation "ob-no-arch-schema-gap" :trace-invariant
            :invariant :no-arch-schema-gap)
          (defobligation "ob-no-replay-routing-gap" :trace-invariant
            :invariant :no-replay-routing-gap)
          (defobligation "ob-no-fault-schema-gap" :trace-invariant
            :invariant :no-fault-schema-gap)
          (defobligation "ob-no-fault-eval-gap" :trace-invariant
            :invariant :no-fault-eval-gap)
          (defobligation "ob-no-dsl-or-cli-gap" :trace-invariant
            :invariant :no-dsl-or-cli-gap)
          (defobligation "ob-no-html-or-md-security-gap" :trace-invariant
            :invariant :no-html-or-md-security-gap)
          (defobligation "ob-no-legacy-regression" :trace-invariant
            :invariant :no-legacy-regression)
          (defobligation "ob-no-self-review" :trace-invariant
            :invariant :no-self-review)
          (defobligation "ob-no-missing-arch-coverage" :trace-invariant
            :invariant :no-missing-arch-coverage)
          (defobligation "ob-no-missing-replay-coverage" :trace-invariant
            :invariant :no-missing-replay-coverage)
          (defobligation "ob-no-missing-fault-coverage" :trace-invariant
            :invariant :no-missing-fault-coverage)
          (defobligation "ob-no-missing-dsl-html-coverage" :trace-invariant
            :invariant :no-missing-dsl-html-coverage)
          (defobligation "ob-no-missing-compat-coverage" :trace-invariant
            :invariant :no-missing-compat-coverage)
          (defobligation "ob-no-missing-review-coverage" :trace-invariant
            :invariant :no-missing-review-coverage)
          (defobligation "ob-spec0021-gate-proved" :horn-goal
            :goal #(:spec0021-visual-review-verified "run-1")))
     (deffault-matrix "fm-vfr"
       (dict :faults #(:ambiguous-component-owner
                       :unsafe-code-path-traversal
                       :noop-fault-control
                       :fault-survived-undetected
                       :html-script-injection
                       :lisp-executed-in-review)
             :topologies #(:offline-visual-review-gate)
             :durations #(1)
             :suite "spec0021-visual-review-faults"
             :profile "fail-closed")))
    :rules
    (vec
     ;; -----------------------------------------------------------------
     ;; 1. Allow-listed lookup tables (closed-world domain defense)
     (defrule k-mod-system #(:known-pure-mod "src/system.lisp") :-
       #(:vfr/arch-and-purity-audit ?_))
     (defrule k-mod-histories #(:known-pure-mod "src/histories.lisp") :-
       #(:vfr/arch-and-purity-audit ?_))
     (defrule k-mod-refinement #(:known-pure-mod "src/refinement.lisp") :-
       #(:vfr/arch-and-purity-audit ?_))
     (defrule k-mod-architecture #(:known-pure-mod "src/architecture.lisp") :-
       #(:vfr/arch-and-purity-audit ?_))
     (defrule k-mod-faults #(:known-pure-mod "src/faults.lisp") :-
       #(:vfr/arch-and-purity-audit ?_))
     (defrule k-mod-smt #(:known-pure-mod "src/smt.lisp") :-
       #(:vfr/arch-and-purity-audit ?_))
     (defrule k-mod-harness #(:known-pure-mod "src/harness.lisp") :-
       #(:vfr/arch-and-purity-audit ?_))
     (defrule k-mod-review #(:known-pure-mod "src/review.lisp") :-
       #(:vfr/arch-and-purity-audit ?_))
     (defrule k-mod-dsl #(:known-pure-mod "src/dsl.lisp") :-
       #(:vfr/arch-and-purity-audit ?_))
     (defrule k-kp-arch #(:known-kernel-path "src/architecture.lisp") :-
       #(:vfr/arch-and-purity-audit ?_))
     (defrule k-kp-faults #(:known-kernel-path "src/faults.lisp") :-
       #(:vfr/arch-and-purity-audit ?_))
     (defrule exp-arch-dup-id #(:expected-arch-case :dup-component-id 4 :invalid :duplicate-component-id) :-
       #(:vfr/arch-and-purity-audit ?_))
     (defrule exp-arch-dup-name #(:expected-arch-case :dup-component-name 4 :invalid :duplicate-component-name) :-
       #(:vfr/arch-and-purity-audit ?_))
     (defrule exp-arch-empty-inp #(:expected-arch-case :empty-inputs 4 :invalid :empty-component-inputs) :-
       #(:vfr/arch-and-purity-audit ?_))
     (defrule exp-arch-ambig-own #(:expected-arch-case :ambiguous-owner 4 :invalid :ambiguous-component-owner) :-
       #(:vfr/arch-and-purity-audit ?_))
     (defrule exp-arch-unk-inp #(:expected-arch-case :unknown-input 4 :invalid :unknown-component-input) :-
       #(:vfr/arch-and-purity-audit ?_))
     (defrule exp-arch-miss-own #(:expected-arch-case :missing-owner 4 :invalid :missing-component-owner) :-
       #(:vfr/arch-and-purity-audit ?_))
     (defrule exp-arch-ambig-mod #(:expected-arch-case :ambiguous-model 4 :invalid :ambiguous-architecture-model) :-
       #(:vfr/arch-and-purity-audit ?_))
     (defrule exp-arch-unk-ob #(:expected-arch-case :unknown-obligation 4 :invalid :unknown-component-obligation) :-
       #(:vfr/arch-and-purity-audit ?_))
     (defrule exp-arch-bad-path #(:expected-arch-case :unsafe-code-path 4 :invalid :invalid-code-path) :-
       #(:vfr/arch-and-purity-audit ?_))
     (defrule exp-arch-bad-lines #(:expected-arch-case :invalid-code-lines 4 :invalid :invalid-code-lines) :-
       #(:vfr/arch-and-purity-audit ?_))
     (defrule k-arch-case #(:known-arch-case ?c) :-
       #(:expected-arch-case ?c ?_ ?_ ?_))
     (defrule exp-rep-fs-bfs #(:expected-replay-case :fs-reachable-bfs :yes :yes :yes :yes) :-
       #(:vfr/replay-and-routing-audit ?_))
     (defrule exp-rep-fs-unreach #(:expected-replay-case :fs-unreachable-direct :yes :yes :yes :yes) :-
       #(:vfr/replay-and-routing-audit ?_))
     (defrule exp-rep-fs-req #(:expected-replay-case :fs-req-violated :yes :yes :yes :yes) :-
       #(:vfr/replay-and-routing-audit ?_))
     (defrule exp-rep-hist #(:expected-replay-case :history-suite-fail :yes :yes :yes :yes) :-
       #(:vfr/replay-and-routing-audit ?_))
     (defrule exp-rep-ref #(:expected-replay-case :finite-refinement-fail :yes :yes :yes :yes) :-
       #(:vfr/replay-and-routing-audit ?_))
     (defrule exp-rep-fault #(:expected-replay-case :fault-injection-fail :yes :yes :yes :yes) :-
       #(:vfr/replay-and-routing-audit ?_))
     (defrule exp-rep-rel #(:expected-replay-case :relation-table-fail :no :yes :yes :yes) :-
       #(:vfr/replay-and-routing-audit ?_))
     (defrule exp-rep-smt #(:expected-replay-case :formal-proof-fail :no :yes :yes :yes) :-
       #(:vfr/replay-and-routing-audit ?_))
     (defrule k-rep-case #(:known-replay-case ?c) :-
       #(:expected-replay-case ?c ?_ ?_ ?_ ?_))
     (defrule exp-fsch-unk-kind #(:expected-fschema-case :unknown-fault-kind 4 :invalid :invalid-fault-kind) :-
       #(:vfr/fault-injection-audit ?_))
     (defrule exp-fsch-bad-mode #(:expected-fschema-case :invalid-mode-fields 4 :invalid :invalid-fault-mode-fields) :-
       #(:vfr/fault-injection-audit ?_))
     (defrule exp-fsch-noop #(:expected-fschema-case :noop-detect-fault 4 :invalid :noop-fault-scenario) :-
       #(:vfr/fault-injection-audit ?_))
     (defrule exp-fsch-rec-len #(:expected-fschema-case :bad-recovery-length 4 :invalid :invalid-recovery-length) :-
       #(:vfr/fault-injection-audit ?_))
     (defrule exp-fsch-comp-mis #(:expected-fschema-case :component-mismatch 4 :invalid :fault-component-mismatch) :-
       #(:vfr/fault-injection-audit ?_))
     (defrule exp-fsch-miss-arch #(:expected-fschema-case :missing-arch-for-cov 4 :invalid :missing-architecture) :-
       #(:vfr/fault-injection-audit ?_))
     (defrule exp-fsch-uncov-comp #(:expected-fschema-case :uncovered-component 4 :invalid :uncovered-fault-component) :-
       #(:vfr/fault-injection-audit ?_))
     (defrule exp-fsch-miss-kind #(:expected-fschema-case :missing-required-kind 4 :invalid :missing-fault-kind) :-
       #(:vfr/fault-injection-audit ?_))
     (defrule exp-fsch-budget #(:expected-fschema-case :step-budget-exceeded 4 :invalid :fault-step-budget-exceeded) :-
       #(:vfr/fault-injection-audit ?_))
     (defrule k-fsch-case #(:known-fschema-case ?c) :-
       #(:expected-fschema-case ?c ?_ ?_ ?_))
     (defrule exp-fev-leg-bind #(:expected-feval-case :legacy-model-binding-blocked 4 :invalid :legacy-binding-forbidden :bounded-observation :yes) :-
       #(:vfr/fault-injection-audit ?_))
     (defrule exp-fev-stale-4v5 #(:expected-feval-case :stale-4tuple-against-5tuple 3 :defer :stale-contract :bounded-observation :yes) :-
       #(:vfr/fault-injection-audit ?_))
     (defrule exp-fev-no-base #(:expected-feval-case :missing-baseline-no-baseline 3 :defer :missing-fault-runs :bounded-observation :yes) :-
       #(:vfr/fault-injection-audit ?_))
     (defrule exp-fev-base-mis #(:expected-feval-case :baseline-mismatch 2 :deny :baseline-mismatch :bounded-observation :yes) :-
       #(:vfr/fault-injection-audit ?_))
     (defrule exp-fev-survived #(:expected-feval-case :fault-survived 2 :deny :fault-survived :bounded-observation :yes) :-
       #(:vfr/fault-injection-audit ?_))
     (defrule exp-fev-wrong-sym #(:expected-feval-case :wrong-fault-symptom 2 :deny :wrong-fault-symptom :bounded-observation :yes) :-
       #(:vfr/fault-injection-audit ?_))
     (defrule exp-fev-trail-mis #(:expected-feval-case :detect-fault-trailing-mismatch 2 :deny :wrong-fault-symptom :bounded-observation :yes) :-
       #(:vfr/fault-injection-audit ?_))
     (defrule exp-fev-rec-fail #(:expected-feval-case :recovery-failed 2 :deny :recovery-failed :bounded-observation :yes) :-
       #(:vfr/fault-injection-audit ?_))
     (defrule exp-fev-eff-leak #(:expected-feval-case :effect-leak-detected 0 :allow :fault-campaign-verified :bounded-observation :yes) :-
       #(:vfr/fault-injection-audit ?_))
     (defrule exp-fev-tol-ok #(:expected-feval-case :tolerate-fault-verified 0 :allow :fault-campaign-verified :bounded-observation :yes) :-
       #(:vfr/fault-injection-audit ?_))
     (defrule k-fev-case #(:known-feval-case ?c) :-
       #(:expected-feval-case ?c ?_ ?_ ?_ ?_ ?_))
     (defrule k-verb-defcomponent #(:known-dsl-verb :defcomponent) :-
       #(:vfr/dsl-cli-and-html-audit ?_))
     (defrule k-verb-defarchitecture #(:known-dsl-verb :defarchitecture) :-
       #(:vfr/dsl-cli-and-html-audit ?_))
     (defrule k-verb-deffault-scenario #(:known-dsl-verb :deffault-scenario) :-
       #(:vfr/dsl-cli-and-html-audit ?_))
     (defrule k-verb-deffault-campaign #(:known-dsl-verb :deffault-campaign) :-
       #(:vfr/dsl-cli-and-html-audit ?_))
     (defrule k-verb-fault-injection-gate #(:known-dsl-verb :fault-injection-gate) :-
       #(:vfr/dsl-cli-and-html-audit ?_))
     (defrule k-verb-visual-fault-gate #(:known-dsl-verb :visual-fault-gate) :-
       #(:vfr/dsl-cli-and-html-audit ?_))
     (defrule exp-cli-eval-deny #(:expected-cli-case :eval-html-deny 2 :yes) :-
       #(:vfr/dsl-cli-and-html-audit ?_))
     (defrule exp-cli-eval-allow #(:expected-cli-case :eval-html-allow 0 :yes) :-
       #(:vfr/dsl-cli-and-html-audit ?_))
     (defrule exp-cli-review-all #(:expected-cli-case :review-json-md-html 0 :yes) :-
       #(:vfr/dsl-cli-and-html-audit ?_))
     (defrule exp-cli-review-lisp #(:expected-cli-case :review-rejects-lisp-symlink 4 :yes) :-
       #(:vfr/dsl-cli-and-html-audit ?_))
     (defrule k-cli-case #(:known-cli-case ?c) :-
       #(:expected-cli-case ?c ?_ ?_))
     (defrule k-hmd-csp-offline #(:known-hmd-feature :csp-and-zero-external-urls) :-
       #(:vfr/dsl-cli-and-html-audit ?_))
     (defrule k-hmd-json-esc #(:known-hmd-feature :script-safe-json-escaping) :-
       #(:vfr/dsl-cli-and-html-audit ?_))
     (defrule k-hmd-no-innerhtml #(:known-hmd-feature :zero-innerhtml-textcontent-only) :-
       #(:vfr/dsl-cli-and-html-audit ?_))
     (defrule k-hmd-advisory #(:known-hmd-feature :advisory-banner-present) :-
       #(:vfr/dsl-cli-and-html-audit ?_))
     (defrule k-hmd-c4-player #(:known-hmd-feature :interactive-c4-and-replay-player) :-
       #(:vfr/dsl-cli-and-html-audit ?_))
     (defrule k-hmd-md-c4-code #(:known-hmd-feature :md-c4-mermaid-and-code-pointer) :-
       #(:vfr/dsl-cli-and-html-audit ?_))
     (defrule k-hmd-md-faults #(:known-hmd-feature :md-fault-injection-bounded-section) :-
       #(:vfr/dsl-cli-and-html-audit ?_))
     (defrule k-leg-sys-arch #(:known-legacy-suite :test-system-architecture) :-
       #(:vfr/compat-and-review-audit ?_))
     (defrule k-leg-sys-comp #(:known-legacy-suite :test-system-completeness) :-
       #(:vfr/compat-and-review-audit ?_))
     (defrule k-leg-proj-dsl #(:known-legacy-suite :test-project-dsl) :-
       #(:vfr/compat-and-review-audit ?_))
     (defrule k-leg-lisp-dsl #(:known-legacy-suite :test-lisp-dsl) :-
       #(:vfr/compat-and-review-audit ?_))
     (defrule k-leg-def-comp #(:known-legacy-suite :test-define-completeness) :-
       #(:vfr/compat-and-review-audit ?_))
     (defrule k-fm-neon-hi #(:known-frontier-model "gemini-4-neon-high" :neon) :-
       #(:vfr/compat-and-review-audit ?_))
     (defrule k-fm-neon-xhi #(:known-frontier-model "gemini-4-neon-xhigh" :neon) :-
       #(:vfr/compat-and-review-audit ?_))
     (defrule k-fm-carbon-hi #(:known-frontier-model "gemini-4-carbon-high" :carbon) :-
       #(:vfr/compat-and-review-audit ?_))
     (defrule k-fm-claude-op #(:known-frontier-model "claude-4-opus" :claude) :-
       #(:vfr/compat-and-review-audit ?_))
     (defrule k-fm-gpt-5 #(:known-frontier-model "gpt-5-high" :openai) :-
       #(:vfr/compat-and-review-audit ?_))

     ;; -----------------------------------------------------------------
     ;; 2. Defect rules (zero wildcards on expected fields/reasons)
     ;; 2a. Core purity & kernel-path protection
     (defrule r-pure-unlisted #(:core-impurity ?mod :unlisted-module) :-
       #(:core-purity-scan ?_ ?mod ?_ ?_ ?_) (not #(:known-pure-mod ?mod)))
     (defrule r-pure-use-cl #(:core-impurity ?mod :non-cl-use-list) :-
       #(:core-purity-scan ?_ ?mod ?use-cl ?_ ?_) #(:not= ?use-cl :yes))
     (defrule r-pure-io #(:core-impurity ?mod :io-call-in-core) :-
       #(:core-purity-scan ?_ ?mod ?_ ?io ?_) #(:not= ?io 0))
     (defrule r-pure-eval #(:core-impurity ?mod :host-eval-in-core) :-
       #(:core-purity-scan ?_ ?mod ?_ ?_ ?ev) #(:not= ?ev 0))
     (defrule r-kp-unlisted #(:core-impurity ?path :unlisted-kernel-path) :-
       #(:kernel-path-probe ?_ ?_ ?path ?_) (not #(:known-kernel-path ?path)))
     (defrule r-kp-unprotected #(:core-impurity ?path :missing-from-kernel-paths) :-
       #(:kernel-path-probe ?_ ?_ ?path ?prot) #(:not= ?prot :yes))
     ;; 2b. Declarative C4 architecture schema & digest pinning
     (defrule r-arch-unknown-case #(:arch-schema-gap ?pid :unknown-arch-case) :-
       #(:arch-schema-probe ?_ ?pid ?c ?_ ?_ ?_) (not #(:known-arch-case ?c)))
     (defrule r-arch-wrong-exit #(:arch-schema-gap ?pid :wrong-exit-code) :-
       #(:arch-schema-probe ?_ ?pid ?c ?ex ?_ ?_) #(:expected-arch-case ?c ?eex ?_ ?_) #(:not= ?ex ?eex))
     (defrule r-arch-wrong-verdict #(:arch-schema-gap ?pid :wrong-verdict) :-
       #(:arch-schema-probe ?_ ?pid ?c ?_ ?v ?_) #(:expected-arch-case ?c ?_ ?ev ?_) #(:not= ?v ?ev))
     (defrule r-arch-wrong-reason #(:arch-schema-gap ?pid :wrong-reason) :-
       #(:arch-schema-probe ?_ ?pid ?c ?_ ?_ ?rsn) #(:expected-arch-case ?c ?_ ?_ ?ersn) #(:not= ?rsn ?ersn))
     (defrule r-arch-dig-not-pinned #(:arch-schema-gap ?pid :arch-not-pinned-in-digest) :-
       #(:arch-digest-probe ?_ ?pid ?chg ?_) #(:not= ?chg :yes))
     (defrule r-arch-dig-legacy-broken #(:arch-schema-gap ?pid :legacy-digest-drifted) :-
       #(:arch-digest-probe ?_ ?pid ?_ ?leg) #(:not= ?leg :yes))
     ;; 2c. Shortest witnessed disagreement replay & C4 component routing
     (defrule r-rep-unknown-case #(:replay-routing-gap ?pid :unknown-replay-case) :-
       #(:replay-probe ?_ ?pid ?c ?_ ?_ ?_ ?_) (not #(:known-replay-case ?c)))
     (defrule r-rep-wrong-replay #(:replay-routing-gap ?pid :wrong-replay-presence) :-
       #(:replay-probe ?_ ?pid ?c ?hr ?_ ?_ ?_) #(:expected-replay-case ?c ?ehr ?_ ?_ ?_) #(:not= ?hr ?ehr))
     (defrule r-rep-wrong-ea #(:replay-routing-gap ?pid :missing-expected-actual) :-
       #(:replay-probe ?_ ?pid ?c ?_ ?ea ?_ ?_) #(:expected-replay-case ?c ?_ ?eea ?_ ?_) #(:not= ?ea ?eea))
     (defrule r-rep-wrong-comp #(:replay-routing-gap ?pid :missing-component-route) :-
       #(:replay-probe ?_ ?pid ?c ?_ ?_ ?cp ?_) #(:expected-replay-case ?c ?_ ?_ ?ecp ?_) #(:not= ?cp ?ecp))
     (defrule r-rep-wrong-adv #(:replay-routing-gap ?pid :missing-advisory-flag) :-
       #(:replay-probe ?_ ?pid ?c ?_ ?_ ?_ ?adv) #(:expected-replay-case ?c ?_ ?_ ?_ ?eadv) #(:not= ?adv ?eadv))
     (defrule r-rep-verdict-mutated #(:replay-routing-gap ?pid :verdict-mutated) :-
       #(:replay-invariants-probe ?_ ?pid ?vp ?_ ?_) #(:not= ?vp :yes))
     (defrule r-rep-decid-mutated #(:replay-routing-gap ?pid :decision-id-mutated) :-
       #(:replay-invariants-probe ?_ ?pid ?_ ?dp ?_) #(:not= ?dp :yes))
     (defrule r-rep-partial-impact #(:replay-routing-gap ?pid :incomplete-declared-impact) :-
       #(:replay-invariants-probe ?_ ?pid ?_ ?_ ?imp) #(:not= ?imp :yes))
     ;; 2d. Declarative :fault-injection schema & coverage gates
     (defrule r-fsch-unknown-case #(:fault-schema-gap ?pid :unknown-fschema-case) :-
       #(:fault-schema-probe ?_ ?pid ?c ?_ ?_ ?_) (not #(:known-fschema-case ?c)))
     (defrule r-fsch-wrong-exit #(:fault-schema-gap ?pid :wrong-exit-code) :-
       #(:fault-schema-probe ?_ ?pid ?c ?ex ?_ ?_) #(:expected-fschema-case ?c ?eex ?_ ?_) #(:not= ?ex ?eex))
     (defrule r-fsch-wrong-verdict #(:fault-schema-gap ?pid :wrong-verdict) :-
       #(:fault-schema-probe ?_ ?pid ?c ?_ ?v ?_) #(:expected-fschema-case ?c ?_ ?ev ?_) #(:not= ?v ?ev))
     (defrule r-fsch-wrong-reason #(:fault-schema-gap ?pid :wrong-reason) :-
       #(:fault-schema-probe ?_ ?pid ?c ?_ ?_ ?rsn) #(:expected-fschema-case ?c ?_ ?_ ?ersn) #(:not= ?rsn ?ersn))
     ;; 2e. Declarative :fault-injection digest-bound evaluation
     (defrule r-fev-unknown-case #(:fault-eval-gap ?pid :unknown-feval-case) :-
       #(:fault-eval-probe ?_ ?pid ?c ?_ ?_ ?_ ?_ ?_) (not #(:known-feval-case ?c)))
     (defrule r-fev-wrong-exit #(:fault-eval-gap ?pid :wrong-exit-code) :-
       #(:fault-eval-probe ?_ ?pid ?c ?ex ?_ ?_ ?_ ?_) #(:expected-feval-case ?c ?eex ?_ ?_ ?_ ?_) #(:not= ?ex ?eex))
     (defrule r-fev-wrong-verdict #(:fault-eval-gap ?pid :wrong-verdict) :-
       #(:fault-eval-probe ?_ ?pid ?c ?_ ?v ?_ ?_ ?_) #(:expected-feval-case ?c ?_ ?ev ?_ ?_ ?_) #(:not= ?v ?ev))
     (defrule r-fev-wrong-reason #(:fault-eval-gap ?pid :wrong-reason) :-
       #(:fault-eval-probe ?_ ?pid ?c ?_ ?_ ?rsn ?_ ?_) #(:expected-feval-case ?c ?_ ?_ ?ersn ?_ ?_) #(:not= ?rsn ?ersn))
     (defrule r-fev-wrong-evc #(:fault-eval-gap ?pid :wrong-evidence-class) :-
       #(:fault-eval-probe ?_ ?pid ?c ?_ ?_ ?_ ?evc ?_) #(:expected-feval-case ?c ?_ ?_ ?_ ?eevc ?_) #(:not= ?evc ?eevc))
     (defrule r-fev-wrong-bnd #(:fault-eval-gap ?pid :wrong-bounded-flag) :-
       #(:fault-eval-probe ?_ ?pid ?c ?_ ?_ ?_ ?_ ?bnd) #(:expected-feval-case ?c ?_ ?_ ?_ ?_ ?ebnd) #(:not= ?bnd ?ebnd))
     ;; 2f. CL DSL verbs & CLI visual commands
     (defrule r-verb-unknown #(:dsl-cli-gap ?pid :unknown-dsl-verb) :-
       #(:dsl-verb-probe ?_ ?pid ?v ?_ ?_) (not #(:known-dsl-verb ?v)))
     (defrule r-verb-not-exported #(:dsl-cli-gap ?pid :verb-not-exported) :-
       #(:dsl-verb-probe ?_ ?pid ?_ ?exp ?_) #(:not= ?exp :yes))
     (defrule r-verb-weak-guard #(:dsl-cli-gap ?pid :verb-missing-fail-closed-guard) :-
       #(:dsl-verb-probe ?_ ?pid ?_ ?_ ?grd) #(:not= ?grd :yes))
     (defrule r-cli-unknown #(:dsl-cli-gap ?pid :unknown-cli-case) :-
       #(:cli-probe ?_ ?pid ?c ?_ ?_) (not #(:known-cli-case ?c)))
     (defrule r-cli-wrong-exit #(:dsl-cli-gap ?pid :wrong-cli-exit) :-
       #(:cli-probe ?_ ?pid ?c ?ex ?_) #(:expected-cli-case ?c ?eex ?_) #(:not= ?ex ?eex))
     (defrule r-cli-lisp-exec #(:dsl-cli-gap ?pid :lisp-nonexec-breached) :-
       #(:cli-probe ?_ ?pid ?c ?_ ?nx) #(:expected-cli-case ?c ?_ ?enx) #(:not= ?nx ?enx))
     ;; 2g. Offline HTML & enhanced Markdown security and features
     (defrule r-hmd-unknown #(:html-md-gap ?pid :unknown-hmd-feature) :-
       #(:html-md-probe ?_ ?pid ?f ?_ ?_) (not #(:known-hmd-feature ?f)))
     (defrule r-hmd-not-verified #(:html-md-gap ?pid :feature-not-verified) :-
       #(:html-md-probe ?_ ?pid ?_ ?ver ?_) #(:not= ?ver :yes))
     (defrule r-hmd-unsafe-escape #(:html-md-gap ?pid :unsafe-html-or-md-escape) :-
       #(:html-md-probe ?_ ?pid ?_ ?_ ?esc) #(:not= ?esc :yes))
     ;; 2h. Legacy backward compatibility
     (defrule r-leg-unknown #(:legacy-regression ?pid :unknown-legacy-suite) :-
       #(:legacy-suite-probe ?_ ?pid ?s ?_ ?_) (not #(:known-legacy-suite ?s)))
     (defrule r-leg-failed #(:legacy-regression ?pid :legacy-suite-failed) :-
       #(:legacy-suite-probe ?_ ?pid ?_ ?pass ?_) #(:not= ?pass :yes))
     (defrule r-leg-digest-drift #(:legacy-regression ?pid :legacy-digest-drift) :-
       #(:legacy-suite-probe ?_ ?pid ?_ ?_ ?dig) #(:not= ?dig :yes))
     ;; 2i. Independent cross-family frontier model review provenance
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
     (defrule h-kp-scan #(:has-kernel-path ?r ?path) :-
       #(:kernel-path-probe ?r ?_ ?path :yes) #(:known-kernel-path ?path))
     (defrule h-arch-case #(:has-arch-check ?r ?c) :-
       #(:arch-schema-probe ?r ?_ ?c ?ex ?v ?rsn) #(:expected-arch-case ?c ?ex ?v ?rsn))
     (defrule h-arch-dig #(:has-arch-digest ?r) :-
       #(:arch-digest-probe ?r ?_ :yes :yes))
     (defrule h-rep-case #(:has-replay-check ?r ?c) :-
       #(:replay-probe ?r ?_ ?c ?hr ?ea ?cp ?adv) #(:expected-replay-case ?c ?hr ?ea ?cp ?adv))
     (defrule h-rep-inv #(:has-replay-invariants ?r) :-
       #(:replay-invariants-probe ?r ?_ :yes :yes :yes))
     (defrule h-fsch-case #(:has-fschema-check ?r ?c) :-
       #(:fault-schema-probe ?r ?_ ?c ?ex ?v ?rsn) #(:expected-fschema-case ?c ?ex ?v ?rsn))
     (defrule h-fev-case #(:has-feval-check ?r ?c) :-
       #(:fault-eval-probe ?r ?_ ?c ?ex ?v ?rsn ?evc ?bnd) #(:expected-feval-case ?c ?ex ?v ?rsn ?evc ?bnd))
     (defrule h-verb #(:has-dsl-verb ?r ?v) :-
       #(:dsl-verb-probe ?r ?_ ?v :yes :yes) #(:known-dsl-verb ?v))
     (defrule h-cli #(:has-cli-check ?r ?c) :-
       #(:cli-probe ?r ?_ ?c ?ex ?nx) #(:expected-cli-case ?c ?ex ?nx))
     (defrule h-hmd #(:has-hmd-check ?r ?f) :-
       #(:html-md-probe ?r ?_ ?f :yes :yes) #(:known-hmd-feature ?f))
     (defrule h-leg #(:has-legacy-check ?r ?s) :-
       #(:legacy-suite-probe ?r ?_ ?s :yes :yes) #(:known-legacy-suite ?s))
     (defrule h-indep-rev #(:has-independent-review ?r) :-
       #(:review-gate-eval ?r ?_ ?am ?af ?rm ?rf :approved)
       #(:known-frontier-model ?am ?af)
       #(:known-frontier-model ?rm ?rf)
       #(:not= ?am ?rm)
       #(:not= ?af ?rf))

     ;; -----------------------------------------------------------------
     ;; 4. Per-domain non-vacuity missing-coverage rules (73 checks)
     ;; Domain 1: purity, kernel-paths, C4 architecture schema & digest (22 checks)
     (defrule m-pure-system #(:missing-arch-coverage ?r :pure-system) :-
       #(:vfr/arch-and-purity-audit ?r) (not #(:has-pure-scan ?r "src/system.lisp")))
     (defrule m-pure-histories #(:missing-arch-coverage ?r :pure-histories) :-
       #(:vfr/arch-and-purity-audit ?r) (not #(:has-pure-scan ?r "src/histories.lisp")))
     (defrule m-pure-refinement #(:missing-arch-coverage ?r :pure-refinement) :-
       #(:vfr/arch-and-purity-audit ?r) (not #(:has-pure-scan ?r "src/refinement.lisp")))
     (defrule m-pure-architecture #(:missing-arch-coverage ?r :pure-architecture) :-
       #(:vfr/arch-and-purity-audit ?r) (not #(:has-pure-scan ?r "src/architecture.lisp")))
     (defrule m-pure-faults #(:missing-arch-coverage ?r :pure-faults) :-
       #(:vfr/arch-and-purity-audit ?r) (not #(:has-pure-scan ?r "src/faults.lisp")))
     (defrule m-pure-smt #(:missing-arch-coverage ?r :pure-smt) :-
       #(:vfr/arch-and-purity-audit ?r) (not #(:has-pure-scan ?r "src/smt.lisp")))
     (defrule m-pure-harness #(:missing-arch-coverage ?r :pure-harness) :-
       #(:vfr/arch-and-purity-audit ?r) (not #(:has-pure-scan ?r "src/harness.lisp")))
     (defrule m-pure-review #(:missing-arch-coverage ?r :pure-review) :-
       #(:vfr/arch-and-purity-audit ?r) (not #(:has-pure-scan ?r "src/review.lisp")))
     (defrule m-pure-dsl #(:missing-arch-coverage ?r :pure-dsl) :-
       #(:vfr/arch-and-purity-audit ?r) (not #(:has-pure-scan ?r "src/dsl.lisp")))
     (defrule m-kp-arch #(:missing-arch-coverage ?r :kp-arch) :-
       #(:vfr/arch-and-purity-audit ?r) (not #(:has-kernel-path ?r "src/architecture.lisp")))
     (defrule m-kp-faults #(:missing-arch-coverage ?r :kp-faults) :-
       #(:vfr/arch-and-purity-audit ?r) (not #(:has-kernel-path ?r "src/faults.lisp")))
     (defrule m-arch-dup-id #(:missing-arch-coverage ?r :arch-dup-id) :-
       #(:vfr/arch-and-purity-audit ?r) (not #(:has-arch-check ?r :dup-component-id)))
     (defrule m-arch-dup-name #(:missing-arch-coverage ?r :arch-dup-name) :-
       #(:vfr/arch-and-purity-audit ?r) (not #(:has-arch-check ?r :dup-component-name)))
     (defrule m-arch-empty-inp #(:missing-arch-coverage ?r :arch-empty-inp) :-
       #(:vfr/arch-and-purity-audit ?r) (not #(:has-arch-check ?r :empty-inputs)))
     (defrule m-arch-ambig-own #(:missing-arch-coverage ?r :arch-ambig-own) :-
       #(:vfr/arch-and-purity-audit ?r) (not #(:has-arch-check ?r :ambiguous-owner)))
     (defrule m-arch-unk-inp #(:missing-arch-coverage ?r :arch-unk-inp) :-
       #(:vfr/arch-and-purity-audit ?r) (not #(:has-arch-check ?r :unknown-input)))
     (defrule m-arch-miss-own #(:missing-arch-coverage ?r :arch-miss-own) :-
       #(:vfr/arch-and-purity-audit ?r) (not #(:has-arch-check ?r :missing-owner)))
     (defrule m-arch-ambig-mod #(:missing-arch-coverage ?r :arch-ambig-mod) :-
       #(:vfr/arch-and-purity-audit ?r) (not #(:has-arch-check ?r :ambiguous-model)))
     (defrule m-arch-unk-ob #(:missing-arch-coverage ?r :arch-unk-ob) :-
       #(:vfr/arch-and-purity-audit ?r) (not #(:has-arch-check ?r :unknown-obligation)))
     (defrule m-arch-bad-path #(:missing-arch-coverage ?r :arch-bad-path) :-
       #(:vfr/arch-and-purity-audit ?r) (not #(:has-arch-check ?r :unsafe-code-path)))
     (defrule m-arch-bad-lines #(:missing-arch-coverage ?r :arch-bad-lines) :-
       #(:vfr/arch-and-purity-audit ?r) (not #(:has-arch-check ?r :invalid-code-lines)))
     (defrule m-arch-digest #(:missing-arch-coverage ?r :arch-digest-pin) :-
       #(:vfr/arch-and-purity-audit ?r) (not #(:has-arch-digest ?r)))
     ;; Domain 2: shortest witnessed replay & C4 routing (9 checks)
     (defrule m-rep-fs-bfs #(:missing-replay-coverage ?r :rep-fs-bfs) :-
       #(:vfr/replay-and-routing-audit ?r) (not #(:has-replay-check ?r :fs-reachable-bfs)))
     (defrule m-rep-fs-unreach #(:missing-replay-coverage ?r :rep-fs-unreach) :-
       #(:vfr/replay-and-routing-audit ?r) (not #(:has-replay-check ?r :fs-unreachable-direct)))
     (defrule m-rep-fs-req #(:missing-replay-coverage ?r :rep-fs-req) :-
       #(:vfr/replay-and-routing-audit ?r) (not #(:has-replay-check ?r :fs-req-violated)))
     (defrule m-rep-hist #(:missing-replay-coverage ?r :rep-hist) :-
       #(:vfr/replay-and-routing-audit ?r) (not #(:has-replay-check ?r :history-suite-fail)))
     (defrule m-rep-ref #(:missing-replay-coverage ?r :rep-ref) :-
       #(:vfr/replay-and-routing-audit ?r) (not #(:has-replay-check ?r :finite-refinement-fail)))
     (defrule m-rep-fault #(:missing-replay-coverage ?r :rep-fault) :-
       #(:vfr/replay-and-routing-audit ?r) (not #(:has-replay-check ?r :fault-injection-fail)))
     (defrule m-rep-rel #(:missing-replay-coverage ?r :rep-rel) :-
       #(:vfr/replay-and-routing-audit ?r) (not #(:has-replay-check ?r :relation-table-fail)))
     (defrule m-rep-smt #(:missing-replay-coverage ?r :rep-smt) :-
       #(:vfr/replay-and-routing-audit ?r) (not #(:has-replay-check ?r :formal-proof-fail)))
     (defrule m-rep-invariants #(:missing-replay-coverage ?r :rep-invariants) :-
       #(:vfr/replay-and-routing-audit ?r) (not #(:has-replay-invariants ?r)))
     ;; Domain 3: declarative :fault-injection schema & evaluation (19 checks)
     (defrule m-fsch-unk-kind #(:missing-fault-coverage ?r :fsch-unk-kind) :-
       #(:vfr/fault-injection-audit ?r) (not #(:has-fschema-check ?r :unknown-fault-kind)))
     (defrule m-fsch-bad-mode #(:missing-fault-coverage ?r :fsch-bad-mode) :-
       #(:vfr/fault-injection-audit ?r) (not #(:has-fschema-check ?r :invalid-mode-fields)))
     (defrule m-fsch-noop #(:missing-fault-coverage ?r :fsch-noop) :-
       #(:vfr/fault-injection-audit ?r) (not #(:has-fschema-check ?r :noop-detect-fault)))
     (defrule m-fsch-rec-len #(:missing-fault-coverage ?r :fsch-rec-len) :-
       #(:vfr/fault-injection-audit ?r) (not #(:has-fschema-check ?r :bad-recovery-length)))
     (defrule m-fsch-comp-mis #(:missing-fault-coverage ?r :fsch-comp-mis) :-
       #(:vfr/fault-injection-audit ?r) (not #(:has-fschema-check ?r :component-mismatch)))
     (defrule m-fsch-miss-arch #(:missing-fault-coverage ?r :fsch-miss-arch) :-
       #(:vfr/fault-injection-audit ?r) (not #(:has-fschema-check ?r :missing-arch-for-cov)))
     (defrule m-fsch-uncov-comp #(:missing-fault-coverage ?r :fsch-uncov-comp) :-
       #(:vfr/fault-injection-audit ?r) (not #(:has-fschema-check ?r :uncovered-component)))
     (defrule m-fsch-miss-kind #(:missing-fault-coverage ?r :fsch-miss-kind) :-
       #(:vfr/fault-injection-audit ?r) (not #(:has-fschema-check ?r :missing-required-kind)))
     (defrule m-fsch-budget #(:missing-fault-coverage ?r :fsch-budget) :-
       #(:vfr/fault-injection-audit ?r) (not #(:has-fschema-check ?r :step-budget-exceeded)))
     (defrule m-fev-leg-bind #(:missing-fault-coverage ?r :fev-leg-bind) :-
       #(:vfr/fault-injection-audit ?r) (not #(:has-feval-check ?r :legacy-model-binding-blocked)))
     (defrule m-fev-stale-4v5 #(:missing-fault-coverage ?r :fev-stale-4v5) :-
       #(:vfr/fault-injection-audit ?r) (not #(:has-feval-check ?r :stale-4tuple-against-5tuple)))
     (defrule m-fev-no-base #(:missing-fault-coverage ?r :fev-no-base) :-
       #(:vfr/fault-injection-audit ?r) (not #(:has-feval-check ?r :missing-baseline-no-baseline)))
     (defrule m-fev-base-mis #(:missing-fault-coverage ?r :fev-base-mis) :-
       #(:vfr/fault-injection-audit ?r) (not #(:has-feval-check ?r :baseline-mismatch)))
     (defrule m-fev-survived #(:missing-fault-coverage ?r :fev-survived) :-
       #(:vfr/fault-injection-audit ?r) (not #(:has-feval-check ?r :fault-survived)))
     (defrule m-fev-wrong-sym #(:missing-fault-coverage ?r :fev-wrong-sym) :-
       #(:vfr/fault-injection-audit ?r) (not #(:has-feval-check ?r :wrong-fault-symptom)))
     (defrule m-fev-trail-mis #(:missing-fault-coverage ?r :fev-trail-mis) :-
       #(:vfr/fault-injection-audit ?r) (not #(:has-feval-check ?r :detect-fault-trailing-mismatch)))
     (defrule m-fev-rec-fail #(:missing-fault-coverage ?r :fev-rec-fail) :-
       #(:vfr/fault-injection-audit ?r) (not #(:has-feval-check ?r :recovery-failed)))
     (defrule m-fev-eff-leak #(:missing-fault-coverage ?r :fev-eff-leak) :-
       #(:vfr/fault-injection-audit ?r) (not #(:has-feval-check ?r :effect-leak-detected)))
     (defrule m-fev-tol-ok #(:missing-fault-coverage ?r :fev-tol-ok) :-
       #(:vfr/fault-injection-audit ?r) (not #(:has-feval-check ?r :tolerate-fault-verified)))
     ;; Domain 4: CL DSL verbs, CLI commands & offline HTML/Markdown (17 checks)
     (defrule m-verb-defcomponent #(:missing-dsl-html-coverage ?r :verb-defcomponent) :-
       #(:vfr/dsl-cli-and-html-audit ?r) (not #(:has-dsl-verb ?r :defcomponent)))
     (defrule m-verb-defarchitecture #(:missing-dsl-html-coverage ?r :verb-defarchitecture) :-
       #(:vfr/dsl-cli-and-html-audit ?r) (not #(:has-dsl-verb ?r :defarchitecture)))
     (defrule m-verb-deffault-scenario #(:missing-dsl-html-coverage ?r :verb-deffault-scenario) :-
       #(:vfr/dsl-cli-and-html-audit ?r) (not #(:has-dsl-verb ?r :deffault-scenario)))
     (defrule m-verb-deffault-campaign #(:missing-dsl-html-coverage ?r :verb-deffault-campaign) :-
       #(:vfr/dsl-cli-and-html-audit ?r) (not #(:has-dsl-verb ?r :deffault-campaign)))
     (defrule m-verb-fault-injection-gate #(:missing-dsl-html-coverage ?r :verb-fault-injection-gate) :-
       #(:vfr/dsl-cli-and-html-audit ?r) (not #(:has-dsl-verb ?r :fault-injection-gate)))
     (defrule m-verb-visual-fault-gate #(:missing-dsl-html-coverage ?r :verb-visual-fault-gate) :-
       #(:vfr/dsl-cli-and-html-audit ?r) (not #(:has-dsl-verb ?r :visual-fault-gate)))
     (defrule m-cli-eval-deny #(:missing-dsl-html-coverage ?r :cli-eval-deny) :-
       #(:vfr/dsl-cli-and-html-audit ?r) (not #(:has-cli-check ?r :eval-html-deny)))
     (defrule m-cli-eval-allow #(:missing-dsl-html-coverage ?r :cli-eval-allow) :-
       #(:vfr/dsl-cli-and-html-audit ?r) (not #(:has-cli-check ?r :eval-html-allow)))
     (defrule m-cli-review-all #(:missing-dsl-html-coverage ?r :cli-review-all) :-
       #(:vfr/dsl-cli-and-html-audit ?r) (not #(:has-cli-check ?r :review-json-md-html)))
     (defrule m-cli-review-lisp #(:missing-dsl-html-coverage ?r :cli-review-lisp) :-
       #(:vfr/dsl-cli-and-html-audit ?r) (not #(:has-cli-check ?r :review-rejects-lisp-symlink)))
     (defrule m-hmd-csp-offline #(:missing-dsl-html-coverage ?r :hmd-csp-offline) :-
       #(:vfr/dsl-cli-and-html-audit ?r) (not #(:has-hmd-check ?r :csp-and-zero-external-urls)))
     (defrule m-hmd-json-esc #(:missing-dsl-html-coverage ?r :hmd-json-esc) :-
       #(:vfr/dsl-cli-and-html-audit ?r) (not #(:has-hmd-check ?r :script-safe-json-escaping)))
     (defrule m-hmd-no-innerhtml #(:missing-dsl-html-coverage ?r :hmd-no-innerhtml) :-
       #(:vfr/dsl-cli-and-html-audit ?r) (not #(:has-hmd-check ?r :zero-innerhtml-textcontent-only)))
     (defrule m-hmd-advisory #(:missing-dsl-html-coverage ?r :hmd-advisory) :-
       #(:vfr/dsl-cli-and-html-audit ?r) (not #(:has-hmd-check ?r :advisory-banner-present)))
     (defrule m-hmd-c4-player #(:missing-dsl-html-coverage ?r :hmd-c4-player) :-
       #(:vfr/dsl-cli-and-html-audit ?r) (not #(:has-hmd-check ?r :interactive-c4-and-replay-player)))
     (defrule m-hmd-md-c4-code #(:missing-dsl-html-coverage ?r :hmd-md-c4-code) :-
       #(:vfr/dsl-cli-and-html-audit ?r) (not #(:has-hmd-check ?r :md-c4-mermaid-and-code-pointer)))
     (defrule m-hmd-md-faults #(:missing-dsl-html-coverage ?r :hmd-md-faults) :-
       #(:vfr/dsl-cli-and-html-audit ?r) (not #(:has-hmd-check ?r :md-fault-injection-bounded-section)))
     ;; Domain 5: legacy compatibility (5 checks) & cross-family review (1 check)
     (defrule m-leg-sys-arch #(:missing-compat-coverage ?r :leg-sys-arch) :-
       #(:vfr/compat-and-review-audit ?r) (not #(:has-legacy-check ?r :test-system-architecture)))
     (defrule m-leg-sys-comp #(:missing-compat-coverage ?r :leg-sys-comp) :-
       #(:vfr/compat-and-review-audit ?r) (not #(:has-legacy-check ?r :test-system-completeness)))
     (defrule m-leg-proj-dsl #(:missing-compat-coverage ?r :leg-proj-dsl) :-
       #(:vfr/compat-and-review-audit ?r) (not #(:has-legacy-check ?r :test-project-dsl)))
     (defrule m-leg-lisp-dsl #(:missing-compat-coverage ?r :leg-lisp-dsl) :-
       #(:vfr/compat-and-review-audit ?r) (not #(:has-legacy-check ?r :test-lisp-dsl)))
     (defrule m-leg-def-comp #(:missing-compat-coverage ?r :leg-def-comp) :-
       #(:vfr/compat-and-review-audit ?r) (not #(:has-legacy-check ?r :test-define-completeness)))
     (defrule m-indep-rev #(:missing-review-coverage ?r :independent-review) :-
       #(:vfr/compat-and-review-audit ?r) (not #(:has-independent-review ?r)))

     ;; -----------------------------------------------------------------
     ;; 5. Top-level verification goal (bound to all 5 observation domains)
     (defrule spec0021-gate-verified #(:spec0021-visual-review-verified ?r) :-
       #(:vfr/arch-and-purity-audit ?r)
       #(:vfr/replay-and-routing-audit ?r)
       #(:vfr/fault-injection-audit ?r)
       #(:vfr/dsl-cli-and-html-audit ?r)
       #(:vfr/compat-and-review-audit ?r)
       (not #(:core-impurity ?_ ?_))
       (not #(:arch-schema-gap ?_ ?_))
       (not #(:replay-routing-gap ?_ ?_))
       (not #(:fault-schema-gap ?_ ?_))
       (not #(:fault-eval-gap ?_ ?_))
       (not #(:dsl-cli-gap ?_ ?_))
       (not #(:html-md-gap ?_ ?_))
       (not #(:legacy-regression ?_ ?_))
       (not #(:self-review-breach ?_ ?_))
       (not #(:missing-arch-coverage ?r ?_))
       (not #(:missing-replay-coverage ?r ?_))
       (not #(:missing-fault-coverage ?r ?_))
       (not #(:missing-dsl-html-coverage ?r ?_))
       (not #(:missing-compat-coverage ?r ?_))
       (not #(:missing-review-coverage ?r ?_))))
    :invariants
    (vec
     (definvariant no-core-impurity
       (not #(:core-impurity ?mod ?why))
       :severity :deny
       :required-observations (set-of :vfr/arch-and-purity-audit))
     (definvariant no-arch-schema-gap
       (not #(:arch-schema-gap ?pid ?why))
       :severity :deny
       :required-observations (set-of :vfr/arch-and-purity-audit))
     (definvariant no-replay-routing-gap
       (not #(:replay-routing-gap ?pid ?why))
       :severity :deny
       :required-observations (set-of :vfr/replay-and-routing-audit))
     (definvariant no-fault-schema-gap
       (not #(:fault-schema-gap ?pid ?why))
       :severity :deny
       :required-observations (set-of :vfr/fault-injection-audit))
     (definvariant no-fault-eval-gap
       (not #(:fault-eval-gap ?pid ?why))
       :severity :deny
       :required-observations (set-of :vfr/fault-injection-audit))
     (definvariant no-dsl-or-cli-gap
       (not #(:dsl-cli-gap ?pid ?why))
       :severity :deny
       :required-observations (set-of :vfr/dsl-cli-and-html-audit))
     (definvariant no-html-or-md-security-gap
       (not #(:html-md-gap ?pid ?why))
       :severity :deny
       :required-observations (set-of :vfr/dsl-cli-and-html-audit))
     (definvariant no-legacy-regression
       (not #(:legacy-regression ?pid ?why))
       :severity :deny
       :required-observations (set-of :vfr/compat-and-review-audit))
     (definvariant no-self-review
       (not #(:self-review-breach ?rid ?why))
       :severity :deny
       :required-observations (set-of :vfr/compat-and-review-audit))
     (definvariant no-missing-arch-coverage
       (and #(:vfr/arch-and-purity-audit "run-1") (not #(:missing-arch-coverage ?r ?why)))
       :severity :deny
       :required-observations (set-of :vfr/arch-and-purity-audit))
     (definvariant no-missing-replay-coverage
       (and #(:vfr/replay-and-routing-audit "run-1") (not #(:missing-replay-coverage ?r ?why)))
       :severity :deny
       :required-observations (set-of :vfr/replay-and-routing-audit))
     (definvariant no-missing-fault-coverage
       (and #(:vfr/fault-injection-audit "run-1") (not #(:missing-fault-coverage ?r ?why)))
       :severity :deny
       :required-observations (set-of :vfr/fault-injection-audit))
     (definvariant no-missing-dsl-html-coverage
       (and #(:vfr/dsl-cli-and-html-audit "run-1") (not #(:missing-dsl-html-coverage ?r ?why)))
       :severity :deny
       :required-observations (set-of :vfr/dsl-cli-and-html-audit))
     (definvariant no-missing-compat-coverage
       (and #(:vfr/compat-and-review-audit "run-1") (not #(:missing-compat-coverage ?r ?why)))
       :severity :deny
       :required-observations (set-of :vfr/compat-and-review-audit))
     (definvariant no-missing-review-coverage
       (and #(:vfr/compat-and-review-audit "run-1") (not #(:missing-review-coverage ?r ?why)))
       :severity :deny
       :required-observations (set-of :vfr/compat-and-review-audit))
     )
    :tasks
    (vec
     (deftask "T2-architecture-and-faults"
       :spec "spec-0021-arch-and-faults"
       :depends-on (set-of)
       :scope (set-of "src/packages.lisp" "src/system.lisp"
                      "src/architecture.lisp" "src/faults.lisp"
                      "src/harness.lisp" "src/execute.lisp" "build.lisp"
                      "scripts/axiom-dsl-emit" "scripts/check-ledger-helper.lisp"
                      "test/test-helper.lisp" "test/spec-0004-github-test.lisp"
                      "test/spec-0021-arch-faults-test.lisp"
                      "test/run-tests.lisp")
       :obligations (set-of "ob-unit-arch-and-faults"
                            "ob-prop-replay-and-fault-bounds"
                            "ob-no-core-impurity"
                            "ob-no-arch-schema-gap"
                            "ob-no-replay-routing-gap"
                            "ob-no-fault-schema-gap"
                            "ob-no-fault-eval-gap"
                            "ob-no-missing-arch-coverage"
                            "ob-no-missing-replay-coverage"
                            "ob-no-missing-fault-coverage"))
     (deftask "T3-dsl-cli-and-html-review"
       :spec "spec-0021-dsl-cli-and-html"
       :depends-on (set-of "T2-architecture-and-faults")
       :scope (set-of "src/packages.lisp" "src/dsl.lisp" "src/review.lisp"
                      "src/cli.lisp" "docs/meta-harness.md"
                      "test/spec-0021-dsl-review-test.lisp" "test/run-tests.lisp")
       :obligations (set-of "ob-unit-dsl-cli-html"
                            "ob-no-dsl-or-cli-gap"
                            "ob-no-html-or-md-security-gap"
                            "ob-no-missing-dsl-html-coverage"))
     (deftask "T4-examples-and-gates"
       :spec "spec-0021-dsl-cli-and-html"
       :depends-on (set-of "T3-dsl-cli-and-html-review")
       :scope (set-of "examples/visual-failure-review/"
                      "test/test_visual_failure_review.py"
                      "scripts/check" ".github/workflows/ci.yml"
                      "specs/0021-visual-failure-review/verification.md")
       :obligations (set-of "ob-e2e-visual-failure-review"
                            "ob-no-legacy-regression"
                            "ob-no-self-review"
                            "ob-no-missing-compat-coverage"
                            "ob-no-missing-review-coverage"
                            "ob-spec0021-gate-proved"
                            "fm-vfr-0" "fm-vfr-1" "fm-vfr-2"
                            "fm-vfr-3" "fm-vfr-4" "fm-vfr-5")))
    :events events))

(defspec0021-harness "spec-0021-verified-target-allow"
  (vec
       (dict :id "ev-claim-allow"
             :type :claim-asserted
             :payload (dict :actor "coding-agent"
                            :statement #(:spec0021-visual-review-verified "run-1")))
       (dict :id "ev-ev-unit-arch"
             :type :evidence-recorded
             :payload (dict :obligation "ob-unit-arch-and-faults"
                            :contract-digest :auto
                            :passed? +ax-true+
                            :fresh? +ax-true+))
       (dict :id "ev-ev-prop-bounds"
             :type :evidence-recorded
             :payload (dict :obligation "ob-prop-replay-and-fault-bounds"
                            :contract-digest :auto
                            :passed? +ax-true+
                            :fresh? +ax-true+
                       :seed-count 200))
       (dict :id "ev-ev-unit-dsl"
             :type :evidence-recorded
             :payload (dict :obligation "ob-unit-dsl-cli-html"
                            :contract-digest :auto
                            :passed? +ax-true+
                            :fresh? +ax-true+))
       (dict :id "ev-ev-e2e"
             :type :evidence-recorded
             :payload (dict :obligation "ob-e2e-visual-failure-review"
                            :contract-digest :auto
                            :passed? +ax-true+
                            :fresh? +ax-true+))
       (dict :id "ev-ev-fm-0"
             :type :evidence-recorded
             :payload (dict :obligation "fm-vfr-0"
                            :contract-digest :auto
                            :passed? +ax-true+
                            :fresh? +ax-true+))
       (dict :id "ev-ev-fm-1"
             :type :evidence-recorded
             :payload (dict :obligation "fm-vfr-1"
                            :contract-digest :auto
                            :passed? +ax-true+
                            :fresh? +ax-true+))
       (dict :id "ev-ev-fm-2"
             :type :evidence-recorded
             :payload (dict :obligation "fm-vfr-2"
                            :contract-digest :auto
                            :passed? +ax-true+
                            :fresh? +ax-true+))
       (dict :id "ev-ev-fm-3"
             :type :evidence-recorded
             :payload (dict :obligation "fm-vfr-3"
                            :contract-digest :auto
                            :passed? +ax-true+
                            :fresh? +ax-true+))
       (dict :id "ev-ev-fm-4"
             :type :evidence-recorded
             :payload (dict :obligation "fm-vfr-4"
                            :contract-digest :auto
                            :passed? +ax-true+
                            :fresh? +ax-true+))
       (dict :id "ev-ev-fm-5"
             :type :evidence-recorded
             :payload (dict :obligation "fm-vfr-5"
                            :contract-digest :auto
                            :passed? +ax-true+
                            :fresh? +ax-true+))
       (dict :id "ev-obs-arch-ok"
             :type :observation-recorded
             :payload (dict :kind :vfr/arch-and-purity-audit
                            :complete? +ax-true+
                            :facts (vec #(:vfr/arch-and-purity-audit "run-1")
                                    #(:core-purity-scan "run-1" "src/system.lisp" :yes 0 0)
                                    #(:core-purity-scan "run-1" "src/histories.lisp" :yes 0 0)
                                    #(:core-purity-scan "run-1" "src/refinement.lisp" :yes 0 0)
                                    #(:core-purity-scan "run-1" "src/architecture.lisp" :yes 0 0)
                                    #(:core-purity-scan "run-1" "src/faults.lisp" :yes 0 0)
                                    #(:core-purity-scan "run-1" "src/smt.lisp" :yes 0 0)
                                    #(:core-purity-scan "run-1" "src/harness.lisp" :yes 0 0)
                                    #(:core-purity-scan "run-1" "src/review.lisp" :yes 0 0)
                                    #(:core-purity-scan "run-1" "src/dsl.lisp" :yes 0 0)
                                    #(:kernel-path-probe "run-1" "p-kp-arch" "src/architecture.lisp" :yes)
                                    #(:kernel-path-probe "run-1" "p-kp-faults" "src/faults.lisp" :yes)
                                    #(:arch-schema-probe "run-1" "p-arch-dup-id" :dup-component-id 4 :invalid :duplicate-component-id)
                                    #(:arch-schema-probe "run-1" "p-arch-dup-name" :dup-component-name 4 :invalid :duplicate-component-name)
                                    #(:arch-schema-probe "run-1" "p-arch-empty-inp" :empty-inputs 4 :invalid :empty-component-inputs)
                                    #(:arch-schema-probe "run-1" "p-arch-ambig-own" :ambiguous-owner 4 :invalid :ambiguous-component-owner)
                                    #(:arch-schema-probe "run-1" "p-arch-unk-inp" :unknown-input 4 :invalid :unknown-component-input)
                                    #(:arch-schema-probe "run-1" "p-arch-miss-own" :missing-owner 4 :invalid :missing-component-owner)
                                    #(:arch-schema-probe "run-1" "p-arch-ambig-mod" :ambiguous-model 4 :invalid :ambiguous-architecture-model)
                                    #(:arch-schema-probe "run-1" "p-arch-unk-ob" :unknown-obligation 4 :invalid :unknown-component-obligation)
                                    #(:arch-schema-probe "run-1" "p-arch-bad-path" :unsafe-code-path 4 :invalid :invalid-code-path)
                                    #(:arch-schema-probe "run-1" "p-arch-bad-lines" :invalid-code-lines 4 :invalid :invalid-code-lines)
                                    #(:arch-digest-probe "run-1" "p-arch-dig" :yes :yes))))
       (dict :id "ev-obs-replay-ok"
             :type :observation-recorded
             :payload (dict :kind :vfr/replay-and-routing-audit
                            :complete? +ax-true+
                            :facts (vec #(:vfr/replay-and-routing-audit "run-1")
                                    #(:replay-probe "run-1" "p-rep-fs-bfs" :fs-reachable-bfs :yes :yes :yes :yes)
                                    #(:replay-probe "run-1" "p-rep-fs-unreach" :fs-unreachable-direct :yes :yes :yes :yes)
                                    #(:replay-probe "run-1" "p-rep-fs-req" :fs-req-violated :yes :yes :yes :yes)
                                    #(:replay-probe "run-1" "p-rep-hist" :history-suite-fail :yes :yes :yes :yes)
                                    #(:replay-probe "run-1" "p-rep-ref" :finite-refinement-fail :yes :yes :yes :yes)
                                    #(:replay-probe "run-1" "p-rep-fault" :fault-injection-fail :yes :yes :yes :yes)
                                    #(:replay-probe "run-1" "p-rep-rel" :relation-table-fail :no :yes :yes :yes)
                                    #(:replay-probe "run-1" "p-rep-smt" :formal-proof-fail :no :yes :yes :yes)
                                    #(:replay-invariants-probe "run-1" "p-rep-inv" :yes :yes :yes))))
       (dict :id "ev-obs-fault-ok"
             :type :observation-recorded
             :payload (dict :kind :vfr/fault-injection-audit
                            :complete? +ax-true+
                            :facts (vec #(:vfr/fault-injection-audit "run-1")
                                    #(:fault-schema-probe "run-1" "p-fsch-unk-kind" :unknown-fault-kind 4 :invalid :invalid-fault-kind)
                                    #(:fault-schema-probe "run-1" "p-fsch-bad-mode" :invalid-mode-fields 4 :invalid :invalid-fault-mode-fields)
                                    #(:fault-schema-probe "run-1" "p-fsch-noop" :noop-detect-fault 4 :invalid :noop-fault-scenario)
                                    #(:fault-schema-probe "run-1" "p-fsch-rec-len" :bad-recovery-length 4 :invalid :invalid-recovery-length)
                                    #(:fault-schema-probe "run-1" "p-fsch-comp-mis" :component-mismatch 4 :invalid :fault-component-mismatch)
                                    #(:fault-schema-probe "run-1" "p-fsch-miss-arch" :missing-arch-for-cov 4 :invalid :missing-architecture)
                                    #(:fault-schema-probe "run-1" "p-fsch-uncov-comp" :uncovered-component 4 :invalid :uncovered-fault-component)
                                    #(:fault-schema-probe "run-1" "p-fsch-miss-kind" :missing-required-kind 4 :invalid :missing-fault-kind)
                                    #(:fault-schema-probe "run-1" "p-fsch-budget" :step-budget-exceeded 4 :invalid :fault-step-budget-exceeded)
                                    #(:fault-eval-probe "run-1" "p-fev-leg-bind" :legacy-model-binding-blocked 4 :invalid :legacy-binding-forbidden :bounded-observation :yes)
                                    #(:fault-eval-probe "run-1" "p-fev-stale-4v5" :stale-4tuple-against-5tuple 3 :defer :stale-contract :bounded-observation :yes)
                                    #(:fault-eval-probe "run-1" "p-fev-no-base" :missing-baseline-no-baseline 3 :defer :missing-fault-runs :bounded-observation :yes)
                                    #(:fault-eval-probe "run-1" "p-fev-base-mis" :baseline-mismatch 2 :deny :baseline-mismatch :bounded-observation :yes)
                                    #(:fault-eval-probe "run-1" "p-fev-survived" :fault-survived 2 :deny :fault-survived :bounded-observation :yes)
                                    #(:fault-eval-probe "run-1" "p-fev-wrong-sym" :wrong-fault-symptom 2 :deny :wrong-fault-symptom :bounded-observation :yes)
                                    #(:fault-eval-probe "run-1" "p-fev-trail-mis" :detect-fault-trailing-mismatch 2 :deny :wrong-fault-symptom :bounded-observation :yes)
                                    #(:fault-eval-probe "run-1" "p-fev-rec-fail" :recovery-failed 2 :deny :recovery-failed :bounded-observation :yes)
                                    #(:fault-eval-probe "run-1" "p-fev-eff-leak" :effect-leak-detected 0 :allow :fault-campaign-verified :bounded-observation :yes)
                                    #(:fault-eval-probe "run-1" "p-fev-tol-ok" :tolerate-fault-verified 0 :allow :fault-campaign-verified :bounded-observation :yes))))
       (dict :id "ev-obs-dsl-ok"
             :type :observation-recorded
             :payload (dict :kind :vfr/dsl-cli-and-html-audit
                            :complete? +ax-true+
                            :facts (vec #(:vfr/dsl-cli-and-html-audit "run-1")
                                    #(:dsl-verb-probe "run-1" "p-verb-defcomponent" :defcomponent :yes :yes)
                                    #(:dsl-verb-probe "run-1" "p-verb-defarchitecture" :defarchitecture :yes :yes)
                                    #(:dsl-verb-probe "run-1" "p-verb-deffault-scenario" :deffault-scenario :yes :yes)
                                    #(:dsl-verb-probe "run-1" "p-verb-deffault-campaign" :deffault-campaign :yes :yes)
                                    #(:dsl-verb-probe "run-1" "p-verb-fault-injection-gate" :fault-injection-gate :yes :yes)
                                    #(:dsl-verb-probe "run-1" "p-verb-visual-fault-gate" :visual-fault-gate :yes :yes)
                                    #(:cli-probe "run-1" "p-cli-eval-deny" :eval-html-deny 2 :yes)
                                    #(:cli-probe "run-1" "p-cli-eval-allow" :eval-html-allow 0 :yes)
                                    #(:cli-probe "run-1" "p-cli-review-all" :review-json-md-html 0 :yes)
                                    #(:cli-probe "run-1" "p-cli-review-lisp" :review-rejects-lisp-symlink 4 :yes)
                                    #(:html-md-probe "run-1" "p-hmd-csp-offline" :csp-and-zero-external-urls :yes :yes)
                                    #(:html-md-probe "run-1" "p-hmd-json-esc" :script-safe-json-escaping :yes :yes)
                                    #(:html-md-probe "run-1" "p-hmd-no-innerhtml" :zero-innerhtml-textcontent-only :yes :yes)
                                    #(:html-md-probe "run-1" "p-hmd-advisory" :advisory-banner-present :yes :yes)
                                    #(:html-md-probe "run-1" "p-hmd-c4-player" :interactive-c4-and-replay-player :yes :yes)
                                    #(:html-md-probe "run-1" "p-hmd-md-c4-code" :md-c4-mermaid-and-code-pointer :yes :yes)
                                    #(:html-md-probe "run-1" "p-hmd-md-faults" :md-fault-injection-bounded-section :yes :yes))))
       (dict :id "ev-obs-compat-ok"
             :type :observation-recorded
             :payload (dict :kind :vfr/compat-and-review-audit
                            :complete? +ax-true+
                            :facts (vec #(:vfr/compat-and-review-audit "run-1")
                                    #(:legacy-suite-probe "run-1" "p-leg-sys-arch" :test-system-architecture :yes :yes)
                                    #(:legacy-suite-probe "run-1" "p-leg-sys-comp" :test-system-completeness :yes :yes)
                                    #(:legacy-suite-probe "run-1" "p-leg-proj-dsl" :test-project-dsl :yes :yes)
                                    #(:legacy-suite-probe "run-1" "p-leg-lisp-dsl" :test-lisp-dsl :yes :yes)
                                    #(:legacy-suite-probe "run-1" "p-leg-def-comp" :test-define-completeness :yes :yes)
                                    #(:review-gate-eval "run-1" "rev-spec0021-carbon" "gemini-4-neon-high" :neon "gemini-4-carbon-high" :carbon :approved))))))
