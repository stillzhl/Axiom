;;;; Pure decision procedure for finite deterministic atomic systems (0015).
;;;; The owner supplies a total contract. The candidate supplies only a start
;;;; and a transition table. Neither observations nor self-claims define scope.

(defpackage #:axiom.system
  (:nicknames #:axsys)
  (:use #:cl)
  (:export #:+max-pairs+ #:+max-trace-steps+ #:+max-label-length+
           #:validate-system! #:check
           #:+history-budget+ #:+max-history-length+
           #:plan-histories #:check-histories #:check-review #:digest!
           #:validate-refinement! #:check-refinement))

(in-package #:axiom.system)

(defconstant +max-pairs+ 4096)
(defconstant +max-trace-steps+ 4096)
(defconstant +max-label-length+ 256)

(axv:defschema system-shape! "finite-system"
    ("states" "inputs" "outputs" "initial" "transitions" "requirements"))
(axv:defschema requirement-shape! "finite-system requirement"
    ("id" "kind" "trace") ("end"))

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

(defun in-domain! (v domain name)
  (unless (gethash (label! v) domain)
    (axv:invalid! "Unknown finite-system label"
                  (axv:ax-map-of "domain" (axv:kw name) "label" v))))

(defun pair-key (state input)
  (cons (axv:ax-str-val state) (axv:ax-str-val input)))

(defun transition-index! (rows states inputs outputs)
  (axv:ensure! (and (axv:ax-vec-p rows) (<= (axv:ax-count rows) +max-pairs+))
               "Expected a finite-system transition vector of at most 4096 rows" nil)
  (let ((index (make-hash-table :test #'equal)))
    (loop for row across (axv:ax-vec-items rows)
          for cells = (tuple! row 4 "Expected [state input output next-state]")
          for state = (svref cells 0)
          for input = (svref cells 1)
          do (in-domain! state states "states")
             (in-domain! input inputs "inputs")
             (in-domain! (svref cells 2) outputs "outputs")
             (in-domain! (svref cells 3) states "states")
             (let ((key (pair-key state input)))
               (when (gethash key index)
                 (axv:invalid! "Duplicate finite-system transition"
                               (axv:ax-map-of "state" state "input" input)))
               (setf (gethash key index) row)))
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

(defun validate-system! (system)
  "Validate the owner's entire system independently of any candidate."
  (axv:check-strict-data! system)
  (system-shape! system)
  (let* ((states (vocabulary! system "states"))
         (inputs (vocabulary! system "inputs"))
         (outputs (vocabulary! system "outputs"))
         (expected (* (hash-table-count states) (hash-table-count inputs))))
    (axv:ensure! (<= expected +max-pairs+) "Finite system exceeds 4096 state/input pairs" nil)
    (in-domain! (field system "initial") states "states")
    (let ((table (transition-index! (field system "transitions") states inputs outputs)))
      ;; The table is a subset of the product with no repeated keys. Equal
      ;; cardinality establishes totality even for unreachable states.
      (axv:ensure! (= expected (hash-table-count table))
                   "Incomplete finite-system contract"
                   (axv:ax-map-of "expected" (axv:make-ax-int expected)
                                  "declared" (axv:make-ax-int (hash-table-count table))))
      (validate-requirements! (field system "requirements") states inputs outputs)
      (values system states inputs outputs table))))

(defun candidate! (models states inputs outputs)
  (axv:check-strict-data! models)
  (axv:ensure! (and (axv:ax-vec-p models) (<= (axv:ax-count models) 1))
               "Expected at most one candidate finite-system model" nil)
  (if (axv:ax-empty-p models)
      (values nil (make-hash-table :test #'equal))
      (let* ((pair (tuple! (item models 0) 2 "Expected candidate [initial transitions]"))
             (initial (svref pair 0)))
        (in-domain! initial states "states")
        (values initial (transition-index! (svref pair 1) states inputs outputs)))))

(defun bound-model-receipt! (models)
  "Validate bound model receipt wire format and duplicates before staleness checks."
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
             (seen (make-hash-table :test #'equal)))
        (digest! (svref cells 0))
        (digest! (svref cells 1))
        (label! (svref cells 2))
        (axv:ensure! (and (axv:ax-vec-p rows) (<= (axv:ax-count rows) +max-pairs+))
                     "Expected a finite-system transition vector of at most 4096 rows" nil)
        (loop for row across (axv:ax-vec-items rows)
              for row-cells = (tuple! row 4 "Expected [state input output next-state]")
              for state = (svref row-cells 0)
              for input = (svref row-cells 1)
              do (label! state)
                 (label! input)
                 (label! (svref row-cells 2))
                 (label! (svref row-cells 3))
                 (let ((key (pair-key state input)))
                   (when (gethash key seen)
                     (axv:invalid! "Duplicate finite-system transition"
                                   (axv:ax-map-of "state" state "input" input)))
                   (setf (gethash key seen) t)))))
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

(defun compare-tables (system declared actual)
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
                                                "expected" (outcome spec)
                                                "actual" (outcome row))))))))
    (values (axv:seq->ax-vec (nreverse missing)) difference
            (axv:seq->ax-vec (nreverse ordered)))))

(defun check (system models &key contract subject bound)
  "Check a single deterministic candidate. Validate before deciding anything.
   A concrete violation takes precedence over any missing evidence."
  (multiple-value-bind (spec states inputs outputs declared) (validate-system! system)
    (let ((stale nil)
          (initial nil)
          (table (make-hash-table :test #'equal)))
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
                        table (transition-index! (item receipt 3) states inputs outputs))))))
          (multiple-value-setq (initial table) (candidate! models states inputs outputs)))
      (multiple-value-bind (missing mismatch ordered) (compare-tables spec declared table)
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
          (if counterexample
              (axv:ax-map-assoc-kw report "counterexample" counterexample)
              report))))))
