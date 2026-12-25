;;;; Pure finite Cartesian relation-table compiler and deterministic evaluator
;;;; (axiom.relation). Zero I/O, zero subprocesses, zero sockets, zero FFI.

(in-package #:axiom.relation)

(defconstant +max-cases+ 4096)

(defstruct (compiled-relation-model
            (:constructor %make-compiled-relation-model))
  (id nil :read-only t)
  (spec nil :read-only t)
  (model-digest "" :type string :read-only t)
  (expected 0 :type integer :read-only t)
  (columns nil :read-only t)
  (column-entries nil :read-only t)
  (domain-keys nil :read-only t)
  (domain-sets nil :read-only t)
  (checks nil :read-only t))

(defun require! (ok message &optional details)
  (unless ok
    (axv:invalid! message details)))

(defun nat-value-p (x)
  (and (axv:ax-int-p x)
       (<= 0 (axv:ax-int-val x) axv:+int64-max+)))

(defun integer-type-p (ty)
  (or (eq ty :nat) (eq ty :int)))

(defun set-type-p (ty)
  (or (eq ty :ids) (eq ty :names) (eq ty :empty-set)))

(defun unqualified-kw-name (x)
  (when (and (axv:ax-kw-p x) (null (axv:ax-kw-ns x)))
    (axv:ax-kw-name x)))

(defun type-kw->cl (x)
  (let ((n (unqualified-kw-name x)))
    (when n
      (cond
        ((string= n "nat") :nat)
        ((string= n "int") :int)
        ((string= n "bool") :bool)
        ((string= n "text") :text)
        ((string= n "kw") :kw)
        ((string= n "ids") :ids)
        ((string= n "names") :names)
        (t nil)))))

(defun op-kw->cl (x)
  (let ((n (unqualified-kw-name x)))
    (when n
      (cond
        ((string= n "and") :and)
        ((string= n "or") :or)
        ((string= n "not") :not)
        ((string= n "implies") :implies)
        ((string= n "=") :=)
        ((string= n "not=") :not=)
        ((string= n "<") :<)
        ((string= n "<=") :<=)
        ((string= n ">") :>)
        ((string= n ">=") :>=)
        ((string= n "+") :+)
        ((string= n "-") :-)
        ((string= n "*") :*)
        ((string= n "member") :member)
        ((string= n "subset?") :subset?)
        ((string= n "majority") :majority)
        ((string= n "count") :count)
        (t nil)))))

(defun set-items-every-p (s pred)
  (loop for item across (axv:ax-set-items s)
        always (funcall pred item)))

(defun value-type (v)
  (cond
    ((axv:ax-int-p v)
     (let ((n (axv:ax-int-val v)))
       (cond
         ((<= 0 n axv:+int64-max+) :nat)
         ((<= axv:+int64-min+ n -1) :int)
         (t (axv:invalid! "Integer outside signed 64-bit range" nil)))))
    ((axv:ax-bool-p v) :bool)
    ((axv:ax-str-p v) :text)
    ((axv:ax-kw-p v) :kw)
    ((and (axv:ax-set-p v) (axv:ax-empty-p v)) :empty-set)
    ((and (axv:ax-set-p v) (set-items-every-p v #'nat-value-p)) :ids)
    ((and (axv:ax-set-p v) (set-items-every-p v #'axv:ax-str-p)) :names)
    (t (axv:invalid! "Invalid relation value" nil))))

(defun value-types-unify (a b)
  (cond
    ((eq a b) a)
    ((and (integer-type-p a) (integer-type-p b)) :int)
    ((and (eq a :empty-set) (or (eq b :ids) (eq b :names))) b)
    ((and (eq b :empty-set) (or (eq a :ids) (eq a :names))) a)
    (t nil)))

(defun type-compatible-p (expected actual)
  (cond
    ((eq expected actual) t)
    ((and (eq expected :int) (eq actual :nat)) t)
    ((and (eq actual :empty-set)
          (or (eq expected :ids) (eq expected :names)))
     t)
    (t nil)))

(defun set-compatible-p (a b)
  (and (set-type-p a)
       (set-type-p b)
       (not (null (value-types-unify a b)))))

(defun result-type-for-op (op arg-types)
  (case op
    ((:and :or)
     (when (and (<= 2 (length arg-types))
                (every (lambda (ty) (eq ty :bool)) arg-types))
       :bool))
    (:not
     (when (equal arg-types '(:bool))
       :bool))
    (:implies
     (when (equal arg-types '(:bool :bool))
       :bool))
    ((:= :not=)
     (when (and (= 2 (length arg-types))
                (value-types-unify (first arg-types) (second arg-types)))
       :bool))
    ((:< :<= :> :>=)
     (when (and (= 2 (length arg-types))
                (integer-type-p (first arg-types))
                (integer-type-p (second arg-types)))
       :bool))
    ((:+ :*)
     (when (and (<= 2 (length arg-types))
                (every #'integer-type-p arg-types))
       (if (every (lambda (ty) (eq ty :nat)) arg-types)
           :nat
           :int)))
    (:-
     (when (and (<= 1 (length arg-types))
                (every #'integer-type-p arg-types))
       :int))
    (:member
     (when (= 2 (length arg-types))
       (let ((coll (first arg-types))
             (elem (second arg-types)))
         (when (or (and (or (eq coll :ids) (eq coll :empty-set))
                        (eq elem :nat))
                   (and (or (eq coll :names) (eq coll :empty-set))
                        (eq elem :text)))
           :bool))))
    (:subset?
     (when (and (= 2 (length arg-types))
                (set-compatible-p (first arg-types) (second arg-types)))
       :bool))
    (:majority
     (when (and (= 2 (length arg-types))
                (set-compatible-p (first arg-types) (second arg-types)))
       :bool))
    (:count
     (when (and (= 1 (length arg-types))
                (set-type-p (first arg-types)))
       :nat))
    (otherwise nil)))

(defun check-int64! (n op-name)
  (unless (axv:int64-p n)
    (axv:invalid! (format nil "Integer overflow in relation operator :~A" op-name)
                  (axv:ax-map-of "reason" (axv:kw "integer-overflow")
                                 "operator" (axv:kw op-name))))
  n)

(defun compute-arith (op args)
  (let ((nums (mapcar #'axv:ax-int-val args)))
    (axv:make-ax-int
     (case op
       (:+
        (let ((acc (first nums)))
          (dolist (x (rest nums) acc)
            (setf acc (check-int64! (+ acc x) "+")))))
       (:-
        (if (= 1 (length nums))
            (check-int64! (- (first nums)) "-")
            (let ((acc (first nums)))
              (dolist (x (rest nums) acc)
                (setf acc (check-int64! (- acc x) "-"))))))
       (:*
        (let ((acc (first nums)))
          (dolist (x (rest nums) acc)
            (setf acc (check-int64! (* acc x) "*")))))))))

(defun intersection-count (a b)
  (let ((count 0))
    (loop for item across (axv:ax-set-items a)
          when (axv:ax-set-contains? b item)
            do (incf count))
    count))

(defun compute-op (op args)
  (case op
    (:and (axv:ax-bool-of (every #'axv:ax-bool-val args)))
    (:or (axv:ax-bool-of (not (null (some #'axv:ax-bool-val args)))))
    (:not (axv:ax-bool-of (not (axv:ax-bool-val (first args)))))
    (:implies (axv:ax-bool-of (or (not (axv:ax-bool-val (first args)))
                                  (axv:ax-bool-val (second args)))))
    (:= (axv:ax-bool-of (axv:ax-equal (first args) (second args))))
    (:not= (axv:ax-bool-of (not (axv:ax-equal (first args) (second args)))))
    (:< (axv:ax-bool-of (< (axv:ax-int-val (first args)) (axv:ax-int-val (second args)))))
    (:<= (axv:ax-bool-of (<= (axv:ax-int-val (first args)) (axv:ax-int-val (second args)))))
    (:> (axv:ax-bool-of (> (axv:ax-int-val (first args)) (axv:ax-int-val (second args)))))
    (:>= (axv:ax-bool-of (>= (axv:ax-int-val (first args)) (axv:ax-int-val (second args)))))
    ((:+ :- :*) (compute-arith op args))
    (:member (axv:ax-bool-of (axv:ax-set-contains? (first args) (second args))))
    (:subset? (axv:ax-bool-of (axv:ax-set-subset-p (first args) (second args))))
    (:majority (axv:ax-bool-of (> (* 2 (intersection-count (first args) (second args)))
                                  (axv:ax-count (first args)))))
    (:count (axv:make-ax-int (axv:ax-count (first args))))))

(defun declared-kw-domain-value-p (kw-domain-vals kw)
  (and (axv:ax-kw-p kw)
       (not (null (axv:ax-set-contains? kw-domain-vals kw)))))

;;; Returns (list result-type row-fn const-p const-val).
;;; Bare keywords normally reference declared columns. When inside := or :not=
;;; against a :kw expression, a keyword matching a declared :kw domain value
;;; is accepted as a literal so models can constrain finite :kw domains while
;;; still rejecting undeclared column names.
(defun compile-expression (columns kw-domain-vals form &key allow-domain-kw)
  (cond
    ((axv:ax-kw-p form)
     (cond
       ((axv:ax-map-contains? columns form)
        (list (axv:ax-map-get columns form)
              (lambda (row) (axv:ax-map-get row form))
              nil
              nil))
       ((and allow-domain-kw (declared-kw-domain-value-p kw-domain-vals form))
        (list :kw (constantly form) t form))
       (t
        (axv:invalid! "Unknown relation column"
                      (axv:ax-map-of "column" form)))))
    ((axv:ax-vec-p form)
     (let ((items (axv:ax-vec-items form)))
       (require! (plusp (length items)) "Unknown predicate, arity or type mismatch")
       (let ((op (op-kw->cl (svref items 0))))
         (require! (not (null op)) "Unknown predicate, arity or type mismatch")
         (let* ((eq-op-p (or (eq op :=) (eq op :not=)))
                (raw-args (loop for i from 1 below (length items)
                                collect (svref items i)))
                (children
                  (if (and eq-op-p (= 2 (length raw-args)))
                      (let* ((a (first raw-args))
                             (b (second raw-args))
                             (a-col-kw-p (and (axv:ax-kw-p a) (axv:ax-map-contains? columns a)))
                             (b-col-kw-p (and (axv:ax-kw-p b) (axv:ax-map-contains? columns b)))
                             (ca (if a-col-kw-p
                                     (compile-expression columns kw-domain-vals a)
                                     (when b-col-kw-p
                                       (compile-expression columns kw-domain-vals a
                                                           :allow-domain-kw (eq :kw (axv:ax-map-get columns b))))))
                             (cb (if b-col-kw-p
                                     (compile-expression columns kw-domain-vals b)
                                     (when a-col-kw-p
                                       (compile-expression columns kw-domain-vals b
                                                           :allow-domain-kw (eq :kw (axv:ax-map-get columns a)))))))
                        (list (or ca (compile-expression columns kw-domain-vals a))
                              (or cb (compile-expression columns kw-domain-vals b))))
                      (mapcar (lambda (arg)
                                (compile-expression columns kw-domain-vals arg))
                              raw-args)))
                (arg-types (mapcar #'first children))
                (arg-fns (mapcar #'second children))
                (all-const (every #'third children))
                (res-type (result-type-for-op op arg-types)))
           (require! (not (null res-type)) "Unknown predicate, arity or type mismatch")
           (if all-const
               (let ((val (compute-op op (mapcar #'fourth children))))
                 (list res-type (constantly val) t val))
               (list res-type
                     (lambda (row)
                       (compute-op op (mapcar (lambda (fn) (funcall fn row)) arg-fns)))
                     nil
                     nil))))))
    (t
     (list (value-type form) (constantly form) t form))))

(defun ax-distinct-p (items)
  (let ((seen (make-hash-table :test #'eql)))
    (dolist (x items t)
      (let* ((h (axv:ax-hash x))
             (bucket (gethash h seen)))
        (when (find x bucket :test #'axv:ax-equal)
          (return-from ax-distinct-p nil))
        (setf (gethash h seen) (cons x bucket))))))

(defun exact-keys-p (m expected-keys)
  (and (axv:ax-map-p m)
       (= (axv:ax-count m) (length expected-keys))
       (every (lambda (k) (axv:ax-map-contains-kw? m k)) expected-keys)))

(defun sort-ax-kws (kws)
  (sort (copy-list kws)
        (lambda (a b)
          (axc:utf16< (axc:encode-v1 a) (axc:encode-v1 b)))))

(defun infer-domain-type (items)
  (let ((ty (value-type (first items))))
    (dolist (item (rest items) ty)
      (let ((unified (value-types-unify ty (value-type item))))
        (require! (not (null unified)) "Expected distinct, homogeneous finite domain")
        (setf ty unified)))))

(defun compile-model (spec)
  "Validate and compile a canonical v1 relation-table model map.
   Signals axv:axiom-error (:invalid) on any schema, domain, bound, or typing error."
  (axv:check-strict-data! spec)
  (require! (exact-keys-p spec '("schema/version" "id" "domains" "observations" "invariants"))
            "Malformed relation model")
  (let ((version (axv:ax-map-get-kw spec "schema/version"))
        (id (axv:ax-map-get-kw spec "id"))
        (domains (axv:ax-map-get-kw spec "domains"))
        (observations (axv:ax-map-get-kw spec "observations"))
        (invariants (axv:ax-map-get-kw spec "invariants")))
    (require! (and (axv:ax-int-p version) (= 1 (axv:ax-int-val version))
                   (axv:id-val-p id)
                   (axv:ax-map-p domains) (plusp (axv:ax-count domains))
                   (axv:ax-map-p observations) (plusp (axv:ax-count observations))
                   (every #'axv:ax-kw-p (axv:ax-map-keys domains))
                   (every #'axv:ax-kw-p (axv:ax-map-keys observations))
                   (notany (lambda (k) (axv:ax-map-contains? observations k))
                           (axv:ax-map-keys domains))
                   (every (lambda (v) (not (null (type-kw->cl v))))
                          (axv:ax-map-vals observations))
                   (axv:ax-vec-p invariants) (plusp (axv:ax-count invariants)))
              "Malformed relation model")
    (let ((expected 1)
          (col-pairs nil)
          (domain-keys (sort-ax-kws (axv:ax-map-keys domains)))
          (domain-sets nil)
          (kw-domain-items nil))
      (dolist (k (sort-ax-kws (axv:ax-map-keys observations)))
        (push (cons k (type-kw->cl (axv:ax-map-get observations k))) col-pairs))
      (dolist (k domain-keys)
        (let ((xs (axv:ax-map-get domains k)))
          (require! (and (axv:ax-vec-p xs) (plusp (axv:ax-count xs)))
                    "Expected distinct, homogeneous finite domain")
          (let* ((items (coerce (axv:ax-vec-items xs) 'list))
                 (dom-type (infer-domain-type items)))
            (require! (ax-distinct-p items)
                      "Expected distinct, homogeneous finite domain")
            (let ((next-expected (* expected (length items))))
              (require! (<= next-expected +max-cases+)
                        "Relation case limit exceeded"
                        (axv:ax-map-of "expected" (axv:make-ax-int next-expected)
                                       "limit" (axv:make-ax-int +max-cases+)))
              (setf expected next-expected))
            (when (eq dom-type :kw)
              (setf kw-domain-items (nconc kw-domain-items (copy-list items))))
            (push (cons k dom-type) col-pairs)
            (push (cons k (axv:seq->ax-set items)) domain-sets))))
      (let* ((domain-sets (nreverse domain-sets))
             (sorted-col-pairs (sort col-pairs
                                     (lambda (a b)
                                       (axc:utf16< (axc:encode-v1 (car a))
                                                   (axc:encode-v1 (car b))))))
             (columns (axv:pairs->ax-map sorted-col-pairs))
             (kw-domain-vals (axv:seq->ax-set kw-domain-items))
             (checks
               (loop for rule across (axv:ax-vec-items invariants)
                     collect
                     (progn
                       (require! (exact-keys-p rule '("id" "assert")) "Malformed invariant")
                       (let ((rule-id (axv:ax-map-get-kw rule "id"))
                             (assert-form (axv:ax-map-get-kw rule "assert")))
                         (require! (axv:id-val-p rule-id) "Malformed invariant")
                         (let ((compiled (compile-expression columns kw-domain-vals assert-form)))
                           (require! (eq :bool (first compiled)) "Invariant must return a Boolean")
                           (cons rule-id (second compiled))))))))
        (require! (ax-distinct-p (mapcar #'car checks)) "Duplicate invariant ID")
        (%make-compiled-relation-model
         :id id
         :spec spec
         :model-digest (axc:digest spec)
         :expected expected
         :columns columns
         :column-entries sorted-col-pairs
         :domain-keys domain-keys
         :domain-sets domain-sets
         :checks checks)))))

(defun resolve-compiled-model (compiled-or-model)
  (cond
    ((compiled-relation-model-p compiled-or-model) compiled-or-model)
    ((axv:ax-map-p compiled-or-model) (compile-model compiled-or-model))
    (t (axv:invalid! "Expected compiled relation model or model map" nil))))

(defun check-relation (compiled-or-model rows)
  "Validate ROWS against COMPILED-OR-MODEL and evaluate invariants deterministically.
   Rejects count > expected, schema/type/domain errors, and duplicate domain tuples
   with axv:axiom-error (:invalid) before evaluating any invariant.
   Concrete :deny outranks :defer (:incomplete-coverage).
   :rows-digest is computed over canonically sorted rows so reports are permutation-invariant."
  (let ((compiled (resolve-compiled-model compiled-or-model)))
    (axv:check-strict-data! rows)
    (require! (axv:ax-vec-p rows) "Invalid observation rows: expected vector")
    (let* ((expected (compiled-relation-model-expected compiled))
           (observed (axv:ax-count rows)))
      (require! (<= observed expected)
                "Invalid observation count"
                (axv:ax-map-of "observed" (axv:make-ax-int observed)
                               "expected" (axv:make-ax-int expected)))
      (let ((row-vec (axv:ax-vec-items rows))
            (col-entries (compiled-relation-model-column-entries compiled))
            (expected-col-count (length (compiled-relation-model-column-entries compiled)))
            (domain-keys (compiled-relation-model-domain-keys compiled))
            (domain-sets (compiled-relation-model-domain-sets compiled))
            (checks (compiled-relation-model-checks compiled)))
        (loop for row across row-vec
              do (require! (and (axv:ax-map-p row)
                                (= (axv:ax-count row) expected-col-count))
                           "Observation outside model schema or domain")
                 (dolist (col-pair col-entries)
                   (let* ((col-k (car col-pair))
                          (expected-type (cdr col-pair)))
                     (require! (axv:ax-map-contains? row col-k)
                               "Observation outside model schema or domain"
                               (axv:ax-map-of "column" col-k))
                     (require! (type-compatible-p
                                expected-type
                                (value-type (axv:ax-map-get row col-k)))
                               "Observation outside model schema or domain"
                               (axv:ax-map-of "column" col-k))))
                 (dolist (dom-pair domain-sets)
                   (let ((dom-k (car dom-pair))
                         (dom-set (cdr dom-pair)))
                     (require! (axv:ax-set-contains? dom-set (axv:ax-map-get row dom-k))
                               "Observation outside model schema or domain"
                               (axv:ax-map-of "column" dom-k)))))
        (let* ((keyed (sort (loop for row across row-vec
                                  collect (cons (axc:encode-v1 (axv:ax-map-select-keys row domain-keys))
                                                row))
                            #'axc:utf16<
                            :key #'car)))
          (loop for (a b) on keyed
                while b
                do (when (string= (car a) (car b))
                     (axv:invalid! "Duplicate observation tuple"
                                   (axv:ax-map-of "reason" (axv:kw "duplicate-tuple")))))
          (let* ((sorted-rows (mapcar #'cdr keyed))
                 (bad (block find-bad
                        (dolist (row sorted-rows)
                          (dolist (chk checks)
                            (unless (axv:ax-bool-val (funcall (cdr chk) row))
                              (return-from find-bad (cons (car chk) row)))))
                        nil))
                 (result (cond
                           (bad (axv:kw "deny"))
                           ((< observed expected) (axv:kw "defer"))
                           (t (axv:kw "allow"))))
                 (out (axv:ax-map-of
                       "mode" (axv:kw "bounded-observation")
                       "model" (compiled-relation-model-id compiled)
                       "model-digest" (axv:make-ax-str (compiled-relation-model-model-digest compiled))
                       "rows-digest" (axv:make-ax-str (axc:digest (axv:seq->ax-vec sorted-rows)))
                       "expected" (axv:make-ax-int expected)
                       "observed" (axv:make-ax-int observed)
                       "result" result
                       "rules" (axv:seq->ax-vec (mapcar #'car checks)))))
            (when bad
              (setf out (axv:ax-map-assoc-kw
                         out "counterexample"
                         (axv:ax-map-of "rule" (car bad) "witness" (cdr bad)))))
            (when (axv:kw-is result nil "defer")
              (setf out (axv:ax-map-assoc-kw out "reason" (axv:kw "incomplete-coverage"))))
            out))))))

(defun check (model rows)
  "Compile MODEL and evaluate ROWS against it."
  (check-relation (compile-model model) rows))
