;;;; Pure-CL SMT-LIB2 compiler, DAG-shared emitter, bounded S-expression
;;;; response/model parser, authoritative S1 decision table, offline S6(b)
;;;; evidence verifier, and suite evaluator (axiom.smt).
;;;; Strictly pure :cl: zero I/O, zero subprocesses, zero symbol creation.

(in-package #:axiom.smt)

;;; ------------------------------------------------------------------
;;; Authoritative caps (spec 0012 design §3)

(defconstant +max-ast-nodes+ 65536)
(defconstant +max-ast-depth+ 512)
(defconstant +max-bigint-digits+ 4096)
(defconstant +max-pow2-exp+ 1024)
(defconstant +max-script-bytes+ 4194304)
(defconstant +max-bitvec-width+ 256)
(defconstant +max-sexpr-depth+ 128)
(defconstant +max-sexpr-nodes+ 65536)
(defconstant +max-sexpr-bytes+ 4194304)

;;; ------------------------------------------------------------------
;;; Identifier, version, digest, and keyword helpers

(defun ascii-alpha-p (ch)
  (let ((c (char-code ch)))
    (or (<= 65 c 90) (<= 97 c 122))))

(defun ascii-digit-p (ch)
  (<= 48 (char-code ch) 57))

(defun ascii-alnum-p (ch)
  (or (ascii-alpha-p ch) (ascii-digit-p ch)))

(defun smt-ident-str-p (s)
  (and (stringp s)
       (<= 1 (length s) 128)
       (let ((c0 (char s 0)))
         (or (ascii-alnum-p c0) (char= c0 #\_)))
       (loop for i from 1 below (length s)
             for ch = (char s i)
             always (or (ascii-alnum-p ch)
                        (member ch '(#\. #\_ #\/ #\-) :test #'char=)))))

(defun valid-ident-name! (x context)
  (let ((s (cond
             ((axv:ax-kw-p x) (axv:kw-full-name x))
             ((stringp x) x)
             ((axv:ax-str-p x) (axv:ax-str-val x))
             (t nil))))
    (unless (smt-ident-str-p s)
      (axv:invalid! (format nil "Invalid SMT identifier in ~A" context)
                    (axv:ax-map-of "reason" (axv:kw "invalid-identifier")
                                   "context" (axv:make-ax-str context))))
    s))

(defun mangle-ident-core (name)
  (with-output-to-string (out)
    (loop for ch across name
          do (cond
               ((ascii-alnum-p ch) (write-char ch out))
               ((char= ch #\_) (write-string "__" out))
               ((char= ch #\.) (write-string "_d" out))
               ((char= ch #\-) (write-string "_m" out))
               ((char= ch #\/) (write-string "_s" out))
               (t (axv:invalid! "Unsafe character in SMT identifier"
                                (axv:ax-map-of "reason" (axv:kw "invalid-identifier"))))))))

(defun mangle-global (name)
  (concatenate 'string "v_" (mangle-ident-core name)))

(defun mangle-def (name)
  (concatenate 'string "f_" (mangle-ident-core name)))

(defun mangle-binder (counter name)
  (format nil "b_~D_~A" counter (mangle-ident-core name)))

(defun z3-version-str-p (s)
  (and (stringp s)
       (<= 5 (length s) 64)
       (let ((parts (axv:str-split s #\.)))
         (and (<= 3 (length parts) 4)
              (every (lambda (p)
                       (and (plusp (length p))
                            (every #'ascii-digit-p p)))
                     parts)))))

(defun normalize-opt-z3-version (v)
  (cond
    ((or (null v) (axv:ax-nil-p v)) nil)
    ((stringp v)
     (unless (z3-version-str-p v)
       (axv:invalid! "Malformed z3-version pin (expected X.Y.Z)"
                     (axv:ax-map-of "reason" (axv:kw "invalid-z3-version"))))
     v)
    ((axv:ax-str-p v)
     (normalize-opt-z3-version (axv:ax-str-val v)))
    (t (axv:invalid! "z3-version must be a string or nil"
                     (axv:ax-map-of "reason" (axv:kw "invalid-z3-version"))))))

(defun normalize-opt-timeout-ms (v)
  (cond
    ((or (null v) (axv:ax-nil-p v)) nil)
    ((and (integerp v) (plusp v) (axv:int64-p v)) v)
    ((and (axv:ax-int-p v) (plusp (axv:ax-int-val v))) (axv:ax-int-val v))
    (t (axv:invalid! "timeout-ms must be a positive int64 or nil"
                     (axv:ax-map-of "reason" (axv:kw "invalid-timeout"))))))

(defun normalize-kw-name (v context)
  (cond
    ((symbolp v)
     (unless (null v) (string-downcase (symbol-name v))))
    ((axv:ax-kw-p v) (axv:kw-full-name v))
    ((stringp v) (and (plusp (length v)) v))
    ((axv:ax-str-p v)
     (let ((s (axv:ax-str-val v)))
       (and (plusp (length s)) s)))
    (t (axv:invalid! (format nil "Expected keyword in ~A" context)
                     (axv:ax-map-of "reason" (axv:kw "invalid-keyword"))))))

(defun kw-name-of-maybe (v)
  (cond
    ((or (null v) (axv:ax-nil-p v)) nil)
    ((symbolp v) (string-downcase (symbol-name v)))
    ((axv:ax-kw-p v) (axv:kw-full-name v))
    ((stringp v) v)
    ((axv:ax-str-p v) (axv:ax-str-val v))
    (t nil)))

(defun opt-str-val (v)
  (cond
    ((or (null v) (axv:ax-nil-p v)) nil)
    ((stringp v) v)
    ((axv:ax-str-p v) (axv:ax-str-val v))
    (t nil)))

(defun opt-ax-str (v)
  (let ((s (opt-str-val v)))
    (if s (axv:make-ax-str s) axv:+nil+)))

(defun sha256-text (text)
  (axc:sha256-bytes (axc:utf8-encode text)))

(defun parse-bigint-str (s)
  (unless (and (stringp s) (plusp (length s)))
    (axv:invalid! "bigint literal must be a non-empty decimal string"
                  (axv:ax-map-of "reason" (axv:kw "invalid-bigint"))))
  (let* ((neg (char= (char s 0) #\-))
         (start (if neg 1 0))
         (digits (subseq s start))
         (dlen (length digits)))
    (when (or (zerop dlen) (> dlen +max-bigint-digits+))
      (axv:invalid! "bigint digit count outside 1..4096"
                    (axv:ax-map-of "reason" (axv:kw "bigint-limit-exceeded"))))
    (unless (every #'ascii-digit-p digits)
      (axv:invalid! "bigint literal contains non-digit characters"
                    (axv:ax-map-of "reason" (axv:kw "invalid-bigint"))))
    (parse-integer s)))

(defun integer-to-ax-repr (n)
  (if (axv:int64-p n)
      (axv:make-ax-int n)
      (axv:ax-vec-of (axv:kw "bigint") (axv:make-ax-str (format nil "~D" n)))))

(defun decimal-digits-p (s)
  (and (stringp s) (plusp (length s)) (every #'ascii-digit-p s)))

(defun hex-digits-p (s)
  (and (stringp s) (plusp (length s)) (every #'axv:hex-digit-value s)))

(defun bin-digits-p (s)
  (and (stringp s)
       (plusp (length s))
       (every (lambda (ch) (or (char= ch #\0) (char= ch #\1))) s)))

(defun normalize-blob-digests (blob-digests)
  (cond
    ((or (null blob-digests) (axv:ax-nil-p blob-digests))
     (axv:pairs->ax-map nil))
    ((axv:ax-map-p blob-digests)
     (let ((pairs nil))
       (loop for (k . v) across (axv:ax-map-entries blob-digests)
             for ks = (cond
                        ((axv:ax-str-p k) (axv:ax-str-val k))
                        ((axv:ax-kw-p k) (axv:kw-full-name k))
                        (t (axv:invalid! "blob-digests key must be string or keyword"
                                         (axv:ax-map-of "reason" (axv:kw "invalid-blob-digest")))))
             for vs = (cond
                        ((axv:ax-str-p v) (axv:ax-str-val v))
                        ((stringp v) v)
                        (t nil))
             do (unless (and (plusp (length ks)) (axv:digest-str-p vs))
                  (axv:invalid! "Invalid blob digest entry"
                                (axv:ax-map-of "reason" (axv:kw "invalid-blob-digest"))))
                (push (cons (axv:make-ax-str ks) (axv:make-ax-str vs)) pairs))
       (axv:pairs->ax-map (sort pairs #'axc:utf16< :key (lambda (p) (axv:ax-str-val (car p))))
                          :reject-duplicates t)))
    (t (axv:invalid! "blob-digests must be a map or nil"
                     (axv:ax-map-of "reason" (axv:kw "invalid-blob-digest"))))))

;;; ------------------------------------------------------------------
;;; Sorts

(defun parse-sort (v)
  (cond
    ((axv:kw-is v nil "int") :int)
    ((axv:kw-is v nil "real") :real)
    ((axv:kw-is v nil "bool") :bool)
    ((and (axv:ax-vec-p v)
          (= (length (axv:ax-vec-items v)) 2)
          (axv:kw-is (svref (axv:ax-vec-items v) 0) nil "bitvec")
          (axv:ax-int-p (svref (axv:ax-vec-items v) 1)))
     (let ((w (axv:ax-int-val (svref (axv:ax-vec-items v) 1))))
       (unless (<= 1 w +max-bitvec-width+)
         (axv:invalid! "bitvec width must be in 1..256"
                       (axv:ax-map-of "reason" (axv:kw "invalid-bitvec-width"))))
       (cons :bitvec w)))
    (t (axv:invalid! "Unsupported SMT sort"
                     (axv:ax-map-of "reason" (axv:kw "unsupported-sort"))))))

(defun sort-equal (a b)
  (equal a b))

(defun bitvec-sort-p (s)
  (and (consp s) (eq (car s) :bitvec)))

(defun bitvec-width (s)
  (cdr s))

(defun sort->ax (s)
  (cond
    ((eq s :int) (axv:kw "int"))
    ((eq s :real) (axv:kw "real"))
    ((eq s :bool) (axv:kw "bool"))
    ((bitvec-sort-p s) (axv:ax-vec-of (axv:kw "bitvec") (axv:make-ax-int (bitvec-width s))))
    (t (axv:invalid! "Invalid SMT sort" nil))))

(defun sort->smtlib (s)
  (cond
    ((eq s :int) "Int")
    ((eq s :real) "Real")
    ((eq s :bool) "Bool")
    ((bitvec-sort-p s) (format nil "(_ BitVec ~D)" (bitvec-width s)))
    (t (axv:invalid! "Invalid SMT sort" nil))))

(defun sort-name (s)
  (cond
    ((eq s :int) "int")
    ((eq s :real) "real")
    ((eq s :bool) "bool")
    ((bitvec-sort-p s) (format nil "bitvec[~D]" (bitvec-width s)))
    (t "unknown")))

(defun require-sort (actual expected op-name)
  (unless (sort-equal actual expected)
    (axv:invalid! (format nil "Sort mismatch in ~A: expected ~A, got ~A"
                          op-name (sort-name expected) (sort-name actual))
                  (axv:ax-map-of "reason" (axv:kw "sort-mismatch")
                                 "op" (axv:make-ax-str op-name)))))

(defun require-same-sort (a b op-name)
  (unless (sort-equal a b)
    (axv:invalid! (format nil "Mixed sorts in ~A: ~A vs ~A (implicit coercion forbidden)"
                          op-name (sort-name a) (sort-name b))
                  (axv:ax-map-of "reason" (axv:kw "sort-mismatch")
                                 "op" (axv:make-ax-str op-name)))))

;;; ------------------------------------------------------------------
;;; Built-in operator set & typed IR representation

(defparameter +builtin-ops+
  '("pow2" "bigint" "rat" "bv"
    "and" "or" "not" "implies" "iff" "xor" "=" "not=" "distinct" "ite" "let"
    "+" "-" "*" "div" "mod" "abs" "/" "<" "<=" ">" ">="
    "to_real" "to_int" "is_int"
    "bvnot" "bvneg"
    "bvadd" "bvsub" "bvmul" "bvudiv" "bvurem" "bvsdiv" "bvsrem"
    "bvshl" "bvlshr" "bvashr" "bvand" "bvor" "bvxor"
    "bvult" "bvule" "bvugt" "bvuge" "bvslt" "bvsle" "bvsgt" "bvsge"
    "extract" "concat" "zero_extend" "sign_extend" "bv2nat" "int2bv"
    "count-true" "at-least" "majority"
    "forall" "exists"))

(defstruct (ir-node (:constructor %make-ir-node))
  (kind nil :read-only t)
  (sort nil :read-only t)
  (data nil :read-only t)
  (children nil :read-only t)
  (free-mask 0 :type integer :read-only t)
  (key "" :type simple-string :read-only t)
  (size 1 :type fixnum :read-only t)
  (shareable nil :type boolean :read-only t))

(defun make-ir-atom (kind sort data key &optional (free-mask 0))
  (%make-ir-node :kind kind :sort sort :data data :children nil
                 :free-mask free-mask :key key :size 1 :shareable nil))

(defun make-ir-app (kind sort data children &key (free-mask-override nil) (shareable t) key-prefix)
  (let ((mask (or free-mask-override
                  (let ((m 0))
                    (dolist (c children m)
                      (setf m (logior m (ir-node-free-mask c)))))))
        (sz (1+ (loop for c in children sum (ir-node-size c))))
        (key (with-output-to-string (out)
               (write-char #\( out)
               (write-string (or key-prefix (string-downcase (symbol-name kind))) out)
               (when data
                 (format out ":~S" data))
               (dolist (c children)
                 (write-char #\Space out)
                 (write-string (ir-node-key c) out))
               (write-char #\) out))))
    (%make-ir-node :kind kind :sort sort :data data :children children
                   :free-mask mask :key key :size sz :shareable shareable)))

(defstruct (compile-ctx (:constructor %make-compile-ctx))
  (node-count 0 :type fixnum)
  (binder-counter 0 :type fixnum)
  (defs nil)) ; alist: (name-str . (:mangled str :params (sort...) :return sort :ir ir-node))

(defun tick-node! (ctx)
  (incf (compile-ctx-node-count ctx))
  (when (> (compile-ctx-node-count ctx) +max-ast-nodes+)
    (axv:invalid! "AST node limit exceeded (max 65536)"
                  (axv:ax-map-of "reason" (axv:kw "ast-node-limit")))))

(defun fresh-binder! (ctx name)
  (incf (compile-ctx-binder-counter ctx))
  (mangle-binder (compile-ctx-binder-counter ctx) name))

(defun eval-const-int-arg (v context)
  (cond
    ((axv:ax-int-p v) (axv:ax-int-val v))
    ((and (axv:ax-vec-p v) (>= (length (axv:ax-vec-items v)) 1)
          (axv:kw-is (svref (axv:ax-vec-items v) 0) nil "pow2"))
     (let ((items (axv:ax-vec-items v)))
       (unless (and (= (length items) 2) (axv:ax-int-p (svref items 1)))
         (axv:invalid! (format nil "pow2 in ~A expects integer exponent" context)
                       (axv:ax-map-of "reason" (axv:kw "invalid-pow2"))))
       (let ((k (axv:ax-int-val (svref items 1))))
         (unless (<= 0 k +max-pow2-exp+)
           (axv:invalid! "pow2 exponent must be in 0..1024"
                         (axv:ax-map-of "reason" (axv:kw "pow2-limit-exceeded"))))
         (expt 2 k))))
    ((and (axv:ax-vec-p v) (>= (length (axv:ax-vec-items v)) 1)
          (axv:kw-is (svref (axv:ax-vec-items v) 0) nil "bigint"))
     (let ((items (axv:ax-vec-items v)))
       (unless (and (= (length items) 2) (axv:ax-str-p (svref items 1)))
         (axv:invalid! (format nil "bigint in ~A expects decimal string" context)
                       (axv:ax-map-of "reason" (axv:kw "invalid-bigint"))))
       (parse-bigint-str (axv:ax-str-val (svref items 1)))))
    (t (axv:invalid! (format nil "Expected exact integer literal in ~A" context)
                     (axv:ax-map-of "reason" (axv:kw "invalid-literal"))))))

(defun lookup-var (env name)
  (assoc name env :test #'string=))

(defun parse-binder-list (vec context allow-empty)
  (unless (axv:ax-vec-p vec)
    (axv:invalid! (format nil "~A bindings must be a vector" context)
                  (axv:ax-map-of "reason" (axv:kw "invalid-bindings"))))
  (let ((items (axv:ax-vec-items vec)))
    (when (and (not allow-empty) (zerop (length items)))
      (axv:invalid! (format nil "~A bindings must be non-empty" context)
                    (axv:ax-map-of "reason" (axv:kw "invalid-bindings"))))
    items))

(defun check-exact-arity! (op-name args expected)
  (unless (= (length args) expected)
    (axv:invalid! (format nil "~A expects exactly ~D argument(s), got ~D"
                          op-name expected (length args))
                  (axv:ax-map-of "reason" (axv:kw "arity-mismatch")
                                 "op" (axv:make-ax-str op-name)))))

(defun check-min-arity! (op-name args min-n)
  (unless (>= (length args) min-n)
    (axv:invalid! (format nil "~A expects at least ~D argument(s), got ~D"
                          op-name min-n (length args))
                  (axv:ax-map-of "reason" (axv:kw "arity-mismatch")
                                 "op" (axv:make-ax-str op-name)))))

(defun require-int-literal-arg (v op-name)
  (unless (axv:ax-int-p v)
    (axv:invalid! (format nil "~A expects integer literal argument" op-name)
                  (axv:ax-map-of "reason" (axv:kw "invalid-literal")
                                 "op" (axv:make-ax-str op-name))))
  (axv:ax-int-val v))

(defun make-count-true-ir (bool-irs)
  (if (null bool-irs)
      (make-ir-atom :int-lit :int 0 "0")
      (let* ((zero (make-ir-atom :int-lit :int 0 "0"))
             (one (make-ir-atom :int-lit :int 1 "1"))
             (terms (mapcar (lambda (b)
                              (make-ir-app :ite :int nil (list b one zero) :key-prefix "ite"))
                            bool-irs)))
        (if (= (length terms) 1)
            (first terms)
            (make-ir-app :+ :int nil terms :key-prefix "+")))))

(defun compile-expr (ctx env expr depth)
  (when (> depth +max-ast-depth+)
    (axv:invalid! "AST nesting depth exceeded"
                  (axv:ax-map-of "reason" (axv:kw "ast-depth-limit"))))
  (tick-node! ctx)
  (cond
    ((axv:ax-bool-p expr)
     (let ((b (axv:ax-bool-val expr)))
       (make-ir-atom :bool-lit :bool b (if b "true" "false"))))
    ((axv:ax-int-p expr)
     (let ((n (axv:ax-int-val expr)))
       (make-ir-atom :int-lit :int n (format nil "i:~D" n))))
    ((axv:ax-kw-p expr)
     (let* ((name (valid-ident-name! expr "variable reference"))
            (entry (lookup-var env name)))
       (unless entry
         (axv:invalid! (format nil "Unbound SMT variable: ~A" name)
                       (axv:ax-map-of "reason" (axv:kw "unbound-variable")
                                      "var" (axv:make-ax-str name))))
       (let ((mangled (second entry))
             (sort (third entry))
             (bdepth (fourth entry)))
         (make-ir-atom :var sort mangled (concatenate 'string "v:" mangled)
                       (if (zerop bdepth) 0 (ash 1 bdepth))))))
    ((axv:ax-vec-p expr)
     (let* ((items (axv:ax-vec-items expr))
            (len (length items)))
       (when (zerop len)
         (axv:invalid! "Empty expression vector"
                       (axv:ax-map-of "reason" (axv:kw "invalid-expression"))))
       (let ((head (svref items 0)))
         (unless (and (axv:ax-kw-p head) (null (axv:ax-kw-ns head)))
           (axv:invalid! "Compound expression operator must be an unqualified keyword"
                         (axv:ax-map-of "reason" (axv:kw "invalid-operator"))))
         (let ((op (axv:ax-kw-name head))
               (args (loop for i from 1 below len collect (svref items i))))
           (compile-app ctx env op args (1+ depth))))))
    (t (axv:invalid! "Unsupported expression form in SMT AST"
                     (axv:ax-map-of "reason" (axv:kw "invalid-expression"))))))

(defun compile-app (ctx env op args depth)
  (cond
    ;; --- Constructors ---
    ((string= op "pow2")
     (check-exact-arity! op args 1)
     (let ((k (require-int-literal-arg (first args) op)))
       (unless (<= 0 k +max-pow2-exp+)
         (axv:invalid! "pow2 exponent must be in 0..1024"
                       (axv:ax-map-of "reason" (axv:kw "pow2-limit-exceeded"))))
       (let ((val (expt 2 k)))
         (make-ir-atom :int-lit :int val (format nil "i:~D" val)))))
    ((string= op "bigint")
     (check-exact-arity! op args 1)
     (unless (axv:ax-str-p (first args))
       (axv:invalid! "bigint expects decimal string argument"
                     (axv:ax-map-of "reason" (axv:kw "invalid-bigint"))))
     (let ((val (parse-bigint-str (axv:ax-str-val (first args)))))
       (make-ir-atom :int-lit :int val (format nil "i:~D" val))))
    ((string= op "rat")
     (check-exact-arity! op args 2)
     (let ((num (eval-const-int-arg (first args) "rat numerator"))
           (den (eval-const-int-arg (second args) "rat denominator")))
       (unless (plusp den)
         (axv:invalid! "rat denominator must be strictly positive"
                       (axv:ax-map-of "reason" (axv:kw "invalid-rational"))))
       (make-ir-atom :rat-lit :real (cons num den) (format nil "r:~D/~D" num den))))
    ((string= op "bv")
     (check-exact-arity! op args 2)
     (let ((val (eval-const-int-arg (first args) "bv value"))
           (width (require-int-literal-arg (second args) op)))
       (unless (<= 1 width +max-bitvec-width+)
         (axv:invalid! "bv width must be in 1..256"
                       (axv:ax-map-of "reason" (axv:kw "invalid-bitvec-width"))))
       (unless (and (>= val 0) (< val (expt 2 width)))
         (axv:invalid! "bv literal value outside 0..(2^width - 1)"
                       (axv:ax-map-of "reason" (axv:kw "invalid-bitvec-literal"))))
       (make-ir-atom :bv-lit (cons :bitvec width) (cons val width)
                     (format nil "bv:~D:~D" width val))))

    ;; --- Boolean / Core ---
    ((or (string= op "and") (string= op "or"))
     (check-min-arity! op args 1)
     (let ((irs (mapcar (lambda (a) (compile-expr ctx env a depth)) args)))
       (dolist (ir irs) (require-sort (ir-node-sort ir) :bool op))
       (if (= (length irs) 1)
           (first irs)
           (make-ir-app (if (string= op "and") :and :or) :bool nil irs :key-prefix op))))
    ((string= op "not")
     (check-exact-arity! op args 1)
     (let ((ir (compile-expr ctx env (first args) depth)))
       (require-sort (ir-node-sort ir) :bool op)
       (make-ir-app :not :bool nil (list ir) :key-prefix "not")))
    ((or (string= op "implies") (string= op "iff"))
     (check-exact-arity! op args 2)
     (let ((a (compile-expr ctx env (first args) depth))
           (b (compile-expr ctx env (second args) depth)))
       (require-sort (ir-node-sort a) :bool op)
       (require-sort (ir-node-sort b) :bool op)
       (make-ir-app (if (string= op "implies") :implies :iff)
                    :bool nil (list a b) :key-prefix op)))
    ((string= op "xor")
     (check-min-arity! op args 2)
     (let ((irs (mapcar (lambda (a) (compile-expr ctx env a depth)) args)))
       (dolist (ir irs) (require-sort (ir-node-sort ir) :bool op))
       (reduce (lambda (acc x) (make-ir-app :xor :bool nil (list acc x) :key-prefix "xor")) irs)))
    ((or (string= op "=") (string= op "not=") (string= op "distinct"))
     (check-min-arity! op args 2)
     (let* ((irs (mapcar (lambda (a) (compile-expr ctx env a depth)) args))
            (s0 (ir-node-sort (first irs))))
       (dolist (ir (rest irs))
         (require-same-sort s0 (ir-node-sort ir) op))
       (make-ir-app (if (string= op "=") := :distinct)
                    :bool nil irs
                    :key-prefix (if (string= op "=") "=" "distinct"))))
    ((string= op "ite")
     (check-exact-arity! op args 3)
     (let ((c (compile-expr ctx env (first args) depth))
           (tr (compile-expr ctx env (second args) depth))
           (fa (compile-expr ctx env (third args) depth)))
       (require-sort (ir-node-sort c) :bool op)
       (require-same-sort (ir-node-sort tr) (ir-node-sort fa) op)
       (make-ir-app :ite (ir-node-sort tr) nil (list c tr fa) :key-prefix "ite")))

    ;; --- Lexical parallel let (matches SMT-LIB2 let) ---
    ((string= op "let")
     (check-exact-arity! op args 2)
     (let ((bind-items (parse-binder-list (first args) "let" t))
           (seen nil)
           (compiled-bindings nil)
           (new-env env))
       (loop for pair across bind-items
             do (unless (and (axv:ax-vec-p pair) (= (length (axv:ax-vec-items pair)) 2))
                  (axv:invalid! "let binding must be [var expr]"
                                (axv:ax-map-of "reason" (axv:kw "invalid-bindings"))))
                (let* ((bname (valid-ident-name! (svref (axv:ax-vec-items pair) 0) "let binding"))
                       (bexpr (svref (axv:ax-vec-items pair) 1)))
                  (when (member bname seen :test #'string=)
                    (axv:invalid! (format nil "Duplicate variable ~A in let bindings" bname)
                                  (axv:ax-map-of "reason" (axv:kw "duplicate-binding"))))
                  (push bname seen)
                  ;; Evaluate RHS in outer env (parallel SMT-LIB2 let)
                  (let* ((rhs (compile-expr ctx env bexpr depth))
                         (mangled (fresh-binder! ctx bname)))
                    (push (list mangled (ir-node-sort rhs) rhs) compiled-bindings)
                    (push (list bname mangled (ir-node-sort rhs) depth) new-env))))
       (setf compiled-bindings (nreverse compiled-bindings))
       (let ((body (compile-expr ctx new-env (second args) depth)))
         (if (null compiled-bindings)
             body
             (let* ((rhs-nodes (mapcar #'third compiled-bindings))
                    (b-meta (mapcar (lambda (cb) (cons (first cb) (second cb))) compiled-bindings))
                    (rhs-mask (let ((m 0))
                                (dolist (r rhs-nodes m)
                                  (setf m (logior m (ir-node-free-mask r))))))
                    (body-mask (logandc2 (ir-node-free-mask body) (ash 1 depth))))
               (make-ir-app :let (ir-node-sort body) b-meta (cons body rhs-nodes)
                            :free-mask-override (logior rhs-mask body-mask)
                            :shareable nil
                            :key-prefix "let"))))))

    ;; --- Quantifiers (unbounded first-order) ---
    ((or (string= op "forall") (string= op "exists"))
     (check-exact-arity! op args 2)
     (let ((bind-items (parse-binder-list (first args) op nil))
           (seen nil)
           (qvars nil)
           (new-env env))
       (loop for pair across bind-items
             do (unless (and (axv:ax-vec-p pair) (= (length (axv:ax-vec-items pair)) 2))
                  (axv:invalid! (format nil "~A binding must be [var sort]" op)
                                (axv:ax-map-of "reason" (axv:kw "invalid-bindings"))))
                (let* ((bname (valid-ident-name! (svref (axv:ax-vec-items pair) 0) op))
                       (bsort (parse-sort (svref (axv:ax-vec-items pair) 1))))
                  (when (member bname seen :test #'string=)
                    (axv:invalid! (format nil "Duplicate variable ~A in ~A bindings" bname op)
                                  (axv:ax-map-of "reason" (axv:kw "duplicate-binding"))))
                  (push bname seen)
                  (let ((mangled (fresh-binder! ctx bname)))
                    (push (cons mangled bsort) qvars)
                    (push (list bname mangled bsort depth) new-env))))
       (setf qvars (nreverse qvars))
       (let ((body (compile-expr ctx new-env (second args) depth)))
         (require-sort (ir-node-sort body) :bool op)
         (make-ir-app (if (string= op "forall") :forall :exists)
                      :bool qvars (list body)
                      :free-mask-override (logandc2 (ir-node-free-mask body) (ash 1 depth))
                      :shareable nil
                      :key-prefix op))))

    ;; --- Int / Real arithmetic (NO implicit coercion) ---
    ((or (string= op "+") (string= op "-") (string= op "*"))
     (check-min-arity! op args 1)
     (let* ((irs (mapcar (lambda (a) (compile-expr ctx env a depth)) args))
            (s0 (ir-node-sort (first irs))))
       (unless (or (eq s0 :int) (eq s0 :real))
         (axv:invalid! (format nil "~A expects :int or :real, got ~A" op (sort-name s0))
                       (axv:ax-map-of "reason" (axv:kw "sort-mismatch")
                                      "op" (axv:make-ax-str op))))
       (dolist (ir (rest irs))
         (require-same-sort s0 (ir-node-sort ir) op))
       (if (and (= (length irs) 1) (not (string= op "-")))
           (first irs)
           (make-ir-app (cond ((string= op "+") :+) ((string= op "-") :-) (t :*))
                        s0 nil irs :key-prefix op))))
    ((or (string= op "div") (string= op "mod"))
     (check-exact-arity! op args 2)
     (let ((a (compile-expr ctx env (first args) depth))
           (b (compile-expr ctx env (second args) depth)))
       (require-sort (ir-node-sort a) :int op)
       (require-sort (ir-node-sort b) :int op)
       (make-ir-app (if (string= op "div") :div :mod) :int nil (list a b) :key-prefix op)))
    ((string= op "abs")
     (check-exact-arity! op args 1)
     (let ((a (compile-expr ctx env (first args) depth)))
       (require-sort (ir-node-sort a) :int op)
       (make-ir-app :abs :int nil (list a) :key-prefix "abs")))
    ((string= op "/")
     (check-min-arity! op args 2)
     (let ((irs (mapcar (lambda (a) (compile-expr ctx env a depth)) args)))
       (dolist (ir irs) (require-sort (ir-node-sort ir) :real op))
       (make-ir-app :/ :real nil irs :key-prefix "/")))
    ((or (string= op "<") (string= op "<=") (string= op ">") (string= op ">="))
     (check-min-arity! op args 2)
     (let* ((irs (mapcar (lambda (a) (compile-expr ctx env a depth)) args))
            (s0 (ir-node-sort (first irs))))
       (unless (or (eq s0 :int) (eq s0 :real))
         (axv:invalid! (format nil "~A expects :int or :real, got ~A" op (sort-name s0))
                       (axv:ax-map-of "reason" (axv:kw "sort-mismatch")
                                      "op" (axv:make-ax-str op))))
       (dolist (ir (rest irs))
         (require-same-sort s0 (ir-node-sort ir) op))
       (make-ir-app (cond ((string= op "<") :<) ((string= op "<=") :<=)
                          ((string= op ">") :>) (t :>=))
                    :bool nil irs :key-prefix op)))

    ;; --- Explicit Int <-> Real conversions ---
    ((string= op "to_real")
     (check-exact-arity! op args 1)
     (let ((a (compile-expr ctx env (first args) depth)))
       (require-sort (ir-node-sort a) :int op)
       (make-ir-app :to_real :real nil (list a) :key-prefix "to_real")))
    ((string= op "to_int")
     (check-exact-arity! op args 1)
     (let ((a (compile-expr ctx env (first args) depth)))
       (require-sort (ir-node-sort a) :real op)
       (make-ir-app :to_int :int nil (list a) :key-prefix "to_int")))
    ((string= op "is_int")
     (check-exact-arity! op args 1)
     (let ((a (compile-expr ctx env (first args) depth)))
       (require-sort (ir-node-sort a) :real op)
       (make-ir-app :is_int :bool nil (list a) :key-prefix "is_int")))

    ;; --- Bitvector ops ---
    ((or (string= op "bvnot") (string= op "bvneg"))
     (check-exact-arity! op args 1)
     (let ((a (compile-expr ctx env (first args) depth)))
       (unless (bitvec-sort-p (ir-node-sort a))
         (axv:invalid! (format nil "~A expects bitvec sort" op)
                       (axv:ax-map-of "reason" (axv:kw "sort-mismatch")
                                      "op" (axv:make-ax-str op))))
       (make-ir-app (if (string= op "bvnot") :bvnot :bvneg)
                    (ir-node-sort a) nil (list a) :key-prefix op)))
    ((member op '("bvadd" "bvmul" "bvand" "bvor" "bvxor") :test #'string=)
     (check-min-arity! op args 2)
     (let* ((irs (mapcar (lambda (a) (compile-expr ctx env a depth)) args))
            (s0 (ir-node-sort (first irs))))
       (unless (bitvec-sort-p s0)
         (axv:invalid! (format nil "~A expects bitvec sort" op)
                       (axv:ax-map-of "reason" (axv:kw "sort-mismatch")
                                      "op" (axv:make-ax-str op))))
       (dolist (ir (rest irs)) (require-same-sort s0 (ir-node-sort ir) op))
       (reduce (lambda (acc x) (make-ir-app :bv-bin s0 op (list acc x) :key-prefix op)) irs)))
    ((member op '("bvsub" "bvudiv" "bvurem" "bvsdiv" "bvsrem" "bvshl" "bvlshr" "bvashr") :test #'string=)
     (check-exact-arity! op args 2)
     (let* ((a (compile-expr ctx env (first args) depth))
            (b (compile-expr ctx env (second args) depth))
            (s0 (ir-node-sort a)))
       (unless (bitvec-sort-p s0)
         (axv:invalid! (format nil "~A expects bitvec sort" op)
                       (axv:ax-map-of "reason" (axv:kw "sort-mismatch")
                                      "op" (axv:make-ax-str op))))
       (require-same-sort s0 (ir-node-sort b) op)
       (make-ir-app :bv-bin s0 op (list a b) :key-prefix op)))
    ((member op '("bvult" "bvule" "bvugt" "bvuge" "bvslt" "bvsle" "bvsgt" "bvsge") :test #'string=)
     (check-exact-arity! op args 2)
     (let* ((a (compile-expr ctx env (first args) depth))
            (b (compile-expr ctx env (second args) depth))
            (s0 (ir-node-sort a)))
       (unless (bitvec-sort-p s0)
         (axv:invalid! (format nil "~A expects bitvec sort" op)
                       (axv:ax-map-of "reason" (axv:kw "sort-mismatch")
                                      "op" (axv:make-ax-str op))))
       (require-same-sort s0 (ir-node-sort b) op)
       (make-ir-app :bv-cmp :bool op (list a b) :key-prefix op)))
    ((string= op "extract")
     (check-exact-arity! op args 3)
     (let* ((hi (require-int-literal-arg (first args) op))
            (lo (require-int-literal-arg (second args) op))
            (x (compile-expr ctx env (third args) depth))
            (sx (ir-node-sort x)))
       (unless (bitvec-sort-p sx)
         (axv:invalid! "extract expects bitvec operand"
                       (axv:ax-map-of "reason" (axv:kw "sort-mismatch") "op" (axv:make-ax-str op))))
       (unless (and (<= 0 lo) (<= lo hi) (< hi (bitvec-width sx)))
         (axv:invalid! "extract bounds must satisfy 0 <= lo <= hi < width"
                       (axv:ax-map-of "reason" (axv:kw "invalid-extract-bounds"))))
       (make-ir-app :extract (cons :bitvec (1+ (- hi lo))) (cons hi lo) (list x)
                    :key-prefix (format nil "extract_~D_~D" hi lo))))
    ((string= op "concat")
     (check-min-arity! op args 2)
     (let ((irs (mapcar (lambda (a) (compile-expr ctx env a depth)) args)))
       (dolist (ir irs)
         (unless (bitvec-sort-p (ir-node-sort ir))
           (axv:invalid! "concat expects bitvec operands"
                         (axv:ax-map-of "reason" (axv:kw "sort-mismatch") "op" (axv:make-ax-str op)))))
       (reduce (lambda (acc x)
                 (let ((w (+ (bitvec-width (ir-node-sort acc)) (bitvec-width (ir-node-sort x)))))
                   (when (> w +max-bitvec-width+)
                     (axv:invalid! "concat result width exceeds 256"
                                   (axv:ax-map-of "reason" (axv:kw "invalid-bitvec-width"))))
                   (make-ir-app :concat (cons :bitvec w) nil (list acc x) :key-prefix "concat")))
               irs)))
    ((or (string= op "zero_extend") (string= op "sign_extend"))
     (check-exact-arity! op args 2)
     (let* ((k (require-int-literal-arg (first args) op))
            (x (compile-expr ctx env (second args) depth))
            (sx (ir-node-sort x)))
       (unless (bitvec-sort-p sx)
         (axv:invalid! (format nil "~A expects bitvec operand" op)
                       (axv:ax-map-of "reason" (axv:kw "sort-mismatch") "op" (axv:make-ax-str op))))
       (when (minusp k)
         (axv:invalid! (format nil "~A extension must be >= 0" op)
                       (axv:ax-map-of "reason" (axv:kw "invalid-bitvec-width"))))
       (let ((w (+ (bitvec-width sx) k)))
         (when (> w +max-bitvec-width+)
           (axv:invalid! (format nil "~A result width exceeds 256" op)
                         (axv:ax-map-of "reason" (axv:kw "invalid-bitvec-width"))))
         (make-ir-app (if (string= op "zero_extend") :zero_extend :sign_extend)
                      (cons :bitvec w) k (list x)
                      :key-prefix (format nil "~A_~D" op k)))))
    ((string= op "bv2nat")
     (check-exact-arity! op args 1)
     (let ((x (compile-expr ctx env (first args) depth)))
       (unless (bitvec-sort-p (ir-node-sort x))
         (axv:invalid! "bv2nat expects bitvec operand"
                       (axv:ax-map-of "reason" (axv:kw "sort-mismatch") "op" (axv:make-ax-str op))))
       (make-ir-app :bv2nat :int nil (list x) :key-prefix "bv2nat")))
    ((string= op "int2bv")
     (check-exact-arity! op args 2)
     (let ((n (require-int-literal-arg (first args) op))
           (x (compile-expr ctx env (second args) depth)))
       (unless (<= 1 n +max-bitvec-width+)
         (axv:invalid! "int2bv width must be in 1..256"
                       (axv:ax-map-of "reason" (axv:kw "invalid-bitvec-width"))))
       (require-sort (ir-node-sort x) :int op)
       (make-ir-app :int2bv (cons :bitvec n) n (list x) :key-prefix (format nil "int2bv_~D" n))))

    ;; --- Cardinality helpers ---
    ((string= op "count-true")
     (let ((irs (mapcar (lambda (a) (compile-expr ctx env a depth)) args)))
       (dolist (ir irs) (require-sort (ir-node-sort ir) :bool op))
       (make-count-true-ir irs)))
    ((string= op "at-least")
     (check-min-arity! op args 1)
     (let ((k-ir (compile-expr ctx env (first args) depth))
           (bool-irs (mapcar (lambda (a) (compile-expr ctx env a depth)) (rest args))))
       (require-sort (ir-node-sort k-ir) :int op)
       (dolist (ir bool-irs) (require-sort (ir-node-sort ir) :bool op))
       (make-ir-app :>= :bool nil (list (make-count-true-ir bool-irs) k-ir) :key-prefix ">=")))
    ((string= op "majority")
     (let* ((bool-irs (mapcar (lambda (a) (compile-expr ctx env a depth)) args))
            (n (length bool-irs)))
       (dolist (ir bool-irs) (require-sort (ir-node-sort ir) :bool op))
       (if (zerop n)
           (make-ir-atom :bool-lit :bool nil "false")
           (let ((two (make-ir-atom :int-lit :int 2 "i:2"))
                 (cnt (make-count-true-ir bool-irs))
                 (total (make-ir-atom :int-lit :int n (format nil "i:~D" n))))
             (make-ir-app :> :bool nil
                          (list (make-ir-app :* :int nil (list two cnt) :key-prefix "*")
                                total)
                          :key-prefix ">")))))

    ;; --- User-defined pure helper functions (:defs) ---
    (t
     (let ((def-entry (assoc op (compile-ctx-defs ctx) :test #'string=)))
       (unless def-entry
         (axv:invalid! (format nil "Unsupported SMT operator: ~A" op)
                       (axv:ax-map-of "reason" (axv:kw "unsupported-operator")
                                      "op" (axv:make-ax-str op))))
       (let* ((info (cdr def-entry))
              (param-sorts (getf info :param-sorts))
              (ret-sort (getf info :return))
              (mangled (getf info :mangled)))
         (unless (= (length args) (length param-sorts))
           (axv:invalid! (format nil "Helper ~A expects ~D argument(s), got ~D"
                                 op (length param-sorts) (length args))
                         (axv:ax-map-of "reason" (axv:kw "arity-mismatch")
                                        "op" (axv:make-ax-str op))))
         (let ((arg-irs (loop for a in args
                              for ps in param-sorts
                              for ir = (compile-expr ctx env a depth)
                              do (require-sort (ir-node-sort ir) ps op)
                              collect ir)))
           (make-ir-app :def-call ret-sort mangled arg-irs :key-prefix mangled)))))))

;;; ------------------------------------------------------------------
;;; Declaration & Suite Validation

(defconstant +max-smt-assumptions+ 64)
(defconstant +max-smt-assumption-length+ 512)

(defparameter +decl-allowed-keys+
  '("schema/version" "kind" "id" "sorts" "premise" "conclusion"
    "defs" "timeout-ms" "description" "assumptions" "premise-witness?"))

(defparameter +suite-allowed-keys+
  '("schema/version" "id" "defs" "declarations" "timeout-ms" "description"))

(defun check-map-keys! (m required allowed context)
  (unless (axv:ax-map-p m)
    (axv:invalid! (format nil "Expected a map for ~A" context)
                  (axv:ax-map-of "reason" (axv:kw "invalid-shape")
                                 "context" (axv:make-ax-str context))))
  (dolist (rk required)
    (unless (axv:ax-map-contains-kw? m rk)
      (axv:invalid! (format nil "Missing required field :~A in ~A" rk context)
                    (axv:ax-map-of "reason" (axv:kw "missing-field")
                                   "field" (axv:make-ax-str rk)))))
  (loop for (k . nil) across (axv:ax-map-entries m)
        do (unless (and (axv:ax-kw-p k)
                        (member (axv:kw-full-name k) allowed :test #'string=))
             (axv:invalid! (format nil "Unknown field in ~A" context)
                           (axv:ax-map-of "reason" (axv:kw "unknown-field")
                                          "context" (axv:make-ax-str context))))))

(defun parse-def-entry (ctx name-str def-map)
  (check-map-keys! def-map '("params" "return" "body") '("name" "params" "return" "body") "def")
  (when (member name-str +builtin-ops+ :test #'string=)
    (axv:invalid! (format nil "Helper def ~A cannot shadow built-in operator" name-str)
                  (axv:ax-map-of "reason" (axv:kw "invalid-def"))))
  (when (assoc name-str (compile-ctx-defs ctx) :test #'string=)
    (axv:invalid! (format nil "Duplicate helper def ~A" name-str)
                  (axv:ax-map-of "reason" (axv:kw "duplicate-def"))))
  (let ((params-vec (axv:ax-map-get-kw def-map "params"))
        (ret-sort (parse-sort (axv:ax-map-get-kw def-map "return")))
        (body-expr (axv:ax-map-get-kw def-map "body")))
    (unless (axv:ax-vec-p params-vec)
      (axv:invalid! "Helper def :params must be a vector"
                    (axv:ax-map-of "reason" (axv:kw "invalid-def"))))
    (let ((seen nil)
          (param-sorts nil)
          (param-binders nil)
          (param-env nil))
      (loop for pair across (axv:ax-vec-items params-vec)
            do (unless (and (axv:ax-vec-p pair) (= (length (axv:ax-vec-items pair)) 2))
                 (axv:invalid! "Helper def param must be [name sort]"
                               (axv:ax-map-of "reason" (axv:kw "invalid-def"))))
               (let* ((pname (valid-ident-name! (svref (axv:ax-vec-items pair) 0) "def param"))
                      (psort (parse-sort (svref (axv:ax-vec-items pair) 1))))
                 (when (member pname seen :test #'string=)
                   (axv:invalid! (format nil "Duplicate param ~A in def ~A" pname name-str)
                                 (axv:ax-map-of "reason" (axv:kw "duplicate-binding"))))
                 (push pname seen)
                 (let ((mangled (fresh-binder! ctx pname)))
                   (push psort param-sorts)
                   (push (cons mangled psort) param-binders)
                   (push (list pname mangled psort 0) param-env))))
      (setf param-sorts (nreverse param-sorts)
            param-binders (nreverse param-binders))
      (let ((body-ir (compile-expr ctx param-env body-expr 1)))
        (require-sort (ir-node-sort body-ir) ret-sort name-str)
        (let ((entry (cons name-str
                           (list :name name-str
                                 :mangled (mangle-def name-str)
                                 :param-sorts param-sorts
                                 :param-binders param-binders
                                 :return ret-sort
                                 :ir body-ir))))
          (setf (compile-ctx-defs ctx) (append (compile-ctx-defs ctx) (list entry))))))))

(defun extract-ordered-defs (defs context)
  (cond
    ((or (null defs) (axv:ax-nil-p defs)) nil)
    ((axv:ax-map-p defs)
     (let ((ordered (sort (loop for (dk . dv) across (axv:ax-map-entries defs)
                                collect (cons (valid-ident-name! dk context) dv))
                          #'axc:utf16< :key #'car))
           (seen (make-hash-table :test #'equal)))
       (dolist (pair ordered ordered)
         (when (gethash (car pair) seen)
           (axv:invalid! (format nil "Duplicate helper def ~A" (car pair))
                         (axv:ax-map-of "reason" (axv:kw "duplicate-def"))))
         (setf (gethash (car pair) seen) t))))
    ((axv:ax-vec-p defs)
     (let ((seen (make-hash-table :test #'equal))
           (out nil))
       (loop for dm across (axv:ax-vec-items defs)
             do (unless (and (axv:ax-map-p dm) (axv:ax-map-contains-kw? dm "name"))
                  (axv:invalid! "Each vector def must be a map with :name"
                                (axv:ax-map-of "reason" (axv:kw "invalid-def"))))
                (let ((nm (valid-ident-name! (axv:ax-map-get-kw dm "name") context)))
                  (when (gethash nm seen)
                    (axv:invalid! (format nil "Duplicate helper def ~A" nm)
                                  (axv:ax-map-of "reason" (axv:kw "duplicate-def"))))
                  (setf (gethash nm seen) t)
                  (push (cons nm dm) out)))
       (nreverse out)))
    (t (axv:invalid! (format nil "~A must be a map or vector" context)
                     (axv:ax-map-of "reason" (axv:kw "invalid-def"))))))

(defun merge-ordered-defs (suite-entries decl-entries)
  (let ((decl-table (make-hash-table :test #'equal))
        (merged nil))
    (dolist (pair decl-entries)
      (setf (gethash (car pair) decl-table) (cdr pair)))
    (dolist (pair suite-entries)
      (multiple-value-bind (override found) (gethash (car pair) decl-table)
        (if found
            (progn
              (push (cons (car pair) override) merged)
              (remhash (car pair) decl-table))
            (push pair merged))))
    (dolist (pair decl-entries)
      (when (nth-value 1 (gethash (car pair) decl-table))
        (push pair merged)))
    (nreverse merged)))

(defun compile-defs-standalone! (defs context)
  (let ((ctx (%make-compile-ctx))
        (entries (extract-ordered-defs defs context)))
    (dolist (pair entries)
      (parse-def-entry ctx (car pair) (cdr pair)))
    entries))

(defun suite-defs-value (suite-map)
  (when (and (axv:ax-map-p suite-map) (axv:ax-map-contains-kw? suite-map "defs"))
    (let ((d (axv:ax-map-get-kw suite-map "defs")))
      (unless (axv:ax-nil-p d) d))))

(defun compile-declaration-ir (decl &key suite-defs)
  (check-map-keys! decl '("kind" "id" "sorts" "premise" "conclusion") +decl-allowed-keys+ "declaration")
  (when (axv:ax-map-contains-kw? decl "schema/version")
    (let ((sv (axv:ax-map-get-kw decl "schema/version")))
      (unless (and (axv:ax-int-p sv) (= (axv:ax-int-val sv) 1))
        (axv:invalid! "declaration :schema/version must be 1"
                      (axv:ax-map-of "reason" (axv:kw "invalid-schema-version"))))))
  (let* ((kind-v (axv:ax-map-get-kw decl "kind"))
         (kind-str (cond
                     ((axv:kw-is kind-v nil "proof") "proof")
                     ((axv:kw-is kind-v nil "witness") "witness")
                     ((axv:kw-is kind-v nil "mutant") "mutant")
                     (t (axv:invalid! "declaration :kind must be :proof, :witness, or :mutant"
                                      (axv:ax-map-of "reason" (axv:kw "invalid-kind"))))))
         (id-v (axv:ax-map-get-kw decl "id"))
         (id-str (progn
                   (unless (and (axv:ax-str-p id-v) (axv:id-str-p (axv:ax-str-val id-v)))
                     (axv:invalid! "declaration :id must be a valid ASCII identifier string"
                                   (axv:ax-map-of "reason" (axv:kw "invalid-id"))))
                   (axv:ax-str-val id-v)))
         (sorts-map (axv:ax-map-get-kw decl "sorts"))
         (timeout-ms (when (axv:ax-map-contains-kw? decl "timeout-ms")
                       (normalize-opt-timeout-ms (axv:ax-map-get-kw decl "timeout-ms"))))
         (desc (when (axv:ax-map-contains-kw? decl "description")
                 (let ((d (axv:ax-map-get-kw decl "description")))
                   (unless (axv:ax-str-p d)
                     (axv:invalid! "declaration :description must be a string" nil))
                   (axv:ax-str-val d))))
         (assumptions
           (when (axv:ax-map-contains-kw? decl "assumptions")
             (let ((av (axv:ax-map-get-kw decl "assumptions")))
               (unless (axv:ax-nil-p av)
                 (unless (and (axv:ax-vec-p av)
                              (<= (axv:ax-count av) +max-smt-assumptions+))
                   (axv:invalid! "declaration :assumptions must be a vector of at most 64 strings"
                                 (axv:ax-map-of "reason" (axv:kw "invalid-assumptions"))))
                 (loop for item across (axv:ax-vec-items av)
                       do (unless (and (axv:ax-str-p item)
                                       (axv:non-blank-str-p (axv:ax-str-val item)
                                                            +max-smt-assumption-length+))
                            (axv:invalid! "Each declaration assumption must be a non-blank string of at most 512 characters"
                                          (axv:ax-map-of "reason" (axv:kw "invalid-assumptions")))))
                 av))))
         (premise-witness-p
           (when (axv:ax-map-contains-kw? decl "premise-witness?")
             (let ((pw (axv:ax-map-get-kw decl "premise-witness?")))
               (unless (axv:ax-nil-p pw)
                 (unless (axv:ax-bool-p pw)
                   (axv:invalid! "declaration :premise-witness? must be a boolean"
                                 (axv:ax-map-of "reason" (axv:kw "invalid-premise-witness"))))
                 (when (and (axv:ax-bool-val pw) (string= kind-str "witness"))
                   (axv:invalid! ":premise-witness? is only valid on :proof and :mutant declarations"
                                 (axv:ax-map-of "reason" (axv:kw "invalid-premise-witness"))))
                 (axv:ax-bool-val pw)))))
         (ctx (%make-compile-ctx))
         (sort-entries nil)
         (env nil))
    (unless (axv:ax-map-p sorts-map)
      (axv:invalid! "declaration :sorts must be a map"
                    (axv:ax-map-of "reason" (axv:kw "invalid-sorts"))))
    (loop for (k . v) across (axv:ax-map-entries sorts-map)
          for vname = (valid-ident-name! k "sorts")
          for sort = (parse-sort v)
          do (when (assoc vname sort-entries :test #'string=)
               (axv:invalid! (format nil "Duplicate variable ~A in :sorts" vname)
                             (axv:ax-map-of "reason" (axv:kw "duplicate-sort"))))
             (let ((mangled (mangle-global vname)))
               (push (list vname mangled sort) sort-entries)
               (push (list vname mangled sort 0) env)))
    (setf sort-entries (sort sort-entries #'axc:utf16< :key #'first))
    (let* ((suite-entries (when (and suite-defs (not (axv:ax-nil-p suite-defs)))
                            (extract-ordered-defs suite-defs "suite :defs")))
           (decl-entries (when (axv:ax-map-contains-kw? decl "defs")
                           (extract-ordered-defs (axv:ax-map-get-kw decl "defs") "declaration :defs")))
           (merged-entries (if suite-entries
                               (merge-ordered-defs suite-entries decl-entries)
                               decl-entries)))
      (dolist (pair merged-entries)
        (parse-def-entry ctx (car pair) (cdr pair))))
    (let ((prem-ir (compile-expr ctx env (axv:ax-map-get-kw decl "premise") 0))
          (conc-ir (compile-expr ctx env (axv:ax-map-get-kw decl "conclusion") 0)))
      (require-sort (ir-node-sort prem-ir) :bool "premise")
      (require-sort (ir-node-sort conc-ir) :bool "conclusion")
      (let* ((canon-sorts (axv:pairs->ax-map
                           (mapcar (lambda (se) (cons (axv:kw (first se)) (sort->ax (third se))))
                                   sort-entries)))
             (norm-pairs (list (cons (axv:kw "schema/version") (axv:make-ax-int 1))
                               (cons (axv:kw "kind") (axv:kw kind-str))
                               (cons (axv:kw "id") (axv:make-ax-str id-str))
                               (cons (axv:kw "sorts") canon-sorts)
                               (cons (axv:kw "premise") (axv:ax-map-get-kw decl "premise"))
                               (cons (axv:kw "conclusion") (axv:ax-map-get-kw decl "conclusion")))))
        (when (axv:ax-map-contains-kw? decl "defs")
          (unless (axv:ax-nil-p (axv:ax-map-get-kw decl "defs"))
            (setf norm-pairs (append norm-pairs
                                     (list (cons (axv:kw "defs") (axv:ax-map-get-kw decl "defs")))))))
        (when timeout-ms
          (setf norm-pairs (append norm-pairs
                                   (list (cons (axv:kw "timeout-ms") (axv:make-ax-int timeout-ms))))))
        (when desc
          (setf norm-pairs (append norm-pairs
                                   (list (cons (axv:kw "description") (axv:make-ax-str desc))))))
        (when assumptions
          (setf norm-pairs (append norm-pairs
                                   (list (cons (axv:kw "assumptions") assumptions)))))
        (when premise-witness-p
          (setf norm-pairs (append norm-pairs
                                   (list (cons (axv:kw "premise-witness?") axv:+true+)))))
        (list :kind (axv:kw kind-str)
              :kind-str kind-str
              :id id-str
              :sorts sort-entries
              :defs (compile-ctx-defs ctx)
              :premise-ir prem-ir
              :conclusion-ir conc-ir
              :timeout-ms timeout-ms
              :assumptions assumptions
              :premise-witness-p premise-witness-p
              :node-count (compile-ctx-node-count ctx)
              :normalized (axv:pairs->ax-map norm-pairs))))))

(defun validate-declaration! (decl)
  (getf (compile-declaration-ir decl) :normalized))

(defun validate-suite! (suite)
  (check-map-keys! suite '("declarations") +suite-allowed-keys+ "suite")
  (when (axv:ax-map-contains-kw? suite "schema/version")
    (let ((sv (axv:ax-map-get-kw suite "schema/version")))
      (unless (and (axv:ax-int-p sv) (= (axv:ax-int-val sv) 1))
        (axv:invalid! "suite :schema/version must be 1"
                      (axv:ax-map-of "reason" (axv:kw "invalid-schema-version"))))))
  (let ((suite-id (when (axv:ax-map-contains-kw? suite "id")
                    (let ((iv (axv:ax-map-get-kw suite "id")))
                      (cond
                        ((axv:ax-nil-p iv) nil)
                        ((and (axv:ax-str-p iv) (axv:id-str-p (axv:ax-str-val iv)))
                         (axv:ax-str-val iv))
                        (t (axv:invalid! "suite :id must be a valid ASCII identifier string"
                                         (axv:ax-map-of "reason" (axv:kw "invalid-id"))))))))
        (suite-defs (suite-defs-value suite))
        (timeout-ms (when (axv:ax-map-contains-kw? suite "timeout-ms")
                      (normalize-opt-timeout-ms (axv:ax-map-get-kw suite "timeout-ms"))))
        (desc (when (axv:ax-map-contains-kw? suite "description")
                (let ((d (axv:ax-map-get-kw suite "description")))
                  (unless (axv:ax-str-p d)
                    (axv:invalid! "suite :description must be a string" nil))
                  (axv:ax-str-val d))))
        (decls-vec (axv:ax-map-get-kw suite "declarations"))
        (seen-ids nil)
        (norm-decls nil))
    (when suite-defs
      (compile-defs-standalone! suite-defs "suite :defs"))
    (unless (axv:ax-vec-p decls-vec)
      (axv:invalid! "suite :declarations must be a vector"
                    (axv:ax-map-of "reason" (axv:kw "invalid-declarations"))))
    (loop for d across (axv:ax-vec-items decls-vec)
          for compiled = (compile-declaration-ir d :suite-defs suite-defs)
          for did = (getf compiled :id)
          do (when (member did seen-ids :test #'string=)
               (axv:invalid! (format nil "Duplicate declaration ID in suite: ~A" did)
                             (axv:ax-map-of "reason" (axv:kw "duplicate-declaration-id")
                                            "id" (axv:make-ax-str did))))
             (push did seen-ids)
             (push (getf compiled :normalized) norm-decls))
    (let ((pairs (list (cons (axv:kw "schema/version") (axv:make-ax-int 1))
                       (cons (axv:kw "declarations") (axv:seq->ax-vec (nreverse norm-decls))))))
      (when suite-id
        (setf pairs (append pairs (list (cons (axv:kw "id") (axv:make-ax-str suite-id))))))
      (when suite-defs
        (setf pairs (append pairs (list (cons (axv:kw "defs") suite-defs)))))
      (when timeout-ms
        (setf pairs (append pairs (list (cons (axv:kw "timeout-ms") (axv:make-ax-int timeout-ms))))))
      (when desc
        (setf pairs (append pairs (list (cons (axv:kw "description") (axv:make-ax-str desc))))))
      (axv:pairs->ax-map pairs))))

;;; ------------------------------------------------------------------
;;; DAG Subterm Sharing & Injection-Free SMT-LIB2 Emitter

(defun emit-int-lit (n)
  (if (>= n 0)
      (format nil "~D" n)
      (format nil "(- ~D)" (- n))))

(defun collect-shareable-counts (root)
  (let ((counts (make-hash-table :test #'equal))
        (nodes (make-hash-table :test #'equal))
        (visited (make-hash-table :test #'eq)))
    (labels ((walk (node)
               (when (gethash node visited)
                 (when (and (ir-node-shareable node) (zerop (ir-node-free-mask node)))
                   (incf (gethash (ir-node-key node) counts 0)))
                 (return-from walk))
               (setf (gethash node visited) t)
               (when (and (ir-node-shareable node) (zerop (ir-node-free-mask node)))
                 (let ((k (ir-node-key node)))
                   (setf (gethash k nodes) node)
                   (incf (gethash k counts 0))))
               (dolist (c (ir-node-children node))
                 (walk c))))
      (walk root))
    (values counts nodes)))

(defun assign-shared-bindings (root)
  (multiple-value-bind (counts nodes) (collect-shareable-counts root)
    (let ((shared-keys nil))
      (maphash (lambda (k cnt)
                 (let ((nd (gethash k nodes)))
                   (when (and (>= cnt 2) nd (>= (ir-node-size nd) 2))
                     (push k shared-keys))))
               counts)
      ;; Sort deterministically by (size, key) so dependencies always precede dependents
      (setf shared-keys
            (sort shared-keys
                  (lambda (a b)
                    (let ((sa (ir-node-size (gethash a nodes)))
                          (sb (ir-node-size (gethash b nodes))))
                      (if (/= sa sb) (< sa sb) (axc:utf16< a b))))))
      (let ((sym-table (make-hash-table :test #'equal))
            (ordered nil)
            (counter 0))
        (dolist (k shared-keys)
          (let ((sym (format nil "_s~D" counter)))
            (incf counter)
            (setf (gethash k sym-table) sym)
            (push (cons sym (gethash k nodes)) ordered)))
        ;; Group into topological layers so nested let depth equals DAG height (O(N) memoized)
        (let ((levels (make-hash-table :test #'equal))
              (memo (make-hash-table :test #'equal))
              (buckets (make-hash-table :test #'eql))
              (max-lvl 0))
          (labels ((node-level (node skip-self-key)
                     (let ((k (ir-node-key node)))
                       (when (and (not skip-self-key) (gethash k sym-table))
                         (return-from node-level (1+ (or (gethash k levels) 0))))
                       (when (not skip-self-key)
                         (multiple-value-bind (cached found) (gethash k memo)
                           (when found (return-from node-level cached))))
                       (let ((ml 0))
                         (dolist (c (ir-node-children node))
                           (let ((cl (node-level c nil)))
                             (when (> cl ml) (setf ml cl))))
                         (unless skip-self-key
                           (setf (gethash k memo) ml))
                         ml))))
            (dolist (pair (nreverse ordered))
              (let* ((sym (car pair))
                     (node (cdr pair))
                     (k (ir-node-key node))
                     (lvl (node-level node t)))
                (setf (gethash k levels) lvl)
                (when (> lvl max-lvl) (setf max-lvl lvl))
                (push (cons sym node) (gethash lvl buckets)))))
          (let ((layers nil))
            (loop for l from 0 to max-lvl
                  for bucket = (nreverse (gethash l buckets))
                  when bucket do (push bucket layers))
            (values sym-table (nreverse layers))))))))

(defun emit-ir (node sym-table &optional suppress-key)
  (let ((k (ir-node-key node)))
    (when (and (not (and suppress-key (string= k suppress-key)))
               sym-table
               (zerop (ir-node-free-mask node))
               (gethash k sym-table))
      (return-from emit-ir (gethash k sym-table))))
  (let ((kind (ir-node-kind node))
        (data (ir-node-data node))
        (ch (ir-node-children node)))
    (flet ((e (c) (emit-ir c sym-table nil)))
      (ecase kind
        (:bool-lit (if data "true" "false"))
        (:int-lit (emit-int-lit data))
        (:rat-lit (format nil "(/ ~A ~D)" (emit-int-lit (car data)) (cdr data)))
        (:bv-lit (format nil "(_ bv~D ~D)" (car data) (cdr data)))
        (:var data)
        (:and (format nil "(and ~{~A~^ ~})" (mapcar #'e ch)))
        (:or (format nil "(or ~{~A~^ ~})" (mapcar #'e ch)))
        (:not (format nil "(not ~A)" (e (first ch))))
        (:implies (format nil "(=> ~A ~A)" (e (first ch)) (e (second ch))))
        (:iff (format nil "(= ~A ~A)" (e (first ch)) (e (second ch))))
        (:xor (format nil "(xor ~A ~A)" (e (first ch)) (e (second ch))))
        (:= (format nil "(= ~{~A~^ ~})" (mapcar #'e ch)))
        (:distinct (format nil "(distinct ~{~A~^ ~})" (mapcar #'e ch)))
        (:ite (format nil "(ite ~A ~A ~A)" (e (first ch)) (e (second ch)) (e (third ch))))
        (:let
         (let ((body (first ch))
               (rhs-list (rest ch)))
           (format nil "(let (~{(~A ~A)~^ ~}) ~A)"
                   (loop for (mangled . nil) in data
                         for rhs in rhs-list
                         collect mangled
                         collect (e rhs))
                   (e body))))
        (:forall
         (format nil "(forall (~{(~A ~A)~^ ~}) ~A)"
                 (loop for (mangled . s) in data
                       collect mangled
                       collect (sort->smtlib s))
                 (e (first ch))))
        (:exists
         (format nil "(exists (~{(~A ~A)~^ ~}) ~A)"
                 (loop for (mangled . s) in data
                       collect mangled
                       collect (sort->smtlib s))
                 (e (first ch))))
        (:+ (format nil "(+ ~{~A~^ ~})" (mapcar #'e ch)))
        (:- (format nil "(- ~{~A~^ ~})" (mapcar #'e ch)))
        (:* (format nil "(* ~{~A~^ ~})" (mapcar #'e ch)))
        (:div (format nil "(div ~A ~A)" (e (first ch)) (e (second ch))))
        (:mod (format nil "(mod ~A ~A)" (e (first ch)) (e (second ch))))
        (:abs (format nil "(abs ~A)" (e (first ch))))
        (:/ (format nil "(/ ~{~A~^ ~})" (mapcar #'e ch)))
        (:< (format nil "(< ~{~A~^ ~})" (mapcar #'e ch)))
        (:<= (format nil "(<= ~{~A~^ ~})" (mapcar #'e ch)))
        (:> (format nil "(> ~{~A~^ ~})" (mapcar #'e ch)))
        (:>= (format nil "(>= ~{~A~^ ~})" (mapcar #'e ch)))
        (:to_real (format nil "(to_real ~A)" (e (first ch))))
        (:to_int (format nil "(to_int ~A)" (e (first ch))))
        (:is_int (format nil "(is_int ~A)" (e (first ch))))
        (:bvnot (format nil "(bvnot ~A)" (e (first ch))))
        (:bvneg (format nil "(bvneg ~A)" (e (first ch))))
        (:bv-bin (format nil "(~A ~A ~A)" data (e (first ch)) (e (second ch))))
        (:bv-cmp (format nil "(~A ~A ~A)" data (e (first ch)) (e (second ch))))
        (:extract (format nil "((_ extract ~D ~D) ~A)" (car data) (cdr data) (e (first ch))))
        (:concat (format nil "(concat ~A ~A)" (e (first ch)) (e (second ch))))
        (:zero_extend (format nil "((_ zero_extend ~D) ~A)" data (e (first ch))))
        (:sign_extend (format nil "((_ sign_extend ~D) ~A)" data (e (first ch))))
        (:bv2nat (format nil "(bv2nat ~A)" (e (first ch))))
        (:int2bv (format nil "((_ int2bv ~D) ~A)" data (e (first ch))))
        (:def-call
         (if (null ch)
             data
             (format nil "(~A ~{~A~^ ~})" data (mapcar #'e ch))))))))

(defun emit-formula-with-sharing (root)
  (multiple-value-bind (sym-table layers) (assign-shared-bindings root)
    (let ((body-str (emit-ir root sym-table nil)))
      (with-output-to-string (out)
        (dolist (layer layers)
          (write-string "(let (" out)
          (loop for (sym . node) in layer
                for first = t then nil
                do (unless first (write-char #\Space out))
                   (format out "(~A ~A)" sym (emit-ir node sym-table (ir-node-key node))))
          (write-string ") " out))
        (write-string body-str out)
        (dotimes (_ (length layers))
          (write-char #\) out))))))

(defun build-phase-formula (compiled phase-kw)
  (let ((kind-str (getf compiled :kind-str))
        (prem (getf compiled :premise-ir))
        (conc (getf compiled :conclusion-ir)))
    (cond
      ((string= phase-kw "premise")
       (unless (or (string= kind-str "proof") (string= kind-str "mutant"))
         (axv:invalid! (format nil "Phase :premise invalid for declaration kind :~A" kind-str)
                       (axv:ax-map-of "reason" (axv:kw "invalid-phase"))))
       prem)
      ((string= phase-kw "negated-conclusion")
       (unless (or (string= kind-str "proof") (string= kind-str "mutant"))
         (axv:invalid! (format nil "Phase :negated-conclusion invalid for declaration kind :~A" kind-str)
                       (axv:ax-map-of "reason" (axv:kw "invalid-phase"))))
       (make-ir-app :and :bool nil
                    (list prem (make-ir-app :not :bool nil (list conc) :key-prefix "not"))
                    :key-prefix "and"))
      ((string= phase-kw "witness")
       (unless (string= kind-str "witness")
         (axv:invalid! (format nil "Phase :witness invalid for declaration kind :~A" kind-str)
                       (axv:ax-map-of "reason" (axv:kw "invalid-phase"))))
       (make-ir-app :and :bool nil (list prem conc) :key-prefix "and"))
      (t (axv:invalid! (format nil "Unsupported check phase: ~A" phase-kw)
                       (axv:ax-map-of "reason" (axv:kw "invalid-phase")))))))

(defun compile-script-from-ir (compiled phase-kw &key timeout-ms)
  (let* ((eff-timeout (or (normalize-opt-timeout-ms timeout-ms)
                          (getf compiled :timeout-ms)))
         (formula (build-phase-formula compiled phase-kw))
         (sym-pairs (mapcar (lambda (se)
                              (cons (axv:make-ax-str (second se))
                                    (axv:make-ax-str (first se))))
                            (getf compiled :sorts)))
         (script
           (with-output-to-string (out)
             (when eff-timeout
               (format out "(set-option :timeout ~D)~%" eff-timeout))
             (dolist (se (getf compiled :sorts))
               (format out "(declare-const ~A ~A)~%" (second se) (sort->smtlib (third se))))
             (dolist (def-entry (getf compiled :defs))
               (let ((info (cdr def-entry)))
                 (format out "(define-fun ~A (~{(~A ~A)~^ ~}) ~A ~A)~%"
                         (getf info :mangled)
                         (loop for (pm . ps) in (getf info :param-binders)
                               collect pm
                               collect (sort->smtlib ps))
                         (sort->smtlib (getf info :return))
                         (emit-formula-with-sharing (getf info :ir)))))
             (format out "(assert ~A)~%" (emit-formula-with-sharing formula))
             (format out "(check-sat)~%")
             (format out "(exit)~%"))))
    (when (> (length (axc:utf8-encode script)) +max-script-bytes+)
      (axv:invalid! "Emitted SMT-LIB2 script exceeds +max-script-bytes+ (4 MiB)"
                    (axv:ax-map-of "reason" (axv:kw "script-size-limit"))))
    (values script (axv:pairs->ax-map sym-pairs) eff-timeout)))

(defun emit-script (decl phase &key timeout-ms suite-defs)
  (let ((compiled (compile-declaration-ir decl :suite-defs suite-defs))
        (phase-kw (normalize-kw-name phase "emit-script phase")))
    (values (compile-script-from-ir compiled phase-kw :timeout-ms timeout-ms))))

(defun strip-trailing-exit (script)
  (let* ((trimmed (string-right-trim '(#\Space #\Tab #\Newline #\Return) script))
         (exit-tok "(exit)"))
    (unless (axv:str-ends-with-p trimmed exit-tok)
      (axv:invalid! "SMT-LIB2 script must end with (exit) for followup emission"
                    (axv:ax-map-of "reason" (axv:kw "invalid-script"))))
    (subseq trimmed 0 (- (length trimmed) (length exit-tok)))))

(defun emit-followup-script (script followup-kind)
  (unless (stringp script)
    (axv:invalid! "emit-followup-script expects a script string"
                  (axv:ax-map-of "reason" (axv:kw "invalid-script"))))
  (let* ((kind (normalize-kw-name followup-kind "followup-kind"))
         (body (strip-trailing-exit script))
         (out-script
           (cond
             ((string= kind "model")
              (with-output-to-string (out)
                ;; Place produce-models before declarations/check-sat for strict SMT-LIB2 2.6 compliance.
                (unless (search "(set-option :produce-models true)" body :test #'char=)
                  (format out "(set-option :produce-models true)~%"))
                (write-string body out)
                (unless (and (plusp (length body))
                             (char= (char body (1- (length body))) #\Newline))
                  (terpri out))
                (format out "(get-model)~%(exit)~%")))
             ((string= kind "reason-unknown")
              (with-output-to-string (out)
                (write-string body out)
                (unless (and (plusp (length body))
                             (char= (char body (1- (length body))) #\Newline))
                  (terpri out))
                (format out "(get-info :reason-unknown)~%(exit)~%")))
             (t (axv:invalid! (format nil "Unsupported followup-kind: ~A" kind)
                              (axv:ax-map-of "reason" (axv:kw "invalid-followup-kind")))))))
    (when (> (length (axc:utf8-encode out-script)) +max-script-bytes+)
      (axv:invalid! "Followup SMT-LIB2 script exceeds +max-script-bytes+ (4 MiB)"
                    (axv:ax-map-of "reason" (axv:kw "script-size-limit"))))
    out-script))

(defun compile-queries-from-ir (compiled &key timeout-ms)
  (let* ((kind-str (getf compiled :kind-str))
         (prem-wit-p (not (null (getf compiled :premise-witness-p))))
         (specs (cond
                  ((string= kind-str "proof")
                   (list (list "premise" "sat" prem-wit-p)
                         (list "negated-conclusion" "unsat" t)))
                  ((string= kind-str "mutant")
                   (list (list "premise" "sat" prem-wit-p)
                         (list "negated-conclusion" "sat" t)))
                  ((string= kind-str "witness")
                   '(("witness" "sat" t))))))
    (loop for (phase-str exp-str extract-p) in specs
          collect (multiple-value-bind (script sym-map eff-timeout)
                      (compile-script-from-ir compiled phase-str :timeout-ms timeout-ms)
                    (axv:ax-map-of "phase" (axv:kw phase-str)
                                   "expected" (axv:kw exp-str)
                                   "script" (axv:make-ax-str script)
                                   "script-digest" (axv:make-ax-str (sha256-text script))
                                   "extract-model?" (axv:ax-bool-of extract-p)
                                   "timeout-ms" (if eff-timeout (axv:make-ax-int eff-timeout) axv:+nil+)
                                   "sym-map" sym-map)))))

(defun compile-declaration-queries (decl &key timeout-ms suite-defs)
  (compile-queries-from-ir (compile-declaration-ir decl :suite-defs suite-defs) :timeout-ms timeout-ms))

(defun declaration-digest-from-ir (compiled &key z3-version timeout-ms)
  (let* ((norm-ver (normalize-opt-z3-version z3-version))
         (queries (compile-queries-from-ir compiled :timeout-ms timeout-ms))
         (script-entries
           (axv:seq->ax-vec
            (mapcar (lambda (q)
                      (axv:ax-map-of "phase" (axv:ax-map-get-kw q "phase")
                                     "script-digest" (axv:ax-map-get-kw q "script-digest")))
                    queries))))
    (axc:digest
     (axv:ax-map-of "schema/version" (axv:make-ax-int 1)
                    "kind" (getf compiled :kind)
                    "id" (axv:make-ax-str (getf compiled :id))
                    "declaration" (getf compiled :normalized)
                    "scripts" script-entries
                    "z3-version" (if norm-ver (axv:make-ax-str norm-ver) axv:+nil+)))))

(defun declaration-digest (decl &key z3-version timeout-ms suite-defs)
  (declaration-digest-from-ir (compile-declaration-ir decl :suite-defs suite-defs)
                              :z3-version z3-version
                              :timeout-ms timeout-ms))

(defun suite-digest (suite &key z3-version blob-digests timeout-ms)
  (let* ((norm-suite (validate-suite! suite))
         (suite-defs (suite-defs-value norm-suite))
         (norm-ver (normalize-opt-z3-version z3-version))
         (canon-blobs (normalize-blob-digests blob-digests))
         (suite-timeout (or (normalize-opt-timeout-ms timeout-ms)
                            (when (axv:ax-map-contains-kw? norm-suite "timeout-ms")
                              (axv:ax-int-val (axv:ax-map-get-kw norm-suite "timeout-ms")))))
         (decl-digests
           (axv:seq->ax-vec
            (loop for d across (axv:ax-vec-items (axv:ax-map-get-kw norm-suite "declarations"))
                  for compiled = (compile-declaration-ir d :suite-defs suite-defs)
                  for eff-t = (or (getf compiled :timeout-ms) suite-timeout)
                  collect (axv:make-ax-str
                           (declaration-digest-from-ir compiled
                                                       :z3-version norm-ver
                                                       :timeout-ms eff-t)))))
         (digest-map (axv:ax-map-of "schema/version" (axv:make-ax-int 1)
                                    "id" (if (axv:ax-map-contains-kw? norm-suite "id")
                                             (axv:ax-map-get-kw norm-suite "id")
                                             axv:+nil+)
                                    "declarations" decl-digests
                                    "blob-digests" canon-blobs
                                    "z3-version" (if norm-ver (axv:make-ax-str norm-ver) axv:+nil+))))
    (when suite-defs
      (setf digest-map (axv:ax-map-assoc-kw digest-map "defs" suite-defs)))
    (axc:digest digest-map)))

;;; ------------------------------------------------------------------
;;; Pure Bounded SMT-LIB2 S-Expression Parser (zero symbol creation)

(defun sexpr-ws-p (ch)
  (member ch '(#\Space #\Tab #\Newline #\Return #\Page) :test #'char=))

(defun sexpr-delim-p (ch)
  (or (sexpr-ws-p ch)
      (member ch '(#\( #\) #\" #\; #\|) :test #'char=)))

(defun parse-smt-sexprs (text)
  (unless (stringp text)
    (return-from parse-smt-sexprs (values nil "solver output is not a string")))
  (let ((n (length text)))
    (when (> n +max-sexpr-bytes+)
      (return-from parse-smt-sexprs (values nil "solver output exceeds byte cap")))
    (let ((pos 0)
          (nodes 0))
      (labels ((bump-node ()
                 (incf nodes)
                 (when (> nodes +max-sexpr-nodes+)
                   (throw 'sexpr-err "S-expression node cap exceeded")))
               (skip-ws-and-comments ()
                 (loop while (< pos n)
                       for ch = (char text pos)
                       do (cond
                            ((sexpr-ws-p ch) (incf pos))
                            ((char= ch #\;)
                             (loop while (and (< pos n) (not (char= (char text pos) #\Newline)))
                                   do (incf pos)))
                            (t (return)))))
               (read-string-lit ()
                 (incf pos) ; skip opening "
                 (let ((buf (with-output-to-string (out)
                              (loop
                                (when (>= pos n)
                                  (throw 'sexpr-err "unterminated string literal"))
                                (let ((ch (char text pos)))
                                  (incf pos)
                                  (cond
                                    ((char= ch #\")
                                     ;; SMT-LIB2 escapes literal quote as ""
                                     (if (and (< pos n) (char= (char text pos) #\"))
                                         (progn (write-char #\" out) (incf pos))
                                         (return)))
                                    (t (write-char ch out))))))))
                   (bump-node)
                   (cons :str buf)))
               (read-quoted-sym ()
                 (incf pos) ; skip opening |
                 (let ((buf (with-output-to-string (out)
                              (loop
                                (when (>= pos n)
                                  (throw 'sexpr-err "unterminated quoted symbol"))
                                (let ((ch (char text pos)))
                                  (incf pos)
                                  (if (char= ch #\|)
                                      (return)
                                      (write-char ch out)))))))
                   (bump-node)
                   (cons :qsym buf)))
               (read-atom ()
                 (let ((start pos))
                   (loop while (and (< pos n) (not (sexpr-delim-p (char text pos))))
                         do (incf pos))
                   (when (= pos start)
                     (throw 'sexpr-err "unexpected character in solver output"))
                   (bump-node)
                   (cons :atom (subseq text start pos))))
               (read-form (depth)
                 (when (> depth +max-sexpr-depth+)
                   (throw 'sexpr-err "S-expression depth cap exceeded"))
                 (skip-ws-and-comments)
                 (when (>= pos n)
                   (throw 'sexpr-err "unexpected end of solver output"))
                 (let ((ch (char text pos)))
                   (cond
                     ((char= ch #\()
                      (incf pos)
                      (bump-node)
                      (let ((items nil))
                        (loop
                          (skip-ws-and-comments)
                          (when (>= pos n)
                            (throw 'sexpr-err "unclosed parenthesis in solver output"))
                          (when (char= (char text pos) #\))
                            (incf pos)
                            (return (cons :list (nreverse items))))
                          (push (read-form (1+ depth)) items))))
                     ((char= ch #\))
                      (throw 'sexpr-err "unexpected closing parenthesis"))
                     ((char= ch #\") (read-string-lit))
                     ((char= ch #\|) (read-quoted-sym))
                     (t (read-atom))))))
        (let ((err (catch 'sexpr-err
                     (let ((forms nil))
                       (loop
                         (skip-ws-and-comments)
                         (when (>= pos n)
                           (return-from parse-smt-sexprs (values (nreverse forms) nil)))
                         (push (read-form 0) forms))))))
          (values nil (or err "malformed S-expression")))))))

(defun sexpr-atom-p (x) (and (consp x) (eq (car x) :atom)))
(defun sexpr-str-p (x) (and (consp x) (eq (car x) :str)))
(defun sexpr-list-p (x) (and (consp x) (eq (car x) :list)))
(defun sexpr-val (x) (cdr x))
(defun sexpr-atom= (x s) (and (sexpr-atom-p x) (string= (cdr x) s)))

(defun sexpr-error-form-p (x)
  (and (sexpr-list-p x)
       (consp (cdr x))
       (sexpr-atom= (cadr x) "error")))

(defun parse-solver-status (text)
  (multiple-value-bind (forms err) (parse-smt-sexprs text)
    (cond
      (err
       (axv:ax-map-of "ok" axv:+false+
                      "status" (axv:kw "operational")
                      "reason" (axv:kw "malformed-solver-output")
                      "raw-status" axv:+nil+
                      "error" (axv:make-ax-str err)))
      ((null forms)
       (axv:ax-map-of "ok" axv:+false+
                      "status" (axv:kw "operational")
                      "reason" (axv:kw "malformed-solver-output")
                      "raw-status" axv:+nil+
                      "error" (axv:make-ax-str "empty solver output")))
      ((some #'sexpr-error-form-p forms)
       (let* ((ef (find-if #'sexpr-error-form-p forms))
              (msg (if (and (>= (length (cdr ef)) 2) (sexpr-str-p (third ef)))
                       (sexpr-val (third ef))
                       "solver returned error response")))
         (axv:ax-map-of "ok" axv:+false+
                        "status" (axv:kw "operational")
                        "reason" (axv:kw "malformed-solver-output")
                        "raw-status" axv:+nil+
                        "error" (axv:make-ax-str msg))))
      ((/= (length forms) 1)
       (axv:ax-map-of "ok" axv:+false+
                      "status" (axv:kw "operational")
                      "reason" (axv:kw "malformed-solver-output")
                      "raw-status" axv:+nil+
                      "error" (axv:make-ax-str "expected exactly one status token")))
      (t
       (let ((tok (first forms)))
         (cond
           ((and (sexpr-atom-p tok)
                 (member (sexpr-val tok) '("sat" "unsat" "unknown") :test #'string=))
            (let ((s (sexpr-val tok)))
              (axv:ax-map-of "ok" axv:+true+
                             "status" (axv:kw s)
                             "reason" axv:+nil+
                             "raw-status" (axv:make-ax-str s)
                             "error" axv:+nil+)))
           (t
            (axv:ax-map-of "ok" axv:+false+
                           "status" (axv:kw "operational")
                           "reason" (axv:kw "malformed-solver-output")
                           "raw-status" (if (sexpr-atom-p tok)
                                            (axv:make-ax-str (sexpr-val tok))
                                            axv:+nil+)
                           "error" (axv:make-ax-str "unexpected solver status token")))))))))

(defun parse-reason-unknown (text)
  (multiple-value-bind (forms err) (parse-smt-sexprs text)
    (cond
      (err
       (axv:ax-map-of "ok" axv:+false+
                      "reason" axv:+nil+
                      "timeout?" axv:+false+
                      "error" (axv:make-ax-str err)))
      ((some #'sexpr-error-form-p forms)
       (axv:ax-map-of "ok" axv:+false+
                      "reason" axv:+nil+
                      "timeout?" axv:+false+
                      "error" (axv:make-ax-str "solver returned error for :reason-unknown")))
      ((and (= (length forms) 1)
            (sexpr-list-p (first forms))
            (= (length (sexpr-val (first forms))) 2)
            (sexpr-atom= (first (sexpr-val (first forms))) ":reason-unknown"))
       (let* ((rhs (second (sexpr-val (first forms))))
              (reason (cond
                        ((sexpr-str-p rhs) (sexpr-val rhs))
                        ((sexpr-atom-p rhs) (sexpr-val rhs))
                        (t nil))))
         (if (null reason)
             (axv:ax-map-of "ok" axv:+false+
                            "reason" axv:+nil+
                            "timeout?" axv:+false+
                            "error" (axv:make-ax-str "invalid :reason-unknown value"))
             (let* ((low (axv:str-lower reason))
                    (timeout-p (or (not (null (search "timeout" low :test #'char=)))
                                   (string= low "canceled")
                                   (string= low "cancelled"))))
               (axv:ax-map-of "ok" axv:+true+
                              "reason" (axv:make-ax-str reason)
                              "timeout?" (axv:ax-bool-of timeout-p)
                              "error" axv:+nil+)))))
      (t
       (axv:ax-map-of "ok" axv:+false+
                      "reason" axv:+nil+
                      "timeout?" axv:+false+
                      "error" (axv:make-ax-str "malformed :reason-unknown response"))))))

(defun parse-model-int (form)
  (cond
    ((and (sexpr-atom-p form) (decimal-digits-p (sexpr-val form)))
     (when (> (length (sexpr-val form)) +max-bigint-digits+)
       (return-from parse-model-int (values nil nil)))
     (values (parse-integer (sexpr-val form)) t))
    ((and (sexpr-list-p form)
          (= (length (sexpr-val form)) 2)
          (sexpr-atom= (first (sexpr-val form)) "-")
          (sexpr-atom-p (second (sexpr-val form)))
          (decimal-digits-p (sexpr-val (second (sexpr-val form)))))
     (when (> (length (sexpr-val (second (sexpr-val form)))) +max-bigint-digits+)
       (return-from parse-model-int (values nil nil)))
     (values (- (parse-integer (sexpr-val (second (sexpr-val form))))) t))
    (t (values nil nil))))

(defun valid-model-sort-form-p (form)
  (cond
    ((sexpr-atom-p form)
     (member (sexpr-val form) '("Int" "Real" "Bool") :test #'string=))
    ((and (sexpr-list-p form)
          (= (length (sexpr-val form)) 3)
          (sexpr-atom= (first (sexpr-val form)) "_")
          (sexpr-atom= (second (sexpr-val form)) "BitVec")
          (sexpr-atom-p (third (sexpr-val form)))
          (decimal-digits-p (sexpr-val (third (sexpr-val form)))))
     (let ((ws (sexpr-val (third (sexpr-val form)))))
       (and (<= (length ws) 16)
            (<= 1 (parse-integer ws) +max-bitvec-width+))))
    (t nil)))

(defun parse-model-decimal-atom (form)
  (unless (sexpr-atom-p form)
    (return-from parse-model-decimal-atom (values nil nil nil nil)))
  (let* ((s (sexpr-val form))
         (dot (position #\. s :test #'char=)))
    (unless dot
      (return-from parse-model-decimal-atom (values nil nil nil nil)))
    (when (position #\. s :start (1+ dot) :test #'char=)
      (return-from parse-model-decimal-atom (values nil nil nil "malformed decimal model value")))
    (let ((int-part (subseq s 0 dot))
          (frac-part (subseq s (1+ dot))))
      (unless (and (decimal-digits-p int-part) (decimal-digits-p frac-part))
        (return-from parse-model-decimal-atom (values nil nil nil "malformed decimal model value")))
      (when (> (+ (length int-part) (length frac-part)) +max-bigint-digits+)
        (return-from parse-model-decimal-atom (values nil nil nil "decimal model value exceeds digit cap")))
      (let* ((int-val (parse-integer int-part))
             (frac-val (parse-integer frac-part))
             (scale (expt 10 (length frac-part)))
             (num (+ (* int-val scale) frac-val))
             (g (gcd num scale)))
        (values (/ num g) (/ scale g) t nil)))))

(defun parse-model-num (form)
  (multiple-value-bind (iv ok) (parse-model-int form)
    (when ok
      (return-from parse-model-num (values iv 1 t nil))))
  (multiple-value-bind (num den ok err) (parse-model-decimal-atom form)
    (when err
      (return-from parse-model-num (values nil nil nil err)))
    (when ok
      (return-from parse-model-num (values num den t nil))))
  (when (and (sexpr-list-p form)
             (= (length (sexpr-val form)) 2)
             (sexpr-atom= (first (sexpr-val form)) "-"))
    (multiple-value-bind (num den ok err) (parse-model-decimal-atom (second (sexpr-val form)))
      (when err
        (return-from parse-model-num (values nil nil nil err)))
      (when ok
        (return-from parse-model-num (values (- num) den t nil)))))
  (values nil nil nil "unsupported rational model value"))

(defun make-rat-ax (num den)
  (when (zerop den)
    (return-from make-rat-ax (values nil "zero denominator in rational model value")))
  (when (minusp den)
    (setf num (- num) den (- den)))
  (let* ((g (gcd num den))
         (rnum (/ num g))
         (rden (/ den g)))
    (when (or (and (not (axv:int64-p rnum))
                   (> (length (format nil "~D" (abs rnum))) +max-bigint-digits+))
              (and (not (axv:int64-p rden))
                   (> (length (format nil "~D" rden)) +max-bigint-digits+)))
      (return-from make-rat-ax (values nil "rational model value exceeds digit cap")))
    (values (axv:ax-vec-of (axv:kw "rat")
                           (integer-to-ax-repr rnum)
                           (integer-to-ax-repr rden))
            nil)))

(defun parse-model-value (form)
  (cond
    ((sexpr-atom= form "true") (values axv:+true+ nil))
    ((sexpr-atom= form "false") (values axv:+false+ nil))
    ((sexpr-atom-p form)
     (let ((s (sexpr-val form)))
       (cond
         ((decimal-digits-p s)
          (when (> (length s) +max-bigint-digits+)
            (return-from parse-model-value (values nil "integer model value exceeds digit cap")))
          (values (integer-to-ax-repr (parse-integer s)) nil))
         ((position #\. s :test #'char=)
          (multiple-value-bind (num den ok err) (parse-model-decimal-atom form)
            (cond
              (err (values nil err))
              (ok (make-rat-ax num den))
              (t (values nil (format nil "unsupported model atom: ~A" s))))))
         ((axv:str-starts-with-p s "#x")
          (let ((hex (subseq s 2)))
            (unless (and (hex-digits-p hex) (<= (* 4 (length hex)) +max-bitvec-width+))
              (return-from parse-model-value (values nil "invalid hex bitvector value")))
            (values (axv:ax-vec-of (axv:kw "bv")
                                   (integer-to-ax-repr (parse-integer hex :radix 16))
                                   (axv:make-ax-int (* 4 (length hex))))
                    nil)))
         ((axv:str-starts-with-p s "#b")
          (let ((bits (subseq s 2)))
            (unless (and (bin-digits-p bits) (<= (length bits) +max-bitvec-width+))
              (return-from parse-model-value (values nil "invalid binary bitvector value")))
            (values (axv:ax-vec-of (axv:kw "bv")
                                   (integer-to-ax-repr (parse-integer bits :radix 2))
                                   (axv:make-ax-int (length bits)))
                    nil)))
         (t (values nil (format nil "unsupported model atom: ~A" s))))))
    ((sexpr-list-p form)
     (let ((elems (sexpr-val form)))
       (cond
         ((null elems) (values nil "empty model value list"))
         ;; Reject lambda / as-array explicitly
         ((or (sexpr-atom= (first elems) "lambda")
              (sexpr-atom= (first elems) "as-array"))
          (values nil (format nil "unsupported model value form: ~A" (sexpr-val (first elems)))))
         ;; Unary negation: (- n), (- d.d), or (- (/ a b))
         ((and (= (length elems) 2) (sexpr-atom= (first elems) "-"))
          (let ((inner (second elems)))
            (multiple-value-bind (iv ok) (parse-model-int inner)
              (cond
                (ok
                 (when (> (length (format nil "~D" (abs iv))) +max-bigint-digits+)
                   (return-from parse-model-value (values nil "integer model value exceeds digit cap")))
                 (values (integer-to-ax-repr (- iv)) nil))
                ((and (sexpr-atom-p inner) (position #\. (sexpr-val inner) :test #'char=))
                 (multiple-value-bind (num den dok derr) (parse-model-decimal-atom inner)
                   (cond
                     (derr (values nil derr))
                     (dok (make-rat-ax (- num) den))
                     (t (values nil "unsupported negation in model value")))))
                ((and (sexpr-list-p inner)
                      (= (length (sexpr-val inner)) 3)
                      (sexpr-atom= (first (sexpr-val inner)) "/"))
                 (multiple-value-bind (rv rerr) (parse-model-value inner)
                   (if rerr
                       (values nil rerr)
                       (let* ((items (axv:ax-vec-items rv))
                              (num (eval-const-int-arg (svref items 1) "rat"))
                              (den (eval-const-int-arg (svref items 2) "rat")))
                         (make-rat-ax (- num) den)))))
                (t (values nil "unsupported negation in model value"))))))
         ;; Rational: (/ a b) with integer or decimal (optionally negated) operands
         ((and (= (length elems) 3) (sexpr-atom= (first elems) "/"))
          (multiple-value-bind (n1 d1 ok1 err1) (parse-model-num (second elems))
            (when err1 (return-from parse-model-value (values nil err1)))
            (multiple-value-bind (n2 d2 ok2 err2) (parse-model-num (third elems))
              (when err2 (return-from parse-model-value (values nil err2)))
              (if (and ok1 ok2)
                  (make-rat-ax (* n1 d2) (* d1 n2))
                  (values nil "unsupported rational model value")))))
         ;; Edge-case rational: (a / b)
         ((and (= (length elems) 3) (sexpr-atom= (second elems) "/"))
          (multiple-value-bind (n1 d1 ok1 err1) (parse-model-num (first elems))
            (when err1 (return-from parse-model-value (values nil err1)))
            (multiple-value-bind (n2 d2 ok2 err2) (parse-model-num (third elems))
              (when err2 (return-from parse-model-value (values nil err2)))
              (if (and ok1 ok2)
                  (make-rat-ax (* n1 d2) (* d1 n2))
                  (values nil "unsupported rational model value")))))
         ;; Indexed bitvector: (_ bvN w)
         ((and (= (length elems) 3)
               (sexpr-atom= (first elems) "_")
               (sexpr-atom-p (second elems))
               (axv:str-starts-with-p (sexpr-val (second elems)) "bv")
               (decimal-digits-p (subseq (sexpr-val (second elems)) 2))
               (sexpr-atom-p (third elems))
               (decimal-digits-p (sexpr-val (third elems))))
          (let ((digits (subseq (sexpr-val (second elems)) 2))
                (wdigits (sexpr-val (third elems))))
            (when (or (> (length digits) +max-bigint-digits+) (> (length wdigits) 16))
              (return-from parse-model-value (values nil "bitvector literal exceeds cap")))
            (let ((bv-val (parse-integer digits))
                  (width (parse-integer wdigits)))
              (unless (and (<= 1 width +max-bitvec-width+) (< bv-val (expt 2 width)))
                (return-from parse-model-value (values nil "invalid indexed bitvector value")))
              (values (axv:ax-vec-of (axv:kw "bv")
                                     (integer-to-ax-repr bv-val)
                                     (axv:make-ax-int width))
                      nil))))
         (t (values nil "unsupported compound model value")))))
    (t (values nil "unsupported model value token"))))

(defun z3-total-div-helper-p (raw-name params-form ret-sort-form)
  (let ((expected-sort (cond
                         ((string= raw-name "/0") "Real")
                         ((or (string= raw-name "div0") (string= raw-name "mod0")) "Int")
                         (t nil))))
    (and expected-sort
         (sexpr-list-p params-form)
         (= (length (sexpr-val params-form)) 2)
         (let ((p1 (first (sexpr-val params-form)))
               (p2 (second (sexpr-val params-form))))
           (and (sexpr-list-p p1) (= (length (sexpr-val p1)) 2)
                (sexpr-atom-p (first (sexpr-val p1)))
                (plusp (length (sexpr-val (first (sexpr-val p1)))))
                (sexpr-atom= (second (sexpr-val p1)) expected-sort)
                (sexpr-list-p p2) (= (length (sexpr-val p2)) 2)
                (sexpr-atom-p (first (sexpr-val p2)))
                (plusp (length (sexpr-val (first (sexpr-val p2)))))
                (sexpr-atom= (second (sexpr-val p2)) expected-sort)
                (string/= (sexpr-val (first (sexpr-val p1)))
                          (sexpr-val (first (sexpr-val p2))))))
         (sexpr-atom= ret-sort-form expected-sort))))

(defun model-fail (msg)
  (axv:ax-map-of "ok" axv:+false+
                 "status" (axv:kw "operational")
                 "reason" (axv:kw "malformed-model")
                 "model" axv:+nil+
                 "error" (axv:make-ax-str msg)))

(defun parse-model (text &optional sym-map)
  (multiple-value-bind (forms err) (parse-smt-sexprs text)
    (when err (return-from parse-model (model-fail err)))
    (when (some #'sexpr-error-form-p forms)
      (return-from parse-model (model-fail "solver returned error in model response")))
    (unless (and (= (length forms) 1) (sexpr-list-p (first forms)))
      (return-from parse-model (model-fail "expected single model S-expression")))
    (let* ((top (sexpr-val (first forms)))
           (defs (cond
                   ((and (consp top) (sexpr-atom= (first top) "model")) (rest top))
                   (t top)))
           (seen-names nil)
           (pairs nil))
      (dolist (entry defs)
        (unless (and (sexpr-list-p entry)
                     (= (length (sexpr-val entry)) 5)
                     (sexpr-atom= (first (sexpr-val entry)) "define-fun")
                     (sexpr-atom-p (second (sexpr-val entry)))
                     (sexpr-list-p (third (sexpr-val entry)))
                     (valid-model-sort-form-p (fourth (sexpr-val entry))))
          (return-from parse-model (model-fail "malformed or unsupported define-fun in model")))
        (let* ((raw-name (sexpr-val (second (sexpr-val entry))))
               (params-form (third (sexpr-val entry)))
               (ret-sort-form (fourth (sexpr-val entry)))
               (val-form (fifth (sexpr-val entry))))
          (when (member raw-name seen-names :test #'string=)
            (return-from parse-model (model-fail "duplicate define-fun in model")))
          (push raw-name seen-names)
          (cond
            ((z3-total-div-helper-p raw-name params-form ret-sort-form)
             nil)
            ((not (null (sexpr-val params-form)))
             (return-from parse-model (model-fail "malformed or unsupported define-fun in model")))
            (t
             (multiple-value-bind (val verr) (parse-model-value val-form)
               (when verr (return-from parse-model (model-fail verr)))
               (let ((mapped (when (and sym-map (axv:ax-map-p sym-map))
                               (axv:ax-map-get-str sym-map raw-name))))
                 (cond
                   ((and mapped (axv:ax-str-p mapped))
                    (push (cons mapped val) pairs))
                   ((and sym-map (axv:ax-map-p sym-map)
                         (or (axv:str-starts-with-p raw-name "_s")
                             (axv:str-starts-with-p raw-name "f_")))
                    nil)
                   (t
                    (push (cons (axv:make-ax-str raw-name) val) pairs)))))))))
      (axv:ax-map-of "ok" axv:+true+
                     "status" (axv:kw "ok")
                     "reason" axv:+nil+
                     "model" (axv:pairs->ax-map
                              (sort pairs #'axc:utf16< :key (lambda (p) (axv:ax-str-val (car p)))))
                     "error" axv:+nil+))))

;;; ------------------------------------------------------------------
;;; Authoritative S1 Decision Table & Suite Precedence

(defun verdict-exit-code (verdict-str)
  (cond
    ((string= verdict-str "allow") 0)
    ((string= verdict-str "deny") 2)
    ((string= verdict-str "defer") 3)
    ((string= verdict-str "operational") 5)
    ((string= verdict-str "continue") nil)
    (t (axv:invalid! (format nil "Unknown verdict: ~A" verdict-str) nil))))

(defun make-classification (verdict-str reason-str &optional model)
  (let ((ec (verdict-exit-code verdict-str)))
    (axv:ax-map-of "verdict" (axv:kw verdict-str)
                   "reason" (axv:kw reason-str)
                   "exit-code" (if ec (axv:make-ax-int ec) axv:+nil+)
                   "model" (or model axv:+nil+))))

(defun operational-reason-for-status (status-str explicit-reason)
  (cond
    (explicit-reason explicit-reason)
    ((string= status-str "solver-timeout") "solver-timeout")
    ((string= status-str "process-timeout") "process-timeout")
    ((string= status-str "output-cap") "output-cap")
    ((string= status-str "malformed") "malformed-solver-output")
    ((string= status-str "nondeterministic-solver") "nondeterministic-solver")
    ((string= status-str "error") "solver-error")
    (t status-str)))

(defun classify-query-outcome (kind phase outcome &key reason model)
  (let* ((kind-str (normalize-kw-name kind "classify-query-outcome kind"))
         (phase-str (normalize-kw-name phase "classify-query-outcome phase"))
         (explicit-reason (when reason (normalize-kw-name reason "classify-query-outcome reason")))
         (status-str nil)
         (eff-model (or model axv:+nil+))
         (followup-mismatch nil))
    (unless (member kind-str '("proof" "witness" "mutant") :test #'string=)
      (axv:invalid! (format nil "Unknown declaration kind: ~A" kind-str) nil))
    (unless (member phase-str '("premise" "negated-conclusion" "witness") :test #'string=)
      (axv:invalid! (format nil "Unknown check phase: ~A" phase-str) nil))
    (if (axv:ax-map-p outcome)
        (let* ((st (kw-name-of-maybe (axv:ax-map-get-kw outcome "status")))
               (raw-st (opt-str-val (axv:ax-map-get-kw outcome "raw-status")))
               (fup-st (opt-str-val (axv:ax-map-get-kw outcome "followup-status")))
               (om (axv:ax-map-get-kw outcome "model")))
          (setf status-str st)
          (when (and om (not (axv:ax-nil-p om)) (axv:ax-nil-p eff-model))
            (setf eff-model om))
          (when (and fup-st (member st '("sat" "unsat" "unknown") :test #'string=)
                     (string/= (or raw-st st) fup-st))
            (setf followup-mismatch t)))
        (setf status-str (normalize-kw-name outcome "classify-query-outcome outcome")))
    (when (or followup-mismatch
              (string= status-str "nondeterministic-solver")
              (string= (or explicit-reason "") "nondeterministic-solver"))
      (return-from classify-query-outcome
        (make-classification "operational" "nondeterministic-solver")))
    (when (member status-str '("solver-timeout" "process-timeout" "output-cap" "error" "malformed")
                  :test #'string=)
      (return-from classify-query-outcome
        (make-classification "operational" (operational-reason-for-status status-str explicit-reason))))
    (when (string= status-str "unknown")
      (return-from classify-query-outcome
        (make-classification "defer" (or explicit-reason "solver-unknown"))))
    (unless (or (string= status-str "sat") (string= status-str "unsat"))
      (axv:invalid! (format nil "Unknown solver outcome status: ~A" status-str) nil))
    (when (and (string= status-str "sat")
               (string= (or explicit-reason "") "malformed-model"))
      (return-from classify-query-outcome
        (make-classification "operational" "malformed-model")))
    (cond
      ((and (string= kind-str "proof") (string= phase-str "premise"))
       (if (string= status-str "sat")
           (make-classification "continue" "premise-sat" eff-model)
           (make-classification "deny" "vacuous-premise")))
      ((and (string= kind-str "proof") (string= phase-str "negated-conclusion"))
       (if (string= status-str "unsat")
           (make-classification "allow" "proved")
           (make-classification "deny" "counterexample-found" eff-model)))
      ((and (string= kind-str "witness") (string= phase-str "witness"))
       (if (string= status-str "sat")
           (make-classification "allow" "witness-sat" eff-model)
           (make-classification "deny" "unreachable-witness")))
      ((and (string= kind-str "mutant") (string= phase-str "premise"))
       (if (string= status-str "sat")
           (make-classification "continue" "premise-sat" eff-model)
           (make-classification "deny" "vacuous-premise")))
      ((and (string= kind-str "mutant") (string= phase-str "negated-conclusion"))
       (if (string= status-str "sat")
           (make-classification "allow" "mutant-falsified" eff-model)
           (make-classification "deny" "mutant-survived")))
      (t (axv:invalid! (format nil "Invalid (kind=~A, phase=~A) combination" kind-str phase-str) nil)))))

(defun verdict-precedence (v-str)
  ;; Higher wins: :deny (2) > :operational (5) > :defer (3) > :allow (0)
  (cond
    ((string= v-str "deny") 4)
    ((string= v-str "operational") 3)
    ((string= v-str "defer") 2)
    ((string= v-str "allow") 1)
    (t (axv:invalid! (format nil "Invalid verdict in aggregate-verdicts: ~A" v-str) nil))))

(defun extract-verdict-str (item)
  (cond
    ((axv:ax-map-p item)
     (let ((v (or (axv:ax-map-get-kw item "verdict")
                  (axv:ax-map-get-kw item "result"))))
       (normalize-kw-name v "aggregate-verdicts entry")))
    (t (normalize-kw-name item "aggregate-verdicts entry"))))

(defun aggregate-verdicts (verdicts)
  (let ((items (cond
                 ((null verdicts) nil)
                 ((listp verdicts) verdicts)
                 ((axv:ax-vec-p verdicts) (coerce (axv:ax-vec-items verdicts) 'list))
                 (t (axv:invalid! "aggregate-verdicts expects a list or vector" nil))))
        (best "allow")
        (best-rank 1))
    (dolist (item items)
      (let* ((vs (extract-verdict-str item))
             (rank (verdict-precedence vs)))
        (when (> rank best-rank)
          (setf best vs best-rank rank))))
    (axv:kw best)))

;;; ------------------------------------------------------------------
;;; Pure Suite Evaluator

(defun resolve-solve-result (query raw-res)
  (unless (axv:ax-map-p raw-res)
    (return-from resolve-solve-result
      (values "malformed" "malformed-solver-output" nil nil nil nil nil "solve-fn must return ax-map")))
  (let* ((st (kw-name-of-maybe (axv:ax-map-get-kw raw-res "status")))
         (raw-st (opt-str-val (axv:ax-map-get-kw raw-res "raw-status")))
         (fup-st (opt-str-val (axv:ax-map-get-kw raw-res "followup-status")))
         (reason-unk (opt-str-val (axv:ax-map-get-kw raw-res "reason-unknown")))
         (model (axv:ax-map-get-kw raw-res "model"))
         (model-raw (opt-str-val (axv:ax-map-get-kw raw-res "model-raw")))
         (err-str (opt-str-val (axv:ax-map-get-kw raw-res "error")))
         (extract-p (axv:ax-truthy-p (axv:ax-map-get-kw query "extract-model?")))
         (sym-map (axv:ax-map-get-kw query "sym-map")))
    (unless (member st '("sat" "unsat" "unknown" "solver-timeout" "process-timeout"
                         "output-cap" "error" "malformed" "nondeterministic-solver")
                    :test #'string=)
      (return-from resolve-solve-result
        (values "malformed" "malformed-solver-output" raw-st fup-st reason-unk nil "invalid solver status")))
    (when (and fup-st (member st '("sat" "unsat" "unknown") :test #'string=)
               (string/= (or raw-st st) fup-st))
      (return-from resolve-solve-result
        (values "nondeterministic-solver" "nondeterministic-solver" raw-st fup-st reason-unk nil
                (or err-str "followup check-sat status disagreed with first run"))))
    ;; If unknown reports timeout in :reason-unknown, upgrade to solver-timeout
    (when (and (string= st "unknown") reason-unk)
      (let ((low (axv:str-lower reason-unk)))
        (when (or (search "timeout" low :test #'char=)
                  (string= low "canceled")
                  (string= low "cancelled"))
          (return-from resolve-solve-result
            (values "solver-timeout" "solver-timeout" raw-st fup-st reason-unk nil
                    (or err-str reason-unk))))))
    ;; On sat with model extraction requested, verify/parse model fail-closed
    (when (and (string= st "sat") extract-p)
      (cond
        ((and err-str (or (null model) (axv:ax-nil-p model)))
         (return-from resolve-solve-result
           (values "sat" "malformed-model" raw-st fup-st reason-unk nil err-str)))
        ((and (or (null model) (axv:ax-nil-p model)) model-raw)
         (let ((parsed (parse-model model-raw sym-map)))
           (if (axv:ax-truthy-p (axv:ax-map-get-kw parsed "ok"))
               (setf model (axv:ax-map-get-kw parsed "model"))
               (return-from resolve-solve-result
                 (values "sat" "malformed-model" raw-st fup-st reason-unk nil
                         (opt-str-val (axv:ax-map-get-kw parsed "error"))))))))
      (when (and (axv:kw-is (axv:ax-map-get-kw query "phase") nil "premise")
                 (not (axv:ax-map-p model)))
        (return-from resolve-solve-result
          (values "sat" "malformed-model" raw-st fup-st reason-unk nil
                  (or err-str "missing premise witness model")))))
    (values st nil raw-st fup-st reason-unk (if (and model (not (axv:ax-nil-p model))) model axv:+nil+) err-str)))

(defun attach-decl-completeness-fields (report compiled premise-witness)
  (let ((out report))
    (when (getf compiled :assumptions)
      (setf out (axv:ax-map-assoc-kw out "assumptions" (getf compiled :assumptions))))
    (when (getf compiled :premise-witness-p)
      (setf out (axv:ax-map-assoc-kw out "premise-witness" (or premise-witness axv:+nil+))))
    out))

(defun evaluate-suite (suite &key solve-fn z3-version blob-digests timeout-ms admission-p)
  (let* ((norm-suite (validate-suite! suite))
         (suite-defs (suite-defs-value norm-suite))
         (norm-ver (normalize-opt-z3-version z3-version))
         (canon-blobs (normalize-blob-digests blob-digests))
         (suite-timeout (or (normalize-opt-timeout-ms timeout-ms)
                            (when (axv:ax-map-contains-kw? norm-suite "timeout-ms")
                              (axv:ax-int-val (axv:ax-map-get-kw norm-suite "timeout-ms")))))
         (s-digest (suite-digest norm-suite
                                 :z3-version norm-ver
                                 :blob-digests canon-blobs
                                 :timeout-ms suite-timeout))
         (suite-id (if (axv:ax-map-contains-kw? norm-suite "id")
                       (axv:ax-map-get-kw norm-suite "id")
                       axv:+nil+))
         (decls-arr (axv:ax-vec-items (axv:ax-map-get-kw norm-suite "declarations"))))
    ;; S7: unpinned admission gate cannot reach :allow
    (when (and admission-p (null norm-ver))
      (let* ((decl-reports
               (axv:seq->ax-vec
                (loop for d across decls-arr
                      for compiled = (compile-declaration-ir d :suite-defs suite-defs)
                      for eff-t = (or (getf compiled :timeout-ms) suite-timeout)
                      for queries = (compile-queries-from-ir compiled :timeout-ms eff-t)
                      for d-dig = (declaration-digest-from-ir compiled :z3-version nil :timeout-ms eff-t)
                      for sd-map = (axv:pairs->ax-map
                                    (mapcar (lambda (q)
                                              (cons (axv:ax-map-get-kw q "phase")
                                                    (axv:ax-map-get-kw q "script-digest")))
                                            queries))
                      collect (attach-decl-completeness-fields
                               (axv:ax-map-of "id" (axv:make-ax-str (getf compiled :id))
                                              "kind" (getf compiled :kind)
                                              "declaration-digest" (axv:make-ax-str d-dig)
                                              "z3-version" axv:+nil+
                                              "verdict" (axv:kw "defer")
                                              "reason" (axv:kw "unpinned-solver")
                                              "exit-code" (axv:make-ax-int 3)
                                              "model" axv:+nil+
                                              "script-digests" sd-map
                                              "phases" (axv:ax-vec-of))
                               compiled nil))))
             (rep-digest (axc:digest
                          (axv:ax-map-of "suite-digest" (axv:make-ax-str s-digest)
                                         "verdict" (axv:kw "defer")
                                         "exit-code" (axv:make-ax-int 3)
                                         "reason" (axv:kw "unpinned-solver")
                                         "z3-version" axv:+nil+
                                         "blob-digests" canon-blobs
                                         "declarations" decl-reports))))
        (return-from evaluate-suite
          (axv:ax-map-of "mode" (axv:kw "formal-proof")
                         "id" suite-id
                         "verdict" (axv:kw "defer")
                         "exit-code" (axv:make-ax-int 3)
                         "reason" (axv:kw "unpinned-solver")
                         "z3-version" axv:+nil+
                         "version-state" (axv:kw "unpinned")
                         "blob-digests" canon-blobs
                         "suite-digest" (axv:make-ax-str s-digest)
                         "declarations" decl-reports
                         "digest" (axv:make-ax-str rep-digest)))))
    (unless (functionp solve-fn)
      (axv:operational! "Missing solve-fn for formal proof evaluation"
                        (axv:ax-map-of "reason" (axv:kw "missing-solver"))))
    (let* ((decl-reports-list
             (loop for d across decls-arr
                   for compiled = (compile-declaration-ir d :suite-defs suite-defs)
                   for eff-t = (or (getf compiled :timeout-ms) suite-timeout)
                   for queries = (compile-queries-from-ir compiled :timeout-ms eff-t)
                   for d-dig = (declaration-digest-from-ir compiled :z3-version norm-ver :timeout-ms eff-t)
                   for sd-map = (axv:pairs->ax-map
                                 (mapcar (lambda (q)
                                           (cons (axv:ax-map-get-kw q "phase")
                                                 (axv:ax-map-get-kw q "script-digest")))
                                         queries))
                   collect
                   (let ((phase-reports nil)
                         (final-cls nil)
                         (premise-witness nil))
                     (dolist (q queries)
                       (let* ((raw-res (funcall solve-fn q))
                              (phase-kw (axv:ax-map-get-kw q "phase"))
                              (exp-kw (axv:ax-map-get-kw q "expected"))
                              (sdig (axv:ax-map-get-kw q "script-digest")))
                         (multiple-value-bind (st reason-override raw-st fup-st reason-unk model err-str)
                             (resolve-solve-result q raw-res)
                           (when (and (getf compiled :premise-witness-p)
                                      (axv:kw-is phase-kw nil "premise")
                                      (string= st "sat")
                                      (null reason-override)
                                      (axv:ax-map-p model))
                             (setf premise-witness model))
                           (let* ((cls (classify-query-outcome (getf compiled :kind)
                                                               phase-kw
                                                               st
                                                               :reason reason-override
                                                               :model model))
                                  (v-kw (axv:ax-map-get-kw cls "verdict")))
                             (push (axv:ax-map-of "phase" phase-kw
                                                  "expected" exp-kw
                                                  "script-digest" sdig
                                                  "status" (axv:kw st)
                                                  "raw-status" (opt-ax-str raw-st)
                                                  "followup-status" (opt-ax-str fup-st)
                                                  "reason-unknown" (opt-ax-str reason-unk)
                                                  "verdict" v-kw
                                                  "reason" (axv:ax-map-get-kw cls "reason")
                                                  "exit-code" (axv:ax-map-get-kw cls "exit-code")
                                                  "model" (axv:ax-map-get-kw cls "model")
                                                  "error" (opt-ax-str err-str))
                                   phase-reports)
                             (setf final-cls cls)
                             (unless (axv:kw-is v-kw nil "continue")
                               (return))))))
                     (attach-decl-completeness-fields
                      (axv:ax-map-of "id" (axv:make-ax-str (getf compiled :id))
                                     "kind" (getf compiled :kind)
                                     "declaration-digest" (axv:make-ax-str d-dig)
                                     "z3-version" (if norm-ver (axv:make-ax-str norm-ver) axv:+nil+)
                                     "verdict" (axv:ax-map-get-kw final-cls "verdict")
                                     "reason" (axv:ax-map-get-kw final-cls "reason")
                                     "exit-code" (axv:ax-map-get-kw final-cls "exit-code")
                                     "model" (axv:ax-map-get-kw final-cls "model")
                                     "script-digests" sd-map
                                     "phases" (axv:seq->ax-vec (nreverse phase-reports)))
                      compiled premise-witness))))
           (decl-reports (axv:seq->ax-vec decl-reports-list))
           (agg-verdict (aggregate-verdicts decl-reports-list))
           (agg-vstr (axv:kw-full-name agg-verdict))
           (agg-exit (verdict-exit-code agg-vstr))
           (rep-digest (axc:digest
                        (axv:ax-map-of "suite-digest" (axv:make-ax-str s-digest)
                                       "verdict" agg-verdict
                                       "exit-code" (axv:make-ax-int agg-exit)
                                       "z3-version" (if norm-ver (axv:make-ax-str norm-ver) axv:+nil+)
                                       "blob-digests" canon-blobs
                                       "declarations" decl-reports))))
      (axv:ax-map-of "mode" (axv:kw "formal-proof")
                     "id" suite-id
                     "verdict" agg-verdict
                     "exit-code" (axv:make-ax-int agg-exit)
                     "reason" axv:+nil+
                     "z3-version" (if norm-ver (axv:make-ax-str norm-ver) axv:+nil+)
                     "version-state" (axv:kw (if norm-ver "pinned" "unpinned"))
                     "blob-digests" canon-blobs
                     "suite-digest" (axv:make-ax-str s-digest)
                     "declarations" decl-reports
                     "digest" (axv:make-ax-str rep-digest)))))

;;; ------------------------------------------------------------------
;;; Offline S6(b) Evidence Verifier

(defun extract-evidence-script-digests (evidence)
  (cond
    ((axv:ax-map-contains-kw? evidence "script-digests")
     (let ((sd (axv:ax-map-get-kw evidence "script-digests")))
       (unless (axv:ax-map-p sd)
         (axv:invalid! "evidence :script-digests must be a map"
                       (axv:ax-map-of "reason" (axv:kw "malformed-evidence"))))
       (let ((pairs nil))
         (loop for (k . v) across (axv:ax-map-entries sd)
               for ks = (normalize-kw-name k "evidence script-digests phase")
               for vs = (if (axv:ax-str-p v) (axv:ax-str-val v) nil)
               do (unless (and (member ks '("premise" "negated-conclusion" "witness") :test #'string=)
                               (axv:digest-str-p vs))
                    (axv:invalid! "Malformed phase or digest in evidence :script-digests"
                                  (axv:ax-map-of "reason" (axv:kw "malformed-evidence"))))
                  (push (cons (axv:kw ks) (axv:make-ax-str vs)) pairs))
         (axv:pairs->ax-map pairs :reject-duplicates t))))
    ((axv:ax-map-contains-kw? evidence "phases")
     (let ((ph (axv:ax-map-get-kw evidence "phases")))
       (unless (axv:ax-vec-p ph)
         (axv:invalid! "evidence :phases must be a vector"
                       (axv:ax-map-of "reason" (axv:kw "malformed-evidence"))))
       (let ((pairs nil))
         (loop for item across (axv:ax-vec-items ph)
               do (unless (and (axv:ax-map-p item)
                               (axv:ax-map-contains-kw? item "phase")
                               (axv:ax-map-contains-kw? item "script-digest"))
                    (axv:invalid! "Each evidence phase must carry :phase and :script-digest"
                                  (axv:ax-map-of "reason" (axv:kw "malformed-evidence"))))
                  (let ((ks (normalize-kw-name (axv:ax-map-get-kw item "phase") "evidence phase"))
                        (vs (let ((dv (axv:ax-map-get-kw item "script-digest")))
                              (if (axv:ax-str-p dv) (axv:ax-str-val dv) nil))))
                    (unless (and (member ks '("premise" "negated-conclusion" "witness") :test #'string=)
                                 (axv:digest-str-p vs))
                      (axv:invalid! "Malformed phase or digest in evidence :phases"
                                    (axv:ax-map-of "reason" (axv:kw "malformed-evidence"))))
                    (push (cons (axv:kw ks) (axv:make-ax-str vs)) pairs)))
         (axv:pairs->ax-map pairs :reject-duplicates t))))
    (t (axv:invalid! "evidence must include :script-digests or :phases"
                     (axv:ax-map-of "reason" (axv:kw "malformed-evidence"))))))

(defun default-evidence-reason (v-str)
  (cond
    ((string= v-str "allow") "evidence-verified")
    ((string= v-str "deny") "evidence-deny")
    ((string= v-str "defer") "evidence-defer")
    ((string= v-str "operational") "evidence-operational")
    (t "evidence-verified")))

(defun verify-proof-evidence (decl evidence &key expected-z3-version timeout-ms suite-defs)
  (let* ((eff-suite-defs (when (and suite-defs (not (axv:ax-nil-p suite-defs)))
                           (compile-defs-standalone! suite-defs "suite :defs")
                           suite-defs))
         (compiled (compile-declaration-ir decl :suite-defs eff-suite-defs))
         (norm-expected (normalize-opt-z3-version expected-z3-version)))
    (unless (axv:ax-map-p evidence)
      (axv:invalid! "Proof evidence must be a map"
                    (axv:ax-map-of "reason" (axv:kw "malformed-evidence"))))
    (unless (axv:ax-map-contains-kw? evidence "declaration-digest")
      (axv:invalid! "Proof evidence missing :declaration-digest"
                    (axv:ax-map-of "reason" (axv:kw "malformed-evidence"))))
    (unless (axv:ax-map-contains-kw? evidence "verdict")
      (axv:invalid! "Proof evidence missing :verdict"
                    (axv:ax-map-of "reason" (axv:kw "malformed-evidence"))))
    (let* ((dd-val (axv:ax-map-get-kw evidence "declaration-digest"))
           (dd-str (if (axv:ax-str-p dd-val) (axv:ax-str-val dd-val) nil))
           (v-str (normalize-kw-name (axv:ax-map-get-kw evidence "verdict") "evidence verdict"))
           (ev-ver (if (axv:ax-map-contains-kw? evidence "z3-version")
                       (normalize-opt-z3-version (axv:ax-map-get-kw evidence "z3-version"))
                       nil))
           (ev-sd-map (extract-evidence-script-digests evidence))
           (ev-reason (when (axv:ax-map-contains-kw? evidence "reason")
                        (let ((rv (axv:ax-map-get-kw evidence "reason")))
                          (unless (axv:ax-nil-p rv)
                            (normalize-kw-name rv "evidence reason")))))
           (ev-model (if (axv:ax-map-contains-kw? evidence "model")
                         (let ((mv (axv:ax-map-get-kw evidence "model")))
                           (unless (or (axv:ax-nil-p mv) (axv:ax-map-p mv))
                             (axv:invalid! "evidence :model must be a map or nil"
                                           (axv:ax-map-of "reason" (axv:kw "malformed-evidence"))))
                           mv)
                         axv:+nil+))
           (ev-prem-wit (if (axv:ax-map-contains-kw? evidence "premise-witness")
                            (let ((pwv (axv:ax-map-get-kw evidence "premise-witness")))
                              (unless (or (axv:ax-nil-p pwv) (axv:ax-map-p pwv))
                                (axv:invalid! "evidence :premise-witness must be a map or nil"
                                              (axv:ax-map-of "reason" (axv:kw "malformed-evidence"))))
                              pwv)
                            axv:+nil+)))
      (unless (axv:digest-str-p dd-str)
        (axv:invalid! "Malformed :declaration-digest in proof evidence"
                      (axv:ax-map-of "reason" (axv:kw "malformed-evidence"))))
      (unless (member v-str '("allow" "deny" "defer" "operational") :test #'string=)
        (axv:invalid! "Invalid :verdict in proof evidence"
                      (axv:ax-map-of "reason" (axv:kw "malformed-evidence"))))
      ;; Missing pin -> :defer :unpinned-solver (exit 3)
      (when (or (null norm-expected) (null ev-ver))
        (return-from verify-proof-evidence
          (axv:ax-map-of "verdict" (axv:kw "defer")
                         "reason" (axv:kw "unpinned-solver")
                         "exit-code" (axv:make-ax-int 3)
                         "z3-version" (if ev-ver (axv:make-ax-str ev-ver) axv:+nil+)
                         "model" axv:+nil+)))
      (let* ((eff-t (or (normalize-opt-timeout-ms timeout-ms) (getf compiled :timeout-ms)))
             (queries (compile-queries-from-ir compiled :timeout-ms eff-t))
             (expected-sd-map (axv:pairs->ax-map
                               (mapcar (lambda (q)
                                         (cons (axv:ax-map-get-kw q "phase")
                                               (axv:ax-map-get-kw q "script-digest")))
                                       queries)))
             (expected-dd (declaration-digest-from-ir compiled
                                                      :z3-version norm-expected
                                                      :timeout-ms eff-t)))
        (when (or (string/= ev-ver norm-expected)
                  (string/= dd-str expected-dd)
                  (not (axv:ax-equal ev-sd-map expected-sd-map)))
          (return-from verify-proof-evidence
            (axv:ax-map-of "verdict" (axv:kw "defer")
                           "reason" (axv:kw "stale-evidence")
                           "exit-code" (axv:make-ax-int 3)
                           "z3-version" (axv:make-ax-str ev-ver)
                           "model" axv:+nil+)))
        (when (and (getf compiled :premise-witness-p)
                   (string= v-str "allow")
                   (not (axv:ax-map-p ev-prem-wit)))
          (axv:invalid! "Proof evidence missing required :premise-witness map for :premise-witness? declaration"
                        (axv:ax-map-of "reason" (axv:kw "missing-premise-witness"))))
        (let ((out (axv:ax-map-of "verdict" (axv:kw v-str)
                                  "reason" (axv:kw (or ev-reason (default-evidence-reason v-str)))
                                  "exit-code" (axv:make-ax-int (verdict-exit-code v-str))
                                  "z3-version" (axv:make-ax-str ev-ver)
                                  "declaration-digest" (axv:make-ax-str expected-dd)
                                  "script-digests" expected-sd-map
                                  "model" ev-model)))
          (when (or (getf compiled :premise-witness-p) (axv:ax-map-p ev-prem-wit))
            (setf out (axv:ax-map-assoc-kw out "premise-witness" ev-prem-wit)))
          (when (getf compiled :assumptions)
            (setf out (axv:ax-map-assoc-kw out "assumptions" (getf compiled :assumptions))))
          out)))))
