;;;; Pure Common Lisp unit tests for Spec 0021 T3:
;;;; Common Lisp Architecture/Fault DSL Verbs (axiom.dsl),
;;;; Self-Contained Offline HTML & Enhanced Markdown (axiom.review),
;;;; and CLI review / --format html dispatch (axiom.cli).

(in-package #:axiom.test)

;;; ------------------------------------------------------------------
;;; Helpers

(defun %spec0021-t3-system ()
  (axdsl:defcompleteness
    :states #("serving" "down" "waiting")
    :inputs #("fail" "recover" "promote" "status")
    :outputs #("ok" "rejected" "down" "waiting")
    :rejections #("rejected")
    :effects #("wal" "notify")
    :initial "serving"
    :behavior (axdsl:vec
               (axdsl:on-state "serving"
                 (axdsl:performs "fail" "down" "down" #("notify"))
                 (axdsl:performs "recover" "rejected" nil #())
                 (axdsl:performs "promote" "rejected" nil #())
                 (axdsl:performs "status" "ok" nil #()))
               (axdsl:on-state "down"
                 (axdsl:performs "fail" "rejected" nil #())
                 (axdsl:performs "recover" "waiting" "waiting" #("wal"))
                 (axdsl:performs "promote" "rejected" nil #())
                 (axdsl:performs "status" "down" nil #()))
               (axdsl:on-state "waiting"
                 (axdsl:performs "fail" "down" "down" #("notify"))
                 (axdsl:performs "recover" "rejected" nil #())
                 (axdsl:performs "promote" "ok" "serving" #("wal" "notify"))
                 (axdsl:performs "status" "waiting" nil #())))
    :requirements (axdsl:vec
                   (axdsl:must-run "failover-cycle"
                     #(#("fail" "down") #("recover" "waiting") #("promote" "ok"))
                     :end "serving")
                   (axdsl:must-not-run "promote-from-down"
                     #(#("fail" "down") #("promote" "ok"))))))

(defun %spec0021-t3-arch (&key (c1-name "Health Monitor") (c2-name "Promotion Engine")
                               (c1-caller "Load Balancer") (c2-caller "Operator CLI")
                               (c1-rel "probes health") (c2-rel "triggers failover")
                               (extra-obs nil))
  (let ((c1-args (list :name c1-name
                       :purpose "Tracks node liveness and handles status probes"
                       :caller c1-caller
                       :relationship c1-rel
                       :inputs '("fail" "status")
                       :code (axdsl:dict :file "src/health.py"
                                         :symbol "HealthMonitor.handle"
                                         :lines "L10-L42")))
        (c2-args (list :name c2-name
                       :purpose "Coordinates recovery and promotion transitions"
                       :caller c2-caller
                       :relationship c2-rel
                       :inputs #("recover" "promote")
                       :code (axdsl:dict :file "src/promote.py"
                                         :symbol "Promoter.step"
                                         :lines "L55-L92"))))
    (when extra-obs
      (setf c2-args (append c2-args (list :obligations extra-obs))))
    (axdsl:defarchitecture
      :system (axdsl:dict :name "Failover Service"
                          :purpose "Deterministic primary/standby failover controller")
      :container (axdsl:dict :name "Controller Daemon"
                             :technology "Python 3.12"
                             :purpose "Executes failover state machine")
      :components (list (apply #'axdsl:defcomponent "health-mon" c1-args)
                        (apply #'axdsl:defcomponent "promoter" c2-args)))))

(defun %spec0021-t3-fault-campaign (&key (req-cov t) (desc "Injects failure on promote"))
  (axdsl:deffault-campaign
    :require-component-coverage? req-cov
    :required-fault-kinds (list :wrong-reply :effect-leak)
    :scenarios (list
                (axdsl:deffault-scenario "detect-wrong-status"
                  :fault-kind :wrong-reply
                  :mode :detect-fault
                  :inputs '("status")
                  :inject-at 1
                  :component "health-mon"
                  :expect-fault #("down" "serving" #())
                  :description "Status returns wrong reply under fault")
                (axdsl:deffault-scenario "tolerate-promote-leak"
                  :fault-kind :effect-leak
                  :mode :tolerate-fault
                  :inputs #("fail" "recover" "promote")
                  :inject-at 3
                  :component "promoter"
                  :expect-recovery (list (list "ok" "serving" (list "wal" "notify")))
                  :description desc))))

(defun %spec0021-t3-json-blob (ax-val)
  (axv:ax-map-of "text" (axv:make-ax-str (axc:json-str ax-val))))

(defun %spec0021-t3-subject-digest ()
  (axc:sha256-bytes (axc:utf8-encode "spec-0021-t3-subject-v1")))

(defun %spec0021-t3-build-eval-harness (harness &key bad-promote bad-fault-survive)
  (let* ((cdig (axdsl:contract-digest harness))
         (sdig (%spec0021-t3-subject-digest))
         (sys (axv:ax-map-get-kw (svref (axv:ax-vec-items (axv:ax-map-get-kw harness "obligations")) 0) "system"))
         (good-rows (axv:ax-map-get-kw sys "transitions"))
         (cand-rows (if bad-promote
                        (axv:seq->ax-vec
                         (loop for row across (axv:ax-vec-items good-rows)
                               collect (if (and (string= (axv:ax-str-val (svref (axv:ax-vec-items row) 0)) "waiting")
                                                (string= (axv:ax-str-val (svref (axv:ax-vec-items row) 1)) "promote"))
                                           (axdsl:vec "waiting" "promote" "rejected" "down" (axdsl:vec))
                                           row)))
                        good-rows))
         (model-receipt (axdsl:vec cdig sdig "serving" cand-rows))
         (base1 (axdsl:vec #("serving" "status" "ok" "serving" #())))
         (inj1 (if bad-fault-survive
                   (axdsl:vec #("serving" "status" "ok" "serving" #()))
                   (axdsl:vec #("serving" "status" "down" "serving" #()))))
         (base2 (axdsl:vec #("serving" "fail" "down" "down" #("notify"))
                           #("down" "recover" "waiting" "waiting" #("wal"))
                           #("waiting" "promote" "ok" "serving" #("wal" "notify"))))
         (inj2 (axdsl:vec #("serving" "fail" "down" "down" #("notify"))
                          #("down" "recover" "waiting" "waiting" #("wal"))
                          #("waiting" "promote" "ok" "serving" #("wal" "notify"))))
         (fault-receipt (axdsl:vec cdig sdig
                                   (axdsl:vec
                                    (axdsl:vec "detect-wrong-status" "baseline" base1)
                                    (axdsl:vec "detect-wrong-status" "injected" inj1)
                                    (axdsl:vec "tolerate-promote-leak" "baseline" base2)
                                    (axdsl:vec "tolerate-promote-leak" "injected" inj2)))))
    (axh:resolve-blob-bindings!
     harness
     (axv:pairs->ax-map
      (list (cons (axv:make-ax-str "subject") (%spec0021-t3-json-blob (axv:make-ax-str sdig)))
            (cons (axv:make-ax-str "model") (%spec0021-t3-json-blob model-receipt))
            (cons (axv:make-ax-str "faults") (%spec0021-t3-json-blob fault-receipt)))))))

;;; ------------------------------------------------------------------
;;; 1. Exports and Core DSL Verbs (defcomponent, defarchitecture, deffault-scenario, deffault-campaign)

(deftest spec0021-t3-exports-and-core-dsl-verbs
  ;; All 6 DSL verbs exported from AXIOM.DSL and inherited by AXIOM.DSL.USER
  (dolist (name '("DEFCOMPONENT" "DEFARCHITECTURE" "DEFFAULT-SCENARIO"
                  "DEFFAULT-CAMPAIGN" "FAULT-INJECTION-GATE" "VISUAL-FAULT-GATE"))
    (multiple-value-bind (sym status) (find-symbol name :axiom.dsl)
      (assert-true (and sym (eq status :external))))
    (multiple-value-bind (sym status) (find-symbol name :axiom.dsl.user)
      (assert-true (and sym (eq status :inherited)))))
  ;; All 3 new review symbols exported from AXIOM.REVIEW
  (dolist (name '("REVIEW-MARKDOWN" "VISUAL-REVIEW-HTML" "DIAGNOSTIC-HTML"))
    (multiple-value-bind (sym status) (find-symbol name :axiom.review)
      (assert-true (and sym (eq status :external)))))

  ;; Valid architecture + campaign pass core validators
  (let* ((sys (%spec0021-t3-system))
         (arch (%spec0021-t3-arch :extra-obs '("faults")))
         (camp (%spec0021-t3-fault-campaign))
         (h (axdsl:fault-injection-gate "failover-t3" sys camp :architecture arch)))
    (axh:validate-harness! h)
    (assert-true (axv:ax-map-contains-kw? h "architecture")))

  ;; Unknown options rejected fail-closed across all 4 constructors
  (assert-axiom-error (:invalid)
    (axdsl:defcomponent "c1" :name "C" :purpose "P" :caller "U" :relationship "calls" :inputs #("a") :bogus 1))
  (assert-axiom-error (:invalid)
    (axdsl:defarchitecture :system (axdsl:dict :name "S" :purpose "P")
                           :container (axdsl:dict :name "C" :technology "CL" :purpose "P")
                           :components #() :extra 1))
  (assert-axiom-error (:invalid)
    (axdsl:deffault-scenario "s1" :fault-kind :wrong-reply :mode :detect-fault
                             :inputs #("a") :inject-at 1 :unknown-opt t))
  (assert-axiom-error (:invalid)
    (axdsl:deffault-campaign :scenarios #() :bogus 1))

  ;; Strict sequence coercion rejects nil, +ax-nil+, maps, sets, scalars, dotted lists
  (dolist (bad (list nil axdsl:+ax-nil+ (axdsl:dict :a 1) (axdsl:set-of "a") "a" 42 (cons "a" "b")))
    (assert-axiom-error (:invalid)
      (axdsl:defcomponent "c1" :name "C" :purpose "P" :caller "U" :relationship "r" :inputs bad))
    (assert-axiom-error (:invalid)
      (axdsl:defcomponent "c1" :name "C" :purpose "P" :caller "U" :relationship "r" :inputs #("a") :obligations bad))
    (assert-axiom-error (:invalid)
      (axdsl:defarchitecture :system (axdsl:dict :name "S" :purpose "P")
                             :container (axdsl:dict :name "C" :technology "CL" :purpose "P")
                             :components bad))
    (assert-axiom-error (:invalid)
      (axdsl:deffault-scenario "s1" :fault-kind :wrong-reply :mode :detect-fault :inputs bad :inject-at 1))
    (assert-axiom-error (:invalid)
      (axdsl:deffault-scenario "s1" :fault-kind :wrong-reply :mode :detect-fault :inputs #("a") :inject-at 1 :expect-fault bad))
    (assert-axiom-error (:invalid)
      (axdsl:deffault-scenario "s1" :fault-kind :wrong-reply :mode :tolerate-fault :inputs #("a") :inject-at 1 :expect-recovery bad))
    (assert-axiom-error (:invalid)
      (axdsl:deffault-campaign :scenarios bad))
    (assert-axiom-error (:invalid)
      (axdsl:deffault-campaign :scenarios #() :required-fault-kinds bad)))

  ;; Boolean guard on deffault-campaign :require-component-coverage?
  (assert-ax-equal axv:+false+
                   (axv:ax-map-get-kw (axdsl:deffault-campaign :scenarios #() :require-component-coverage? axdsl:+ax-false+)
                                      "require-component-coverage?"))
  (assert-ax-equal axv:+true+
                   (axv:ax-map-get-kw (axdsl:deffault-campaign :scenarios #() :require-component-coverage? t)
                                      "require-component-coverage?"))
  (dolist (bad-bool (list nil axdsl:+ax-nil+ "true" 1 :true (axdsl:dict)))
    (assert-axiom-error (:invalid :reason "invalid-component-coverage-flag")
      (axdsl:deffault-campaign :scenarios #() :require-component-coverage? bad-bool))))

;;; ------------------------------------------------------------------
;;; 2. fault-injection-gate, visual-fault-gate, defharness :architecture & contract-digest

(deftest spec0021-t3-gates-fail-closed-and-digest-pinning
  (let* ((sys (%spec0021-t3-system))
         (arch (%spec0021-t3-arch))
         (camp (%spec0021-t3-fault-campaign))
         (camp-no-cov (%spec0021-t3-fault-campaign :req-cov axdsl:+ax-false+)))
    ;; fault-injection-gate fail-closed supplied-p guards
    (dolist (bad-nil (list nil axdsl:+ax-nil+))
      (assert-axiom-error (:invalid)
        (axdsl:fault-injection-gate "p1" sys camp-no-cov :architecture bad-nil))
      (assert-axiom-error (:invalid)
        (axdsl:fault-injection-gate "p1" sys camp-no-cov :inputs bad-nil)))
    ;; defharness rejects :architecture nil
    (assert-axiom-error (:invalid)
      (axdsl:defharness "p1" :architecture nil))
    (assert-axiom-error (:invalid)
      (axdsl:defharness "p1" :architecture axdsl:+ax-nil+))

    ;; Conditional :architecture digest pinning & parity with evaluate-harness
    (let* ((h-no-arch (axdsl:fault-injection-gate "p-dig" sys camp-no-cov))
           (h-arch1 (axdsl:fault-injection-gate "p-dig" sys camp-no-cov :architecture arch))
           (h-arch2 (axdsl:fault-injection-gate "p-dig" sys camp-no-cov
                      :architecture (%spec0021-t3-arch :c2-name "Promotion Engine v2"))))
      (assert-false (axv:ax-map-contains-kw? h-no-arch "architecture"))
      (assert-true (axv:ax-map-contains-kw? h-arch1 "architecture"))
      (assert-equal (axv:ax-str-val (axv:ax-map-get-kw (axh:evaluate-harness h-no-arch) "contract/digest"))
                    (axdsl:contract-digest h-no-arch))
      (assert-equal (axv:ax-str-val (axv:ax-map-get-kw (axh:evaluate-harness h-arch1) "contract/digest"))
                    (axdsl:contract-digest h-arch1))
      (assert-true (string/= (axdsl:contract-digest h-no-arch) (axdsl:contract-digest h-arch1)))
      (assert-true (string/= (axdsl:contract-digest h-arch1) (axdsl:contract-digest h-arch2))))

    ;; visual-fault-gate: fail-closed supplied-p guards on ALL optional &key args
    (dolist (bad-nil (list nil axdsl:+ax-nil+))
      (assert-axiom-error (:invalid) (axdsl:visual-fault-gate "p1" sys bad-nil camp))
      (assert-axiom-error (:invalid) (axdsl:visual-fault-gate "p1" sys arch camp :reviewer bad-nil))
      (assert-axiom-error (:invalid) (axdsl:visual-fault-gate "p1" sys arch camp :history-campaign bad-nil))
      (assert-axiom-error (:invalid) (axdsl:visual-fault-gate "p1" sys arch camp :concrete bad-nil))
      (assert-axiom-error (:invalid) (axdsl:visual-fault-gate "p1" sys arch camp :formal-suite bad-nil))
      (assert-axiom-error (:invalid) (axdsl:visual-fault-gate "p1" sys arch camp :exclusions bad-nil))
      (assert-axiom-error (:invalid) (axdsl:visual-fault-gate "p1" sys arch camp :inputs bad-nil)))

    ;; visual-fault-gate: :concrete requires both :reviewer and :history-campaign
    (let ((conc (axdsl:dict :initial "c0" :states #("c0" "c1" "c2")
                            :projection #(#("c0" "serving") #("c1" "down") #("c2" "waiting"))))
          (hcamp (axdsl:dict :through 1
                             :controls (axdsl:vec (axdsl:dict :id "ctrl1" :inputs #("status") :expect #("down" "serving"))))))
      (assert-axiom-error (:invalid :reason "refinement-requires-review-and-histories")
        (axdsl:visual-fault-gate "p1" sys arch camp :concrete conc))
      (assert-axiom-error (:invalid :reason "refinement-requires-review-and-histories")
        (axdsl:visual-fault-gate "p1" sys arch camp :reviewer "alice" :concrete conc))
      (assert-axiom-error (:invalid :reason "refinement-requires-review-and-histories")
        (axdsl:visual-fault-gate "p1" sys arch camp :history-campaign hcamp :concrete conc))
      ;; Reject :reviewer inside :history-campaign
      (assert-axiom-error (:invalid :reason "unexpected-history-campaign-reviewer")
        (axdsl:visual-fault-gate "p1" sys arch camp :reviewer "alice"
          :history-campaign (axdsl:ax-assoc hcamp :reviewer "alice")))

      ;; Without :reviewer -> single :accepted task
      (let* ((h-no-rev (axdsl:visual-fault-gate "p-norev" sys arch camp))
             (specs (axv:ax-vec-items (axv:ax-map-get-kw h-no-rev "specs")))
             (tasks (axv:ax-vec-items (axv:ax-map-get-kw h-no-rev "tasks"))))
        (axh:validate-harness! h-no-rev)
        (assert-equal 1 (length tasks))
        (assert-ax-equal (axv:kw "accepted") (axv:ax-map-get-kw (svref specs 0) "state")))

      ;; Full visual-fault-gate with reviewer + history + concrete + formal-suite + exclusions
      (let* ((sys-4t (axdsl:defsystem
                       :states #("serving" "down" "waiting")
                       :inputs #("fail" "recover" "promote" "status")
                       :outputs #("ok" "rejected" "down" "waiting")
                       :initial "serving"
                       :behavior (axdsl:vec
                                  (axdsl:on-state "serving"
                                    (axdsl:responds "fail" "down" "down")
                                    (axdsl:rejects "recover")
                                    (axdsl:rejects "promote")
                                    (axdsl:responds "status" "ok"))
                                  (axdsl:on-state "down"
                                    (axdsl:rejects "fail")
                                    (axdsl:responds "recover" "waiting" "waiting")
                                    (axdsl:rejects "promote")
                                    (axdsl:responds "status" "down"))
                                  (axdsl:on-state "waiting"
                                    (axdsl:responds "fail" "down" "down")
                                    (axdsl:rejects "recover")
                                    (axdsl:responds "promote" "ok" "serving")
                                    (axdsl:responds "status" "waiting")))
                       :requirements (axdsl:vec
                                      (axdsl:must-run "cycle" #(#("fail" "down") #("recover" "waiting") #("promote" "ok")) :end "serving"))))
             (camp-4t (axdsl:deffault-campaign
                        :require-component-coverage? t
                        :scenarios (list
                                    (axdsl:deffault-scenario "f1"
                                      :fault-kind :wrong-reply :mode :detect-fault
                                      :inputs #("status") :inject-at 1
                                      :expect-fault #("down" "serving"))
                                    (axdsl:deffault-scenario "f2"
                                      :fault-kind :crash-recovery :mode :tolerate-fault
                                      :inputs #("fail" "recover" "promote") :inject-at 3
                                      :expect-recovery #(#("ok" "serving"))))))
             (suite (axdsl:defformal-suite "law-suite"
                      :declarations (axdsl:vec
                                     (axdsl:defproof-law "nonneg"
                                       :sorts (axdsl:dict :x :int)
                                       :premise #(:>= :x 0)
                                       :conclusion #(:>= #(:+ :x 1) 1)))))
             (excl (axdsl:vec (axdsl:defexclusion "ex-clock" :timing "Wall clock unmodeled")))
             (h-full (axdsl:visual-fault-gate "p-full" sys-4t arch camp-4t
                       :reviewer "alice"
                       :history-campaign hcamp
                       :concrete conc
                       :formal-suite suite
                       :exclusions excl))
             (specs (axv:ax-vec-items (axv:ax-map-get-kw h-full "specs")))
             (tasks (axv:ax-vec-items (axv:ax-map-get-kw h-full "tasks")))
             (bindings (axv:ax-vec-items (axv:ax-map-get-kw h-full "blob-bindings")))
             (blob-names (loop for b across bindings collect (axv:ax-str-val (axv:ax-map-get-kw b "blob")))))
        (axh:validate-harness! h-full)
        (assert-equal 2 (length tasks))
        (assert-ax-equal (axv:kw "review-required") (axv:ax-map-get-kw (svref specs 0) "state"))
        (assert-true (member "review" blob-names :test #'string=))
        (assert-true (member "model" blob-names :test #'string=))
        (assert-true (member "faults" blob-names :test #'string=))
        (assert-true (member "runs" blob-names :test #'string=))
        (assert-true (member "concrete" blob-names :test #'string=))
        ;; proofs MUST NOT appear in :blob-bindings
        (assert-false (member "proofs" blob-names :test #'string=))))))

;;; ------------------------------------------------------------------
;;; 3. inspect-markdown, Enhanced Markdown & Mermaid Synthetic IDs + Escaping

(deftest spec0021-t3-markdown-c4-synthetic-ids-faults-and-escaping
  (let* ((sys (%spec0021-t3-system))
         ;; Deliberately adversarial names: Mermaid reserved words, HTML/XSS, pipes, backticks, bidi
         (evil-name (format nil "end <svg onload=1> `pipe|char` ~C" (code-char #x202E)))
         (evil-caller "click </script><script>alert(1)</script>")
         (arch (%spec0021-t3-arch :c1-name evil-name :c1-caller evil-caller
                                  :c2-name "router/v1.0" :c2-caller "end"))
         (camp (%spec0021-t3-fault-campaign :desc "</script><svg> & \\ | `bad`"))
         (base-h (axdsl:fault-injection-gate "failover-md" sys camp :architecture arch))
         (eval-h (%spec0021-t3-build-eval-harness base-h :bad-promote t :bad-fault-survive t))
         (dec (axh:evaluate-harness eval-h))
         (md (axreview:harness-markdown eval-h dec))
         (rmd (axreview:review-markdown eval-h dec))
         (imd (axdsl:inspect-markdown "(fault-injection-gate ...)" base-h)))
    (assert-ax-equal (axv:kw "deny") (axv:ax-map-get-kw dec "verdict"))

    ;; inspect-markdown renders Declared Architecture & Fault Injection Campaigns with %md-code escaping
    (let ((before-src (subseq imd 0 (search "## Common Lisp Source" imd))))
      (assert-substr "## Declared Architecture" before-src)
      (assert-substr "## Fault Injection Campaigns" before-src)
      (assert-substr "`health-mon`" before-src)
      (assert-substr "`detect-wrong-status`" before-src)
      (assert-false (search "<svg" before-src))
      (assert-false (search "</script>" before-src))
      (assert-false (find (code-char #x202E) before-src)))

    ;; Both harness-markdown and review-markdown render C4 Architecture, Shortest witnessed failures & Fault injection
    (dolist (out-md (list md rmd))
      (assert-substr "## C4 Architecture" out-md)
      (assert-substr "## Shortest witnessed failures" out-md)
      (assert-substr "## Bounded observations" out-md)
      (assert-substr "### Fault injection · `faults`" out-md)
      ;; Synthetic sequential Mermaid IDs U0..Uk, C0..Cm, class C<i> failed — never raw reserved IDs
      (assert-substr "    U0[\"Label 1\"]" out-md)
      (assert-substr "        C0[\"" out-md)
      (assert-substr "        C1[\"" out-md)
      (assert-substr "    class C0 failed" out-md)
      (assert-substr "    class C1 failed" out-md)
      (assert-substr "#### Diagram labels" out-md)
      ;; Responsible component + code pointer & BFS shortest replay + inject-at marker
      (assert-substr "src/promote.py" out-md)
      (assert-substr "Promoter.step" out-md)
      (assert-substr "L55-L92" out-md)
      (assert-substr "`inject-at`" out-md)
      (assert-substr "sequenceDiagram" out-md)
      ;; Zero raw XSS/HTML or bidi chars
      (assert-false (search "<svg" out-md))
      (assert-false (search "</script>" out-md))
      (assert-false (find (code-char #x202E) out-md)))
    ;; review-markdown includes explicit advisory note
    (assert-substr "Verdicts are computed exclusively by Axiom's offline evaluator; this visual view is advisory." rmd)))

;;; ------------------------------------------------------------------
;;; 4. Self-Contained Offline HTML Security & Completeness (visual-review-html & diagnostic-html)

(deftest spec0021-t3-offline-html-security-and-escaping
  (let* ((sys (%spec0021-t3-system))
         (evil-pid (format nil "proj-</script><script>alert(1)</script><svg>&\"'~C~C~C"
                           (code-char #x2028) (code-char #x2029) (code-char #x202E)))
         (arch (%spec0021-t3-arch
                :c1-name "</script><svg onload=alert(1)>&\"'"
                :c1-caller (format nil "caller~C~C" (code-char #x2028) (code-char #x2029))))
         (camp (%spec0021-t3-fault-campaign :desc "</script><img src=x onerror=alert(1)>"))
         ;; Use valid id for project/id inside harness, inject evil payload in architecture/descriptions
         (base-h (axdsl:fault-injection-gate "visual-xss-proj" sys camp :architecture arch))
         (eval-h (%spec0021-t3-build-eval-harness base-h :bad-promote t :bad-fault-survive t))
         (dec (axh:evaluate-harness eval-h))
         (html (axreview:visual-review-html eval-h dec)))
    ;; Strict CSP header & advisory banner
    (assert-substr "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; base-uri 'none'\">" html)
    (assert-substr "Verdicts are computed exclusively by Axiom&#39;s offline evaluator; this visual view is advisory." html)
    ;; Zero unsafe DOM sinks or external URLs anywhere in HTML
    (dolist (forbidden '("innerHTML" "outerHTML" "insertAdjacentHTML" "document.write"
                         "eval(" "new Function" "http://" "https://" "<link" "<img"))
      (assert-false (search forbidden html :test #'char-equal)
                    (format nil "Forbidden pattern ~S found in visual-review-html" forbidden)))
    ;; Zero raw XSS payloads or raw line/paragraph separators U+2028/U+2029 in HTML
    (assert-false (search "</script><script>" html :test #'char-equal))
    (assert-false (search "<svg onload=" html :test #'char-equal))
    (assert-false (find (code-char #x2028) html))
    (assert-false (find (code-char #x2029) html))
    ;; Extract embedded JSON payload and verify strict script-safe escapes & lossless JSON parse
    (let* ((start-tag "<script type=\"application/json\" id=\"axiom-review-data\">")
           (spos (+ (search start-tag html) (length start-tag)))
           (epos (search "</script>" html :start2 spos))
           (json-txt (subseq html spos epos))
           (parsed (axc:json-parse json-txt)))
      (assert-substr "\\u003c/script\\u003e" json-txt)
      (assert-substr "\\u0026" json-txt)
      (assert-substr "\\u2028" json-txt)
      (assert-substr "\\u2029" json-txt)
      (assert-equal "visual-xss-proj" (axv:ax-str-val (axv:ax-map-get-str parsed "project/id")))
      (assert-equal "deny" (axv:ax-str-val (axv:ax-map-get-str parsed "verdict")))
      (assert-true (axv:ax-vec-p (axv:ax-map-get-str parsed "failures")))
      (assert-equal 2 (axv:ax-count (axv:ax-map-get-str parsed "failures"))))

    ;; diagnostic-html strictly escapes malicious error fields + carries CSP + zero external URLs
    (let ((dhtml (axreview:diagnostic-html
                  (axv:ax-map-of "error" (axv:kw "invalid")
                                 "message" (axv:make-ax-str evil-pid)
                                 "details" (axv:ax-map-of "bad" (axv:make-ax-str "<svg onload=1>"))))))
      (assert-substr "Content-Security-Policy" dhtml)
      (assert-false (search "</script><script>" dhtml :test #'char-equal))
      (assert-false (search "<svg" dhtml :test #'char-equal))
      (assert-false (find (code-char #x2028) dhtml))
      (assert-false (find (code-char #x2029) dhtml))
      (assert-false (find (code-char #x202E) dhtml))
      (assert-substr "&lt;/script&gt;&lt;script&gt;alert(1)&lt;/script&gt;" dhtml)
      (assert-substr "&#x202E;" dhtml))))

;;; ------------------------------------------------------------------
;;; 5. CLI evaluate --format html and review command dispatch

(deftest spec0021-t3-cli-evaluate-html-and-review-command
  (let* ((tmp (axfs:create-temp-dir "axiom-spec0021-t3-"))
         (sys (%spec0021-t3-system))
         (arch (%spec0021-t3-arch))
         (camp (%spec0021-t3-fault-campaign))
         (base-h (axdsl:fault-injection-gate "cli-vis-proj" sys camp :architecture arch))
         (allow-h (%spec0021-t3-build-eval-harness base-h))
         (deny-h (%spec0021-t3-build-eval-harness base-h :bad-promote t))
         (allow-path (concatenate 'string tmp "/allow.edn"))
         (deny-path (concatenate 'string tmp "/deny.edn"))
         (defer-path (concatenate 'string tmp "/defer.edn"))
         (lisp-path (concatenate 'string tmp "/policy.lisp"))
         (v1-path (concatenate 'string tmp "/v1.edn")))
    (unwind-protect
        (progn
          (axfs:write-file-utf8 allow-path (axdsl:emit-edn allow-h))
          (axfs:write-file-utf8 deny-path (axdsl:emit-edn deny-h))
          (axfs:write-file-utf8 defer-path (axdsl:emit-edn base-h))
          (axfs:write-file-utf8 lisp-path "(+ 1 2)")
          (axfs:write-file-utf8 v1-path "{:schema/version 1 :contract {} :policy {} :candidate {} :events [] :changes {:complete? true :files []} :task nil :now 0}")

          ;; 5a. evaluate --format html returns exact gate exit codes (0 allow, 2 deny, 3 defer)
          (dolist (pair (list (list allow-path 0 "ALLOW")
                              (list deny-path 2 "DENY")
                              (list defer-path 3 "DEFER")))
            (let ((out-str (make-string-output-stream)))
              (multiple-value-bind (code _val)
                  (axcli:run-args (list "evaluate" "--input" (first pair) "--format" "html")
                                  :output-stream out-str)
                (declare (ignore _val))
                (let ((rendered (get-output-stream-string out-str)))
                  (assert-equal (second pair) code)
                  (assert-substr "<!DOCTYPE html>" rendered)
                  (assert-substr (third pair) rendered)
                  (assert-false (search "http://" rendered))
                  (assert-false (search "innerHTML" rendered))))))

          ;; 5b. review --format json|markdown|html exits 0 on allow, deny, and defer while preserving exact verdict & decision/id
          (let* ((eval-deny-dec (axh:evaluate-harness deny-h))
                 (expected-did (axv:ax-str-val (axv:ax-map-get-kw eval-deny-dec "decision/id"))))
            (let ((out-str (make-string-output-stream)))
              (multiple-value-bind (code _val)
                  (axcli:run-args (list "review" "--input" deny-path "--format" "json")
                                  :output-stream out-str)
                (declare (ignore _val))
                (let* ((json-txt (get-output-stream-string out-str))
                       (parsed (axc:json-parse json-txt)))
                  (assert-equal 0 code)
                  (assert-equal "deny" (axv:ax-str-val (axv:ax-map-get-str parsed "verdict")))
                  (assert-equal expected-did (axv:ax-str-val (axv:ax-map-get-str parsed "decision/id")))
                  (assert-ax-equal axv:+true+ (axv:ax-map-get-str parsed "advisory"))
                  (assert-equal 1 (axv:ax-count (axv:ax-map-get-str parsed "failures"))))))
            (let ((out-str (make-string-output-stream)))
              (multiple-value-bind (code _val)
                  (axcli:run-args (list "review" "--input" deny-path "--format" "markdown")
                                  :output-stream out-str)
                (declare (ignore _val))
                (let ((md (get-output-stream-string out-str)))
                  (assert-equal 0 code)
                  (assert-substr "# C4 architecture & failure-injection review for `cli-vis-proj`" md)
                  (assert-substr "## C4 Architecture" md)
                  (assert-substr "## Shortest witnessed failures" md))))
            (let ((out-str (make-string-output-stream)))
              (multiple-value-bind (code _val)
                  (axcli:run-args (list "review" "--input" deny-path "--format" "html")
                                  :output-stream out-str)
                (declare (ignore _val))
                (let ((html (get-output-stream-string out-str)))
                  (assert-equal 0 code)
                  (assert-substr "<!DOCTYPE html>" html)
                  (assert-substr expected-did html)))))

          ;; 5c. review calls reject-lisp-source! strictly BEFORE load-blobs! (exit 4, never exit 5 for missing blob!)
          (let ((out-str (make-string-output-stream)))
            (multiple-value-bind (code _val)
                (axcli:run-args (list "review" "--input" lisp-path
                                      "--blob" (concatenate 'string "missing=" tmp "/does-not-exist.json")
                                      "--format" "json")
                                :output-stream out-str)
              (declare (ignore _val))
              (let ((txt (get-output-stream-string out-str)))
                (assert-equal 4 code)
                (assert-substr "never executes Common Lisp" txt))))

          ;; 5d. v1 scenario rejected fail-closed with exit 4 on review and evaluate --format html
          (dolist (args (list (list "review" "--input" v1-path "--format" "json")
                              (list "evaluate" "--input" v1-path "--format" "html")))
            (let ((out-str (make-string-output-stream)))
              (multiple-value-bind (code _val)
                  (axcli:run-args args :output-stream out-str)
                (declare (ignore _val))
                (assert-equal 4 code))))

          ;; 5e. --format html rejected fail-closed on non-visual commands with exit 4 & diagnostic-html
          (dolist (cmd '("validate" "prove" "agent-gate" "next" "status"))
            (let ((out-str (make-string-output-stream)))
              (multiple-value-bind (code _val)
                  (axcli:run-args (list cmd "--input" allow-path "--format" "html")
                                  :output-stream out-str)
                (declare (ignore _val))
                (let ((rendered (get-output-stream-string out-str)))
                  (assert-equal 4 code)
                  (assert-substr "<!DOCTYPE html>" rendered)
                  (assert-substr "HTML is available for evaluate and review" rendered))))))
      (axfs:delete-tree-no-follow tmp))))
