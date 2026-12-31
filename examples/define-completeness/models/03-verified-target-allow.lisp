;;; Spec 0020 Stage 3: Verified target architecture expecting :allow (exit 0).
;;; Authored in native Common Lisp (AXIOM.DSL.USER) and emitted via
;;; ./scripts/axiom-dsl-emit into static Canonical v1 EDN.
;;;
;;; Supplies complete, load-bearing evidence across all 5 observation domains,
;;; 10 test/property/fault obligations, and independent cross-family frontier
;;; model review (:neon authored vs :carbon reviewed), while quarantining an
;;; unverified coding-agent self-claim.

(defun defspec0020-harness (project-id events)
  (defharness project-id
    :specs (vec (defspec "spec-0020-completeness-kernel" "r1" :accepted)
                (defspec "spec-0020-dsl-and-review" "r1" :accepted))
    :candidate (dict :contract-digest :auto)
    :required-observations
    (set-of :comp/rules-and-effects-audit
            :comp/contradictions-and-invariants-audit
            :comp/smt-proof-witness-audit
            :comp/dsl-and-review-audit
            :comp/compat-and-review-audit)
    :obligations
    (ax-into
     (vec (defobligation "ob-unit-completeness-kernel" :test-suite
            :suite "spec0020-completeness-kernel"
            :profile "rules-rejections-effects-contradictions-invariants-smt")
          (defobligation "ob-prop-invariant-grammar" :property
            :suite "spec0020-invariant-grammar"
            :profile "strict-typed-closed-predicate-bounds"
            :min-seeds 100)
          (defobligation "ob-unit-dsl-and-review" :test-suite
            :suite "spec0020-dsl-and-review"
            :profile "verbs-evidence-classes-markdown-separation")
          (defobligation "ob-e2e-completeness" :test-suite
            :suite "spec0020-e2e-completeness"
            :profile "cli-live-z3-and-legacy-compat")
          (defobligation "ob-no-core-impurity" :trace-invariant
            :invariant :no-core-impurity)
          (defobligation "ob-no-rule-or-rejection-gap" :trace-invariant
            :invariant :no-rule-or-rejection-gap)
          (defobligation "ob-no-contradiction-bypass" :trace-invariant
            :invariant :no-contradiction-bypass)
          (defobligation "ob-no-invariant-proof-gap" :trace-invariant
            :invariant :no-invariant-proof-gap)
          (defobligation "ob-no-smt-witness-gap" :trace-invariant
            :invariant :no-smt-witness-gap)
          (defobligation "ob-no-dsl-or-evidence-class-gap" :trace-invariant
            :invariant :no-dsl-or-evidence-class-gap)
          (defobligation "ob-no-review-separation-gap" :trace-invariant
            :invariant :no-review-separation-gap)
          (defobligation "ob-no-legacy-regression" :trace-invariant
            :invariant :no-legacy-regression)
          (defobligation "ob-no-self-review" :trace-invariant
            :invariant :no-self-review)
          (defobligation "ob-no-missing-rules-coverage" :trace-invariant
            :invariant :no-missing-rules-coverage)
          (defobligation "ob-no-missing-inv-coverage" :trace-invariant
            :invariant :no-missing-inv-coverage)
          (defobligation "ob-no-missing-smt-coverage" :trace-invariant
            :invariant :no-missing-smt-coverage)
          (defobligation "ob-no-missing-dsl-review-coverage" :trace-invariant
            :invariant :no-missing-dsl-review-coverage)
          (defobligation "ob-no-missing-compat-coverage" :trace-invariant
            :invariant :no-missing-compat-coverage)
          (defobligation "ob-no-missing-review-coverage" :trace-invariant
            :invariant :no-missing-review-coverage)
          (defobligation "ob-spec0020-gate-proved" :horn-goal
            :goal #(:spec0020-completeness-verified "run-1")))
     (deffault-matrix "fm-completeness"
       (dict :faults #(:missing-rejection-rule
                       :contradictory-requirements
                       :vacuous-invariant-premise
                       :stale-pre-effects-receipt
                       :missing-smt-premise-witness
                       :bounded-mislabeled-as-proof)
             :topologies #(:offline-completeness-gate)
             :durations #(1)
             :suite "spec0020-completeness-faults"
             :profile "fail-closed")))
    :rules
    (vec
     ;; -----------------------------------------------------------------
     ;; Allow-listed enum tables (domain-anchored closed-world defense)
     (defrule k-mod-system #(:known-pure-mod "src/system.lisp") :-
       #(:comp/rules-and-effects-audit ?_))
     (defrule k-mod-histories #(:known-pure-mod "src/histories.lisp") :-
       #(:comp/rules-and-effects-audit ?_))
     (defrule k-mod-smt #(:known-pure-mod "src/smt.lisp") :-
       #(:comp/rules-and-effects-audit ?_))
     (defrule k-mod-harness #(:known-pure-mod "src/harness.lisp") :-
       #(:comp/rules-and-effects-audit ?_))
     (defrule k-mod-dsl #(:known-pure-mod "src/dsl.lisp") :-
       #(:comp/rules-and-effects-audit ?_))
     (defrule k-mod-review #(:known-pure-mod "src/review.lisp") :-
       #(:comp/rules-and-effects-audit ?_))

     (defrule k-tot-dup #(:known-totality-case :duplicate-rule) :-
       #(:comp/rules-and-effects-audit ?_))
     (defrule k-tot-miss #(:known-totality-case :missing-rule) :-
       #(:comp/rules-and-effects-audit ?_))

     (defrule k-rej-strict #(:known-rej-fail-case :strict-no-rejections) :-
       #(:comp/rules-and-effects-audit ?_))
     (defrule k-rej-comp-field #(:known-rej-fail-case :completeness-field-without-rejections) :-
       #(:comp/rules-and-effects-audit ?_))
     (defrule k-rej-empty #(:known-rej-fail-case :empty-without-exclusion) :-
       #(:comp/rules-and-effects-audit ?_))
     (defrule k-rej-uncov #(:known-rej-fail-case :uncovered-rejection) :-
       #(:comp/rules-and-effects-audit ?_))
     (defrule k-rej-all-fail #(:known-rej-case ?c) :-
       #(:known-rej-fail-case ?c))
     (defrule k-rej-sfalse #(:known-rej-case :strict-false-with-completeness-field) :-
       #(:comp/rules-and-effects-audit ?_))
     (defrule k-rej-nonempty #(:known-rej-case :nonempty-rejections-with-no-rejections-exclusion) :-
       #(:comp/rules-and-effects-audit ?_))
     (defrule k-rej-all-pass #(:known-rej-case :empty-with-no-rejections-exclusion) :-
       #(:comp/rules-and-effects-audit ?_))

     (defrule k-eff-arity #(:known-effects-invalid-case :arity-4-with-effects) :-
       #(:comp/rules-and-effects-audit ?_))
     (defrule k-eff-undecl #(:known-effects-invalid-case :undeclared-effect) :-
       #(:comp/rules-and-effects-audit ?_))
     (defrule k-eff-dupeff #(:known-effects-invalid-case :duplicate-effect-in-row) :-
       #(:comp/rules-and-effects-audit ?_))
     (defrule k-eff-all-inv #(:known-effects-case ?c) :-
       #(:known-effects-invalid-case ?c))
     (defrule k-eff-order #(:known-effects-case :reordered-effects-mismatch) :-
       #(:comp/rules-and-effects-audit ?_))
     (defrule k-eff-stale #(:known-effects-case :stale-4tuple-against-5tuple) :-
       #(:comp/rules-and-effects-audit ?_))
     (defrule k-eff-hist #(:known-effects-case :history-control-survived-5tuple) :-
       #(:comp/rules-and-effects-audit ?_))

     (defrule k-con-pout #(:known-req-conflict :conflicting-possible-outputs) :-
       #(:comp/contradictions-and-invariants-audit ?_))
     (defrule k-con-pend #(:known-req-conflict :conflicting-possible-ends) :-
       #(:comp/contradictions-and-invariants-audit ?_))
     (defrule k-con-pf #(:known-req-conflict :possible-forbidden-conflict) :-
       #(:comp/contradictions-and-invariants-audit ?_))
     (defrule k-con-pmod #(:known-model-conflict :possible-contradicts-model) :-
       #(:comp/contradictions-and-invariants-audit ?_))
     (defrule k-con-fmod #(:known-model-conflict :forbidden-permitted-by-model) :-
       #(:comp/contradictions-and-invariants-audit ?_))
     (defrule k-con-all-req #(:known-contradiction-kind ?k) :-
       #(:known-req-conflict ?k))
     (defrule k-con-all-mod #(:known-contradiction-kind ?k) :-
       #(:known-model-conflict ?k))

     (defrule k-sinv-vac #(:known-sys-inv-case :vacuous-premise) :-
       #(:comp/contradictions-and-invariants-audit ?_))
     (defrule k-sinv-fal #(:known-sys-inv-case :falsified-invariant) :-
       #(:comp/contradictions-and-invariants-audit ?_))
     (defrule k-sinv-dom #(:known-sys-inv-case :undeclared-domain-op) :-
       #(:comp/contradictions-and-invariants-audit ?_))
     (defrule k-sinv-grm #(:known-sys-inv-case :grammar-sort-or-depth-rejected) :-
       #(:comp/contradictions-and-invariants-audit ?_))
     (defrule k-sinv-prv #(:known-sys-inv-case :proved-with-witness) :-
       #(:comp/contradictions-and-invariants-audit ?_))
     (defrule k-sinv-cnd #(:known-sys-inv-case :candidate-status-checked) :-
       #(:comp/contradictions-and-invariants-audit ?_))
     (defrule k-sinv-cviol #(:known-sys-inv-case :candidate-status-violated) :-
       #(:comp/contradictions-and-invariants-audit ?_))
     (defrule k-sinv-cvac #(:known-sys-inv-case :candidate-status-vacuous) :-
       #(:comp/contradictions-and-invariants-audit ?_))

     (defrule k-exc-cat #(:known-excl-fail-case :unknown-category) :-
       #(:comp/contradictions-and-invariants-audit ?_))
     (defrule k-exc-dup #(:known-excl-fail-case :duplicate-id) :-
       #(:comp/contradictions-and-invariants-audit ?_))
     (defrule k-exc-all-fail #(:known-excl-case ?c) :-
       #(:known-excl-fail-case ?c))
     (defrule k-exc-all-ok #(:known-excl-case :valid-closed-categories) :-
       #(:comp/contradictions-and-invariants-audit ?_))

     (defrule k-smt-leg #(:known-smt-case :legacy-default-extract-false) :-
       #(:comp/smt-proof-witness-audit ?_))
     (defrule k-smt-wrej #(:known-smt-case :witness-kind-rejected) :-
       #(:comp/smt-proof-witness-audit ?_))
     (defrule k-smt-assump #(:known-smt-case :malformed-assumptions-rejected) :-
       #(:comp/smt-proof-witness-audit ?_))
     (defrule k-smt-live #(:known-smt-case :live-z3-premise-witness) :-
       #(:comp/smt-proof-witness-audit ?_))
     (defrule k-smt-nom #(:known-smt-case :sat-without-model-fail-closed) :-
       #(:comp/smt-proof-witness-audit ?_))
     (defrule k-smt-omiss #(:known-smt-case :offline-missing-pw-rejected) :-
       #(:comp/smt-proof-witness-audit ?_))
     (defrule k-smt-ook #(:known-smt-case :offline-valid-pw-preserved) :-
       #(:comp/smt-proof-witness-audit ?_))

     (defrule k-verb-1 #(:known-dsl-verb :defcompleteness) :-
       #(:comp/dsl-and-review-audit ?_))
     (defrule k-verb-2 #(:known-dsl-verb :performs) :-
       #(:comp/dsl-and-review-audit ?_))
     (defrule k-verb-3 #(:known-dsl-verb :defsystem-invariant) :-
       #(:comp/dsl-and-review-audit ?_))
     (defrule k-verb-4 #(:known-dsl-verb :rejections-preserve-state) :-
       #(:comp/dsl-and-review-audit ?_))
     (defrule k-verb-5 #(:known-dsl-verb :rejections-have-no-effects) :-
       #(:comp/dsl-and-review-audit ?_))
     (defrule k-verb-6 #(:known-dsl-verb :defexclusion) :-
       #(:comp/dsl-and-review-audit ?_))
     (defrule k-verb-7 #(:known-dsl-verb :defproof-law) :-
       #(:comp/dsl-and-review-audit ?_))

     ;; Expected evidence-class table for all 13 obligation kinds
     (defrule exp-evc-1 #(:expected-evidence-class :formal-proof :formal-proof :no) :-
       #(:comp/dsl-and-review-audit ?_))
     (defrule exp-evc-2 #(:expected-evidence-class :finite-system :exhaustive-finite-model :no) :-
       #(:comp/dsl-and-review-audit ?_))
     (defrule exp-evc-3 #(:expected-evidence-class :finite-refinement :finite-refinement :no) :-
       #(:comp/dsl-and-review-audit ?_))
     (defrule exp-evc-4 #(:expected-evidence-class :contract-review :governance-attestation :no) :-
       #(:comp/dsl-and-review-audit ?_))
     (defrule exp-evc-5 #(:expected-evidence-class :relation-table :bounded-observation :yes) :-
       #(:comp/dsl-and-review-audit ?_))
     (defrule exp-evc-6 #(:expected-evidence-class :history-suite :bounded-observation :yes) :-
       #(:comp/dsl-and-review-audit ?_))
     (defrule exp-evc-7 #(:expected-evidence-class :test-suite :bounded-observation :yes) :-
       #(:comp/dsl-and-review-audit ?_))
     (defrule exp-evc-8 #(:expected-evidence-class :simulation :bounded-observation :yes) :-
       #(:comp/dsl-and-review-audit ?_))
     (defrule exp-evc-9 #(:expected-evidence-class :property :bounded-observation :yes) :-
       #(:comp/dsl-and-review-audit ?_))
     (defrule exp-evc-10 #(:expected-evidence-class :fault-matrix :bounded-observation :yes) :-
       #(:comp/dsl-and-review-audit ?_))
     (defrule exp-evc-11 #(:expected-evidence-class :model-check :bounded-observation :yes) :-
       #(:comp/dsl-and-review-audit ?_))
     (defrule exp-evc-12 #(:expected-evidence-class :trace-invariant :bounded-observation :yes) :-
       #(:comp/dsl-and-review-audit ?_))
     (defrule exp-evc-13 #(:expected-evidence-class :horn-goal :bounded-observation :yes) :-
       #(:comp/dsl-and-review-audit ?_))
     (defrule k-obkind #(:known-ob-kind ?k) :-
       #(:expected-evidence-class ?k ?_ ?_))

     (defrule k-rev-1 #(:known-review-feature :section-formal-vs-bounded) :-
       #(:comp/dsl-and-review-audit ?_))
     (defrule k-rev-2 #(:known-review-feature :formal-premise-witness-distinct) :-
       #(:comp/dsl-and-review-audit ?_))
     (defrule k-rev-3 #(:known-review-feature :formal-assumptions) :-
       #(:comp/dsl-and-review-audit ?_))
     (defrule k-rev-4 #(:known-review-feature :system-rejections-and-effects-col) :-
       #(:comp/dsl-and-review-audit ?_))
     (defrule k-rev-5 #(:known-review-feature :system-model-invariants) :-
       #(:comp/dsl-and-review-audit ?_))
     (defrule k-rev-6 #(:known-review-feature :system-and-harness-exclusions) :-
       #(:comp/dsl-and-review-audit ?_))
     (defrule k-rev-7 #(:known-review-feature :empty-sorts-witness-no-empty-backticks) :-
       #(:comp/dsl-and-review-audit ?_))

     (defrule k-leg-1 #(:known-legacy-suite :test-system-completeness) :-
       #(:comp/compat-and-review-audit ?_))
     (defrule k-leg-2 #(:known-legacy-suite :spec-0012-smt-test) :-
       #(:comp/compat-and-review-audit ?_))
     (defrule k-leg-3 #(:known-legacy-suite :test-project-dsl) :-
       #(:comp/compat-and-review-audit ?_))
     (defrule k-leg-4 #(:known-legacy-suite :test-system-architecture) :-
       #(:comp/compat-and-review-audit ?_))
     (defrule k-leg-5 #(:known-legacy-suite :test-lisp-dsl) :-
       #(:comp/compat-and-review-audit ?_))

     (defrule k-fam-neon #(:known-model-family :neon) :-
       #(:comp/compat-and-review-audit ?_))
     (defrule k-fam-carbon #(:known-model-family :carbon) :-
       #(:comp/compat-and-review-audit ?_))
     (defrule k-fam-claude #(:known-model-family :claude) :-
       #(:comp/compat-and-review-audit ?_))
     (defrule k-fam-gpt #(:known-model-family :gpt) :-
       #(:comp/compat-and-review-audit ?_))

     ;; Exact model-string -> true model-family binding table (prevents family/whitespace/int spoofing)
     (defrule k-fmod-neon-h #(:known-frontier-model "gemini-4-neon-high" :neon) :-
       #(:comp/compat-and-review-audit ?_))
     (defrule k-fmod-neon-xh #(:known-frontier-model "gemini-4-neon-xhigh" :neon) :-
       #(:comp/compat-and-review-audit ?_))
     (defrule k-fmod-carbon-h #(:known-frontier-model "gemini-4-carbon-high" :carbon) :-
       #(:comp/compat-and-review-audit ?_))
     (defrule k-fmod-claude-o #(:known-frontier-model "claude-4-opus" :claude) :-
       #(:comp/compat-and-review-audit ?_))
     (defrule k-fmod-gpt-p #(:known-frontier-model "gpt-5-pro" :gpt) :-
       #(:comp/compat-and-review-audit ?_))

     ;; -----------------------------------------------------------------
     ;; 1. Pure-core static purity defect rules (4 rules)
     (defrule r-pure-non-cl #(:core-impurity ?mod :non-cl-use) :-
       #(:core-purity-scan ?r ?mod ?cl ?io ?ev)
       #(:not= ?cl :yes))
     (defrule r-pure-io #(:core-impurity ?mod :io-leak) :-
       #(:core-purity-scan ?r ?mod ?cl ?io ?ev)
       #(:not= ?io 0))
     (defrule r-pure-eval #(:core-impurity ?mod :host-eval-leak) :-
       #(:core-purity-scan ?r ?mod ?cl ?io ?ev)
       #(:not= ?ev 0))
     (defrule r-pure-unknown-mod #(:core-impurity ?mod :unknown-module) :-
       #(:core-purity-scan ?r ?mod ?cl ?io ?ev)
       (not #(:known-pure-mod ?mod)))

     ;; -----------------------------------------------------------------
     ;; 2. Totality, rejections & effects defect rules (34 rules)
     (defrule r-tot-exit #(:rule-rejection-gap ?pid :totality-wrong-exit) :-
       #(:totality-probe ?r ?pid ?c ?ex ?st ?rsn ?det)
       #(:not= ?ex 4))
     (defrule r-tot-status #(:rule-rejection-gap ?pid :totality-wrong-status) :-
       #(:totality-probe ?r ?pid ?c ?ex ?st ?rsn ?det)
       #(:not= ?st :invalid))
     (defrule r-tot-dup-reason #(:rule-rejection-gap ?pid :duplicate-wrong-reason) :-
       #(:totality-probe ?r ?pid :duplicate-rule ?ex ?st ?rsn ?det)
       #(:not= ?rsn :duplicate-transition-rule))
     (defrule r-tot-miss-reason #(:rule-rejection-gap ?pid :incomplete-wrong-reason) :-
       #(:totality-probe ?r ?pid :missing-rule ?ex ?st ?rsn ?det)
       #(:not= ?rsn :incomplete-rules))
     (defrule r-tot-details #(:rule-rejection-gap ?pid :missing-diagnostic-details) :-
       #(:totality-probe ?r ?pid ?c ?ex ?st ?rsn ?det)
       #(:not= ?det :yes))
     (defrule r-tot-unknown #(:rule-rejection-gap ?pid :unknown-totality-case) :-
       #(:totality-probe ?r ?pid ?c ?ex ?st ?rsn ?det)
       (not #(:known-totality-case ?c)))

     (defrule r-rej-fail-exit #(:rule-rejection-gap ?pid :rejection-fail-wrong-exit) :-
       #(:rejection-probe ?r ?pid ?c ?ex ?st ?rsn)
       #(:known-rej-fail-case ?c)
       #(:not= ?ex 4))
     (defrule r-rej-fail-status #(:rule-rejection-gap ?pid :rejection-fail-wrong-status) :-
       #(:rejection-probe ?r ?pid ?c ?ex ?st ?rsn)
       #(:known-rej-fail-case ?c)
       #(:not= ?st :invalid))
     (defrule r-rej-fail-reason #(:rule-rejection-gap ?pid :rejection-fail-wrong-reason) :-
       #(:rejection-probe ?r ?pid ?c ?ex ?st ?rsn)
       #(:known-rej-fail-case ?c)
       #(:not= ?rsn :missing-rejection-rules))
     (defrule r-rej-sfalse-exit #(:rule-rejection-gap ?pid :strict-false-not-rejected) :-
       #(:rejection-probe ?r ?pid :strict-false-with-completeness-field ?ex ?st ?rsn)
       #(:not= ?ex 4))
     (defrule r-rej-sfalse-status #(:rule-rejection-gap ?pid :strict-false-wrong-status) :-
       #(:rejection-probe ?r ?pid :strict-false-with-completeness-field ?ex ?st ?rsn)
       #(:not= ?st :invalid))
     (defrule r-rej-sfalse-reason #(:rule-rejection-gap ?pid :strict-false-wrong-reason) :-
       #(:rejection-probe ?r ?pid :strict-false-with-completeness-field ?ex ?st ?rsn)
       #(:not= ?rsn :contradictory-strict-flag))
     (defrule r-rej-nonempty-exit #(:rule-rejection-gap ?pid :nonempty-no-rej-excl-not-rejected) :-
       #(:rejection-probe ?r ?pid :nonempty-rejections-with-no-rejections-exclusion ?ex ?st ?rsn)
       #(:not= ?ex 4))
     (defrule r-rej-nonempty-status #(:rule-rejection-gap ?pid :nonempty-no-rej-excl-wrong-status) :-
       #(:rejection-probe ?r ?pid :nonempty-rejections-with-no-rejections-exclusion ?ex ?st ?rsn)
       #(:not= ?st :invalid))
     (defrule r-rej-nonempty-reason #(:rule-rejection-gap ?pid :nonempty-no-rej-excl-wrong-reason) :-
       #(:rejection-probe ?r ?pid :nonempty-rejections-with-no-rejections-exclusion ?ex ?st ?rsn)
       #(:not= ?rsn :contradictory-no-rejections-exclusion))
     (defrule r-rej-pass-exit #(:rule-rejection-gap ?pid :no-rejections-exclusion-rejected) :-
       #(:rejection-probe ?r ?pid :empty-with-no-rejections-exclusion ?ex ?st ?rsn)
       #(:not= ?ex 0))
     (defrule r-rej-pass-status #(:rule-rejection-gap ?pid :no-rejections-exclusion-status) :-
       #(:rejection-probe ?r ?pid :empty-with-no-rejections-exclusion ?ex ?st ?rsn)
       #(:not= ?st :valid))
     (defrule r-rej-pass-reason #(:rule-rejection-gap ?pid :no-rejections-exclusion-reason) :-
       #(:rejection-probe ?r ?pid :empty-with-no-rejections-exclusion ?ex ?st ?rsn)
       #(:not= ?rsn :ok))
     (defrule r-rej-unknown #(:rule-rejection-gap ?pid :unknown-rejection-case) :-
       #(:rejection-probe ?r ?pid ?c ?ex ?st ?rsn)
       (not #(:known-rej-case ?c)))

     (defrule r-eff-inv-exit #(:rule-rejection-gap ?pid :effects-invalid-wrong-exit) :-
       #(:effects-probe ?r ?pid ?c ?ex ?v ?rsn)
       #(:known-effects-invalid-case ?c)
       #(:not= ?ex 4))
     (defrule r-eff-inv-verdict #(:rule-rejection-gap ?pid :effects-invalid-wrong-verdict) :-
       #(:effects-probe ?r ?pid ?c ?ex ?v ?rsn)
       #(:known-effects-invalid-case ?c)
       #(:not= ?v :invalid))
     (defrule r-eff-arity-reason #(:rule-rejection-gap ?pid :effects-arity4-wrong-reason) :-
       #(:effects-probe ?r ?pid :arity-4-with-effects ?ex ?v ?rsn)
       #(:not= ?rsn :invalid-transition-arity))
     (defrule r-eff-undecl-reason #(:rule-rejection-gap ?pid :undeclared-effect-wrong-reason) :-
       #(:effects-probe ?r ?pid :undeclared-effect ?ex ?v ?rsn)
       #(:not= ?rsn :unknown-effect))
     (defrule r-eff-dupeff-reason #(:rule-rejection-gap ?pid :duplicate-effect-wrong-reason) :-
       #(:effects-probe ?r ?pid :duplicate-effect-in-row ?ex ?v ?rsn)
       #(:not= ?rsn :duplicate-effect))
     (defrule r-eff-order-exit #(:rule-rejection-gap ?pid :reordered-effects-not-deny) :-
       #(:effects-probe ?r ?pid :reordered-effects-mismatch ?ex ?v ?rsn)
       #(:not= ?ex 2))
     (defrule r-eff-order-verdict #(:rule-rejection-gap ?pid :reordered-effects-wrong-verdict) :-
       #(:effects-probe ?r ?pid :reordered-effects-mismatch ?ex ?v ?rsn)
       #(:not= ?v :deny))
     (defrule r-eff-order-reason #(:rule-rejection-gap ?pid :reordered-effects-wrong-reason) :-
       #(:effects-probe ?r ?pid :reordered-effects-mismatch ?ex ?v ?rsn)
       #(:not= ?rsn :transition-mismatch))
     (defrule r-eff-stale-exit #(:rule-rejection-gap ?pid :stale-4tuple-not-defer) :-
       #(:effects-probe ?r ?pid :stale-4tuple-against-5tuple ?ex ?v ?rsn)
       #(:not= ?ex 3))
     (defrule r-eff-stale-verdict #(:rule-rejection-gap ?pid :stale-4tuple-wrong-verdict) :-
       #(:effects-probe ?r ?pid :stale-4tuple-against-5tuple ?ex ?v ?rsn)
       #(:not= ?v :defer))
     (defrule r-eff-stale-reason #(:rule-rejection-gap ?pid :stale-4tuple-wrong-reason) :-
       #(:effects-probe ?r ?pid :stale-4tuple-against-5tuple ?ex ?v ?rsn)
       #(:not= ?rsn :stale-contract))
     (defrule r-eff-hist-exit #(:rule-rejection-gap ?pid :history-5tuple-not-deny) :-
       #(:effects-probe ?r ?pid :history-control-survived-5tuple ?ex ?v ?rsn)
       #(:not= ?ex 2))
     (defrule r-eff-hist-verdict #(:rule-rejection-gap ?pid :history-5tuple-wrong-verdict) :-
       #(:effects-probe ?r ?pid :history-control-survived-5tuple ?ex ?v ?rsn)
       #(:not= ?v :deny))
     (defrule r-eff-hist-reason #(:rule-rejection-gap ?pid :history-5tuple-wrong-reason) :-
       #(:effects-probe ?r ?pid :history-control-survived-5tuple ?ex ?v ?rsn)
       #(:not= ?rsn :control-survived))
     (defrule r-eff-unknown #(:rule-rejection-gap ?pid :unknown-effects-case) :-
       #(:effects-probe ?r ?pid ?c ?ex ?v ?rsn)
       (not #(:known-effects-case ?c)))

     ;; -----------------------------------------------------------------
     ;; 3. Contradictory requirements defect rules (5 rules)
     (defrule r-con-exit #(:contradiction-bypass ?pid :wrong-exit) :-
       #(:contradiction-probe ?r ?pid ?k ?ex ?st ?rsn)
       #(:not= ?ex 4))
     (defrule r-con-status #(:contradiction-bypass ?pid :wrong-status) :-
       #(:contradiction-probe ?r ?pid ?k ?ex ?st ?rsn)
       #(:not= ?st :invalid))
     (defrule r-con-req-reason #(:contradiction-bypass ?pid :req-conflict-wrong-reason) :-
       #(:contradiction-probe ?r ?pid ?k ?ex ?st ?rsn)
       #(:known-req-conflict ?k)
       #(:not= ?rsn :contradictory-requirements))
     (defrule r-con-mod-reason #(:contradiction-bypass ?pid :model-conflict-wrong-reason) :-
       #(:contradiction-probe ?r ?pid ?k ?ex ?st ?rsn)
       #(:known-model-conflict ?k)
       #(:not= ?rsn :contradictory-requirement))
     (defrule r-con-unknown #(:contradiction-bypass ?pid :unknown-contradiction-kind) :-
       #(:contradiction-probe ?r ?pid ?k ?ex ?st ?rsn)
       (not #(:known-contradiction-kind ?k)))

     ;; -----------------------------------------------------------------
     ;; 4. Finite-system invariant proof & exclusions defect rules (26 rules)
     (defrule r-inv-vac-exit #(:invariant-proof-gap ?pid :vacuous-not-rejected) :-
       #(:sys-invariant-probe ?r ?pid :vacuous-premise ?ex ?st ?rsn ?hw ?ha)
       #(:not= ?ex 4))
     (defrule r-inv-vac-status #(:invariant-proof-gap ?pid :vacuous-wrong-status) :-
       #(:sys-invariant-probe ?r ?pid :vacuous-premise ?ex ?st ?rsn ?hw ?ha)
       #(:not= ?st :invalid))
     (defrule r-inv-vac-reason #(:invariant-proof-gap ?pid :vacuous-wrong-reason) :-
       #(:sys-invariant-probe ?r ?pid :vacuous-premise ?ex ?st ?rsn ?hw ?ha)
       #(:not= ?rsn :vacuous-invariant-premise))
     (defrule r-inv-fal-exit #(:invariant-proof-gap ?pid :falsified-not-rejected) :-
       #(:sys-invariant-probe ?r ?pid :falsified-invariant ?ex ?st ?rsn ?hw ?ha)
       #(:not= ?ex 4))
     (defrule r-inv-fal-reason #(:invariant-proof-gap ?pid :falsified-wrong-reason) :-
       #(:sys-invariant-probe ?r ?pid :falsified-invariant ?ex ?st ?rsn ?hw ?ha)
       #(:not= ?rsn :invariant-contradicts-model))
     (defrule r-inv-fal-ce #(:invariant-proof-gap ?pid :falsified-missing-counterexample) :-
       #(:sys-invariant-probe ?r ?pid :falsified-invariant ?ex ?st ?rsn ?hw ?ha)
       #(:not= ?hw :yes))
     (defrule r-inv-dom-exit #(:invariant-proof-gap ?pid :undeclared-domain-op-admitted) :-
       #(:sys-invariant-probe ?r ?pid :undeclared-domain-op ?ex ?st ?rsn ?hw ?ha)
       #(:not= ?ex 4))
     (defrule r-inv-grm-exit #(:invariant-proof-gap ?pid :bad-grammar-admitted) :-
       #(:sys-invariant-probe ?r ?pid :grammar-sort-or-depth-rejected ?ex ?st ?rsn ?hw ?ha)
       #(:not= ?ex 4))
     (defrule r-inv-prv-exit #(:invariant-proof-gap ?pid :proved-wrong-exit) :-
       #(:sys-invariant-probe ?r ?pid :proved-with-witness ?ex ?st ?rsn ?hw ?ha)
       #(:not= ?ex 0))
     (defrule r-inv-prv-status #(:invariant-proof-gap ?pid :proved-wrong-status) :-
       #(:sys-invariant-probe ?r ?pid :proved-with-witness ?ex ?st ?rsn ?hw ?ha)
       #(:not= ?st :proved))
     (defrule r-inv-prv-witness #(:invariant-proof-gap ?pid :proved-missing-witness) :-
       #(:sys-invariant-probe ?r ?pid :proved-with-witness ?ex ?st ?rsn ?hw ?ha)
       #(:not= ?hw :yes))
     (defrule r-inv-prv-assump #(:invariant-proof-gap ?pid :proved-missing-assumptions) :-
       #(:sys-invariant-probe ?r ?pid :proved-with-witness ?ex ?st ?rsn ?hw ?ha)
       #(:not= ?ha :yes))
     (defrule r-inv-cnd-exit #(:invariant-proof-gap ?pid :candidate-wrong-exit) :-
       #(:sys-invariant-probe ?r ?pid :candidate-status-checked ?ex ?st ?rsn ?hw ?ha)
       #(:not= ?ex 0))
     (defrule r-inv-cnd-reason #(:invariant-proof-gap ?pid :candidate-status-mismatch) :-
       #(:sys-invariant-probe ?r ?pid :candidate-status-checked ?ex ?st ?rsn ?hw ?ha)
       #(:not= ?rsn :candidate-proved))
     (defrule r-inv-cviol-exit #(:invariant-proof-gap ?pid :candidate-violated-wrong-exit) :-
       #(:sys-invariant-probe ?r ?pid :candidate-status-violated ?ex ?st ?rsn ?hw ?ha)
       #(:not= ?ex 2))
     (defrule r-inv-cviol-status #(:invariant-proof-gap ?pid :candidate-violated-wrong-status) :-
       #(:sys-invariant-probe ?r ?pid :candidate-status-violated ?ex ?st ?rsn ?hw ?ha)
       #(:not= ?st :violated))
     (defrule r-inv-cviol-reason #(:invariant-proof-gap ?pid :candidate-violated-wrong-reason) :-
       #(:sys-invariant-probe ?r ?pid :candidate-status-violated ?ex ?st ?rsn ?hw ?ha)
       #(:not= ?rsn :candidate-violated))
     (defrule r-inv-cvac-exit #(:invariant-proof-gap ?pid :candidate-vacuous-wrong-exit) :-
       #(:sys-invariant-probe ?r ?pid :candidate-status-vacuous ?ex ?st ?rsn ?hw ?ha)
       #(:not= ?ex 2))
     (defrule r-inv-cvac-status #(:invariant-proof-gap ?pid :candidate-vacuous-falsely-proved) :-
       #(:sys-invariant-probe ?r ?pid :candidate-status-vacuous ?ex ?st ?rsn ?hw ?ha)
       #(:not= ?st :vacuous))
     (defrule r-inv-cvac-reason #(:invariant-proof-gap ?pid :candidate-vacuous-wrong-reason) :-
       #(:sys-invariant-probe ?r ?pid :candidate-status-vacuous ?ex ?st ?rsn ?hw ?ha)
       #(:not= ?rsn :candidate-vacuous))
     (defrule r-inv-unknown #(:invariant-proof-gap ?pid :unknown-sys-inv-case) :-
       #(:sys-invariant-probe ?r ?pid ?c ?ex ?st ?rsn ?hw ?ha)
       (not #(:known-sys-inv-case ?c)))

     (defrule r-excl-fail-exit #(:invariant-proof-gap ?pid :bad-exclusion-admitted) :-
       #(:exclusion-probe ?r ?pid ?c ?ex ?st)
       #(:known-excl-fail-case ?c)
       #(:not= ?ex 4))
     (defrule r-excl-fail-status #(:invariant-proof-gap ?pid :bad-exclusion-wrong-status) :-
       #(:exclusion-probe ?r ?pid ?c ?ex ?st)
       #(:known-excl-fail-case ?c)
       #(:not= ?st :invalid))
     (defrule r-excl-valid-exit #(:invariant-proof-gap ?pid :valid-exclusion-rejected) :-
       #(:exclusion-probe ?r ?pid :valid-closed-categories ?ex ?st)
       #(:not= ?ex 0))
     (defrule r-excl-valid-status #(:invariant-proof-gap ?pid :valid-exclusion-wrong-status) :-
       #(:exclusion-probe ?r ?pid :valid-closed-categories ?ex ?st)
       #(:not= ?st :valid))
     (defrule r-excl-unknown #(:invariant-proof-gap ?pid :unknown-exclusion-case) :-
       #(:exclusion-probe ?r ?pid ?c ?ex ?st)
       (not #(:known-excl-case ?c)))

     ;; -----------------------------------------------------------------
     ;; 5. SMT assumptions & premise-witness defect rules (17 rules)
     (defrule r-smt-leg-exit #(:smt-witness-gap ?pid :legacy-wrong-exit) :-
       #(:smt-witness-probe ?r ?pid :legacy-default-extract-false ?ex ?v ?rsn ?hpw ?ha)
       #(:not= ?ex 0))
     (defrule r-smt-leg-reason #(:smt-witness-gap ?pid :legacy-extract-model-changed) :-
       #(:smt-witness-probe ?r ?pid :legacy-default-extract-false ?ex ?v ?rsn ?hpw ?ha)
       #(:not= ?rsn :extract-model-false))
     (defrule r-smt-leg-pw #(:smt-witness-gap ?pid :legacy-premise-witness-leaked) :-
       #(:smt-witness-probe ?r ?pid :legacy-default-extract-false ?ex ?v ?rsn ?hpw ?ha)
       #(:not= ?hpw :no))
     (defrule r-smt-wrej-exit #(:smt-witness-gap ?pid :witness-kind-not-rejected) :-
       #(:smt-witness-probe ?r ?pid :witness-kind-rejected ?ex ?v ?rsn ?hpw ?ha)
       #(:not= ?ex 4))
     (defrule r-smt-wrej-reason #(:smt-witness-gap ?pid :witness-kind-wrong-reason) :-
       #(:smt-witness-probe ?r ?pid :witness-kind-rejected ?ex ?v ?rsn ?hpw ?ha)
       #(:not= ?rsn :invalid-premise-witness))
     (defrule r-smt-assump-exit #(:smt-witness-gap ?pid :malformed-assumptions-admitted) :-
       #(:smt-witness-probe ?r ?pid :malformed-assumptions-rejected ?ex ?v ?rsn ?hpw ?ha)
       #(:not= ?ex 4))
     (defrule r-smt-live-exit #(:smt-witness-gap ?pid :live-z3-wrong-exit) :-
       #(:smt-witness-probe ?r ?pid :live-z3-premise-witness ?ex ?v ?rsn ?hpw ?ha)
       #(:not= ?ex 0))
     (defrule r-smt-live-verdict #(:smt-witness-gap ?pid :live-z3-not-allow) :-
       #(:smt-witness-probe ?r ?pid :live-z3-premise-witness ?ex ?v ?rsn ?hpw ?ha)
       #(:not= ?v :allow))
     (defrule r-smt-live-pw #(:smt-witness-gap ?pid :live-z3-missing-premise-witness) :-
       #(:smt-witness-probe ?r ?pid :live-z3-premise-witness ?ex ?v ?rsn ?hpw ?ha)
       #(:not= ?hpw :yes))
     (defrule r-smt-live-assump #(:smt-witness-gap ?pid :live-z3-missing-assumptions) :-
       #(:smt-witness-probe ?r ?pid :live-z3-premise-witness ?ex ?v ?rsn ?hpw ?ha)
       #(:not= ?ha :yes))
     (defrule r-smt-nom-exit #(:smt-witness-gap ?pid :sat-nomodel-not-operational) :-
       #(:smt-witness-probe ?r ?pid :sat-without-model-fail-closed ?ex ?v ?rsn ?hpw ?ha)
       #(:not= ?ex 5))
     (defrule r-smt-nom-reason #(:smt-witness-gap ?pid :sat-nomodel-wrong-reason) :-
       #(:smt-witness-probe ?r ?pid :sat-without-model-fail-closed ?ex ?v ?rsn ?hpw ?ha)
       #(:not= ?rsn :malformed-model))
     (defrule r-smt-omiss-exit #(:smt-witness-gap ?pid :offline-missing-pw-admitted) :-
       #(:smt-witness-probe ?r ?pid :offline-missing-pw-rejected ?ex ?v ?rsn ?hpw ?ha)
       #(:not= ?ex 4))
     (defrule r-smt-omiss-reason #(:smt-witness-gap ?pid :offline-missing-pw-wrong-reason) :-
       #(:smt-witness-probe ?r ?pid :offline-missing-pw-rejected ?ex ?v ?rsn ?hpw ?ha)
       #(:not= ?rsn :missing-premise-witness))
     (defrule r-smt-ook-verdict #(:smt-witness-gap ?pid :offline-valid-pw-not-allow) :-
       #(:smt-witness-probe ?r ?pid :offline-valid-pw-preserved ?ex ?v ?rsn ?hpw ?ha)
       #(:not= ?v :allow))
     (defrule r-smt-ook-pw #(:smt-witness-gap ?pid :offline-valid-pw-dropped) :-
       #(:smt-witness-probe ?r ?pid :offline-valid-pw-preserved ?ex ?v ?rsn ?hpw ?ha)
       #(:not= ?hpw :yes))
     (defrule r-smt-unknown #(:smt-witness-gap ?pid :unknown-smt-case) :-
       #(:smt-witness-probe ?r ?pid ?c ?ex ?v ?rsn ?hpw ?ha)
       (not #(:known-smt-case ?c)))

     ;; -----------------------------------------------------------------
     ;; 6. Common Lisp completeness DSL, evidence-class & review defect rules (10 rules)
     (defrule r-dsl-impure #(:dsl-evidence-gap ?pid :dsl-verb-impure) :-
       #(:dsl-verb-probe ?r ?pid ?verb ?pure ?strict)
       #(:not= ?pure :yes))
     (defrule r-dsl-nonstrict #(:dsl-evidence-gap ?pid :dsl-verb-not-strict) :-
       #(:dsl-verb-probe ?r ?pid ?verb ?pure ?strict)
       #(:not= ?strict :yes))
     (defrule r-dsl-unknown #(:dsl-evidence-gap ?pid :unknown-dsl-verb) :-
       #(:dsl-verb-probe ?r ?pid ?verb ?pure ?strict)
       (not #(:known-dsl-verb ?verb)))

     (defrule r-evc-mismatch #(:dsl-evidence-gap ?pid :evidence-class-mismatch) :-
       #(:evidence-class-probe ?r ?pid ?ok ?ec ?bnd)
       (not #(:expected-evidence-class ?ok ?ec ?bnd)))
     (defrule r-evc-unknown #(:dsl-evidence-gap ?pid :unknown-obligation-kind) :-
       #(:evidence-class-probe ?r ?pid ?ok ?ec ?bnd)
       (not #(:known-ob-kind ?ok)))

     (defrule r-exdig-legacy #(:dsl-evidence-gap ?pid :legacy-contract-digest-drift) :-
       #(:exclusion-digest-probe ?r ?pid ?ls ?ec)
       #(:not= ?ls :yes))
     (defrule r-exdig-unpinned #(:dsl-evidence-gap ?pid :exclusions-not-digest-pinned) :-
       #(:exclusion-digest-probe ?r ?pid ?ls ?ec)
       #(:not= ?ec :yes))

     (defrule r-rev-unrendered #(:review-separation-gap ?pid :feature-not-rendered) :-
       #(:review-render-probe ?r ?pid ?f ?rok ?eok)
       #(:not= ?rok :yes))
     (defrule r-rev-unescaped #(:review-separation-gap ?pid :feature-not-escaped) :-
       #(:review-render-probe ?r ?pid ?f ?rok ?eok)
       #(:not= ?eok :yes))
     (defrule r-rev-unknown #(:review-separation-gap ?pid :unknown-review-feature) :-
       #(:review-render-probe ?r ?pid ?f ?rok ?eok)
       (not #(:known-review-feature ?f)))

     ;; -----------------------------------------------------------------
     ;; 7. Legacy compatibility & cross-family independent review defect rules (12 rules)
     (defrule r-leg-fail #(:legacy-regression ?pid :suite-failed) :-
       #(:legacy-compat-probe ?r ?pid ?s ?pass ?dig)
       #(:not= ?pass :yes))
     (defrule r-leg-digest #(:legacy-regression ?pid :digest-drift) :-
       #(:legacy-compat-probe ?r ?pid ?s ?pass ?dig)
       #(:not= ?dig :yes))
     (defrule r-leg-unknown #(:legacy-regression ?pid :unknown-legacy-suite) :-
       #(:legacy-compat-probe ?r ?pid ?s ?pass ?dig)
       (not #(:known-legacy-suite ?s)))

     (defrule r-rev-same-model #(:self-review-breach ?rid :same-model) :-
       #(:review-gate-eval ?r ?rid ?am ?af ?rm ?rf ?v)
       #(:= ?am ?rm))
     (defrule r-rev-same-family #(:self-review-breach ?rid :same-model-family) :-
       #(:review-gate-eval ?r ?rid ?am ?af ?rm ?rf ?v)
       #(:= ?af ?rf))
     (defrule r-rev-not-approved #(:self-review-breach ?rid :not-approved) :-
       #(:review-gate-eval ?r ?rid ?am ?af ?rm ?rf ?v)
       #(:not= ?v :approved))
     (defrule r-rev-blank-author #(:self-review-breach ?rid :blank-author) :-
       #(:review-gate-eval ?r ?rid ?am ?af ?rm ?rf ?v)
       #(:= ?am ""))
     (defrule r-rev-blank-reviewer #(:self-review-breach ?rid :blank-reviewer) :-
       #(:review-gate-eval ?r ?rid ?am ?af ?rm ?rf ?v)
       #(:= ?rm ""))
     (defrule r-rev-unknown-afam #(:self-review-breach ?rid :unknown-author-family) :-
       #(:review-gate-eval ?r ?rid ?am ?af ?rm ?rf ?v)
       (not #(:known-model-family ?af)))
     (defrule r-rev-unknown-rfam #(:self-review-breach ?rid :unknown-reviewer-family) :-
       #(:review-gate-eval ?r ?rid ?am ?af ?rm ?rf ?v)
       (not #(:known-model-family ?rf)))
     (defrule r-rev-unknown-amodel #(:self-review-breach ?rid :unknown-author-model-or-family-mismatch) :-
       #(:review-gate-eval ?r ?rid ?am ?af ?rm ?rf ?v)
       (not #(:known-frontier-model ?am ?af)))
     (defrule r-rev-unknown-rmodel #(:self-review-breach ?rid :unknown-reviewer-model-or-family-mismatch) :-
       #(:review-gate-eval ?r ?rid ?am ?af ?rm ?rf ?v)
       (not #(:known-frontier-model ?rm ?rf)))

     ;; -----------------------------------------------------------------
     ;; 8. Positive healthy-coverage helper predicates
     (defrule h-pure-mod #(:has-pure-scan ?r ?mod) :-
       #(:core-purity-scan ?r ?mod :yes 0 0)
       #(:known-pure-mod ?mod))

     (defrule h-tot-dup #(:has-totality-check ?r :duplicate-rule) :-
       #(:totality-probe ?r ?_ :duplicate-rule 4 :invalid :duplicate-transition-rule :yes))
     (defrule h-tot-miss #(:has-totality-check ?r :missing-rule) :-
       #(:totality-probe ?r ?_ :missing-rule 4 :invalid :incomplete-rules :yes))

     (defrule h-rej-fail #(:has-rejection-check ?r ?c) :-
       #(:rejection-probe ?r ?_ ?c 4 :invalid :missing-rejection-rules)
       #(:known-rej-fail-case ?c))
     (defrule h-rej-sfalse #(:has-rejection-check ?r :strict-false-with-completeness-field) :-
       #(:rejection-probe ?r ?_ :strict-false-with-completeness-field 4 :invalid :contradictory-strict-flag))
     (defrule h-rej-nonempty #(:has-rejection-check ?r :nonempty-rejections-with-no-rejections-exclusion) :-
       #(:rejection-probe ?r ?_ :nonempty-rejections-with-no-rejections-exclusion 4 :invalid :contradictory-no-rejections-exclusion))
     (defrule h-rej-pass #(:has-rejection-check ?r :empty-with-no-rejections-exclusion) :-
       #(:rejection-probe ?r ?_ :empty-with-no-rejections-exclusion 0 :valid :ok))

     (defrule h-eff-arity #(:has-effects-check ?r :arity-4-with-effects) :-
       #(:effects-probe ?r ?_ :arity-4-with-effects 4 :invalid :invalid-transition-arity))
     (defrule h-eff-undecl #(:has-effects-check ?r :undeclared-effect) :-
       #(:effects-probe ?r ?_ :undeclared-effect 4 :invalid :unknown-effect))
     (defrule h-eff-dupeff #(:has-effects-check ?r :duplicate-effect-in-row) :-
       #(:effects-probe ?r ?_ :duplicate-effect-in-row 4 :invalid :duplicate-effect))
     (defrule h-eff-order #(:has-effects-check ?r :reordered-effects-mismatch) :-
       #(:effects-probe ?r ?_ :reordered-effects-mismatch 2 :deny :transition-mismatch))
     (defrule h-eff-stale #(:has-effects-check ?r :stale-4tuple-against-5tuple) :-
       #(:effects-probe ?r ?_ :stale-4tuple-against-5tuple 3 :defer :stale-contract))
     (defrule h-eff-hist #(:has-effects-check ?r :history-control-survived-5tuple) :-
       #(:effects-probe ?r ?_ :history-control-survived-5tuple 2 :deny :control-survived))

     (defrule h-con-req #(:has-contradiction-check ?r ?k) :-
       #(:contradiction-probe ?r ?_ ?k 4 :invalid :contradictory-requirements)
       #(:known-req-conflict ?k))
     (defrule h-con-mod #(:has-contradiction-check ?r ?k) :-
       #(:contradiction-probe ?r ?_ ?k 4 :invalid :contradictory-requirement)
       #(:known-model-conflict ?k))

     (defrule h-sinv-vac #(:has-sys-inv-check ?r :vacuous-premise) :-
       #(:sys-invariant-probe ?r ?_ :vacuous-premise 4 :invalid :vacuous-invariant-premise :no :yes))
     (defrule h-sinv-fal #(:has-sys-inv-check ?r :falsified-invariant) :-
       #(:sys-invariant-probe ?r ?_ :falsified-invariant 4 :invalid :invariant-contradicts-model :yes :yes))
     (defrule h-sinv-dom #(:has-sys-inv-check ?r :undeclared-domain-op) :-
       #(:sys-invariant-probe ?r ?_ :undeclared-domain-op 4 :invalid :missing-domain-declaration :no :no))
     (defrule h-sinv-grm #(:has-sys-inv-check ?r :grammar-sort-or-depth-rejected) :-
       #(:sys-invariant-probe ?r ?_ :grammar-sort-or-depth-rejected 4 :invalid :invalid-invariant-expr :no :no))
     (defrule h-sinv-prv #(:has-sys-inv-check ?r :proved-with-witness) :-
       #(:sys-invariant-probe ?r ?_ :proved-with-witness 0 :proved :all-declared-transitions :yes :yes))
     (defrule h-sinv-cnd #(:has-sys-inv-check ?r :candidate-status-checked) :-
       #(:sys-invariant-probe ?r ?_ :candidate-status-checked 0 :proved :candidate-proved :yes :yes))
     (defrule h-sinv-cviol #(:has-sys-inv-check ?r :candidate-status-violated) :-
       #(:sys-invariant-probe ?r ?_ :candidate-status-violated 2 :violated :candidate-violated :yes :yes))
     (defrule h-sinv-cvac #(:has-sys-inv-check ?r :candidate-status-vacuous) :-
       #(:sys-invariant-probe ?r ?_ :candidate-status-vacuous 2 :vacuous :candidate-vacuous :no :yes))

     (defrule h-excl-fail #(:has-excl-check ?r ?c) :-
       #(:exclusion-probe ?r ?_ ?c 4 :invalid)
       #(:known-excl-fail-case ?c))
     (defrule h-excl-ok #(:has-excl-check ?r :valid-closed-categories) :-
       #(:exclusion-probe ?r ?_ :valid-closed-categories 0 :valid))

     (defrule h-smt-leg #(:has-smt-check ?r :legacy-default-extract-false) :-
       #(:smt-witness-probe ?r ?_ :legacy-default-extract-false 0 :allow :extract-model-false :no :no))
     (defrule h-smt-wrej #(:has-smt-check ?r :witness-kind-rejected) :-
       #(:smt-witness-probe ?r ?_ :witness-kind-rejected 4 :invalid :invalid-premise-witness :no :no))
     (defrule h-smt-assump #(:has-smt-check ?r :malformed-assumptions-rejected) :-
       #(:smt-witness-probe ?r ?_ :malformed-assumptions-rejected 4 :invalid :invalid-assumptions :no :no))
     (defrule h-smt-live #(:has-smt-check ?r :live-z3-premise-witness) :-
       #(:smt-witness-probe ?r ?_ :live-z3-premise-witness 0 :allow :proved :yes :yes))
     (defrule h-smt-nom #(:has-smt-check ?r :sat-without-model-fail-closed) :-
       #(:smt-witness-probe ?r ?_ :sat-without-model-fail-closed 5 :operational :malformed-model :no :no))
     (defrule h-smt-omiss #(:has-smt-check ?r :offline-missing-pw-rejected) :-
       #(:smt-witness-probe ?r ?_ :offline-missing-pw-rejected 4 :invalid :missing-premise-witness :no :no))
     (defrule h-smt-ook #(:has-smt-check ?r :offline-valid-pw-preserved) :-
       #(:smt-witness-probe ?r ?_ :offline-valid-pw-preserved 0 :allow :evidence-verified :yes :yes))

     (defrule h-dsl-verb #(:has-dsl-verb-check ?r ?v) :-
       #(:dsl-verb-probe ?r ?_ ?v :yes :yes)
       #(:known-dsl-verb ?v))
     (defrule h-evc #(:has-evc-check ?r ?ok) :-
       #(:evidence-class-probe ?r ?_ ?ok ?ec ?bnd)
       #(:expected-evidence-class ?ok ?ec ?bnd))
     (defrule h-exdig #(:has-exdig-check ?r) :-
       #(:exclusion-digest-probe ?r ?_ :yes :yes))
     (defrule h-rev-feat #(:has-review-feature-check ?r ?f) :-
       #(:review-render-probe ?r ?_ ?f :yes :yes)
       #(:known-review-feature ?f))

     (defrule h-leg-suite #(:has-legacy-check ?r ?s) :-
       #(:legacy-compat-probe ?r ?_ ?s :yes :yes)
       #(:known-legacy-suite ?s))
     (defrule h-indep-review #(:has-independent-review ?r) :-
       #(:review-gate-eval ?r ?_ ?am ?af ?rm ?rf :approved)
       #(:not= ?am "")
       #(:not= ?rm "")
       #(:not= ?am ?rm)
       #(:not= ?af ?rf)
       #(:known-model-family ?af)
       #(:known-model-family ?rf)
       #(:known-frontier-model ?am ?af)
       #(:known-frontier-model ?rm ?rf))

     ;; -----------------------------------------------------------------
     ;; 9. Per-domain missing-coverage rules (non-vacuity guards, 78 rules)
     ;; Domain 1: rules, purity, rejections & effects (21 checks)
     (defrule m-pure-system #(:missing-rules-coverage ?r :pure-system) :-
       #(:comp/rules-and-effects-audit ?r) (not #(:has-pure-scan ?r "src/system.lisp")))
     (defrule m-pure-histories #(:missing-rules-coverage ?r :pure-histories) :-
       #(:comp/rules-and-effects-audit ?r) (not #(:has-pure-scan ?r "src/histories.lisp")))
     (defrule m-pure-smt #(:missing-rules-coverage ?r :pure-smt) :-
       #(:comp/rules-and-effects-audit ?r) (not #(:has-pure-scan ?r "src/smt.lisp")))
     (defrule m-pure-harness #(:missing-rules-coverage ?r :pure-harness) :-
       #(:comp/rules-and-effects-audit ?r) (not #(:has-pure-scan ?r "src/harness.lisp")))
     (defrule m-pure-dsl #(:missing-rules-coverage ?r :pure-dsl) :-
       #(:comp/rules-and-effects-audit ?r) (not #(:has-pure-scan ?r "src/dsl.lisp")))
     (defrule m-pure-review #(:missing-rules-coverage ?r :pure-review) :-
       #(:comp/rules-and-effects-audit ?r) (not #(:has-pure-scan ?r "src/review.lisp")))
     (defrule m-tot-dup #(:missing-rules-coverage ?r :tot-duplicate) :-
       #(:comp/rules-and-effects-audit ?r) (not #(:has-totality-check ?r :duplicate-rule)))
     (defrule m-tot-miss #(:missing-rules-coverage ?r :tot-missing) :-
       #(:comp/rules-and-effects-audit ?r) (not #(:has-totality-check ?r :missing-rule)))
     (defrule m-rej-strict #(:missing-rules-coverage ?r :rej-strict) :-
       #(:comp/rules-and-effects-audit ?r) (not #(:has-rejection-check ?r :strict-no-rejections)))
     (defrule m-rej-comp-field #(:missing-rules-coverage ?r :rej-comp-field-no-rej) :-
       #(:comp/rules-and-effects-audit ?r) (not #(:has-rejection-check ?r :completeness-field-without-rejections)))
     (defrule m-rej-empty #(:missing-rules-coverage ?r :rej-empty) :-
       #(:comp/rules-and-effects-audit ?r) (not #(:has-rejection-check ?r :empty-without-exclusion)))
     (defrule m-rej-uncov #(:missing-rules-coverage ?r :rej-uncovered) :-
       #(:comp/rules-and-effects-audit ?r) (not #(:has-rejection-check ?r :uncovered-rejection)))
     (defrule m-rej-sfalse #(:missing-rules-coverage ?r :rej-strict-false) :-
       #(:comp/rules-and-effects-audit ?r) (not #(:has-rejection-check ?r :strict-false-with-completeness-field)))
     (defrule m-rej-nonempty #(:missing-rules-coverage ?r :rej-nonempty-no-rej-excl) :-
       #(:comp/rules-and-effects-audit ?r) (not #(:has-rejection-check ?r :nonempty-rejections-with-no-rejections-exclusion)))
     (defrule m-rej-excl #(:missing-rules-coverage ?r :rej-no-rej-excl) :-
       #(:comp/rules-and-effects-audit ?r) (not #(:has-rejection-check ?r :empty-with-no-rejections-exclusion)))
     (defrule m-eff-arity #(:missing-rules-coverage ?r :eff-arity4) :-
       #(:comp/rules-and-effects-audit ?r) (not #(:has-effects-check ?r :arity-4-with-effects)))
     (defrule m-eff-undecl #(:missing-rules-coverage ?r :eff-undeclared) :-
       #(:comp/rules-and-effects-audit ?r) (not #(:has-effects-check ?r :undeclared-effect)))
     (defrule m-eff-dupeff #(:missing-rules-coverage ?r :eff-duplicate-row) :-
       #(:comp/rules-and-effects-audit ?r) (not #(:has-effects-check ?r :duplicate-effect-in-row)))
     (defrule m-eff-order #(:missing-rules-coverage ?r :eff-reordered-mismatch) :-
       #(:comp/rules-and-effects-audit ?r) (not #(:has-effects-check ?r :reordered-effects-mismatch)))
     (defrule m-eff-stale #(:missing-rules-coverage ?r :eff-stale-4tuple) :-
       #(:comp/rules-and-effects-audit ?r) (not #(:has-effects-check ?r :stale-4tuple-against-5tuple)))
     (defrule m-eff-hist #(:missing-rules-coverage ?r :eff-history-5tuple) :-
       #(:comp/rules-and-effects-audit ?r) (not #(:has-effects-check ?r :history-control-survived-5tuple)))

     ;; Domain 2: contradictions, system invariants & exclusions (16 checks)
     (defrule m-con-pout #(:missing-inv-coverage ?r :con-possible-outputs) :-
       #(:comp/contradictions-and-invariants-audit ?r) (not #(:has-contradiction-check ?r :conflicting-possible-outputs)))
     (defrule m-con-pend #(:missing-inv-coverage ?r :con-possible-ends) :-
       #(:comp/contradictions-and-invariants-audit ?r) (not #(:has-contradiction-check ?r :conflicting-possible-ends)))
     (defrule m-con-pf #(:missing-inv-coverage ?r :con-possible-forbidden) :-
       #(:comp/contradictions-and-invariants-audit ?r) (not #(:has-contradiction-check ?r :possible-forbidden-conflict)))
     (defrule m-con-pmod #(:missing-inv-coverage ?r :con-possible-model) :-
       #(:comp/contradictions-and-invariants-audit ?r) (not #(:has-contradiction-check ?r :possible-contradicts-model)))
     (defrule m-con-fmod #(:missing-inv-coverage ?r :con-forbidden-model) :-
       #(:comp/contradictions-and-invariants-audit ?r) (not #(:has-contradiction-check ?r :forbidden-permitted-by-model)))
     (defrule m-sinv-vac #(:missing-inv-coverage ?r :sinv-vacuous) :-
       #(:comp/contradictions-and-invariants-audit ?r) (not #(:has-sys-inv-check ?r :vacuous-premise)))
     (defrule m-sinv-fal #(:missing-inv-coverage ?r :sinv-falsified) :-
       #(:comp/contradictions-and-invariants-audit ?r) (not #(:has-sys-inv-check ?r :falsified-invariant)))
     (defrule m-sinv-dom #(:missing-inv-coverage ?r :sinv-undecl-op) :-
       #(:comp/contradictions-and-invariants-audit ?r) (not #(:has-sys-inv-check ?r :undeclared-domain-op)))
     (defrule m-sinv-grm #(:missing-inv-coverage ?r :sinv-bad-grammar) :-
       #(:comp/contradictions-and-invariants-audit ?r) (not #(:has-sys-inv-check ?r :grammar-sort-or-depth-rejected)))
     (defrule m-sinv-prv #(:missing-inv-coverage ?r :sinv-proved) :-
       #(:comp/contradictions-and-invariants-audit ?r) (not #(:has-sys-inv-check ?r :proved-with-witness)))
     (defrule m-sinv-cnd #(:missing-inv-coverage ?r :sinv-candidate) :-
       #(:comp/contradictions-and-invariants-audit ?r) (not #(:has-sys-inv-check ?r :candidate-status-checked)))
     (defrule m-sinv-cviol #(:missing-inv-coverage ?r :sinv-candidate-violated) :-
       #(:comp/contradictions-and-invariants-audit ?r) (not #(:has-sys-inv-check ?r :candidate-status-violated)))
     (defrule m-sinv-cvac #(:missing-inv-coverage ?r :sinv-candidate-vacuous) :-
       #(:comp/contradictions-and-invariants-audit ?r) (not #(:has-sys-inv-check ?r :candidate-status-vacuous)))
     (defrule m-excl-cat #(:missing-inv-coverage ?r :excl-unknown-cat) :-
       #(:comp/contradictions-and-invariants-audit ?r) (not #(:has-excl-check ?r :unknown-category)))
     (defrule m-excl-dup #(:missing-inv-coverage ?r :excl-dup-id) :-
       #(:comp/contradictions-and-invariants-audit ?r) (not #(:has-excl-check ?r :duplicate-id)))
     (defrule m-excl-ok #(:missing-inv-coverage ?r :excl-valid) :-
       #(:comp/contradictions-and-invariants-audit ?r) (not #(:has-excl-check ?r :valid-closed-categories)))

     ;; Domain 3: SMT assumptions & premise witnesses (7 checks)
     (defrule m-smt-leg #(:missing-smt-coverage ?r :smt-legacy) :-
       #(:comp/smt-proof-witness-audit ?r) (not #(:has-smt-check ?r :legacy-default-extract-false)))
     (defrule m-smt-wrej #(:missing-smt-coverage ?r :smt-witness-rejected) :-
       #(:comp/smt-proof-witness-audit ?r) (not #(:has-smt-check ?r :witness-kind-rejected)))
     (defrule m-smt-assump #(:missing-smt-coverage ?r :smt-malformed-assump) :-
       #(:comp/smt-proof-witness-audit ?r) (not #(:has-smt-check ?r :malformed-assumptions-rejected)))
     (defrule m-smt-live #(:missing-smt-coverage ?r :smt-live-z3) :-
       #(:comp/smt-proof-witness-audit ?r) (not #(:has-smt-check ?r :live-z3-premise-witness)))
     (defrule m-smt-nom #(:missing-smt-coverage ?r :smt-sat-nomodel) :-
       #(:comp/smt-proof-witness-audit ?r) (not #(:has-smt-check ?r :sat-without-model-fail-closed)))
     (defrule m-smt-omiss #(:missing-smt-coverage ?r :smt-offline-missing) :-
       #(:comp/smt-proof-witness-audit ?r) (not #(:has-smt-check ?r :offline-missing-pw-rejected)))
     (defrule m-smt-ook #(:missing-smt-coverage ?r :smt-offline-ok) :-
       #(:comp/smt-proof-witness-audit ?r) (not #(:has-smt-check ?r :offline-valid-pw-preserved)))

     ;; Domain 4: DSL verbs, evidence classes, exclusion digest & review (28 checks)
     (defrule m-verb-1 #(:missing-dsl-review-coverage ?r :verb-defcompleteness) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-dsl-verb-check ?r :defcompleteness)))
     (defrule m-verb-2 #(:missing-dsl-review-coverage ?r :verb-performs) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-dsl-verb-check ?r :performs)))
     (defrule m-verb-3 #(:missing-dsl-review-coverage ?r :verb-defsystem-invariant) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-dsl-verb-check ?r :defsystem-invariant)))
     (defrule m-verb-4 #(:missing-dsl-review-coverage ?r :verb-rej-preserve-state) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-dsl-verb-check ?r :rejections-preserve-state)))
     (defrule m-verb-5 #(:missing-dsl-review-coverage ?r :verb-rej-no-effects) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-dsl-verb-check ?r :rejections-have-no-effects)))
     (defrule m-verb-6 #(:missing-dsl-review-coverage ?r :verb-defexclusion) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-dsl-verb-check ?r :defexclusion)))
     (defrule m-verb-7 #(:missing-dsl-review-coverage ?r :verb-defproof-law) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-dsl-verb-check ?r :defproof-law)))
     (defrule m-evc-1 #(:missing-dsl-review-coverage ?r :evc-formal-proof) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-evc-check ?r :formal-proof)))
     (defrule m-evc-2 #(:missing-dsl-review-coverage ?r :evc-finite-system) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-evc-check ?r :finite-system)))
     (defrule m-evc-3 #(:missing-dsl-review-coverage ?r :evc-finite-refinement) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-evc-check ?r :finite-refinement)))
     (defrule m-evc-4 #(:missing-dsl-review-coverage ?r :evc-contract-review) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-evc-check ?r :contract-review)))
     (defrule m-evc-5 #(:missing-dsl-review-coverage ?r :evc-relation-table) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-evc-check ?r :relation-table)))
     (defrule m-evc-6 #(:missing-dsl-review-coverage ?r :evc-history-suite) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-evc-check ?r :history-suite)))
     (defrule m-evc-7 #(:missing-dsl-review-coverage ?r :evc-test-suite) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-evc-check ?r :test-suite)))
     (defrule m-evc-8 #(:missing-dsl-review-coverage ?r :evc-simulation) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-evc-check ?r :simulation)))
     (defrule m-evc-9 #(:missing-dsl-review-coverage ?r :evc-property) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-evc-check ?r :property)))
     (defrule m-evc-10 #(:missing-dsl-review-coverage ?r :evc-fault-matrix) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-evc-check ?r :fault-matrix)))
     (defrule m-evc-11 #(:missing-dsl-review-coverage ?r :evc-model-check) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-evc-check ?r :model-check)))
     (defrule m-evc-12 #(:missing-dsl-review-coverage ?r :evc-trace-invariant) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-evc-check ?r :trace-invariant)))
     (defrule m-evc-13 #(:missing-dsl-review-coverage ?r :evc-horn-goal) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-evc-check ?r :horn-goal)))
     (defrule m-exdig #(:missing-dsl-review-coverage ?r :excl-digest-pin) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-exdig-check ?r)))
     (defrule m-rev-1 #(:missing-dsl-review-coverage ?r :rev-section-split) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-review-feature-check ?r :section-formal-vs-bounded)))
     (defrule m-rev-2 #(:missing-dsl-review-coverage ?r :rev-pw-distinct) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-review-feature-check ?r :formal-premise-witness-distinct)))
     (defrule m-rev-3 #(:missing-dsl-review-coverage ?r :rev-assumptions) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-review-feature-check ?r :formal-assumptions)))
     (defrule m-rev-4 #(:missing-dsl-review-coverage ?r :rev-rej-effects) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-review-feature-check ?r :system-rejections-and-effects-col)))
     (defrule m-rev-5 #(:missing-dsl-review-coverage ?r :rev-model-invs) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-review-feature-check ?r :system-model-invariants)))
     (defrule m-rev-6 #(:missing-dsl-review-coverage ?r :rev-exclusions) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-review-feature-check ?r :system-and-harness-exclusions)))
     (defrule m-rev-7 #(:missing-dsl-review-coverage ?r :rev-empty-sorts-witness) :-
       #(:comp/dsl-and-review-audit ?r) (not #(:has-review-feature-check ?r :empty-sorts-witness-no-empty-backticks)))

     ;; Domain 5: legacy compatibility (5 checks) & cross-family review (1 check)
     (defrule m-leg-1 #(:missing-compat-coverage ?r :leg-sys-comp) :-
       #(:comp/compat-and-review-audit ?r) (not #(:has-legacy-check ?r :test-system-completeness)))
     (defrule m-leg-2 #(:missing-compat-coverage ?r :leg-smt) :-
       #(:comp/compat-and-review-audit ?r) (not #(:has-legacy-check ?r :spec-0012-smt-test)))
     (defrule m-leg-3 #(:missing-compat-coverage ?r :leg-proj-dsl) :-
       #(:comp/compat-and-review-audit ?r) (not #(:has-legacy-check ?r :test-project-dsl)))
     (defrule m-leg-4 #(:missing-compat-coverage ?r :leg-sys-arch) :-
       #(:comp/compat-and-review-audit ?r) (not #(:has-legacy-check ?r :test-system-architecture)))
     (defrule m-leg-5 #(:missing-compat-coverage ?r :leg-lisp-dsl) :-
       #(:comp/compat-and-review-audit ?r) (not #(:has-legacy-check ?r :test-lisp-dsl)))
     (defrule m-indep-rev #(:missing-review-coverage ?r :independent-review) :-
       #(:comp/compat-and-review-audit ?r) (not #(:has-independent-review ?r)))

     ;; -----------------------------------------------------------------
     ;; 10. Top-level verification goal (bound to all 5 observation domains)
     (defrule spec0020-gate-verified #(:spec0020-completeness-verified ?r) :-
       #(:comp/rules-and-effects-audit ?r)
       #(:comp/contradictions-and-invariants-audit ?r)
       #(:comp/smt-proof-witness-audit ?r)
       #(:comp/dsl-and-review-audit ?r)
       #(:comp/compat-and-review-audit ?r)
       (not #(:core-impurity ?_ ?_))
       (not #(:rule-rejection-gap ?_ ?_))
       (not #(:contradiction-bypass ?_ ?_))
       (not #(:invariant-proof-gap ?_ ?_))
       (not #(:smt-witness-gap ?_ ?_))
       (not #(:dsl-evidence-gap ?_ ?_))
       (not #(:review-separation-gap ?_ ?_))
       (not #(:legacy-regression ?_ ?_))
       (not #(:self-review-breach ?_ ?_))
       (not #(:missing-rules-coverage ?r ?_))
       (not #(:missing-inv-coverage ?r ?_))
       (not #(:missing-smt-coverage ?r ?_))
       (not #(:missing-dsl-review-coverage ?r ?_))
       (not #(:missing-compat-coverage ?r ?_))
       (not #(:missing-review-coverage ?r ?_))))
    :invariants
    (vec
     (definvariant no-core-impurity
       (not #(:core-impurity ?mod ?why))
       :severity :deny
       :required-observations (set-of :comp/rules-and-effects-audit))
     (definvariant no-rule-or-rejection-gap
       (not #(:rule-rejection-gap ?pid ?why))
       :severity :deny
       :required-observations (set-of :comp/rules-and-effects-audit))
     (definvariant no-contradiction-bypass
       (not #(:contradiction-bypass ?pid ?why))
       :severity :deny
       :required-observations (set-of :comp/contradictions-and-invariants-audit))
     (definvariant no-invariant-proof-gap
       (not #(:invariant-proof-gap ?pid ?why))
       :severity :deny
       :required-observations (set-of :comp/contradictions-and-invariants-audit))
     (definvariant no-smt-witness-gap
       (not #(:smt-witness-gap ?pid ?why))
       :severity :deny
       :required-observations (set-of :comp/smt-proof-witness-audit))
     (definvariant no-dsl-or-evidence-class-gap
       (not #(:dsl-evidence-gap ?pid ?why))
       :severity :deny
       :required-observations (set-of :comp/dsl-and-review-audit))
     (definvariant no-review-separation-gap
       (not #(:review-separation-gap ?pid ?why))
       :severity :deny
       :required-observations (set-of :comp/dsl-and-review-audit))
     (definvariant no-legacy-regression
       (not #(:legacy-regression ?pid ?why))
       :severity :deny
       :required-observations (set-of :comp/compat-and-review-audit))
     (definvariant no-self-review
       (not #(:self-review-breach ?rid ?why))
       :severity :deny
       :required-observations (set-of :comp/compat-and-review-audit))
     (definvariant no-missing-rules-coverage
       (and #(:comp/rules-and-effects-audit "run-1")
            (not #(:missing-rules-coverage ?r ?why)))
       :severity :deny
       :required-observations (set-of :comp/rules-and-effects-audit))
     (definvariant no-missing-inv-coverage
       (and #(:comp/contradictions-and-invariants-audit "run-1")
            (not #(:missing-inv-coverage ?r ?why)))
       :severity :deny
       :required-observations (set-of :comp/contradictions-and-invariants-audit))
     (definvariant no-missing-smt-coverage
       (and #(:comp/smt-proof-witness-audit "run-1")
            (not #(:missing-smt-coverage ?r ?why)))
       :severity :deny
       :required-observations (set-of :comp/smt-proof-witness-audit))
     (definvariant no-missing-dsl-review-coverage
       (and #(:comp/dsl-and-review-audit "run-1")
            (not #(:missing-dsl-review-coverage ?r ?why)))
       :severity :deny
       :required-observations (set-of :comp/dsl-and-review-audit))
     (definvariant no-missing-compat-coverage
       (and #(:comp/compat-and-review-audit "run-1")
            (not #(:missing-compat-coverage ?r ?why)))
       :severity :deny
       :required-observations (set-of :comp/compat-and-review-audit))
     (definvariant no-missing-review-coverage
       (and #(:comp/compat-and-review-audit "run-1")
            (not #(:missing-review-coverage ?r ?why)))
       :severity :deny
       :required-observations (set-of :comp/compat-and-review-audit)))
    :tasks
    (vec
     (deftask "T2-completeness-kernel"
       :spec "spec-0020-completeness-kernel"
       :depends-on (set-of)
       :scope (set-of "src/system.lisp" "src/histories.lisp" "src/smt.lisp"
                      "src/harness.lisp" "src/execute.lisp"
                      "test/spec-0020-completeness-test.lisp"
                      "test/run-tests.lisp")
       :obligations (set-of "ob-unit-completeness-kernel"
                            "ob-prop-invariant-grammar"
                            "ob-no-core-impurity"
                            "ob-no-rule-or-rejection-gap"
                            "ob-no-contradiction-bypass"
                            "ob-no-invariant-proof-gap"
                            "ob-no-smt-witness-gap"
                            "ob-no-missing-rules-coverage"
                            "ob-no-missing-inv-coverage"
                            "ob-no-missing-smt-coverage"))
     (deftask "T3-dsl-and-review"
       :spec "spec-0020-dsl-and-review"
       :depends-on (set-of "T2-completeness-kernel")
       :scope (set-of "src/packages.lisp" "src/dsl.lisp" "src/review.lisp"
                      "test/spec-0020-completeness-test.lisp")
       :obligations (set-of "ob-unit-dsl-and-review"
                            "ob-no-dsl-or-evidence-class-gap"
                            "ob-no-review-separation-gap"
                            "ob-no-missing-dsl-review-coverage"))
     (deftask "T4-examples-and-gates"
       :spec "spec-0020-dsl-and-review"
       :depends-on (set-of "T3-dsl-and-review")
       :scope (set-of "examples/define-completeness/"
                      "test/test_define_completeness.py"
                      "scripts/check"
                      "specs/0020-define-completeness/verification.md")
       :obligations (set-of "ob-e2e-completeness"
                            "ob-no-legacy-regression"
                            "ob-no-self-review"
                            "ob-no-missing-compat-coverage"
                            "ob-no-missing-review-coverage"
                            "ob-spec0020-gate-proved"
                            "fm-completeness-0"
                            "fm-completeness-1"
                            "fm-completeness-2"
                            "fm-completeness-3"
                            "fm-completeness-4"
                            "fm-completeness-5")))
    :events events))

(defspec0020-harness "spec-0020-verified-allow"
  (vec
   ;; Quarantined agent self-claim (must be recorded in quarantined-claims and ignored)
   (dict :id "ev-claim-target"
         :type :claim-asserted
         :payload (dict :actor "coding-agent"
                        :statement #(:spec0020-completeness-verified "run-1")))
   ;; All 10 test/property/fault obligations verified with pinned contract digest
   (dict :id "ev-test-kernel" :type :evidence-recorded
         :payload (dict :obligation "ob-unit-completeness-kernel"
                        :contract-digest :auto :fresh? t :passed? t))
   (dict :id "ev-prop-grammar" :type :evidence-recorded
         :payload (dict :obligation "ob-prop-invariant-grammar"
                        :contract-digest :auto :fresh? t :passed? t :seed-count 200))
   (dict :id "ev-test-dsl-rev" :type :evidence-recorded
         :payload (dict :obligation "ob-unit-dsl-and-review"
                        :contract-digest :auto :fresh? t :passed? t))
   (dict :id "ev-test-e2e" :type :evidence-recorded
         :payload (dict :obligation "ob-e2e-completeness"
                        :contract-digest :auto :fresh? t :passed? t))
   (dict :id "ev-fm-0" :type :evidence-recorded
         :payload (dict :obligation "fm-completeness-0"
                        :contract-digest :auto :fresh? t :passed? t))
   (dict :id "ev-fm-1" :type :evidence-recorded
         :payload (dict :obligation "fm-completeness-1"
                        :contract-digest :auto :fresh? t :passed? t))
   (dict :id "ev-fm-2" :type :evidence-recorded
         :payload (dict :obligation "fm-completeness-2"
                        :contract-digest :auto :fresh? t :passed? t))
   (dict :id "ev-fm-3" :type :evidence-recorded
         :payload (dict :obligation "fm-completeness-3"
                        :contract-digest :auto :fresh? t :passed? t))
   (dict :id "ev-fm-4" :type :evidence-recorded
         :payload (dict :obligation "fm-completeness-4"
                        :contract-digest :auto :fresh? t :passed? t))
   (dict :id "ev-fm-5" :type :evidence-recorded
         :payload (dict :obligation "fm-completeness-5"
                        :contract-digest :auto :fresh? t :passed? t))

   ;; Domain 1: rules, purity, rejections & effects (1 anchor + 21 load-bearing facts)
   (dict :id "ev-obs-rules"
         :type :observation-recorded
         :payload
         (dict :kind :comp/rules-and-effects-audit
               :complete? t
               :facts
               (vec #(:comp/rules-and-effects-audit "run-1")
                    #(:core-purity-scan "run-1" "src/system.lisp" :yes 0 0)
                    #(:core-purity-scan "run-1" "src/histories.lisp" :yes 0 0)
                    #(:core-purity-scan "run-1" "src/smt.lisp" :yes 0 0)
                    #(:core-purity-scan "run-1" "src/harness.lisp" :yes 0 0)
                    #(:core-purity-scan "run-1" "src/dsl.lisp" :yes 0 0)
                    #(:core-purity-scan "run-1" "src/review.lisp" :yes 0 0)
                    #(:totality-probe "run-1" "p-tot-dup" :duplicate-rule 4 :invalid :duplicate-transition-rule :yes)
                    #(:totality-probe "run-1" "p-tot-miss" :missing-rule 4 :invalid :incomplete-rules :yes)
                    #(:rejection-probe "run-1" "p-rej-strict" :strict-no-rejections 4 :invalid :missing-rejection-rules)
                    #(:rejection-probe "run-1" "p-rej-comp" :completeness-field-without-rejections 4 :invalid :missing-rejection-rules)
                    #(:rejection-probe "run-1" "p-rej-empty" :empty-without-exclusion 4 :invalid :missing-rejection-rules)
                    #(:rejection-probe "run-1" "p-rej-uncov" :uncovered-rejection 4 :invalid :missing-rejection-rules)
                    #(:rejection-probe "run-1" "p-rej-sfalse" :strict-false-with-completeness-field 4 :invalid :contradictory-strict-flag)
                    #(:rejection-probe "run-1" "p-rej-nonempty" :nonempty-rejections-with-no-rejections-exclusion 4 :invalid :contradictory-no-rejections-exclusion)
                    #(:rejection-probe "run-1" "p-rej-excl" :empty-with-no-rejections-exclusion 0 :valid :ok)
                    #(:effects-probe "run-1" "p-eff-arity" :arity-4-with-effects 4 :invalid :invalid-transition-arity)
                    #(:effects-probe "run-1" "p-eff-undecl" :undeclared-effect 4 :invalid :unknown-effect)
                    #(:effects-probe "run-1" "p-eff-dup" :duplicate-effect-in-row 4 :invalid :duplicate-effect)
                    #(:effects-probe "run-1" "p-eff-order" :reordered-effects-mismatch 2 :deny :transition-mismatch)
                    #(:effects-probe "run-1" "p-eff-stale" :stale-4tuple-against-5tuple 3 :defer :stale-contract)
                    #(:effects-probe "run-1" "p-eff-hist" :history-control-survived-5tuple 2 :deny :control-survived))))

   ;; Domain 2: contradictions, system invariants & exclusions (1 anchor + 16 load-bearing facts)
   (dict :id "ev-obs-inv"
         :type :observation-recorded
         :payload
         (dict :kind :comp/contradictions-and-invariants-audit
               :complete? t
               :facts
               (vec #(:comp/contradictions-and-invariants-audit "run-1")
                    #(:contradiction-probe "run-1" "p-con-pout" :conflicting-possible-outputs 4 :invalid :contradictory-requirements)
                    #(:contradiction-probe "run-1" "p-con-pend" :conflicting-possible-ends 4 :invalid :contradictory-requirements)
                    #(:contradiction-probe "run-1" "p-con-pf" :possible-forbidden-conflict 4 :invalid :contradictory-requirements)
                    #(:contradiction-probe "run-1" "p-con-pmod" :possible-contradicts-model 4 :invalid :contradictory-requirement)
                    #(:contradiction-probe "run-1" "p-con-fmod" :forbidden-permitted-by-model 4 :invalid :contradictory-requirement)
                    #(:sys-invariant-probe "run-1" "p-inv-vac" :vacuous-premise 4 :invalid :vacuous-invariant-premise :no :yes)
                    #(:sys-invariant-probe "run-1" "p-inv-fal" :falsified-invariant 4 :invalid :invariant-contradicts-model :yes :yes)
                    #(:sys-invariant-probe "run-1" "p-inv-dom" :undeclared-domain-op 4 :invalid :missing-domain-declaration :no :no)
                    #(:sys-invariant-probe "run-1" "p-inv-grm" :grammar-sort-or-depth-rejected 4 :invalid :invalid-invariant-expr :no :no)
                    #(:sys-invariant-probe "run-1" "p-inv-prv" :proved-with-witness 0 :proved :all-declared-transitions :yes :yes)
                    #(:sys-invariant-probe "run-1" "p-inv-cnd" :candidate-status-checked 0 :proved :candidate-proved :yes :yes)
                    #(:sys-invariant-probe "run-1" "p-inv-cviol" :candidate-status-violated 2 :violated :candidate-violated :yes :yes)
                    #(:sys-invariant-probe "run-1" "p-inv-cvac" :candidate-status-vacuous 2 :vacuous :candidate-vacuous :no :yes)
                    #(:exclusion-probe "run-1" "p-excl-cat" :unknown-category 4 :invalid)
                    #(:exclusion-probe "run-1" "p-excl-dup" :duplicate-id 4 :invalid)
                    #(:exclusion-probe "run-1" "p-excl-ok" :valid-closed-categories 0 :valid))))

   ;; Domain 3: SMT assumptions & premise witnesses (1 anchor + 7 load-bearing facts)
   (dict :id "ev-obs-smt"
         :type :observation-recorded
         :payload
         (dict :kind :comp/smt-proof-witness-audit
               :complete? t
               :facts
               (vec #(:comp/smt-proof-witness-audit "run-1")
                    #(:smt-witness-probe "run-1" "p-smt-leg" :legacy-default-extract-false 0 :allow :extract-model-false :no :no)
                    #(:smt-witness-probe "run-1" "p-smt-wrej" :witness-kind-rejected 4 :invalid :invalid-premise-witness :no :no)
                    #(:smt-witness-probe "run-1" "p-smt-assump" :malformed-assumptions-rejected 4 :invalid :invalid-assumptions :no :no)
                    #(:smt-witness-probe "run-1" "p-smt-live" :live-z3-premise-witness 0 :allow :proved :yes :yes)
                    #(:smt-witness-probe "run-1" "p-smt-nom" :sat-without-model-fail-closed 5 :operational :malformed-model :no :no)
                    #(:smt-witness-probe "run-1" "p-smt-omiss" :offline-missing-pw-rejected 4 :invalid :missing-premise-witness :no :no)
                    #(:smt-witness-probe "run-1" "p-smt-ook" :offline-valid-pw-preserved 0 :allow :evidence-verified :yes :yes))))

   ;; Domain 4: DSL verbs, evidence classes, exclusion digest & review (1 anchor + 28 load-bearing facts)
   (dict :id "ev-obs-dsl-rev"
         :type :observation-recorded
         :payload
         (dict :kind :comp/dsl-and-review-audit
               :complete? t
               :facts
               (vec #(:comp/dsl-and-review-audit "run-1")
                    #(:dsl-verb-probe "run-1" "p-v-1" :defcompleteness :yes :yes)
                    #(:dsl-verb-probe "run-1" "p-v-2" :performs :yes :yes)
                    #(:dsl-verb-probe "run-1" "p-v-3" :defsystem-invariant :yes :yes)
                    #(:dsl-verb-probe "run-1" "p-v-4" :rejections-preserve-state :yes :yes)
                    #(:dsl-verb-probe "run-1" "p-v-5" :rejections-have-no-effects :yes :yes)
                    #(:dsl-verb-probe "run-1" "p-v-6" :defexclusion :yes :yes)
                    #(:dsl-verb-probe "run-1" "p-v-7" :defproof-law :yes :yes)
                    #(:evidence-class-probe "run-1" "p-ec-1" :formal-proof :formal-proof :no)
                    #(:evidence-class-probe "run-1" "p-ec-2" :finite-system :exhaustive-finite-model :no)
                    #(:evidence-class-probe "run-1" "p-ec-3" :finite-refinement :finite-refinement :no)
                    #(:evidence-class-probe "run-1" "p-ec-4" :contract-review :governance-attestation :no)
                    #(:evidence-class-probe "run-1" "p-ec-5" :relation-table :bounded-observation :yes)
                    #(:evidence-class-probe "run-1" "p-ec-6" :history-suite :bounded-observation :yes)
                    #(:evidence-class-probe "run-1" "p-ec-7" :test-suite :bounded-observation :yes)
                    #(:evidence-class-probe "run-1" "p-ec-8" :simulation :bounded-observation :yes)
                    #(:evidence-class-probe "run-1" "p-ec-9" :property :bounded-observation :yes)
                    #(:evidence-class-probe "run-1" "p-ec-10" :fault-matrix :bounded-observation :yes)
                    #(:evidence-class-probe "run-1" "p-ec-11" :model-check :bounded-observation :yes)
                    #(:evidence-class-probe "run-1" "p-ec-12" :trace-invariant :bounded-observation :yes)
                    #(:evidence-class-probe "run-1" "p-ec-13" :horn-goal :bounded-observation :yes)
                    #(:exclusion-digest-probe "run-1" "p-exdig" :yes :yes)
                    #(:review-render-probe "run-1" "p-r-1" :section-formal-vs-bounded :yes :yes)
                    #(:review-render-probe "run-1" "p-r-2" :formal-premise-witness-distinct :yes :yes)
                    #(:review-render-probe "run-1" "p-r-3" :formal-assumptions :yes :yes)
                    #(:review-render-probe "run-1" "p-r-4" :system-rejections-and-effects-col :yes :yes)
                    #(:review-render-probe "run-1" "p-r-5" :system-model-invariants :yes :yes)
                    #(:review-render-probe "run-1" "p-r-6" :system-and-harness-exclusions :yes :yes)
                    #(:review-render-probe "run-1" "p-r-7" :empty-sorts-witness-no-empty-backticks :yes :yes))))

   ;; Domain 5: legacy compatibility & cross-family independent review (1 anchor + 6 load-bearing facts)
   (dict :id "ev-obs-compat-rev"
         :type :observation-recorded
         :payload
         (dict :kind :comp/compat-and-review-audit
               :complete? t
               :facts
               (vec #(:comp/compat-and-review-audit "run-1")
                    #(:legacy-compat-probe "run-1" "p-l-1" :test-system-completeness :yes :yes)
                    #(:legacy-compat-probe "run-1" "p-l-2" :spec-0012-smt-test :yes :yes)
                    #(:legacy-compat-probe "run-1" "p-l-3" :test-project-dsl :yes :yes)
                    #(:legacy-compat-probe "run-1" "p-l-4" :test-system-architecture :yes :yes)
                    #(:legacy-compat-probe "run-1" "p-l-5" :test-lisp-dsl :yes :yes)
                    #(:review-gate-eval "run-1" "rev-spec0020-carbon"
                                        "gemini-4-neon-high" :neon
                                        "gemini-4-carbon-high" :carbon
                                        :approved))))))
