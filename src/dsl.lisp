;;;; Pure native Common Lisp project DSL for Axiom (axiom.dsl / #:axdsl).
;;;; Uses only :cl and pure Axiom core packages; zero filesystem, network, or
;;;; process side effects, and zero dynamic host execution.

(in-package #:axiom.dsl)

;;; ------------------------------------------------------------------
;;; Special variables and canonical scalar constants

(defvar *inputs* (axv:pairs->ax-map nil))
(defvar *blobs-supplied-p* nil)

(defparameter +ax-nil+ axv:+nil+)
(defparameter +ax-true+ axv:+true+)
(defparameter +ax-false+ axv:+false+)

(defconstant +max-json-bytes+ 4194304)
(defconstant +max-json-depth+ 64)

;;; ------------------------------------------------------------------
;;; Pure value helpers and strict slash validation

(eval-when (:compile-toplevel :load-toplevel :execute)
  (defun %axv-struct-p (x)
    (or (axv:ax-nil-p x)
        (axv:ax-bool-p x)
        (axv:ax-int-p x)
        (axv:ax-str-p x)
        (axv:ax-kw-p x)
        (axv:ax-sym-p x)
        (axv:ax-vec-p x)
        (axv:ax-list-p x)
        (axv:ax-set-p x)
        (axv:ax-map-p x)))

  (defun %proper-list-p (x)
    (loop for cur = x then (cdr cur)
          do (cond
               ((null cur) (return t))
               ((not (consp cur)) (return nil)))))

  (defun %edn-reader-ws-p (ch)
    (or (char= ch #\Space)
        (char= ch #\Tab)
        (char= ch #\Newline)
        (char= ch #\Return)
        (char= ch #\,)
        (char= ch (code-char #x0B))
        (char= ch (code-char #x0C))))

  (defun %edn-delimiter-p (ch)
    (or (%edn-reader-ws-p ch)
        (member ch '(#\; #\" #\[ #\] #\{ #\} #\( #\) #\\ #\# #\' #\` #\~ #\@ #\^)
                :test #'char=)))

  (defun %validate-edn-token-segment! (s label &key disallow-leading-colon)
    (let ((n (length s)))
      (when (zerop n)
        (axv:invalid! (format nil "~A must be a non-empty string" label) nil))
      (when (and disallow-leading-colon (char= (char s 0) #\:))
        (axv:invalid! (format nil "~A cannot start with ':' (not representable in EDN)" label)
                      (axv:ax-map-of "value" (axv:make-ax-str s))))
      (loop for i from 0 below n
            for ch = (char s i)
            for code = (char-code ch)
            do (when (or (< code #x20) (= code #x7F) (%edn-delimiter-p ch))
                 (axv:invalid! (format nil "~A contains character not representable as an EDN token" label)
                               (axv:ax-map-of "value" (axv:make-ax-str s)))))))

  (defun %split-kw-or-sym-str (s label)
    (unless (and (stringp s) (plusp (length s)))
      (axv:invalid! (format nil "~A must be a non-empty string" label) nil))
    (axv:valid-text! s)
    (when (string= s "/")
      (return-from %split-kw-or-sym-str (values nil "/")))
    (when (or (char= (char s 0) #\/)
              (char= (char s (1- (length s))) #\/))
      (axv:invalid! (format nil "Malformed slash in ~A" label)
                    (axv:ax-map-of "value" (axv:make-ax-str s))))
    (let ((slash (position #\/ s)))
      (if slash
          (progn
            (when (position #\/ s :start (1+ slash))
              (axv:invalid! (format nil "Multiple slashes in ~A" label)
                            (axv:ax-map-of "value" (axv:make-ax-str s))))
            (let ((ns (subseq s 0 slash))
                  (nm (subseq s (1+ slash))))
              (%validate-edn-token-segment! ns label :disallow-leading-colon t)
              (%validate-edn-token-segment! nm label :disallow-leading-colon nil)
              (values ns nm)))
          (progn
            (%validate-edn-token-segment! s label :disallow-leading-colon t)
            (values nil s)))))

  (defun %validate-two-part-name! (ns name label)
    (let ((ns-str (cond
                    ((or (null ns) (axv:ax-nil-p ns)) nil)
                    ((stringp ns) ns)
                    ((axv:ax-str-p ns) (axv:ax-str-val ns))
                    (t (axv:invalid! (format nil "~A namespace must be a string or nil" label) nil))))
          (nm-str (cond
                    ((stringp name) name)
                    ((axv:ax-str-p name) (axv:ax-str-val name))
                    (t (axv:invalid! (format nil "~A name must be a string" label) nil)))))
      (when ns-str
        (axv:valid-text! ns-str)
        (when (or (zerop (length ns-str)) (position #\/ ns-str))
          (axv:invalid! (format nil "Invalid namespace in ~A" label)
                        (axv:ax-map-of "namespace" (axv:make-ax-str ns-str))))
        (%validate-edn-token-segment! ns-str label :disallow-leading-colon t))
      (axv:valid-text! nm-str)
      (when (zerop (length nm-str))
        (axv:invalid! (format nil "Empty name in ~A" label) nil))
      (unless (and (null ns-str) (string= nm-str "/"))
        (when (position #\/ nm-str)
          (axv:invalid! (format nil "Malformed slash in ~A name" label)
                        (axv:ax-map-of "name" (axv:make-ax-str nm-str))))
        (%validate-edn-token-segment! nm-str label :disallow-leading-colon (null ns-str)))
      (values ns-str nm-str))))

(defun %check-edn-keywords! (val)
  (cond
    ((axv:ax-kw-p val)
     (%validate-two-part-name! (axv:ax-kw-ns val) (axv:ax-kw-name val) "keyword"))
    ((axv:ax-vec-p val)
     (loop for it across (axv:ax-vec-items val)
           do (%check-edn-keywords! it)))
    ((axv:ax-set-p val)
     (loop for it across (axv:ax-set-items val)
           do (%check-edn-keywords! it)))
    ((axv:ax-map-p val)
     (loop for pair across (axv:ax-map-entries val)
           do (%check-edn-keywords! (car pair))
              (%check-edn-keywords! (cdr pair)))))
  val)

(defun %cl-keyword->ax-kw (k)
  (let ((down (string-downcase (symbol-name k))))
    (multiple-value-bind (ns nm) (%split-kw-or-sym-str down "keyword")
      (axv:make-kw ns nm))))

(defun %symbol-name->ax-kw (down)
  (multiple-value-bind (ns nm) (%split-kw-or-sym-str down "symbol")
    (axv:make-kw ns nm)))

(defun %rule-or-inv-id->kw (sym)
  (unless (and (symbolp sym) (not (null sym)) (not (eq sym t)))
    (axv:invalid! "Rule or invariant identifier must be a symbol" nil))
  (let ((down (string-downcase (symbol-name sym))))
    (when (or (zerop (length down)) (position #\/ down))
      (axv:invalid! "Invalid rule or invariant identifier"
                    (axv:ax-map-of "id" (axv:make-ax-str down))))
    (%validate-edn-token-segment! down "rule or invariant identifier" :disallow-leading-colon t)
    (axv:make-kw nil down)))

;;; ------------------------------------------------------------------
;;; Core value constructors & ->ax coercion

(defun ax-truthy? (x)
  (not (or (null x)
           (axv:ax-nil-p x)
           (and (axv:ax-bool-p x) (not (axv:ax-bool-val x))))))

(defun bool (x)
  (axv:ax-bool-of (ax-truthy? x)))

(defun kw (&rest args)
  (case (length args)
    (1 (let ((x (first args)))
         (cond
           ((axv:ax-kw-p x)
            (%validate-two-part-name! (axv:ax-kw-ns x) (axv:ax-kw-name x) "keyword")
            x)
           ((stringp x)
            (multiple-value-bind (ns nm) (%split-kw-or-sym-str x "keyword")
              (axv:make-kw ns nm)))
           ((axv:ax-str-p x)
            (multiple-value-bind (ns nm) (%split-kw-or-sym-str (axv:ax-str-val x) "keyword")
              (axv:make-kw ns nm)))
           ((keywordp x) (%cl-keyword->ax-kw x))
           (t (axv:invalid! "kw expects a string, keyword, or (kw ns name)" nil)))))
    (2 (multiple-value-bind (ns nm)
           (%validate-two-part-name! (first args) (second args) "keyword")
         (axv:make-kw ns nm)))
    (t (axv:invalid! "kw expects 1 or 2 arguments" nil))))

(defun sym (&rest args)
  (case (length args)
    (1 (let ((x (first args)))
         (cond
           ((axv:ax-sym-p x) x)
           ((stringp x)
            (multiple-value-bind (ns nm) (%split-kw-or-sym-str x "symbol")
              (axv:make-sym ns nm)))
           ((axv:ax-str-p x)
            (multiple-value-bind (ns nm) (%split-kw-or-sym-str (axv:ax-str-val x) "symbol")
              (axv:make-sym ns nm)))
           ((axv:ax-kw-p x)
            (axv:make-sym (axv:ax-kw-ns x) (axv:ax-kw-name x)))
           (t (axv:invalid! "sym expects a string, keyword, or (sym ns name)" nil)))))
    (2 (multiple-value-bind (ns nm)
           (%validate-two-part-name! (first args) (second args) "symbol")
         (axv:make-sym ns nm)))
    (t (axv:invalid! "sym expects 1 or 2 arguments" nil))))

(defun ->ax (x)
  (cond
    ((%axv-struct-p x) x)
    ((or (null x) (eq x :ax/nil)) axv:+nil+)
    ((or (eq x t) (eq x :ax/true)) axv:+true+)
    ((eq x :ax/false) axv:+false+)
    ((integerp x) (axv:make-ax-int x))
    ((stringp x) (axv:make-ax-str x))
    ((keywordp x) (%cl-keyword->ax-kw x))
    ((simple-vector-p x)
     (axv:seq->ax-vec (loop for item across x collect (->ax item))))
    (t (axv:invalid! "Unsupported Common Lisp value for Axiom data" nil))))

(defun vec (&rest items)
  (axv:seq->ax-vec (mapcar #'->ax items)))

(defun lst (&rest items)
  (axv:seq->ax-list (mapcar #'->ax items)))

(defun set-of (&rest items)
  (axv:seq->ax-set (mapcar #'->ax items)))

(defun dict (&rest kvs)
  (unless (evenp (length kvs))
    (axv:invalid! "dict expects an even number of key/value arguments" nil))
  (let ((pairs nil))
    (loop for (k v) on kvs by #'cddr
          do (push (cons (->ax k) (->ax v)) pairs))
    (axv:pairs->ax-map (nreverse pairs) :reject-duplicates t)))

;;; ------------------------------------------------------------------
;;; Error, blob, and bounded fail-closed JSON helpers

(defun dsl-error (msg &optional details)
  (let ((msg-str (cond
                   ((stringp msg) msg)
                   ((axv:ax-str-p msg) (axv:ax-str-val msg))
                   (t (axv:invalid! "dsl-error expects a string message" nil))))
        (det (when (and details (not (axv:ax-nil-p details)))
               (->ax details))))
    (axv:invalid! msg-str det)))

(defun ax-string-val (x)
  (cond
    ((stringp x) (axv:valid-text! x))
    ((axv:ax-str-p x) (axv:ax-str-val x))
    (t (axv:invalid! "Expected string value" nil))))

(defun ax-int-val (x)
  (cond
    ((integerp x)
     (unless (axv:int64-p x)
       (axv:invalid! "Integer outside signed 64-bit range" nil))
     x)
    ((axv:ax-int-p x) (axv:ax-int-val x))
    (t (axv:invalid! "Expected integer value" nil))))

(defun validate-blob-inputs (caller inputs)
  (let ((caller-str (cond
                      ((stringp caller) caller)
                      ((axv:ax-str-p caller) (axv:ax-str-val caller))
                      (t "validate-blob-inputs"))))
    (unless (axv:ax-map-p inputs)
      (axv:invalid! (format nil "~A expects *inputs* map of string blob names to {:text ...} maps" caller-str) nil))
    (loop for (k . v) across (axv:ax-map-entries inputs)
          do (unless (and (axv:ax-str-p k)
                          (axv:ax-map-p v)
                          (axv:ax-str-p (axv:ax-map-get-kw v "text")))
               (axv:invalid! (format nil "~A expects *inputs* map of string blob names to {:text ...} maps" caller-str) nil)))
    inputs))

(defun blob-get (inputs name)
  (unless (axv:ax-map-p inputs)
    (axv:invalid! "blob-get expects an Axiom map for inputs" nil))
  (let* ((name-str (ax-string-val name))
         (key (axv:make-ax-str name-str)))
    (unless (axv:ax-map-contains? inputs key)
      (return-from blob-get nil))
    (let ((blob (axv:ax-map-get inputs key)))
      (unless (and (axv:ax-map-p blob)
                   (axv:ax-str-p (axv:ax-map-get-kw blob "text")))
        (axv:invalid! "Blob entry must be a map with string :text"
                      (axv:ax-map-of "blob" key)))
      blob)))

(defun blob-text (blob)
  (unless (axv:ax-map-p blob)
    (axv:invalid! "blob-text expects a blob map" nil))
  (let ((txt (axv:ax-map-get-kw blob "text")))
    (unless (axv:ax-str-p txt)
      (axv:invalid! "blob-text requires string :text field" nil))
    txt))

(defun %check-json-limits! (text)
  (let ((bytes (axc:utf8-encode text)))
    (when (> (length bytes) +max-json-bytes+)
      (axv:invalid! "JSON input exceeds 4 MiB byte cap"
                    (axv:ax-map-of "limit" (axv:make-ax-int +max-json-bytes+)
                                   "bytes" (axv:make-ax-int (length bytes))))))
  (let ((depth 0)
        (in-str nil)
        (escaped nil)
        (n (length text)))
    (loop for i from 0 below n
          for ch = (char text i)
          do (cond
               (in-str
                (cond
                  (escaped (setf escaped nil))
                  ((char= ch #\\) (setf escaped t))
                  ((char= ch #\") (setf in-str nil))))
               ((char= ch #\") (setf in-str t))
               ((or (char= ch #\{) (char= ch #\[))
                (incf depth)
                (when (> depth +max-json-depth+)
                  (axv:invalid! "JSON nesting depth exceeds limit"
                                (axv:ax-map-of "limit" (axv:make-ax-int +max-json-depth+)))))
               ((or (char= ch #\}) (char= ch #\]))
                (when (plusp depth) (decf depth))))))
  t)

(defun %check-json-strict-values! (val)
  (let ((stack (list val)))
    (loop while stack
          for x = (pop stack)
          do (cond
               ((or (axv:ax-nil-p x) (axv:ax-bool-p x)) nil)
               ((axv:ax-int-p x)
                (unless (axv:int64-p (axv:ax-int-val x))
                  (axv:invalid! "JSON integer outside signed 64-bit range" nil)))
               ((axv:ax-str-p x)
                (axv:valid-text! (axv:ax-str-val x)))
               ((axv:ax-vec-p x)
                (loop for item across (axv:ax-vec-items x)
                      do (push item stack)))
               ((axv:ax-map-p x)
                (loop for (k . v) across (axv:ax-map-entries x)
                      do (push v stack)
                         (push k stack)))
               (t (axv:invalid! "JSON floats and non-strict values are unsupported" nil))))
    val))

(defun json-parse (text)
  (let ((txt (ax-string-val text)))
    (%check-json-limits! txt)
    (let ((parsed (handler-case
                      (axc:json-parse txt)
                    (axv:axiom-error (e)
                      (axv:invalid! (axv:axiom-error-message e)
                                    (axv:axiom-error-details e))))))
      (%check-json-strict-values! parsed))))

;;; ------------------------------------------------------------------
;;; Pure collection, scalar, and predicate helpers

(defun ax-nil? (x)
  (or (null x) (axv:ax-nil-p x)))

(defun ax-vec? (x)
  (axv:ax-vec-p x))

(defun ax-map? (x)
  (axv:ax-map-p x))

(defun ax-set? (x)
  (axv:ax-set-p x))

(defun ax-str? (x)
  (axv:ax-str-p x))

(defun ax-int? (x)
  (axv:ax-int-p x))

(defun ax-equal? (a b)
  (axv:ax-equal (->ax a) (->ax b)))

(defun %val->display-str (v)
  (let ((x (->ax v)))
    (cond
      ((axv:ax-nil-p x) "")
      ((axv:ax-bool-p x) (if (axv:ax-bool-val x) "true" "false"))
      ((axv:ax-int-p x) (format nil "~D" (axv:ax-int-val x)))
      ((axv:ax-str-p x) (axv:ax-str-val x))
      ((axv:ax-kw-p x) (concatenate 'string ":" (axv:kw-full-name x)))
      ((axv:ax-sym-p x) (axv:sym-full-name x))
      (t (axc:edn-str x)))))

(defun ax-str (&rest args)
  (axv:make-ax-str
   (with-output-to-string (out)
     (dolist (a args)
       (write-string (%val->display-str a) out)))))

(defun ax-get (coll key &optional (default axv:+nil+ default-p))
  (let ((def (if default-p (->ax default) axv:+nil+)))
    (when (ax-nil? coll)
      (return-from ax-get def))
    (let ((c (->ax coll))
          (k (->ax key)))
      (cond
        ((axv:ax-map-p c)
         (if (axv:ax-map-contains? c k)
             (axv:ax-map-get c k)
             def))
        ((axv:ax-set-p c)
         (if (axv:ax-set-contains? c k) k def))
        ((axv:ax-vec-p c)
         (if (axv:ax-int-p k)
             (let ((idx (axv:ax-int-val k))
                   (items (axv:ax-vec-items c)))
               (if (and (<= 0 idx) (< idx (length items)))
                   (svref items idx)
                   def))
             def))
        (t (axv:invalid! "ax-get expects a map, set, vector, or nil" nil))))))

(defun ax-contains? (coll key)
  (when (ax-nil? coll)
    (return-from ax-contains? nil))
  (let ((c (->ax coll))
        (k (->ax key)))
    (cond
      ((axv:ax-map-p c) (axv:ax-map-contains? c k))
      ((axv:ax-set-p c) (axv:ax-set-contains? c k))
      ((axv:ax-vec-p c)
       (and (axv:ax-int-p k)
            (<= 0 (axv:ax-int-val k))
            (< (axv:ax-int-val k) (length (axv:ax-vec-items c)))))
      (t (axv:invalid! "ax-contains? expects a map, set, vector, or nil" nil)))))

(defun ax-keys (m)
  (when (ax-nil? m)
    (return-from ax-keys (axv:ax-vec-of)))
  (let ((mv (->ax m)))
    (unless (axv:ax-map-p mv)
      (axv:invalid! "ax-keys expects a map or nil" nil))
    (axv:seq->ax-vec (axv:ax-map-keys mv))))

(defun ax-vals (m)
  (when (ax-nil? m)
    (return-from ax-vals (axv:ax-vec-of)))
  (let ((mv (->ax m)))
    (unless (axv:ax-map-p mv)
      (axv:invalid! "ax-vals expects a map or nil" nil))
    (axv:seq->ax-vec (axv:ax-map-vals mv))))

(defun ax-items (coll)
  (cond
    ((ax-nil? coll) nil)
    ((simple-vector-p coll)
     (loop for item across coll collect (->ax item)))
    ((axv:ax-vec-p coll) (coerce (axv:ax-vec-items coll) 'list))
    ((axv:ax-list-p coll) (coerce (axv:ax-list-items coll) 'list))
    ((axv:ax-set-p coll) (coerce (axv:ax-set-items coll) 'list))
    ((axv:ax-map-p coll)
     (loop for (k . v) across (axv:ax-map-entries coll)
           collect (axv:ax-vec-of k v)))
    (t (axv:invalid! "ax-items expects a collection or nil" nil))))

(defun %seq-or-list-items (coll)
  (cond
    ((ax-nil? coll) nil)
    ((%axv-struct-p coll) (ax-items coll))
    ((simple-vector-p coll)
     (loop for item across coll collect (->ax item)))
    ((and (consp coll) (%proper-list-p coll))
     (mapcar #'->ax coll))
    (t (axv:invalid! "Expected collection or proper list" nil))))

(defun ax-count (coll)
  (cond
    ((ax-nil? coll) 0)
    ((stringp coll) (length coll))
    ((simple-vector-p coll) (length coll))
    ((%axv-struct-p coll) (axv:ax-count coll))
    (t (axv:invalid! "ax-count unsupported on value type" nil))))

(defun ax-assoc (m &rest kvs)
  (unless (evenp (length kvs))
    (axv:invalid! "ax-assoc expects an even number of key/value arguments" nil))
  (let ((cur (if (ax-nil? m) (axv:pairs->ax-map nil) (->ax m))))
    (cond
      ((axv:ax-map-p cur)
       (loop for (k v) on kvs by #'cddr
             do (setf cur (axv:ax-map-assoc cur (->ax k) (->ax v))))
       cur)
      ((axv:ax-vec-p cur)
       (let ((items (copy-seq (axv:ax-vec-items cur))))
         (loop for (k v) on kvs by #'cddr
               for idx = (ax-int-val k)
               do (unless (and (<= 0 idx) (< idx (length items)))
                    (axv:invalid! "ax-assoc vector index out of bounds" nil))
                  (setf (svref items idx) (->ax v)))
         (axv:seq->ax-vec items)))
      (t (axv:invalid! "ax-assoc expects a map, vector, or nil" nil)))))

(defun ax-dissoc (m &rest keys)
  (when (ax-nil? m)
    (return-from ax-dissoc axv:+nil+))
  (let ((cur (->ax m)))
    (unless (axv:ax-map-p cur)
      (axv:invalid! "ax-dissoc expects a map or nil" nil))
    (dolist (k keys cur)
      (setf cur (axv:ax-map-dissoc cur (->ax k))))))

(defun ax-merge (&rest maps)
  (let ((filtered nil))
    (dolist (m maps)
      (unless (ax-nil? m)
        (let ((mv (->ax m)))
          (unless (axv:ax-map-p mv)
            (axv:invalid! "ax-merge expects map or nil arguments" nil))
          (push mv filtered))))
    (apply #'axv:ax-map-merge (nreverse filtered))))

(defun ax-into (target coll)
  (let ((tgt (->ax target))
        (items (%seq-or-list-items coll)))
    (cond
      ((axv:ax-vec-p tgt)
       (axv:seq->ax-vec (append (coerce (axv:ax-vec-items tgt) 'list) items)))
      ((axv:ax-set-p tgt)
       (axv:seq->ax-set (append (coerce (axv:ax-set-items tgt) 'list) items)))
      ((axv:ax-list-p tgt)
       (axv:seq->ax-list (append (coerce (axv:ax-list-items tgt) 'list) items)))
      ((axv:ax-map-p tgt)
       (let ((cur tgt))
         (dolist (entry items cur)
           (unless (and (axv:ax-vec-p entry) (= (axv:ax-count entry) 2))
             (axv:invalid! "ax-into map expects [key val] pairs" nil))
           (let ((arr (axv:ax-vec-items entry)))
             (setf cur (axv:ax-map-assoc cur (svref arr 0) (svref arr 1)))))))
      (t (axv:invalid! "ax-into expects a collection target" nil)))))

(defun ax-concat (&rest colls)
  (axv:seq->ax-vec
   (loop for c in colls
         append (%seq-or-list-items c))))

;;; ------------------------------------------------------------------
;;; Internal helpers for domain verbs

(defun %kv-pairs->map (args &key (reject-duplicates t))
  (cond
    ((null args) (axv:pairs->ax-map nil))
    ((and (= (length args) 1) (axv:ax-map-p (first args)))
     (first args))
    (t
     (unless (evenp (length args))
       (axv:invalid! "Expected map or even number of key/value options" nil))
     (let ((pairs nil))
       (loop for (k v) on args by #'cddr
             do (push (cons (->ax k) (->ax v)) pairs))
       (axv:pairs->ax-map (nreverse pairs) :reject-duplicates reject-duplicates)))))

(defun %coerce-to-ax-vec (v)
  (axv:seq->ax-vec (%seq-or-list-items v)))

(defun %coerce-to-ax-set (v)
  (axv:seq->ax-set (%seq-or-list-items v)))

(defun %coerce-strict-seq->ax-vec (v context)
  (cond
    ((axv:ax-vec-p v) v)
    ((axv:ax-list-p v) (axv:seq->ax-vec (axv:ax-list-items v)))
    ((simple-vector-p v)
     (axv:seq->ax-vec (loop for item across v collect (->ax item))))
    ((and (consp v) (%proper-list-p v))
     (axv:seq->ax-vec (mapcar #'->ax v)))
    (t (axv:invalid! (format nil "~A expects a vector or non-empty proper list" context) nil))))

;;; ------------------------------------------------------------------
;;; Domain verbs matching stdlib/prelude.axl defaults

(defun defspec (id &rest args)
  (let ((id-ax (->ax id)))
    (if (and (>= (length args) 2)
             (not (keywordp (first args)))
             (not (axv:ax-kw-p (first args))))
        (let ((rev (->ax (first args)))
              (state (->ax (second args)))
              (opts (%kv-pairs->map (cddr args))))
          (axv:ax-map-merge
           (axv:ax-map-of "id" id-ax "revision" rev "state" state "approval" axv:+nil+)
           opts))
        (let ((opts (%kv-pairs->map args)))
          (axv:ax-map-merge
           (axv:ax-map-of "id" id-ax "approval" axv:+nil+)
           opts)))))

(defun defobligation (id kind &rest args)
  (axv:ax-map-merge
   (axv:ax-map-of "id" (->ax id) "kind" (->ax kind))
   (%kv-pairs->map args)))

(defun deffault-matrix (prefix spec)
  (let* ((prefix-str (ax-string-val prefix))
         (sp (->ax spec)))
    (unless (axv:ax-map-p sp)
      (axv:invalid! "deffault-matrix expects a specification map" nil))
    (let* ((faults (ax-items (if (axv:ax-map-contains-kw? sp "faults")
                                 (axv:ax-map-get-kw sp "faults")
                                 (axv:ax-vec-of (axv:kw "partition")))))
           (topos (ax-items (if (axv:ax-map-contains-kw? sp "topologies")
                                (axv:ax-map-get-kw sp "topologies")
                                (axv:ax-vec-of (axv:kw "single")))))
           (durations (ax-items (if (axv:ax-map-contains-kw? sp "durations")
                                    (axv:ax-map-get-kw sp "durations")
                                    (axv:ax-vec-of (axv:make-ax-int 10)))))
           (suite (if (axv:ax-map-contains-kw? sp "suite")
                      (axv:ax-map-get-kw sp "suite")
                      (axv:make-ax-str "fault-suite")))
           (profile (if (axv:ax-map-contains-kw? sp "profile")
                        (axv:ax-map-get-kw sp "profile")
                        (axv:make-ax-str "default")))
           (req-obs (axv:ax-map-get-kw sp "required-observations" axv:+nil+))
           (idx 0)
           (acc nil))
      (dolist (f faults)
        (dolist (tp topos)
          (dolist (d durations)
            (let ((base (axv:ax-map-of
                         "id" (axv:make-ax-str (format nil "~A-~D" prefix-str idx))
                         "kind" (axv:kw "fault-matrix")
                         "fault" f
                         "topology" tp
                         "duration" d
                         "suite" suite
                         "profile" profile)))
              (unless (ax-nil? req-obs)
                (setf base (axv:ax-map-assoc-kw base "required-observations" req-obs)))
              (push base acc)
              (incf idx)))))
      (axv:seq->ax-vec (nreverse acc)))))

(defun deftask (id &rest args)
  (let* ((opts (%kv-pairs->map args))
         (deps (%coerce-to-ax-set (axv:ax-map-get-kw opts "depends-on" (axv:ax-set-of))))
         (scope (%coerce-to-ax-set (axv:ax-map-get-kw opts "scope" (axv:ax-set-of))))
         (obs (%coerce-to-ax-set (axv:ax-map-get-kw opts "obligations" (axv:ax-set-of)))))
    (axv:ax-map-merge
     opts
     (axv:ax-map-of "id" (->ax id)
                    "depends-on" deps
                    "scope" scope
                    "obligations" obs))))

(defun defgate (id &rest args)
  (axv:ax-map-merge
   (axv:ax-map-of "gate/id" (->ax id) "gate/required" axv:+true+)
   (%kv-pairs->map args)))

(defun defharness (project-id &rest args)
  (let* ((opts (%kv-pairs->map args))
         (has-exclusions (axv:ax-map-contains-kw? opts "exclusions"))
         (exclusions (when has-exclusions
                       (%coerce-strict-seq->ax-vec (axv:ax-map-get-kw opts "exclusions")
                                                   "defharness :exclusions")))
         (has-architecture (axv:ax-map-contains-kw? opts "architecture"))
         (architecture (when has-architecture
                         (let ((a (axv:ax-map-get-kw opts "architecture")))
                           (unless (axv:ax-map-p a)
                             (axv:invalid! "defharness :architecture must be a map" nil))
                           a)))
         (specs (%coerce-to-ax-vec (axv:ax-map-get-kw opts "specs" (axv:ax-vec-of))))
         (tasks (%coerce-to-ax-vec (axv:ax-map-get-kw opts "tasks" (axv:ax-vec-of))))
         (obligations (%coerce-to-ax-vec (axv:ax-map-get-kw opts "obligations" (axv:ax-vec-of))))
         (rules (%coerce-to-ax-vec (axv:ax-map-get-kw opts "rules" (axv:ax-vec-of))))
         (invariants (%coerce-to-ax-vec (axv:ax-map-get-kw opts "invariants" (axv:ax-vec-of))))
         (gates (%coerce-to-ax-vec (axv:ax-map-get-kw opts "gates" (axv:ax-vec-of))))
         (events (%coerce-to-ax-vec (axv:ax-map-get-kw opts "events" (axv:ax-vec-of))))
         (req-obs (%coerce-to-ax-set (axv:ax-map-get-kw opts "required-observations" (axv:ax-set-of))))
         (harness (axv:ax-map-merge
                   opts
                   (axv:ax-map-of
                    "schema/version" (axv:make-ax-int 2)
                    "project/id" (->ax project-id)
                    "specs" specs
                    "tasks" tasks
                    "obligations" obligations
                    "rules" rules
                    "invariants" invariants
                    "gates" gates
                    "events" events
                    "required-observations" req-obs))))
    (when has-exclusions
      (setf harness (axv:ax-map-assoc-kw harness "exclusions" exclusions)))
    (when has-architecture
      (setf harness (axv:ax-map-assoc-kw harness "architecture" architecture)))
    (if *blobs-supplied-p*
        (axh:resolve-blob-bindings! harness *inputs*)
        harness)))

(defun lower-v1-scenario (&rest args)
  (let* ((opts (%kv-pairs->map args))
         (contract (axv:ax-map-get-kw opts "contract" axv:+nil+))
         (policy (axv:ax-map-get-kw opts "policy" axv:+nil+))
         (candidate-raw (axv:ax-map-get-kw opts "candidate" axv:+nil+))
         (c-raw (axv:ax-map-get-kw candidate-raw "contract-digest" axv:+nil+))
         (c-digest (if (axv:kw-is c-raw nil "auto")
                       (axv:make-ax-str (axc:digest (axv:check-strict-data! contract)))
                       c-raw))
         (p-raw (axv:ax-map-get-kw candidate-raw "policy-digest" axv:+nil+))
         (p-digest (if (axv:kw-is p-raw nil "auto")
                       (axv:make-ax-str (axc:digest (axv:check-strict-data! policy)))
                       p-raw))
         (r-raw (axv:ax-map-get-kw candidate-raw "recipe-digest" axv:+nil+))
         (r-digest (if (axv:kw-is r-raw nil "auto")
                       (axv:ax-map-get-kw policy "recipe-digest" axv:+nil+)
                       r-raw))
         (candidate (axv:ax-map-merge
                     candidate-raw
                     (axv:ax-map-of
                      "contract-digest" c-digest
                      "policy-digest" p-digest
                      "recipe-digest" r-digest))))
    (axv:ax-map-of
     "schema/version" (axv:make-ax-int 1)
     "contract" contract
     "policy" policy
     "candidate" candidate
     "events" (%coerce-to-ax-vec (axv:ax-map-get-kw opts "events" (axv:ax-vec-of)))
     "changes" (if (axv:ax-map-contains-kw? opts "changes")
                   (axv:ax-map-get-kw opts "changes")
                   (axv:ax-map-of "complete?" axv:+true+ "files" (axv:ax-vec-of)))
     "task" (axv:ax-map-get-kw opts "task" axv:+nil+)
     "now" (if (axv:ax-map-contains-kw? opts "now")
               (axv:ax-map-get-kw opts "now")
               (axv:make-ax-int 0)))))

(defun defrelation (id &rest args)
  (let* ((opts (%kv-pairs->map args))
         (base (axv:ax-map-merge
                opts
                (axv:ax-map-of "schema/version" (axv:make-ax-int 1)
                               "id" (->ax id)))))
    (if (axv:ax-map-contains-kw? base "invariants")
        (axv:ax-map-assoc-kw base "invariants"
                             (%coerce-to-ax-vec (axv:ax-map-get-kw base "invariants")))
        base)))

(defun defproof (id &rest args)
  (axv:ax-map-merge
   (%kv-pairs->map args)
   (axv:ax-map-of "schema/version" (axv:make-ax-int 1)
                  "kind" (axv:kw "proof")
                  "id" (->ax id))))

(defun defproof-law (id &rest args)
  (let ((opts (%kv-pairs->map args)))
    (when (axv:ax-map-contains-kw? opts "premise-witness?")
      (let ((pw (axv:ax-map-get-kw opts "premise-witness?")))
        (unless (and (axv:ax-bool-p pw) (axv:ax-bool-val pw))
          (axv:invalid! "defproof-law requires :premise-witness? to be true when supplied"
                        (axv:ax-map-of "reason" (axv:kw "invalid-premise-witness")
                                       "premise-witness?" pw)))))
    (when (axv:ax-map-contains-kw? opts "assumptions")
      (setf opts (axv:ax-map-assoc-kw
                  opts "assumptions"
                  (%coerce-strict-seq->ax-vec (axv:ax-map-get-kw opts "assumptions")
                                              "defproof-law :assumptions"))))
    (defproof id (axv:ax-map-assoc-kw opts "premise-witness?" axv:+true+))))

(defun defwitness (id &rest args)
  (axv:ax-map-merge
   (%kv-pairs->map args)
   (axv:ax-map-of "schema/version" (axv:make-ax-int 1)
                  "kind" (axv:kw "witness")
                  "id" (->ax id))))

(defun defmutant (id &rest args)
  (axv:ax-map-merge
   (%kv-pairs->map args)
   (axv:ax-map-of "schema/version" (axv:make-ax-int 1)
                  "kind" (axv:kw "mutant")
                  "id" (->ax id))))

(defun defformal-suite (id &rest args)
  (let* ((opts (%kv-pairs->map args))
         (base (axv:ax-map-merge
                opts
                (axv:ax-map-of "schema/version" (axv:make-ax-int 1)
                               "id" (->ax id)))))
    (if (axv:ax-map-contains-kw? base "declarations")
        (axv:ax-map-assoc-kw base "declarations"
                             (%coerce-to-ax-vec (axv:ax-map-get-kw base "declarations")))
        base)))

;;; ------------------------------------------------------------------
;;; Horn rule and invariant macros (exact Spec 0019 §2.2 grammar)

(eval-when (:compile-toplevel :load-toplevel :execute)
  (defun %compile-cl-clause (form)
    (cond
      ((null form) 'axv:+nil+)
      ((eq form t) 'axv:+true+)
      ((keywordp form) `(->ax ,form))
      ((symbolp form)
       (let ((sn (symbol-name form)))
         (cond
           ((string-equal sn "+AX-NIL+") 'axv:+nil+)
           ((string-equal sn "+AX-TRUE+") 'axv:+true+)
           ((string-equal sn "+AX-FALSE+") 'axv:+false+)
           (t `(%symbol-name->ax-kw ,(string-downcase sn))))))
      ((or (integerp form) (stringp form)) `(->ax ,form))
      ((%axv-struct-p form) `(->ax ',form))
      ((simple-vector-p form)
       `(axv:ax-vec-of ,@(loop for el across form collect (%compile-cl-clause el))))
      ((consp form)
       (if (not (%proper-list-p form))
           `(axv:invalid! "Malformed dotted list in rule or invariant clause" nil)
           (let ((op (car form))
                 (args (cdr form)))
             (if (not (and (symbolp op) (not (keywordp op))))
                 `(axv:invalid! "Unsupported list form in rule or invariant clause" nil)
                 (let ((op-name (symbol-name op)))
                   (cond
                     ((string-equal op-name "NOT")
                      (if (= (length args) 1)
                          `(axv:ax-vec-of (axv:kw "not") ,(%compile-cl-clause (first args)))
                          `(axv:invalid! "not expects exactly 1 clause argument" nil)))
                     ((string-equal op-name "AND")
                      `(axv:ax-vec-of (axv:kw "and") ,@(mapcar #'%compile-cl-clause args)))
                     ((string-equal op-name "OR")
                      `(axv:ax-vec-of (axv:kw "or") ,@(mapcar #'%compile-cl-clause args)))
                     ((string-equal op-name "FORALL")
                      (if (= (length args) 2)
                          `(axv:ax-vec-of (axv:kw "forall")
                                          ,(%compile-cl-clause (first args))
                                          ,(%compile-cl-clause (second args)))
                          `(axv:invalid! "forall expects [var domain] and body" nil)))
                     ((string-equal op-name "SET-OF")
                      `(axv:ax-set-of ,@(mapcar #'%compile-cl-clause args)))
                     ((string-equal op-name "DICT")
                      `(dict ,@(mapcar #'%compile-cl-clause args)))
                     ((string-equal op-name "VEC")
                      `(axv:ax-vec-of ,@(mapcar #'%compile-cl-clause args)))
                     ((string-equal op-name "KW")
                      `(kw ,@args))
                     ((string-equal op-name "BOOL")
                      (if (= (length args) 1)
                          `(bool ,(first args))
                          `(axv:invalid! "bool expects exactly 1 argument" nil)))
                     ((string-equal op-name "VAL")
                      (if (= (length args) 1)
                          `(->ax ,(first args))
                          `(axv:invalid! "val expects exactly 1 argument" nil)))
                     (t
                      `(axv:invalid! ,(format nil "Unsupported list form in clause: ~A" op-name) nil))))))))
      (t `(axv:invalid! "Unsupported literal in rule or invariant clause" nil)))))

(defun %build-rule (rname head-ax body-ax)
  (axv:ax-map-of
   "id" (%rule-or-inv-id->kw rname)
   "head" head-ax
   "body" body-ax))

(defmacro defrule (rname head &body body)
  (let ((clauses (if (and (consp body)
                          (or (eq (first body) :-)
                              (and (symbolp (first body))
                                   (string= (symbol-name (first body)) ":-"))))
                     (rest body)
                     body)))
    `(%build-rule ',rname
                  ,(%compile-cl-clause head)
                  (axv:ax-vec-of ,@(mapcar #'%compile-cl-clause clauses)))))

(defun %build-invariant (iname expr-ax opts)
  (let* ((id-kw (%rule-or-inv-id->kw iname))
         (m (%kv-pairs->map opts :reject-duplicates t)))
    (loop for (k . nil) across (axv:ax-map-entries m)
          do (unless (and (axv:ax-kw-p k)
                          (or (axv:kw-is k nil "severity")
                              (axv:kw-is k nil "required-observations")))
               (axv:invalid! "Unknown option in definvariant"
                             (axv:ax-map-of "option" k))))
    (let ((sev (if (axv:ax-map-contains-kw? m "severity")
                   (axv:ax-map-get-kw m "severity")
                   (axv:kw "deny")))
          (req-obs (axv:ax-map-get-kw m "required-observations" axv:+nil+)))
      (if (ax-nil? req-obs)
          (axv:ax-map-of "id" id-kw "severity" sev "expr" expr-ax)
          (axv:ax-map-of "id" id-kw "severity" sev "expr" expr-ax
                         "required-observations" req-obs)))))

(defmacro definvariant (iname expr &rest opts)
  `(%build-invariant ',iname
                     ,(%compile-cl-clause expr)
                     (list ,@opts)))

;;; ------------------------------------------------------------------
;;; Finite systems and reviewed gates

(defun responds (input output &rest successor)
  (case (length successor)
    (0 (axv:ax-vec-of (->ax input) (->ax output)))
    (1 (axv:ax-vec-of (->ax input) (->ax output) (->ax (first successor))))
    (t (axv:invalid! "responds takes at most one successor state" nil))))

(defun rejects (input)
  (responds input "rejected"))

(defun performs (input output next-state &optional (effects nil effects-p))
  (let ((eff-vec (if effects-p
                     (%coerce-strict-seq->ax-vec effects "performs effects")
                     (axv:ax-vec-of))))
    (axv:ax-vec-of (->ax input) (->ax output) (->ax next-state) eff-vec)))

(defun on-state (state &rest responses)
  (when (null responses)
    (axv:invalid! "on-state requires at least one response" nil))
  (let ((st (->ax state)))
    (axv:seq->ax-vec
     (loop for r in responses
           for rv = (->ax r)
           for n = (if (axv:ax-vec-p rv) (axv:ax-count rv) -1)
           do (unless (or (= n 2) (= n 3) (= n 4))
                (axv:invalid! "Expected [input output], [input output next-state], or [input output next-state effects]" nil))
           collect (let ((arr (axv:ax-vec-items rv)))
                     (case n
                       (2 (axv:ax-vec-of st (svref arr 0) (svref arr 1) st))
                       (3 (axv:ax-vec-of st (svref arr 0) (svref arr 1) (svref arr 2)))
                       (4 (let ((nxt (svref arr 2))
                                (effs (svref arr 3)))
                            (unless (axv:ax-vec-p effs)
                              (axv:invalid! "Expected effects vector as 4th element of performs response" nil))
                            (axv:ax-vec-of st
                                           (svref arr 0)
                                           (svref arr 1)
                                           (if (axv:ax-nil-p nxt) st nxt)
                                           effs)))))))))

(defun %system-requirement (id kind trace opts)
  (let ((base (axv:ax-map-of "id" (->ax id)
                             "kind" (axv:kw kind)
                             "trace" (->ax trace))))
    (cond
      ((null opts) base)
      ((and (= (length opts) 2) (axv:kw-is (->ax (first opts)) nil "end"))
       (axv:ax-map-assoc-kw base "end" (->ax (second opts))))
      (t (axv:invalid! "A trace accepts only an optional :end state" nil)))))

(defun must-run (id trace &rest opts)
  (%system-requirement id "possible" trace opts))

(defun must-not-run (id trace &rest opts)
  (%system-requirement id "forbidden" trace opts))

(defun defsystem (&rest args)
  (when (null args)
    (axv:invalid! "defsystem requires :behavior with nonempty on-state groups" nil))
  (let ((spec (%kv-pairs->map args)))
    (unless (and (axv:ax-map-p spec)
                 (not (axv:ax-map-contains-kw? spec "transitions")))
      (axv:invalid! "defsystem requires :behavior with nonempty on-state groups" nil))
    (let ((behavior (axv:ax-map-get-kw spec "behavior")))
      (unless (and (axv:ax-vec-p behavior)
                   (plusp (axv:ax-count behavior))
                   (loop for group across (axv:ax-vec-items behavior)
                         always (and (axv:ax-vec-p group)
                                     (plusp (axv:ax-count group)))))
        (axv:invalid! "defsystem requires :behavior with nonempty on-state groups" nil))
      (let ((flat (loop for group across (axv:ax-vec-items behavior)
                        append (coerce (axv:ax-vec-items group) 'list))))
        (axv:ax-map-assoc-kw (axv:ax-map-dissoc-kw spec "behavior")
                             "transitions"
                             (axv:seq->ax-vec flat))))))

(defun defcompleteness (&rest args)
  (when (null args)
    (axv:invalid! "defcompleteness requires :behavior with nonempty on-state groups" nil))
  (let ((opts (%kv-pairs->map args)))
    (when (axv:ax-map-contains-kw? opts "strict?")
      (let ((sv (axv:ax-map-get-kw opts "strict?")))
        (unless (and (axv:ax-bool-p sv) (axv:ax-bool-val sv))
          (axv:invalid! "defcompleteness requires :strict? to be true when supplied"
                        (axv:ax-map-of "reason" (axv:kw "contradictory-strict-flag")
                                       "strict?" sv)))))
    (dolist (seq-key '("rejections" "effects" "invariants" "exclusions"))
      (when (axv:ax-map-contains-kw? opts seq-key)
        (setf opts (axv:ax-map-assoc-kw
                    opts seq-key
                    (%coerce-strict-seq->ax-vec (axv:ax-map-get-kw opts seq-key)
                                                (format nil "defcompleteness :~A" seq-key))))))
    (defsystem (axv:ax-map-assoc-kw opts "strict?" axv:+true+))))

(defun defsystem-invariant (id &rest args)
  (let ((opts (%kv-pairs->map args)))
    (loop for (k . nil) across (axv:ax-map-entries opts)
          do (unless (and (axv:ax-kw-p k)
                          (or (axv:kw-is k nil "when")
                              (axv:kw-is k nil "assert")
                              (axv:kw-is k nil "assumptions")))
               (axv:invalid! "Unknown option in defsystem-invariant"
                             (axv:ax-map-of "option" k))))
    (unless (axv:ax-map-contains-kw? opts "when")
      (axv:invalid! "defsystem-invariant requires :when predicate" nil))
    (unless (axv:ax-map-contains-kw? opts "assert")
      (axv:invalid! "defsystem-invariant requires :assert predicate" nil))
    (let ((w (axv:ax-map-get-kw opts "when"))
          (a (axv:ax-map-get-kw opts "assert")))
      (when (or (axv:ax-nil-p w) (axv:ax-nil-p a))
        (axv:invalid! "defsystem-invariant :when and :assert cannot be nil" nil))
      (let ((base (axv:ax-map-of "id" (->ax id)
                                 "when" w
                                 "assert" a)))
        (if (axv:ax-map-contains-kw? opts "assumptions")
            (axv:ax-map-assoc-kw
             base "assumptions"
             (%coerce-strict-seq->ax-vec (axv:ax-map-get-kw opts "assumptions")
                                         "defsystem-invariant :assumptions"))
            base)))))

(defun rejections-preserve-state (&key (id "rejections-preserve-state") (assumptions nil assumptions-p))
  (if assumptions-p
      (defsystem-invariant id
        :when (vec :is-rejection)
        :assert (vec := :next :state)
        :assumptions (%coerce-strict-seq->ax-vec assumptions "rejections-preserve-state :assumptions"))
      (defsystem-invariant id
        :when (vec :is-rejection)
        :assert (vec := :next :state))))

(defun rejections-have-no-effects (&key (id "rejections-have-no-effects") (assumptions nil assumptions-p))
  (if assumptions-p
      (defsystem-invariant id
        :when (vec :is-rejection)
        :assert (vec :no-effects)
        :assumptions (%coerce-strict-seq->ax-vec assumptions "rejections-have-no-effects :assumptions"))
      (defsystem-invariant id
        :when (vec :is-rejection)
        :assert (vec :no-effects))))

(defun defexclusion (id category reason &key (scope nil scope-p))
  (let ((base (axv:ax-map-of "id" (->ax id)
                             "category" (->ax category)
                             "reason" (->ax reason))))
    (if (and scope-p (not (ax-nil? scope)))
        (axv:ax-map-assoc-kw base "scope" (->ax scope))
        base)))

(defun system-gate (project-id system &optional (model-blob :from-blobs))
  (let ((specs (vec (defspec "system" "r1" :accepted)))
        (tasks (vec (deftask "check-system" :spec "system"
                      :scope (set-of "src/")
                      :obligations (set-of "behavior"))))
        (obligations (vec (defobligation "behavior" :finite-system
                            :system system :observation-kind :system/model))))
    (cond
      ((eq model-blob :from-blobs)
       (defharness project-id
         :specs specs
         :tasks tasks
         :obligations obligations
         :events (vec)
         :blob-bindings (vec (dict :blob "model"
                                   :mode :json-row
                                   :event-id "candidate"
                                   :observation-kind :system/model))))
      ((ax-nil? model-blob)
       (let ((*blobs-supplied-p* nil))
         (defharness project-id
           :specs specs
           :tasks tasks
           :obligations obligations
           :events (vec))))
      (t
       (let ((*blobs-supplied-p* nil))
         (defharness project-id
           :specs specs
           :tasks tasks
           :obligations obligations
           :events (vec (dict :id "candidate"
                              :type :observation-recorded
                              :payload (dict :kind :system/model
                                             :rows (vec (json-parse (blob-text model-blob))))))))))))

(defun bound-system-gate (project-id system &optional (inputs :from-blobs))
  (let ((specs (vec (defspec "system" "r1" :accepted)))
        (tasks (vec (deftask "check-system" :spec "system"
                      :scope (set-of "src/")
                      :obligations (set-of "behavior"))))
        (obligations (vec (defobligation "behavior" :finite-system
                            :binding :bound :system system :observation-kind :system/model))))
    (if (eq inputs :from-blobs)
        (defharness project-id
          :specs specs
          :tasks tasks
          :obligations obligations
          :candidate +ax-nil+
          :events (vec)
          :blob-bindings (vec (dict :blob "subject" :mode :subject-json)
                              (dict :blob "model"
                                    :mode :json-row
                                    :event-id "model"
                                    :observation-kind :system/model)))
        (let* ((checked (validate-blob-inputs "bound-system-gate" inputs))
               (subject (blob-get checked "subject"))
               (model (blob-get checked "model"))
               (*blobs-supplied-p* nil))
          (defharness project-id
            :specs specs
            :tasks tasks
            :obligations obligations
            :candidate (if subject
                           (dict :contract-digest :auto
                                 :source-digest (json-parse (blob-text subject)))
                           +ax-nil+)
            :events (if model
                        (vec (dict :id "model"
                                   :type :observation-recorded
                                   :payload (dict :kind :system/model
                                                  :rows (vec (json-parse (blob-text model))))))
                        (vec)))))))

(defun %reviewed-system (project-id system campaign inputs refinement)
  (let* ((camp (->ax campaign))
         (reviewer (ax-get camp :reviewer))
         (checks (list (defobligation "review" :contract-review
                         :reviewer reviewer :observation-kind :system/review)
                       (defobligation "behavior" :finite-system
                         :binding :bound :system system :observation-kind :system/model)
                       (defobligation "histories" :history-suite
                         :model "behavior"
                         :campaign (ax-dissoc camp :reviewer)
                         :observation-kind :system/runs)))
         (obligations (if (and refinement (not (ax-nil? refinement)))
                          (append checks (list refinement))
                          checks))
         (ob-ids (axv:seq->ax-set (mapcar (lambda (ob) (axv:ax-map-get-kw ob "id")) obligations)))
         (names (if (and refinement (not (ax-nil? refinement)))
                    '("review" "model" "runs" "concrete")
                    '("review" "model" "runs")))
         (specs (vec (defspec "system" "r1" :review-required)))
         (tasks (vec (deftask "review-design" :spec "system" :obligations (set-of "review"))
                     (deftask "check-system" :spec "system"
                       :scope (set-of "src/")
                       :depends-on (set-of "review-design")
                       :obligations ob-ids)))
         (obs-vec (axv:seq->ax-vec obligations)))
    (if (eq inputs :from-blobs)
        (let ((bindings
                (cons (dict :blob "subject" :mode :subject-json)
                      (loop for nm in names
                            collect (dict :blob nm
                                          :mode :json-row
                                          :event-id nm
                                          :observation-kind (kw "system" nm))))))
          (defharness project-id
            :specs specs
            :tasks tasks
            :obligations obs-vec
            :candidate +ax-nil+
            :events (vec)
            :blob-bindings (axv:seq->ax-vec bindings)))
        (let* ((checked (validate-blob-inputs "reviewed-system" inputs))
               (subject (blob-get checked "subject"))
               (events
                 (loop for nm in names
                       for b = (blob-get checked nm)
                       when b
                         collect (dict :id nm
                                       :type :observation-recorded
                                       :payload (dict :kind (kw "system" nm)
                                                      :rows (vec (json-parse (blob-text b)))))))
               (*blobs-supplied-p* nil))
          (defharness project-id
            :specs specs
            :tasks tasks
            :obligations obs-vec
            :candidate (if subject
                           (dict :contract-digest :auto
                                 :source-digest (json-parse (blob-text subject)))
                           +ax-nil+)
            :events (axv:seq->ax-vec events))))))

(defun history-gate (project-id system campaign &optional (inputs :from-blobs))
  (%reviewed-system project-id system campaign inputs nil))

(defun refinement-gate (project-id system campaign concrete &optional (inputs :from-blobs))
  (%reviewed-system project-id system campaign inputs
                    (defobligation "refinement" :finite-refinement
                      :model "behavior"
                      :concrete concrete
                      :observation-kind :system/concrete)))

;;; ------------------------------------------------------------------
;;; Spec 0021 Declarative C4 Architecture & Failure Injection Verbs

(defun %coerce-outcome->ax-vec (v context)
  (cond
    ((axv:ax-vec-p v) v)
    ((axv:ax-list-p v) (axv:seq->ax-vec (axv:ax-list-items v)))
    ((simple-vector-p v)
     (axv:seq->ax-vec (loop for item across v collect (->ax item))))
    ((and (consp v) (%proper-list-p v))
     (if (and (= (length v) 3)
              (or (consp (third v)) (axv:ax-list-p (third v))))
         (axv:ax-vec-of (->ax (first v))
                        (->ax (second v))
                        (%coerce-strict-seq->ax-vec (third v) (format nil "~A effects" context)))
         (axv:seq->ax-vec (mapcar #'->ax v))))
    (t (axv:invalid! (format nil "~A expects an outcome vector or non-empty proper list" context) nil))))

(defun %coerce-recovery->ax-vec (v context)
  (cond
    ((axv:ax-vec-p v) v)
    ((axv:ax-list-p v) (axv:seq->ax-vec (axv:ax-list-items v)))
    ((simple-vector-p v)
     (axv:seq->ax-vec (loop for item across v collect (%coerce-outcome->ax-vec item context))))
    ((and (consp v) (%proper-list-p v))
     (axv:seq->ax-vec (mapcar (lambda (item) (%coerce-outcome->ax-vec item context)) v)))
    (t (axv:invalid! (format nil "~A expects a vector or non-empty proper list of outcomes" context) nil))))

(defun %parse-closed-kv-args (args allowed context &key seq-keys custom-coercers)
  "Parse either a single ax-map or even key/value args against closed ALLOWED keyword names.
   Coerces SEQ-KEYS via %coerce-strict-seq->ax-vec and CUSTOM-COERCERS via (name . fn) before ->ax."
  (flet ((check-key! (k)
           (unless (and (axv:ax-kw-p k)
                        (null (axv:ax-kw-ns k))
                        (member (axv:ax-kw-name k) allowed :test #'string=))
             (axv:invalid! (format nil "Unknown option in ~A" context)
                           (axv:ax-map-of "option" k)))
           (axv:ax-kw-name k))
         (coerce-val (kname raw)
           (let ((custom (cdr (assoc kname custom-coercers :test #'string=))))
             (cond
               (custom (funcall custom raw (format nil "~A :~A" context kname)))
               ((member kname seq-keys :test #'string=)
                (%coerce-strict-seq->ax-vec raw (format nil "~A :~A" context kname)))
               (t (->ax raw))))))
    (cond
      ((null args) (axv:pairs->ax-map nil))
      ((and (= (length args) 1) (axv:ax-map-p (first args)))
       (let ((pairs nil))
         (loop for (k . v) across (axv:ax-map-entries (first args))
               for kname = (check-key! k)
               do (push (cons k (coerce-val kname v)) pairs))
         (axv:pairs->ax-map (nreverse pairs) :reject-duplicates t)))
      (t
       (unless (evenp (length args))
         (axv:invalid! (format nil "~A expects a map or even number of key/value options" context) nil))
       (let ((pairs nil))
         (loop for (raw-k raw-v) on args by #'cddr
               for k = (->ax raw-k)
               for kname = (check-key! k)
               do (push (cons k (coerce-val kname raw-v)) pairs))
         (axv:pairs->ax-map (nreverse pairs) :reject-duplicates t))))))

(defun c4-dep (target relationship)
  (when (ax-nil? target)
    (axv:invalid! "c4-dep requires a non-nil target component id" nil))
  (when (ax-nil? relationship)
    (axv:invalid! "c4-dep requires a non-nil relationship description" nil))
  (axv:ax-map-of "target" (->ax target)
                 "relationship" (->ax relationship)))

(defun defcomponent (id &rest args)
  (when (ax-nil? id)
    (axv:invalid! "defcomponent requires a non-nil component id" nil))
  (let ((opts (%parse-closed-kv-args
               args
               '("name" "purpose" "caller" "relationship" "inputs" "obligations" "code" "depends-on")
               "defcomponent"
               :seq-keys '("inputs" "obligations" "depends-on"))))
    (unless (axv:ax-map-contains-kw? opts "inputs")
      (axv:invalid! "defcomponent requires :inputs" nil))
    (when (axv:ax-map-contains-kw? opts "code")
      (unless (axv:ax-map-p (axv:ax-map-get-kw opts "code"))
        (axv:invalid! "defcomponent :code must be a map" nil)))
    (axv:ax-map-assoc-kw opts "id" (->ax id))))

(defun defarchitecture (&rest args)
  (let ((opts (%parse-closed-kv-args
               args
               '("system" "container" "components" "model")
               "defarchitecture"
               :seq-keys '("components"))))
    (unless (and (axv:ax-map-contains-kw? opts "system")
                 (axv:ax-map-p (axv:ax-map-get-kw opts "system")))
      (axv:invalid! "defarchitecture requires :system map" nil))
    (unless (and (axv:ax-map-contains-kw? opts "container")
                 (axv:ax-map-p (axv:ax-map-get-kw opts "container")))
      (axv:invalid! "defarchitecture requires :container map" nil))
    (unless (axv:ax-map-contains-kw? opts "components")
      (axv:invalid! "defarchitecture requires :components" nil))
    (when (and (axv:ax-map-contains-kw? opts "model")
               (ax-nil? (axv:ax-map-get-kw opts "model")))
      (axv:invalid! "defarchitecture :model cannot be nil when supplied" nil))
    opts))

(defun deffault-scenario (id &rest args)
  (when (ax-nil? id)
    (axv:invalid! "deffault-scenario requires a non-nil scenario id" nil))
  (let ((opts (%parse-closed-kv-args
               args
               '("fault-kind" "mode" "inputs" "inject-at" "component"
                 "expect-fault" "expect-recovery" "description")
               "deffault-scenario"
               :seq-keys '("inputs")
               :custom-coercers (list (cons "expect-fault" #'%coerce-outcome->ax-vec)
                                      (cons "expect-recovery" #'%coerce-recovery->ax-vec)))))
    (unless (axv:ax-map-contains-kw? opts "inputs")
      (axv:invalid! "deffault-scenario requires :inputs" nil))
    (when (and (axv:ax-map-contains-kw? opts "component")
               (ax-nil? (axv:ax-map-get-kw opts "component")))
      (axv:invalid! "deffault-scenario :component cannot be nil when supplied" nil))
    (when (and (axv:ax-map-contains-kw? opts "description")
               (ax-nil? (axv:ax-map-get-kw opts "description")))
      (axv:invalid! "deffault-scenario :description cannot be nil when supplied" nil))
    (axv:ax-map-assoc-kw opts "id" (->ax id))))

(defun deffault-campaign (&rest args)
  (let ((opts (%parse-closed-kv-args
               args
               '("scenarios" "require-component-coverage?" "required-fault-kinds")
               "deffault-campaign"
               :seq-keys '("scenarios" "required-fault-kinds"))))
    (unless (axv:ax-map-contains-kw? opts "scenarios")
      (axv:invalid! "deffault-campaign requires :scenarios" nil))
    (when (axv:ax-map-contains-kw? opts "require-component-coverage?")
      (let ((flag (axv:ax-map-get-kw opts "require-component-coverage?")))
        (unless (axv:ax-bool-p flag)
          (axv:invalid! "deffault-campaign :require-component-coverage? must be Boolean"
                        (axv:ax-map-of "reason" (axv:kw "invalid-component-coverage-flag")
                                       "require-component-coverage?" flag)))))
    opts))

(defun fault-injection-gate (project-id system fault-campaign
                             &key (architecture nil arch-p) (inputs :from-blobs inputs-p))
  (when (and arch-p (ax-nil? architecture))
    (axv:invalid! "fault-injection-gate :architecture cannot be nil when supplied" nil))
  (when (and inputs-p (ax-nil? inputs))
    (axv:invalid! "fault-injection-gate :inputs cannot be nil when supplied" nil))
  (when (and arch-p (not (axv:ax-map-p (->ax architecture))))
    (axv:invalid! "fault-injection-gate :architecture must be a map" nil))
  (let* ((specs (vec (defspec "system" "r1" :accepted)))
         (tasks (vec (deftask "check-system" :spec "system"
                       :scope (set-of "src/")
                       :obligations (set-of "behavior" "faults"))))
         (obligations (vec (defobligation "behavior" :finite-system
                             :binding :bound :system system :observation-kind :system/model)
                           (defobligation "faults" :fault-injection
                             :model "behavior"
                             :campaign fault-campaign
                             :observation-kind :system/faults)))
         (arch-kv (when arch-p (list :architecture architecture))))
    (if (eq inputs :from-blobs)
        (apply #'defharness project-id
               (append
                (list :specs specs
                      :tasks tasks
                      :obligations obligations
                      :candidate +ax-nil+
                      :events (vec)
                      :blob-bindings (vec (dict :blob "subject" :mode :subject-json)
                                          (dict :blob "model"
                                                :mode :json-row
                                                :event-id "model"
                                                :observation-kind :system/model)
                                          (dict :blob "faults"
                                                :mode :json-row
                                                :event-id "faults"
                                                :observation-kind :system/faults)))
                arch-kv))
        (let* ((checked (validate-blob-inputs "fault-injection-gate" inputs))
               (subject (blob-get checked "subject"))
               (events
                 (loop for nm in '("model" "faults")
                       for b = (blob-get checked nm)
                       when b
                         collect (dict :id nm
                                       :type :observation-recorded
                                       :payload (dict :kind (kw "system" nm)
                                                      :rows (vec (json-parse (blob-text b)))))))
               (*blobs-supplied-p* nil))
          (apply #'defharness project-id
                 (append
                  (list :specs specs
                        :tasks tasks
                        :obligations obligations
                        :candidate (if subject
                                       (dict :contract-digest :auto
                                             :source-digest (json-parse (blob-text subject)))
                                       +ax-nil+)
                        :events (axv:seq->ax-vec events))
                  arch-kv))))))

(defun visual-fault-gate (project-id system architecture fault-campaign
                          &key (reviewer nil rev-p)
                               (history-campaign nil hist-p)
                               (concrete nil conc-p)
                               (formal-suite nil suite-p)
                               (exclusions nil excl-p)
                               (inputs :from-blobs inputs-p))
  (when (ax-nil? architecture)
    (axv:invalid! "visual-fault-gate requires a non-nil architecture map" nil))
  (when (and rev-p (ax-nil? reviewer))
    (axv:invalid! "visual-fault-gate :reviewer cannot be nil when supplied" nil))
  (when (and hist-p (ax-nil? history-campaign))
    (axv:invalid! "visual-fault-gate :history-campaign cannot be nil when supplied" nil))
  (when (and conc-p (ax-nil? concrete))
    (axv:invalid! "visual-fault-gate :concrete cannot be nil when supplied" nil))
  (when (and suite-p (ax-nil? formal-suite))
    (axv:invalid! "visual-fault-gate :formal-suite cannot be nil when supplied" nil))
  (when (and excl-p (ax-nil? exclusions))
    (axv:invalid! "visual-fault-gate :exclusions cannot be nil when supplied" nil))
  (when (and inputs-p (ax-nil? inputs))
    (axv:invalid! "visual-fault-gate :inputs cannot be nil when supplied" nil))
  (when (and conc-p (not (and rev-p hist-p)))
    (axv:invalid! "visual-fault-gate :concrete requires both :reviewer and :history-campaign"
                  (axv:ax-map-of "reason" (axv:kw "refinement-requires-review-and-histories"))))
  (let ((hcamp nil)
        (excl-vec nil)
        (obligations nil)
        (receipt-names nil))
    (when hist-p
      (setf hcamp (->ax history-campaign))
      (unless (axv:ax-map-p hcamp)
        (axv:invalid! "visual-fault-gate :history-campaign must be a map" nil))
      (when (axv:ax-map-contains-kw? hcamp "reviewer")
        (axv:invalid! "visual-fault-gate :history-campaign must not include :reviewer"
                      (axv:ax-map-of "reason" (axv:kw "unexpected-history-campaign-reviewer")))))
    (when excl-p
      (setf excl-vec (%coerce-strict-seq->ax-vec exclusions "visual-fault-gate :exclusions")))
    (when rev-p
      (push (defobligation "review" :contract-review
              :reviewer reviewer :observation-kind :system/review)
            obligations)
      (push "review" receipt-names))
    (push (defobligation "behavior" :finite-system
            :binding :bound :system system :observation-kind :system/model)
          obligations)
    (push "model" receipt-names)
    (push (defobligation "faults" :fault-injection
            :model "behavior"
            :campaign fault-campaign
            :observation-kind :system/faults)
          obligations)
    (push "faults" receipt-names)
    (when hist-p
      (push (defobligation "histories" :history-suite
              :model "behavior"
              :campaign hcamp
              :observation-kind :system/runs)
            obligations)
      (push "runs" receipt-names))
    (when conc-p
      (push (defobligation "refinement" :finite-refinement
              :model "behavior"
              :concrete concrete
              :observation-kind :system/concrete)
            obligations)
      (push "concrete" receipt-names))
    (when suite-p
      ;; Formal proofs run via --z3 or :evidence-recorded; never add a :json-row blob binding.
      (push (defobligation "proofs" :formal-proof :suite formal-suite)
            obligations))
    (setf obligations (nreverse obligations)
          receipt-names (nreverse receipt-names))
    (let* ((ob-ids (axv:seq->ax-set (mapcar (lambda (ob) (axv:ax-map-get-kw ob "id")) obligations)))
           (specs (if rev-p
                      (vec (defspec "system" "r1" :review-required))
                      (vec (defspec "system" "r1" :accepted))))
           (tasks (if rev-p
                      (vec (deftask "review-design" :spec "system" :obligations (set-of "review"))
                           (deftask "check-system" :spec "system"
                             :scope (set-of "src/")
                             :depends-on (set-of "review-design")
                             :obligations ob-ids))
                      (vec (deftask "check-system" :spec "system"
                             :scope (set-of "src/")
                             :obligations ob-ids))))
           (obs-vec (axv:seq->ax-vec obligations))
           (extra-kvs (append (list :architecture architecture)
                              (when excl-p (list :exclusions excl-vec)))))
      (if (eq inputs :from-blobs)
          (let ((bindings
                  (cons (dict :blob "subject" :mode :subject-json)
                        (loop for nm in receipt-names
                              collect (dict :blob nm
                                            :mode :json-row
                                            :event-id nm
                                            :observation-kind (kw "system" nm))))))
            (apply #'defharness project-id
                   (append
                    (list :specs specs
                          :tasks tasks
                          :obligations obs-vec
                          :candidate +ax-nil+
                          :events (vec)
                          :blob-bindings (axv:seq->ax-vec bindings))
                    extra-kvs)))
          (let* ((checked (validate-blob-inputs "visual-fault-gate" inputs))
                 (subject (blob-get checked "subject"))
                 (events
                   (loop for nm in receipt-names
                         for b = (blob-get checked nm)
                         when b
                           collect (dict :id nm
                                         :type :observation-recorded
                                         :payload (dict :kind (kw "system" nm)
                                                        :rows (vec (json-parse (blob-text b)))))))
                 (*blobs-supplied-p* nil))
            (apply #'defharness project-id
                   (append
                    (list :specs specs
                          :tasks tasks
                          :obligations obs-vec
                          :candidate (if subject
                                         (dict :contract-digest :auto
                                               :source-digest (json-parse (blob-text subject)))
                                         +ax-nil+)
                          :events (axv:seq->ax-vec events))
                    extra-kvs)))))))

;;; ------------------------------------------------------------------
;;; Pure canonical emission and reviewer inspection

(defun emit-edn (value)
  (let ((v (->ax value)))
    (axv:check-strict-data! v)
    (%check-edn-keywords! v)
    (axc:edn-str v)))

(defun emit-json (value)
  (let ((v (->ax value)))
    (axv:check-strict-data! v)
    (%check-edn-keywords! v)
    (axc:json-str v)))

(defun contract-digest (harness)
  (let ((h (->ax harness)))
    (axv:check-strict-data! h)
    (axh:validate-harness! h)
    (let* ((resolved (axh:validate-harness!
                      (axh:bind-auto-digests
                       (axh:resolve-blob-bindings! h (axv:pairs->ax-map nil)))))
           (keys '("schema/version" "project/id" "specs" "tasks" "obligations"
                   "rules" "invariants" "gates" "required-observations")))
      (when (axv:ax-map-contains-kw? resolved "exclusions")
        (setf keys (append keys '("exclusions"))))
      (when (axv:ax-map-contains-kw? resolved "architecture")
        (setf keys (append keys '("architecture"))))
      (axc:digest (axv:ax-map-select-keys resolved keys)))))

(defun %md-code (text)
  (with-output-to-string (out)
    (write-char #\` out)
    (let ((len (length text)))
      (loop for ch across text
            for code = (char-code ch)
            for i from 0
            do (if (or (< code 32) (<= 127 code 159) (= code 96) (= code 124)
                       (find ch "<>&\\")
                       (and (= code 32) (or (zerop i) (= i (1- len))))
                       (<= #x200b code #x200f) (<= #x2028 code #x202e)
                       (<= #x2060 code #x206f) (= code #xfeff))
                   (format out "\\u~4,'0X" code)
                   (write-char ch out))))
    (write-char #\` out)))

(defun %md-label (val)
  (cond
    ((or (null val) (axv:ax-nil-p val)) "none")
    ((axv:ax-str-p val) (axv:ax-str-val val))
    ((axv:ax-kw-p val) (axv:kw-full-name val))
    (t (axc:edn-str val))))

(defun %md-join-labels (coll)
  (let ((items (ax-items coll)))
    (if items
        (axv:str-join ", " (mapcar #'%md-label items))
        "—")))

(defun %write-fenced-block (out lang body)
  (format out "```~A~%~A" lang body)
  (unless (and (plusp (length body))
               (char= (char body (1- (length body))) #\Newline))
    (terpri out))
  (format out "```~%"))

(defun %write-exclusions-table (out exclusions)
  (when exclusions
    (format out "~%## Declared Exclusions~%~%")
    (format out "| ID | Category | Scope | Reason |~%| --- | --- | --- | --- |~%")
    (dolist (ex exclusions)
      (let* ((has-scope (and (axv:ax-map-p ex)
                             (axv:ax-map-contains-kw? ex "scope")
                             (not (ax-nil? (axv:ax-map-get-kw ex "scope")))))
             (scope-cell (if has-scope
                             (%md-code (%md-label (axv:ax-map-get-kw ex "scope")))
                             "—")))
        (format out "| ~A | ~A | ~A | ~A |~%"
                (%md-code (%md-label (axv:ax-map-get-kw ex "id")))
                (%md-code (%md-label (axv:ax-map-get-kw ex "category")))
                scope-cell
                (%md-code (%md-label (axv:ax-map-get-kw ex "reason"))))))))

(defun %write-architecture-inspection (out arch)
  (when (axv:ax-map-p arch)
    (let ((sys (axv:ax-map-get-kw arch "system"))
          (cont (axv:ax-map-get-kw arch "container"))
          (comps (ax-items (axv:ax-map-get-kw arch "components"))))
      (format out "~%## Declared Architecture~%~%")
      (format out "- **System:** ~A — ~A~%"
              (%md-code (%md-label (axv:ax-map-get-kw sys "name")))
              (%md-code (%md-label (axv:ax-map-get-kw sys "purpose"))))
      (format out "- **Container:** ~A (~A) — ~A~%"
              (%md-code (%md-label (axv:ax-map-get-kw cont "name")))
              (%md-code (%md-label (axv:ax-map-get-kw cont "technology")))
              (%md-code (%md-label (axv:ax-map-get-kw cont "purpose"))))
      (when (axv:ax-map-contains-kw? arch "model")
        (format out "- **Model:** ~A~%"
                (%md-code (%md-label (axv:ax-map-get-kw arch "model")))))
      (when comps
        (format out "~%| ID | Name | Caller | Inputs | Code Pointer | Obligations |~%| --- | --- | --- | --- | --- | --- |~%")
        (dolist (comp comps)
          (let* ((code-map (when (axv:ax-map-contains-kw? comp "code")
                             (axv:ax-map-get-kw comp "code")))
                 (code-cell (if (axv:ax-map-p code-map)
                                (let ((file (%md-label (axv:ax-map-get-kw code-map "file")))
                                      (sym (%md-label (axv:ax-map-get-kw code-map "symbol")))
                                      (lines (when (axv:ax-map-contains-kw? code-map "lines")
                                               (%md-label (axv:ax-map-get-kw code-map "lines")))))
                                  (if lines
                                      (%md-code (format nil "~A:~A (~A)" file lines sym))
                                      (%md-code (format nil "~A (~A)" file sym))))
                                "—"))
                 (obs-cell (if (axv:ax-map-contains-kw? comp "obligations")
                               (%md-code (%md-join-labels (axv:ax-map-get-kw comp "obligations")))
                               "—")))
            (format out "| ~A | ~A | ~A | ~A | ~A | ~A |~%"
                    (%md-code (%md-label (axv:ax-map-get-kw comp "id")))
                    (%md-code (%md-label (axv:ax-map-get-kw comp "name")))
                    (%md-code (%md-label (axv:ax-map-get-kw comp "caller")))
                    (%md-code (%md-join-labels (axv:ax-map-get-kw comp "inputs")))
                    code-cell
                    obs-cell)))
        (let ((dep-rows
                (loop for comp in comps
                      when (and (axv:ax-map-p comp)
                                (axv:ax-map-contains-kw? comp "depends-on"))
                        append (loop for dep in (ax-items (axv:ax-map-get-kw comp "depends-on"))
                                     when (axv:ax-map-p dep)
                                       collect (list (axv:ax-map-get-kw comp "id")
                                                     (axv:ax-map-get-kw dep "target")
                                                     (axv:ax-map-get-kw dep "relationship"))))))
          (when dep-rows
            (format out "~%### Component Dependencies~%~%")
            (format out "| Source | Target | Relationship |~%| --- | --- | --- |~%")
            (dolist (row dep-rows)
              (format out "| ~A | ~A | ~A |~%"
                      (%md-code (%md-label (first row)))
                      (%md-code (%md-label (second row)))
                      (%md-code (%md-label (third row)))))))))))

(defun %write-fault-campaigns-inspection (out obligations)
  (let ((fault-obs (remove-if-not
                    (lambda (ob)
                      (and (axv:ax-map-p ob)
                           (axv:kw-is (axv:ax-map-get-kw ob "kind") nil "fault-injection")))
                    obligations)))
    (when fault-obs
      (format out "~%## Fault Injection Campaigns~%")
      (dolist (ob fault-obs)
        (let* ((camp (axv:ax-map-get-kw ob "campaign"))
               (scenarios (when (axv:ax-map-p camp)
                            (ax-items (axv:ax-map-get-kw camp "scenarios"))))
               (req-cov (and (axv:ax-map-p camp)
                             (axv:ax-map-contains-kw? camp "require-component-coverage?")
                             (axv:ax-equal (axv:ax-map-get-kw camp "require-component-coverage?") axv:+true+)))
               (req-fks (when (and (axv:ax-map-p camp)
                                   (axv:ax-map-contains-kw? camp "required-fault-kinds"))
                          (axv:ax-map-get-kw camp "required-fault-kinds"))))
          (format out "~%### ~A (model ~A)~%~%"
                  (%md-code (%md-label (axv:ax-map-get-kw ob "id")))
                  (%md-code (%md-label (axv:ax-map-get-kw ob "model"))))
          (format out "- **Require component coverage:** ~A~%"
                  (%md-code (if req-cov "true" "false")))
          (when req-fks
            (format out "- **Required fault kinds:** ~A~%"
                    (%md-code (%md-join-labels req-fks))))
          (when scenarios
            (format out "~%| Scenario | Fault Kind | Mode | Inject At | Inputs | Component |~%| --- | --- | --- | --- | --- | --- |~%")
            (dolist (sc scenarios)
              (format out "| ~A | ~A | ~A | ~A | ~A | ~A |~%"
                      (%md-code (%md-label (axv:ax-map-get-kw sc "id")))
                      (%md-code (%md-label (axv:ax-map-get-kw sc "fault-kind")))
                      (%md-code (%md-label (axv:ax-map-get-kw sc "mode")))
                      (%md-code (%md-label (axv:ax-map-get-kw sc "inject-at")))
                      (%md-code (%md-join-labels (axv:ax-map-get-kw sc "inputs")))
                      (if (axv:ax-map-contains-kw? sc "component")
                          (%md-code (%md-label (axv:ax-map-get-kw sc "component")))
                          "—")))))))))

(defun %detect-and-validate-non-v2 (val)
  (unless (axv:ax-map-p val)
    (return-from %detect-and-validate-non-v2 "canonical-data"))
  (let ((sv (axv:ax-map-get-kw val "schema/version")))
    (when (and (axv:ax-int-p sv) (= 1 (axv:ax-int-val sv)))
      (cond
        ((and (axv:ax-map-contains-kw? val "contract")
              (axv:ax-map-contains-kw? val "policy"))
         (axk1:validate-scenario! val)
         (return-from %detect-and-validate-non-v2 "v1-scenario"))
        ((axv:ax-map-contains-kw? val "declarations")
         (axsmt:validate-suite! val)
         (return-from %detect-and-validate-non-v2 "formal-suite"))
        ((let ((k (axv:ax-map-get-kw val "kind")))
           (and (axv:ax-kw-p k)
                (or (axv:kw-is k nil "proof")
                    (axv:kw-is k nil "witness")
                    (axv:kw-is k nil "mutant"))))
         (axsmt:validate-declaration! val)
         (return-from %detect-and-validate-non-v2 "formal-declaration"))
        ((axv:ax-map-contains-kw? val "domains")
         (axrel:compile-model val)
         (return-from %detect-and-validate-non-v2 "relation-model")))))
  "canonical-data")

(defun inspect-markdown (source-text value &key source-path)
  (let* ((src-str (ax-string-val source-text))
         (path-str (when (and source-path (not (ax-nil? source-path)))
                     (ax-string-val source-path)))
         (v (->ax value)))
    (axv:check-strict-data! v)
    (let ((edn-text (axc:edn-str v)))
      (if (axh:is-v2-harness-p v)
          (let* ((cdig (contract-digest v))
                 (pid (%md-label (axv:ax-map-get-kw v "project/id")))
                 (specs (ax-items (axv:ax-map-get-kw v "specs" (axv:ax-vec-of))))
                 (tasks (ax-items (axv:ax-map-get-kw v "tasks" (axv:ax-vec-of))))
                 (obligations (ax-items (axv:ax-map-get-kw v "obligations" (axv:ax-vec-of))))
                 (bindings (when (axv:ax-map-contains-kw? v "blob-bindings")
                             (ax-items (axv:ax-map-get-kw v "blob-bindings"))))
                 (arch (when (axv:ax-map-contains-kw? v "architecture")
                         (axv:ax-map-get-kw v "architecture")))
                 (exclusions (when (axv:ax-map-contains-kw? v "exclusions")
                               (ax-items (axv:ax-map-get-kw v "exclusions")))))
            (with-output-to-string (out)
              (format out "# Axiom Contract Inspection: ~A~%~%" (%md-code pid))
              (when path-str
                (format out "- **Source:** ~A~%" (%md-code path-str)))
              (format out "- **Schema:** v2 meta-harness~%")
              (format out "- **Project ID:** ~A~%" (%md-code pid))
              (format out "- **Contract Digest:** ~A~%" (%md-code cdig))
              (format out "- **Counts:** ~D spec(s), ~D task(s), ~D obligation(s)~%"
                      (length specs) (length tasks) (length obligations))
              (when bindings
                (format out "~%## Declared Blob Bindings~%~%")
                (format out "| Blob | Mode | Event ID | Observation Kind |~%| --- | --- | --- | --- |~%")
                (dolist (b bindings)
                  (format out "| ~A | ~A | ~A | ~A |~%"
                          (%md-code (%md-label (axv:ax-map-get-kw b "blob")))
                          (%md-code (%md-label (axv:ax-map-get-kw b "mode")))
                          (%md-code (%md-label (axv:ax-map-get-kw b "event-id")))
                          (%md-code (%md-label (axv:ax-map-get-kw b "observation-kind"))))))
              (when specs
                (format out "~%## Specs~%~%")
                (format out "| ID | Revision | State |~%| --- | --- | --- |~%")
                (dolist (sp specs)
                  (format out "| ~A | ~A | ~A |~%"
                          (%md-code (%md-label (axv:ax-map-get-kw sp "id")))
                          (%md-code (%md-label (axv:ax-map-get-kw sp "revision")))
                          (%md-code (%md-label (axv:ax-map-get-kw sp "state"))))))
              (when tasks
                (format out "~%## Tasks~%~%")
                (format out "| ID | Spec | Depends On | Obligations |~%| --- | --- | --- | --- |~%")
                (dolist (tk tasks)
                  (format out "| ~A | ~A | ~A | ~A |~%"
                          (%md-code (%md-label (axv:ax-map-get-kw tk "id")))
                          (%md-code (%md-label (axv:ax-map-get-kw tk "spec")))
                          (%md-code (%md-join-labels (axv:ax-map-get-kw tk "depends-on")))
                          (%md-code (%md-join-labels (axv:ax-map-get-kw tk "obligations"))))))
              (when obligations
                (format out "~%## Obligations~%~%")
                (format out "| ID | Kind | Observation Kind |~%| --- | --- | --- |~%")
                (dolist (ob obligations)
                  (format out "| ~A | ~A | ~A |~%"
                          (%md-code (%md-label (axv:ax-map-get-kw ob "id")))
                          (%md-code (%md-label (axv:ax-map-get-kw ob "kind")))
                          (%md-code (%md-label (axv:ax-map-get-kw ob "observation-kind"))))))
              (%write-architecture-inspection out arch)
              (%write-fault-campaigns-inspection out obligations)
              (%write-exclusions-table out exclusions)
              (format out "~%## Common Lisp Source~%~%")
              (%write-fenced-block out "lisp" src-str)
              (format out "~%## Expanded Canonical v1 EDN~%~%")
              (%write-fenced-block out "edn" edn-text)))
          (let* ((art-kind (%detect-and-validate-non-v2 v))
                 (data-digest (axc:digest v))
                 (art-id (when (and (axv:ax-map-p v) (axv:ax-map-contains-kw? v "id"))
                           (%md-label (axv:ax-map-get-kw v "id")))))
            (with-output-to-string (out)
              (if art-id
                  (format out "# Axiom Artifact Inspection: ~A~%~%" (%md-code art-id))
                  (format out "# Axiom Artifact Inspection~%~%"))
              (when path-str
                (format out "- **Source:** ~A~%" (%md-code path-str)))
              (format out "- **Artifact Kind:** ~A~%" (%md-code art-kind))
              (when art-id
                (format out "- **ID:** ~A~%" (%md-code art-id)))
              (format out "- **Canonical Digest:** ~A~%" (%md-code data-digest))
              (when (axv:ax-map-p v)
                (let ((decls (when (axv:ax-map-contains-kw? v "declarations")
                               (ax-items (axv:ax-map-get-kw v "declarations"))))
                      (invs (when (axv:ax-map-contains-kw? v "invariants")
                              (ax-items (axv:ax-map-get-kw v "invariants"))))
                      (exclusions (when (axv:ax-map-contains-kw? v "exclusions")
                                    (ax-items (axv:ax-map-get-kw v "exclusions"))))
                      (contract (when (axv:ax-map-contains-kw? v "contract")
                                  (axv:ax-map-get-kw v "contract"))))
                  (when decls
                    (format out "~%## Declarations~%~%")
                    (format out "| ID | Kind |~%| --- | --- |~%")
                    (dolist (d decls)
                      (format out "| ~A | ~A |~%"
                              (%md-code (%md-label (axv:ax-map-get-kw d "id")))
                              (%md-code (%md-label (axv:ax-map-get-kw d "kind"))))))
                  (when invs
                    (format out "~%## Invariants~%~%")
                    (format out "| ID |~%| --- |~%")
                    (dolist (inv invs)
                      (format out "| ~A |~%"
                              (%md-code (%md-label (axv:ax-map-get-kw inv "id"))))))
                  (%write-exclusions-table out exclusions)
                  (when (and (axv:ax-map-p contract) (axv:ax-map-contains-kw? contract "tasks"))
                    (let ((tks (ax-items (axv:ax-map-get-kw contract "tasks"))))
                      (when tks
                        (format out "~%## Tasks~%~%")
                        (format out "| ID | Spec | Obligations |~%| --- | --- | --- |~%")
                        (dolist (tk tks)
                          (format out "| ~A | ~A | ~A |~%"
                                  (%md-code (%md-label (axv:ax-map-get-kw tk "id")))
                                  (%md-code (%md-label (axv:ax-map-get-kw tk "spec")))
                                  (%md-code (%md-join-labels (axv:ax-map-get-kw tk "obligations"))))))))))
              (format out "~%## Common Lisp Source~%~%")
              (%write-fenced-block out "lisp" src-str)
              (format out "~%## Expanded Canonical v1 EDN~%~%")
              (%write-fenced-block out "edn" edn-text)))))))
