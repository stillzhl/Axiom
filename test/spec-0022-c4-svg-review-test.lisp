;;;; Pure Common Lisp unit tests for Spec 0022:
;;;; C4 Architecture & Failure Injection SVG Review.
;;;; Covers:
;;;; - Optional :depends-on schema, 2-pass validate-architecture! (valid forward/
;;;;   mutual/empty/63-dep/absent compat + all 6 fail-closed error reasons),
;;;;   conditional contract/digest sensitivity, and project-failure-review projection.
;;;; - Common Lisp DSL c4-dep + defcomponent :depends-on strict coercion &
;;;;   inspect-markdown Component Dependencies table.
;;;; - Markdown C4 framing, ### Component dependencies table, dashed Mermaid
;;;;   edges C<i> -.->|"..."| C<j>, synthetic IDs, and 16-component cap.
;;;; - Offline HTML5 vector SVG C4 diagrams across Context/Container/Components,
;;;;   zero-http:// <svg id="c4-svg-ns"> probe, P2-1 inspector/replay sync,
;;;;   deterministic <noscript> static <svg> (<=16 and >16 fallback), strict CSP,
;;;;   zero unsafe DOM sinks, and adversarial XSS/bidi escaping across all fields.
;;;; - lang-spec-value max-component-dependencies = 64, arch-dep-shape!, and
;;;;   updated review CLI description.

