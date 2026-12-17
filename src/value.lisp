;;;; Pure immutable value AST, error conditions, bounds checking, and
;;;; compile-time closed-map schema macro (axiom.value).

(in-package #:axiom.value)

(defconstant +max-bytes+ 262144)
(defconstant +max-depth+ 32)
(defconstant +max-nodes+ 20000)
(defconstant +int64-min+ (- (expt 2 63)))
(defconstant +int64-max+ (1- (expt 2 63)))

;;; ------------------------------------------------------------------
;;; Errors & conditions

(define-condition axiom-error (error)
  ((kind :initarg :kind :reader axiom-error-kind)
   (message :initarg :message :reader axiom-error-message)
   (details :initarg :details :initform nil :reader axiom-error-details))
  (:report (lambda (c stream)
             (format stream "~A: ~A" (axiom-error-kind c) (axiom-error-message c)))))

(defun signal-axiom-error (kind message &optional details)
  (error 'axiom-error :kind kind :message message :details details))

(defun invalid! (message &optional details)
  (signal-axiom-error :invalid message details))

(defun operational! (message &optional details)
  (signal-axiom-error :operational message details))

(defun duplicate! (message &optional details)
  (signal-axiom-error :duplicate message details))

(defun retry-exhausted! (message &optional details)
  (signal-axiom-error :retry-exhausted message details))

(defun incomplete-obs! (message &optional details)
  (signal-axiom-error :incomplete-observation message details))

(defun ensure! (condition message &optional details)
  (unless condition
    (invalid! message details)))

;;; ------------------------------------------------------------------
;;; Text & string utilities (pure CL, zero I/O)

(defun valid-text-p (s)
  (and (cl:stringp s)
       (loop for ch across s
             for code = (char-code ch)
             never (<= #xD800 code #xDFFF))))

(defun string? (x)
  (cl:stringp x))

(defun valid-text! (s)
  (unless (valid-text-p s)
    (invalid! "Unpaired Unicode surrogate" nil))
  s)

(defun ws-char-p (ch)
  (let ((c (char-code ch)))
    (or (= c 32) (= c 9) (= c 10) (= c 13) (= c 11) (= c 12)
        (= c #x00A0) (= c #x1680) (<= #x2000 c #x200A)
        (= c #x2028) (= c #x2029) (= c #x202F) (= c #x205F) (= c #x3000))))

(defun str-blank-p (s)
  (or (null s)
      (not (cl:stringp s))
      (every #'ws-char-p s)))

(defun non-blank-str-p (s &optional max-len)
  (and (cl:stringp s)
       (not (str-blank-p s))
       (or (null max-len) (<= (length s) max-len))))

(defun str-trim (s)
  (let* ((n (length s))
         (start (or (position-if-not #'ws-char-p s) n))
         (end (if (= start n)
                  start
                  (1+ (position-if-not #'ws-char-p s :from-end t)))))
    (subseq s start end)))

(defun str-starts-with-p (s prefix)
  (and (>= (length s) (length prefix))
       (string= s prefix :end1 (length prefix))))

(defun str-ends-with-p (s suffix)
  (let ((slen (length s))
        (plen (length suffix)))
    (and (>= slen plen)
         (string= s suffix :start1 (- slen plen)))))

(defun str-split (s sep-char &key omit-empty)
  (let ((res nil)
        (start 0)
        (n (length s)))
    (loop for i from 0 below n
          when (char= (char s i) sep-char)
            do (let ((piece (subseq s start i)))
                 (unless (and omit-empty (zerop (length piece)))
                   (push piece res)))
               (setf start (1+ i))
          finally (let ((piece (subseq s start n)))
                    (unless (and omit-empty (zerop (length piece)))
                      (push piece res))))
    (nreverse res)))

(defun str-join (sep items)
  (with-output-to-string (out)
    (loop for first = t then nil
          for item in items
          do (unless first (write-string sep out))
             (write-string item out))))

(defun str-lower (s)
  (string-downcase s))

(defun hex-digit-value (ch)
  (let ((c (char-code ch)))
    (cond
      ((<= 48 c 57) (- c 48))
      ((<= 97 c 102) (+ 10 (- c 97)))
      ((<= 65 c 70) (+ 10 (- c 65)))
      (t nil))))

(defun lower-hex-char-p (ch)
  (let ((c (char-code ch)))
    (or (<= 48 c 57) (<= 97 c 102))))

(defun int64-p (n)
  (and (cl:integerp n) (<= +int64-min+ n +int64-max+)))

(defun parse-strict-int64 (s)
  (when (and (cl:stringp s) (plusp (length s)))
    (let ((pos 0)
          (n (length s)))
      (when (member (char s 0) '(#\- #\+) :test #'char=)
        (setf pos 1))
      (when (< pos n)
        (loop for i from pos below n
              for ch = (char s i)
              always (digit-char-p ch)
              finally (let ((val (parse-integer s)))
                        (when (int64-p val)
                          (return-from parse-strict-int64 val)))))))
  nil)

;;; ------------------------------------------------------------------
;;; Tagged Value AST Structs

(defstruct (ax-nil (:constructor %make-ax-nil))
  (tag :nil :read-only t))

(defparameter +nil+ (%make-ax-nil))

(defstruct (ax-bool (:constructor %make-ax-bool))
  (val nil :type boolean :read-only t))

(defparameter +true+ (%make-ax-bool :val t))
(defparameter +false+ (%make-ax-bool :val nil))

(defun ax-bool-of (b)
  (if b +true+ +false+))

(defstruct (ax-int (:constructor %make-ax-int))
  (val 0 :type integer :read-only t))

(defun make-ax-int (n)
  (unless (int64-p n)
    (invalid! "Integer outside signed 64-bit range" nil))
  (%make-ax-int :val n))

(defstruct (ax-str (:constructor %make-ax-str))
  (val "" :type string :read-only t))

(defun make-ax-str (s)
  (valid-text! s)
  (%make-ax-str :val (coerce s 'simple-string)))

(defstruct (ax-kw (:constructor %make-ax-kw))
  (ns nil :read-only t)
  (name "" :type string :read-only t))

(defun make-kw (ns name)
  (when ns (valid-text! ns))
  (valid-text! name)
  (unless (plusp (length name))
    (invalid! "Keyword name must be non-empty" nil))
  (%make-ax-kw :ns (when (and ns (plusp (length ns))) (coerce ns 'simple-string))
               :name (coerce name 'simple-string)))

(defun kw (full)
  (let ((slash (position #\/ full)))
    (if (and slash (plusp slash) (< (1+ slash) (length full)))
        (make-kw (subseq full 0 slash) (subseq full (1+ slash)))
        (make-kw nil full))))

(defun kw-full-name (k)
  (if (ax-kw-ns k)
      (concatenate 'string (ax-kw-ns k) "/" (ax-kw-name k))
      (ax-kw-name k)))

(defun kw-is (v ns name)
  (and (ax-kw-p v)
       (string= (ax-kw-name v) name)
       (if ns
           (and (ax-kw-ns v) (string= (ax-kw-ns v) ns))
           (null (ax-kw-ns v)))))

(defun ax-kw-val (v)
  (kw-full-name v))

(defstruct (ax-sym (:constructor %make-ax-sym))
  (ns nil :read-only t)
  (name "" :type string :read-only t))

(defun make-sym (ns name)
  (when ns (valid-text! ns))
  (valid-text! name)
  (%make-ax-sym :ns (when (and ns (plusp (length ns))) (coerce ns 'simple-string))
                :name (coerce name 'simple-string)))

(defun sym (full)
  (let ((slash (position #\/ full)))
    (if (and slash (plusp slash) (< (1+ slash) (length full))
             (not (string= full "/")))
        (make-sym (subseq full 0 slash) (subseq full (1+ slash)))
        (make-sym nil full))))

(defun sym-full-name (s)
  (if (ax-sym-ns s)
      (concatenate 'string (ax-sym-ns s) "/" (ax-sym-name s))
      (ax-sym-name s)))

(defstruct (ax-vec (:constructor %make-ax-vec))
  (items #() :type simple-vector :read-only t))

(defun ax-vec-of (&rest items)
  (%make-ax-vec :items (coerce items 'simple-vector)))

(defun seq->ax-vec (seq)
  (%make-ax-vec :items (coerce seq 'simple-vector)))

(defun ax-vec-conj (v item)
  (let* ((old (ax-vec-items v))
         (n (length old))
         (out (make-array (1+ n))))
    (replace out old)
    (setf (svref out n) item)
    (%make-ax-vec :items out)))

(defstruct (ax-list (:constructor %make-ax-list))
  (items #() :type simple-vector :read-only t))

(defun ax-list-of (&rest items)
  (%make-ax-list :items (coerce items 'simple-vector)))

(defun seq->ax-list (seq)
  (%make-ax-list :items (coerce seq 'simple-vector)))

(defstruct (ax-set (:constructor %make-ax-set))
  (items #() :type simple-vector :read-only t)
  (buckets nil :read-only t))

(defstruct (ax-map (:constructor %make-ax-map))
  (entries #() :type simple-vector :read-only t)
  (buckets nil :read-only t))

(defun ax-coll-p (x)
  (or (ax-vec-p x) (ax-list-p x) (ax-set-p x) (ax-map-p x)))

(defun ax-count (x)
  (cond
    ((ax-nil-p x) 0)
    ((ax-vec-p x) (length (ax-vec-items x)))
    ((ax-list-p x) (length (ax-list-items x)))
    ((ax-set-p x) (length (ax-set-items x)))
    ((ax-map-p x) (length (ax-map-entries x)))
    ((ax-str-p x) (length (ax-str-val x)))
    (t (invalid! "count unsupported on value type" nil))))

(defun ax-empty-p (x)
  (zerop (ax-count x)))

(defun ax-truthy-p (x)
  (not (or (ax-nil-p x)
           (and (ax-bool-p x) (not (ax-bool-val x))))))

;;; ------------------------------------------------------------------
;;; Order-independent equality & hashing

(declaim (ftype (function (t t) boolean) ax-equal)
         (ftype (function (t) (unsigned-byte 62)) ax-hash))

(defconstant +hash-mask+ (1- (expt 2 62)))

(defun mix62 (h x)
  (let* ((a (logand +hash-mask+ (+ (* h 16777619) x)))
         (b (logand +hash-mask+ (logxor a (ash a -29)))))
    b))

(defun str-hash62 (s)
  (let ((h 2166136261))
    (loop for ch across s
          do (setf h (logand +hash-mask+ (* (logxor h (char-code ch)) 16777619))))
    h))

(defun ax-hash (x)
  (cond
    ((ax-nil-p x) 1)
    ((ax-bool-p x) (if (ax-bool-val x) 2 3))
    ((ax-int-p x) (mix62 5 (logand +hash-mask+ (ax-int-val x))))
    ((ax-str-p x) (mix62 7 (str-hash62 (ax-str-val x))))
    ((ax-kw-p x) (mix62 (if (ax-kw-ns x) (str-hash62 (ax-kw-ns x)) 11)
                        (str-hash62 (ax-kw-name x))))
    ((ax-sym-p x) (mix62 (if (ax-sym-ns x) (str-hash62 (ax-sym-ns x)) 13)
                         (str-hash62 (ax-sym-name x))))
    ((ax-vec-p x)
     (let ((h 17))
       (loop for item across (ax-vec-items x)
             do (setf h (mix62 h (ax-hash item))))
       h))
    ((ax-list-p x)
     (let ((h 19))
       (loop for item across (ax-list-items x)
             do (setf h (mix62 h (ax-hash item))))
       h))
    ((ax-set-p x)
     (let ((h 23))
       (loop for item across (ax-set-items x)
             do (setf h (logand +hash-mask+ (+ h (ax-hash item)))))
       h))
    ((ax-map-p x)
     (let ((h 29))
       (loop for (k . v) across (ax-map-entries x)
             do (setf h (logand +hash-mask+
                                (+ h (logxor (ax-hash k)
                                             (mix62 31 (ax-hash v)))))))
       h))
    (t 0)))

(defun build-index-buckets (items key-fn)
  (let* ((n (length items))
         (nb (max 1 (* 2 n)))
         (buckets (make-array nb :initial-element nil)))
    (loop for i from 0 below n
          for item = (svref items i)
          for b = (mod (ax-hash (funcall key-fn item)) nb)
          do (push i (svref buckets b)))
    buckets))

(defun find-index-in-buckets (buckets items key-fn target)
  (let ((b (mod (ax-hash target) (length buckets))))
    (dolist (idx (svref buckets b) nil)
      (when (ax-equal (funcall key-fn (svref items idx)) target)
        (return idx)))))

(defun ax-set-index (s elem)
  (let ((items (ax-set-items s)))
    (if (ax-set-buckets s)
        (find-index-in-buckets (ax-set-buckets s) items #'identity elem)
        (loop for i from 0 below (length items)
              when (ax-equal (svref items i) elem) return i))))

(defun ax-set-contains? (s elem)
  (not (null (ax-set-index s elem))))

(defun ax-map-index (m key)
  (let ((entries (ax-map-entries m)))
    (if (ax-map-buckets m)
        (find-index-in-buckets (ax-map-buckets m) entries #'car key)
        (loop for i from 0 below (length entries)
              when (ax-equal (car (svref entries i)) key) return i))))

(defun ax-equal (a b)
  (or (eq a b)
      (cond
        ((ax-nil-p a) (ax-nil-p b))
        ((ax-bool-p a) (and (ax-bool-p b) (eq (ax-bool-val a) (ax-bool-val b))))
        ((ax-int-p a) (and (ax-int-p b) (= (ax-int-val a) (ax-int-val b))))
        ((ax-str-p a) (and (ax-str-p b) (string= (ax-str-val a) (ax-str-val b))))
        ((ax-kw-p a)
         (and (ax-kw-p b)
              (string= (ax-kw-name a) (ax-kw-name b))
              (if (ax-kw-ns a)
                  (and (ax-kw-ns b) (string= (ax-kw-ns a) (ax-kw-ns b)))
                  (null (ax-kw-ns b)))))
        ((ax-sym-p a)
         (and (ax-sym-p b)
              (string= (ax-sym-name a) (ax-sym-name b))
              (if (ax-sym-ns a)
                  (and (ax-sym-ns b) (string= (ax-sym-ns a) (ax-sym-ns b)))
                  (null (ax-sym-ns b)))))
        ((ax-vec-p a)
         (and (ax-vec-p b)
              (let ((ia (ax-vec-items a)) (ib (ax-vec-items b)))
                (and (= (length ia) (length ib))
                     (loop for x across ia for y across ib always (ax-equal x y))))))
        ((ax-list-p a)
         (and (ax-list-p b)
              (let ((ia (ax-list-items a)) (ib (ax-list-items b)))
                (and (= (length ia) (length ib))
                     (loop for x across ia for y across ib always (ax-equal x y))))))
        ((ax-set-p a)
         (and (ax-set-p b)
              (= (length (ax-set-items a)) (length (ax-set-items b)))
              (loop for x across (ax-set-items a) always (ax-set-contains? b x))))
        ((ax-map-p a)
         (and (ax-map-p b)
              (= (length (ax-map-entries a)) (length (ax-map-entries b)))
              (loop for (k . v) across (ax-map-entries a)
                    for idx = (ax-map-index b k)
                    always (and idx (ax-equal v (cdr (svref (ax-map-entries b) idx)))))))
        (t nil))))

;;; ------------------------------------------------------------------
;;; Set and Map constructors & immutable combinators

(defun seq->ax-set (seq &key reject-duplicates)
  (let* ((raw (coerce seq 'simple-vector))
         (n (length raw)))
    (if (<= n 16)
        (let ((acc (make-array n :fill-pointer 0)))
          (loop for item across raw
                do (if (loop for j from 0 below (length acc)
                             thereis (ax-equal (aref acc j) item))
                       (when reject-duplicates
                         (invalid! "Duplicate set element" nil))
                       (vector-push item acc)))
          (%make-ax-set :items (coerce acc 'simple-vector) :buckets nil))
        (let* ((nb (* 2 n))
               (buckets (make-array nb :initial-element nil))
               (acc (make-array n :fill-pointer 0)))
          (loop for item across raw
                for h = (mod (ax-hash item) nb)
                do (if (dolist (idx (svref buckets h) nil)
                         (when (ax-equal (aref acc idx) item)
                           (return t)))
                       (when reject-duplicates
                         (invalid! "Duplicate set element" nil))
                       (let ((idx (vector-push item acc)))
                         (push idx (svref buckets h)))))
          (let ((items (coerce acc 'simple-vector)))
            (%make-ax-set :items items
                          :buckets (when (> (length items) 16)
                                     (build-index-buckets items #'identity))))))))

(defun ax-set-of (&rest items)
  (seq->ax-set items))

(defun ax-set-conj (s item)
  (if (ax-set-contains? s item)
      s
      (let* ((old (ax-set-items s))
             (n (length old))
             (new (make-array (1+ n))))
        (replace new old)
        (setf (svref new n) item)
        (%make-ax-set :items new
                      :buckets (when (> (1+ n) 16)
                                 (build-index-buckets new #'identity))))))

(defun ax-set-subset-p (sub sup)
  (loop for item across (ax-set-items sub)
        always (ax-set-contains? sup item)))

(defun ax-set-diff (a b)
  (let ((acc nil))
    (loop for item across (ax-set-items a)
          unless (ax-set-contains? b item)
            do (push item acc))
    (seq->ax-set (nreverse acc))))

(defun pairs->ax-map (pairs &key reject-duplicates)
  (let* ((raw (coerce pairs 'simple-vector))
         (n (length raw)))
    (if (<= n 16)
        (let ((acc (make-array n :fill-pointer 0)))
          (loop for (k . v) across raw
                for existing = (loop for j from 0 below (length acc)
                                     when (ax-equal (car (aref acc j)) k)
                                       return j)
                do (if existing
                       (if reject-duplicates
                           (invalid! "Duplicate map key" nil)
                           (setf (aref acc existing) (cons k v)))
                       (vector-push (cons k v) acc)))
          (%make-ax-map :entries (coerce acc 'simple-vector) :buckets nil))
        (let* ((nb (* 2 n))
               (buckets (make-array nb :initial-element nil))
               (acc (make-array n :fill-pointer 0)))
          (loop for (k . v) across raw
                for h = (mod (ax-hash k) nb)
                for existing = (dolist (idx (svref buckets h) nil)
                                 (when (ax-equal (car (aref acc idx)) k)
                                   (return idx)))
                do (if existing
                       (if reject-duplicates
                           (invalid! "Duplicate map key" nil)
                           (setf (aref acc existing) (cons k v)))
                       (let ((idx (vector-push (cons k v) acc)))
                         (push idx (svref buckets h)))))
          (let ((entries (coerce acc 'simple-vector)))
            (%make-ax-map :entries entries
                          :buckets (when (> (length entries) 16)
                                     (build-index-buckets entries #'car))))))))

(defun ax-map-of (&rest kvs)
  (unless (evenp (length kvs))
    (invalid! "Odd number of map entries" nil))
  (let ((pairs nil))
    (loop for (k v) on kvs by #'cddr
          do (push (cons (if (cl:stringp k) (kw k) k) v) pairs))
    (pairs->ax-map (nreverse pairs))))

(defun ax-map-get (m key &optional default)
  (if (ax-map-p m)
      (let ((idx (ax-map-index m key)))
        (if idx (cdr (svref (ax-map-entries m) idx)) default))
      default))

(defun ax-map-contains? (m key)
  (and (ax-map-p m)
       (not (null (ax-map-index m key)))))

(defun ax-map-get-kw (m ns-name &optional default)
  (if (ax-map-p m)
      (let* ((slash (position #\/ ns-name))
             (ns (when (and slash (plusp slash) (< (1+ slash) (length ns-name)))
                   (subseq ns-name 0 slash)))
             (name (if ns (subseq ns-name (1+ slash)) ns-name)))
        (if (> (length (ax-map-entries m)) 16)
            (ax-map-get m (make-kw ns name) default)
            (loop for (k . v) across (ax-map-entries m)
                  when (kw-is k ns name) return v
                  finally (return default))))
      default))

(defun ax-map-contains-kw? (m ns-name)
  (ax-map-contains? m (kw ns-name)))

(defun ax-map-get-str (m s &optional default)
  (ax-map-get m (make-ax-str s) default))

(defun ax-get-in (v keys &optional default)
  (let ((cur v))
    (dolist (k keys cur)
      (cond
        ((ax-map-p cur)
         (let* ((key-obj (if (cl:stringp k) (kw k) k))
                (idx (ax-map-index cur key-obj)))
           (unless idx (return-from ax-get-in default))
           (setf cur (cdr (svref (ax-map-entries cur) idx)))))
        (t (return-from ax-get-in default))))))

(defun ax-map-assoc (m key val)
  (let* ((entries (ax-map-entries m))
         (idx (ax-map-index m key))
         (n (length entries)))
    (if idx
        (let ((out (copy-seq entries)))
          (setf (svref out idx) (cons key val))
          (%make-ax-map :entries out :buckets (ax-map-buckets m)))
        (let ((out (make-array (1+ n))))
          (replace out entries)
          (setf (svref out n) (cons key val))
          (%make-ax-map :entries out
                        :buckets (when (> (1+ n) 16)
                                   (build-index-buckets out #'car)))))))

(defun ax-map-assoc-kw (m ns-name val)
  (ax-map-assoc m (kw ns-name) val))

(defun ax-map-dissoc (m key)
  (let ((idx (ax-map-index m key)))
    (if (null idx)
        m
        (let* ((entries (ax-map-entries m))
               (n (length entries))
               (out (make-array (1- n))))
          (let ((j 0))
            (loop for i from 0 below n
                  when (/= i idx)
                    do (setf (svref out j) (svref entries i))
                       (incf j)))
          (%make-ax-map :entries out
                        :buckets (when (> (1- n) 16)
                                   (build-index-buckets out #'car)))))))

(defun ax-map-dissoc-kw (m ns-name)
  (ax-map-dissoc m (kw ns-name)))

(defun ax-map-merge (&rest maps)
  (let ((pairs nil))
    (dolist (m maps)
      (when (and m (not (ax-nil-p m)))
        (unless (ax-map-p m)
          (invalid! "merge expects map arguments" nil))
        (loop for entry across (ax-map-entries m)
              do (push entry pairs))))
    (pairs->ax-map (nreverse pairs))))

(defun ax-map-select-keys (m kw-list)
  (let ((pairs nil))
    (dolist (k kw-list)
      (let* ((key (if (cl:stringp k) (kw k) k))
             (idx (ax-map-index m key)))
        (when idx
          (push (svref (ax-map-entries m) idx) pairs))))
    (pairs->ax-map (nreverse pairs))))

(defun ax-map-keys (m)
  (loop for (k . nil) across (ax-map-entries m) collect k))

(defun ax-map-vals (m)
  (loop for (nil . v) across (ax-map-entries m) collect v))

;;; ------------------------------------------------------------------
;;; Bounds check & strict data invariant (mirrors contract/check-value!)

(defun check-strict-data! (value)
  (let ((stack (list (cons value 0)))
        (count 0))
    (loop while stack
          for (x . depth) = (pop stack)
          do (when (>= count +max-nodes+)
               (invalid! "EDN node limit exceeded" nil))
             (when (> depth +max-depth+)
               (invalid! "EDN nesting limit exceeded" nil))
             (cond
               ((or (ax-nil-p x) (ax-bool-p x)) nil)
               ((ax-int-p x)
                (unless (int64-p (ax-int-val x))
                  (invalid! "Unsupported EDN type" nil)))
               ((ax-str-p x)
                (valid-text! (ax-str-val x)))
               ((ax-kw-p x)
                (valid-text! (ax-kw-name x))
                (when (ax-kw-ns x) (valid-text! (ax-kw-ns x))))
               ((ax-vec-p x)
                (let* ((items (ax-vec-items x))
                       (nd (1+ depth)))
                  (loop for i from (1- (length items)) downto 0
                        do (push (cons (svref items i) nd) stack))))
               ((ax-set-p x)
                (let* ((items (ax-set-items x))
                       (nd (1+ depth)))
                  (loop for i from (1- (length items)) downto 0
                        do (push (cons (svref items i) nd) stack))))
               ((ax-map-p x)
                (let* ((entries (ax-map-entries x))
                       (nd (1+ depth)))
                  (loop for i from (1- (length entries)) downto 0
                        for (k . v) = (svref entries i)
                        do (push (cons v nd) stack)
                           (push (cons k nd) stack))))
               (t (invalid! "Unsupported EDN type" nil)))
             (incf count))
    value))

;;; ------------------------------------------------------------------
;;; Common predicate validators

(defun ascii-alnum-p (ch)
  (let ((c (char-code ch)))
    (or (<= 65 c 90) (<= 97 c 122) (<= 48 c 57))))

(defun id-str-p (s)
  (and (cl:stringp s)
       (<= 1 (length s) 128)
       (ascii-alnum-p (char s 0))
       (loop for i from 1 below (length s)
             for ch = (char s i)
             always (or (ascii-alnum-p ch)
                        (member ch '(#\. #\_ #\/ #\-) :test #'char=)))))

(defun id-val-p (v)
  (and (ax-str-p v) (id-str-p (ax-str-val v))))

(defun id-set-p (v)
  (and (ax-set-p v)
       (loop for elem across (ax-set-items v) always (id-val-p elem))))

(defun digest-str-p (s)
  (and (cl:stringp s)
       (= (length s) 71)
       (str-starts-with-p s "sha256:")
       (loop for i from 7 below 71 always (lower-hex-char-p (char s i)))))

(defun sha40-str-p (s)
  (and (cl:stringp s)
       (= (length s) 40)
       (loop for ch across s always (lower-hex-char-p ch))))

(defun sha-str-p (s)
  (and (cl:stringp s)
       (or (= (length s) 40) (= (length s) 64))
       (loop for ch across s always (lower-hex-char-p ch))))

(defun non-neg-int-p (v)
  (and (ax-int-p v) (>= (ax-int-val v) 0)))

(defun pos-int-p (v)
  (and (ax-int-p v) (> (ax-int-val v) 0)))

(defun file-mode-p (s)
  (and (cl:stringp s)
       (= (length s) 6)
       (loop for ch across s
             for c = (char-code ch)
             always (<= 48 c 55))))

(defun path-p (s)
  (and (cl:stringp s)
       (not (str-blank-p s))
       (valid-text-p s)
       (loop for ch across s
             for c = (char-code ch)
             never (or (char= ch #\\) (char= ch #\:)
                       (<= c #x1F) (<= #x7F c #x9F)))
       (every (lambda (seg)
                (and (plusp (length seg))
                     (not (string= seg "."))
                     (not (string= seg ".."))))
              (str-split s #\/))))

(defun prefix-p (s)
  (and (cl:stringp s)
       (str-ends-with-p s "/")
       (path-p (subseq s 0 (1- (length s))))))

(defun repo-slug-p (s)
  (and (non-blank-str-p s)
       (let ((parts (str-split s #\/)))
         (and (= (length parts) 2)
              (non-blank-str-p (first parts))
              (non-blank-str-p (second parts))
              (every (lambda (p) (notany #'ws-char-p p)) parts)))))

(defun shape! (value expected-kws context)
  (ensure! (ax-map-p value) "Expected a map" nil)
  (let* ((entries (ax-map-entries value))
         (n (length expected-kws)))
    (ensure! (= (length entries) n) "Missing or unknown fields"
             (ax-map-of "context" (make-ax-str context)))
    (dolist (kstr expected-kws)
      (ensure! (ax-map-contains-kw? value kstr)
               "Missing or unknown fields"
               (ax-map-of "context" (make-ax-str context)))))
  value)

;;; ------------------------------------------------------------------
;;; Compile-time Closed-Map Schema Macro & Introspection Catalog

(defparameter *schema-catalog* nil)

(eval-when (:compile-toplevel :load-toplevel :execute)
  (defun %check-unique-schema-keys (keys)
    (let ((seen nil))
      (dolist (k keys)
        (when (member k seen :test #'string=)
          (error "Duplicate schema key in defschema: ~A" k))
        (push k seen)))))

(defmacro defschema (fn-name context-str required-kws &optional optional-kws)
  (%check-unique-schema-keys (append required-kws optional-kws))
  (let ((all-kws (append required-kws optional-kws)))
    `(progn
       (eval-when (:compile-toplevel :load-toplevel :execute)
         (setf *schema-catalog*
               (cons (list ,context-str ',required-kws ',optional-kws)
                     (remove ,context-str *schema-catalog*
                             :key #'first :test #'string=))))
       (defun ,fn-name (v)
         (unless (ax-map-p v)
           (invalid! "Expected a map" (ax-map-of "context" (make-ax-str ,context-str))))
         (dolist (rk ',required-kws)
           (unless (ax-map-contains-kw? v rk)
             (invalid! "Missing or unknown fields"
                       (ax-map-of "context" (make-ax-str ,context-str)))))
         (loop for (k . nil) across (ax-map-entries v)
               do (unless (and (ax-kw-p k)
                               (member (kw-full-name k) ',all-kws :test #'string=))
                    (invalid! "Missing or unknown fields"
                              (ax-map-of "context" (make-ax-str ,context-str)))))
         v))))
