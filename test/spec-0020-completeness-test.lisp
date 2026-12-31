;;;; Pure Common Lisp unit tests for Spec 0020 — Define Completeness (T2 Kernel).
;;;; Covers: strict/completeness mode, exact totality diagnostics, declared
;;;; rejections & effects (4- vs 5-tuple), stale pre-effects receipts,
;;;; histories/refinement 5-tuple compatibility, contradictory requirements,
;;;; closed domain-sorted invariant compiler/prover + candidate checks,
;;;; explicit exclusions & harness digest pinning, SMT :assumptions and
;;;; :premise-witness? (live + S7 + offline verify-proof-evidence),
;;;; obligation evidence-class labeling, lang-spec, and +kernel-paths+.

(in-package #:axiom.test)

;;; ------------------------------------------------------------------
;;; Helpers

(defun make-legacy-sys ()
  (m "states" (v (s "idle") (s "busy"))
     "inputs" (v (s "start") (s "stop"))
     "outputs" (v (s "ok") (s "rejected"))
     "initial" (s "idle")
     "transitions" (v (v (s "idle") (s "start") (s "ok") (s "busy"))
                      (v (s "idle") (s "stop") (s "rejected") (s "idle"))
                      (v (s "busy") (s "start") (s "rejected") (s "busy"))
                      (v (s "busy") (s "stop") (s "ok") (s "idle")))
     "requirements" (v (m "id" (s "cycle")
                          "kind" (k "possible")
                          "trace" (v (v (s "start") (s "ok"))
                                     (v (s "stop") (s "ok")))
                          "end" (s "idle"))
                       (m "id" (s "no-double-start")
                          "kind" (k "forbidden")
                          "trace" (v (v (s "start") (s "ok"))
                                     (v (s "start") (s "ok")))))))

(defun make-complete-effects-sys (&key (invariants nil inv-p) (exclusions nil excl-p)
                                       (rejections nil rej-p) (requirements nil req-p)
                                       (transitions nil tr-p) (strict? nil strict-p))
  (let ((sys (m "states" (v (s "idle") (s "busy"))
                "inputs" (v (s "start") (s "stop"))
                "outputs" (v (s "ok") (s "rejected"))
                "rejections" (if rej-p rejections (v (s "rejected")))
                "effects" (v (s "wal") (s "reply"))
                "initial" (s "idle")
                "transitions"
                (if tr-p
                    transitions
                    (v (v (s "idle") (s "start") (s "ok") (s "busy") (v (s "wal") (s "reply")))
                       (v (s "idle") (s "stop") (s "rejected") (s "idle") (v))
                       (v (s "busy") (s "start") (s "rejected") (s "busy") (v))
                       (v (s "busy") (s "stop") (s "ok") (s "idle") (v (s "wal") (s "reply")))))
                "requirements"
                (if req-p
                    requirements
                    (v (m "id" (s "cycle")
                          "kind" (k "possible")
                          "trace" (v (v (s "start") (s "ok"))
                                     (v (s "stop") (s "ok")))
                          "end" (s "idle"))
                       (m "id" (s "no-double-start")
                          "kind" (k "forbidden")
                          "trace" (v (v (s "start") (s "ok"))
                                     (v (s "start") (s "ok")))))))))
    (when inv-p
      (setf sys (axv:ax-map-assoc-kw sys "invariants" invariants)))
    (when excl-p
      (setf sys (axv:ax-map-assoc-kw sys "exclusions" exclusions)))
    (when strict-p
      (setf sys (axv:ax-map-assoc-kw sys "strict?" strict?)))
    sys))

(defun make-excl (id cat reason &key scope)
  (let ((e (m "id" (s id) "category" (k cat) "reason" (s reason))))
    (if scope
        (axv:ax-map-assoc-kw e "scope" (s scope))
        e)))

;;; ------------------------------------------------------------------
;;; 1. Legacy Compatibility & Strict Flag / Completeness Mode Activation

(deftest spec0020-legacy-preservation-and-strict-flag
  (let* ((leg (make-legacy-sys))
         (cand (v (v (s "idle") (axv:ax-map-get-kw leg "transitions"))))
         (rep (axsys:check leg cand)))
    (assert-false (axsys:completeness-mode-p leg))
    (assert-ax-equal (k "allow") (axv:ax-map-get-kw rep "result"))
    ;; Legacy report preserves exact Spec 0015 keys (zero Spec 0020 keys added)
    (assert-false (axv:ax-map-contains-kw? rep "completeness?"))
    (assert-false (axv:ax-map-contains-kw? rep "rejections"))
    (assert-false (axv:ax-map-contains-kw? rep "effects"))
    (assert-false (axv:ax-map-contains-kw? rep "invariants"))
    (assert-false (axv:ax-map-contains-kw? rep "exclusions"))
    ;; Legacy model-vs-requirement mismatch stays deferred to check (:deny :requirement-violated)
    (let* ((bad-req-leg (axv:ax-map-assoc-kw
                         leg "requirements"
                         (v (m "id" (s "bad-end")
                               "kind" (k "possible")
                               "trace" (v (v (s "start") (s "ok")))
                               "end" (s "idle")))))
           (rep2 (axsys:check bad-req-leg cand)))
      (assert-ax-equal (k "deny") (axv:ax-map-get-kw rep2 "result"))
      (assert-ax-equal (k "requirement-violated") (axv:ax-map-get-kw rep2 "reason")))
    ;; :strict? false alone stays in legacy mode
    (let ((sf (axv:ax-map-assoc-kw leg "strict?" axv:+false+)))
      (assert-false (axsys:completeness-mode-p sf))
      (axsys:validate-system! sf))
    ;; :strict? false + any completeness field fails closed
    (assert-axiom-error (:invalid :reason "contradictory-strict-flag")
      (axsys:validate-system! (make-complete-effects-sys :strict? axv:+false+)))
    (assert-axiom-error (:invalid :reason "contradictory-strict-flag")
      (axsys:validate-system! (axv:ax-map-merge leg (m "strict?" axv:+false+ "rejections" (v (s "rejected"))))))
    ;; Non-boolean :strict? fails closed
    (assert-axiom-error (:invalid :reason "invalid-strict-flag")
      (axsys:validate-system! (axv:ax-map-assoc-kw leg "strict?" axv:+nil+)))
    ;; Completeness mode without :rejections fails closed regardless of trigger
    (assert-axiom-error (:invalid :reason "missing-rejection-rules")
      (axsys:validate-system! (axv:ax-map-assoc-kw leg "strict?" axv:+true+)))
    (assert-axiom-error (:invalid :reason "missing-rejection-rules")
      (axsys:validate-system! (axv:ax-map-assoc-kw leg "exclusions" (v (make-excl "e1" "timing" "untimed")))))
    (assert-axiom-error (:invalid :reason "missing-rejection-rules")
      (axsys:validate-system! (axv:ax-map-assoc-kw leg "invariants" (v))))
    (assert-axiom-error (:invalid :reason "missing-rejection-rules")
      (axsys:validate-system! (axv:ax-map-dissoc-kw (make-complete-effects-sys) "rejections")))
    ;; nil completeness fields fail closed
    (assert-axiom-error (:invalid)
      (axsys:validate-system! (axv:ax-map-assoc-kw leg "rejections" axv:+nil+)))
    (assert-axiom-error (:invalid)
      (axsys:validate-system! (axv:ax-map-assoc-kw (make-complete-effects-sys) "effects" axv:+nil+)))
    (assert-axiom-error (:invalid)
      (axsys:validate-system! (axv:ax-map-assoc-kw (make-complete-effects-sys) "exclusions" axv:+nil+)))
    (assert-axiom-error (:invalid)
      (axsys:validate-system! (axv:ax-map-assoc-kw (make-complete-effects-sys) "invariants" axv:+nil+)))))

;;; ------------------------------------------------------------------
;;; 2. Exact Totality Diagnostics, Duplicates & Declared Rejections

(deftest spec0020-totality-duplicates-and-rejections
  ;; Duplicate transition rule diagnostic
  (let* ((leg (make-legacy-sys))
         (dup-rows (v (v (s "idle") (s "start") (s "ok") (s "busy"))
                      (v (s "idle") (s "start") (s "ok") (s "busy"))
                      (v (s "busy") (s "start") (s "rejected") (s "busy"))
                      (v (s "busy") (s "stop") (s "ok") (s "idle")))))
    (assert-axiom-error (:invalid :reason "duplicate-transition-rule")
      (axsys:validate-system! (axv:ax-map-assoc-kw leg "transitions" dup-rows))))
  ;; Incomplete rules diagnostic with deterministic :missing-rules
  (let* ((leg (make-legacy-sys))
         (partial-rows (v (v (s "idle") (s "start") (s "ok") (s "busy"))
                          (v (s "busy") (s "stop") (s "ok") (s "idle"))))
         (caught nil))
    (handler-case
        (let ((*suppress-error-backtrace* t))
          (axsys:validate-system! (axv:ax-map-assoc-kw leg "transitions" partial-rows)))
      (axv:axiom-error (e)
        (setf caught t)
        (let ((det (axv:axiom-error-details e)))
          (assert-ax-equal (k "incomplete-rules") (axv:ax-map-get-kw det "reason"))
          (assert-ax-equal (i 4) (axv:ax-map-get-kw det "expected"))
          (assert-ax-equal (i 2) (axv:ax-map-get-kw det "declared"))
          (assert-ax-equal (v (v (s "idle") (s "stop"))
                              (v (s "busy") (s "start")))
                           (axv:ax-map-get-kw det "missing-rules")))))
    (assert-true caught))
  ;; Empty :rejections [] without :no-rejections exclusion fails closed
  (let ((no-rej-sys (make-complete-effects-sys
                     :rejections (v)
                     :transitions (v (v (s "idle") (s "start") (s "ok") (s "busy") (v (s "wal")))
                                     (v (s "idle") (s "stop") (s "ok") (s "idle") (v))
                                     (v (s "busy") (s "start") (s "ok") (s "busy") (v))
                                     (v (s "busy") (s "stop") (s "ok") (s "idle") (v (s "wal"))))
                     :requirements (v (m "id" (s "step")
                                         "kind" (k "possible")
                                         "trace" (v (v (s "start") (s "ok")))
                                         "end" (s "busy"))))))
    (assert-axiom-error (:invalid :reason "missing-rejection-rules")
      (axsys:validate-system! no-rej-sys))
    ;; With :no-rejections exclusion -> validates cleanly!
    (axsys:validate-system!
     (axv:ax-map-assoc-kw no-rej-sys "exclusions"
                          (v (make-excl "ex-no-rej" "no-rejections" "Total accept-only toy model")))))
  ;; Non-empty :rejections with :no-rejections exclusion -> contradictory
  (assert-axiom-error (:invalid :reason "contradictory-no-rejections-exclusion")
    (axsys:validate-system!
     (make-complete-effects-sys
      :exclusions (v (make-excl "ex-bad" "no-rejections" "Should fail when rejections non-empty")))))
  ;; Uncovered declared rejection fails closed with :uncovered-rejections
  (let* ((sys (axv:ax-map-merge
               (make-complete-effects-sys)
               (m "outputs" (v (s "ok") (s "rejected") (s "rate-limited"))
                  "rejections" (v (s "rejected") (s "rate-limited")))))
         (caught nil))
    (handler-case
        (let ((*suppress-error-backtrace* t))
          (axsys:validate-system! sys))
      (axv:axiom-error (e)
        (setf caught t)
        (let ((det (axv:axiom-error-details e)))
          (assert-ax-equal (k "missing-rejection-rules") (axv:ax-map-get-kw det "reason"))
          (assert-ax-equal (v (s "rate-limited")) (axv:ax-map-get-kw det "uncovered-rejections")))))
    (assert-true caught))
  ;; Rejection not in :outputs fails closed
  (assert-axiom-error (:invalid)
    (axsys:validate-system!
     (make-complete-effects-sys :rejections (v (s "not-an-output"))))))

;;; ------------------------------------------------------------------
;;; 3. Declared :effects, Ordered Mismatch, Stale Pre-Effects Receipts, Histories & Refinement

(deftest spec0020-effects-arity-order-stale-and-histories
  (let* ((sys (make-complete-effects-sys))
         (c-dig (s (axc:digest sys)))
         (s-dig (s (digest-repeat #\a)))
         (old-dig (s (digest-repeat #\b)))
         (good-rows (axv:ax-map-get-kw sys "transitions"))
         (legacy-4-rows (axv:ax-map-get-kw (make-legacy-sys) "transitions")))
    ;; Contract arity, unknown effect, duplicate effect
    (assert-axiom-error (:invalid :reason "invalid-transition-arity")
      (axsys:validate-system! (make-complete-effects-sys :transitions legacy-4-rows)))
    (assert-axiom-error (:invalid :reason "invalid-transition-arity")
      (axsys:validate-system! (axv:ax-map-assoc-kw (make-legacy-sys) "transitions" good-rows)))
    (assert-axiom-error (:invalid :reason "unknown-effect")
      (axsys:validate-system!
       (make-complete-effects-sys
        :transitions (v (v (s "idle") (s "start") (s "ok") (s "busy") (v (s "bogus")))
                        (v (s "idle") (s "stop") (s "rejected") (s "idle") (v))
                        (v (s "busy") (s "start") (s "rejected") (s "busy") (v))
                        (v (s "busy") (s "stop") (s "ok") (s "idle") (v))))))
    (assert-axiom-error (:invalid :reason "duplicate-effect")
      (axsys:validate-system!
       (make-complete-effects-sys
        :transitions (v (v (s "idle") (s "start") (s "ok") (s "busy") (v (s "wal") (s "wal")))
                        (v (s "idle") (s "stop") (s "rejected") (s "idle") (v))
                        (v (s "busy") (s "start") (s "rejected") (s "busy") (v))
                        (v (s "busy") (s "stop") (s "ok") (s "idle") (v))))))
    ;; Reordered effects on candidate -> :deny :transition-mismatch
    (let* ((reordered (v (v (s "idle") (s "start") (s "ok") (s "busy") (v (s "reply") (s "wal")))
                         (v (s "idle") (s "stop") (s "rejected") (s "idle") (v))
                         (v (s "busy") (s "start") (s "rejected") (s "busy") (v))
                         (v (s "busy") (s "stop") (s "ok") (s "idle") (v (s "wal") (s "reply")))))
           (rep (axsys:check sys (v (v c-dig s-dig (s "idle") reordered))
                             :contract c-dig :subject s-dig :bound t)))
      (assert-ax-equal (k "deny") (axv:ax-map-get-kw rep "result"))
      (assert-ax-equal (k "transition-mismatch") (axv:ax-map-get-kw rep "reason"))
      (assert-ax-equal (v (s "ok") (s "busy") (v (s "wal") (s "reply")))
                       (ax-get-in* rep '("counterexample" "expected")))
      (assert-ax-equal (v (s "ok") (s "busy") (v (s "reply") (s "wal")))
                       (ax-get-in* rep '("counterexample" "actual"))))
    ;; Stale 4-tuple receipt against 5-tuple :effects contract -> :defer :stale-contract (NOT :invalid!)
    (let ((stale-rep (axsys:check sys (v (v old-dig s-dig (s "idle") legacy-4-rows))
                                  :contract c-dig :subject s-dig :bound t)))
      (assert-ax-equal (k "defer") (axv:ax-map-get-kw stale-rep "result"))
      (assert-ax-equal (k "stale-contract") (axv:ax-map-get-kw stale-rep "reason")))
    ;; Fresh 4-tuple receipt against 5-tuple :effects contract -> :invalid :invalid-transition-arity
    (assert-axiom-error (:invalid :reason "invalid-transition-arity")
      (axsys:check sys (v (v c-dig s-dig (s "idle") legacy-4-rows))
                   :contract c-dig :subject s-dig :bound t))
    ;; Duplicate transition in bound receipt -> :invalid :duplicate-transition-rule
    (assert-axiom-error (:invalid :reason "duplicate-transition-rule")
      (axsys:check sys (v (v old-dig s-dig (s "idle")
                             (v (v (s "idle") (s "start") (s "ok") (s "busy") (v (s "wal")))
                                (v (s "idle") (s "start") (s "ok") (s "busy") (v (s "wal"))))))
                   :contract c-dig :subject s-dig :bound t))
    ;; History suite on 5-tuple :effects system: healthy allow + control-survived detection!
    (let* ((campaign (m "through" (i 1)
                        "controls" (v (m "id" (s "fault-start")
                                         "inputs" (v (s "start"))
                                         "expect" (v (s "rejected") (s "idle"))))))
           (ok-runs (v (v (s "candidate") (v (v (s "idle") (s "start") (s "ok") (s "busy"))))
                       (v (s "candidate") (v (v (s "idle") (s "stop") (s "rejected") (s "idle"))))
                       (v (s "candidate") (v (v (s "idle") (s "start") (s "ok") (s "busy"))
                                             (v (s "busy") (s "start") (s "rejected") (s "busy"))))
                       (v (s "candidate") (v (v (s "idle") (s "start") (s "ok") (s "busy"))
                                             (v (s "busy") (s "stop") (s "ok") (s "idle"))))
                       (v (s "fault-start") (v (v (s "idle") (s "start") (s "rejected") (s "idle"))))))
           (hrep (axsys:check-histories sys campaign c-dig s-dig (v (v c-dig s-dig ok-runs))))
           (surv-runs (v (v (s "candidate") (v (v (s "idle") (s "start") (s "ok") (s "busy"))))
                         (v (s "candidate") (v (v (s "idle") (s "stop") (s "rejected") (s "idle"))))
                         (v (s "candidate") (v (v (s "idle") (s "start") (s "ok") (s "busy"))
                                               (v (s "busy") (s "start") (s "rejected") (s "busy"))))
                         (v (s "candidate") (v (v (s "idle") (s "start") (s "ok") (s "busy"))
                                               (v (s "busy") (s "stop") (s "ok") (s "idle"))))
                         (v (s "fault-start") (v (v (s "idle") (s "start") (s "ok") (s "busy"))))))
           (srep (axsys:check-histories sys campaign c-dig s-dig (v (v c-dig s-dig surv-runs)))))
      (assert-ax-equal (k "allow") (axv:ax-map-get-kw hrep "result"))
      (assert-ax-equal (k "deny") (axv:ax-map-get-kw srep "result"))
      (assert-ax-equal (k "control-survived") (axv:ax-map-get-kw srep "reason")))
    ;; Finite refinement on 5-tuple :effects system
    (let* ((concrete (m "initial" (s "c-idle")
                        "states" (v (s "c-idle") (s "c-busy"))
                        "projection" (v (v (s "c-idle") (s "idle"))
                                        (v (s "c-busy") (s "busy")))))
           (c-rows (v (v (s "c-idle") (s "start") (s "ok") (s "c-busy"))
                      (v (s "c-idle") (s "stop") (s "rejected") (s "c-idle"))
                      (v (s "c-busy") (s "start") (s "rejected") (s "c-busy"))
                      (v (s "c-busy") (s "stop") (s "ok") (s "c-idle"))))
           (rrep (axsys:check-refinement sys concrete c-dig s-dig
                                         (v (v c-dig s-dig (s "c-idle") c-rows)))))
      (assert-ax-equal (k "allow") (axv:ax-map-get-kw rrep "result")))))

;;; ------------------------------------------------------------------
;;; 4. Contradictory Requirements (Completeness Mode)

(deftest spec0020-contradictory-requirements
  ;; 1. Conflicting possible outputs on shared input prefix
  (let ((sys (make-complete-effects-sys
              :requirements (v (m "id" (s "p1") "kind" (k "possible")
                                  "trace" (v (v (s "start") (s "ok"))))
                               (m "id" (s "p2") "kind" (k "possible")
                                  "trace" (v (v (s "start") (s "rejected")))))))
        (caught nil))
    (handler-case
        (let ((*suppress-error-backtrace* t)) (axsys:validate-system! sys))
      (axv:axiom-error (e)
        (setf caught t)
        (let ((d (axv:axiom-error-details e)))
          (assert-ax-equal (k "contradictory-requirements") (axv:ax-map-get-kw d "reason"))
          (assert-ax-equal (k "conflicting-possible-outputs") (axv:ax-map-get-kw d "conflict-kind"))
          (assert-ax-equal (i 1) (axv:ax-map-get-kw d "step")))))
    (assert-true caught))
  ;; 2. Conflicting possible :end states for identical trace
  (let ((sys (make-complete-effects-sys
              :requirements (v (m "id" (s "p1") "kind" (k "possible")
                                  "trace" (v (v (s "start") (s "ok"))) "end" (s "busy"))
                               (m "id" (s "p2") "kind" (k "possible")
                                  "trace" (v (v (s "start") (s "ok"))) "end" (s "idle")))))
        (caught nil))
    (handler-case
        (let ((*suppress-error-backtrace* t)) (axsys:validate-system! sys))
      (axv:axiom-error (e)
        (setf caught t)
        (let ((d (axv:axiom-error-details e)))
          (assert-ax-equal (k "contradictory-requirements") (axv:ax-map-get-kw d "reason"))
          (assert-ax-equal (k "conflicting-possible-ends") (axv:ax-map-get-kw d "conflict-kind")))))
    (assert-true caught))
  ;; 3a. Possible vs forbidden prefix conflict (forbidden has no :end)
  (let ((sys (make-complete-effects-sys
              :requirements (v (m "id" (s "p1") "kind" (k "possible")
                                  "trace" (v (v (s "start") (s "ok"))
                                             (v (s "stop") (s "ok")))
                                  "end" (s "idle"))
                               (m "id" (s "f1") "kind" (k "forbidden")
                                  "trace" (v (v (s "start") (s "ok")))))))
        (caught nil))
    (handler-case
        (let ((*suppress-error-backtrace* t)) (axsys:validate-system! sys))
      (axv:axiom-error (e)
        (setf caught t)
        (let ((d (axv:axiom-error-details e)))
          (assert-ax-equal (k "contradictory-requirements") (axv:ax-map-get-kw d "reason"))
          (assert-ax-equal (k "possible-forbidden-conflict") (axv:ax-map-get-kw d "conflict-kind")))))
    (assert-true caught))
  ;; 3b. Possible vs forbidden identical trace + identical :end
  (let ((sys (make-complete-effects-sys
              :requirements (v (m "id" (s "p1") "kind" (k "possible")
                                  "trace" (v (v (s "start") (s "ok"))) "end" (s "busy"))
                               (m "id" (s "f1") "kind" (k "forbidden")
                                  "trace" (v (v (s "start") (s "ok"))) "end" (s "busy")))))
        (caught nil))
    (handler-case
        (let ((*suppress-error-backtrace* t)) (axsys:validate-system! sys))
      (axv:axiom-error (e)
        (setf caught t)
        (let ((d (axv:axiom-error-details e)))
          (assert-ax-equal (k "contradictory-requirements") (axv:ax-map-get-kw d "reason"))
          (assert-ax-equal (k "possible-forbidden-conflict") (axv:ax-map-get-kw d "conflict-kind")))))
    (assert-true caught))
  ;; 4. Possible contradicts model
  (let ((sys (make-complete-effects-sys
              :requirements (v (m "id" (s "bad-p") "kind" (k "possible")
                                  "trace" (v (v (s "start") (s "ok"))) "end" (s "idle")))))
        (caught nil))
    (handler-case
        (let ((*suppress-error-backtrace* t)) (axsys:validate-system! sys))
      (axv:axiom-error (e)
        (setf caught t)
        (let ((d (axv:axiom-error-details e)))
          (assert-ax-equal (k "contradictory-requirement") (axv:ax-map-get-kw d "reason"))
          (assert-ax-equal (k "possible-contradicts-model") (axv:ax-map-get-kw d "conflict-kind")))))
    (assert-true caught))
  ;; 5. Forbidden permitted by model
  (let ((sys (make-complete-effects-sys
              :requirements (v (m "id" (s "bad-f") "kind" (k "forbidden")
                                  "trace" (v (v (s "start") (s "ok"))) "end" (s "busy")))))
        (caught nil))
    (handler-case
        (let ((*suppress-error-backtrace* t)) (axsys:validate-system! sys))
      (axv:axiom-error (e)
        (setf caught t)
        (let ((d (axv:axiom-error-details e)))
          (assert-ax-equal (k "contradictory-requirement") (axv:ax-map-get-kw d "reason"))
          (assert-ax-equal (k "forbidden-permitted-by-model") (axv:ax-map-get-kw d "conflict-kind")))))
    (assert-true caught)))

;;; ------------------------------------------------------------------
;;; 5. Finite-System Invariants: Grammar, Exhaustive Proofs & Candidate Checks

(deftest spec0020-invariants-proofs-grammar-and-candidates
  (let* ((inv1 (m "id" (s "rej-preserve")
                  "when" (k "is-rejection?")
                  "assert" (v (k "and") (v (k "=") (k "next") (k "state")) (v (k "no-effects")))
                  "assumptions" (v (s "Single-threaded atomic step"))))
         (inv2 (m "id" (s "ok-writes-wal")
                  "when" (v (k "=") (k "output") (s "ok"))
                  "assert" (v (k "and")
                              (v (k "has-effect") (s "wal"))
                              (v (k "=") (k "effect-count") (i 2))
                              (v (k "in") (k "next") (v (s "idle") (s "busy"))))))
         (sys (make-complete-effects-sys :invariants (v inv1 inv2)))
         (good-rows (axv:ax-map-get-kw sys "transitions"))
         (rep (axsys:check sys (v (v (s "idle") good-rows)))))
    (assert-ax-equal (k "allow") (axv:ax-map-get-kw rep "result"))
    (assert-ax-equal axv:+true+ (axv:ax-map-get-kw rep "completeness?"))
    (let* ((invs (axv:ax-map-get-kw rep "invariants"))
           (p1 (svref (axv:ax-vec-items invs) 0))
           (p2 (svref (axv:ax-vec-items invs) 1)))
      (assert-ax-equal (k "proved") (axv:ax-map-get-kw p1 "status"))
      (assert-ax-equal (k "all-declared-transitions") (axv:ax-map-get-kw p1 "proof-scope"))
      (assert-ax-equal (i 4) (axv:ax-map-get-kw p1 "checked-transitions"))
      (assert-ax-equal (i 4) (axv:ax-map-get-kw p1 "total-transitions"))
      (assert-ax-equal (i 2) (axv:ax-map-get-kw p1 "matched-transitions"))
      (assert-ax-equal (v (s "Single-threaded atomic step")) (axv:ax-map-get-kw p1 "assumptions"))
      (assert-ax-equal (s "idle") (ax-get-in* p1 '("premise-witness" "state")))
      (assert-ax-equal (s "stop") (ax-get-in* p1 '("premise-witness" "input")))
      (assert-ax-equal (v) (ax-get-in* p1 '("premise-witness" "effects")))
      (assert-ax-equal (k "proved") (axv:ax-map-get-kw p1 "candidate-status"))
      (assert-ax-equal (i 2) (axv:ax-map-get-kw p1 "candidate-matched-transitions"))
      (assert-ax-equal (k "proved") (axv:ax-map-get-kw p2 "candidate-status")))
    ;; Candidate violating invariant -> :candidate-status :violated + :candidate-counterexample
    (let* ((viol-rows (v (v (s "idle") (s "start") (s "ok") (s "busy") (v (s "wal") (s "reply")))
                         (v (s "idle") (s "stop") (s "rejected") (s "busy") (v (s "wal")))
                         (v (s "busy") (s "start") (s "rejected") (s "busy") (v))
                         (v (s "busy") (s "stop") (s "ok") (s "idle") (v (s "wal") (s "reply")))))
           (vrep (axsys:check sys (v (v (s "idle") viol-rows))))
           (vp1 (svref (axv:ax-vec-items (axv:ax-map-get-kw vrep "invariants")) 0)))
      (assert-ax-equal (k "deny") (axv:ax-map-get-kw vrep "result"))
      (assert-ax-equal (k "violated") (axv:ax-map-get-kw vp1 "candidate-status"))
      (assert-ax-equal (s "stop") (ax-get-in* vp1 '("candidate-counterexample" "input"))))
    ;; Complete candidate with 0 rows matching :when -> :candidate-status :vacuous (never :proved!)
    (let* ((no-rej-rows (v (v (s "idle") (s "start") (s "ok") (s "busy") (v (s "wal") (s "reply")))
                           (v (s "idle") (s "stop") (s "ok") (s "idle") (v (s "wal") (s "reply")))
                           (v (s "busy") (s "start") (s "ok") (s "busy") (v (s "wal") (s "reply")))
                           (v (s "busy") (s "stop") (s "ok") (s "idle") (v (s "wal") (s "reply")))))
           (vac-rep (axsys:check sys (v (v (s "idle") no-rej-rows))))
           (vac-p1 (svref (axv:ax-vec-items (axv:ax-map-get-kw vac-rep "invariants")) 0)))
      (assert-ax-equal (k "deny") (axv:ax-map-get-kw vac-rep "result"))
      (assert-ax-equal (k "vacuous") (axv:ax-map-get-kw vac-p1 "candidate-status"))
      (assert-ax-equal (i 0) (axv:ax-map-get-kw vac-p1 "candidate-matched-transitions")))
    ;; Incomplete candidate -> :candidate-status :unproved
    (let* ((inc-rep (axsys:check sys (v (v (s "idle") (v (svref (axv:ax-vec-items good-rows) 0))))))
           (inc-p1 (svref (axv:ax-vec-items (axv:ax-map-get-kw inc-rep "invariants")) 0)))
      (assert-ax-equal (k "defer") (axv:ax-map-get-kw inc-rep "result"))
      (assert-ax-equal (k "unproved") (axv:ax-map-get-kw inc-p1 "candidate-status"))))
  ;; Vacuous static invariant premise fails closed
  (assert-axiom-error (:invalid :reason "vacuous-invariant-premise")
    (axsys:validate-system!
     (make-complete-effects-sys
      :invariants (v (m "id" (s "vac") "when" axv:+false+ "assert" axv:+true+)))))
  ;; Invariant contradicted by declared model fails closed
  (assert-axiom-error (:invalid :reason "invariant-contradicts-model")
    (axsys:validate-system!
     (make-complete-effects-sys
      :invariants (v (m "id" (s "bad") "when" (v (k "is-rejection")) "assert" (v (k "has-effect") (s "wal")))))))
  ;; Strict domain sorting & grammar fail-closed checks
  (assert-axiom-error (:invalid :reason "sort-mismatch")
    (axsys:validate-system!
     (make-complete-effects-sys
      :invariants (v (m "id" (s "cross") "when" axv:+true+ "assert" (v (k "=") (k "state") (k "input")))))))
  (assert-axiom-error (:invalid :reason "sort-mismatch")
    (axsys:validate-system!
     (make-complete-effects-sys
      :invariants (v (m "id" (s "unanchored") "when" axv:+true+ "assert" (v (k "=") (s "idle") (s "idle")))))))
  ;; Untaken branch still validated!
  (assert-axiom-error (:invalid :reason "sort-mismatch")
    (axsys:validate-system!
     (make-complete-effects-sys
      :invariants (v (m "id" (s "untaken") "when" axv:+true+
                        "assert" (v (k "or") axv:+true+ (v (k "=") (k "input") (k "output"))))))))
  ;; Effect operator without declared :effects fails closed
  (let ((no-eff-sys (axv:ax-map-merge
                     (make-legacy-sys)
                     (m "rejections" (v (s "rejected"))
                        "invariants" (v (m "id" (s "need-eff") "when" axv:+true+ "assert" (v (k "no-effects"))))))))
    (assert-axiom-error (:invalid :reason "missing-domain-declaration")
      (axsys:validate-system! no-eff-sys)))
  ;; Depth > 32 fails closed (both via validate-system! strict-data cap and inner inv depth cap)
  (let ((deep axv:+true+))
    (dotimes (n 33) (setf deep (v (k "not") deep)))
    (assert-axiom-error (:invalid)
      (axsys:validate-system!
       (make-complete-effects-sys
        :invariants (v (m "id" (s "deep") "when" axv:+true+ "assert" deep)))))
    (assert-axiom-error (:invalid :reason "invalid-invariant-expr")
      (let ((ctx (axiom.system::%make-inv-ctx
                  :states (make-hash-table :test #'equal)
                  :inputs (make-hash-table :test #'equal)
                  :outputs (make-hash-table :test #'equal))))
        (axiom.system::compile-inv-bool deep ctx 0))))
  ;; Nodes > 256 fails closed
  (let* ((wide (axv:seq->ax-vec (cons (k "and") (loop repeat 260 collect axv:+true+)))))
    (assert-axiom-error (:invalid :reason "invalid-invariant-expr")
      (axsys:validate-system!
       (make-complete-effects-sys
        :invariants (v (m "id" (s "wide") "when" axv:+true+ "assert" wide)))))))

;;; ------------------------------------------------------------------
;;; 6. Exclusions Validator & Harness Digest Pinning

(deftest spec0020-exclusions-and-harness-pinning
  ;; All 9 closed categories accepted
  (let ((all-cats (axv:seq->ax-vec
                   (loop for cat in axsys:+exclusion-categories+
                         for idx from 1
                         collect (make-excl (format nil "ex-~D" idx) cat
                                            (format nil "Out of scope: ~A" cat)
                                            :scope "unit")))))
    (axsys:validate-exclusions! all-cats))
  ;; Invalid exclusion cases
  (assert-axiom-error (:invalid :reason "invalid-exclusion-category")
    (axsys:validate-exclusions! (v (make-excl "e1" "bogus-category" "bad"))))
  (assert-axiom-error (:invalid :reason "duplicate-exclusion-id")
    (axsys:validate-exclusions! (v (make-excl "e1" "timing" "a") (make-excl "e1" "hardware" "b"))))
  (assert-axiom-error (:invalid :reason "invalid-exclusion-reason")
    (axsys:validate-exclusions! (v (make-excl "e1" "timing" "   "))))
  (assert-axiom-error (:invalid :reason "invalid-exclusions")
    (axsys:validate-exclusions! axv:+nil+))
  ;; Harness-level :exclusions digest pinning & legacy preservation
  (let* ((base-h (m "schema/version" (i 2)
                    "project/id" (s "synth-excl")
                    "specs" (v (m "id" (s "s1") "revision" (s "r1") "state" (k "accepted")))
                    "obligations" (v (m "id" (s "ob1") "kind" (k "test-suite")
                                        "suite" (s "u") "profile" (s "p")))
                    "tasks" (v (m "id" (s "t1") "spec" (s "s1")
                                  "scope" (st (s "src/")) "obligations" (st (s "ob1"))))
                    "events" (v)))
         (d-base (axh:evaluate-harness base-h))
         (h-e1 (axv:ax-map-assoc-kw base-h "exclusions" (v (make-excl "x1" "timing" "No clock skew"))))
         (d-e1 (axh:evaluate-harness h-e1))
         (h-e2 (axv:ax-map-assoc-kw base-h "exclusions" (v (make-excl "x1" "timing" "No clock skew v2"))))
         (d-e2 (axh:evaluate-harness h-e2)))
    (assert-false (axv:ax-map-contains-kw? d-base "exclusions"))
    (assert-true (axv:ax-map-contains-kw? d-e1 "exclusions"))
    (assert-not-ax-equal (axv:ax-map-get-kw d-base "contract/digest")
                         (axv:ax-map-get-kw d-e1 "contract/digest"))
    (assert-not-ax-equal (axv:ax-map-get-kw d-e1 "contract/digest")
                         (axv:ax-map-get-kw d-e2 "contract/digest"))
    ;; Invalid harness exclusion fails closed
    (assert-axiom-error (:invalid :reason "invalid-exclusion-category")
      (axh:validate-harness!
       (axv:ax-map-assoc-kw base-h "exclusions" (v (make-excl "x1" "not-allowed" "bad")))))))

;;; ------------------------------------------------------------------
;;; 7. SMT :assumptions and :premise-witness? (Live, S7 Unpinned & Offline Evidence)

(deftest spec0020-smt-assumptions-and-premise-witness
  (let* ((base-decl (m "kind" (k "proof")
                       "id" (s "law-add")
                       "sorts" (m "x" (k "int") "y" (k "int"))
                       "premise" (v (k "and") (v (k ">=") (k "x") (i 0)) (v (k ">=") (k "y") (i 0)))
                       "conclusion" (v (k ">=") (v (k "+") (k "x") (k "y")) (i 0))))
         (false-decl (axv:ax-map-assoc-kw base-decl "premise-witness?" axv:+false+))
         (pw-decl (axv:ax-map-merge base-decl
                                    (m "assumptions" (v (s "Unbounded mathematical integers"))
                                       "premise-witness?" axv:+true+))))
    ;; 100% Spec 0012 parity when absent or false
    (assert-equal (axsmt:declaration-digest base-decl :z3-version "4.8.12")
                  (axsmt:declaration-digest false-decl :z3-version "4.8.12"))
    (assert-not-equal (axsmt:declaration-digest base-decl :z3-version "4.8.12")
                      (axsmt:declaration-digest pw-decl :z3-version "4.8.12"))
    ;; Query compilation enables extract-model? on phase "premise" iff :premise-witness? true
    (let ((q-base (first (axsmt:compile-declaration-queries base-decl)))
          (q-pw (first (axsmt:compile-declaration-queries pw-decl))))
      (assert-ax-equal axv:+false+ (axv:ax-map-get-kw q-base "extract-model?"))
      (assert-ax-equal axv:+true+ (axv:ax-map-get-kw q-pw "extract-model?")))
    ;; Invalid :premise-witness? on :witness or malformed :assumptions fail closed
    (assert-axiom-error (:invalid :reason "invalid-premise-witness")
      (axsmt:validate-declaration!
       (m "kind" (k "witness") "id" (s "w1") "sorts" (m "x" (k "int"))
          "premise" axv:+true+ "conclusion" (v (k "=") (k "x") (i 1))
          "premise-witness?" axv:+true+)))
    (assert-axiom-error (:invalid :reason "invalid-premise-witness")
      (axsmt:validate-declaration! (axv:ax-map-assoc-kw base-decl "premise-witness?" (s "yes"))))
    (assert-axiom-error (:invalid :reason "invalid-assumptions")
      (axsmt:validate-declaration! (axv:ax-map-assoc-kw base-decl "assumptions" (v (s "   ")))))
    ;; Live evaluate-suite extracts premise-witness and preserves assumptions
    (let* ((suite (m "id" (s "s-pw") "declarations" (v pw-decl)))
           (wit-map (m "x" (i 0) "y" (i 0)))
           (fake-ok (lambda (q)
                      (if (axv:kw-is (axv:ax-map-get-kw q "phase") nil "premise")
                          (m "status" (k "sat") "model" wit-map)
                          (m "status" (k "unsat")))))
           (rep (axsmt:evaluate-suite suite :solve-fn fake-ok :z3-version "4.8.12" :admission-p t))
           (dr (svref (axv:ax-vec-items (axv:ax-map-get-kw rep "declarations")) 0))
           (p0 (svref (axv:ax-vec-items (axv:ax-map-get-kw dr "phases")) 0)))
      (assert-ax-equal (k "allow") (axv:ax-map-get-kw rep "verdict"))
      (assert-ax-equal wit-map (axv:ax-map-get-kw dr "premise-witness"))
      (assert-ax-equal wit-map (axv:ax-map-get-kw p0 "model"))
      (assert-ax-equal (v (s "Unbounded mathematical integers")) (axv:ax-map-get-kw dr "assumptions"))
      ;; Offline verify-proof-evidence succeeds with valid premise-witness
      (let* ((ev (m "declaration-digest" (axv:ax-map-get-kw dr "declaration-digest")
                    "z3-version" (s "4.8.12")
                    "verdict" (k "allow")
                    "script-digests" (axv:ax-map-get-kw dr "script-digests")
                    "premise-witness" wit-map))
             (vr (axsmt:verify-proof-evidence pw-decl ev :expected-z3-version "4.8.12")))
        (assert-ax-equal (k "allow") (axv:ax-map-get-kw vr "verdict"))
        (assert-ax-equal wit-map (axv:ax-map-get-kw vr "premise-witness"))
        (assert-ax-equal (v (s "Unbounded mathematical integers")) (axv:ax-map-get-kw vr "assumptions")))
      ;; Offline verify-proof-evidence fails closed when premise-witness missing on :allow
      (let ((ev-missing (m "declaration-digest" (axv:ax-map-get-kw dr "declaration-digest")
                           "z3-version" (s "4.8.12")
                           "verdict" (k "allow")
                           "script-digests" (axv:ax-map-get-kw dr "script-digests"))))
        (assert-axiom-error (:invalid :reason "missing-premise-witness")
          (axsmt:verify-proof-evidence pw-decl ev-missing :expected-z3-version "4.8.12")))
      ;; Offline verify-proof-evidence rejects non-map premise-witness
      (let ((ev-bad (m "declaration-digest" (axv:ax-map-get-kw dr "declaration-digest")
                       "z3-version" (s "4.8.12")
                       "verdict" (k "allow")
                       "script-digests" (axv:ax-map-get-kw dr "script-digests")
                       "premise-witness" (s "not-a-map"))))
        (assert-axiom-error (:invalid :reason "malformed-evidence")
          (axsmt:verify-proof-evidence pw-decl ev-bad :expected-z3-version "4.8.12"))))
    ;; Premise phase returning sat without a valid model map -> :operational :malformed-model (exit 5)
    (let* ((suite (m "id" (s "s-pw-bad") "declarations" (v pw-decl)))
           (fake-missing (lambda (q)
                           (if (axv:kw-is (axv:ax-map-get-kw q "phase") nil "premise")
                               (m "status" (k "sat"))
                               (m "status" (k "unsat")))))
           (rep (axsmt:evaluate-suite suite :solve-fn fake-missing :z3-version "4.8.12" :admission-p t))
           (dr (svref (axv:ax-vec-items (axv:ax-map-get-kw rep "declarations")) 0)))
      (assert-ax-equal (k "operational") (axv:ax-map-get-kw rep "verdict"))
      (assert-ax-equal (i 5) (axv:ax-map-get-kw rep "exit-code"))
      (assert-ax-equal (k "malformed-model") (axv:ax-map-get-kw dr "reason")))
    ;; Unpinned S7 admission branch preserves assumptions and attaches premise-witness = nil
    (let* ((suite (m "id" (s "s-pw-s7") "declarations" (v pw-decl)))
           (rep (axsmt:evaluate-suite suite :solve-fn nil :z3-version nil :admission-p t))
           (dr (svref (axv:ax-vec-items (axv:ax-map-get-kw rep "declarations")) 0)))
      (assert-ax-equal (k "defer") (axv:ax-map-get-kw rep "verdict"))
      (assert-ax-equal (k "unpinned-solver") (axv:ax-map-get-kw rep "reason"))
      (assert-true (axv:ax-map-contains-kw? dr "premise-witness"))
      (assert-ax-equal axv:+nil+ (axv:ax-map-get-kw dr "premise-witness"))
      (assert-ax-equal (v (s "Unbounded mathematical integers")) (axv:ax-map-get-kw dr "assumptions")))))

;;; ------------------------------------------------------------------
;;; 8. Obligation Evidence-Class Metadata, Lang-Spec & Kernel Paths

(deftest spec0020-evidence-classes-lang-spec-and-kernel-paths
  ;; Verify all 13 obligation kinds map to exact :obligation/evidence-class & :obligation/bounded?
  (let* ((sys (make-legacy-sys))
         (conc (m "initial" (s "c-idle") "states" (v (s "c-idle") (s "c-busy"))
                  "projection" (v (v (s "c-idle") (s "idle")) (v (s "c-busy") (s "busy")))))
         (camp (m "through" (i 1)
                  "controls" (v (m "id" (s "c1") "inputs" (v (s "start"))
                                   "expect" (v (s "rejected") (s "idle"))))))
         (rel (m "schema/version" (i 1) "id" (s "r1")
                 "domains" (m "x" (v (i 1))) "observations" (m "y" (k "int"))
                 "invariants" (v (m "id" (s "i1") "assert" (v (k "=") (k "y") (k "x"))))))
         (decl (m "kind" (k "proof") "id" (s "p1") "sorts" (m "x" (k "int"))
                  "premise" (v (k ">") (k "x") (i 0)) "conclusion" (v (k ">=") (k "x") (i 0))))
         (harness (m "schema/version" (i 2)
                     "project/id" (s "synth-classes")
                     "specs" (v (m "id" (s "sp") "revision" (s "r1") "state" (k "review-required")))
                     "invariants" (v (m "id" (k "inv1") "expr" axv:+true+ "severity" (k "deny")))
                     "obligations"
                     (v (m "id" (s "ob-fp") "kind" (k "formal-proof") "declaration" decl)
                        (m "id" (s "ob-fs") "kind" (k "finite-system") "system" sys "observation-kind" (k "obs/fs"))
                        (m "id" (s "ob-fr") "kind" (k "finite-refinement") "model" (s "ob-fs") "concrete" conc "observation-kind" (k "obs/fr"))
                        (m "id" (s "ob-cr") "kind" (k "contract-review") "reviewer" (s "alice") "observation-kind" (k "obs/cr"))
                        (m "id" (s "ob-rt") "kind" (k "relation-table") "relation" rel)
                        (m "id" (s "ob-hs") "kind" (k "history-suite") "model" (s "ob-fs") "campaign" camp "observation-kind" (k "obs/hs"))
                        (m "id" (s "ob-ts") "kind" (k "test-suite") "suite" (s "u") "profile" (s "p"))
                        (m "id" (s "ob-sim") "kind" (k "simulation") "suite" (s "s") "profile" (s "p"))
                        (m "id" (s "ob-prop") "kind" (k "property") "suite" (s "pr") "profile" (s "p"))
                        (m "id" (s "ob-fm") "kind" (k "fault-matrix") "suite" (s "fm") "profile" (s "p"))
                        (m "id" (s "ob-mc") "kind" (k "model-check") "suite" (s "mc") "profile" (s "p"))
                        (m "id" (s "ob-ti") "kind" (k "trace-invariant") "invariant" (k "inv1"))
                        (m "id" (s "ob-hg") "kind" (k "horn-goal") "goal" (v (k "ok"))))
                     "tasks"
                     (v (m "id" (s "t-rev") "spec" (s "sp") "scope" (st (s "src/"))
                           "obligations" (st (s "ob-cr")))
                        (m "id" (s "t-all") "spec" (s "sp") "depends-on" (st (s "t-rev"))
                           "scope" (st (s "src/"))
                           "obligations" (st (s "ob-fp") (s "ob-fs") (s "ob-fr") (s "ob-cr")
                                             (s "ob-rt") (s "ob-hs") (s "ob-ts") (s "ob-sim")
                                             (s "ob-prop") (s "ob-fm") (s "ob-mc") (s "ob-ti")
                                             (s "ob-hg"))))
                     "events" (v)))
         (dec (axh:evaluate-harness harness))
         (obs (axv:ax-map-get-kw dec "obligations"))
         (by-id (make-hash-table :test #'equal)))
    (loop for o across (axv:ax-vec-items obs)
          do (setf (gethash (axv:ax-str-val (axv:ax-map-get-kw o "obligation/id")) by-id) o))
    (dolist (spec '(("ob-fp" "formal-proof" nil)
                    ("ob-fs" "exhaustive-finite-model" nil)
                    ("ob-fr" "finite-refinement" nil)
                    ("ob-cr" "governance-attestation" nil)
                    ("ob-rt" "bounded-observation" t)
                    ("ob-hs" "bounded-observation" t)
                    ("ob-ts" "bounded-observation" t)
                    ("ob-sim" "bounded-observation" t)
                    ("ob-prop" "bounded-observation" t)
                    ("ob-fm" "bounded-observation" t)
                    ("ob-mc" "bounded-observation" t)
                    ("ob-ti" "bounded-observation" t)
                    ("ob-hg" "bounded-observation" t)))
      (let* ((o (gethash (first spec) by-id))
             (exp-cls (k (second spec)))
             (exp-bnd (if (third spec) axv:+true+ axv:+false+)))
        (assert-ax-equal exp-cls (axv:ax-map-get-kw o "obligation/evidence-class"))
        (assert-ax-equal exp-bnd (axv:ax-map-get-kw o "obligation/bounded?")))))
  ;; lang-spec-value includes Spec 0020 catalog metadata
  (let ((ls (axh:lang-spec-value)))
    (assert-true (axv:ax-vec-p (axv:ax-map-get-kw ls "evidence-classes")))
    (assert-equal 5 (axv:ax-count (axv:ax-map-get-kw ls "evidence-classes")))
    (assert-equal 9 (axv:ax-count (axv:ax-map-get-kw ls "exclusion-categories")))
    (assert-ax-equal (i 128) (ax-get-in* ls '("limits" "max-system-invariants")))
    (assert-ax-equal (i 128) (ax-get-in* ls '("limits" "max-exclusions"))))
  ;; +kernel-paths+ protects src/smt.lisp and src/relation.lisp
  (assert-true (axexec:kernel-path-p "src/smt.lisp"))
  (assert-true (axexec:kernel-path-p "src/relation.lisp")))

(deftest spec0020-edge-cases-and-purity
  ;; Zero-variable proof (:sorts {} :premise true :premise-witness? true) extracts empty {} cleanly
  (let* ((zero-decl (m "kind" (k "proof") "id" (s "zero-var-law")
                       "sorts" (m) "premise" axv:+true+ "conclusion" axv:+true+
                       "premise-witness?" axv:+true+))
         (suite (m "id" (s "s-zero") "declarations" (v zero-decl)))
         (fake-zero (lambda (q)
                      (if (axv:kw-is (axv:ax-map-get-kw q "phase") nil "premise")
                          (m "status" (k "sat") "model" (m))
                          (m "status" (k "unsat")))))
         (rep (axsmt:evaluate-suite suite :solve-fn fake-zero :z3-version "4.8.12" :admission-p t))
         (dr (svref (axv:ax-vec-items (axv:ax-map-get-kw rep "declarations")) 0)))
    (assert-ax-equal (k "allow") (axv:ax-map-get-kw rep "verdict"))
    (assert-ax-equal (m) (axv:ax-map-get-kw dr "premise-witness"))
    ;; Offline verify-proof-evidence accepts empty {} map for zero-var proof
    (let* ((ev (m "declaration-digest" (axv:ax-map-get-kw dr "declaration-digest")
                  "z3-version" (s "4.8.12") "verdict" (k "allow")
                  "script-digests" (axv:ax-map-get-kw dr "script-digests")
                  "premise-witness" (m)))
           (vr (axsmt:verify-proof-evidence zero-decl ev :expected-z3-version "4.8.12")))
      (assert-ax-equal (k "allow") (axv:ax-map-get-kw vr "verdict"))
      (assert-ax-equal (m) (axv:ax-map-get-kw vr "premise-witness")))
    ;; Stale evidence (wrong declaration-digest) returns :defer :stale-evidence even without premise-witness
    (let* ((stale-ev (m "declaration-digest" (s (digest-repeat #\f))
                        "z3-version" (s "4.8.12") "verdict" (k "allow")
                        "script-digests" (axv:ax-map-get-kw dr "script-digests")))
           (vr (axsmt:verify-proof-evidence zero-decl stale-ev :expected-z3-version "4.8.12")))
      (assert-ax-equal (k "defer") (axv:ax-map-get-kw vr "verdict"))
      (assert-ax-equal (k "stale-evidence") (axv:ax-map-get-kw vr "reason"))))
  ;; Mutant with :premise-witness? true enables premise model extraction and preserves premise-witness
  (let* ((mut-decl (m "kind" (k "mutant") "id" (s "mut-pw")
                      "sorts" (m "x" (k "int"))
                      "premise" (v (k ">=") (k "x") (i 0))
                      "conclusion" (v (k ">") (k "x") (i 10))
                      "premise-witness?" axv:+true+))
         (q-prem (first (axsmt:compile-declaration-queries mut-decl)))
         (suite (m "id" (s "s-mut") "declarations" (v mut-decl)))
         (fake-mut (lambda (q)
                     (if (axv:kw-is (axv:ax-map-get-kw q "phase") nil "premise")
                         (m "status" (k "sat") "model" (m "x" (i 0)))
                         (m "status" (k "sat") "model" (m "x" (i 5))))))
         (rep (axsmt:evaluate-suite suite :solve-fn fake-mut :z3-version "4.8.12" :admission-p t))
         (dr (svref (axv:ax-vec-items (axv:ax-map-get-kw rep "declarations")) 0)))
    (assert-ax-equal axv:+true+ (axv:ax-map-get-kw q-prem "extract-model?"))
    (assert-ax-equal (k "allow") (axv:ax-map-get-kw rep "verdict"))
    (assert-ax-equal (m "x" (i 0)) (axv:ax-map-get-kw dr "premise-witness"))
    (assert-ax-equal (m "x" (i 5)) (axv:ax-map-get-kw dr "model")))
  ;; Stale 5-tuple receipt against 4-tuple contract -> :defer :stale-contract; mixed arity -> :invalid
  (let* ((leg (make-legacy-sys))
         (c-dig (s (axc:digest leg)))
         (old-dig (s (digest-repeat #\c)))
         (s-dig (s (digest-repeat #\d)))
         (five-rows (axv:ax-map-get-kw (make-complete-effects-sys) "transitions"))
         (stale-rep (axsys:check leg (v (v old-dig s-dig (s "idle") five-rows))
                                 :contract c-dig :subject s-dig :bound t))
         (mixed-rows (v (v (s "idle") (s "start") (s "ok") (s "busy"))
                        (v (s "idle") (s "stop") (s "rejected") (s "idle") (v)))))
    (assert-ax-equal (k "defer") (axv:ax-map-get-kw stale-rep "result"))
    (assert-ax-equal (k "stale-contract") (axv:ax-map-get-kw stale-rep "reason"))
    (assert-axiom-error (:invalid :reason "invalid-transition-arity")
      (axsys:check leg (v (v old-dig s-dig (s "idle") mixed-rows))
                   :contract c-dig :subject s-dig :bound t)))
  ;; Strict purity check on T2 pure core modules (zero I/O, zero host eval/load/compile)
  (dolist (rel '("src/system.lisp" "src/histories.lisp" "src/smt.lisp" "src/harness.lisp"))
    (let ((src (read-file-utf8 rel)))
      (dolist (banned '("sb-ext:run-program" "uiop:" "with-open-file" "(open "
                        "(eval " "(cl:eval" "(load " "(compile "))
        (assert-false (search banned src :test #'char-equal)
                      (format nil "Banned impure form ~A found in ~A" banned rel))))))
