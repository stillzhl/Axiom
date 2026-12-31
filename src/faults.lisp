;;;; Pure Spec 0021 Declarative Failure Injection Kernel.
;;;; Strictly pure Common Lisp (:use #:cl only): zero filesystem, process, or network I/O.

(in-package #:axiom.faults)

(defconstant +max-fault-scenarios+ 256)
(defconstant +max-fault-steps-per-scenario+ 32)
(defconstant +max-fault-campaign-steps+ 4096)

(defparameter +fault-kinds+
  '("wrong-reply" "state-corruption" "effect-leak" "effect-omission"
    "stale-state" "crash-recovery" "partition" "invariant-breach"))

(defparameter +fault-modes+
  '("detect-fault" "tolerate-fault"))

(axv:defschema fault-campaign-shape! "fault-injection campaign"
    ("scenarios") ("require-component-coverage?" "required-fault-kinds"))

(axv:defschema fault-scenario-shape! "fault-injection scenario"
    ("id" "fault-kind" "mode" "inputs" "inject-at")
    ("component" "expect-fault" "expect-recovery" "description"))

(defun field (map key)
  (axv:ax-map-get-kw map key))

(defun valid-fault-kind-kw-p (v)
  (and (axv:ax-kw-p v)
       (null (axv:ax-kw-ns v))
       (not (null (member (axv:ax-kw-name v) +fault-kinds+ :test #'string=)))))

(defun valid-fault-mode-kw-p (v)
  (and (axv:ax-kw-p v)
       (null (axv:ax-kw-ns v))
       (not (null (member (axv:ax-kw-name v) +fault-modes+ :test #'string=)))))

(defun validate-outcome! (outcome states outputs effects has-effects-p)
  (let ((expected-arity (if has-effects-p 3 2)))
    (unless (and (axv:ax-vec-p outcome) (= (axv:ax-count outcome) expected-arity))
      (axv:invalid! (if has-effects-p
                        "Expected outcome [reply next-state [effect ...]]"
                        "Expected outcome [reply next-state]")
                    (axv:ax-map-of "reason" (axv:kw "invalid-transition-arity")
                                   "expected" (axv:make-ax-int expected-arity)
                                   "actual" (axv:make-ax-int
                                             (if (axv:ax-vec-p outcome)
                                                 (axv:ax-count outcome)
                                                 -1)))))
    (axsys:in-domain! (axsys:item outcome 0) outputs "outputs")
    (axsys:in-domain! (axsys:item outcome 1) states "states")
    (when has-effects-p
      (let ((effs (axsys:item outcome 2))
            (seen-effs (make-hash-table :test #'equal)))
        (axv:ensure! (and (axv:ax-vec-p effs) (<= (axv:ax-count effs) axsys:+max-pairs+))
                     "Expected a vector of outcome effects"
                     (axv:ax-map-of "reason" (axv:kw "invalid-transition-arity")))
        (loop for eff across (axv:ax-vec-items effs)
              for etext = (axsys:label! eff)
              do (unless (gethash etext effects)
                   (axv:invalid! "Unknown finite-system effect in fault outcome"
                                 (axv:ax-map-of "reason" (axv:kw "unknown-effect")
                                                "domain" (axv:kw "effects")
                                                "label" eff)))
                 (when (gethash etext seen-effs)
                   (axv:invalid! "Duplicate effect in fault outcome"
                                 (axv:ax-map-of "reason" (axv:kw "duplicate-effect")
                                                "effect" eff)))
                 (setf (gethash etext seen-effs) t))))
    outcome))

(defun validate-fault-campaign! (system campaign &optional arch-index)
  "Validate a declarative :fault-injection campaign against SYSTEM and optional ARCH-INDEX.
   Returns (values spec states inputs outputs table effects scenarios)."
  (multiple-value-bind (spec states inputs outputs table effects rejections inv-proofs)
      (axsys:validate-system! system)
    (declare (ignore rejections inv-proofs))
    (axv:check-strict-data! campaign)
    (fault-campaign-shape! campaign)
    (let* ((has-effects-p (not (null effects)))
           (scenarios (field campaign "scenarios"))
           (req-cov-p nil)
           (req-fks nil)
           (seen-ids (make-hash-table :test #'equal))
           (covered-components (make-hash-table :test #'equal))
           (covered-fault-kinds (make-hash-table :test #'equal))
           (total-steps 0))
      (unless (and (axv:ax-vec-p scenarios)
                   (<= 1 (axv:ax-count scenarios) +max-fault-scenarios+))
        (axv:invalid! "Fault campaign :scenarios must be a vector of 1 to 256 scenarios"
                      (axv:ax-map-of "reason" (axv:kw "invalid-fault-scenarios"))))
      (when (axv:ax-map-contains-kw? campaign "require-component-coverage?")
        (let ((flag (field campaign "require-component-coverage?")))
          (unless (axv:ax-bool-p flag)
            (axv:invalid! "Fault campaign :require-component-coverage? must be Boolean"
                          (axv:ax-map-of "reason" (axv:kw "invalid-component-coverage-flag"))))
          (setf req-cov-p (axv:ax-bool-val flag))))
      (when (axv:ax-map-contains-kw? campaign "required-fault-kinds")
        (let ((rfk (field campaign "required-fault-kinds"))
              (seen-rfk (make-hash-table :test #'equal)))
          (unless (and (axv:ax-vec-p rfk) (plusp (axv:ax-count rfk)))
            (axv:invalid! "Fault campaign :required-fault-kinds must be a non-empty vector"
                          (axv:ax-map-of "reason" (axv:kw "invalid-fault-kind"))))
          (loop for fk across (axv:ax-vec-items rfk)
                do (unless (valid-fault-kind-kw-p fk)
                     (axv:invalid! "Unknown or invalid fault kind in :required-fault-kinds"
                                   (axv:ax-map-of "reason" (axv:kw "invalid-fault-kind")
                                                  "fault-kind" (or fk axv:+nil+))))
                   (let ((fname (axv:ax-kw-name fk)))
                     (when (gethash fname seen-rfk)
                       (axv:invalid! "Duplicate fault kind in :required-fault-kinds"
                                     (axv:ax-map-of "reason" (axv:kw "duplicate-required-fault-kind")
                                                    "fault-kind" fk)))
                     (setf (gethash fname seen-rfk) t)))
          (setf req-fks rfk)))
      ;; Validate each scenario in declaration order
      (loop for sc across (axv:ax-vec-items scenarios)
            do (fault-scenario-shape! sc)
               (let ((id-v (field sc "id"))
                     (fk (field sc "fault-kind"))
                     (mode (field sc "mode"))
                     (inp-vec (field sc "inputs"))
                     (inj-v (field sc "inject-at")))
                 (unless (axv:id-val-p id-v)
                   (axv:invalid! "Invalid fault scenario :id"
                                 (axv:ax-map-of "reason" (axv:kw "invalid-fault-scenario-id")
                                                "id" (or id-v axv:+nil+))))
                 (let ((id-str (axv:ax-str-val id-v)))
                   (when (gethash id-str seen-ids)
                     (axv:invalid! "Duplicate fault scenario :id"
                                   (axv:ax-map-of "reason" (axv:kw "duplicate-fault-scenario-id")
                                                  "id" id-v)))
                   (setf (gethash id-str seen-ids) t))
                 (unless (valid-fault-kind-kw-p fk)
                   (axv:invalid! "Unknown or invalid fault scenario :fault-kind"
                                 (axv:ax-map-of "reason" (axv:kw "invalid-fault-kind")
                                                "fault-kind" (or fk axv:+nil+))))
                 (unless (valid-fault-mode-kw-p mode)
                   (axv:invalid! "Unknown or invalid fault scenario :mode"
                                 (axv:ax-map-of "reason" (axv:kw "invalid-fault-mode")
                                                "mode" (or mode axv:+nil+))))
                 (unless (and (axv:ax-vec-p inp-vec)
                              (<= 1 (axv:ax-count inp-vec) +max-fault-steps-per-scenario+))
                   (axv:invalid! "Fault scenario :inputs must be a vector of 1 to 32 inputs"
                                 (axv:ax-map-of "reason" (axv:kw "invalid-fault-inputs")
                                                "scenario" id-v)))
                 (let ((n (axv:ax-count inp-vec)))
                   (loop for inp across (axv:ax-vec-items inp-vec)
                         do (axsys:in-domain! inp inputs "inputs"))
                   (incf total-steps (* 2 n))
                   (when (> total-steps +max-fault-campaign-steps+)
                     (axv:invalid! "Fault campaign total step budget exceeded (4096 steps)"
                                   (axv:ax-map-of "reason" (axv:kw "fault-step-budget-exceeded"))))
                   (unless (and (axv:ax-int-p inj-v)
                                (<= 1 (axv:ax-int-val inj-v) n))
                     (axv:invalid! "Fault scenario :inject-at must be an integer between 1 and len(inputs)"
                                   (axv:ax-map-of "reason" (axv:kw "invalid-inject-at")
                                                  "scenario" id-v
                                                  "inject-at" (or inj-v axv:+nil+))))
                   (when (axv:ax-map-contains-kw? sc "description")
                     (let ((desc (field sc "description")))
                       (unless (and (axv:ax-str-p desc)
                                    (axv:non-blank-str-p (axv:ax-str-val desc) 512))
                         (axv:invalid! "Fault scenario :description must be nonblank text <= 512 chars"
                                       (axv:ax-map-of "reason" (axv:kw "invalid-fault-description")
                                                      "scenario" id-v)))))
                   (let* ((inj (axv:ax-int-val inj-v))
                          (healthy-rows (make-array n))
                          (state (field spec "initial")))
                     (loop for i from 0 below n
                           for row = (gethash (axsys:pair-key state (axsys:item inp-vec i)) table)
                           do (setf (svref healthy-rows i) row
                                    state (axsys:item row 3)))
                     ;; Mode-specific outcome checks
                     (if (axv:kw-is mode nil "detect-fault")
                         (progn
                           (unless (and (axv:ax-map-contains-kw? sc "expect-fault")
                                        (not (axv:ax-map-contains-kw? sc "expect-recovery")))
                             (axv:invalid! ":detect-fault scenario requires :expect-fault and forbids :expect-recovery"
                                           (axv:ax-map-of "reason" (axv:kw "invalid-fault-mode-fields")
                                                          "scenario" id-v)))
                           (let* ((ef (validate-outcome! (field sc "expect-fault")
                                                         states outputs effects has-effects-p))
                                  (healthy-out (axsys:transition-outcome (svref healthy-rows (1- inj))
                                                                         has-effects-p)))
                             (when (axv:ax-equal ef healthy-out)
                               (axv:invalid! ":detect-fault :expect-fault must differ from declared healthy transition"
                                             (axv:ax-map-of "reason" (axv:kw "noop-fault-scenario")
                                                            "scenario" id-v)))))
                         (progn
                           (unless (and (axv:ax-map-contains-kw? sc "expect-recovery")
                                        (not (axv:ax-map-contains-kw? sc "expect-fault")))
                             (axv:invalid! ":tolerate-fault scenario requires :expect-recovery and forbids :expect-fault"
                                           (axv:ax-map-of "reason" (axv:kw "invalid-fault-mode-fields")
                                                          "scenario" id-v)))
                           (let ((er (field sc "expect-recovery"))
                                 (expected-len (+ 1 (- n inj))))
                             (unless (and (axv:ax-vec-p er)
                                          (= (axv:ax-count er) expected-len))
                               (axv:invalid! ":tolerate-fault :expect-recovery must have exact length len(inputs) - inject-at + 1"
                                             (axv:ax-map-of "reason" (axv:kw "invalid-recovery-length")
                                                            "scenario" id-v
                                                            "expected" (axv:make-ax-int expected-len))))
                             (loop for out across (axv:ax-vec-items er)
                                   do (validate-outcome! out states outputs effects has-effects-p)))))
                     ;; Component ownership check & coverage tracking
                     (let ((inject-input (axsys:item inp-vec (1- inj)))
                           (has-comp-p (axv:ax-map-contains-kw? sc "component")))
                       (when has-comp-p
                         (let ((comp-v (field sc "component")))
                           (unless (axv:id-val-p comp-v)
                             (axv:invalid! "Invalid fault scenario :component ID"
                                           (axv:ax-map-of "reason" (axv:kw "fault-component-mismatch")
                                                          "scenario" id-v
                                                          "component" (or comp-v axv:+nil+))))))
                       (when arch-index
                         (let ((routed-owner (axarch:arch-owner-id-for-input
                                              arch-index (axv:ax-str-val inject-input))))
                           (when has-comp-p
                             (let* ((comp-v (field sc "component"))
                                    (comp-str (axv:ax-str-val comp-v)))
                               (unless (and (axarch:arch-component-exists-p arch-index comp-str)
                                            routed-owner
                                            (string= comp-str routed-owner))
                                 (axv:invalid! "Fault scenario :component does not match owner of injected input"
                                               (axv:ax-map-of "reason" (axv:kw "fault-component-mismatch")
                                                              "scenario" id-v
                                                              "component" comp-v
                                                              "input" inject-input
                                                              "expected-component"
                                                              (if routed-owner
                                                                  (axv:make-ax-str routed-owner)
                                                                  axv:+nil+))))))
                           (when routed-owner
                             (setf (gethash routed-owner covered-components) t)))))
                     (setf (gethash (axv:ax-kw-name fk) covered-fault-kinds) t)))))
      ;; Campaign coverage gates
      (when req-cov-p
        (unless arch-index
          (axv:invalid! ":require-component-coverage? true requires :architecture on harness"
                        (axv:ax-map-of "reason" (axv:kw "missing-architecture"))))
        (let ((uncovered (loop for cid in (axarch:arch-index-component-ids arch-index)
                               unless (gethash cid covered-components)
                                 collect (axv:make-ax-str cid))))
          (when uncovered
            (axv:invalid! "Declared C4 components not covered by fault campaign"
                          (axv:ax-map-of "reason" (axv:kw "uncovered-fault-component")
                                         "uncovered-components" (axv:seq->ax-vec uncovered))))))
      (when req-fks
        (let ((missing-fks (loop for fk across (axv:ax-vec-items req-fks)
                                 unless (gethash (axv:ax-kw-name fk) covered-fault-kinds)
                                   collect fk)))
          (when missing-fks
            (axv:invalid! "Required fault kinds missing from fault campaign"
                          (axv:ax-map-of "reason" (axv:kw "missing-fault-kind")
                                         "missing-fault-kinds" (axv:seq->ax-vec missing-fks))))))
      (values spec states inputs outputs table effects scenarios))))

;;; ------------------------------------------------------------------
;;; Pre-Staleness Wire Validation & Digest-Bound Evaluation

(defun fault-receipt! (rows)
  "Validate the pre-staleness wire format [contract-digest subject-digest runs].
   Accepts uniform 4- or 5-tuple steps so stale pre-effects receipts yield :defer :stale-contract.
   Returns (values receipt runs-by-key row-arity)."
  (let ((receipt (axsys:single-receipt! rows))
        (runs-by-key (make-hash-table :test #'equal))
        (total-steps 0)
        (row-arity nil))
    (when receipt
      (axsys:tuple! receipt 3 "Expected [contract-digest subject-digest runs]")
      (axsys:digest! (axsys:item receipt 0))
      (axsys:digest! (axsys:item receipt 1))
      (let ((runs (axsys:item receipt 2)))
        (axv:ensure! (axv:ax-vec-p runs) "Expected a vector of fault runs" nil)
        (loop for run across (axv:ax-vec-items runs)
              do (axsys:tuple! run 3 "Expected [scenario-id variant steps]")
                 (let* ((sid-v (axsys:item run 0))
                        (sid-str (axsys:label! sid-v))
                        (var-v (axsys:item run 1))
                        (steps (axsys:item run 2)))
                   (unless (and (axv:ax-str-p var-v)
                                (or (string= (axv:ax-str-val var-v) "baseline")
                                    (string= (axv:ax-str-val var-v) "injected")))
                     (axv:invalid! "Fault run variant must be \"baseline\" or \"injected\""
                                   (axv:ax-map-of "reason" (axv:kw "invalid-fault-variant")
                                                  "variant" (or var-v axv:+nil+))))
                   (let* ((var-str (axv:ax-str-val var-v))
                          (key (cons sid-str var-str)))
                     (when (gethash key runs-by-key)
                       (axv:invalid! "Duplicate fault run for scenario and variant"
                                     (axv:ax-map-of "reason" (axv:kw "duplicate-fault-run")
                                                    "scenario" sid-v
                                                    "variant" var-v)))
                     (unless (and (axv:ax-vec-p steps)
                                  (<= 1 (axv:ax-count steps) +max-fault-steps-per-scenario+))
                       (axv:invalid! "Fault run steps must be a vector of 1 to 32 rows"
                                     (axv:ax-map-of "reason" (axv:kw "invalid-fault-run-steps")
                                                    "scenario" sid-v
                                                    "variant" var-v)))
                     (incf total-steps (axv:ax-count steps))
                     (when (> total-steps +max-fault-campaign-steps+)
                       (axv:invalid! "Observed fault run step budget exceeded (4096 steps)"
                                     (axv:ax-map-of "reason" (axv:kw "fault-step-budget-exceeded"))))
                     (loop for step-row across (axv:ax-vec-items steps)
                           do (unless (and (axv:ax-vec-p step-row)
                                           (or (= (axv:ax-count step-row) 4)
                                               (= (axv:ax-count step-row) 5)))
                                (axv:invalid! "Expected 4-tuple or 5-tuple transition row in fault receipt"
                                              (axv:ax-map-of "reason" (axv:kw "invalid-transition-arity"))))
                              (if row-arity
                                  (unless (= (axv:ax-count step-row) row-arity)
                                    (axv:invalid! "Mixed transition arities in fault receipt"
                                                  (axv:ax-map-of "reason" (axv:kw "invalid-transition-arity"))))
                                  (setf row-arity (axv:ax-count step-row)))
                              (axsys:label! (axsys:item step-row 0))
                              (axsys:label! (axsys:item step-row 1))
                              (axsys:label! (axsys:item step-row 2))
                              (axsys:label! (axsys:item step-row 3))
                              (when (= row-arity 5)
                                (let ((effs (axsys:item step-row 4))
                                      (seen-effs (make-hash-table :test #'equal)))
                                  (axv:ensure! (and (axv:ax-vec-p effs)
                                                    (<= (axv:ax-count effs) axsys:+max-pairs+))
                                               "Expected a vector of transition effects"
                                               (axv:ax-map-of "reason" (axv:kw "invalid-transition-arity")))
                                  (loop for eff across (axv:ax-vec-items effs)
                                        for etext = (axsys:label! eff)
                                        do (when (gethash etext seen-effs)
                                             (axv:invalid! "Duplicate effect in fault receipt row"
                                                           (axv:ax-map-of "reason" (axv:kw "duplicate-effect")
                                                                          "effect" eff)))
                                           (setf (gethash etext seen-effs) t)))))
                     (setf (gethash key runs-by-key) steps))))))
    (values receipt runs-by-key row-arity)))

(defun validate-fresh-run-steps! (steps expected-inputs states inputs outputs effects has-effects-p sid-v var-str)
  (unless (= (axv:ax-count steps) (axv:ax-count expected-inputs))
    (axv:invalid! "Fault run step count does not match scenario :inputs"
                  (axv:ax-map-of "reason" (axv:kw "fault-run-length-mismatch")
                                 "scenario" sid-v
                                 "variant" (axv:make-ax-str var-str))))
  (let ((exp-arity (if has-effects-p 5 4)))
    (loop for idx from 0 below (axv:ax-count steps)
          for row = (axsys:item steps idx)
          do (unless (= (axv:ax-count row) exp-arity)
               (axv:invalid! "Fault run transition row arity mismatch"
                             (axv:ax-map-of "reason" (axv:kw "invalid-transition-arity")
                                            "expected" (axv:make-ax-int exp-arity)
                                            "actual" (axv:make-ax-int (axv:ax-count row)))))
             (axsys:in-domain! (axsys:item row 0) states "states")
             (axsys:in-domain! (axsys:item row 1) inputs "inputs")
             (axsys:in-domain! (axsys:item row 2) outputs "outputs")
             (axsys:in-domain! (axsys:item row 3) states "states")
             (when has-effects-p
               (loop for eff across (axv:ax-vec-items (axsys:item row 4))
                     unless (gethash (axv:ax-str-val eff) effects)
                       do (axv:invalid! "Unknown finite-system effect in fault run"
                                        (axv:ax-map-of "reason" (axv:kw "unknown-effect")
                                                       "domain" (axv:kw "effects")
                                                       "label" eff))))
             (unless (axv:ax-equal (axsys:item row 1) (axsys:item expected-inputs idx))
               (axv:invalid! "Fault run input does not match declared scenario step"
                             (axv:ax-map-of "reason" (axv:kw "fault-run-input-mismatch")
                                            "scenario" sid-v
                                            "variant" (axv:make-ax-str var-str)
                                            "step" (axv:make-ax-int (1+ idx))))))))

(defun build-expected-row (state inp outcome has-effects-p)
  (if has-effects-p
      (axv:ax-vec-of state inp (axsys:item outcome 0) (axsys:item outcome 1) (axsys:item outcome 2))
      (axv:ax-vec-of state inp (axsys:item outcome 0) (axsys:item outcome 1))))

(defun make-fault-counterexample (sid-v fk mode var-str inj-v step reason inp-vec expected actual steps comp-v)
  (let ((ce (axv:ax-map-of
             "scenario-id" sid-v
             "fault-kind" fk
             "mode" mode
             "variant" (axv:make-ax-str var-str)
             "inject-at" inj-v
             "step" (axv:make-ax-int step)
             "reason" (axv:kw reason)
             "inputs" inp-vec
             "expected" expected
             "actual" actual
             "steps" (axv:seq->ax-vec (subseq (axv:ax-vec-items steps) 0 step)))))
    (if comp-v
        (axv:ax-map-assoc-kw ce "component" comp-v)
        ce)))

(defun resolve-scenario-component (sc arch-index)
  (cond
    ((axv:ax-map-contains-kw? sc "component") (field sc "component"))
    (arch-index
     (let* ((inp-vec (field sc "inputs"))
            (inj (axv:ax-int-val (field sc "inject-at")))
            (owner-id (axarch:arch-owner-id-for-input
                       arch-index (axv:ax-str-val (axsys:item inp-vec (1- inj))))))
       (when owner-id
         (axv:make-ax-str owner-id))))
    (t nil)))

(defun make-scenario-summary (sc status comp-v)
  (let ((m (axv:ax-map-of
            "id" (field sc "id")
            "fault-kind" (field sc "fault-kind")
            "mode" (field sc "mode")
            "inject-at" (field sc "inject-at")
            "status" status)))
    (if comp-v
        (axv:ax-map-assoc-kw m "component" comp-v)
        m)))

(defun check-fault-injection (system campaign contract subject rows &optional arch-index)
  "Deterministically evaluate digest-bound baseline and injected fault runs against SYSTEM and CAMPAIGN."
  (multiple-value-bind (spec states inputs outputs table effects scenarios)
      (validate-fault-campaign! system campaign arch-index)
    (axsys:digest! contract)
    (when subject (axsys:digest! subject))
    (multiple-value-bind (receipt runs-by-key row-arity)
        (fault-receipt! rows)
      (declare (ignore row-arity))
      (let* ((has-effects-p (not (null effects)))
             (stale (cond
                      ((null subject) "missing-subject")
                      ((null receipt) "missing-fault-runs")
                      ((not (axv:ax-equal (axsys:item receipt 0) contract)) "stale-contract")
                      ((not (axv:ax-equal (axsys:item receipt 1) subject)) "stale-subject")))
             (sc-items (axv:ax-vec-items scenarios))
             (m-count (length sc-items))
             (expected-detect 0)
             (expected-tolerate 0))
        (loop for sc across sc-items
              do (if (axv:kw-is (field sc "mode") nil "detect-fault")
                     (incf expected-detect)
                     (incf expected-tolerate)))
        ;; Stale or missing receipt / subject: skip fresh domain checks and defer
        (when stale
          (let ((missing-pairs nil)
                (sc-summaries nil))
            (loop for sc across sc-items
                  for sid-v = (field sc "id")
                  for comp-v = (resolve-scenario-component sc arch-index)
                  do (push (axv:ax-vec-of sid-v (axv:make-ax-str "baseline")) missing-pairs)
                     (push (axv:ax-vec-of sid-v (axv:make-ax-str "injected")) missing-pairs)
                     (push (make-scenario-summary sc (axv:kw "missing") comp-v) sc-summaries))
            (return-from check-fault-injection
              (axv:ax-map-of
               "mode" (axv:kw "fault-injection")
               "result" (axv:kw "defer")
               "reason" (axv:kw stale)
               "contract-digest" contract
               "subject-digest" (or subject axv:+nil+)
               "observed" (axv:make-ax-int 0)
               "expected" (axv:make-ax-int (* 2 m-count))
               "detected" (axv:make-ax-int 0)
               "expected-detect" (axv:make-ax-int expected-detect)
               "tolerated" (axv:make-ax-int 0)
               "expected-tolerate" (axv:make-ax-int expected-tolerate)
               "scenarios" (axv:seq->ax-vec (nreverse sc-summaries))
               "missing" (axv:seq->ax-vec (nreverse missing-pairs))))))
        ;; Fresh evaluation: reject any unexpected scenario ID in receipt
        (let ((declared-ids (make-hash-table :test #'equal)))
          (loop for sc across sc-items
                do (setf (gethash (axv:ax-str-val (field sc "id")) declared-ids) t))
          (maphash (lambda (key val)
                     (declare (ignore val))
                     (unless (gethash (car key) declared-ids)
                       (axv:invalid! "Unexpected scenario in fault injection receipt"
                                     (axv:ax-map-of "reason" (axv:kw "unexpected-fault-run")
                                                    "scenario" (axv:make-ax-str (car key))
                                                    "variant" (axv:make-ax-str (cdr key))))))
                   runs-by-key))
        ;; Evaluate each scenario in declaration order
        (let ((observed 0)
              (detected 0)
              (tolerated 0)
              (best-problem nil)
              (missing-pairs nil)
              (sc-summaries nil)
              (initial (field spec "initial")))
          (flet ((consider-problem (err)
                   (when (and err
                              (or (null best-problem)
                                  (< (axv:ax-int-val (field err "step"))
                                     (axv:ax-int-val (field best-problem "step")))))
                     (setf best-problem err))))
            (loop for sc across sc-items
                  for sid-v = (field sc "id")
                  for sid-str = (axv:ax-str-val sid-v)
                  for fk = (field sc "fault-kind")
                  for mode = (field sc "mode")
                  for inp-vec = (field sc "inputs")
                  for inj-v = (field sc "inject-at")
                  for inj = (axv:ax-int-val inj-v)
                  for n = (axv:ax-count inp-vec)
                  for comp-v = (resolve-scenario-component sc arch-index)
                  for base-steps = (gethash (cons sid-str "baseline") runs-by-key)
                  for inj-steps = (gethash (cons sid-str "injected") runs-by-key)
                  do (let ((baseline-err nil)
                           (injected-err nil))
                       ;; Baseline verification
                       (if base-steps
                           (progn
                             (incf observed)
                             (validate-fresh-run-steps! base-steps inp-vec
                                                        states inputs outputs effects
                                                        has-effects-p sid-v "baseline")
                             (loop with st = initial
                                   for i from 1 to n
                                   for inp = (axsys:item inp-vec (1- i))
                                   for hrow = (gethash (axsys:pair-key st inp) table)
                                   for arow = (axsys:item base-steps (1- i))
                                   do (unless (axv:ax-equal arow hrow)
                                        (setf baseline-err
                                              (make-fault-counterexample
                                               sid-v fk mode "baseline" inj-v i
                                               "baseline-mismatch" inp-vec hrow arow
                                               base-steps comp-v))
                                        (return))
                                      (setf st (axsys:item hrow 3))))
                           (push (axv:ax-vec-of sid-v (axv:make-ax-str "baseline")) missing-pairs))
                       ;; Injected verification
                       (if inj-steps
                           (progn
                             (incf observed)
                             (validate-fresh-run-steps! inj-steps inp-vec
                                                        states inputs outputs effects
                                                        has-effects-p sid-v "injected")
                             (loop with st = initial
                                   for i from 1 to n
                                   for inp = (axsys:item inp-vec (1- i))
                                   for arow = (axsys:item inj-steps (1- i))
                                   do (cond
                                        ((< i inj)
                                         (let ((hrow (gethash (axsys:pair-key st inp) table)))
                                           (unless (axv:ax-equal arow hrow)
                                             (setf injected-err
                                                   (make-fault-counterexample
                                                    sid-v fk mode "injected" inj-v i
                                                    "wrong-fault-symptom" inp-vec hrow arow
                                                    inj-steps comp-v))
                                             (return))
                                           (setf st (axsys:item hrow 3))))
                                        ((axv:kw-is mode nil "detect-fault")
                                         (if (= i inj)
                                             (let ((hrow (gethash (axsys:pair-key st inp) table))
                                                   (ef-row (build-expected-row
                                                            st inp (field sc "expect-fault") has-effects-p)))
                                               (cond
                                                 ((axv:ax-equal arow hrow)
                                                  (setf injected-err
                                                        (make-fault-counterexample
                                                         sid-v fk mode "injected" inj-v i
                                                         "fault-survived" inp-vec ef-row arow
                                                         inj-steps comp-v))
                                                  (return))
                                                 ((not (axv:ax-equal arow ef-row))
                                                  (setf injected-err
                                                        (make-fault-counterexample
                                                         sid-v fk mode "injected" inj-v i
                                                         "wrong-fault-symptom" inp-vec ef-row arow
                                                         inj-steps comp-v))
                                                  (return))
                                                 (t
                                                  (setf st (axsys:item ef-row 3)))))
                                             ;; Trailing steps k = inject-at + 1 .. N must match healthy table from post-fault state
                                             (let ((post-row (gethash (axsys:pair-key st inp) table)))
                                               (unless (axv:ax-equal arow post-row)
                                                 (setf injected-err
                                                       (make-fault-counterexample
                                                        sid-v fk mode "injected" inj-v i
                                                        "wrong-fault-symptom" inp-vec post-row arow
                                                        inj-steps comp-v))
                                                 (return))
                                               (setf st (axsys:item post-row 3)))))
                                        (t ;; :tolerate-fault (i >= inj)
                                         (let* ((exp-out (axsys:item (field sc "expect-recovery") (- i inj)))
                                                (rec-row (build-expected-row st inp exp-out has-effects-p)))
                                           (unless (axv:ax-equal arow rec-row)
                                             (setf injected-err
                                                   (make-fault-counterexample
                                                    sid-v fk mode "injected" inj-v i
                                                    "recovery-failed" inp-vec rec-row arow
                                                    inj-steps comp-v))
                                             (return))
                                           (setf st (axsys:item exp-out 1)))))))
                           (push (axv:ax-vec-of sid-v (axv:make-ax-str "injected")) missing-pairs))
                       ;; Baseline checked before injected for shortest-step tie-breaking
                       (consider-problem baseline-err)
                       (consider-problem injected-err)
                       (let ((status
                               (cond
                                 (baseline-err (axv:kw "baseline-mismatch"))
                                 (injected-err (field injected-err "reason"))
                                 ((null inj-steps) (axv:kw "missing"))
                                 ((null base-steps) (axv:kw "no-baseline"))
                                 ((axv:kw-is mode nil "detect-fault")
                                  (incf detected)
                                  (axv:kw "detected"))
                                 (t
                                  (incf tolerated)
                                  (axv:kw "tolerated")))))
                         (push (make-scenario-summary sc status comp-v) sc-summaries)))))
          (let* ((result (cond
                           (best-problem "deny")
                           (missing-pairs "defer")
                           (t "allow")))
                 (reason (cond
                           (best-problem (field best-problem "reason"))
                           (missing-pairs (axv:kw "missing-fault-runs"))
                           (t (axv:kw "fault-campaign-verified"))))
                 (report (axv:ax-map-of
                          "mode" (axv:kw "fault-injection")
                          "result" (axv:kw result)
                          "reason" reason
                          "contract-digest" contract
                          "subject-digest" (or subject axv:+nil+)
                          "observed" (axv:make-ax-int observed)
                          "expected" (axv:make-ax-int (* 2 m-count))
                          "detected" (axv:make-ax-int detected)
                          "expected-detect" (axv:make-ax-int expected-detect)
                          "tolerated" (axv:make-ax-int tolerated)
                          "expected-tolerate" (axv:make-ax-int expected-tolerate)
                          "scenarios" (axv:seq->ax-vec (nreverse sc-summaries))
                          "missing" (axv:seq->ax-vec (nreverse missing-pairs)))))
            (if best-problem
                (axv:ax-map-assoc-kw report "counterexample" best-problem)
                report)))))))
