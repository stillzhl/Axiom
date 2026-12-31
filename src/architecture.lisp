;;;; Pure Spec 0021 Declarative C4 Architecture & Visual Failure Review Projection.
;;;; Strictly pure Common Lisp (:use #:cl only): zero filesystem, process, or network I/O.

(in-package #:axiom.architecture)

(declaim (ftype (function (t) t)
                axh:validate-harness!
                axh:canonical-contract-basis))

(defconstant +max-components+ 64)
(defconstant +max-arch-label-length+ 256)
(defconstant +max-arch-text-length+ 512)
(defconstant +max-code-path-length+ 512)
(defconstant +max-component-obligations+ 256)
(defconstant +max-component-dependencies+ 64)

(axv:defschema architecture-shape! "architecture"
    ("system" "container" "components") ("model"))
(axv:defschema arch-system-shape! "architecture system"
    ("name" "purpose"))
(axv:defschema arch-container-shape! "architecture container"
    ("name" "technology" "purpose"))
(axv:defschema arch-component-shape! "architecture component"
    ("id" "name" "purpose" "caller" "relationship" "inputs")
    ("obligations" "code" "depends-on"))
(axv:defschema arch-dep-shape! "architecture component dependency"
    ("target" "relationship"))
(axv:defschema arch-code-shape! "architecture code pointer"
    ("file" "symbol") ("lines"))

(defstruct arch-index
  by-id
  by-name
  owner-by-input
  components-by-ob
  components
  component-ids
  target-model)

(defun field (map key)
  (axv:ax-map-get-kw map key))

(defun arch-owner-id-for-input (idx input-str)
  "Return the owning component ID string for INPUT-STR, or NIL."
  (when (and idx (stringp input-str))
    (let ((comp (gethash input-str (arch-index-owner-by-input idx))))
      (when comp
        (axv:ax-str-val (field comp "id"))))))

(defun arch-component-exists-p (idx comp-id-str)
  "Return T iff COMP-ID-STR is a declared component ID in IDX."
  (and idx (stringp comp-id-str)
       (not (null (gethash comp-id-str (arch-index-by-id idx))))))

(defun check-arch-text! (val max-len msg &optional reason)
  (unless (and (axv:ax-str-p val)
               (axv:non-blank-str-p (axv:ax-str-val val) max-len))
    (axv:invalid! msg (when reason (axv:ax-map-of "reason" (axv:kw reason)))))
  (axv:ax-str-val val))

(defun code-symbol-char-p (ch)
  (let ((c (char-code ch)))
    (or (<= 65 c 90)
        (<= 97 c 122)
        (<= 48 c 57)
        (find ch "_.:/?!*+-" :test #'char=))))

(defun valid-code-symbol-p (s)
  (and (stringp s)
       (<= 1 (length s) +max-arch-label-length+)
       (loop for ch across s always (code-symbol-char-p ch))))

(defun parse-pos-dec-int64 (s start end)
  (when (and (< start end)
             (<= (- end start) 19)
             (char<= #\1 (char s start) #\9))
    (let ((acc 0))
      (loop for i from start below end
            for ch = (char s i)
            unless (char<= #\0 ch #\9)
              do (return-from parse-pos-dec-int64 nil)
            do (setf acc (+ (* acc 10) (- (char-code ch) 48))))
      (when (axv:int64-p acc)
        acc))))

(defun valid-code-lines-p (s)
  (and (stringp s)
       (>= (length s) 2)
       (char= (char s 0) #\L)
       (let ((dash (position #\- s)))
         (if (null dash)
             (not (null (parse-pos-dec-int64 s 1 (length s))))
             (and (< (1+ dash) (length s))
                  (char= (char s (1+ dash)) #\L)
                  (let ((a (parse-pos-dec-int64 s 1 dash))
                        (b (parse-pos-dec-int64 s (+ dash 2) (length s))))
                    (and a b (<= a b))))))))

(defun validate-code-pointer! (code)
  (arch-code-shape! code)
  (let ((file-v (field code "file"))
        (sym-v (field code "symbol")))
    (unless (and (axv:ax-str-p file-v)
                 (<= (length (axv:ax-str-val file-v)) +max-code-path-length+)
                 (axv:path-p (axv:ax-str-val file-v)))
      (axv:invalid! "Invalid architecture code :file path"
                    (axv:ax-map-of "reason" (axv:kw "invalid-code-path")
                                   "file" (or file-v axv:+nil+))))
    (unless (and (axv:ax-str-p sym-v)
                 (valid-code-symbol-p (axv:ax-str-val sym-v)))
      (axv:invalid! "Invalid architecture code :symbol"
                    (axv:ax-map-of "reason" (axv:kw "invalid-code-symbol")
                                   "symbol" (or sym-v axv:+nil+))))
    (when (axv:ax-map-contains-kw? code "lines")
      (let ((lines-v (field code "lines")))
        (unless (and (axv:ax-str-p lines-v)
                     (valid-code-lines-p (axv:ax-str-val lines-v)))
          (axv:invalid! "Invalid architecture code :lines"
                        (axv:ax-map-of "reason" (axv:kw "invalid-code-lines")
                                       "lines" (or lines-v axv:+nil+)))))))
  code)

(defun harness-obligations-list (harness)
  (let ((obs (and (axv:ax-map-p harness) (field harness "obligations"))))
    (cond
      ((axv:ax-vec-p obs) (coerce (axv:ax-vec-items obs) 'list))
      ((axv:ax-list-p obs) (coerce (axv:ax-list-items obs) 'list))
      (t nil))))

(defun validate-architecture! (architecture harness)
  "Validate a declarative C4 :architecture map against HARNESS.
   Returns (values architecture arch-index)."
  (axv:check-strict-data! architecture)
  (architecture-shape! architecture)
  (let ((sys-map (field architecture "system"))
        (cont-map (field architecture "container"))
        (comps-vec (field architecture "components")))
    (arch-system-shape! sys-map)
    (check-arch-text! (field sys-map "name") +max-arch-label-length+
                      "Architecture :system :name must be nonblank text <= 256 chars")
    (check-arch-text! (field sys-map "purpose") +max-arch-text-length+
                      "Architecture :system :purpose must be nonblank text <= 512 chars")
    (arch-container-shape! cont-map)
    (check-arch-text! (field cont-map "name") +max-arch-label-length+
                      "Architecture :container :name must be nonblank text <= 256 chars")
    (check-arch-text! (field cont-map "technology") +max-arch-label-length+
                      "Architecture :container :technology must be nonblank text <= 256 chars")
    (check-arch-text! (field cont-map "purpose") +max-arch-text-length+
                      "Architecture :container :purpose must be nonblank text <= 512 chars")
    (unless (and (axv:ax-vec-p comps-vec)
                 (<= 1 (axv:ax-count comps-vec) +max-components+))
      (axv:invalid! "Architecture :components must be a vector of 1 to 64 component maps"
                    (axv:ax-map-of "reason" (axv:kw "invalid-components"))))
    (let ((ob-by-id (make-hash-table :test #'equal))
          (finite-system-obs nil)
          (by-id (make-hash-table :test #'equal))
          (by-name (make-hash-table :test #'equal))
          (owner-by-input (make-hash-table :test #'equal))
          (components-by-ob (make-hash-table :test #'equal))
          (comp-list nil)
          (comp-id-list nil))
      (dolist (ob (harness-obligations-list harness))
        (when (axv:ax-map-p ob)
          (let ((oid (field ob "id")))
            (when (axv:ax-str-p oid)
              (setf (gethash (axv:ax-str-val oid) ob-by-id) ob))
            (when (axv:kw-is (field ob "kind") nil "finite-system")
              (push ob finite-system-obs)))))
      (setf finite-system-obs (nreverse finite-system-obs))
      ;; Validate each component in declaration order
      (loop for comp across (axv:ax-vec-items comps-vec)
            do (arch-component-shape! comp)
               (let ((id-v (field comp "id"))
                     (name-v (field comp "name"))
                     (inputs-v (field comp "inputs")))
                 (unless (axv:id-val-p id-v)
                   (axv:invalid! "Invalid architecture component :id"
                                 (axv:ax-map-of "reason" (axv:kw "invalid-component-id")
                                                "id" (or id-v axv:+nil+))))
                 (let ((id-str (axv:ax-str-val id-v)))
                   (when (gethash id-str by-id)
                     (axv:invalid! "Duplicate architecture component :id"
                                   (axv:ax-map-of "reason" (axv:kw "duplicate-component-id")
                                                  "id" id-v)))
                   (let ((name-str (check-arch-text!
                                    name-v +max-arch-label-length+
                                    "Architecture component :name must be nonblank text <= 256 chars")))
                     (when (gethash name-str by-name)
                       (axv:invalid! "Duplicate architecture component :name"
                                     (axv:ax-map-of "reason" (axv:kw "duplicate-component-name")
                                                    "name" name-v)))
                     (check-arch-text! (field comp "purpose") +max-arch-text-length+
                                       "Architecture component :purpose must be nonblank text <= 512 chars")
                     (check-arch-text! (field comp "caller") +max-arch-label-length+
                                       "Architecture component :caller must be nonblank text <= 256 chars")
                     (check-arch-text! (field comp "relationship") +max-arch-label-length+
                                       "Architecture component :relationship must be nonblank text <= 256 chars")
                     (unless (axv:ax-vec-p inputs-v)
                       (axv:invalid! "Architecture component :inputs must be a vector"
                                     (axv:ax-map-of "reason" (axv:kw "empty-component-inputs")
                                                    "component" id-v)))
                     (when (axv:ax-empty-p inputs-v)
                       (axv:invalid! "Architecture component :inputs must not be empty"
                                     (axv:ax-map-of "reason" (axv:kw "empty-component-inputs")
                                                    "component" id-v)))
                     (axv:ensure! (<= (axv:ax-count inputs-v) axsys:+max-pairs+)
                                  "Architecture component :inputs exceeds maximum size" nil)
                     (let ((seen-local (make-hash-table :test #'equal)))
                       (loop for inp across (axv:ax-vec-items inputs-v)
                             for inp-str = (axsys:label! inp)
                             do (when (gethash inp-str seen-local)
                                  (axv:invalid! "Duplicate input within architecture component"
                                                (axv:ax-map-of "reason" (axv:kw "duplicate-component-input")
                                                               "component" id-v
                                                               "input" inp)))
                                (setf (gethash inp-str seen-local) t)
                                (let ((prev (gethash inp-str owner-by-input)))
                                  (when prev
                                    (axv:invalid! "Input owned by multiple architecture components"
                                                  (axv:ax-map-of "reason" (axv:kw "ambiguous-component-owner")
                                                                 "input" inp
                                                                 "components" (axv:ax-vec-of (field prev "id") id-v)))))
                                (setf (gethash inp-str owner-by-input) comp)))
                     (when (axv:ax-map-contains-kw? comp "obligations")
                       (let ((cobs (field comp "obligations"))
                             (seen-ob (make-hash-table :test #'equal)))
                         (axv:ensure! (and (axv:ax-vec-p cobs)
                                           (<= (axv:ax-count cobs) +max-component-obligations+))
                                      "Architecture component :obligations must be a vector of at most 256 IDs" nil)
                         (loop for oid across (axv:ax-vec-items cobs)
                               do (unless (axv:id-val-p oid)
                                    (axv:invalid! "Invalid obligation ID in component :obligations"
                                                  (axv:ax-map-of "reason" (axv:kw "unknown-component-obligation")
                                                                 "component" id-v
                                                                 "obligation" (or oid axv:+nil+))))
                                  (let ((oid-str (axv:ax-str-val oid)))
                                    (when (gethash oid-str seen-ob)
                                      (axv:invalid! "Duplicate obligation ID in component :obligations"
                                                    (axv:ax-map-of "reason" (axv:kw "duplicate-component-obligation")
                                                                   "component" id-v
                                                                   "obligation" oid)))
                                    (setf (gethash oid-str seen-ob) t)
                                    (unless (gethash oid-str ob-by-id)
                                      (axv:invalid! "Unknown obligation referenced by architecture component"
                                                    (axv:ax-map-of "reason" (axv:kw "unknown-component-obligation")
                                                                   "component" id-v
                                                                   "obligation" oid)))
                                    (push comp (gethash oid-str components-by-ob))))))
                     (when (axv:ax-map-contains-kw? comp "code")
                       (validate-code-pointer! (field comp "code")))
                     (setf (gethash id-str by-id) comp
                           (gethash name-str by-name) comp)
                     (push comp comp-list)
                     (push id-str comp-id-list)))))
      (setf comp-list (nreverse comp-list)
            comp-id-list (nreverse comp-id-list))
      ;; Reverse per-obligation component lists to preserve declaration order
      (maphash (lambda (k v) (setf (gethash k components-by-ob) (nreverse v)))
               components-by-ob)
      ;; Pass 2: validate optional inter-component :depends-on edges against complete by-id table
      (dolist (comp comp-list)
        (when (axv:ax-map-contains-kw? comp "depends-on")
          (let* ((comp-id-v (field comp "id"))
                 (comp-id-str (axv:ax-str-val comp-id-v))
                 (deps-v (field comp "depends-on"))
                 (seen-targets (make-hash-table :test #'equal)))
            (unless (and (axv:ax-vec-p deps-v)
                         (<= (axv:ax-count deps-v) +max-component-dependencies+))
              (axv:invalid! "Architecture component :depends-on must be a vector of at most 64 dependencies"
                            (axv:ax-map-of "reason" (axv:kw "invalid-component-dependencies")
                                           "component" comp-id-v)))
            (loop for dep across (axv:ax-vec-items deps-v)
                  do (arch-dep-shape! dep)
                     (let ((target-v (field dep "target"))
                           (rel-v (field dep "relationship")))
                       (unless (and (axv:id-val-p target-v)
                                    (gethash (axv:ax-str-val target-v) by-id))
                         (axv:invalid! "Unknown architecture component dependency :target"
                                       (axv:ax-map-of "reason" (axv:kw "unknown-dependency-target")
                                                      "component" comp-id-v
                                                      "target" (or target-v axv:+nil+))))
                       (let ((target-str (axv:ax-str-val target-v)))
                         (when (string= target-str comp-id-str)
                           (axv:invalid! "Architecture component cannot depend on itself"
                                         (axv:ax-map-of "reason" (axv:kw "self-dependency-forbidden")
                                                        "component" comp-id-v
                                                        "target" target-v)))
                         (when (gethash target-str seen-targets)
                           (axv:invalid! "Duplicate dependency :target in architecture component"
                                         (axv:ax-map-of "reason" (axv:kw "duplicate-dependency-target")
                                                        "component" comp-id-v
                                                        "target" target-v)))
                         (setf (gethash target-str seen-targets) t)
                         (unless (and (axv:ax-str-p rel-v)
                                      (axv:non-blank-str-p (axv:ax-str-val rel-v)
                                                           +max-arch-label-length+))
                           (axv:invalid! "Architecture dependency :relationship must be nonblank text <= 256 chars"
                                         (axv:ax-map-of "reason" (axv:kw "invalid-dependency-relationship")
                                                        "component" comp-id-v
                                                        "target" target-v
                                                        "relationship" (or rel-v axv:+nil+))))))))))
      ;; Resolve target :finite-system model & verify total unambiguous input routing
      (let ((target-model
              (cond
                ((axv:ax-map-contains-kw? architecture "model")
                 (let* ((mref (field architecture "model"))
                        (found (when (axv:id-val-p mref)
                                 (gethash (axv:ax-str-val mref) ob-by-id))))
                   (unless (and found (axv:kw-is (field found "kind") nil "finite-system"))
                     (axv:invalid! "Architecture :model must reference a :finite-system obligation"
                                   (axv:ax-map-of "reason" (axv:kw "unknown-architecture-model")
                                                  "model" (or mref axv:+nil+))))
                   found))
                ((null finite-system-obs) nil)
                ((= (length finite-system-obs) 1) (first finite-system-obs))
                (t
                 (axv:invalid! "Multiple :finite-system obligations require explicit :architecture :model"
                               (axv:ax-map-of "reason" (axv:kw "ambiguous-architecture-model")
                                              "models" (axv:seq->ax-vec
                                                        (mapcar (lambda (o) (field o "id"))
                                                                finite-system-obs))))))))
        (when target-model
          (multiple-value-bind (spec states inputs outputs table effects rejections inv-proofs)
              (axsys:validate-system! (field target-model "system"))
            (declare (ignore states outputs table effects rejections inv-proofs))
            ;; Every component input must exist in target system :inputs (declaration order)
            (dolist (comp comp-list)
              (loop for inp across (axv:ax-vec-items (field comp "inputs"))
                    unless (gethash (axv:ax-str-val inp) inputs)
                      do (axv:invalid! "Architecture component owns undeclared system input"
                                       (axv:ax-map-of "reason" (axv:kw "unknown-component-input")
                                                      "component" (field comp "id")
                                                      "input" inp))))
            ;; Every target system input must have an owner (declaration order)
            (let ((missing-inputs
                    (loop for inp across (axv:ax-vec-items (field spec "inputs"))
                          unless (gethash (axv:ax-str-val inp) owner-by-input)
                            collect inp)))
              (when missing-inputs
                (axv:invalid! "System inputs lack owning architecture component"
                              (axv:ax-map-of "reason" (axv:kw "missing-component-owner")
                                             "missing-inputs" (axv:seq->ax-vec missing-inputs)))))))
        (values architecture
                (make-arch-index
                 :by-id by-id
                 :by-name by-name
                 :owner-by-input owner-by-input
                 :components-by-ob components-by-ob
                 :components comp-list
                 :component-ids comp-id-list
                 :target-model target-model))))))

;;; ------------------------------------------------------------------
;;; Pure Shortest Witnessed Disagreement & Routing Projection

(defun make-replay-step (step before input exp-reply exp-next act-reply act-next mismatch-p
                         &key has-effects-p exp-effects act-effects
                              concrete-before concrete-after
                              injected-p fault-kind mode variant
                              forbidden-matched-p)
  (let ((m (axv:ax-map-of
            "step" (axv:make-ax-int step)
            "before" before
            "input" input
            "expected-reply" exp-reply
            "expected-next" exp-next
            "actual-reply" act-reply
            "actual-next" act-next
            "mismatch?" (axv:ax-bool-of mismatch-p))))
    (when has-effects-p
      (setf m (axv:ax-map-assoc-kw m "expected-effects" exp-effects)
            m (axv:ax-map-assoc-kw m "actual-effects" act-effects)))
    (when concrete-before
      (setf m (axv:ax-map-assoc-kw m "concrete-before" concrete-before)))
    (when concrete-after
      (setf m (axv:ax-map-assoc-kw m "concrete-after" concrete-after)))
    (when injected-p
      (setf m (axv:ax-map-assoc-kw m "injected?" axv:+true+))
      (when fault-kind (setf m (axv:ax-map-assoc-kw m "fault-kind" fault-kind)))
      (when mode (setf m (axv:ax-map-assoc-kw m "mode" mode)))
      (when variant (setf m (axv:ax-map-assoc-kw m "variant" variant))))
    (when forbidden-matched-p
      (setf m (axv:ax-map-assoc-kw m "forbidden-matched?" axv:+true+)))
    m))

(defun bfs-shortest-transition-replay (spec table has-effects-p fail-state fail-input actual-outcome)
  "Compute shortest deterministic BFS prefix from SPEC :initial to FAIL-STATE in declared :inputs order,
   then append the failing transition at (FAIL-STATE, FAIL-INPUT).
   Returns (values replay-vec unreachable-bool)."
  (let* ((initial (field spec "initial"))
         (alphabet (axv:ax-vec-items (field spec "inputs")))
         (parent-edge (make-hash-table :test #'equal))
         (queue (make-array 8 :adjustable t :fill-pointer 0))
         (exp-fail-row (gethash (axsys:pair-key fail-state fail-input) table))
         (fail-key (axv:ax-str-val fail-state)))
    (setf (gethash (axv:ax-str-val initial) parent-edge) :root)
    (vector-push-extend initial queue)
    (loop for qi from 0 while (< qi (length queue))
          for cur = (aref queue qi)
          do (when (string= (axv:ax-str-val cur) fail-key)
               (return))
             (loop for inp across alphabet
                   for row = (gethash (axsys:pair-key cur inp) table)
                   when row
                     do (let* ((nxt (axsys:item row 3))
                               (nkey (axv:ax-str-val nxt)))
                          (unless (nth-value 1 (gethash nkey parent-edge))
                            (setf (gethash nkey parent-edge) row)
                            (vector-push-extend nxt queue)))))
    (if (nth-value 1 (gethash fail-key parent-edge))
        ;; Reachable from initial: reconstruct shortest prefix
        (let ((prefix-rows nil)
              (cur-key fail-key))
          (loop for edge = (gethash cur-key parent-edge)
                until (eq edge :root)
                do (push edge prefix-rows)
                   (setf cur-key (axv:ax-str-val (axsys:item edge 0))))
          (let ((steps nil)
                (step-num 0))
            (dolist (prow prefix-rows)
              (incf step-num)
              (push (make-replay-step
                     step-num
                     (axsys:item prow 0)
                     (axsys:item prow 1)
                     (axsys:item prow 2)
                     (axsys:item prow 3)
                     (axsys:item prow 2)
                     (axsys:item prow 3)
                     nil
                     :has-effects-p has-effects-p
                     :exp-effects (when has-effects-p (axsys:item prow 4))
                     :act-effects (when has-effects-p (axsys:item prow 4)))
                    steps))
            (incf step-num)
            (push (make-replay-step
                   step-num
                   fail-state
                   fail-input
                   (axsys:item exp-fail-row 2)
                   (axsys:item exp-fail-row 3)
                   (axsys:item actual-outcome 0)
                   (axsys:item actual-outcome 1)
                   t
                   :has-effects-p has-effects-p
                   :exp-effects (when has-effects-p (axsys:item exp-fail-row 4))
                   :act-effects (when has-effects-p (axsys:item actual-outcome 2)))
                  steps)
            (values (axv:seq->ax-vec (nreverse steps)) axv:+false+)))
        ;; Unreachable from initial: direct 1-step disagreement
        (values
         (axv:ax-vec-of
          (make-replay-step
           1
           fail-state
           fail-input
           (axsys:item exp-fail-row 2)
           (axsys:item exp-fail-row 3)
           (axsys:item actual-outcome 0)
           (axsys:item actual-outcome 1)
           t
           :has-effects-p has-effects-p
           :exp-effects (when has-effects-p (axsys:item exp-fail-row 4))
           :act-effects (when has-effects-p (axsys:item actual-outcome 2))))
         axv:+true+))))

(defun format-component-ref (comp)
  (if (null comp)
      axv:+nil+
      (let ((m (axv:ax-map-of
                "id" (field comp "id")
                "name" (field comp "name")
                "purpose" (field comp "purpose")
                "caller" (field comp "caller")
                "relationship" (field comp "relationship"))))
        (when (axv:ax-map-contains-kw? comp "code")
          (setf m (axv:ax-map-assoc-kw m "code" (field comp "code"))))
        m)))

(defun rules-for-input (sys-spec input-val)
  (if (and sys-spec (axv:ax-str-p input-val))
      (axv:seq->ax-vec
       (loop for row across (axv:ax-vec-items (field sys-spec "transitions"))
             when (axv:ax-equal (axsys:item row 1) input-val)
               collect row))
      (axv:ax-vec-of)))

(defun requirements-for-input (sys-spec input-val)
  (if (and sys-spec (axv:ax-str-p input-val))
      (axv:seq->ax-vec
       (loop for req across (axv:ax-vec-items (field sys-spec "requirements"))
             when (loop for pair across (axv:ax-vec-items (field req "trace"))
                        thereis (axv:ax-equal (axsys:item pair 0) input-val))
               collect (field req "id")))
      (axv:ax-vec-of)))

(defun ob-targets-input-p (ob failing-input)
  (when (and (axv:ax-map-p ob) (axv:ax-str-p failing-input))
    (let ((kind (field ob "kind")))
      (cond
        ((axv:kw-is kind nil "fault-injection")
         (let ((camp (field ob "campaign")))
           (when (axv:ax-map-p camp)
             (loop for sc across (axv:ax-vec-items (field camp "scenarios"))
                   for inps = (field sc "inputs")
                   for inj = (axv:ax-int-val (field sc "inject-at"))
                   thereis (axv:ax-equal (axsys:item inps (1- inj)) failing-input)))))
        ((axv:kw-is kind nil "history-suite")
         (let ((camp (field ob "campaign")))
           (when (axv:ax-map-p camp)
             (loop for ctrl across (axv:ax-vec-items (field camp "controls"))
                   for inps = (field ctrl "inputs")
                   thereis (loop for inp across (axv:ax-vec-items inps)
                                 thereis (axv:ax-equal inp failing-input))))))
        (t nil)))))

(defun find-related-obligations (ob-id-str model-id-str comp failing-input all-obs)
  (let ((comp-ob-ids (make-hash-table :test #'equal))
        (seen (make-hash-table :test #'equal))
        (related nil))
    (when (and comp (axv:ax-map-contains-kw? comp "obligations"))
      (loop for oid across (axv:ax-vec-items (field comp "obligations"))
            do (setf (gethash (axv:ax-str-val oid) comp-ob-ids) t)))
    (dolist (other all-obs)
      (let* ((oid-v (field other "id"))
             (oid (axv:ax-str-val oid-v))
             (okind (field other "kind"))
             (omodel-v (cond
                         ((axv:kw-is okind nil "finite-system") oid-v)
                         ((axv:ax-map-contains-kw? other "model") (field other "model"))
                         (t nil)))
             (omodel (when (axv:ax-str-p omodel-v) (axv:ax-str-val omodel-v))))
        (when (and (string/= oid ob-id-str)
                   (not (gethash oid seen))
                   (or (and model-id-str omodel (string= model-id-str omodel))
                       (gethash oid comp-ob-ids)
                       (ob-targets-input-p other failing-input)))
          (setf (gethash oid seen) t)
          (push oid-v related))))
    (axv:seq->ax-vec (nreverse related))))

(defun extract-finite-system-failure (dob sys-entry)
  (let* ((report (field dob "obligation/report"))
         (reason (field dob "obligation/reason"))
         (ce (field report "counterexample"))
         (spec (getf sys-entry :spec))
         (table (getf sys-entry :table))
         (has-effects-p (getf sys-entry :has-effects-p)))
    (cond
      ((axv:kw-is reason nil "initial-mismatch")
       (list :shortest-replay (axv:ax-vec-of)
             :expected (or (field ce "expected") axv:+nil+)
             :actual (or (field ce "actual") axv:+nil+)
             :failing-input axv:+nil+))
      ((axv:kw-is reason nil "transition-mismatch")
       (let ((fail-state (field ce "state"))
             (fail-input (field ce "input"))
             (exp-out (field ce "expected"))
             (act-out (field ce "actual")))
         (multiple-value-bind (replay unreachable-p)
             (bfs-shortest-transition-replay spec table has-effects-p
                                             fail-state fail-input act-out)
           (list :shortest-replay replay
                 :expected exp-out
                 :actual act-out
                 :failing-input fail-input
                 :unreachable-from-initial? unreachable-p))))
      ((axv:kw-is reason nil "requirement-violated")
       (let* ((req-id (field ce "id"))
              (ce-reason (field ce "reason"))
              (ce-steps-arr (axv:ax-vec-items (field ce "steps")))
              (m-len (length ce-steps-arr))
              (req (find req-id (axv:ax-vec-items (field spec "requirements"))
                         :key (lambda (r) (field r "id"))
                         :test #'axv:ax-equal))
              (req-trace (when req (axv:ax-vec-items (field req "trace"))))
              (steps nil)
              (exp-val axv:+nil+)
              (act-val axv:+nil+))
         (loop for k from 1 to m-len
               for row = (svref ce-steps-arr (1- k))
               for pair = (when (and req-trace (<= k (length req-trace)))
                            (svref req-trace (1- k)))
               for req-exp-reply = (if pair (axsys:item pair 1) (axsys:item row 2))
               for act-reply = (axsys:item row 2)
               for act-next = (axsys:item row 3)
               for row-effs = (when has-effects-p (axsys:item row 4))
               do (if (< k m-len)
                      (push (make-replay-step
                             k (axsys:item row 0) (axsys:item row 1)
                             req-exp-reply act-next act-reply act-next nil
                             :has-effects-p has-effects-p
                             :exp-effects row-effs
                             :act-effects row-effs)
                            steps)
                      (cond
                        ((axv:kw-is ce-reason nil "output-mismatch")
                         (setf exp-val req-exp-reply
                               act-val act-reply)
                         (push (make-replay-step
                                k (axsys:item row 0) (axsys:item row 1)
                                req-exp-reply act-next act-reply act-next t
                                :has-effects-p has-effects-p
                                :exp-effects row-effs
                                :act-effects row-effs)
                               steps))
                        ((axv:kw-is ce-reason nil "end-mismatch")
                         (let ((req-end (field req "end"))
                               (ce-end (field ce "end")))
                           (setf exp-val req-end
                                 act-val ce-end)
                           (push (make-replay-step
                                  k (axsys:item row 0) (axsys:item row 1)
                                  req-exp-reply req-end act-reply ce-end t
                                  :has-effects-p has-effects-p
                                  :exp-effects row-effs
                                  :act-effects row-effs)
                                 steps)))
                        (t ;; :trace-matched (forbidden requirement occurred)
                         (setf exp-val (axv:ax-map-of "forbidden-requirement" req-id)
                               act-val (axv:ax-map-of "matched-steps" (axv:make-ax-int m-len)
                                                      "end" (or (field ce "end") axv:+nil+)))
                         (push (make-replay-step
                                k (axsys:item row 0) (axsys:item row 1)
                                req-exp-reply act-next act-reply act-next t
                                :has-effects-p has-effects-p
                                :exp-effects row-effs
                                :act-effects row-effs
                                :forbidden-matched-p t)
                               steps)))))
         (list :shortest-replay (axv:seq->ax-vec (nreverse steps))
               :expected exp-val
               :actual act-val
               :failing-input (if (plusp m-len)
                                  (axsys:item (svref ce-steps-arr (1- m-len)) 1)
                                  axv:+nil+)
               :requirement-id req-id
               :requirement-reason ce-reason)))
      (t
       (list :shortest-replay (axv:ax-vec-of)
             :expected axv:+nil+
             :actual (or ce axv:+nil+)
             :failing-input axv:+nil+)))))

(defun extract-history-suite-failure (dob sys-entry)
  (let* ((report (field dob "obligation/report"))
         (ce (field report "counterexample"))
         (spec (getf sys-entry :spec))
         (table (getf sys-entry :table))
         (ce-steps-arr (axv:ax-vec-items (field ce "steps")))
         (fail-step (axv:ax-int-val (field ce "step")))
         (ce-exp (field ce "expected"))
         (state (field spec "initial"))
         (steps nil))
    (loop for k from 1 to (length ce-steps-arr)
          for row = (svref ce-steps-arr (1- k))
          for inp = (axsys:item row 1)
          for healthy = (gethash (axsys:pair-key state inp) table)
          for mismatch-p = (= k fail-step)
          for exp-reply = (if mismatch-p (axsys:item ce-exp 2) (axsys:item healthy 2))
          for exp-next = (if mismatch-p (axsys:item ce-exp 3) (axsys:item healthy 3))
          do (push (make-replay-step
                    k (axsys:item row 0) inp
                    exp-reply exp-next (axsys:item row 2) (axsys:item row 3)
                    mismatch-p)
                   steps)
             (setf state (axsys:item healthy 3)))
    (list :shortest-replay (axv:seq->ax-vec (nreverse steps))
          :expected ce-exp
          :actual (field ce "actual")
          :failing-input (if (plusp (length ce-steps-arr))
                             (axsys:item (svref ce-steps-arr (1- (length ce-steps-arr))) 1)
                             axv:+nil+))))

(defun extract-finite-refinement-failure (ob dob sys-entry)
  (let* ((report (field dob "obligation/report"))
         (ce (field report "counterexample"))
         (table (getf sys-entry :table))
         (concrete (field ob "concrete"))
         (proj-pairs (axv:ax-vec-items (field concrete "projection")))
         (projection (make-hash-table :test #'equal))
         (fail-step (axv:ax-int-val (field ce "step"))))
    (loop for pair across proj-pairs
          do (setf (gethash (axv:ax-str-val (axsys:item pair 0)) projection)
                   (axsys:item pair 1)))
    (if (zerop fail-step)
        (list :shortest-replay (axv:ax-vec-of)
              :expected (field ce "expected")
              :actual (field ce "actual")
              :failing-input axv:+nil+)
        (let ((ce-steps-arr (axv:ax-vec-items (field ce "steps")))
              (steps nil))
          (loop for k from 1 to (length ce-steps-arr)
                for row = (svref ce-steps-arr (1- k))
                for c-before = (axsys:item row 0)
                for inp = (axsys:item row 1)
                for act-reply = (axsys:item row 2)
                for c-after = (axsys:item row 3)
                for a-before = (gethash (axv:ax-str-val c-before) projection)
                for a-after = (gethash (axv:ax-str-val c-after) projection)
                for model-row = (gethash (axsys:pair-key a-before inp) table)
                do (push (make-replay-step
                          k a-before inp
                          (axsys:item model-row 2) (axsys:item model-row 3)
                          act-reply a-after (= k fail-step)
                          :concrete-before c-before
                          :concrete-after c-after)
                         steps))
          (list :shortest-replay (axv:seq->ax-vec (nreverse steps))
                :expected (field ce "expected")
                :actual (field ce "actual")
                :failing-input (axsys:item (svref ce-steps-arr (1- (length ce-steps-arr))) 1))))))

(defun extract-fault-injection-failure (ob dob sys-entry)
  (let* ((report (field dob "obligation/report"))
         (ce (field report "counterexample"))
         (spec (getf sys-entry :spec))
         (table (getf sys-entry :table))
         (has-effects-p (getf sys-entry :has-effects-p))
         (sc-id (field ce "scenario-id"))
         (campaign (field ob "campaign"))
         (scenario (find sc-id (axv:ax-vec-items (field campaign "scenarios"))
                         :key (lambda (sc) (field sc "id"))
                         :test #'axv:ax-equal))
         (variant (field ce "variant"))
         (variant-str (axv:ax-str-val variant))
         (inj-v (field ce "inject-at"))
         (inj (axv:ax-int-val inj-v))
         (fail-step (axv:ax-int-val (field ce "step")))
         (mode (field ce "mode"))
         (fault-kind (field ce "fault-kind"))
         (ce-steps-arr (axv:ax-vec-items (field ce "steps")))
         (state (field spec "initial"))
         (steps nil))
    (loop for k from 1 to (length ce-steps-arr)
          for row = (svref ce-steps-arr (1- k))
          for inp = (axsys:item row 1)
          do (let ((exp-reply nil)
                   (exp-next nil)
                   (exp-effs nil))
               (cond
                 ((or (string= variant-str "baseline") (< k inj))
                  (let ((hrow (gethash (axsys:pair-key state inp) table)))
                    (setf exp-reply (axsys:item hrow 2)
                          exp-next (axsys:item hrow 3)
                          exp-effs (when has-effects-p (axsys:item hrow 4)))))
                 ((axv:kw-is mode nil "detect-fault")
                  (if (= k inj)
                      (let ((ef (field scenario "expect-fault")))
                        (setf exp-reply (axsys:item ef 0)
                              exp-next (axsys:item ef 1)
                              exp-effs (when has-effects-p (axsys:item ef 2))))
                      (let ((hrow (gethash (axsys:pair-key state inp) table)))
                        (setf exp-reply (axsys:item hrow 2)
                              exp-next (axsys:item hrow 3)
                              exp-effs (when has-effects-p (axsys:item hrow 4))))))
                 (t ;; :tolerate-fault
                  (let ((rec (axsys:item (field scenario "expect-recovery") (- k inj))))
                    (setf exp-reply (axsys:item rec 0)
                          exp-next (axsys:item rec 1)
                          exp-effs (when has-effects-p (axsys:item rec 2))))))
               (push (make-replay-step
                      k (axsys:item row 0) inp
                      exp-reply exp-next
                      (axsys:item row 2) (axsys:item row 3)
                      (= k fail-step)
                      :has-effects-p has-effects-p
                      :exp-effects exp-effs
                      :act-effects (when has-effects-p (axsys:item row 4))
                      :injected-p (and (string= variant-str "injected") (= k inj))
                      :fault-kind fault-kind
                      :mode mode
                      :variant variant)
                     steps)
               (setf state exp-next)))
    (let ((fc (axv:ax-map-of
               "scenario-id" sc-id
               "fault-kind" fault-kind
               "mode" mode
               "variant" variant
               "inject-at" inj-v
               "step" (field ce "step")
               "reason" (field ce "reason"))))
      (when (axv:ax-map-contains-kw? ce "component")
        (setf fc (axv:ax-map-assoc-kw fc "component" (field ce "component"))))
      (list :shortest-replay (axv:seq->ax-vec (nreverse steps))
            :expected (field ce "expected")
            :actual (field ce "actual")
            :failing-input (if (plusp (length ce-steps-arr))
                               (axsys:item (svref ce-steps-arr (1- (length ce-steps-arr))) 1)
                               axv:+nil+)
            :fault-context fc))))

(defun verify-decision-matches-harness! (h decision)
  (unless (axv:ax-map-p decision)
    (axv:operational! "Decision must be a map matching the evaluated harness" nil))
  (let* ((h-pid (field h "project/id"))
         (d-pid (field decision "project/id"))
         (expected-cdig (axv:make-ax-str (axc:digest (axh:canonical-contract-basis h))))
         (d-cdig (field decision "contract/digest"))
         (h-obs (harness-obligations-list h))
         (d-obs-vec (field decision "obligations")))
    (unless (axv:ax-equal h-pid d-pid)
      (axv:operational! "Decision :project/id does not match harness"
                        (axv:ax-map-of "expected" h-pid "actual" (or d-pid axv:+nil+))))
    (unless (axv:ax-equal expected-cdig d-cdig)
      (axv:operational! "Decision :contract/digest does not match harness"
                        (axv:ax-map-of "expected" expected-cdig "actual" (or d-cdig axv:+nil+))))
    (unless (and (axv:ax-vec-p d-obs-vec)
                 (= (length h-obs) (axv:ax-count d-obs-vec))
                 (loop for ho in h-obs
                       for dob across (axv:ax-vec-items d-obs-vec)
                       always (and (axv:ax-map-p dob)
                                   (axv:ax-equal (field ho "id")
                                                 (field dob "obligation/id")))))
      (axv:operational! "Decision :obligations do not match harness declarations" nil))))

(defun resolve-failure-component (arch-index ob-id-str model-id-str failing-input fault-context)
  (when arch-index
    (let* ((tm (arch-index-target-model arch-index))
           (tm-id (when tm (axv:ax-str-val (field tm "id"))))
           (input-ok-p (and (axv:ax-str-p failing-input)
                            (or (null tm-id)
                                (null model-id-str)
                                (string= model-id-str tm-id)))))
      (or (when input-ok-p
            (gethash (axv:ax-str-val failing-input) (arch-index-owner-by-input arch-index)))
          (when (and fault-context (axv:ax-map-p fault-context)
                     (axv:ax-str-p (field fault-context "component")))
            (gethash (axv:ax-str-val (field fault-context "component"))
                     (arch-index-by-id arch-index)))
          (first (gethash ob-id-str (arch-index-components-by-ob arch-index)))))))

(defun project-failure-review (harness decision)
  "Purely project a visual failure review payload from validated HARNESS and DECISION.
   Never mutates or recomputes :verdict or :decision/id; always sets :advisory true."
  (let ((h (axh:validate-harness! harness)))
    (verify-decision-matches-harness! h decision)
    (let* ((has-arch-p (axv:ax-map-contains-kw? h "architecture"))
           (arch (when has-arch-p (field h "architecture")))
           (arch-index (when has-arch-p
                         (nth-value 1 (validate-architecture! arch h))))
           (h-obs (harness-obligations-list h))
           (d-obs (coerce (axv:ax-vec-items (field decision "obligations")) 'list))
           (sys-cache (make-hash-table :test #'equal))
           (finite-obs nil))
      ;; Cache validated finite systems for every :finite-system obligation
      (dolist (ob h-obs)
        (when (axv:kw-is (field ob "kind") nil "finite-system")
          (push ob finite-obs)
          (multiple-value-bind (spec states inputs outputs table effects rejections inv-proofs)
              (axsys:validate-system! (field ob "system"))
            (declare (ignore states inputs outputs rejections inv-proofs))
            (setf (gethash (axv:ax-str-val (field ob "id")) sys-cache)
                  (list :spec spec :table table :has-effects-p (not (null effects)))))))
      (setf finite-obs (nreverse finite-obs))
      (let* ((target-model-ob (or (and arch-index (arch-index-target-model arch-index))
                                  (when (= (length finite-obs) 1) (first finite-obs))))
             (target-model-id (when target-model-ob
                                (axv:ax-str-val (field target-model-ob "id"))))
             (target-sys-entry (when target-model-id (gethash target-model-id sys-cache)))
             (failed-by-comp (make-hash-table :test #'equal))
             (deferred-by-comp (make-hash-table :test #'equal))
             (failures nil)
             (fault-campaigns nil))
        ;; Build failure records and fault-campaign summaries
        (loop for ob in h-obs
              for dob in d-obs
              for ob-id-v = (field ob "id")
              for ob-id-str = (axv:ax-str-val ob-id-v)
              for kind = (field ob "kind")
              for truth = (field dob "obligation/truth")
              for reason = (field dob "obligation/reason")
              for ev-class = (or (field dob "obligation/evidence-class") (axv:kw "bounded-observation"))
              for bounded-p = (if (axv:ax-map-contains-kw? dob "obligation/bounded?")
                                  (field dob "obligation/bounded?")
                                  axv:+true+)
              for model-id-str = (cond
                                   ((axv:kw-is kind nil "finite-system") ob-id-str)
                                   ((axv:ax-str-p (field ob "model"))
                                    (axv:ax-str-val (field ob "model")))
                                   (t nil))
              do ;; Track deferred / operational obligations per component
                 (when (and arch-index
                            (or (axv:kw-is truth nil "unknown")
                                (axv:kw-is truth nil "operational")))
                   (dolist (comp (gethash ob-id-str (arch-index-components-by-ob arch-index)))
                     (setf (gethash (axv:ax-str-val (field comp "id")) deferred-by-comp) t))
                   (when (and target-model-id model-id-str (string= model-id-str target-model-id))
                     (dolist (cid (arch-index-component-ids arch-index))
                       (setf (gethash cid deferred-by-comp) t))))
                 ;; Build fault-campaign summary for every :fault-injection obligation
                 (when (axv:kw-is kind nil "fault-injection")
                   (let* ((camp (field ob "campaign"))
                          (rep (field dob "obligation/report"))
                          (req-cov (if (axv:ax-map-contains-kw? camp "require-component-coverage?")
                                       (field camp "require-component-coverage?")
                                       axv:+false+))
                          (req-fks (if (axv:ax-map-contains-kw? camp "required-fault-kinds")
                                       (field camp "required-fault-kinds")
                                       (axv:ax-vec-of))))
                     (push (axv:ax-map-of
                            "obligation-id" ob-id-v
                            "model" (field ob "model")
                            "truth" truth
                            "reason" reason
                            "require-component-coverage?" req-cov
                            "required-fault-kinds" req-fks
                            "observed" (or (field rep "observed") (axv:make-ax-int 0))
                            "expected" (or (field rep "expected") (axv:make-ax-int 0))
                            "detected" (or (field rep "detected") (axv:make-ax-int 0))
                            "expected-detect" (or (field rep "expected-detect") (axv:make-ax-int 0))
                            "tolerated" (or (field rep "tolerated") (axv:make-ax-int 0))
                            "expected-tolerate" (or (field rep "expected-tolerate") (axv:make-ax-int 0))
                            "scenarios" (or (field rep "scenarios") (axv:ax-vec-of))
                            "missing" (or (field rep "missing") (axv:ax-vec-of)))
                           fault-campaigns)))
                 ;; Build failure record for every :violated obligation
                 (when (axv:kw-is truth nil "violated")
                   (let* ((sys-entry (when model-id-str (gethash model-id-str sys-cache)))
                          (extracted
                            (cond
                              ((axv:kw-is kind nil "finite-system")
                               (extract-finite-system-failure dob sys-entry))
                              ((axv:kw-is kind nil "history-suite")
                               (extract-history-suite-failure dob sys-entry))
                              ((axv:kw-is kind nil "finite-refinement")
                               (extract-finite-refinement-failure ob dob sys-entry))
                              ((axv:kw-is kind nil "fault-injection")
                               (extract-fault-injection-failure ob dob sys-entry))
                              ((axv:kw-is kind nil "relation-table")
                               (let* ((rep (field dob "obligation/report"))
                                      (ce (field rep "counterexample")))
                                 (list :shortest-replay (axv:ax-vec-of)
                                       :expected axv:+nil+
                                       :actual (or ce axv:+nil+)
                                       :failing-input axv:+nil+
                                       :failed-rule (or (field ce "rule") axv:+nil+)
                                       :witness (or (field ce "witness") axv:+nil+))))
                              ((axv:kw-is kind nil "formal-proof")
                               (let ((ctrs (or (field dob "obligation/counterexamples") (axv:ax-vec-of))))
                                 (list :shortest-replay (axv:ax-vec-of)
                                       :expected axv:+nil+
                                       :actual ctrs
                                       :failing-input axv:+nil+
                                       :failed-declarations ctrs)))
                              (t
                               (let ((ctrs (field dob "obligation/counterexamples"))
                                     (prf (field dob "obligation/proof")))
                                 (list :shortest-replay (axv:ax-vec-of)
                                       :expected axv:+nil+
                                       :actual (or ctrs prf axv:+nil+)
                                       :failing-input axv:+nil+
                                       :counterexamples ctrs
                                       :proof prf)))))
                          (failing-input (getf extracted :failing-input))
                          (fault-ctx (getf extracted :fault-context))
                          (comp (resolve-failure-component arch-index ob-id-str model-id-str
                                                           failing-input fault-ctx))
                          (rule-spec (if sys-entry
                                         (getf sys-entry :spec)
                                         (when target-sys-entry (getf target-sys-entry :spec))))
                          (rec (axv:ax-map-of
                                "obligation-id" ob-id-v
                                "obligation-kind" kind
                                "evidence-class" ev-class
                                "bounded?" bounded-p
                                "reason" reason
                                "expected" (getf extracted :expected)
                                "actual" (getf extracted :actual)
                                "shortest-replay" (getf extracted :shortest-replay)
                                "failing-input" failing-input
                                "component" (format-component-ref comp)
                                "declared-rules" (rules-for-input rule-spec failing-input)
                                "affected-requirements" (requirements-for-input rule-spec failing-input)
                                "related-obligations" (find-related-obligations
                                                       ob-id-str model-id-str comp failing-input h-obs))))
                     (when comp
                       (push ob-id-v (gethash (axv:ax-str-val (field comp "id")) failed-by-comp)))
                     (when (getf extracted :unreachable-from-initial?)
                       (setf rec (axv:ax-map-assoc-kw rec "unreachable-from-initial?"
                                                      (getf extracted :unreachable-from-initial?))))
                     (when (getf extracted :requirement-id)
                       (setf rec (axv:ax-map-assoc-kw rec "requirement-id"
                                                      (getf extracted :requirement-id))
                             rec (axv:ax-map-assoc-kw rec "requirement-reason"
                                                      (getf extracted :requirement-reason))))
                     (when fault-ctx
                       (setf rec (axv:ax-map-assoc-kw rec "fault-context" fault-ctx)))
                     (when (getf extracted :failed-rule)
                       (setf rec (axv:ax-map-assoc-kw rec "failed-rule" (getf extracted :failed-rule))
                             rec (axv:ax-map-assoc-kw rec "witness" (getf extracted :witness))))
                     (when (getf extracted :failed-declarations)
                       (setf rec (axv:ax-map-assoc-kw rec "failed-declarations"
                                                      (getf extracted :failed-declarations))))
                     (when (getf extracted :counterexamples)
                       (setf rec (axv:ax-map-assoc-kw rec "counterexamples"
                                                      (getf extracted :counterexamples))))
                     (when (getf extracted :proof)
                       (setf rec (axv:ax-map-assoc-kw rec "proof" (getf extracted :proof))))
                     (push rec failures))))
        ;; Component status rollup & full declared operations index
        (let* ((comp-entries
                 (if arch-index
                     (loop for comp in (arch-index-components arch-index)
                           for cid-str = (axv:ax-str-val (field comp "id"))
                           for f-obs = (nreverse (copy-list (gethash cid-str failed-by-comp)))
                           for status = (cond
                                          (f-obs (axv:kw "failed"))
                                          ((gethash cid-str deferred-by-comp) (axv:kw "deferred"))
                                          (t (axv:kw "healthy")))
                           collect (let ((cm (axv:ax-map-of
                                              "id" (field comp "id")
                                              "name" (field comp "name")
                                              "purpose" (field comp "purpose")
                                              "caller" (field comp "caller")
                                              "relationship" (field comp "relationship")
                                              "inputs" (field comp "inputs")
                                              "obligations" (or (field comp "obligations") (axv:ax-vec-of))
                                              "status" status
                                              "failed-obligations" (axv:seq->ax-vec f-obs))))
                                     (when (axv:ax-map-contains-kw? comp "code")
                                       (setf cm (axv:ax-map-assoc-kw cm "code" (field comp "code"))))
                                     (when (axv:ax-map-contains-kw? comp "depends-on")
                                       (let ((proj-deps
                                               (loop for dep across (axv:ax-vec-items (field comp "depends-on"))
                                                     for t-id = (field dep "target")
                                                     for t-comp = (gethash (axv:ax-str-val t-id) (arch-index-by-id arch-index))
                                                     collect (axv:ax-map-of
                                                              "target" t-id
                                                              "target-name" (field t-comp "name")
                                                              "relationship" (field dep "relationship")))))
                                         (setf cm (axv:ax-map-assoc-kw cm "depends-on" (axv:seq->ax-vec proj-deps)))))
                                     cm))
                     nil))
               (comps-vec (axv:seq->ax-vec comp-entries))
               (arch-view
                 (if arch
                     (let ((av (axv:ax-map-of
                                "system" (field arch "system")
                                "container" (field arch "container")
                                "components" comps-vec)))
                       (when (axv:ax-map-contains-kw? arch "model")
                         (setf av (axv:ax-map-assoc-kw av "model" (field arch "model"))))
                       av)
                     axv:+nil+))
               (operations-vec
                 (if target-sys-entry
                     (let ((tspec (getf target-sys-entry :spec)))
                       (axv:seq->ax-vec
                        (loop for inp across (axv:ax-vec-items (field tspec "inputs"))
                              for owner = (when arch-index
                                            (gethash (axv:ax-str-val inp)
                                                     (arch-index-owner-by-input arch-index)))
                              collect (let ((opm (axv:ax-map-of
                                                  "input" inp
                                                  "component" (if owner (field owner "id") axv:+nil+)
                                                  "component-name" (if owner (field owner "name") axv:+nil+)
                                                  "rules" (rules-for-input tspec inp)
                                                  "requirements" (requirements-for-input tspec inp))))
                                        (if (and owner (axv:ax-map-contains-kw? owner "code"))
                                            (axv:ax-map-assoc-kw opm "code" (field owner "code"))
                                            (axv:ax-map-assoc-kw opm "code" axv:+nil+))))))
                     (axv:ax-vec-of))))
          (axv:ax-map-of
           "schema/version" (axv:make-ax-int 2)
           "report" (axv:kw "failure-review")
           "advisory" axv:+true+
           "project/id" (field h "project/id")
           "contract/digest" (field decision "contract/digest")
           "decision/id" (field decision "decision/id")
           "verdict" (field decision "verdict")
           "result" (field decision "result")
           "architecture" arch-view
           "components" comps-vec
           "operations" operations-vec
           "obligations" (field decision "obligations")
           "fault-campaigns" (axv:seq->ax-vec (nreverse fault-campaigns))
           "failures" (axv:seq->ax-vec (nreverse failures))
           "missing-observations" (or (field decision "missing-observations") (axv:ax-vec-of))
           "quarantined-claims" (or (field decision "quarantined-claims") (axv:ax-vec-of))
           "limitations" (or (field decision "limitations") (axv:ax-vec-of))))))))