(in-package #:axiom.test)

;;; ------------------------------------------------------------------
;;; Fixtures

(defun %s22-system (&optional (n-inputs 3))
  (let* ((inp-names (loop for i from 0 below n-inputs collect (format nil "in-~D" i)))
         (inputs (axv:seq->ax-vec (mapcar #'axv:make-ax-str inp-names)))
         (transitions
           (axv:seq->ax-vec
            (loop for st in '("idle" "active")
                  append (loop for inp in inp-names
                               collect (if (string= st "idle")
                                           (v (s st) (s inp) (s "ok") (s "active") (v (s "reply")))
                                           (v (s st) (s inp) (s "rejected") (s "active") (v))))))))
    (m "states" (v (s "idle") (s "active"))
       "inputs" inputs
       "outputs" (v (s "ok") (s "rejected"))
       "rejections" (v (s "rejected"))
       "effects" (v (s "reply"))
       "initial" (s "idle")
       "transitions" transitions
       "requirements"
       (v (m "id" (s "can-start")
             "kind" (k "possible")
             "trace" (v (v (s (first inp-names)) (s "ok")))
             "end" (s "active"))))))

(defun %s22-comp (id name caller rel inputs &key (depends-on nil depends-on-p)
                                                (purpose "Handles domain logic")
                                                (obligations '("behavior"))
                                                (code-file "src/comp.py")
                                                (code-sym "handle_req"))
  (let ((args (list :name name
                    :purpose purpose
                    :caller caller
                    :relationship rel
                    :inputs inputs
                    :obligations obligations
                    :code (axdsl:dict :file code-file
                                      :symbol code-sym
                                      :lines "L1-L20"))))
    (when depends-on-p
      (setf args (append args (list :depends-on depends-on))))
    (apply #'axdsl:defcomponent id args)))

(defun %s22-arch (&key (c0-deps nil c0-deps-p)
                       (c1-deps nil c1-deps-p)
                       (c2-deps nil c2-deps-p)
                       (sys-name "Order Authority")
                       (sys-purpose "Manages stateful write authority")
                       (cont-name "Core Controller")
                       (cont-tech "Python 3")
                       (cont-purpose "Executes deterministic transitions")
                       (c0-id "write-ingress")
                       (c0-name "Write Ingress")
                       (c0-caller "Write Client")
                       (c0-rel "Submits writes")
                       (c0-purpose "Admits durable writes"))
  (let ((c0 (if c0-deps-p
                (%s22-comp c0-id c0-name c0-caller c0-rel #("in-0")
                           :purpose c0-purpose :depends-on c0-deps)
                (%s22-comp c0-id c0-name c0-caller c0-rel #("in-0")
                           :purpose c0-purpose)))
        (c1 (if c1-deps-p
                (%s22-comp "health-monitor" "Health Monitor" "Watchdog" "Monitors health" #("in-1")
                           :depends-on c1-deps)
                (%s22-comp "health-monitor" "Health Monitor" "Watchdog" "Monitors health" #("in-1"))))
        (c2 (if c2-deps-p
                (%s22-comp "recovery-controller" "Recovery Controller" "Orchestrator" "Drives promotion" #("in-2")
                           :depends-on c2-deps)
                (%s22-comp "recovery-controller" "Recovery Controller" "Orchestrator" "Drives promotion" #("in-2")))))
    (axdsl:defarchitecture
      :system (axdsl:dict :name sys-name :purpose sys-purpose)
      :container (axdsl:dict :name cont-name :technology cont-tech :purpose cont-purpose)
      :model "behavior"
      :components (axdsl:vec c0 c1 c2))))

(defun %s22-harness (proj-id arch &key (n-inputs 3) (with-events nil) (fail-in-0 nil))
  (let* ((sys (%s22-system n-inputs))
         (ob-sys (m "id" (s "behavior")
                    "kind" (k "finite-system")
                    "binding" (k "bound")
                    "observation-kind" (k "sys/model")
                    "system" sys))
         (base-h (m "schema/version" (i 2)
                    "project/id" (s proj-id)
                    "specs" (v (m "id" (s "s1") "revision" (s "r1") "state" (k "accepted") "approval" axv:+nil+))
                    "tasks" (v (m "id" (s "t1") "spec" (s "s1") "depends-on" (axv:seq->ax-set nil)
                                  "scope" (axv:seq->ax-set (list (s "src/")))
                                  "obligations" (axv:seq->ax-set (list (s "behavior")))))
                    "obligations" (v ob-sys)
                    "rules" (v)
                    "invariants" (v)
                    "gates" (v)
                    "events" (v)
                    "required-observations" (axv:seq->ax-set nil))))
    (when arch
      (setf base-h (axv:ax-map-assoc-kw base-h "architecture" arch)))
    (if (not with-events)
        base-h
        (let* ((cdig (axdsl:contract-digest base-h))
               (subj (concatenate 'string "sha256:" (make-string 64 :initial-element #\a)))
               (inp-names (loop for idx from 0 below n-inputs collect (format nil "in-~D" idx)))
               (obs-trans
                 (axv:seq->ax-vec
                  (loop for st in '("idle" "active")
                        append (loop for inp in inp-names
                                     collect (cond
                                               ((and fail-in-0 (string= st "idle") (string= inp "in-0"))
                                                (v (s st) (s inp) (s "rejected") (s "idle") (v)))
                                               ((string= st "idle")
                                                (v (s st) (s inp) (s "ok") (s "active") (v (s "reply"))))
                                               (t
                                                (v (s st) (s inp) (s "rejected") (s "active") (v))))))))
               (ev-model (m "id" (s "ev-model") "type" (k "observation-recorded")
                            "payload" (m "kind" (k "sys/model")
                                         "complete?" axv:+true+
                                         "rows" (v (v (s cdig) (s subj) (s "idle") obs-trans))))))
          (axv:ax-map-assoc-kw
           (axv:ax-map-assoc-kw base-h "candidate"
                                (m "contract-digest" (k "auto")
                                   "source-digest" (s subj)))
           "events" (v ev-model))))))

(defun %s22-assert-invalid-reason (thunk expected-reason &optional msg)
  (handler-case
      (progn
        (funcall thunk)
        (error "Expected axiom-error ~S (~A) but succeeded" expected-reason (or msg "")))
    (axv:axiom-error (e)
      (assert-equal :invalid (axv:axiom-error-kind e))
      (let* ((det (axv:axiom-error-details e))
             (actual (and (axv:ax-map-p det)
                          (axv:ax-map-get-kw det "reason"))))
        (assert-true (and actual (axv:kw-is actual nil expected-reason))
                     (format nil "~A: expected reason :~A, got ~S (message: ~A)"
                             (or msg "invalid-reason") expected-reason actual
                             (axv:axiom-error-message e)))))))

;;; ------------------------------------------------------------------
;;; 1. DSL c4-dep + defcomponent :depends-on coercion & inspect-markdown

(deftest spec0022-dsl-c4-dep-and-defcomponent
  ;; Valid c4-dep construction
  (let ((dep (axdsl:c4-dep "health-monitor" "Checks liveness")))
    (assert-true (axv:ax-map-p dep))
    (assert-equal "health-monitor" (axv:ax-str-val (axv:ax-map-get-kw dep "target")))
    (assert-equal "Checks liveness" (axv:ax-str-val (axv:ax-map-get-kw dep "relationship"))))

  ;; Fail-closed nil / +ax-nil+ guards on c4-dep
  (assert-axiom-error (:invalid) (axdsl:c4-dep nil "Checks liveness"))
  (assert-axiom-error (:invalid) (axdsl:c4-dep axv:+nil+ "Checks liveness"))
  (assert-axiom-error (:invalid) (axdsl:c4-dep "health-monitor" nil))
  (assert-axiom-error (:invalid) (axdsl:c4-dep "health-monitor" axv:+nil+))

  ;; defcomponent :depends-on valid vector & empty vector, and omission when absent
  (let* ((c-none (%s22-comp "a" "A" "U" "R" #("in-0")))
         (c-empty-vec (%s22-comp "a" "A" "U" "R" #("in-0") :depends-on #()))
         (c-empty-ax (%s22-comp "a" "A" "U" "R" #("in-0") :depends-on (axdsl:vec)))
         (c-with (%s22-comp "a" "A" "U" "R" #("in-0")
                            :depends-on (axdsl:vec (axdsl:c4-dep "b" "Calls B")))))
    (assert-false (axv:ax-map-contains-kw? c-none "depends-on"))
    (assert-true (axv:ax-map-contains-kw? c-empty-vec "depends-on"))
    (assert-equal 0 (axv:ax-count (axv:ax-map-get-kw c-empty-vec "depends-on")))
    (assert-true (axv:ax-map-contains-kw? c-empty-ax "depends-on"))
    (assert-equal 0 (axv:ax-count (axv:ax-map-get-kw c-empty-ax "depends-on")))
    (assert-equal 1 (axv:ax-count (axv:ax-map-get-kw c-with "depends-on"))))

  ;; defcomponent :depends-on fail-closed rejections: nil, +ax-nil+, +ax-false+, scalar, map, set, dotted list
  (dolist (bad-deps (list nil
                          axv:+nil+
                          axv:+false+
                          "health-monitor"
                          42
                          (axdsl:dict :target "b" :relationship "R")
                          (axdsl:set-of "b")
                          (cons (axdsl:c4-dep "b" "R") "dotted-tail")))
    (assert-axiom-error (:invalid)
      (%s22-comp "a" "A" "U" "R" #("in-0") :depends-on bad-deps)))

  ;; inspect-markdown renders ### Component Dependencies with escaped cells when present,
  ;; and omits it when absent or empty
  (let* ((arch-no-deps (%s22-arch))
         (h-no-deps (%s22-harness "s22-insp-none" arch-no-deps))
         (md-no-deps (axdsl:inspect-markdown "(defharness \"s22-insp-none\")" h-no-deps))
         (arch-deps (%s22-arch :c0-deps (axdsl:vec (axdsl:c4-dep "health-monitor" "Checks | `authority` <ok>"))))
         (h-deps (%s22-harness "s22-insp-deps" arch-deps))
         (md-deps (axdsl:inspect-markdown "(defharness \"s22-insp-deps\")" h-deps)))
    (assert-false (search "### Component Dependencies" md-no-deps))
    (assert-substr "### Component Dependencies" md-deps)
    (assert-substr "| Source | Target | Relationship |" md-deps)
    (assert-substr "`write-ingress`" md-deps)
    (assert-substr "`health-monitor`" md-deps)
    (assert-substr "Checks \\u007C \\u0060authority\\u0060 \\u003Cok\\u003E" md-deps)))

;;; ------------------------------------------------------------------
;;; 2. Two-pass validate-architecture! valid paths, digest & projection

(deftest spec0022-validate-architecture-depends-on-valid-and-compat
  ;; Forward (c0 -> c2), backward (c2 -> c0), and mutual (c0 <-> c1) dependencies validate cleanly
  (let* ((arch-legacy (%s22-arch))
         (arch-empty (%s22-arch :c0-deps #() :c1-deps (axdsl:vec) :c2-deps #()))
         (arch-deps (%s22-arch
                     :c0-deps (axdsl:vec (axdsl:c4-dep "recovery-controller" "Notifies on write error")
                                         (axdsl:c4-dep "health-monitor" "Checks serving state"))
                     :c1-deps (axdsl:vec (axdsl:c4-dep "write-ingress" "Fences active writers"))
                     :c2-deps (axdsl:vec (axdsl:c4-dep "health-monitor" "Verifies fence")
                                         (axdsl:c4-dep "write-ingress" "Reopens ingress"))))
         (h-legacy (%s22-harness "s22-compat" arch-legacy :with-events t))
         (h-empty (%s22-harness "s22-compat" arch-empty :with-events t))
         (h-deps (%s22-harness "s22-compat" arch-deps :with-events t)))
    (axh:validate-harness! h-legacy)
    (axh:validate-harness! h-empty)
    (axh:validate-harness! h-deps)

    ;; contract/digest is sensitive to :depends-on
    (let ((d-legacy (axdsl:contract-digest h-legacy))
          (d-empty (axdsl:contract-digest h-empty))
          (d-deps (axdsl:contract-digest h-deps)))
      (assert-false (string= d-legacy d-deps))
      (assert-false (string= d-legacy d-empty))
      (assert-false (string= d-empty d-deps)))

    ;; project-failure-review omits "depends-on" when absent, projects resolved :target-name when present
    (let* ((dec-legacy (axh:evaluate-harness h-legacy))
           (proj-legacy (axarch:project-failure-review h-legacy dec-legacy))
           (comps-legacy (axv:ax-vec-items (axv:ax-map-get-kw proj-legacy "components")))
           (dec-deps (axh:evaluate-harness h-deps))
           (proj-deps (axarch:project-failure-review h-deps dec-deps))
           (comps-deps (axv:ax-vec-items (axv:ax-map-get-kw proj-deps "components"))))
      (assert-true (axv:kw-is (axv:ax-map-get-kw dec-legacy "verdict") nil "allow"))
      (assert-true (axv:kw-is (axv:ax-map-get-kw dec-deps "verdict") nil "allow"))
      ;; Legacy components omit "depends-on" key entirely
      (loop for c across comps-legacy
            do (assert-false (axv:ax-map-contains-kw? c "depends-on")))
      ;; Declared :depends-on projected in order with resolved :target-name
      (let* ((c0 (aref comps-deps 0))
             (c0-d (axv:ax-vec-items (axv:ax-map-get-kw c0 "depends-on"))))
        (assert-equal 2 (length c0-d))
        (assert-equal "recovery-controller" (axv:ax-str-val (axv:ax-map-get-kw (aref c0-d 0) "target")))
        (assert-equal "Recovery Controller" (axv:ax-str-val (axv:ax-map-get-kw (aref c0-d 0) "target-name")))
        (assert-equal "Notifies on write error" (axv:ax-str-val (axv:ax-map-get-kw (aref c0-d 0) "relationship")))
        (assert-equal "health-monitor" (axv:ax-str-val (axv:ax-map-get-kw (aref c0-d 1) "target")))
        (assert-equal "Health Monitor" (axv:ax-str-val (axv:ax-map-get-kw (aref c0-d 1) "target-name"))))))

  ;; 64-component architecture where component 0 depends on all 63 distinct peers validates cleanly
  (let* ((n 64)
         (deps-63 (axv:seq->ax-vec
                   (loop for idx from 1 below n
                         collect (axdsl:c4-dep (format nil "comp-~D" idx)
                                               (format nil "Calls peer ~D" idx)))))
         (comps (axv:seq->ax-vec
                 (loop for idx from 0 below n
                       collect (if (zerop idx)
                                   (%s22-comp "comp-0" "Component 0" "Client" "Calls root"
                                              (vector "in-0") :depends-on deps-63)
                                   (%s22-comp (format nil "comp-~D" idx)
                                              (format nil "Component ~D" idx)
                                              "Client" "Calls peer"
                                              (vector (format nil "in-~D" idx)))))))
         (arch-64 (axdsl:defarchitecture
                    :system (axdsl:dict :name "Large System" :purpose "Tests 64-component cap")
                    :container (axdsl:dict :name "Large Container" :technology "CL" :purpose "Holds 64 comps")
                    :model "behavior"
                    :components comps))
         (h-64 (%s22-harness "s22-cap-64" arch-64 :n-inputs n)))
    (axh:validate-harness! h-64)))

;;; ------------------------------------------------------------------
;;; 3. Fail-closed :depends-on validation (all 6 error categories)

(deftest spec0022-validate-architecture-depends-on-fail-closed
  ;; 3a. :unknown-dependency-target (undeclared ID, invalid ID syntax, non-string target)
  (dolist (bad-target (list (s "ghost-component") (s "bad id with spaces") (i 99)))
    (let* ((arch (%s22-arch :c0-deps (v (m "target" bad-target "relationship" (s "Calls")))))
           (h (%s22-harness "s22-bad-unk" arch)))
      (%s22-assert-invalid-reason (lambda () (axh:validate-harness! h))
                                  "unknown-dependency-target"
                                  "unknown/invalid target")))

  ;; 3b. :self-dependency-forbidden
  (let* ((arch (%s22-arch :c0-deps (axdsl:vec (axdsl:c4-dep "write-ingress" "Calls itself"))))
         (h (%s22-harness "s22-bad-self" arch)))
    (%s22-assert-invalid-reason (lambda () (axh:validate-harness! h))
                                "self-dependency-forbidden"
                                "self dependency"))

  ;; 3c. :duplicate-dependency-target
  (let* ((arch (%s22-arch :c0-deps (axdsl:vec (axdsl:c4-dep "health-monitor" "First edge")
                                              (axdsl:c4-dep "health-monitor" "Duplicate edge"))))
         (h (%s22-harness "s22-bad-dup" arch)))
    (%s22-assert-invalid-reason (lambda () (axh:validate-harness! h))
                                "duplicate-dependency-target"
                                "duplicate target"))

  ;; 3d. :invalid-dependency-relationship (empty, whitespace, non-string, >256 chars)
  (dolist (bad-rel (list (s "")
                         (s "   	  ")
                         (i 123)
                         (s (make-string (1+ axarch:+max-arch-label-length+) :initial-element #\x))))
    (let* ((arch (%s22-arch :c0-deps (v (m "target" (s "health-monitor") "relationship" bad-rel))))
           (h (%s22-harness "s22-bad-rel" arch)))
      (%s22-assert-invalid-reason (lambda () (axh:validate-harness! h))
                                  "invalid-dependency-relationship"
                                  "invalid relationship")))

  ;; 3e. :invalid-component-dependencies (non-vector or >64 entries)
  (let* ((arch-nonvec (%s22-arch))
         (comps (axv:ax-vec-items (axv:ax-map-get-kw arch-nonvec "components")))
         (bad-c0 (axv:ax-map-assoc-kw (aref comps 0) "depends-on" (s "not-a-vec")))
         (arch-bad1 (axv:ax-map-assoc-kw arch-nonvec "components"
                                         (v bad-c0 (aref comps 1) (aref comps 2))))
         (h-nonvec (%s22-harness "s22-bad-nonvec" arch-bad1)))
    (%s22-assert-invalid-reason (lambda () (axh:validate-harness! h-nonvec))
                                "invalid-component-dependencies"
                                "non-vector depends-on"))

  (let* ((deps-65 (axv:seq->ax-vec
                   (loop for idx from 1 to (1+ axarch:+max-component-dependencies+)
                         collect (axdsl:c4-dep "health-monitor" (format nil "Edge ~D" idx)))))
         (arch-over (%s22-arch :c0-deps deps-65))
         (h-over (%s22-harness "s22-bad-over64" arch-over)))
    (%s22-assert-invalid-reason (lambda () (axh:validate-harness! h-over))
                                "invalid-component-dependencies"
                                "over 64 depends-on"))

  ;; 3f. Closed arch-dep-shape! rejections (non-map, missing key, unknown extra key)
  (dolist (bad-entry (list (s "not-a-map")
                           (m "target" (s "health-monitor"))
                           (m "relationship" (s "Calls"))
                           (m "target" (s "health-monitor")
                              "relationship" (s "Calls")
                              "extra" (s "forbidden"))))
    (let* ((arch (%s22-arch :c0-deps (v bad-entry)))
           (h (%s22-harness "s22-bad-shape" arch)))
      (assert-axiom-error (:invalid) (axh:validate-harness! h)))))

;;; ------------------------------------------------------------------
;;; 4. Markdown framing, Component dependencies table, dashed Mermaid & 16-cap

(deftest spec0022-markdown-review-framing-mermaid-dashed-and-cap
  (let* ((arch (%s22-arch
                :c0-id "end"
                :c0-deps (axdsl:vec (axdsl:c4-dep "health-monitor" "checks-authority")
                                    (axdsl:c4-dep "recovery-controller" "Hostile %%{init}%% | `rel` </script>"))))
         (h (%s22-harness "s22-md-proj" arch :with-events t :fail-in-0 t))
         (dec (axh:evaluate-harness h))
         (rmd (axreview:review-markdown h dec))
         (hmd (axreview:harness-markdown h dec)))
    ;; Retitled review-markdown vs unchanged harness-markdown
    (assert-substr "# C4 architecture & failure-injection review for `s22-md-proj`" rmd)
    (assert-false (search "# Visual failure review for" rmd))
    (assert-substr "# Correctness review for `s22-md-proj`" hmd)

    ;; Both render ### Component dependencies table and dashed Mermaid edges with synthetic IDs
    (dolist (md (list rmd hmd))
      (assert-substr "### Component dependencies" md)
      (assert-substr "| Source | Target | Relationship |" md)
      (assert-substr "`end`" md)
      (assert-substr "`health-monitor` (`Health Monitor`)" md)
      (assert-substr "C0 -.->|\"checks-authority\"| C1" md)
      (assert-substr "C0 -.->|\"Label " md)
      (assert-substr "| C2" md)
      (assert-substr "#### Diagram labels" md)
      (assert-substr "class C0 failed" md)
      (assert-false (search "</script>" md))))

  ;; 17-component architecture omits Mermaid above 16 components while keeping dependencies table
  (let* ((n 17)
         (comps (axv:seq->ax-vec
                 (loop for idx from 0 below n
                       collect (if (zerop idx)
                                   (%s22-comp "comp-0" "Component 0" "Client" "Entry"
                                              #("in-0")
                                              :depends-on (axdsl:vec (axdsl:c4-dep "comp-1" "Forwards work")))
                                   (%s22-comp (format nil "comp-~D" idx)
                                              (format nil "Component ~D" idx)
                                              "Client" "Handles"
                                              (vector (format nil "in-~D" idx)))))))
         (arch-17 (axdsl:defarchitecture
                    :system (axdsl:dict :name "BigSys" :purpose "17 components")
                    :container (axdsl:dict :name "BigCont" :technology "CL" :purpose "Holds 17")
                    :model "behavior"
                    :components comps))
         (h-17 (%s22-harness "s22-cap-17" arch-17 :n-inputs n :with-events t))
         (dec-17 (axh:evaluate-harness h-17))
         (rmd-17 (axreview:review-markdown h-17 dec-17)))
    (assert-substr "### Component dependencies" rmd-17)
    (assert-substr "Forwards work" rmd-17)
    (assert-substr "Architecture diagram omitted above 16 components." rmd-17)
    (let* ((arch-start (search "## C4 Architecture" rmd-17))
           (arch-end (search "## Shortest witnessed failures" rmd-17 :start2 arch-start))
           (arch-sec (subseq rmd-17 arch-start arch-end)))
      (assert-false (search "flowchart LR" arch-sec))
      (assert-false (search "C0 -.->" arch-sec)))))

;;; ------------------------------------------------------------------
;;; 5. Offline HTML5 vector SVG, <noscript> static SVG, CSP & XSS/bidi escaping

(deftest spec0022-visual-review-html-svg-noscript-security-and-xss
  (let* ((bidi-str (format nil "Bidi~C~C~C~C~C"
                           (code-char #x200b)
                           (code-char #x2028)
                           (code-char #x2029)
                           (code-char #x202e)
                           (code-char #xfeff)))
         (evil (concatenate 'string "</script><svg onload=alert(1)>&\"' " bidi-str))
         (arch (%s22-arch
                :sys-name (concatenate 'string "Sys " evil)
                :sys-purpose (concatenate 'string "SysPurp " evil)
                :cont-name (concatenate 'string "Cont " evil)
                :cont-purpose (concatenate 'string "ContPurp " evil)
                :c0-name (concatenate 'string "Comp0 " evil)
                :c0-caller (concatenate 'string "Caller0 " evil)
                :c0-rel (concatenate 'string "Rel0 " evil)
                :c0-purpose (concatenate 'string "Purp0 " evil)
                :c0-deps (axdsl:vec (axdsl:c4-dep "health-monitor"
                                                  (concatenate 'string "DepRel " evil)))))
         (h (%s22-harness "s22-xss-svg" arch :with-events t :fail-in-0 t))
         (dec (axh:evaluate-harness h))
         (html (axreview:visual-review-html h dec)))
    ;; Retitled <title>, server-side <h1>, and client JS header
    (assert-substr "<title>Axiom C4 Architecture &amp; Failure Injection Review — s22-xss-svg (DENY)</title>" html)
    (assert-substr "<h1>Axiom C4 Architecture &amp; Failure Injection Review: s22-xss-svg</h1>" html)
    (assert-substr "Axiom C4 Architecture & Failure Injection Review: " html)

    ;; Hidden zero-http:// HTML5 SVG namespace probe outside #axiom-app
    (assert-substr "<svg id=\"c4-svg-ns\"" html)
    (assert-true (< (search "<svg id=\"c4-svg-ns\"" html)
                    (search "<div id=\"axiom-app\">" html)))

    ;; Interactive JS vector SVG markers, all 3 C4 zoom levels, inspector & P2-1 replay sync
    (assert-substr "document.createElementNS(SVG_NS" html)
    (assert-substr "c4-arrow" html)
    (assert-substr "c4-arrow-dep" html)
    (assert-substr "c4-arrow-fail" html)
    (assert-substr "buildC4ContextSvg" html)
    (assert-substr "buildC4ContainerSvg" html)
    (assert-substr "buildC4ComponentsSvg" html)
    (assert-substr "c4-inspector" html)
    (assert-substr "var inspectedId = state.selectedCompId || ownerId;" html)
    (assert-substr "state.selectedCompId = null;" html)

    ;; Deterministic server-side <noscript> static <svg> with disjoint markers and dashed dep edge
    (let* ((ns-start (search "<noscript>" html))
           (ns-end (search "</noscript>" html :start2 ns-start))
           (ns-html (subseq html ns-start ns-end)))
      (assert-substr "<svg class=\"c4-svg c4-svg-noscript c4-noscript-svg\"" ns-html)
      (assert-substr "id=\"c4-ns-arrow\"" ns-html)
      (assert-substr "id=\"c4-ns-arrow-dep\"" ns-html)
      (assert-substr "id=\"c4-ns-arrow-fail\"" ns-html)
      (assert-substr "c4-edge-dep" ns-html)
      (assert-substr "stroke-dasharray=\"6 4\"" ns-html)
      ;; Single-pass html-escape (no double-escaping &amp;lt; or &amp;amp;)
      (assert-substr "&lt;/script&gt;&lt;svg onload=alert(1)&gt;&amp;&quot;&#39;" ns-html)
      (assert-false (search "&amp;lt;" ns-html))
      (assert-false (search "&amp;amp;" ns-html)))

    ;; Strict CSP, ZERO http:// or https://, ZERO unsafe DOM sinks (case-insensitive)
    (assert-substr "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; base-uri 'none'\">" html)
    (dolist (forbidden '("innerHTML" "outerHTML" "insertAdjacentHTML" "document.write"
                         "eval(" "new Function" "http://" "https://" "<link" "<img"
                         "xmlns=\"http"))
      (assert-false (search forbidden html :test #'char-equal)
                    (format nil "Forbidden pattern ~S found in visual-review-html" forbidden)))

    ;; Zero raw XSS payloads and zero raw bidi/invisible codepoints anywhere in HTML
    (assert-false (search "<svg onload=" html :test #'char-equal))
    (assert-false (search "</script><svg" html :test #'char-equal))
    (dolist (cp '(#x200b #x2028 #x2029 #x202e #xfeff))
      (assert-false (find (code-char cp) html)
                    (format nil "Raw invisible/bidi codepoint U+~4,'0X found in HTML" cp)))

    ;; Lossless JSON parse of embedded #axiom-review-data with script-safe escaping
    (let* ((start-tag "<script type=\"application/json\" id=\"axiom-review-data\">")
           (spos (+ (search start-tag html) (length start-tag)))
           (epos (search "</script>" html :start2 spos))
           (json-txt (subseq html spos epos))
           (parsed (axc:json-parse json-txt))
           (c0 (aref (axv:ax-vec-items (axv:ax-map-get-str parsed "components")) 0))
           (dep0 (aref (axv:ax-vec-items (axv:ax-map-get-str c0 "depends-on")) 0)))
      (assert-substr "\\u003c/script\\u003e\\u003csvg" json-txt)
      (assert-substr "\\u202e" json-txt)
      (assert-substr "\\u200b" json-txt)
      (assert-substr "\\ufeff" json-txt)
      (assert-equal "health-monitor" (axv:ax-str-val (axv:ax-map-get-str dep0 "target")))
      (assert-equal "Health Monitor" (axv:ax-str-val (axv:ax-map-get-str dep0 "target-name")))
      (assert-equal (concatenate 'string "DepRel " evil)
                    (axv:ax-str-val (axv:ax-map-get-str dep0 "relationship")))))

  ;; > 16 components uses compact System/Container summary SVG in <noscript>
  (let* ((n 17)
         (comps (axv:seq->ax-vec
                 (loop for idx from 0 below n
                       collect (%s22-comp (format nil "comp-~D" idx)
                                          (format nil "Component ~D" idx)
                                          (format nil "Caller ~D" (mod idx 10))
                                          "Uses"
                                          (vector (format nil "in-~D" idx))))))
         (arch-17 (axdsl:defarchitecture
                    :system (axdsl:dict :name "Big17" :purpose "Summary fallback check")
                    :container (axdsl:dict :name "Cont17" :technology "CL" :purpose "17 comps")
                    :model "behavior"
                    :components comps))
         (h-17 (%s22-harness "s22-html-17" arch-17 :n-inputs n :with-events t))
         (dec-17 (axh:evaluate-harness h-17))
         (html-17 (axreview:visual-review-html h-17 dec-17)))
    (assert-substr "C4 System and Container summary diagram for Big17" html-17)
    (assert-substr "Static fallback shows System/Container summary above 16 components (17 components total)." html-17)
    (assert-false (search "http://" html-17 :test #'char-equal)))

  ;; Harness without :architecture omits <noscript> static C4 SVG cleanly
  (let* ((h-no-arch (%s22-harness "s22-no-arch" nil :with-events t))
         (dec-no-arch (axh:evaluate-harness h-no-arch))
         (html-no-arch (axreview:visual-review-html h-no-arch dec-no-arch)))
    (assert-substr "<svg id=\"c4-svg-ns\"" html-no-arch)
    (assert-false (search "c4-svg-noscript" html-no-arch))))

;;; ------------------------------------------------------------------
;;; 6. lang-spec-value metadata (max-component-dependencies, review help, schema)

(deftest spec0022-lang-spec-and-catalog
  (let* ((ls (axh:lang-spec-value))
         (limits (axv:ax-map-get-kw ls "limits"))
         (cmds (axv:ax-vec-items (axv:ax-map-get-kw ls "cli-commands")))
         (schemas (axv:ax-vec-items (axv:ax-map-get-kw ls "schemas")))
         (review-cmd (find-if (lambda (c)
                                (string= "review" (axv:ax-str-val (axv:ax-map-get-kw c "name"))))
                              cmds))
         (dep-schema (find-if (lambda (sc)
                                (string= "architecture component dependency"
                                         (axv:ax-str-val (axv:ax-map-get-kw sc "context"))))
                              schemas))
         (comp-schema (find-if (lambda (sc)
                                 (string= "architecture component"
                                          (axv:ax-str-val (axv:ax-map-get-kw sc "context"))))
                               schemas)))
    (assert-equal 64 (axv:ax-int-val (axv:ax-map-get-kw limits "max-component-dependencies")))
    (assert-true review-cmd)
    (let ((desc (axv:ax-str-val (axv:ax-map-get-kw review-cmd "doc"))))
      (assert-substr "C4 architecture & failure-injection review" desc)
      (assert-substr "SVG" desc))
    (assert-true dep-schema)
    (assert-equal 2 (axv:ax-count (axv:ax-map-get-kw dep-schema "required")))
    (assert-true comp-schema)
    (assert-true (find-if (lambda (k) (axv:kw-is k nil "depends-on"))
                          (axv:ax-vec-items (axv:ax-map-get-kw comp-schema "optional"))))))
