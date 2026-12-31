;;;; Pure Common Lisp unit tests for Spec 0021 — T2 Pure Architecture &
;;;; Declarative Failure Injection Kernel.
;;;; Covers: C4 :architecture validation & conditional digest pinning,
;;;; two-pass validate-harness! ordering, BFS shortest replay & unreachable
;;;; direct replay, requirement-violated diffing, history/refinement/fault/
;;;; relation/formal-proof failure projection & C4 component routing,
;;;; :fault-injection static validation, pre-staleness wire validation,
;;;; Option-A trailing-step verification, tolerance/recovery with ordered
;;;; :effects, lang-spec catalog, and kernel-path protection.

(in-package #:axiom.test)

;;; ------------------------------------------------------------------
;;; Fixtures

(defun make-s21-failover-sys (&key (with-effects t) (with-unreachable nil))
  (let* ((states (if with-unreachable
                     (v (s "serving") (s "down") (s "waiting") (s "quarantined"))
                     (v (s "serving") (s "down") (s "waiting"))))
         (inputs (v (s "serve") (s "crash") (s "wait") (s "promote")))
         (outputs (v (s "ok") (s "err") (s "rejected")))
         (transitions
           (if with-effects
               (let ((base (list
                            (v (s "serving") (s "serve")   (s "ok")       (s "serving") (v (s "reply")))
                            (v (s "serving") (s "crash")   (s "err")      (s "down")    (v (s "audit")))
                            (v (s "serving") (s "wait")    (s "rejected") (s "serving") (v))
                            (v (s "serving") (s "promote") (s "rejected") (s "serving") (v))
                            (v (s "down")    (s "serve")   (s "rejected") (s "down")    (v))
                            (v (s "down")    (s "crash")   (s "rejected") (s "down")    (v))
                            (v (s "down")    (s "wait")    (s "ok")       (s "waiting") (v (s "audit")))
                            (v (s "down")    (s "promote") (s "rejected") (s "down")    (v))
                            (v (s "waiting") (s "serve")   (s "rejected") (s "waiting") (v))
                            (v (s "waiting") (s "crash")   (s "rejected") (s "waiting") (v))
                            (v (s "waiting") (s "wait")    (s "rejected") (s "waiting") (v))
                            (v (s "waiting") (s "promote") (s "ok")       (s "serving") (v (s "wal") (s "reply"))))))
                 (if with-unreachable
                     (axv:seq->ax-vec
                      (append base
                              (list
                               (v (s "quarantined") (s "serve")   (s "rejected") (s "quarantined") (v))
                               (v (s "quarantined") (s "crash")   (s "rejected") (s "quarantined") (v))
                               (v (s "quarantined") (s "wait")    (s "rejected") (s "quarantined") (v))
                               (v (s "quarantined") (s "promote") (s "rejected") (s "quarantined") (v)))))
                     (axv:seq->ax-vec base)))
               (let ((base (list
                            (v (s "serving") (s "serve")   (s "ok")       (s "serving"))
                            (v (s "serving") (s "crash")   (s "err")      (s "down"))
                            (v (s "serving") (s "wait")    (s "rejected") (s "serving"))
                            (v (s "serving") (s "promote") (s "rejected") (s "serving"))
                            (v (s "down")    (s "serve")   (s "rejected") (s "down"))
                            (v (s "down")    (s "crash")   (s "rejected") (s "down"))
                            (v (s "down")    (s "wait")    (s "ok")       (s "waiting"))
                            (v (s "down")    (s "promote") (s "rejected") (s "down"))
                            (v (s "waiting") (s "serve")   (s "rejected") (s "waiting"))
                            (v (s "waiting") (s "crash")   (s "rejected") (s "waiting"))
                            (v (s "waiting") (s "wait")    (s "rejected") (s "waiting"))
                            (v (s "waiting") (s "promote") (s "ok")       (s "serving")))))
                 (if with-unreachable
                     (axv:seq->ax-vec
                      (append base
                              (list
                               (v (s "quarantined") (s "serve")   (s "rejected") (s "quarantined"))
                               (v (s "quarantined") (s "crash")   (s "rejected") (s "quarantined"))
                               (v (s "quarantined") (s "wait")    (s "rejected") (s "quarantined"))
                               (v (s "quarantined") (s "promote") (s "rejected") (s "quarantined")))))
                     (axv:seq->ax-vec base)))))
         (sys (m "states" states
                 "inputs" inputs
                 "outputs" outputs
                 "initial" (s "serving")
                 "transitions" transitions
                 "requirements"
                 (v (m "id" (s "recover-promotion")
                       "kind" (k "possible")
                       "trace" (v (v (s "crash") (s "err"))
                                  (v (s "wait") (s "ok"))
                                  (v (s "promote") (s "ok")))
                       "end" (s "serving"))
                    (m "id" (s "no-promote-while-down")
                       "kind" (k "forbidden")
                       "trace" (v (v (s "crash") (s "err"))
                                  (v (s "promote") (s "ok"))))))))
    (if with-effects
        (axv:ax-map-merge
         sys
         (m "rejections" (v (s "rejected"))
            "effects" (v (s "wal") (s "audit") (s "reply"))))
        sys)))

(defun make-s21-arch (&key model extra-obligations)
  (let* ((c1 (m "id" (s "router")
                "name" (s "Request Router")
                "purpose" (s "Routes live client traffic")
                "caller" (s "Client")
                "relationship" (s "Sends serve requests")
                "inputs" (v (s "serve"))
                "code" (m "file" (s "src/router.py")
                          "symbol" (s "Router.serve")
                          "lines" (s "L10-L42"))))
         (c2 (m "id" (s "failover")
                "name" (s "Failover Controller")
                "purpose" (s "Handles crash, wait, and promotion lifecycle")
                "caller" (s "Monitor")
                "relationship" (s "Drives failover transitions")
                "inputs" (v (s "crash") (s "wait") (s "promote"))
                "code" (m "file" (s "src/failover.py")
                          "symbol" (s "FailoverController.promote")
                          "lines" (s "L55"))))
         (c2 (if extra-obligations
                 (axv:ax-map-assoc-kw c2 "obligations" extra-obligations)
                 c2))
         (arch (m "system" (m "name" (s "FailoverKV")
                              "purpose" (s "Replicated key-value control plane"))
                  "container" (m "name" (s "Coordinator")
                                 "technology" (s "Python")
                                 "purpose" (s "Manages leader election and routing"))
                  "components" (v c1 c2))))
    (if model
        (axv:ax-map-assoc-kw arch "model" (s model))
        arch)))

(defun make-s21-campaign (&key (with-effects t) (require-cov nil) (req-kinds nil))
  (let* ((sc-detect
           (m "id" (s "detect-bad-promote")
              "fault-kind" (k "wrong-reply")
              "mode" (k "detect-fault")
              "inputs" (v (s "crash") (s "wait") (s "promote") (s "serve"))
              "inject-at" (i 3)
              "component" (s "failover")
              "expect-fault" (if with-effects
                                 (v (s "rejected") (s "waiting") (v))
                                 (v (s "rejected") (s "waiting")))
              "description" (s "Inject rejected promotion at step 3 and verify trailing step 4")))
         (sc-tolerate
           (m "id" (s "tolerate-serve-retry")
              "fault-kind" (k "effect-leak")
              "mode" (k "tolerate-fault")
              "inputs" (v (s "serve") (s "crash"))
              "inject-at" (i 1)
              "component" (s "router")
              "expect-recovery" (if with-effects
                                    (v (v (s "ok") (s "serving") (v (s "reply")))
                                       (v (s "err") (s "down") (v (s "audit"))))
                                    (v (v (s "ok") (s "serving"))
                                       (v (s "err") (s "down"))))))
         (camp (m "scenarios" (v sc-detect sc-tolerate))))
    (when require-cov
      (setf camp (axv:ax-map-assoc-kw camp "require-component-coverage?" axv:+true+)))
    (when req-kinds
      (setf camp (axv:ax-map-assoc-kw camp "required-fault-kinds" req-kinds)))
    camp))

(defun make-s21-harness (&key (sys (make-s21-failover-sys))
                              (arch nil arch-p)
                              (campaign nil camp-p)
                              (fault-first nil)
                              (events (v))
                              (candidate nil cand-p)
                              (binding :bound))
  (let* ((behavior-ob (let ((ob (m "id" (s "behavior")
                                   "kind" (k "finite-system")
                                   "system" sys
                                   "observation-kind" (k "system/model"))))
                        (if binding
                            (axv:ax-map-assoc-kw ob "binding" (k (string-downcase (symbol-name binding))))
                            ob)))
         (fault-ob (when camp-p
                     (m "id" (s "faults")
                        "kind" (k "fault-injection")
                        "model" (s "behavior")
                        "campaign" campaign
                        "observation-kind" (k "system/faults"))))
         (obs (cond
                ((and fault-ob fault-first) (v fault-ob behavior-ob))
                (fault-ob (v behavior-ob fault-ob))
                (t (v behavior-ob))))
         (ob-ids (if fault-ob (st (s "behavior") (s "faults")) (st (s "behavior"))))
         (h (m "schema/version" (i 2)
               "project/id" (s "failover-kv")
               "specs" (v (m "id" (s "spec-1") "revision" (s "r1") "state" (k "accepted")))
               "tasks" (v (m "id" (s "check") "spec" (s "spec-1")
                             "scope" (st (s "src/"))
                             "obligations" ob-ids))
               "obligations" obs
               "rules" (v)
               "invariants" (v)
               "gates" (v)
               "events" events)))
    (when arch-p
      (setf h (axv:ax-map-assoc-kw h "architecture" arch)))
    (when cand-p
      (setf h (axv:ax-map-assoc-kw h "candidate" candidate)))
    h))

(defun make-obs-event (id kind rows &key (complete? nil comp-p))
  (let ((payload (m "kind" (k kind) "rows" rows)))
    (when comp-p
      (setf payload (axv:ax-map-assoc-kw payload "complete?" complete?)))
    (m "id" (s id) "type" (k "observation-recorded") "payload" payload)))

;;; ------------------------------------------------------------------
;;; 1. Architecture Schema, Code Pointers, Routing & Conditional Digest Pinning

(deftest spec0021-architecture-validation-and-digest-pinning
  (let* ((sys (make-s21-failover-sys))
         (h-no-arch (make-s21-harness :sys sys))
         (h-with-arch (make-s21-harness :sys sys :arch (make-s21-arch)))
         (d-no-arch (axh:evaluate-harness h-no-arch))
         (d-with-arch (axh:evaluate-harness h-with-arch)))
    ;; Legacy harness omits :architecture from canonical-contract-basis and evaluate-harness output
    (assert-false (axv:ax-map-contains-kw? (axh:canonical-contract-basis h-no-arch) "architecture"))
    (assert-false (axv:ax-map-contains-kw? d-no-arch "architecture"))
    ;; Architecture harness pins :architecture into canonical-contract-basis and evaluate-harness output
    (assert-true (axv:ax-map-contains-kw? (axh:canonical-contract-basis h-with-arch) "architecture"))
    (assert-true (axv:ax-map-contains-kw? d-with-arch "architecture"))
    (assert-not-ax-equal (axv:ax-map-get-kw d-no-arch "contract/digest")
                         (axv:ax-map-get-kw d-with-arch "contract/digest"))
    ;; Editing :code pointer changes contract/digest deterministically
    (let* ((arch2 (ax-assoc-in (make-s21-arch) '("components" 0 "code" "lines") (s "L10-L43")))
           (h2 (make-s21-harness :sys sys :arch arch2))
           (d2 (axh:evaluate-harness h2)))
      (assert-not-ax-equal (axv:ax-map-get-kw d-with-arch "contract/digest")
                           (axv:ax-map-get-kw d2 "contract/digest")))
    ;; Explicit :architecture nil fails closed
    (assert-axiom-error (:invalid)
      (axh:validate-harness! (axv:ax-map-assoc-kw h-no-arch "architecture" axv:+nil+)))
    ;; Empty :components fails closed with :invalid-components
    (assert-axiom-error (:invalid :reason "invalid-components")
      (axarch:validate-architecture!
       (axv:ax-map-assoc-kw (make-s21-arch) "components" (v)) h-no-arch))
    ;; > 64 components fails closed with :invalid-components
    (let ((too-many (axv:seq->ax-vec
                     (loop for idx from 1 to 65
                           collect (m "id" (s (format nil "c~D" idx))
                                      "name" (s (format nil "Comp ~D" idx))
                                      "purpose" (s "p")
                                      "caller" (s "u")
                                      "relationship" (s "r")
                                      "inputs" (v (s (format nil "in-~D" idx))))))))
      (assert-axiom-error (:invalid :reason "invalid-components")
        (axarch:validate-architecture!
         (axv:ax-map-assoc-kw (make-s21-arch) "components" too-many) h-no-arch)))
    ;; Duplicate component :id
    (let ((dup-id (ax-assoc-in (make-s21-arch) '("components" 1 "id") (s "router"))))
      (assert-axiom-error (:invalid :reason "duplicate-component-id")
        (axarch:validate-architecture! dup-id h-no-arch)))
    ;; Duplicate component :name
    (let ((dup-name (ax-assoc-in (make-s21-arch) '("components" 1 "name") (s "Request Router"))))
      (assert-axiom-error (:invalid :reason "duplicate-component-name")
        (axarch:validate-architecture! dup-name h-no-arch)))
    ;; Empty component :inputs
    (let ((empty-in (ax-assoc-in (make-s21-arch) '("components" 0 "inputs") (v))))
      (assert-axiom-error (:invalid :reason "empty-component-inputs")
        (axarch:validate-architecture! empty-in h-no-arch)))
    ;; Duplicate input within one component
    (let ((dup-in (ax-assoc-in (make-s21-arch) '("components" 0 "inputs") (v (s "serve") (s "serve")))))
      (assert-axiom-error (:invalid :reason "duplicate-component-input")
        (axarch:validate-architecture! dup-in h-no-arch)))
    ;; Ambiguous owner across two components
    (let ((ambig-in (ax-assoc-in (make-s21-arch) '("components" 1 "inputs") (v (s "serve") (s "crash") (s "wait") (s "promote")))))
      (assert-axiom-error (:invalid :reason "ambiguous-component-owner")
        (axarch:validate-architecture! ambig-in h-no-arch)))
    ;; Unknown component input vs target :finite-system
    (let ((unk-in (ax-assoc-in (make-s21-arch) '("components" 0 "inputs") (v (s "serve") (s "ghost")))))
      (assert-axiom-error (:invalid :reason "unknown-component-input")
        (axarch:validate-architecture! unk-in h-no-arch)))
    ;; Missing component owner for a system input (deterministic declaration order)
    (let ((miss-in (ax-assoc-in (make-s21-arch) '("components" 1 "inputs") (v (s "crash")))))
      (assert-axiom-error (:invalid :reason "missing-component-owner")
        (axarch:validate-architecture! miss-in h-no-arch)))
    ;; Unknown and duplicate component :obligations
    (let ((unk-ob (make-s21-arch :extra-obligations (v (s "nonexistent"))))
          (dup-ob (make-s21-arch :extra-obligations (v (s "behavior") (s "behavior")))))
      (assert-axiom-error (:invalid :reason "unknown-component-obligation")
        (axarch:validate-architecture! unk-ob h-no-arch))
      (assert-axiom-error (:invalid :reason "duplicate-component-obligation")
        (axarch:validate-architecture! dup-ob h-no-arch)))
    ;; Code pointer validation (:file, :symbol, :lines)
    (dolist (bad-file '("/etc/passwd" "src/a/" "src//a.py" "src/../a.py" "src/./a.py"
                        "src\\a.py" "C:a.py" "   " ""))
      (let ((bad (ax-assoc-in (make-s21-arch) '("components" 0 "code" "file") (s bad-file))))
        (assert-axiom-error (:invalid :reason "invalid-code-path")
          (axarch:validate-architecture! bad h-no-arch))))
    (let ((too-long (make-string 513 :initial-element #\a)))
      (assert-axiom-error (:invalid :reason "invalid-code-path")
        (axarch:validate-architecture!
         (ax-assoc-in (make-s21-arch) '("components" 0 "code" "file") (s too-long)) h-no-arch)))
    (dolist (bad-sym '("" " " "foo bar" "<script>" "a\"b" "a'b" "a`b" "a&b"))
      (let ((bad (ax-assoc-in (make-s21-arch) '("components" 0 "code" "symbol") (s bad-sym))))
        (assert-axiom-error (:invalid :reason "invalid-code-symbol")
          (axarch:validate-architecture! bad h-no-arch))))
    (dolist (bad-lines (list (s "L0") (s "L01") (s "L10-L5") (s "10-20")
                             (s "L10-20") (s "L10-L20-L30") (s "L1 ")
                             (s "L999999999999999999999") axv:+nil+))
      (let ((bad (ax-assoc-in (make-s21-arch) '("components" 0 "code" "lines") bad-lines)))
        (assert-axiom-error (:invalid :reason "invalid-code-lines")
          (axarch:validate-architecture! bad h-no-arch))))
    ;; Valid single-line and equal-bounds :lines pass
    (assert-true (axarch:validate-architecture!
                  (ax-assoc-in (make-s21-arch) '("components" 0 "code" "lines") (s "L10-L10"))
                  h-no-arch))
    ;; :model resolution (unknown model, ambiguous multiple models, explicit disambiguation, 0 models)
    (assert-axiom-error (:invalid :reason "unknown-architecture-model")
      (axarch:validate-architecture! (make-s21-arch :model "missing") h-no-arch))
    (let* ((ob2 (m "id" (s "behavior-2") "kind" (k "finite-system")
                   "system" sys "observation-kind" (k "system/model2") "binding" (k "bound")))
           (h-two (axv:ax-map-assoc-kw
                   (axv:ax-map-assoc-kw h-no-arch "obligations"
                                        (v (axsys:item (axv:ax-map-get-kw h-no-arch "obligations") 0) ob2))
                   "tasks" (v (m "id" (s "check") "spec" (s "spec-1")
                                 "scope" (st (s "src/"))
                                 "obligations" (st (s "behavior") (s "behavior-2")))))))
      (assert-axiom-error (:invalid :reason "ambiguous-architecture-model")
        (axarch:validate-architecture! (make-s21-arch) h-two))
      (assert-true (axarch:validate-architecture! (make-s21-arch :model "behavior-2") h-two)))
    (let ((h-zero (m "schema/version" (i 2) "project/id" (s "no-sys")
                     "specs" (v (m "id" (s "s1") "revision" (s "r1") "state" (k "accepted")))
                     "tasks" (v (m "id" (s "t1") "spec" (s "s1") "scope" (st (s "src/"))
                                   "obligations" (st (s "ob1"))))
                     "obligations" (v (m "id" (s "ob1") "kind" (k "test-suite")
                                         "suite" (s "u") "profile" (s "d")))
                     "rules" (v) "invariants" (v) "gates" (v) "events" (v))))
      (assert-true (axarch:validate-architecture! (make-s21-arch) h-zero)))))

;;; ------------------------------------------------------------------
;;; 2. Two-Pass validate-harness! Ordering & Legacy Binding Forbidden

(deftest spec0021-two-pass-validation-and-legacy-binding-forbidden
  (let* ((sys (make-s21-failover-sys))
         (camp (make-s21-campaign :require-cov t
                                  :req-kinds (v (k "wrong-reply") (k "effect-leak"))))
         ;; :fault-injection listed BEFORE :finite-system validates cleanly
         (h-ok (make-s21-harness :sys sys :arch (make-s21-arch) :campaign camp :fault-first t)))
    (assert-true (axh:validate-harness! h-ok))
    ;; :fault-injection listed BEFORE a malformed :finite-system fails closed :invalid (never exit 5)
    (let* ((bad-sys (axv:ax-map-assoc-kw sys "transitions" (v)))
           (h-bad (make-s21-harness :sys bad-sys :arch (make-s21-arch) :campaign camp :fault-first t)))
      (assert-axiom-error (:invalid)
        (axh:validate-harness! h-bad))
      ;; Direct validate-architecture! on raw harness with bad system also fails closed :invalid
      (assert-axiom-error (:invalid)
        (axarch:validate-architecture! (make-s21-arch) h-bad)))
    ;; :fault-injection referencing a :finite-system with :binding :legacy -> :legacy-binding-forbidden
    (let ((h-leg (make-s21-harness :sys sys :arch (make-s21-arch) :campaign camp :binding :legacy)))
      (assert-axiom-error (:invalid :reason "legacy-binding-forbidden")
        (axh:validate-harness! h-leg)))
    ;; Duplicate observation-kind between :finite-system and :fault-injection fails closed
    (let* ((bad-ob (m "id" (s "faults") "kind" (k "fault-injection")
                      "model" (s "behavior") "campaign" camp
                      "observation-kind" (k "system/model")))
           (h-dup (axv:ax-map-assoc-kw h-ok "obligations"
                                       (v (axsys:item (axv:ax-map-get-kw h-ok "obligations") 1) bad-ob))))
      (assert-axiom-error (:invalid)
        (axh:validate-harness! h-dup)))))

;;; ------------------------------------------------------------------
;;; 3. Declarative Failure Injection Static Validation & Evaluation

(deftest spec0021-fault-campaign-static-validation
  (let* ((sys (make-s21-failover-sys :with-effects t))
         (h (make-s21-harness :sys sys :arch (make-s21-arch)))
         (arch-idx (nth-value 1 (axarch:validate-architecture! (make-s21-arch) h)))
         (camp (make-s21-campaign :with-effects t)))
    ;; Valid campaign passes
    (assert-true (axfault:validate-fault-campaign! sys camp arch-idx))
    ;; Empty scenarios
    (assert-axiom-error (:invalid :reason "invalid-fault-scenarios")
      (axfault:validate-fault-campaign! sys (m "scenarios" (v)) arch-idx))
    ;; Duplicate scenario ID
    (let ((sc0 (axsys:item (axv:ax-map-get-kw camp "scenarios") 0)))
      (assert-axiom-error (:invalid :reason "duplicate-fault-scenario-id")
        (axfault:validate-fault-campaign! sys (m "scenarios" (v sc0 sc0)) arch-idx)))
    ;; Unknown fault kind & mode
    (assert-axiom-error (:invalid :reason "invalid-fault-kind")
      (axfault:validate-fault-campaign!
       sys (ax-assoc-in camp '("scenarios" 0 "fault-kind") (k "cosmic-ray")) arch-idx))
    (assert-axiom-error (:invalid :reason "invalid-fault-mode")
      (axfault:validate-fault-campaign!
       sys (ax-assoc-in camp '("scenarios" 0 "mode") (k "ignore-fault")) arch-idx))
    ;; Invalid inject-at (0 or > len)
    (assert-axiom-error (:invalid :reason "invalid-inject-at")
      (axfault:validate-fault-campaign!
       sys (ax-assoc-in camp '("scenarios" 0 "inject-at") (i 0)) arch-idx))
    (assert-axiom-error (:invalid :reason "invalid-inject-at")
      (axfault:validate-fault-campaign!
       sys (ax-assoc-in camp '("scenarios" 0 "inject-at") (i 5)) arch-idx))
    ;; :detect-fault missing :expect-fault or supplying :expect-recovery
    (let ((sc0 (axsys:item (axv:ax-map-get-kw camp "scenarios") 0)))
      (assert-axiom-error (:invalid :reason "invalid-fault-mode-fields")
        (axfault:validate-fault-campaign!
         sys (m "scenarios" (v (axv:ax-map-dissoc-kw sc0 "expect-fault"))) arch-idx))
      (assert-axiom-error (:invalid :reason "invalid-fault-mode-fields")
        (axfault:validate-fault-campaign!
         sys (m "scenarios" (v (axv:ax-map-assoc-kw sc0 "expect-recovery" (v (v (s "ok") (s "serving") (v)))))) arch-idx)))
    ;; :tolerate-fault wrong recovery length or supplying :expect-fault
    (let ((sc1 (axsys:item (axv:ax-map-get-kw camp "scenarios") 1)))
      (assert-axiom-error (:invalid :reason "invalid-recovery-length")
        (axfault:validate-fault-campaign!
         sys (m "scenarios" (v (axv:ax-map-assoc-kw sc1 "expect-recovery" (v (v (s "ok") (s "serving") (v (s "reply"))))))) arch-idx))
      (assert-axiom-error (:invalid :reason "invalid-fault-mode-fields")
        (axfault:validate-fault-campaign!
         sys (m "scenarios" (v (axv:ax-map-assoc-kw sc1 "expect-fault" (v (s "err") (s "down") (v))))) arch-idx)))
    ;; No-op :detect-fault (:expect-fault == healthy outcome at inject-at)
    (assert-axiom-error (:invalid :reason "noop-fault-scenario")
      (axfault:validate-fault-campaign!
       sys (ax-assoc-in camp '("scenarios" 0 "expect-fault") (v (s "ok") (s "serving") (v (s "wal") (s "reply")))) arch-idx))
    ;; :component mismatch (wrong owner or unknown component)
    (assert-axiom-error (:invalid :reason "fault-component-mismatch")
      (axfault:validate-fault-campaign!
       sys (ax-assoc-in camp '("scenarios" 0 "component") (s "router")) arch-idx))
    (assert-axiom-error (:invalid :reason "fault-component-mismatch")
      (axfault:validate-fault-campaign!
       sys (ax-assoc-in camp '("scenarios" 0 "component") (s "ghost")) arch-idx))
    ;; :require-component-coverage? validation & uncovered component check
    (assert-axiom-error (:invalid :reason "invalid-component-coverage-flag")
      (axfault:validate-fault-campaign!
       sys (axv:ax-map-assoc-kw camp "require-component-coverage?" (s "yes")) arch-idx))
    (assert-axiom-error (:invalid :reason "missing-architecture")
      (axfault:validate-fault-campaign!
       sys (axv:ax-map-assoc-kw camp "require-component-coverage?" axv:+true+) nil))
    (let ((only-failover (m "scenarios" (v (axsys:item (axv:ax-map-get-kw camp "scenarios") 0))
                            "require-component-coverage?" axv:+true+)))
      (assert-axiom-error (:invalid :reason "uncovered-fault-component")
        (axfault:validate-fault-campaign! sys only-failover arch-idx)))
    ;; :required-fault-kinds checks
    (assert-axiom-error (:invalid :reason "duplicate-required-fault-kind")
      (axfault:validate-fault-campaign!
       sys (axv:ax-map-assoc-kw camp "required-fault-kinds" (v (k "wrong-reply") (k "wrong-reply"))) arch-idx))
    (assert-axiom-error (:invalid :reason "missing-fault-kind")
      (axfault:validate-fault-campaign!
       sys (axv:ax-map-assoc-kw camp "required-fault-kinds" (v (k "wrong-reply") (k "partition"))) arch-idx))
    ;; Step budget exceeded (> 4096 total steps across baseline + injected)
    (let* ((big-inputs (axv:seq->ax-vec (loop repeat 32 collect (s "serve"))))
           (big-scs (axv:seq->ax-vec
                     (loop for idx from 1 to 65
                           collect (m "id" (s (format nil "sc-~D" idx))
                                      "fault-kind" (k "wrong-reply")
                                      "mode" (k "detect-fault")
                                      "inputs" big-inputs
                                      "inject-at" (i 1)
                                      "expect-fault" (v (s "err") (s "serving") (v)))))))
      (assert-axiom-error (:invalid :reason "fault-step-budget-exceeded")
        (axfault:validate-fault-campaign! sys (m "scenarios" big-scs) arch-idx)))))

(deftest spec0021-fault-injection-evaluation-and-trailing-steps
  (let* ((sys (make-s21-failover-sys :with-effects t))
         (arch (make-s21-arch))
         (camp (make-s21-campaign :with-effects t :require-cov t
                                  :req-kinds (v (k "wrong-reply") (k "effect-leak"))))
         (h-base (make-s21-harness :sys sys :arch arch :campaign camp))
         (arch-idx (nth-value 1 (axarch:validate-architecture! arch h-base)))
         (cdig (s (axc:digest (axh:canonical-contract-basis h-base))))
         (sdig (s (digest-repeat #\a)))
         (old-cdig (s (digest-repeat #\b)))
         (old-sdig (s (digest-repeat #\c)))
         ;; Healthy baseline for detect-bad-promote: [crash wait promote serve]
         (det-base (v (v (s "serving") (s "crash")   (s "err") (s "down")    (v (s "audit")))
                      (v (s "down")    (s "wait")    (s "ok")  (s "waiting") (v (s "audit")))
                      (v (s "waiting") (s "promote") (s "ok")  (s "serving") (v (s "wal") (s "reply")))
                      (v (s "serving") (s "serve")   (s "ok")  (s "serving") (v (s "reply")))))
         ;; Passing injected for detect-bad-promote:
         ;; step 3 matches :expect-fault -> [rejected waiting []]
         ;; step 4 (trailing!) matches declared healthy table[(waiting, serve)] -> [rejected waiting []]!
         (det-inj-ok (v (v (s "serving") (s "crash")   (s "err")      (s "down")    (v (s "audit")))
                        (v (s "down")    (s "wait")    (s "ok")       (s "waiting") (v (s "audit")))
                        (v (s "waiting") (s "promote") (s "rejected") (s "waiting") (v))
                        (v (s "waiting") (s "serve")   (s "rejected") (s "waiting") (v))))
         ;; Trailing step 4 mismatch in :detect-fault (Option-A check!)
         (det-inj-bad-trail (v (v (s "serving") (s "crash")   (s "err")      (s "down")    (v (s "audit")))
                               (v (s "down")    (s "wait")    (s "ok")       (s "waiting") (v (s "audit")))
                               (v (s "waiting") (s "promote") (s "rejected") (s "waiting") (v))
                               (v (s "waiting") (s "serve")   (s "ok")       (s "serving") (v (s "reply")))))
         ;; Fault survived at step 3 (matched healthy!)
         (det-inj-survived det-base)
         ;; Wrong fault symptom at step 3 (neither healthy nor expect-fault)
         (det-inj-wrong (v (v (s "serving") (s "crash")   (s "err") (s "down")    (v (s "audit")))
                           (v (s "down")    (s "wait")    (s "ok")  (s "waiting") (v (s "audit")))
                           (v (s "waiting") (s "promote") (s "err") (s "down")    (v))
                           (v (s "down")    (s "serve")   (s "rejected") (s "down") (v))))
         ;; Pre-injection mismatch at step 1
         (det-inj-pre (v (v (s "serving") (s "crash")   (s "ok")       (s "down")    (v (s "audit")))
                         (v (s "down")    (s "wait")    (s "ok")       (s "waiting") (v (s "audit")))
                         (v (s "waiting") (s "promote") (s "rejected") (s "waiting") (v))
                         (v (s "waiting") (s "serve")   (s "rejected") (s "waiting") (v))))
         ;; Healthy baseline & recovery for tolerate-serve-retry: [serve crash]
         (tol-base (v (v (s "serving") (s "serve") (s "ok")  (s "serving") (v (s "reply")))
                      (v (s "serving") (s "crash") (s "err") (s "down")    (v (s "audit")))))
         (tol-inj-ok tol-base)
         ;; Recovery failed via ordered effect leak at step 1
         (tol-inj-leak (v (v (s "serving") (s "serve") (s "ok")  (s "serving") (v (s "wal") (s "reply")))
                          (v (s "serving") (s "crash") (s "err") (s "down")    (v (s "audit"))))))
    ;; 1. Missing subject / missing receipt / stale contract (4-tuple against 5-tuple!) / stale subject
    (let ((r-nosub (axfault:check-fault-injection sys camp cdig nil (v) arch-idx))
          (r-norun (axfault:check-fault-injection sys camp cdig sdig (v) arch-idx))
          (r-stale-4t (axfault:check-fault-injection
                       sys camp cdig sdig
                       (v (v old-cdig sdig
                             (v (v (s "old-sc") (s "baseline")
                                   (v (v (s "a") (s "b") (s "c") (s "d")))))))
                       arch-idx))
          (r-stale-sub (axfault:check-fault-injection
                        sys camp cdig sdig
                        (v (v cdig old-sdig (v)))
                        arch-idx)))
      (assert-ax-equal (k "defer") (axv:ax-map-get-kw r-nosub "result"))
      (assert-ax-equal (k "missing-subject") (axv:ax-map-get-kw r-nosub "reason"))
      (assert-equal 4 (axv:ax-count (axv:ax-map-get-kw r-nosub "missing")))
      (assert-ax-equal (k "defer") (axv:ax-map-get-kw r-norun "result"))
      (assert-ax-equal (k "missing-fault-runs") (axv:ax-map-get-kw r-norun "reason"))
      (assert-ax-equal (k "defer") (axv:ax-map-get-kw r-stale-4t "result"))
      (assert-ax-equal (k "stale-contract") (axv:ax-map-get-kw r-stale-4t "reason"))
      (assert-equal 4 (axv:ax-count (axv:ax-map-get-kw r-stale-4t "missing")))
      (assert-ax-equal (k "defer") (axv:ax-map-get-kw r-stale-sub "result"))
      (assert-ax-equal (k "stale-subject") (axv:ax-map-get-kw r-stale-sub "reason")))
    ;; 2. Wire-format rejections (duplicate run, unknown variant, unexpected scenario, fresh 4-tuple, length/input mismatch)
    (assert-axiom-error (:invalid :reason "invalid-fault-variant")
      (axfault:check-fault-injection
       sys camp cdig sdig (v (v cdig sdig (v (v (s "detect-bad-promote") (s "mutant") det-base)))) arch-idx))
    (assert-axiom-error (:invalid :reason "duplicate-fault-run")
      (axfault:check-fault-injection
       sys camp cdig sdig (v (v cdig sdig (v (v (s "detect-bad-promote") (s "baseline") det-base)
                                             (v (s "detect-bad-promote") (s "baseline") det-base)))) arch-idx))
    (assert-axiom-error (:invalid :reason "unexpected-fault-run")
      (axfault:check-fault-injection
       sys camp cdig sdig (v (v cdig sdig (v (v (s "unknown-sc") (s "baseline") tol-base)))) arch-idx))
    (assert-axiom-error (:invalid :reason "fault-run-length-mismatch")
      (axfault:check-fault-injection
       sys camp cdig sdig (v (v cdig sdig (v (v (s "tolerate-serve-retry") (s "baseline") det-base)))) arch-idx))
    (assert-axiom-error (:invalid :reason "fault-run-input-mismatch")
      (axfault:check-fault-injection
       sys camp cdig sdig
       (v (v cdig sdig (v (v (s "tolerate-serve-retry") (s "baseline")
                             (v (v (s "serving") (s "crash") (s "err") (s "down") (v (s "audit")))
                                (v (s "down") (s "wait") (s "ok") (s "waiting") (v (s "audit"))))))))
       arch-idx))
    (assert-axiom-error (:invalid :reason "invalid-transition-arity")
      (axfault:check-fault-injection
       sys camp cdig sdig
       (v (v cdig sdig (v (v (s "tolerate-serve-retry") (s "baseline")
                             (v (v (s "serving") (s "serve") (s "ok") (s "serving"))
                                (v (s "serving") (s "crash") (s "err") (s "down")))))))
       arch-idx))
    ;; 3. Full passing campaign (:allow :fault-campaign-verified)
    (let* ((ok-runs (v (v (s "detect-bad-promote") (s "baseline") det-base)
                       (v (s "detect-bad-promote") (s "injected") det-inj-ok)
                       (v (s "tolerate-serve-retry") (s "baseline") tol-base)
                       (v (s "tolerate-serve-retry") (s "injected") tol-inj-ok)))
           (rep (axfault:check-fault-injection sys camp cdig sdig (v (v cdig sdig ok-runs)) arch-idx)))
      (assert-ax-equal (k "allow") (axv:ax-map-get-kw rep "result"))
      (assert-ax-equal (k "fault-campaign-verified") (axv:ax-map-get-kw rep "reason"))
      (assert-ax-equal (i 4) (axv:ax-map-get-kw rep "observed"))
      (assert-ax-equal (i 4) (axv:ax-map-get-kw rep "expected"))
      (assert-ax-equal (i 1) (axv:ax-map-get-kw rep "detected"))
      (assert-ax-equal (i 1) (axv:ax-map-get-kw rep "expected-detect"))
      (assert-ax-equal (i 1) (axv:ax-map-get-kw rep "tolerated"))
      (assert-ax-equal (i 1) (axv:ax-map-get-kw rep "expected-tolerate"))
      (assert-false (axv:ax-map-contains-kw? rep "counterexample")))
    ;; 4. Option-A trailing step mismatch in :detect-fault -> :deny :wrong-fault-symptom at step 4
    (let* ((runs (v (v (s "detect-bad-promote") (s "baseline") det-base)
                    (v (s "detect-bad-promote") (s "injected") det-inj-bad-trail)
                    (v (s "tolerate-serve-retry") (s "baseline") tol-base)
                    (v (s "tolerate-serve-retry") (s "injected") tol-inj-ok)))
           (rep (axfault:check-fault-injection sys camp cdig sdig (v (v cdig sdig runs)) arch-idx))
           (ce (axv:ax-map-get-kw rep "counterexample")))
      (assert-ax-equal (k "deny") (axv:ax-map-get-kw rep "result"))
      (assert-ax-equal (k "wrong-fault-symptom") (axv:ax-map-get-kw rep "reason"))
      (assert-ax-equal (i 4) (axv:ax-map-get-kw ce "step"))
      (assert-ax-equal (v (s "waiting") (s "serve") (s "rejected") (s "waiting") (v))
                       (axv:ax-map-get-kw ce "expected")))
    ;; 5. :fault-survived, :wrong-fault-symptom (step 3 & pre-injection step 1), :recovery-failed, :baseline-mismatch, :no-baseline
    (let ((r-surv (axfault:check-fault-injection
                   sys camp cdig sdig
                   (v (v cdig sdig (v (v (s "detect-bad-promote") (s "baseline") det-base)
                                      (v (s "detect-bad-promote") (s "injected") det-inj-survived)
                                      (v (s "tolerate-serve-retry") (s "baseline") tol-base)
                                      (v (s "tolerate-serve-retry") (s "injected") tol-inj-ok))))
                   arch-idx))
          (r-wfs (axfault:check-fault-injection
                  sys camp cdig sdig
                  (v (v cdig sdig (v (v (s "detect-bad-promote") (s "baseline") det-base)
                                     (v (s "detect-bad-promote") (s "injected") det-inj-wrong)
                                     (v (s "tolerate-serve-retry") (s "baseline") tol-base)
                                     (v (s "tolerate-serve-retry") (s "injected") tol-inj-ok))))
                  arch-idx))
          (r-pre (axfault:check-fault-injection
                  sys camp cdig sdig
                  (v (v cdig sdig (v (v (s "detect-bad-promote") (s "baseline") det-base)
                                     (v (s "detect-bad-promote") (s "injected") det-inj-pre)
                                     (v (s "tolerate-serve-retry") (s "baseline") tol-base)
                                     (v (s "tolerate-serve-retry") (s "injected") tol-inj-ok))))
                  arch-idx))
          (r-rec (axfault:check-fault-injection
                  sys camp cdig sdig
                  (v (v cdig sdig (v (v (s "detect-bad-promote") (s "baseline") det-base)
                                     (v (s "detect-bad-promote") (s "injected") det-inj-ok)
                                     (v (s "tolerate-serve-retry") (s "baseline") tol-base)
                                     (v (s "tolerate-serve-retry") (s "injected") tol-inj-leak))))
                  arch-idx))
          (r-nobase (axfault:check-fault-injection
                     sys camp cdig sdig
                     (v (v cdig sdig (v (v (s "detect-bad-promote") (s "injected") det-inj-ok)
                                        (v (s "tolerate-serve-retry") (s "injected") tol-inj-ok))))
                     arch-idx))
          (r-base-bad (axfault:check-fault-injection
                       sys camp cdig sdig
                       (v (v cdig sdig (v (v (s "detect-bad-promote") (s "baseline") det-inj-pre)
                                          (v (s "detect-bad-promote") (s "injected") det-inj-survived)
                                          (v (s "tolerate-serve-retry") (s "baseline") tol-base)
                                          (v (s "tolerate-serve-retry") (s "injected") tol-inj-ok))))
                       arch-idx)))
      (assert-ax-equal (k "fault-survived") (axv:ax-map-get-kw r-surv "reason"))
      (assert-ax-equal (k "wrong-fault-symptom") (axv:ax-map-get-kw r-wfs "reason"))
      (assert-ax-equal (i 3) (ax-get-in* r-wfs '("counterexample" "step")))
      (assert-ax-equal (k "wrong-fault-symptom") (axv:ax-map-get-kw r-pre "reason"))
      (assert-ax-equal (i 1) (ax-get-in* r-pre '("counterexample" "step")))
      (assert-ax-equal (k "recovery-failed") (axv:ax-map-get-kw r-rec "reason"))
      (assert-ax-equal (i 1) (ax-get-in* r-rec '("counterexample" "step")))
      (assert-ax-equal (k "defer") (axv:ax-map-get-kw r-nobase "result"))
      (assert-ax-equal (k "no-baseline") (ax-get-in* r-nobase '("scenarios" 0 "status")))
      (assert-ax-equal (k "no-baseline") (ax-get-in* r-nobase '("scenarios" 1 "status")))
      ;; Shortest step (step 1 baseline-mismatch) wins over step 3 fault-survived
      (assert-ax-equal (k "baseline-mismatch") (axv:ax-map-get-kw r-base-bad "reason"))
      (assert-ax-equal (i 1) (ax-get-in* r-base-bad '("counterexample" "step"))))
    ;; 6. Harness evaluation end-to-end: :allow, evidence class, and :complete? false downgrade
    (let* ((cand (m "contract-digest" (k "auto") "source-digest" sdig))
           (ok-runs (v (v (s "detect-bad-promote") (s "baseline") det-base)
                       (v (s "detect-bad-promote") (s "injected") det-inj-ok)
                       (v (s "tolerate-serve-retry") (s "baseline") tol-base)
                       (v (s "tolerate-serve-retry") (s "injected") tol-inj-ok)))
           (ev-model (make-obs-event "ev-m" "system/model"
                                     (v (v cdig sdig (s "serving") (axv:ax-map-get-kw sys "transitions")))))
           (ev-faults (make-obs-event "ev-f" "system/faults" (v (v cdig sdig ok-runs))))
           (ev-faults-inc (make-obs-event "ev-f" "system/faults" (v (v cdig sdig ok-runs))
                                          :complete? axv:+false+))
           (h-allow (make-s21-harness :sys sys :arch arch :campaign camp
                                      :candidate cand :events (v ev-model ev-faults)))
           (h-inc (make-s21-harness :sys sys :arch arch :campaign camp
                                    :candidate cand :events (v ev-model ev-faults-inc)))
           (dec-allow (axh:evaluate-harness h-allow))
           (dec-inc (axh:evaluate-harness h-inc))
           (fault-ob-res (ax-get-in* dec-allow '("obligations" 1))))
      (assert-ax-equal (k "allow") (axv:ax-map-get-kw dec-allow "verdict"))
      (assert-ax-equal (k "bounded-observation") (axv:ax-map-get-kw fault-ob-res "obligation/evidence-class"))
      (assert-ax-equal axv:+true+ (axv:ax-map-get-kw fault-ob-res "obligation/bounded?"))
      (assert-ax-equal (k "defer") (axv:ax-map-get-kw dec-inc "verdict"))
      (assert-ax-equal (k "incomplete-observation") (ax-get-in* dec-inc '("obligations" 1 "obligation/reason"))))))

;;; ------------------------------------------------------------------
;;; 4. Pure Visual Failure Review Projection (BFS, Unreachable, Req Diff, Routing)

(deftest spec0021-project-failure-review-bfs-and-unreachable
  (let* ((sys (make-s21-failover-sys :with-effects t :with-unreachable t))
         (arch (make-s21-arch))
         (h-base (make-s21-harness :sys sys :arch arch))
         (cdig (s (axc:digest (axh:canonical-contract-basis h-base))))
         (sdig (s (digest-repeat #\d)))
         (cand (m "contract-digest" (k "auto") "source-digest" sdig))
         (orig-rows (axv:ax-vec-items (axv:ax-map-get-kw sys "transitions")))
         ;; Break waiting + promote (index 11): reachable via serving -> down -> waiting (2 prefix steps + 1 fail = 3 steps)
         (broken-reach (axv:seq->ax-vec
                        (loop for r across orig-rows
                              collect (if (and (string= (axv:ax-str-val (axsys:item r 0)) "waiting")
                                               (string= (axv:ax-str-val (axsys:item r 1)) "promote"))
                                          (v (s "waiting") (s "promote") (s "rejected") (s "waiting") (v))
                                          r))))
         ;; Break quarantined + serve (unreachable from initial!)
         (broken-unreach (axv:seq->ax-vec
                          (loop for r across orig-rows
                                collect (if (and (string= (axv:ax-str-val (axsys:item r 0)) "quarantined")
                                                 (string= (axv:ax-str-val (axsys:item r 1)) "serve"))
                                            (v (s "quarantined") (s "serve") (s "ok") (s "serving") (v (s "reply")))
                                            r))))
         (h-reach (make-s21-harness :sys sys :arch arch :candidate cand
                                    :events (v (make-obs-event "ev-m" "system/model"
                                                               (v (v cdig sdig (s "serving") broken-reach))))))
         (h-unreach (make-s21-harness :sys sys :arch arch :candidate cand
                                      :events (v (make-obs-event "ev-m" "system/model"
                                                                 (v (v cdig sdig (s "serving") broken-unreach))))))
         (d-reach (axh:evaluate-harness h-reach))
         (d-unreach (axh:evaluate-harness h-unreach))
         (rev-reach (axarch:project-failure-review h-reach d-reach))
         (rev-unreach (axarch:project-failure-review h-unreach d-unreach)))
    ;; Decision mismatch fails closed :operational
    (assert-axiom-error (:operational)
      (axarch:project-failure-review h-reach (axv:ax-map-assoc-kw d-reach "project/id" (s "other"))))
    (assert-axiom-error (:operational)
      (axarch:project-failure-review h-reach (axv:ax-map-assoc-kw d-reach "contract/digest" (s (digest-repeat #\0)))))
    ;; Reachable BFS shortest replay: 3 steps [crash, wait, promote], :unreachable-from-initial? false
    (assert-ax-equal axv:+true+ (axv:ax-map-get-kw rev-reach "advisory"))
    (assert-ax-equal (axv:ax-map-get-kw d-reach "decision/id") (axv:ax-map-get-kw rev-reach "decision/id"))
    (assert-ax-equal (k "deny") (axv:ax-map-get-kw rev-reach "verdict"))
    (let* ((f0 (ax-get-in* rev-reach '("failures" 0)))
           (replay (axv:ax-map-get-kw f0 "shortest-replay")))
      (assert-ax-equal axv:+false+ (axv:ax-map-get-kw f0 "unreachable-from-initial?"))
      (assert-equal 3 (axv:ax-count replay))
      (assert-ax-equal (s "crash") (ax-get-in* replay '(0 "input")))
      (assert-ax-equal axv:+false+ (ax-get-in* replay '(0 "mismatch?")))
      (assert-ax-equal (s "wait") (ax-get-in* replay '(1 "input")))
      (assert-ax-equal axv:+false+ (ax-get-in* replay '(1 "mismatch?")))
      (assert-ax-equal (s "promote") (ax-get-in* replay '(2 "input")))
      (assert-ax-equal axv:+true+ (ax-get-in* replay '(2 "mismatch?")))
      (assert-ax-equal (s "ok") (ax-get-in* replay '(2 "expected-reply")))
      (assert-ax-equal (s "rejected") (ax-get-in* replay '(2 "actual-reply")))
      (assert-ax-equal (v (s "wal") (s "reply")) (ax-get-in* replay '(2 "expected-effects")))
      (assert-ax-equal (v) (ax-get-in* replay '(2 "actual-effects")))
      ;; Component & code pointer routing
      (assert-ax-equal (s "failover") (ax-get-in* f0 '("component" "id")))
      (assert-ax-equal (s "src/failover.py") (ax-get-in* f0 '("component" "code" "file")))
      (assert-ax-equal (s "FailoverController.promote") (ax-get-in* f0 '("component" "code" "symbol")))
      (assert-true (plusp (axv:ax-count (axv:ax-map-get-kw f0 "declared-rules"))))
      (assert-equal 2 (axv:ax-count (axv:ax-map-get-kw f0 "affected-requirements")))
      ;; Component status rollup: router healthy, failover failed
      (assert-ax-equal (k "healthy") (ax-get-in* rev-reach '("components" 0 "status")))
      (assert-ax-equal (k "failed") (ax-get-in* rev-reach '("components" 1 "status"))))
    ;; Unreachable direct replay: 1 step, :unreachable-from-initial? true, routed to router
    (let* ((f0 (ax-get-in* rev-unreach '("failures" 0)))
           (replay (axv:ax-map-get-kw f0 "shortest-replay")))
      (assert-ax-equal axv:+true+ (axv:ax-map-get-kw f0 "unreachable-from-initial?"))
      (assert-equal 1 (axv:ax-count replay))
      (assert-ax-equal (s "quarantined") (ax-get-in* replay '(0 "before")))
      (assert-ax-equal (s "serve") (ax-get-in* replay '(0 "input")))
      (assert-ax-equal (s "router") (ax-get-in* f0 '("component" "id"))))))

(deftest spec0021-project-failure-review-requirement-violated-and-other-kinds
  ;; 1. Legacy finite-system requirement-violated (:output-mismatch, :end-mismatch, :trace-matched)
  (let* ((base-sys (make-s21-failover-sys :with-effects nil))
         (sys-out (axv:ax-map-assoc-kw
                   base-sys "requirements"
                   (v (m "id" (s "bad-reply") "kind" (k "possible")
                         "trace" (v (v (s "crash") (s "ok")))))))
         (sys-end (axv:ax-map-assoc-kw
                   base-sys "requirements"
                   (v (m "id" (s "bad-end") "kind" (k "possible")
                         "trace" (v (v (s "crash") (s "err")))
                         "end" (s "serving")))))
         (sys-forb (axv:ax-map-assoc-kw
                    base-sys "requirements"
                    (v (m "id" (s "forbid-crash") "kind" (k "forbidden")
                          "trace" (v (v (s "crash") (s "err")))))))
         (rows (axv:ax-map-get-kw base-sys "transitions")))
    (flet ((run-leg (sys)
             (let* ((h (make-s21-harness :sys sys :arch (make-s21-arch) :binding :legacy
                                         :events (v (make-obs-event "ev-m" "system/model"
                                                                    (v (v (s "serving") rows))))))
                    (d (axh:evaluate-harness h)))
               (axarch:project-failure-review h d))))
      (let* ((r-out (run-leg sys-out))
             (f-out (ax-get-in* r-out '("failures" 0)))
             (r-end (run-leg sys-end))
             (f-end (ax-get-in* r-end '("failures" 0)))
             (r-forb (run-leg sys-forb))
             (f-forb (ax-get-in* r-forb '("failures" 0))))
        ;; :output-mismatch diffs req.trace expected reply ("ok") vs actual ("err")
        (assert-ax-equal (s "ok") (axv:ax-map-get-kw f-out "expected"))
        (assert-ax-equal (s "err") (axv:ax-map-get-kw f-out "actual"))
        (assert-ax-equal (s "ok") (ax-get-in* f-out '("shortest-replay" 0 "expected-reply")))
        (assert-ax-equal (s "err") (ax-get-in* f-out '("shortest-replay" 0 "actual-reply")))
        (assert-ax-equal axv:+true+ (ax-get-in* f-out '("shortest-replay" 0 "mismatch?")))
        (assert-ax-equal (s "failover") (ax-get-in* f-out '("component" "id")))
        ;; :end-mismatch diffs req.end ("serving") vs actual ("down")
        (assert-ax-equal (s "serving") (axv:ax-map-get-kw f-end "expected"))
        (assert-ax-equal (s "down") (axv:ax-map-get-kw f-end "actual"))
        (assert-ax-equal (s "serving") (ax-get-in* f-end '("shortest-replay" 0 "expected-next")))
        (assert-ax-equal (s "down") (ax-get-in* f-end '("shortest-replay" 0 "actual-next")))
        ;; :trace-matched marks :forbidden-matched? true
        (assert-ax-equal axv:+true+ (ax-get-in* f-forb '("shortest-replay" 0 "forbidden-matched?")))
        (assert-ax-equal (s "forbid-crash") (ax-get-in* f-forb '("expected" "forbidden-requirement"))))))
  ;; 2. Fault-injection failure projection (with inject-at badge, post-fault trailing step, and :fault-context)
  (let* ((sys (make-s21-failover-sys :with-effects t))
         (arch (make-s21-arch))
         (camp (make-s21-campaign :with-effects t))
         (h-base (make-s21-harness :sys sys :arch arch :campaign camp))
         (cdig (s (axc:digest (axh:canonical-contract-basis h-base))))
         (sdig (s (digest-repeat #\e)))
         (cand (m "contract-digest" (k "auto") "source-digest" sdig))
         (det-base (v (v (s "serving") (s "crash")   (s "err") (s "down")    (v (s "audit")))
                      (v (s "down")    (s "wait")    (s "ok")  (s "waiting") (v (s "audit")))
                      (v (s "waiting") (s "promote") (s "ok")  (s "serving") (v (s "wal") (s "reply")))
                      (v (s "serving") (s "serve")   (s "ok")  (s "serving") (v (s "reply")))))
         (det-bad-trail (v (v (s "serving") (s "crash")   (s "err")      (s "down")    (v (s "audit")))
                           (v (s "down")    (s "wait")    (s "ok")       (s "waiting") (v (s "audit")))
                           (v (s "waiting") (s "promote") (s "rejected") (s "waiting") (v))
                           (v (s "waiting") (s "serve")   (s "ok")       (s "serving") (v (s "reply")))))
         (tol-base (v (v (s "serving") (s "serve") (s "ok")  (s "serving") (v (s "reply")))
                      (v (s "serving") (s "crash") (s "err") (s "down")    (v (s "audit")))))
         (ev-m (make-obs-event "ev-m" "system/model"
                               (v (v cdig sdig (s "serving") (axv:ax-map-get-kw sys "transitions")))))
         (ev-f (make-obs-event "ev-f" "system/faults"
                               (v (v cdig sdig (v (v (s "detect-bad-promote") (s "baseline") det-base)
                                                  (v (s "detect-bad-promote") (s "injected") det-bad-trail)
                                                  (v (s "tolerate-serve-retry") (s "baseline") tol-base)
                                                  (v (s "tolerate-serve-retry") (s "injected") tol-base))))))
         (h (make-s21-harness :sys sys :arch arch :campaign camp :candidate cand :events (v ev-m ev-f)))
         (d (axh:evaluate-harness h))
         (rev (axarch:project-failure-review h d))
         (f0 (ax-get-in* rev '("failures" 0)))
         (replay (axv:ax-map-get-kw f0 "shortest-replay")))
    (assert-equal 4 (axv:ax-count replay))
    ;; Step 3 is tagged :injected? true, step 4 is :mismatch? true (failing-input = "serve" -> router)
    (assert-ax-equal axv:+true+ (ax-get-in* replay '(2 "injected?")))
    (assert-ax-equal (k "wrong-reply") (ax-get-in* replay '(2 "fault-kind")))
    (assert-ax-equal axv:+true+ (ax-get-in* replay '(3 "mismatch?")))
    (assert-ax-equal (s "rejected") (ax-get-in* replay '(3 "expected-reply")))
    (assert-ax-equal (s "ok") (ax-get-in* replay '(3 "actual-reply")))
    (assert-ax-equal (s "router") (ax-get-in* f0 '("component" "id")))
    (assert-ax-equal (s "detect-bad-promote") (ax-get-in* f0 '("fault-context" "scenario-id")))
    (assert-equal 1 (axv:ax-count (axv:ax-map-get-kw rev "fault-campaigns"))))
  ;; 3. :relation-table failure routed via component :obligations
  (let* ((rel-model (m "schema/version" (i 1)
                       "id" (s "bounds")
                       "domains" (m "x" (v (i 0) (i 1)))
                       "observations" (m "y" (k "int"))
                       "invariants" (v (m "id" (s "y-nonneg") "assert" (v (k ">=") (k "y") (i 0))))))
         (rel-ob (m "id" (s "rel-check") "kind" (k "relation-table")
                    "relation" rel-model
                    "rows" (v (m "x" (i 0) "y" (i 1)) (m "x" (i 1) "y" (i -1)))))
         (h (m "schema/version" (i 2) "project/id" (s "rel-proj")
               "specs" (v (m "id" (s "s1") "revision" (s "r1") "state" (k "accepted")))
               "tasks" (v (m "id" (s "t1") "spec" (s "s1") "scope" (st (s "src/"))
                             "obligations" (st (s "rel-check"))))
               "obligations" (v rel-ob)
               "architecture" (make-s21-arch :extra-obligations (v (s "rel-check")))
               "rules" (v) "invariants" (v) "gates" (v) "events" (v)))
         (d (axh:evaluate-harness h))
         (rev (axarch:project-failure-review h d))
         (f0 (ax-get-in* rev '("failures" 0))))
    (assert-ax-equal (k "relation-table") (axv:ax-map-get-kw f0 "obligation-kind"))
    (assert-ax-equal (s "y-nonneg") (axv:ax-map-get-kw f0 "failed-rule"))
    (assert-ax-equal (s "failover") (ax-get-in* f0 '("component" "id")))
    (assert-ax-equal (k "failed") (ax-get-in* rev '("components" 1 "status")))))

(deftest spec0021-project-failure-review-history-refinement-formal-and-healthy
  ;; 1. Healthy & deferred runs: :advisory true, full :operations index, component status rollup
  (let* ((sys (make-s21-failover-sys :with-effects nil))
         (arch (make-s21-arch))
         (camp (make-s21-campaign :with-effects nil))
         (h-def (make-s21-harness :sys sys :arch arch :campaign camp))
         (d-def (axh:evaluate-harness h-def))
         (r-def (axarch:project-failure-review h-def d-def))
         (cdig (s (axc:digest (axh:canonical-contract-basis h-def))))
         (sdig (s (digest-repeat #\f)))
         (cand (m "contract-digest" (k "auto") "source-digest" sdig))
         (det-base (v (v (s "serving") (s "crash")   (s "err") (s "down"))
                      (v (s "down")    (s "wait")    (s "ok")  (s "waiting"))
                      (v (s "waiting") (s "promote") (s "ok")  (s "serving"))
                      (v (s "serving") (s "serve")   (s "ok")  (s "serving"))))
         (det-inj (v (v (s "serving") (s "crash")   (s "err")      (s "down"))
                     (v (s "down")    (s "wait")    (s "ok")       (s "waiting"))
                     (v (s "waiting") (s "promote") (s "rejected") (s "waiting"))
                     (v (s "waiting") (s "serve")   (s "rejected") (s "waiting"))))
         (tol-base (v (v (s "serving") (s "serve") (s "ok")  (s "serving"))
                      (v (s "serving") (s "crash") (s "err") (s "down"))))
         (h-ok (make-s21-harness
                :sys sys :arch arch :campaign camp :candidate cand
                :events (v (make-obs-event "ev-m" "system/model"
                                           (v (v cdig sdig (s "serving") (axv:ax-map-get-kw sys "transitions"))))
                           (make-obs-event "ev-f" "system/faults"
                                           (v (v cdig sdig (v (v (s "detect-bad-promote") (s "baseline") det-base)
                                                              (v (s "detect-bad-promote") (s "injected") det-inj)
                                                              (v (s "tolerate-serve-retry") (s "baseline") tol-base)
                                                              (v (s "tolerate-serve-retry") (s "injected") tol-base))))))))
         (d-ok (axh:evaluate-harness h-ok))
         (r-ok (axarch:project-failure-review h-ok d-ok)))
    (assert-ax-equal (k "defer") (axv:ax-map-get-kw r-def "verdict"))
    (assert-ax-equal axv:+true+ (axv:ax-map-get-kw r-def "advisory"))
    (assert-equal 0 (axv:ax-count (axv:ax-map-get-kw r-def "failures")))
    (assert-equal 4 (axv:ax-count (axv:ax-map-get-kw r-def "operations")))
    (assert-ax-equal (k "deferred") (ax-get-in* r-def '("components" 0 "status")))
    (assert-ax-equal (k "deferred") (ax-get-in* r-def '("components" 1 "status")))
    (assert-ax-equal (k "allow") (axv:ax-map-get-kw r-ok "verdict"))
    (assert-ax-equal (axv:ax-map-get-kw d-ok "decision/id") (axv:ax-map-get-kw r-ok "decision/id"))
    (assert-equal 0 (axv:ax-count (axv:ax-map-get-kw r-ok "failures")))
    (assert-ax-equal (k "healthy") (ax-get-in* r-ok '("components" 0 "status")))
    (assert-ax-equal (k "healthy") (ax-get-in* r-ok '("components" 1 "status"))))
  ;; 2. :finite-system initial-mismatch
  (let* ((sys (make-s21-failover-sys :with-effects nil))
         (h-init (make-s21-harness
                  :sys sys :arch (make-s21-arch) :binding :legacy
                  :events (v (make-obs-event "ev-m" "system/model"
                                             (v (v (s "down") (axv:ax-map-get-kw sys "transitions")))))))
         (d-init (axh:evaluate-harness h-init))
         (r-init (axarch:project-failure-review h-init d-init))
         (f0 (ax-get-in* r-init '("failures" 0))))
    (assert-ax-equal (k "initial-mismatch") (axv:ax-map-get-kw f0 "reason"))
    (assert-equal 0 (axv:ax-count (axv:ax-map-get-kw f0 "shortest-replay")))
    (assert-ax-equal (s "serving") (axv:ax-map-get-kw f0 "expected"))
    (assert-ax-equal (s "down") (axv:ax-map-get-kw f0 "actual"))
    (assert-ax-equal axv:+nil+ (axv:ax-map-get-kw f0 "failing-input")))
  ;; 3. :history-suite and :finite-refinement failure projections (both refinement-mismatch and concrete-start-mismatch)
  (let* ((sys (make-s21-failover-sys :with-effects nil))
         (arch (make-s21-arch))
         (hist-camp (m "through" (i 1)
                       "controls" (v (m "id" (s "ctrl-crash")
                                        "inputs" (v (s "crash"))
                                        "expect" (v (s "ok") (s "serving"))))))
         (concrete (m "initial" (s "c-serving")
                      "states" (v (s "c-serving") (s "c-down") (s "c-waiting"))
                      "projection" (v (v (s "c-serving") (s "serving"))
                                      (v (s "c-down") (s "down"))
                                      (v (s "c-waiting") (s "waiting")))))
         (h-skel (m "schema/version" (i 2)
                    "project/id" (s "ref-proj")
                    "specs" (v (m "id" (s "s1") "revision" (s "r1") "state" (k "review-required")))
                    "tasks" (v (m "id" (s "rev") "spec" (s "s1") "scope" (st (s "src/"))
                                  "obligations" (st (s "review")))
                               (m "id" (s "chk") "spec" (s "s1") "scope" (st (s "src/"))
                                  "depends-on" (st (s "rev"))
                                  "obligations" (st (s "review") (s "behavior") (s "histories") (s "refinement"))))
                    "obligations" (v (m "id" (s "review") "kind" (k "contract-review")
                                        "reviewer" (s "owner") "observation-kind" (k "system/review"))
                                     (m "id" (s "behavior") "kind" (k "finite-system")
                                        "system" sys "observation-kind" (k "system/model") "binding" (k "bound"))
                                     (m "id" (s "histories") "kind" (k "history-suite")
                                        "model" (s "behavior") "campaign" hist-camp
                                        "observation-kind" (k "system/runs"))
                                     (m "id" (s "refinement") "kind" (k "finite-refinement")
                                        "model" (s "behavior") "concrete" concrete
                                        "observation-kind" (k "system/concrete")))
                    "architecture" arch
                    "rules" (v) "invariants" (v) "gates" (v) "events" (v)))
         (cdig (s (axc:digest (axh:canonical-contract-basis h-skel))))
         (sdig (s (digest-repeat #\1)))
         (cand (m "contract-digest" (k "auto") "source-digest" sdig))
         ;; History fails (control-survived on ctrl-crash) and refinement fails at step 1 (c-serving + serve -> err/c-down)
         (ev-rev (make-obs-event "ev-r" "system/review" (v (v (s "owner") cdig))))
         (ev-mod (make-obs-event "ev-m" "system/model" (v (v cdig sdig (s "serving") (axv:ax-map-get-kw sys "transitions")))))
         (ev-hist (make-obs-event
                   "ev-h" "system/runs"
                   (v (v cdig sdig
                         (v (v (s "candidate") (v (v (s "serving") (s "serve") (s "ok") (s "serving"))))
                            (v (s "ctrl-crash") (v (v (s "serving") (s "crash") (s "err") (s "down")))))))))
         (ev-conc-step (make-obs-event
                        "ev-c" "system/concrete"
                        (v (v cdig sdig (s "c-serving")
                              (v (v (s "c-serving") (s "serve") (s "err") (s "c-down")))))))
         (ev-conc-start (make-obs-event
                         "ev-c" "system/concrete"
                         (v (v cdig sdig (s "c-down") (v)))))
         (h-fail (axv:ax-map-merge h-skel (m "candidate" cand "events" (v ev-rev ev-mod ev-hist ev-conc-step))))
         (d-fail (axh:evaluate-harness h-fail))
         (r-fail (axarch:project-failure-review h-fail d-fail))
         (h-start (axv:ax-map-merge h-skel (m "candidate" cand "events" (v ev-rev ev-mod ev-conc-start))))
         (d-start (axh:evaluate-harness h-start))
         (r-start (axarch:project-failure-review h-start d-start)))
    ;; 2 failures: histories (control-survived -> failover) and refinement (refinement-mismatch -> router)
    (assert-equal 2 (axv:ax-count (axv:ax-map-get-kw r-fail "failures")))
    (let ((fh (ax-get-in* r-fail '("failures" 0)))
          (fr (ax-get-in* r-fail '("failures" 1))))
      (assert-ax-equal (k "history-suite") (axv:ax-map-get-kw fh "obligation-kind"))
      (assert-ax-equal (k "control-survived") (axv:ax-map-get-kw fh "reason"))
      (assert-equal 1 (axv:ax-count (axv:ax-map-get-kw fh "shortest-replay")))
      (assert-ax-equal (s "failover") (ax-get-in* fh '("component" "id")))
      (assert-ax-equal (k "finite-refinement") (axv:ax-map-get-kw fr "obligation-kind"))
      (assert-ax-equal (k "refinement-mismatch") (axv:ax-map-get-kw fr "reason"))
      (assert-ax-equal (s "c-serving") (ax-get-in* fr '("shortest-replay" 0 "concrete-before")))
      (assert-ax-equal (s "c-down") (ax-get-in* fr '("shortest-replay" 0 "concrete-after")))
      (assert-ax-equal (s "serving") (ax-get-in* fr '("shortest-replay" 0 "before")))
      (assert-ax-equal (s "router") (ax-get-in* fr '("component" "id"))))
    ;; concrete-start-mismatch has empty :shortest-replay
    (let ((fs (ax-get-in* r-start '("failures" 0))))
      (assert-ax-equal (k "concrete-start-mismatch") (axv:ax-map-get-kw fs "reason"))
      (assert-equal 0 (axv:ax-count (axv:ax-map-get-kw fs "shortest-replay")))))
  ;; 4. :formal-proof failure projection routed via component :obligations
  (let* ((bad-decl (m "id" (s "bad-law") "kind" (k "proof")
                      "sorts" (m "x" (k "int"))
                      "premise" (v (k ">=") (k "x") (i 0))
                      "conclusion" (v (k ">") (k "x") (i 0))))
         (fp-ob (m "id" (s "proofs") "kind" (k "formal-proof") "declaration" bad-decl))
         (h-fp (m "schema/version" (i 2) "project/id" (s "fp-proj")
                  "specs" (v (m "id" (s "s1") "revision" (s "r1") "state" (k "accepted")))
                  "tasks" (v (m "id" (s "t1") "spec" (s "s1") "scope" (st (s "src/"))
                                "obligations" (st (s "proofs"))))
                  "obligations" (v fp-ob)
                  "architecture" (make-s21-arch :extra-obligations (v (s "proofs")))
                  "rules" (v) "invariants" (v) "gates" (v) "events" (v)))
         (mock-solve (lambda (q)
                       (if (axv:kw-is (axv:ax-map-get-kw q "phase") nil "premise")
                           (m "status" (k "sat"))
                           (m "status" (k "sat") "model" (m "x" (i 0))))))
         (d-fp (axh:evaluate-harness h-fp :solve-fn mock-solve :z3-version "4.12.2"))
         (r-fp (axarch:project-failure-review h-fp d-fp))
         (f0 (ax-get-in* r-fp '("failures" 0))))
    (assert-ax-equal (k "deny") (axv:ax-map-get-kw r-fp "verdict"))
    (assert-ax-equal (k "formal-proof") (axv:ax-map-get-kw f0 "obligation-kind"))
    (assert-equal 1 (axv:ax-count (axv:ax-map-get-kw f0 "failed-declarations")))
    (assert-ax-equal (s "bad-law") (ax-get-in* f0 '("failed-declarations" 0 "declaration")))
    (assert-ax-equal (s "failover") (ax-get-in* f0 '("component" "id")))))

;;; ------------------------------------------------------------------
;;; 5. Catalog (lang-spec-value) & Kernel-Path Protection

(deftest spec0021-lang-spec-and-kernel-paths
  (let* ((ls (axh:lang-spec-value))
         (lims (axv:ax-map-get-kw ls "limits"))
         (kinds (loop for e across (axv:ax-vec-items (axv:ax-map-get-kw ls "obligation-kinds"))
                      collect (axv:kw-full-name (axv:ax-map-get-kw e "kind"))))
         (cmds (loop for e across (axv:ax-vec-items (axv:ax-map-get-kw ls "cli-commands"))
                     collect (axv:ax-str-val (axv:ax-map-get-kw e "name"))))
         (eval-cmd (find "evaluate" (axv:ax-vec-items (axv:ax-map-get-kw ls "cli-commands"))
                         :key (lambda (e) (axv:ax-str-val (axv:ax-map-get-kw e "name")))
                         :test #'string=))
         (fks (loop for k across (axv:ax-vec-items (axv:ax-map-get-kw ls "fault-kinds"))
                    collect (axv:kw-full-name k))))
    (assert-true (member "fault-injection" kinds :test #'string=))
    (assert-true (member "review" cmds :test #'string=))
    (assert-substr "html" (axv:ax-str-val (axv:ax-map-get-kw eval-cmd "signature")))
    (assert-ax-equal (i 64) (axv:ax-map-get-kw lims "max-components"))
    (assert-ax-equal (i 256) (axv:ax-map-get-kw lims "max-fault-scenarios"))
    (assert-ax-equal (i 32) (axv:ax-map-get-kw lims "max-fault-steps-per-scenario"))
    (assert-ax-equal (i 4096) (axv:ax-map-get-kw lims "max-fault-campaign-steps"))
    (assert-equal 8 (length fks))
    (assert-true (member "effect-leak" fks :test #'string=))
    (assert-true (axexec:kernel-path-p "src/architecture.lisp"))
    (assert-true (axexec:kernel-path-p "src/faults.lisp"))))
