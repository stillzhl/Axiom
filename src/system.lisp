;;;; Pure decision procedure for finite deterministic atomic systems (0015).
;;;; The owner supplies a total contract. The candidate supplies only a start
;;;; and a transition table. Neither observations nor self-claims define scope.

(defpackage #:axiom.system
  (:nicknames #:axsys)
  (:use #:cl)
  (:export #:+max-pairs+ #:+max-trace-steps+ #:+max-label-length+
           #:+max-system-invariants+ #:+max-invariant-assumptions+
           #:+max-assumption-length+ #:+max-inv-expr-depth+ #:+max-inv-expr-nodes+
           #:+max-exclusions+ #:+max-exclusion-reason-length+ #:+exclusion-categories+
           #:completeness-mode-p #:validate-exclusions!
           #:validate-system! #:check
           #:+history-budget+ #:+max-history-length+
           #:plan-histories #:check-histories #:check-review #:digest!
           #:validate-refinement! #:check-refinement
           #:label! #:single-receipt! #:pair-key #:in-domain!
           #:transition-outcome #:outcome #:tuple! #:item))

(in-package #:axiom.system)

(defconstant +max-pairs+ 4096)
(defconstant +max-trace-steps+ 4096)
(defconstant +max-label-length+ 256)
(defconstant +max-system-invariants+ 128)
(defconstant +max-invariant-assumptions+ 32)
(defconstant +max-assumption-length+ 512)
(defconstant +max-inv-expr-depth+ 32)
(defconstant +max-inv-expr-nodes+ 256)
(defconstant +max-exclusions+ 128)
(defconstant +max-exclusion-reason-length+ 512)

(defparameter +exclusion-categories+
  '("no-rejections" "concurrency" "timing" "hardware" "environment"
    "unmodeled-input" "bounded-depth" "trust-boundary" "other"))

(axv:defschema system-shape! "finite-system"
    ("states" "inputs" "outputs" "initial" "transitions" "requirements")
    ("rejections" "effects" "invariants" "exclusions" "strict?"))
(axv:defschema requirement-shape! "finite-system requirement"
    ("id" "kind" "trace") ("end"))
(axv:defschema system-invariant-shape! "finite-system invariant"
    ("id" "when" "assert") ("assumptions"))
(axv:defschema exclusion-shape! "exclusion"
    ("id" "category" "reason") ("scope"))

(defun field (map key)
  (axv:ax-map-get-kw map key))

(defun tuple! (v size message)
  (axv:ensure! (and (axv:ax-vec-p v) (= (axv:ax-count v) size)) message nil)
  (axv:ax-vec-items v))

(defun item (v n)
  (svref (axv:ax-vec-items v) n))

(defun label! (v)
  (axv:ensure! (and (axv:ax-str-p v)
                    (axv:non-blank-str-p (axv:ax-str-val v) +max-label-length+))
               "Expected nonblank finite-system text of at most 256 characters" nil)
  (axv:ax-str-val v))

(defun digest! (value)
  (axv:ensure! (and (axv:ax-str-p value) (axv:digest-str-p (axv:ax-str-val value)))
               "Expected a sha256 digest" nil)
  value)

(defun single-receipt! (rows)
  (axv:ensure! (and (axv:ax-vec-p rows) (<= (axv:ax-count rows) 1))
               "At most one receipt is permitted per observation source" nil)
  (unless (axv:ax-empty-p rows) (item rows 0)))

(defun has-completeness-field-p (system)
  (or (axv:ax-map-contains-kw? system "rejections")
      (axv:ax-map-contains-kw? system "effects")
      (axv:ax-map-contains-kw? system "invariants")
      (axv:ax-map-contains-kw? system "exclusions")))

(defun completeness-mode-p (system)
  (and (axv:ax-map-p system)
       (or (has-completeness-field-p system)
           (and (axv:ax-map-contains-kw? system "strict?")
                (let ((v (field system "strict?")))
                  (and (axv:ax-bool-p v) (axv:ax-bool-val v)))))))

(defun validate-exclusions! (exclusions)
  "Validate an optional explicit exclusions vector of 0..128 entries."
  (axv:check-strict-data! exclusions)
  (axv:ensure! (and (axv:ax-vec-p exclusions)
                    (<= (axv:ax-count exclusions) +max-exclusions+))
               "Expected :exclusions vector of at most 128 entries"
               (axv:ax-map-of "reason" (axv:kw "invalid-exclusions")))
  (let ((seen-ids (make-hash-table :test #'equal)))
    (loop for entry across (axv:ax-vec-items exclusions)
          do (exclusion-shape! entry)
             (let* ((id-v (field entry "id"))
                    (id-str (label! id-v))
                    (cat (field entry "category"))
                    (reason (field entry "reason")))
               (when (gethash id-str seen-ids)
                 (axv:invalid! "Duplicate exclusion :id"
                               (axv:ax-map-of "reason" (axv:kw "duplicate-exclusion-id")
                                              "id" id-v)))
               (setf (gethash id-str seen-ids) t)
               (axv:ensure! (and (axv:ax-kw-p cat)
                                 (null (axv:ax-kw-ns cat))
                                 (member (axv:ax-kw-name cat) +exclusion-categories+
                                         :test #'string=))
                            "Unknown or invalid exclusion :category"
                            (axv:ax-map-of "reason" (axv:kw "invalid-exclusion-category")
                                           "category" (or cat axv:+nil+)))
               (axv:ensure! (and (axv:ax-str-p reason)
                                 (axv:non-blank-str-p (axv:ax-str-val reason)
                                                      +max-exclusion-reason-length+))
                            "Exclusion :reason must be nonblank text of at most 512 characters"
                            (axv:ax-map-of "reason" (axv:kw "invalid-exclusion-reason")))
               (when (axv:ax-map-contains-kw? entry "scope")
                 (label! (field entry "scope"))))))
  exclusions)

(defun has-no-rejections-exclusion-p (exclusions)
  (and (axv:ax-vec-p exclusions)
       (loop for entry across (axv:ax-vec-items exclusions)
             thereis (axv:kw-is (field entry "category") nil "no-rejections"))))

(defun vocabulary! (system name)
  (let ((values (field system name))
        (index (make-hash-table :test #'equal)))
    (axv:ensure! (and (axv:ax-vec-p values) (<= 1 (axv:ax-count values) +max-pairs+))
                 "Finite-system vocabulary requires 1 to 4096 entries"
                 (axv:ax-map-of "domain" (axv:kw name)))
    (loop for v across (axv:ax-vec-items values)
          for text = (label! v)
          do (when (gethash text index)
               (axv:invalid! "Duplicate finite-system label"
                             (axv:ax-map-of "domain" (axv:kw name) "label" v)))
             (setf (gethash text index) t))
    index))

(defun optional-vocabulary! (system name)
  (let ((values (field system name))
        (index (make-hash-table :test #'equal)))
    (axv:ensure! (and (axv:ax-vec-p values) (<= (axv:ax-count values) +max-pairs+))
                 "Optional finite-system vocabulary requires a vector of 0 to 4096 entries"
                 (axv:ax-map-of "domain" (axv:kw name)))
    (loop for v across (axv:ax-vec-items values)
          for text = (label! v)
          do (when (gethash text index)
               (axv:invalid! "Duplicate finite-system label"
                             (axv:ax-map-of "domain" (axv:kw name) "label" v)))
             (setf (gethash text index) t))
    index))

(defun in-domain! (v domain name)
  (unless (gethash (label! v) domain)
    (axv:invalid! "Unknown finite-system label"
                  (axv:ax-map-of "domain" (axv:kw name) "label" v))))

(defun pair-key (state input)
  (cons (axv:ax-str-val state) (axv:ax-str-val input)))

(defun transition-index! (rows states inputs outputs &optional effects)
  (axv:ensure! (and (axv:ax-vec-p rows) (<= (axv:ax-count rows) +max-pairs+))
               "Expected a finite-system transition vector of at most 4096 rows" nil)
  (let ((index (make-hash-table :test #'equal))
        (expected-arity (if effects 5 4)))
    (loop for row across (axv:ax-vec-items rows)
          do (unless (and (axv:ax-vec-p row) (= (axv:ax-count row) expected-arity))
               (axv:invalid! (if effects
                                 "Expected [state input output next-state [effect ...]]"
                                 "Expected [state input output next-state]")
                             (axv:ax-map-of "reason" (axv:kw "invalid-transition-arity")
                                            "expected" (axv:make-ax-int expected-arity)
                                            "actual" (axv:make-ax-int
                                                      (if (axv:ax-vec-p row)
                                                          (axv:ax-count row)
                                                          -1)))))
             (let* ((cells (axv:ax-vec-items row))
                    (state (svref cells 0))
                    (input (svref cells 1)))
               (in-domain! state states "states")
               (in-domain! input inputs "inputs")
               (in-domain! (svref cells 2) outputs "outputs")
               (in-domain! (svref cells 3) states "states")
               (when effects
                 (let ((effs (svref cells 4))
                       (seen-effs (make-hash-table :test #'equal)))
                   (axv:ensure! (and (axv:ax-vec-p effs) (<= (axv:ax-count effs) +max-pairs+))
                                "Expected a vector of transition effects"
                                (axv:ax-map-of "reason" (axv:kw "invalid-transition-arity")))
                   (loop for eff across (axv:ax-vec-items effs)
                         for etext = (label! eff)
                         do (unless (gethash etext effects)
                              (axv:invalid! "Unknown finite-system effect"
                                            (axv:ax-map-of "reason" (axv:kw "unknown-effect")
                                                           "domain" (axv:kw "effects")
                                                           "label" eff)))
                            (when (gethash etext seen-effs)
                              (axv:invalid! "Duplicate effect in transition row"
                                            (axv:ax-map-of "reason" (axv:kw "duplicate-effect")
                                                           "effect" eff)))
                            (setf (gethash etext seen-effs) t))))
               (let ((key (pair-key state input)))
                 (when (gethash key index)
                   (axv:invalid! "Duplicate finite-system transition"
                                 (axv:ax-map-of "reason" (axv:kw "duplicate-transition-rule")
                                                "state" state "input" input)))
                 (setf (gethash key index) row))))
    index))

(defun validate-requirements! (requirements states inputs outputs)
  (axv:ensure! (and (axv:ax-vec-p requirements) (plusp (axv:ax-count requirements)))
               "A finite system requires at least one named trace" nil)
  (let ((ids (make-hash-table :test #'equal))
        (steps 0))
    (loop for req across (axv:ax-vec-items requirements)
          do (requirement-shape! req)
             (let* ((id (label! (field req "id")))
                    (kind (field req "kind"))
                    (word (field req "trace")))
               (when (gethash id ids)
                 (axv:invalid! "Duplicate finite-system requirement"
                               (axv:ax-map-of "id" (field req "id"))))
               (setf (gethash id ids) t)
               (axv:ensure! (or (axv:kw-is kind nil "possible")
                                (axv:kw-is kind nil "forbidden"))
                            "Expected :possible or :forbidden" nil)
               (when (axv:ax-map-contains-kw? req "end")
                 (in-domain! (field req "end") states "states"))
               (axv:ensure! (and (axv:ax-vec-p word) (plusp (axv:ax-count word)))
                            "A trace must contain at least one [input output] pair" nil)
               (incf steps (axv:ax-count word))
               (axv:ensure! (<= steps +max-trace-steps+)
                            "Finite-system trace budget exceeded (4096 total steps)" nil)
               (loop for pair across (axv:ax-vec-items word)
                     for cells = (tuple! pair 2 "Expected [input output] in trace")
                     do (in-domain! (svref cells 0) inputs "inputs")
                        (in-domain! (svref cells 1) outputs "outputs"))))))

(defun validate-requirement-consistency! (system table)
  "Statically reject contradictory requirements (req-vs-req and model-vs-req) in completeness mode."
  (let* ((reqs (axv:ax-vec-items (field system "requirements")))
         (n (length reqs)))
    ;; 1. Requirement-vs-requirement conflicts in deterministic declaration order
    (loop for i from 0 below n
          for ri = (svref reqs i)
          for ki = (field ri "kind")
          for pi-p = (axv:kw-is ki nil "possible")
          for ti = (axv:ax-vec-items (field ri "trace"))
          for li = (length ti)
          for ei-p = (axv:ax-map-contains-kw? ri "end")
          for ei = (when ei-p (field ri "end"))
          do (loop for j from (1+ i) below n
                   for rj = (svref reqs j)
                   for kj = (field rj "kind")
                   for pj-p = (axv:kw-is kj nil "possible")
                   for tj = (axv:ax-vec-items (field rj "trace"))
                   for lj = (length tj)
                   for ej-p = (axv:ax-map-contains-kw? rj "end")
                   for ej = (when ej-p (field rj "end"))
                   do (cond
                        ((and pi-p pj-p)
                         (let ((diverged nil))
                           (loop for k from 0 below (min li lj)
                                 for in-i = (item (svref ti k) 0)
                                 for out-i = (item (svref ti k) 1)
                                 for in-j = (item (svref tj k) 0)
                                 for out-j = (item (svref tj k) 1)
                                 do (unless (axv:ax-equal in-i in-j)
                                      (setf diverged t)
                                      (return))
                                    (unless (axv:ax-equal out-i out-j)
                                      (axv:invalid!
                                       "Contradictory possible requirements: conflicting outputs for shared input prefix"
                                       (axv:ax-map-of "reason" (axv:kw "contradictory-requirements")
                                                      "conflict-kind" (axv:kw "conflicting-possible-outputs")
                                                      "first" (field ri "id")
                                                      "second" (field rj "id")
                                                      "step" (axv:make-ax-int (1+ k))
                                                      "input" in-i
                                                      "first-output" out-i
                                                      "second-output" out-j))))
                           (when (and (not diverged) (= li lj) ei-p ej-p
                                      (not (axv:ax-equal ei ej)))
                             (axv:invalid!
                              "Contradictory possible requirements: conflicting :end states for identical trace"
                              (axv:ax-map-of "reason" (axv:kw "contradictory-requirements")
                                             "conflict-kind" (axv:kw "conflicting-possible-ends")
                                             "first" (field ri "id")
                                             "second" (field rj "id")
                                             "first-end" ei
                                             "second-end" ej)))))
                        ((or pi-p pj-p)
                         (let* ((p (if pi-p ri rj))
                                (f (if pi-p rj ri))
                                (tp (if pi-p ti tj))
                                (tf (if pi-p tj ti))
                                (lp (if pi-p li lj))
                                (lf (if pi-p lj li))
                                (ep-p (if pi-p ei-p ej-p))
                                (ep (if pi-p ei ej))
                                (ef-p (if pi-p ej-p ei-p))
                                (ef (if pi-p ej ei)))
                           (when (and (<= lf lp)
                                      (loop for k from 0 below lf
                                            always (axv:ax-equal (svref tf k) (svref tp k)))
                                      (or (not ef-p)
                                          (and (= lf lp) ep-p (axv:ax-equal ep ef))))
                             (axv:invalid!
                              "Contradictory requirements: :possible requirement conflicts with :forbidden requirement"
                              (axv:ax-map-of "reason" (axv:kw "contradictory-requirements")
                                             "conflict-kind" (axv:kw "possible-forbidden-conflict")
                                             "possible" (field p "id")
                                             "forbidden" (field f "id")))))))))
    ;; 2. Model-vs-requirement conflicts in declaration order
    (let ((initial (field system "initial")))
      (loop for req across reqs
            for sim = (simulate req initial table)
            unless (axv:kw-is (field sim "result") nil "allow")
              do (if (axv:kw-is (field req "kind") nil "possible")
                     (axv:invalid!
                      "Possible requirement contradicts declared model"
                      (axv:ax-map-of "reason" (axv:kw "contradictory-requirement")
                                     "conflict-kind" (axv:kw "possible-contradicts-model")
                                     "requirement" (field req "id")
                                     "simulation" sim))
                     (axv:invalid!
                      "Forbidden requirement is permitted by declared model"
                      (axv:ax-map-of "reason" (axv:kw "contradictory-requirement")
                                     "conflict-kind" (axv:kw "forbidden-permitted-by-model")
                                     "requirement" (field req "id")
                                     "simulation" sim)))))))

;;; ------------------------------------------------------------------
;;; Closed Pure Transition-Row Invariant Compiler & Exhaustive Prover

(defstruct (inv-ctx (:constructor %make-inv-ctx))
  (states nil :read-only t)
  (inputs nil :read-only t)
  (outputs nil :read-only t)
  (rejections nil :read-only t)
  (effects nil :read-only t)
  (node-count 0 :type integer))

(defun inv-bump! (ctx depth)
  (when (> depth +max-inv-expr-depth+)
    (axv:invalid! "Finite-system invariant expression exceeds depth limit (32)"
                  (axv:ax-map-of "reason" (axv:kw "invalid-invariant-expr"))))
  (incf (inv-ctx-node-count ctx))
  (when (> (inv-ctx-node-count ctx) +max-inv-expr-nodes+)
    (axv:invalid! "Finite-system invariant expression exceeds node limit (256)"
                  (axv:ax-map-of "reason" (axv:kw "invalid-invariant-expr")))))

(defun require-inv-domain! (table domain-name expr-desc)
  (unless table
    (axv:invalid! (format nil "~A requires declared :~A on finite-system" expr-desc domain-name)
                  (axv:ax-map-of "reason" (axv:kw "missing-domain-declaration")
                                 "domain" (axv:kw domain-name)))))

(defun domain-label-sort-p (sort)
  (or (eq sort :state-label) (eq sort :input-label) (eq sort :output-label)))

(defun domain-for-sort (sort ctx)
  (case sort
    (:state-label (values (inv-ctx-states ctx) "states"))
    (:input-label (values (inv-ctx-inputs ctx) "inputs"))
    (:output-label (values (inv-ctx-outputs ctx) "outputs"))))

(defun compile-inv-value (expr ctx depth)
  "Compile a transition-row value expression. Returns (values sort fn raw-ax-val)."
  (inv-bump! ctx depth)
  (cond
    ((and (axv:ax-kw-p expr) (null (axv:ax-kw-ns expr)))
     (let ((name (axv:ax-kw-name expr)))
       (cond
         ((string= name "state")
          (values :state-label (lambda (row) (axv:ax-str-val (item row 0))) nil))
         ((string= name "input")
          (values :input-label (lambda (row) (axv:ax-str-val (item row 1))) nil))
         ((string= name "output")
          (values :output-label (lambda (row) (axv:ax-str-val (item row 2))) nil))
         ((string= name "next")
          (values :state-label (lambda (row) (axv:ax-str-val (item row 3))) nil))
         ((string= name "effect-count")
          (require-inv-domain! (inv-ctx-effects ctx) "effects" ":effect-count")
          (values :int (lambda (row) (axv:ax-count (item row 4))) nil))
         ((string= name "is-rejection?")
          (require-inv-domain! (inv-ctx-rejections ctx) "rejections" ":is-rejection?")
          (let ((rejs (inv-ctx-rejections ctx)))
            (values :bool (lambda (row) (not (null (gethash (axv:ax-str-val (item row 2)) rejs)))) nil)))
         (t (axv:invalid! "Unknown finite-system invariant value keyword"
                          (axv:ax-map-of "reason" (axv:kw "invalid-invariant-expr")
                                         "keyword" expr))))))
    ((axv:ax-str-p expr)
     (let ((s (label! expr)))
       (values :str-literal (lambda (row) (declare (ignore row)) s) expr)))
    ((axv:ax-int-p expr)
     (let ((n (axv:ax-int-val expr)))
       (values :int (lambda (row) (declare (ignore row)) n) expr)))
    ((axv:ax-bool-p expr)
     (let ((b (axv:ax-bool-val expr)))
       (values :bool (lambda (row) (declare (ignore row)) b) expr)))
    (t (axv:invalid! "Invalid value expression in finite-system invariant"
                     (axv:ax-map-of "reason" (axv:kw "invalid-invariant-expr"))))))

(defun compile-inv-bool (expr ctx depth)
  "Compile a closed pure transition-row boolean predicate into (lambda (row) -> boolean)."
  (inv-bump! ctx depth)
  (cond
    ((axv:ax-bool-p expr)
     (let ((b (axv:ax-bool-val expr)))
       (lambda (row) (declare (ignore row)) b)))
    ((axv:kw-is expr nil "is-rejection?")
     (require-inv-domain! (inv-ctx-rejections ctx) "rejections" ":is-rejection?")
     (let ((rejs (inv-ctx-rejections ctx)))
       (lambda (row) (not (null (gethash (axv:ax-str-val (item row 2)) rejs))))))
    ((axv:ax-vec-p expr)
     (when (axv:ax-empty-p expr)
       (axv:invalid! "Empty vector in finite-system invariant"
                     (axv:ax-map-of "reason" (axv:kw "invalid-invariant-expr"))))
     (let* ((items (axv:ax-vec-items expr))
            (op (svref items 0))
            (arity (1- (length items))))
       (unless (and (axv:ax-kw-p op) (null (axv:ax-kw-ns op)))
         (axv:invalid! "Finite-system invariant operator must be an unqualified keyword"
                       (axv:ax-map-of "reason" (axv:kw "invalid-invariant-expr"))))
       (let ((op-name (axv:ax-kw-name op)))
         (cond
           ((string= op-name "and")
            (unless (>= arity 1)
              (axv:invalid! ":and requires at least 1 operand"
                            (axv:ax-map-of "reason" (axv:kw "invalid-invariant-expr"))))
            (let ((fns (loop for i from 1 below (length items)
                             collect (compile-inv-bool (svref items i) ctx (1+ depth)))))
              (lambda (row) (every (lambda (fn) (funcall fn row)) fns))))
           ((string= op-name "or")
            (unless (>= arity 1)
              (axv:invalid! ":or requires at least 1 operand"
                            (axv:ax-map-of "reason" (axv:kw "invalid-invariant-expr"))))
            (let ((fns (loop for i from 1 below (length items)
                             collect (compile-inv-bool (svref items i) ctx (1+ depth)))))
              (lambda (row) (some (lambda (fn) (funcall fn row)) fns))))
           ((string= op-name "not")
            (unless (= arity 1)
              (axv:invalid! ":not requires exactly 1 operand"
                            (axv:ax-map-of "reason" (axv:kw "invalid-invariant-expr"))))
            (let ((fn (compile-inv-bool (svref items 1) ctx (1+ depth))))
              (lambda (row) (not (funcall fn row)))))
           ((string= op-name "implies")
            (unless (= arity 2)
              (axv:invalid! ":implies requires exactly 2 operands"
                            (axv:ax-map-of "reason" (axv:kw "invalid-invariant-expr"))))
            (let ((fa (compile-inv-bool (svref items 1) ctx (1+ depth)))
                  (fb (compile-inv-bool (svref items 2) ctx (1+ depth))))
              (lambda (row) (or (not (funcall fa row)) (funcall fb row)))))
           ((string= op-name "is-rejection")
            (unless (= arity 0)
              (axv:invalid! ":is-rejection takes 0 operands"
                            (axv:ax-map-of "reason" (axv:kw "invalid-invariant-expr"))))
            (require-inv-domain! (inv-ctx-rejections ctx) "rejections" "[:is-rejection]")
            (let ((rejs (inv-ctx-rejections ctx)))
              (lambda (row) (not (null (gethash (axv:ax-str-val (item row 2)) rejs))))))
           ((string= op-name "no-effects")
            (unless (= arity 0)
              (axv:invalid! ":no-effects takes 0 operands"
                            (axv:ax-map-of "reason" (axv:kw "invalid-invariant-expr"))))
            (require-inv-domain! (inv-ctx-effects ctx) "effects" "[:no-effects]")
            (lambda (row) (zerop (axv:ax-count (item row 4)))))
           ((string= op-name "has-effect")
            (unless (= arity 1)
              (axv:invalid! ":has-effect requires exactly 1 string operand"
                            (axv:ax-map-of "reason" (axv:kw "invalid-invariant-expr"))))
            (require-inv-domain! (inv-ctx-effects ctx) "effects" "[:has-effect]")
            (inv-bump! ctx (1+ depth))
            (let ((arg (svref items 1)))
              (unless (axv:ax-str-p arg)
                (axv:invalid! ":has-effect operand must be a declared effect string"
                              (axv:ax-map-of "reason" (axv:kw "invalid-invariant-expr"))))
              (let ((ename (label! arg)))
                (unless (gethash ename (inv-ctx-effects ctx))
                  (axv:invalid! "Unknown finite-system effect in :has-effect"
                                (axv:ax-map-of "reason" (axv:kw "unknown-effect")
                                               "domain" (axv:kw "effects")
                                               "label" arg)))
                (lambda (row)
                  (loop for e across (axv:ax-vec-items (item row 4))
                        thereis (string= (axv:ax-str-val e) ename))))))
           ((string= op-name "in")
            (unless (= arity 2)
              (axv:invalid! ":in requires [field [v1 ...]]"
                            (axv:ax-map-of "reason" (axv:kw "invalid-invariant-expr"))))
            (inv-bump! ctx (1+ depth))
            (inv-bump! ctx (1+ depth))
            (let ((fkw (svref items 1))
                  (vals (svref items 2)))
              (unless (and (axv:ax-kw-p fkw) (null (axv:ax-kw-ns fkw)))
                (axv:invalid! ":in field must be :state, :input, :output, or :next"
                              (axv:ax-map-of "reason" (axv:kw "invalid-invariant-expr"))))
              (unless (and (axv:ax-vec-p vals) (plusp (axv:ax-count vals)))
                (axv:invalid! ":in values must be a non-empty vector of domain literals"
                              (axv:ax-map-of "reason" (axv:kw "invalid-invariant-expr"))))
              (let* ((fname (axv:ax-kw-name fkw))
                     (idx-domain
                       (cond
                         ((string= fname "state") (list 0 (inv-ctx-states ctx) "states"))
                         ((string= fname "input") (list 1 (inv-ctx-inputs ctx) "inputs"))
                         ((string= fname "output") (list 2 (inv-ctx-outputs ctx) "outputs"))
                         ((string= fname "next") (list 3 (inv-ctx-states ctx) "states"))
                         (t (axv:invalid! ":in field must be :state, :input, :output, or :next"
                                          (axv:ax-map-of "reason" (axv:kw "invalid-invariant-expr")
                                                         "field" fkw)))))
                     (idx (first idx-domain))
                     (domain (second idx-domain))
                     (dname (third idx-domain))
                     (allowed (make-hash-table :test #'equal)))
                (loop for v across (axv:ax-vec-items vals)
                      do (inv-bump! ctx (+ depth 2))
                         (in-domain! v domain dname)
                         (setf (gethash (axv:ax-str-val v) allowed) t))
                (lambda (row)
                  (not (null (gethash (axv:ax-str-val (item row idx)) allowed)))))))
           ((or (string= op-name "=") (string= op-name "not="))
            (unless (= arity 2)
              (axv:invalid! (format nil ":~A requires exactly 2 operands" op-name)
                            (axv:ax-map-of "reason" (axv:kw "invalid-invariant-expr"))))
            (let ((negate (string= op-name "not=")))
              (multiple-value-bind (ls lfn lraw) (compile-inv-value (svref items 1) ctx (1+ depth))
                (multiple-value-bind (rs rfn rraw) (compile-inv-value (svref items 2) ctx (1+ depth))
                  (cond
                    ((and (eq ls :str-literal) (eq rs :str-literal))
                     (axv:invalid! "Unanchored string literal comparison is not permitted in finite-system invariants"
                                   (axv:ax-map-of "reason" (axv:kw "sort-mismatch"))))
                    ((and (domain-label-sort-p ls) (eq rs :str-literal))
                     (multiple-value-bind (dom dname) (domain-for-sort ls ctx)
                       (in-domain! rraw dom dname)))
                    ((and (eq ls :str-literal) (domain-label-sort-p rs))
                     (multiple-value-bind (dom dname) (domain-for-sort rs ctx)
                       (in-domain! lraw dom dname)))
                    ((eq ls rs) nil)
                    (t
                     (axv:invalid! "Sort mismatch in finite-system invariant comparison"
                                   (axv:ax-map-of "reason" (axv:kw "sort-mismatch")
                                                  "lhs-sort" (axv:kw (string-downcase (symbol-name ls)))
                                                  "rhs-sort" (axv:kw (string-downcase (symbol-name rs)))))))
                  (if negate
                      (lambda (row) (not (equal (funcall lfn row) (funcall rfn row))))
                      (lambda (row) (equal (funcall lfn row) (funcall rfn row))))))))
           (t (axv:invalid! "Unsupported operator in finite-system invariant"
                            (axv:ax-map-of "reason" (axv:kw "invalid-invariant-expr")
                                           "op" op)))))))
    (t (axv:invalid! "Invalid boolean expression in finite-system invariant"
                     (axv:ax-map-of "reason" (axv:kw "invalid-invariant-expr"))))))

(defun row->witness-map (row has-effects-p)
  (let ((base (axv:ax-map-of "state" (item row 0)
                             "input" (item row 1)
                             "output" (item row 2)
                             "next" (item row 3))))
    (if has-effects-p
        (axv:ax-map-assoc-kw base "effects" (item row 4))
        base)))

(defun validate-invariant-assumptions! (inv)
  (if (not (axv:ax-map-contains-kw? inv "assumptions"))
      (axv:ax-vec-of)
      (let ((av (field inv "assumptions")))
        (axv:ensure! (and (axv:ax-vec-p av)
                          (<= (axv:ax-count av) +max-invariant-assumptions+))
                     "Invariant :assumptions must be a vector of at most 32 nonblank strings"
                     (axv:ax-map-of "reason" (axv:kw "invalid-assumptions")))
        (loop for s across (axv:ax-vec-items av)
              do (axv:ensure! (and (axv:ax-str-p s)
                                   (axv:non-blank-str-p (axv:ax-str-val s) +max-assumption-length+))
                              "Each invariant assumption must be nonblank text of at most 512 characters"
                              (axv:ax-map-of "reason" (axv:kw "invalid-assumptions"))))
        av)))

(defun validate-and-prove-invariants! (system states inputs outputs rejections effects table)
  "Validate all declared system invariants and exhaustively prove each over all |states|*|inputs| rows."
  (let ((invs (field system "invariants"))
        (has-effects-p (not (null effects)))
        (seen-ids (make-hash-table :test #'equal))
        (ordered-rows nil)
        (compiled-list nil))
    (axv:ensure! (and (axv:ax-vec-p invs)
                      (<= (axv:ax-count invs) +max-system-invariants+))
                 "Expected :invariants vector of at most 128 entries"
                 (axv:ax-map-of "reason" (axv:kw "invalid-invariants")))
    ;; Materialize declared rows in deterministic (states x inputs) declaration order
    (loop for st across (axv:ax-vec-items (field system "states"))
          do (loop for inp across (axv:ax-vec-items (field system "inputs"))
                   do (push (gethash (pair-key st inp) table) ordered-rows)))
    (setf ordered-rows (nreverse ordered-rows))
    (let ((total (length ordered-rows)))
      (loop for inv across (axv:ax-vec-items invs)
            do (system-invariant-shape! inv)
               (let* ((id-v (field inv "id"))
                      (id-str (label! id-v))
                      (when-expr (field inv "when"))
                      (assert-expr (field inv "assert"))
                      (assumptions (validate-invariant-assumptions! inv)))
                 (when (gethash id-str seen-ids)
                   (axv:invalid! "Duplicate finite-system invariant :id"
                                 (axv:ax-map-of "reason" (axv:kw "duplicate-invariant-id")
                                                "id" id-v)))
                 (setf (gethash id-str seen-ids) t)
                 (let* ((wctx (%make-inv-ctx :states states :inputs inputs :outputs outputs
                                             :rejections rejections :effects effects))
                        (actx (%make-inv-ctx :states states :inputs inputs :outputs outputs
                                             :rejections rejections :effects effects))
                        (when-fn (compile-inv-bool when-expr wctx 0))
                        (assert-fn (compile-inv-bool assert-expr actx 0))
                        (matched 0)
                        (first-witness nil))
                   (dolist (row ordered-rows)
                     (when (funcall when-fn row)
                       (incf matched)
                       (unless first-witness
                         (setf first-witness (row->witness-map row has-effects-p)))
                       (unless (funcall assert-fn row)
                         (axv:invalid! "Finite-system invariant contradicted by declared model"
                                       (axv:ax-map-of "reason" (axv:kw "invariant-contradicts-model")
                                                      "invariant" id-v
                                                      "counterexample" (row->witness-map row has-effects-p))))))
                   (when (zerop matched)
                     (axv:invalid! "Finite-system invariant premise matches zero declared transitions"
                                   (axv:ax-map-of "reason" (axv:kw "vacuous-invariant-premise")
                                                  "invariant" id-v
                                                  "checked-transitions" (axv:make-ax-int total))))
                   (let ((proof (axv:ax-map-of
                                 "id" id-v
                                 "status" (axv:kw "proved")
                                 "proof-scope" (axv:kw "all-declared-transitions")
                                 "checked-transitions" (axv:make-ax-int total)
                                 "total-transitions" (axv:make-ax-int total)
                                 "matched-transitions" (axv:make-ax-int matched)
                                 "assumptions" assumptions
                                 "when" when-expr
                                 "assert" assert-expr
                                 "premise-witness" first-witness)))
                     (push (list :proof proof :when-fn when-fn :assert-fn assert-fn)
                           compiled-list))))))
    (nreverse compiled-list)))

(defun validate-system! (system)
  "Validate the owner's entire system independently of any candidate."
  (axv:check-strict-data! system)
  (system-shape! system)
  (when (axv:ax-map-contains-kw? system "strict?")
    (let ((sv (field system "strict?")))
      (axv:ensure! (axv:ax-bool-p sv)
                   "Finite-system :strict? must be a Boolean"
                   (axv:ax-map-of "reason" (axv:kw "invalid-strict-flag")))
      (when (and (not (axv:ax-bool-val sv))
                 (has-completeness-field-p system))
        (axv:invalid! "Cannot set :strict? false alongside completeness fields"
                      (axv:ax-map-of "reason" (axv:kw "contradictory-strict-flag"))))))
  (let* ((comp-mode (completeness-mode-p system))
         (states (vocabulary! system "states"))
         (inputs (vocabulary! system "inputs"))
         (outputs (vocabulary! system "outputs"))
         (expected (* (hash-table-count states) (hash-table-count inputs)))
         (exclusions (when (axv:ax-map-contains-kw? system "exclusions")
                       (validate-exclusions! (field system "exclusions"))))
         (effects (when (axv:ax-map-contains-kw? system "effects")
                    (optional-vocabulary! system "effects")))
         (rejections nil))
    (axv:ensure! (<= expected +max-pairs+) "Finite system exceeds 4096 state/input pairs" nil)
    (in-domain! (field system "initial") states "states")
    (when (and comp-mode (not (axv:ax-map-contains-kw? system "rejections")))
      (axv:invalid! "Completeness-mode finite system requires declared :rejections"
                    (axv:ax-map-of "reason" (axv:kw "missing-rejection-rules"))))
    (when (axv:ax-map-contains-kw? system "rejections")
      (setf rejections (optional-vocabulary! system "rejections"))
      (loop for rej across (axv:ax-vec-items (field system "rejections"))
            do (in-domain! rej outputs "outputs")))
    (let ((table (transition-index! (field system "transitions") states inputs outputs effects)))
      ;; The table is a subset of the product with no repeated keys. Equal
      ;; cardinality establishes totality even for unreachable states.
      (when (/= expected (hash-table-count table))
        (let ((missing-rules nil))
          (loop for st across (axv:ax-vec-items (field system "states"))
                do (loop for inp across (axv:ax-vec-items (field system "inputs"))
                         unless (gethash (pair-key st inp) table)
                           do (push (axv:ax-vec-of st inp) missing-rules)))
          (axv:invalid! "Incomplete finite-system contract"
                        (axv:ax-map-of "reason" (axv:kw "incomplete-rules")
                                       "expected" (axv:make-ax-int expected)
                                       "declared" (axv:make-ax-int (hash-table-count table))
                                       "missing-rules" (axv:seq->ax-vec (nreverse missing-rules))))))
      (when comp-mode
        (let ((rej-vec (field system "rejections"))
              (no-rej-excl-p (has-no-rejections-exclusion-p exclusions)))
          (if (axv:ax-empty-p rej-vec)
              (unless no-rej-excl-p
                (axv:invalid! "Empty :rejections requires a :no-rejections system exclusion"
                              (axv:ax-map-of "reason" (axv:kw "missing-rejection-rules"))))
              (progn
                (when no-rej-excl-p
                  (axv:invalid! "System with non-empty :rejections cannot declare a :no-rejections exclusion"
                                (axv:ax-map-of "reason" (axv:kw "contradictory-no-rejections-exclusion"))))
                (let ((emitted (make-hash-table :test #'equal))
                      (uncovered nil))
                  (maphash (lambda (k row)
                             (declare (ignore k))
                             (setf (gethash (axv:ax-str-val (item row 2)) emitted) t))
                           table)
                  (loop for rej across (axv:ax-vec-items rej-vec)
                        unless (gethash (axv:ax-str-val rej) emitted)
                          do (push rej uncovered))
                  (when uncovered
                    (axv:invalid! "Declared rejection output is never emitted by any transition rule"
                                  (axv:ax-map-of "reason" (axv:kw "missing-rejection-rules")
                                                 "uncovered-rejections" (axv:seq->ax-vec (nreverse uncovered))))))))))
      (validate-requirements! (field system "requirements") states inputs outputs)
      (when comp-mode
        (validate-requirement-consistency! system table))
      (let ((inv-proofs (when (axv:ax-map-contains-kw? system "invariants")
                          (validate-and-prove-invariants! system states inputs outputs
                                                          rejections effects table))))
        (values system states inputs outputs table effects rejections inv-proofs)))))

(defun candidate! (models states inputs outputs &optional effects)
  (axv:check-strict-data! models)
  (axv:ensure! (and (axv:ax-vec-p models) (<= (axv:ax-count models) 1))
               "Expected at most one candidate finite-system model" nil)
  (if (axv:ax-empty-p models)
      (values nil (make-hash-table :test #'equal))
      (let* ((pair (tuple! (item models 0) 2 "Expected candidate [initial transitions]"))
             (initial (svref pair 0)))
        (in-domain! initial states "states")
        (values initial (transition-index! (svref pair 1) states inputs outputs effects)))))

(defun bound-model-receipt! (models)
  "Validate bound model receipt wire format and duplicates before staleness checks.
   Accepts uniform 4- or 5-tuple rows so stale receipts from a pre-:effects contract
   still yield :defer :stale-contract before current-system arity enforcement."
  (axv:check-strict-data! models)
  (let ((receipt (single-receipt! models)))
    (when receipt
      (when (and (axv:ax-vec-p receipt) (= (axv:ax-count receipt) 2))
        (axv:invalid!
         "Bound finite-system obligation requires [contract-digest subject-digest initial transitions], not legacy [initial transitions]"
         (axv:ax-map-of "reason" (axv:kw "legacy-model-receipt"))))
      (let* ((cells (tuple! receipt 4
                            "Expected bound model receipt [contract-digest subject-digest initial transitions]"))
             (rows (svref cells 3))
             (seen (make-hash-table :test #'equal))
             (row-arity nil))
        (digest! (svref cells 0))
        (digest! (svref cells 1))
        (label! (svref cells 2))
        (axv:ensure! (and (axv:ax-vec-p rows) (<= (axv:ax-count rows) +max-pairs+))
                     "Expected a finite-system transition vector of at most 4096 rows" nil)
        (loop for row across (axv:ax-vec-items rows)
              do (unless (and (axv:ax-vec-p row)
                              (or (= (axv:ax-count row) 4)
                                  (= (axv:ax-count row) 5)))
                   (axv:invalid! "Expected 4-tuple or 5-tuple transition row in bound model receipt"
                                 (axv:ax-map-of "reason" (axv:kw "invalid-transition-arity"))))
                 (if row-arity
                     (unless (= (axv:ax-count row) row-arity)
                       (axv:invalid! "Mixed transition arities in bound model receipt"
                                     (axv:ax-map-of "reason" (axv:kw "invalid-transition-arity"))))
                     (setf row-arity (axv:ax-count row)))
                 (let* ((row-cells (axv:ax-vec-items row))
                        (state (svref row-cells 0))
                        (input (svref row-cells 1)))
                   (label! state)
                   (label! input)
                   (label! (svref row-cells 2))
                   (label! (svref row-cells 3))
                   (when (= row-arity 5)
                     (let ((effs (svref row-cells 4))
                           (seen-effs (make-hash-table :test #'equal)))
                       (axv:ensure! (and (axv:ax-vec-p effs) (<= (axv:ax-count effs) +max-pairs+))
                                    "Expected a vector of transition effects"
                                    (axv:ax-map-of "reason" (axv:kw "invalid-transition-arity")))
                       (loop for eff across (axv:ax-vec-items effs)
                             for etext = (label! eff)
                             do (when (gethash etext seen-effs)
                                  (axv:invalid! "Duplicate effect in transition row"
                                                (axv:ax-map-of "reason" (axv:kw "duplicate-effect")
                                                               "effect" eff)))
                                (setf (gethash etext seen-effs) t))))
                   (let ((key (pair-key state input)))
                     (when (gethash key seen)
                       (axv:invalid! "Duplicate finite-system transition"
                                     (axv:ax-map-of "reason" (axv:kw "duplicate-transition-rule")
                                                    "state" state "input" input)))
                     (setf (gethash key seen) t))))))
    receipt))

(defun reachable (initial table inputs)
  "Breadth-first closure over known transitions in declared input order."
  (let ((seen (make-hash-table :test #'equal))
        (queue (make-array 8 :adjustable t :fill-pointer 0)))
    (flet ((discover (s)
             (unless (gethash (axv:ax-str-val s) seen)
               (setf (gethash (axv:ax-str-val s) seen) t)
               (vector-push-extend s queue))))
      (when initial (discover initial))
      (loop for i from 0 while (< i (length queue))
            do (loop for input across inputs
                     for row = (gethash (pair-key (aref queue i) input) table)
                     when row do (discover (item row 3)))))
    (axv:seq->ax-vec queue)))

(defun simulate (req initial table &optional (missing-reason "missing-model"))
  "The first differing output refutes a word. A missing edge cannot refute it."
  (let* ((kind (field req "kind"))
         (possible (axv:kw-is kind nil "possible"))
         (end (field req "end"))
         (state initial)
         (steps nil))
    (flet ((finish (result reason)
             (return-from simulate
               (axv:ax-map-of "id" (field req "id") "kind" kind
                              "result" (axv:kw result) "reason" (axv:kw reason)
                              "steps" (axv:seq->ax-vec (nreverse steps))
                              "end" (or state axv:+nil+)))))
      (unless initial (finish "defer" missing-reason))
      (loop for pair across (axv:ax-vec-items (field req "trace"))
            for row = (gethash (pair-key state (item pair 0)) table)
            do (unless row (finish "defer" "missing-transition"))
               (push row steps)
               (setf state (item row 3))
               (unless (axv:ax-equal (item pair 1) (item row 2))
                 (finish (if possible "deny" "allow") "output-mismatch")))
      (when (and end (not (axv:ax-equal end state)))
        (finish (if possible "deny" "allow") "end-mismatch"))
      (finish (if possible "allow" "deny") "trace-matched"))))

(defun outcome (row)
  (axv:ax-vec-of (item row 2) (item row 3)))

(defun transition-outcome (row has-effects-p)
  (if has-effects-p
      (axv:ax-vec-of (item row 2) (item row 3) (item row 4))
      (outcome row)))

(defun compare-tables (system declared actual &optional has-effects-p)
  "Scan the full product, in declaration order independent of candidate order."
  (let ((missing nil) (difference nil) (ordered nil))
    (loop for state across (axv:ax-vec-items (field system "states"))
          do (loop for input across (axv:ax-vec-items (field system "inputs"))
                   for key = (pair-key state input)
                   for row = (gethash key actual)
                   for spec = (gethash key declared)
                   do (cond
                        ((null row) (push (axv:ax-vec-of state input) missing))
                        (t
                         (push row ordered)
                         (unless (or difference (axv:ax-equal row spec))
                           (setf difference
                                 (axv:ax-map-of "state" state "input" input
                                                "expected" (transition-outcome spec has-effects-p)
                                                "actual" (transition-outcome row has-effects-p))))))))
    (values (axv:seq->ax-vec (nreverse missing)) difference
            (axv:seq->ax-vec (nreverse ordered)))))

(defun evaluate-candidate-invariants (inv-proofs ordered has-effects-p stale missing initial)
  "Attach candidate verification status to each proved contract invariant."
  (let ((rows (axv:ax-vec-items ordered))
        (complete-p (and (null stale) (axv:ax-empty-p missing) (not (null initial)))))
    (axv:seq->ax-vec
     (loop for entry in inv-proofs
           for proof = (getf entry :proof)
           for when-fn = (getf entry :when-fn)
           for assert-fn = (getf entry :assert-fn)
           collect (let ((cand-matched 0)
                         (cand-violation nil))
                     (loop for row across rows
                           when (funcall when-fn row)
                             do (incf cand-matched)
                                (unless (or cand-violation (funcall assert-fn row))
                                  (setf cand-violation (row->witness-map row has-effects-p))))
                     (cond
                       (cand-violation
                        (axv:ax-map-assoc-kw
                         (axv:ax-map-assoc-kw proof "candidate-status" (axv:kw "violated"))
                         "candidate-counterexample" cand-violation))
                       ((and complete-p (plusp cand-matched))
                        (axv:ax-map-assoc-kw
                         (axv:ax-map-assoc-kw proof "candidate-status" (axv:kw "proved"))
                         "candidate-matched-transitions" (axv:make-ax-int cand-matched)))
                       ((and complete-p (zerop cand-matched))
                        (axv:ax-map-assoc-kw
                         (axv:ax-map-assoc-kw proof "candidate-status" (axv:kw "vacuous"))
                         "candidate-matched-transitions" (axv:make-ax-int 0)))
                       (t
                        (axv:ax-map-assoc-kw proof "candidate-status" (axv:kw "unproved")))))))))

(defun check (system models &key contract subject bound)
  "Check a single deterministic candidate. Validate before deciding anything.
   A concrete violation takes precedence over any missing evidence."
  (multiple-value-bind (spec states inputs outputs declared effects rejections inv-proofs)
      (validate-system! system)
    (declare (ignore rejections))
    (let ((stale nil)
          (initial nil)
          (table (make-hash-table :test #'equal))
          (has-effects-p (not (null effects)))
          (comp-mode (completeness-mode-p spec)))
      (if bound
          (progn
            (digest! contract)
            (when subject (digest! subject))
            (let ((receipt (bound-model-receipt! models)))
              (setf stale
                    (cond ((null subject) "missing-subject")
                          ((null receipt) "missing-model")
                          ((not (axv:ax-equal contract (item receipt 0))) "stale-contract")
                          ((not (axv:ax-equal subject (item receipt 1))) "stale-subject")))
              (unless stale
                (let ((start (item receipt 2)))
                  (in-domain! start states "states")
                  (setf initial start
                        table (transition-index! (item receipt 3) states inputs outputs effects))))))
          (multiple-value-setq (initial table) (candidate! models states inputs outputs effects)))
      (multiple-value-bind (missing mismatch ordered)
          (compare-tables spec declared table has-effects-p)
        (let* ((start (field spec "initial"))
               (bad-start (and initial (not (axv:ax-equal initial start))))
               (missing-reason (or stale "missing-model"))
               (results (loop for req across (axv:ax-vec-items (field spec "requirements"))
                              collect (simulate req initial table missing-reason)))
               (failure (find-if (lambda (r) (axv:kw-is (field r "result") nil "deny"))
                                 results))
               (counterexample (cond
                                 (bad-start (axv:ax-map-of "expected" start "actual" initial))
                                 (mismatch mismatch)
                                 (failure failure)))
               (reason (cond (stale stale)
                             (bad-start "initial-mismatch")
                             (mismatch "transition-mismatch")
                             (failure "requirement-violated")
                             ((null initial) "missing-model")
                             ((not (axv:ax-empty-p missing)) "incomplete-coverage")
                             (t "system-complete")))
               (result (cond (counterexample "deny")
                             ((or stale (not (axv:ax-empty-p missing))) "defer")
                             (t "allow")))
               (report
                 (axv:ax-map-of
                  "mode" (axv:kw "finite-system")
                  "binding" (axv:kw (if bound "bound" "legacy"))
                  "system-digest" (axv:make-ax-str (axc:digest spec))
                  "model-digest" (if initial
                                     (axv:make-ax-str (axc:digest (axv:ax-vec-of initial ordered)))
                                     axv:+nil+)
                  "result" (axv:kw result)
                  "reason" (axv:kw reason)
                  "expected" (axv:make-ax-int (hash-table-count declared))
                  "observed" (axv:make-ax-int (hash-table-count table))
                  "initial" (or initial axv:+nil+)
                  "reachable" (reachable initial table (axv:ax-vec-items (field spec "inputs")))
                  "missing" missing
                  "requirements" (axv:seq->ax-vec results))))
          (when bound
            (setf report (axv:ax-map-assoc-kw report "contract-digest" contract)
                  report (axv:ax-map-assoc-kw report "subject-digest" (or subject axv:+nil+))))
          (when comp-mode
            (setf report (axv:ax-map-assoc-kw report "completeness?" axv:+true+))
            (when (axv:ax-map-contains-kw? spec "rejections")
              (setf report (axv:ax-map-assoc-kw report "rejections" (field spec "rejections"))))
            (when (axv:ax-map-contains-kw? spec "effects")
              (setf report (axv:ax-map-assoc-kw report "effects" (field spec "effects"))))
            (when (axv:ax-map-contains-kw? spec "invariants")
              (setf report (axv:ax-map-assoc-kw
                            report "invariants"
                            (evaluate-candidate-invariants inv-proofs ordered has-effects-p
                                                           stale missing initial))))
            (when (axv:ax-map-contains-kw? spec "exclusions")
              (setf report (axv:ax-map-assoc-kw report "exclusions" (field spec "exclusions")))))
          (if counterexample
              (axv:ax-map-assoc-kw report "counterexample" counterexample)
              report))))))
