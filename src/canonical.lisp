;;;; Pure-CL FIPS 180-4 SHA-256, Clojure-identical Canonical v1 encoding,
;;;; strict EDN printer, and RFC 8259 JSON serializer/parser.

(in-package #:axiom.canonical)

;;; ------------------------------------------------------------------
;;; Strict UTF-8 encoder (codepoints -> octets)

(defun utf8-encode (str)
  (let* ((slen (length str))
         (buf (make-array (* 4 slen) :element-type '(unsigned-byte 8) :fill-pointer 0)))
    (loop for i from 0 below slen
          for code = (char-code (char str i))
          do (when (<= #xD800 code #xDFFF)
               (axv:invalid! "Unpaired Unicode surrogate" nil))
             (cond
               ((<= code #x7F)
                (vector-push code buf))
               ((<= code #x7FF)
                (vector-push (logior #xC0 (ash code -6)) buf)
                (vector-push (logior #x80 (logand code #x3F)) buf))
               ((<= code #xFFFF)
                (vector-push (logior #xE0 (ash code -12)) buf)
                (vector-push (logior #x80 (logand (ash code -6) #x3F)) buf)
                (vector-push (logior #x80 (logand code #x3F)) buf))
               ((<= code #x10FFFF)
                (vector-push (logior #xF0 (ash code -18)) buf)
                (vector-push (logior #x80 (logand (ash code -12) #x3F)) buf)
                (vector-push (logior #x80 (logand (ash code -6) #x3F)) buf)
                (vector-push (logior #x80 (logand code #x3F)) buf))
               (t (axv:invalid! "Invalid Unicode codepoint" nil))))
    (let ((out (make-array (length buf) :element-type '(unsigned-byte 8))))
      (replace out buf)
      out)))

;;; ------------------------------------------------------------------
;;; Pure-CL FIPS 180-4 SHA-256

(defparameter +sha256-k+
  (make-array 64
              :element-type '(unsigned-byte 32)
              :initial-contents
              '(#x428a2f98 #x71374491 #xb5c0fbcf #xe9b5dba5
                #x3956c25b #x59f111f1 #x923f82a4 #xab1c5ed5
                #xd807aa98 #x12835b01 #x243185be #x550c7dc3
                #x72be5d74 #x80deb1fe #x9bdc06a7 #xc19bf174
                #xe49b69c1 #xefbe4786 #x0fc19dc6 #x240ca1cc
                #x2de92c6f #x4a7484aa #x5cb0a9dc #x76f988da
                #x983e5152 #xa831c66d #xb00327c8 #xbf597fc7
                #xc6e00bf3 #xd5a79147 #x06ca6351 #x14292967
                #x27b70a85 #x2e1b2138 #x4d2c6dfc #x53380d13
                #x650a7354 #x766a0abb #x81c2c92e #x92722c85
                #xa2bfe8a1 #xa81a664b #xc24b8b70 #xc76c51a3
                #xd192e819 #xd6990624 #xf40e3585 #x106aa070
                #x19a4c116 #x1e376c08 #x2748774c #x34b0bcb5
                #x391c0cb3 #x4ed8aa4a #x5b9cca4f #x682e6ff3
                #x748f82ee #x78a5636f #x84c87814 #x8cc70208
                #x90befffa #xa4506ceb #xbef9a3f7 #xc67178f2)))

(declaim (inline rotr32 u32+))
(defun rotr32 (x n)
  (declare (type (unsigned-byte 32) x)
           (type (integer 1 31) n))
  (logand #xFFFFFFFF (logior (ash x (- n)) (ash x (- 32 n)))))

(defun u32+ (&rest xs)
  (let ((acc 0))
    (dolist (x xs (logand #xFFFFFFFF acc))
      (incf acc x))))

(defun sha256-octets (bytes)
  (declare (optimize (speed 3) (safety 1)))
  (let* ((len (length bytes))
         (bit-len (* len 8))
         ;; 1 byte 0x80 + k zero bytes + 8 byte big-endian length -> multiple of 64
         (rem (mod (+ len 1 8) 64))
         (pad-zeros (if (zerop rem) 0 (- 64 rem)))
         (total (+ len 1 pad-zeros 8))
         (msg (make-array total :element-type '(unsigned-byte 8) :initial-element 0))
         (w (make-array 64 :element-type '(unsigned-byte 32) :initial-element 0))
         (h0 #x6a09e667) (h1 #xbb67ae85) (h2 #x3c6ef372) (h3 #xa54ff53a)
         (h4 #x510e527f) (h5 #x9b05688c) (h6 #x1f83d9ab) (h7 #x5be0cd19)
         (k-arr +sha256-k+))
    (declare (type (simple-array (unsigned-byte 32) (64)) w k-arr)
             (type (unsigned-byte 32) h0 h1 h2 h3 h4 h5 h6 h7))
    (replace msg bytes)
    (setf (aref msg len) #x80)
    (loop for i from 0 below 8
          for shift = (* 8 (- 7 i))
          do (setf (aref msg (+ total -8 i)) (logand #xFF (ash bit-len (- shift)))))
    (loop for offset from 0 below total by 64
          do (loop for i from 0 below 16
                   for j = (+ offset (* i 4))
                   do (setf (aref w i)
                            (logior (ash (aref msg j) 24)
                                    (ash (aref msg (+ j 1)) 16)
                                    (ash (aref msg (+ j 2)) 8)
                                    (aref msg (+ j 3)))))
             (loop for i from 16 below 64
                   for s0 = (logxor (rotr32 (aref w (- i 15)) 7)
                                    (rotr32 (aref w (- i 15)) 18)
                                    (ash (aref w (- i 15)) -3))
                   for s1 = (logxor (rotr32 (aref w (- i 2)) 17)
                                    (rotr32 (aref w (- i 2)) 19)
                                    (ash (aref w (- i 2)) -10))
                   do (setf (aref w i)
                            (logand #xFFFFFFFF (+ (aref w (- i 16)) s0 (aref w (- i 7)) s1))))
             (let ((a h0) (b h1) (c h2) (d h3) (e h4) (f h5) (g h6) (h h7))
               (declare (type (unsigned-byte 32) a b c d e f g h))
               (loop for i from 0 below 64
                     for s1 = (logxor (rotr32 e 6) (rotr32 e 11) (rotr32 e 25))
                     for ch = (logxor (logand e f) (logand (logxor #xFFFFFFFF e) g))
                     for temp1 = (logand #xFFFFFFFF (+ h s1 ch (aref k-arr i) (aref w i)))
                     for s0 = (logxor (rotr32 a 2) (rotr32 a 13) (rotr32 a 22))
                     for maj = (logxor (logand a b) (logand a c) (logand b c))
                     for temp2 = (logand #xFFFFFFFF (+ s0 maj))
                     do (setf h g
                              g f
                              f e
                              e (logand #xFFFFFFFF (+ d temp1))
                              d c
                              c b
                              b a
                              a (logand #xFFFFFFFF (+ temp1 temp2))))
               (setf h0 (logand #xFFFFFFFF (+ h0 a))
                     h1 (logand #xFFFFFFFF (+ h1 b))
                     h2 (logand #xFFFFFFFF (+ h2 c))
                     h3 (logand #xFFFFFFFF (+ h3 d))
                     h4 (logand #xFFFFFFFF (+ h4 e))
                     h5 (logand #xFFFFFFFF (+ h5 f))
                     h6 (logand #xFFFFFFFF (+ h6 g))
                     h7 (logand #xFFFFFFFF (+ h7 h)))))
    (let ((out (make-array 32 :element-type '(unsigned-byte 8))))
      (loop for idx from 0 below 8
            for val in (list h0 h1 h2 h3 h4 h5 h6 h7)
            do (setf (aref out (+ (* idx 4) 0)) (logand #xFF (ash val -24))
                     (aref out (+ (* idx 4) 1)) (logand #xFF (ash val -16))
                     (aref out (+ (* idx 4) 2)) (logand #xFF (ash val -8))
                     (aref out (+ (* idx 4) 3)) (logand #xFF val)))
      out)))

(defun sha256-bytes (octets)
  (unless (typep octets '(vector (unsigned-byte 8)))
    (axv:invalid! "sha256-bytes requires a byte vector" nil))
  (let ((digest (sha256-octets octets))
        (hex "0123456789abcdef"))
    (with-output-to-string (out)
      (write-string "sha256:" out)
      (loop for b across digest
            do (write-char (char hex (ash b -4)) out)
               (write-char (char hex (logand b #x0F)) out)))))

;;; ------------------------------------------------------------------
;;; UTF-16 code-unit comparator (matches Java String.compareTo)

(defun utf16< (a b)
  (let ((la (length a))
        (lb (length b))
        (ia 0)
        (ib 0)
        (lo-a nil)
        (lo-b nil))
    (flet ((next-a ()
             (if lo-a
                 (prog1 lo-a (setf lo-a nil))
                 (if (< ia la)
                     (let ((cp (char-code (char a ia))))
                       (incf ia)
                       (if (<= cp #xFFFF)
                           cp
                           (let ((u (- cp #x10000)))
                             (setf lo-a (logior #xDC00 (logand u #x3FF)))
                             (logior #xD800 (ash u -10)))))
                     -1)))
           (next-b ()
             (if lo-b
                 (prog1 lo-b (setf lo-b nil))
                 (if (< ib lb)
                     (let ((cp (char-code (char b ib))))
                       (incf ib)
                       (if (<= cp #xFFFF)
                           cp
                           (let ((u (- cp #x10000)))
                             (setf lo-b (logior #xDC00 (logand u #x3FF)))
                             (logior #xD800 (ash u -10)))))
                     -1))))
      (loop
        for ua = (next-a)
        for ub = (next-b)
        do (cond
             ((< ua ub) (return t))
             ((> ua ub) (return nil))
             ((= ua -1) (return nil)))))))

;;; ------------------------------------------------------------------
;;; Clojure-identical Canonical v1 & Strict EDN Printer

(defun write-escaped-clj-str (s stream)
  (axv:valid-text! s)
  (write-char #\" stream)
  (loop for ch across s
        for code = (char-code ch)
        do (case code
             (8 (write-string "\\b" stream))
             (9 (write-string "\\t" stream))
             (10 (write-string "\\n" stream))
             (12 (write-string "\\f" stream))
             (13 (write-string "\\r" stream))
             (34 (write-string "\\\"" stream))
             (92 (write-string "\\\\" stream))
             (t (write-char ch stream))))
  (write-char #\" stream))

(defun escape-clj-str (s)
  (with-output-to-string (out)
    (write-escaped-clj-str s out)))

(defun encode-v1 (x)
  (with-output-to-string (out)
    (cond
      ((axv:ax-nil-p x)
       (write-string "[:nil]" out))
      ((axv:ax-bool-p x)
       (write-string (if (axv:ax-bool-val x) "[:boolean true]" "[:boolean false]") out))
      ((axv:ax-int-p x)
       (format out "[:integer \"~D\"]" (axv:ax-int-val x)))
      ((axv:ax-str-p x)
       (write-string "[:string " out)
       (write-escaped-clj-str (axv:ax-str-val x) out)
       (write-char #\] out))
      ((axv:ax-kw-p x)
       (write-string "[:keyword " out)
       (if (axv:ax-kw-ns x)
           (write-escaped-clj-str (axv:ax-kw-ns x) out)
           (write-string "nil" out))
       (write-char #\Space out)
       (write-escaped-clj-str (axv:ax-kw-name x) out)
       (write-char #\] out))
      ((axv:ax-vec-p x)
       (write-string "[:vector [" out)
       (loop for item across (axv:ax-vec-items x)
             for first = t then nil
             do (unless first (write-char #\Space out))
                (write-string (encode-v1 item) out))
       (write-string "]]" out))
      ((axv:ax-set-p x)
       (let ((enc (sort (loop for item across (axv:ax-set-items x)
                              collect (encode-v1 item))
                        #'utf16<)))
         (write-string "[:set [" out)
         (loop for s in enc
               for first = t then nil
               do (unless first (write-char #\Space out))
                  (write-string s out))
         (write-string "]]" out)))
      ((axv:ax-map-p x)
       (let ((pairs (sort (loop for (k . v) across (axv:ax-map-entries x)
                                for ek = (encode-v1 k)
                                for ev = (encode-v1 v)
                                collect (cons ek (format nil "[~A ~A]" ek ev)))
                          #'utf16<
                          :key #'car)))
         (write-string "[:map [" out)
         (loop for (nil . entry-str) in pairs
               for first = t then nil
               do (unless first (write-char #\Space out))
                  (write-string entry-str out))
         (write-string "]]" out)))
      (t (axv:invalid! "Unsupported canonical value" nil)))))

(defun canonical-str (x)
  (concatenate 'string "[:axiom/canonical-v1 " (encode-v1 x) "]"))

(defun digest (x)
  (sha256-bytes (utf8-encode (canonical-str x))))

(defun candidate-id (candidate)
  (digest candidate))

(declaim (ftype (function (t) simple-string) edn-str))

(defun write-edn (x stream)
  (cond
    ((axv:ax-nil-p x) (write-string "nil" stream))
    ((axv:ax-bool-p x) (write-string (if (axv:ax-bool-val x) "true" "false") stream))
    ((axv:ax-int-p x) (format stream "~D" (axv:ax-int-val x)))
    ((axv:ax-str-p x) (write-escaped-clj-str (axv:ax-str-val x) stream))
    ((axv:ax-kw-p x)
     (write-char #\: stream)
     (when (axv:ax-kw-ns x)
       (write-string (axv:ax-kw-ns x) stream)
       (write-char #\/ stream))
     (write-string (axv:ax-kw-name x) stream))
    ((axv:ax-sym-p x)
     (when (axv:ax-sym-ns x)
       (write-string (axv:ax-sym-ns x) stream)
       (write-char #\/ stream))
     (write-string (axv:ax-sym-name x) stream))
    ((axv:ax-vec-p x)
     (write-char #\[ stream)
     (loop for item across (axv:ax-vec-items x)
           for first = t then nil
           do (unless first (write-char #\Space stream))
              (write-edn item stream))
     (write-char #\] stream))
    ((axv:ax-list-p x)
     (write-char #\( stream)
     (loop for item across (axv:ax-list-items x)
           for first = t then nil
           do (unless first (write-char #\Space stream))
              (write-edn item stream))
     (write-char #\) stream))
    ((axv:ax-set-p x)
     (let ((strs (sort (loop for item across (axv:ax-set-items x)
                             collect (edn-str item))
                       #'utf16<)))
       (write-string "#{" stream)
       (loop for s in strs
             for first = t then nil
             do (unless first (write-char #\Space stream))
                (write-string s stream))
       (write-char #\} stream)))
    ((axv:ax-map-p x)
     (let ((pairs (sort (loop for (k . v) across (axv:ax-map-entries x)
                              for ks = (edn-str k)
                              for vs = (edn-str v)
                              collect (cons ks (format nil "~A ~A" ks vs)))
                        #'utf16<
                        :key #'car)))
       (write-char #\{ stream)
       (loop for (nil . kv-str) in pairs
             for first = t then nil
             do (unless first (write-string ", " stream))
                (write-string kv-str stream))
       (write-char #\} stream)))
    (t (axv:invalid! "Unsupported EDN value" nil))))

(defun edn-str (x)
  (with-output-to-string (out)
    (write-edn x out)))

;;; ------------------------------------------------------------------
;;; Deterministic RFC 8259 JSON Serializer & Strict JSON Parser

(defun write-json-str (s stream)
  (axv:valid-text! s)
  (write-char #\" stream)
  (loop for ch across s
        for code = (char-code ch)
        do (cond
             ((= code 8) (write-string "\\b" stream))
             ((= code 9) (write-string "\\t" stream))
             ((= code 10) (write-string "\\n" stream))
             ((= code 12) (write-string "\\f" stream))
             ((= code 13) (write-string "\\r" stream))
             ((= code 34) (write-string "\\\"" stream))
             ((= code 92) (write-string "\\\\" stream))
             ((< code #x20) (format stream "\\u~4,'0x" code))
             (t (write-char ch stream))))
  (write-char #\" stream))

(defun json-key-string (k)
  (cond
    ((axv:ax-str-p k) (axv:ax-str-val k))
    ((axv:ax-kw-p k) (axv:kw-full-name k))
    ((axv:ax-sym-p k) (axv:sym-full-name k))
    (t (edn-str k))))

(defun write-json (x stream)
  (cond
    ((axv:ax-nil-p x) (write-string "null" stream))
    ((axv:ax-bool-p x) (write-string (if (axv:ax-bool-val x) "true" "false") stream))
    ((axv:ax-int-p x) (format stream "~D" (axv:ax-int-val x)))
    ((axv:ax-str-p x) (write-json-str (axv:ax-str-val x) stream))
    ((axv:ax-kw-p x) (write-json-str (axv:kw-full-name x) stream))
    ((axv:ax-sym-p x) (write-json-str (axv:sym-full-name x) stream))
    ((axv:ax-vec-p x)
     (write-char #\[ stream)
     (loop for item across (axv:ax-vec-items x)
           for first = t then nil
           do (unless first (write-char #\, stream))
              (write-json item stream))
     (write-char #\] stream))
    ((axv:ax-list-p x)
     (write-char #\[ stream)
     (loop for item across (axv:ax-list-items x)
           for first = t then nil
           do (unless first (write-char #\, stream))
              (write-json item stream))
     (write-char #\] stream))
    ((axv:ax-set-p x)
     (let ((items (sort (loop for item across (axv:ax-set-items x)
                              collect (cons (edn-str item) item))
                        #'utf16< :key #'car)))
       (write-char #\[ stream)
       (loop for (nil . item) in items
             for first = t then nil
             do (unless first (write-char #\, stream))
                (write-json item stream))
       (write-char #\] stream)))
    ((axv:ax-map-p x)
     (let ((pairs (sort (loop for (k . v) across (axv:ax-map-entries x)
                              collect (cons (json-key-string k) v))
                        #'utf16< :key #'car)))
       (write-char #\{ stream)
       (loop for (kstr . v) in pairs
             for first = t then nil
             do (unless first (write-char #\, stream))
                (write-json-str kstr stream)
                (write-char #\: stream)
                (write-json v stream))
       (write-char #\} stream)))
    (t (axv:invalid! "Unsupported JSON value" nil))))

(defun json-str (x)
  (with-output-to-string (out)
    (write-json x out)))

(defstruct (json-float (:constructor make-json-float (raw)))
  (raw "" :type string :read-only t))

(defun json-parse (text)
  (let ((n (length text))
        (pos 0))
    (labels ((fail (msg)
               (axv:operational! "Response body is not valid JSON"
                                 (axv:ax-map-of "at" (axv:make-ax-int pos)
                                                "detail" (axv:make-ax-str msg))))
             (peek () (when (< pos n) (char text pos)))
             (nxt () (prog1 (peek) (when (< pos n) (incf pos))))
             (skip-ws ()
               (loop while (and (< pos n)
                                (member (char text pos) '(#\Space #\Tab #\Newline #\Return)
                                        :test #'char=))
                     do (incf pos)))
             (expect (ch)
               (skip-ws)
               (if (eql (peek) ch)
                   (nxt)
                   (fail (format nil "expected ~C" ch))))
             (parse-hex4 ()
               (let ((val 0))
                 (dotimes (_ 4 val)
                   (let* ((ch (nxt))
                          (d (and ch (axv:hex-digit-value ch))))
                     (unless d (fail "bad \\u escape"))
                     (setf val (+ (* val 16) d))))))
             (parse-string ()
               (expect #\")
               (with-output-to-string (out)
                 (loop
                   for ch = (nxt)
                   do (cond
                        ((null ch) (fail "unterminated string"))
                        ((char= ch #\") (return))
                        ((char= ch #\\)
                         (let ((esc (nxt)))
                           (unless esc (fail "unterminated escape"))
                           (case esc
                             (#\" (write-char #\" out))
                             (#\\ (write-char #\\ out))
                             (#\/ (write-char #\/ out))
                             (#\b (write-char (code-char 8) out))
                             (#\f (write-char (code-char 12) out))
                             (#\n (write-char #\Newline out))
                             (#\r (write-char #\Return out))
                             (#\t (write-char #\Tab out))
                             (#\u
                              (let ((cp (parse-hex4)))
                                (cond
                                  ((<= #xD800 cp #xDBFF)
                                   (unless (and (eql (nxt) #\\) (eql (nxt) #\u))
                                     (fail "expected low surrogate"))
                                   (let ((lo (parse-hex4)))
                                     (unless (<= #xDC00 lo #xDFFF)
                                       (fail "invalid low surrogate"))
                                     (write-char (code-char (+ #x10000
                                                               (ash (- cp #xD800) 10)
                                                               (- lo #xDC00)))
                                                 out)))
                                  ((<= #xDC00 cp #xDFFF)
                                   (fail "unexpected low surrogate"))
                                  (t (write-char (code-char cp) out)))))
                             (t (fail "bad string escape")))))
                        ((< (char-code ch) #x20)
                         (fail "unescaped control char in JSON string"))
                        (t (write-char ch out))))))
             (parse-literal (lit val)
               (if (and (<= (+ pos (length lit)) n)
                        (string= text lit :start1 pos :end1 (+ pos (length lit))))
                   (progn (incf pos (length lit)) val)
                   (fail (format nil "expected ~A" lit))))
             (parse-number ()
               (let ((start pos)
                     (is-float nil))
                 (when (eql (peek) #\-) (nxt))
                 (cond
                   ((eql (peek) #\0) (nxt))
                   ((and (peek) (digit-char-p (peek)))
                    (loop while (and (peek) (digit-char-p (peek))) do (nxt)))
                   (t (fail "expected digit in number")))
                 (when (eql (peek) #\.)
                   (setf is-float t)
                   (nxt)
                   (unless (and (peek) (digit-char-p (peek)))
                     (fail "expected fraction digit"))
                   (loop while (and (peek) (digit-char-p (peek))) do (nxt)))
                 (when (and (peek) (or (char= (peek) #\e) (char= (peek) #\E)))
                   (setf is-float t)
                   (nxt)
                   (when (and (peek) (or (char= (peek) #\+) (char= (peek) #\-))) (nxt))
                   (unless (and (peek) (digit-char-p (peek)))
                     (fail "expected exponent digit"))
                   (loop while (and (peek) (digit-char-p (peek))) do (nxt)))
                 (let ((raw (subseq text start pos)))
                   (if is-float
                       (make-json-float raw)
                       (let ((num (ignore-errors (parse-integer raw))))
                         (unless (axv:int64-p num)
                           (fail (format nil "bad integer: ~A" raw)))
                         (axv:make-ax-int num))))))
             (parse-array ()
               (expect #\[)
               (skip-ws)
               (if (eql (peek) #\])
                   (progn (nxt) (axv:ax-vec-of))
                   (let ((items nil))
                     (loop
                       (push (parse-val) items)
                       (skip-ws)
                       (let ((ch (nxt)))
                         (cond
                           ((eql ch #\,) nil)
                           ((eql ch #\]) (return (axv:seq->ax-vec (nreverse items))))
                           (t (fail "expected , or ] in array"))))))))
             (parse-object ()
               (expect #\{)
               (skip-ws)
               (if (eql (peek) #\})
                   (progn (nxt) (axv:pairs->ax-map nil))
                   (let ((pairs nil))
                     (loop
                       (let ((k (parse-string)))
                         (expect #\:)
                         (let ((v (parse-val)))
                           (push (cons (axv:make-ax-str k) v) pairs)))
                       (skip-ws)
                       (let ((ch (nxt)))
                         (cond
                           ((eql ch #\,) nil)
                           ((eql ch #\}) (return (axv:pairs->ax-map (nreverse pairs))))
                           (t (fail "expected , or } in object"))))))))
             (parse-val ()
               (skip-ws)
               (let ((ch (peek)))
                 (cond
                   ((null ch) (fail "unexpected end of input"))
                   ((char= ch #\") (axv:make-ax-str (parse-string)))
                   ((char= ch #\{) (parse-object))
                   ((char= ch #\[) (parse-array))
                   ((char= ch #\t) (parse-literal "true" axv:+true+))
                   ((char= ch #\f) (parse-literal "false" axv:+false+))
                   ((char= ch #\n) (parse-literal "null" axv:+nil+))
                   ((or (char= ch #\-) (digit-char-p ch)) (parse-number))
                   (t (fail (format nil "unexpected char: ~C" ch)))))))
      (let ((val (parse-val)))
        (skip-ws)
        (when (< pos n) (fail "trailing characters after JSON value"))
        val))))
