;;;; Pure Spec 0009 deterministic test & trace ingestors (axiom.ingest).
;;;; Depends strictly on :cl, axiom.value, and axiom.canonical.
;;;; Zero file I/O, subprocesses, sockets, FFI, or host code evaluation.

(in-package #:axiom.ingest)

(defparameter +max-ingest-bytes+ 4194304)
(defparameter +max-ingest-facts+ 10000)
(defparameter +local-trust+ (axv:make-kw "trust" "local-diagnostic"))

(defparameter +max-counterexamples+ 50)
(defparameter +max-message-chars+ 512)
(defparameter +max-xml-depth+ 128)
(defparameter +max-issue-body-chars+ 4096)

(defparameter +valid-ingest-kinds+ '("junit-xml" "go-test-json" "jsonl-facts"))
(defparameter +valid-evidence-results+ '("passed" "failed" "inconclusive"))

(defparameter +evidence-payload-allowed-keys+
  '("obligation" "producer" "observed-at" "fresh?" "complete?" "passed?"
    "result" "reason" "contract-digest" "artifact/digest" "artifact/size-bytes"
    "artifact/media-type" "ingest/kind" "summary" "counterexamples"))

(defparameter +evidence-payload-required-keys+
  '("obligation" "producer" "observed-at" "fresh?" "complete?" "passed?"
    "result" "reason" "artifact/digest" "artifact/size-bytes"
    "artifact/media-type" "ingest/kind" "summary" "counterexamples"))

(defparameter +observation-payload-allowed-keys+
  '("kind" "producer" "observed-at" "complete?" "artifact/digest"
    "artifact/size-bytes" "artifact/media-type" "ingest/kind" "facts"))

(defparameter +observation-payload-required-keys+
  '("kind" "producer" "observed-at" "complete?" "artifact/digest"
    "artifact/size-bytes" "artifact/media-type" "ingest/kind" "facts"))

;;; ------------------------------------------------------------------
;;; Shared pure validation & string utilities

(defun utf8-byte-length (s)
  (let ((total 0))
    (loop for ch across s
          for code = (char-code ch)
          do (when (<= #xD800 code #xDFFF)
               (axv:invalid! "Unpaired Unicode surrogate" nil))
             (cond
               ((<= code #x7F) (incf total 1))
               ((<= code #x7FF) (incf total 2))
               ((<= code #xFFFF) (incf total 3))
               (t (incf total 4))))
    total))

(defun ascii-ws-or-ctrl-p (ch)
  (let ((c (char-code ch)))
    (or (<= c 32) (= c 127)
        (= c #x00A0) (= c #x1680) (<= #x2000 c #x200A)
        (= c #x2028) (= c #x2029) (= c #x202F) (= c #x205F) (= c #x3000))))

(defun truncate-str (s max-len)
  (if (<= (length s) max-len)
      s
      (subseq s 0 max-len)))

(defun digest-prefix-16 (raw-digest)
  (subseq raw-digest 7 23))

(defun validate-raw-inputs! (raw-text raw-digest raw-size-bytes)
  (axv:ensure! (stringp raw-text) "Ingest input must be a string" nil)
  (let ((utf8-len (utf8-byte-length raw-text)))
    (axv:ensure! (<= utf8-len +max-ingest-bytes+)
                 "Ingest input exceeds +max-ingest-bytes+ limit"
                 (axv:ax-map-of "limit" (axv:make-ax-int +max-ingest-bytes+)
                                "bytes" (axv:make-ax-int utf8-len))))
  (axv:ensure! (axv:digest-str-p raw-digest)
               "Invalid raw artifact digest (expected sha256:<64-hex>)" nil)
  (axv:ensure! (and (integerp raw-size-bytes)
                    (<= 0 raw-size-bytes +max-ingest-bytes+))
               "Invalid raw artifact size-bytes (must be 0..+max-ingest-bytes+)"
               (when (and (integerp raw-size-bytes) (axv:int64-p raw-size-bytes))
                 (axv:ax-map-of "size-bytes" (axv:make-ax-int raw-size-bytes)
                                "limit" (axv:make-ax-int +max-ingest-bytes+)))))

(defun normalize-producer! (producer default-id)
  (if (null producer)
      default-id
      (progn
        (axv:ensure! (axv:id-str-p producer) "Invalid producer identifier" nil)
        producer)))

(defun normalize-observed-at! (observed-at)
  (if (null observed-at)
      0
      (progn
        (axv:ensure! (and (integerp observed-at)
                          (>= observed-at 0)
                          (axv:int64-p observed-at))
                     "Invalid observed-at timestamp (expected non-negative int64)" nil)
        observed-at)))

(defun normalize-contract-digest! (contract-digest)
  (cond
    ((null contract-digest)
     (values nil nil))
    ((eq contract-digest :auto)
     (values t (axv:kw "auto")))
    ((and (axv:ax-kw-p contract-digest) (axv:kw-is contract-digest nil "auto"))
     (values t (axv:kw "auto")))
    ((and (stringp contract-digest)
          (or (string= contract-digest "auto")
              (string= contract-digest ":auto")))
     (values t (axv:kw "auto")))
    ((and (stringp contract-digest) (axv:digest-str-p contract-digest))
     (values t (axv:make-ax-str contract-digest)))
    ((and (axv:ax-str-p contract-digest)
          (axv:digest-str-p (axv:ax-str-val contract-digest)))
     (values t contract-digest))
    (t
     (axv:invalid! "Invalid contract-digest (expected :auto or sha256:<64-hex>)" nil))))

(defun valid-kw-token-str-p (s)
  (and (stringp s)
       (plusp (length s))
       (axv:valid-text-p s)
       (not (some #'ascii-ws-or-ctrl-p s))
       (not (char= (char s 0) #\:))
       (not (char= (char s 0) #\/))
       (not (char= (char s (1- (length s))) #\/))
       (<= (count #\/ s) 1)))

(defun normalize-keyword-token! (raw context)
  (cond
    ((axv:ax-kw-p raw)
     (let ((full (axv:kw-full-name raw)))
       (axv:ensure! (valid-kw-token-str-p full)
                    "Invalid keyword value"
                    (axv:ax-map-of "context" (axv:make-ax-str context)))
       raw))
    ((stringp raw)
     (axv:ensure! (axv:non-blank-str-p raw)
                  "Expected non-blank keyword string"
                  (axv:ax-map-of "context" (axv:make-ax-str context)))
     (let ((stripped (if (char= (char raw 0) #\:) (subseq raw 1) raw)))
       (axv:ensure! (valid-kw-token-str-p stripped)
                    "Malformed keyword string"
                    (axv:ax-map-of "context" (axv:make-ax-str context)
                                   "value" (axv:make-ax-str raw)))
       (axv:kw stripped)))
    (t
     (axv:invalid! "Expected keyword or non-blank keyword string"
                   (axv:ax-map-of "context" (axv:make-ax-str context))))))

(defun parse-nonneg-digits! (s context)
  (axv:ensure! (and (stringp s)
                    (plusp (length s))
                    (every (lambda (ch) (char<= #\0 ch #\9)) s))
               "Expected non-negative integer"
               (axv:ax-map-of "context" (axv:make-ax-str context)))
  (let ((n (axv:parse-strict-int64 s)))
    (axv:ensure! (and (integerp n) (>= n 0))
                 "Integer out of non-negative int64 range"
                 (axv:ax-map-of "context" (axv:make-ax-str context)))
    n))

(defun check-closed-kw-map! (m required allowed context)
  (axv:ensure! (axv:ax-map-p m) "Expected a map"
               (axv:ax-map-of "context" (axv:make-ax-str context)))
  (dolist (rk required)
    (axv:ensure! (axv:ax-map-contains-kw? m rk)
                 "Missing required field"
                 (axv:ax-map-of "context" (axv:make-ax-str context)
                                "field" (axv:kw rk))))
  (loop for (k . nil) across (axv:ax-map-entries m)
        do (unless (and (axv:ax-kw-p k)
                        (member (axv:kw-full-name k) allowed :test #'string=))
             (axv:invalid! "Unknown field in map"
                           (axv:ax-map-of "context" (axv:make-ax-str context)
                                          "field" k)))))

(defun valid-fact-tuple-p (tuple)
  (and (axv:ax-vec-p tuple)
       (let ((items (axv:ax-vec-items tuple)))
         (and (plusp (length items))
              (axv:ax-kw-p (svref items 0))
              (loop for i from 1 below (length items)
                    for elem = (svref items i)
                    always (or (axv:ax-kw-p elem)
                               (axv:ax-str-p elem)
                               (axv:ax-int-p elem)
                               (axv:ax-bool-p elem)))))))

;;; ------------------------------------------------------------------
;;; Event validator (enforces trust-mark ceiling & strict schemas)

(defun validate-ingested-event! (ev)
  (axv:check-strict-data! ev)
  (axv:ensure! (axv:ax-map-p ev) "Ingested event must be a map" nil)
  (axv:shape! ev '("id" "type" "trust" "payload") "ingested-event")
  (axv:ensure! (axv:id-val-p (axv:ax-map-get-kw ev "id"))
               "Invalid ingested event ID" nil)
  (let ((ev-type (axv:ax-map-get-kw ev "type"))
        (trust (axv:ax-map-get-kw ev "trust"))
        (payload (axv:ax-map-get-kw ev "payload")))
    (axv:ensure! (axv:ax-equal trust +local-trust+)
                 "Ingested events must carry :trust/local-diagnostic trust mark"
                 (axv:ax-map-of "trust" (or trust axv:+nil+)))
    (axv:ensure! (axv:ax-map-p payload) "Ingested event payload must be a map" nil)
    (let ((art-dig (axv:ax-map-get-kw payload "artifact/digest"))
          (art-sz (axv:ax-map-get-kw payload "artifact/size-bytes"))
          (art-mt (axv:ax-map-get-kw payload "artifact/media-type"))
          (ikind (axv:ax-map-get-kw payload "ingest/kind"))
          (prod (axv:ax-map-get-kw payload "producer"))
          (obs-at (axv:ax-map-get-kw payload "observed-at"))
          (comp (axv:ax-map-get-kw payload "complete?")))
      (axv:ensure! (and (axv:ax-str-p art-dig)
                        (axv:digest-str-p (axv:ax-str-val art-dig)))
                   "Ingested payload requires valid sha256 :artifact/digest" nil)
      (axv:ensure! (and (axv:non-neg-int-p art-sz)
                        (<= (axv:ax-int-val art-sz) +max-ingest-bytes+))
                   "Ingested payload requires valid :artifact/size-bytes" nil)
      (axv:ensure! (and (axv:ax-str-p art-mt)
                        (axv:non-blank-str-p (axv:ax-str-val art-mt)))
                   "Ingested payload requires non-blank :artifact/media-type" nil)
      (axv:ensure! (and (axv:ax-kw-p ikind)
                        (null (axv:ax-kw-ns ikind))
                        (member (axv:ax-kw-name ikind) +valid-ingest-kinds+ :test #'string=))
                   "Ingested payload requires valid :ingest/kind" nil)
      (axv:ensure! (axv:id-val-p prod)
                   "Ingested payload requires valid :producer ID" nil)
      (axv:ensure! (axv:non-neg-int-p obs-at)
                   "Ingested payload requires non-negative :observed-at" nil)
      (axv:ensure! (axv:ax-bool-p comp)
                   "Ingested payload requires boolean :complete?" nil)
      (cond
        ((axv:kw-is ev-type nil "evidence-recorded")
         (check-closed-kw-map! payload
                               +evidence-payload-required-keys+
                               +evidence-payload-allowed-keys+
                               "ingested-evidence-payload")
         (axv:ensure! (or (axv:kw-is ikind nil "junit-xml")
                          (axv:kw-is ikind nil "go-test-json"))
                      ":evidence-recorded ingest/kind must be :junit-xml or :go-test-json" nil)
         (axv:ensure! (axv:id-val-p (axv:ax-map-get-kw payload "obligation"))
                      "Evidence payload requires valid :obligation ID" nil)
         (let ((fresh (axv:ax-map-get-kw payload "fresh?"))
               (passed (axv:ax-map-get-kw payload "passed?"))
               (res (axv:ax-map-get-kw payload "result"))
               (rsn (axv:ax-map-get-kw payload "reason"))
               (summary (axv:ax-map-get-kw payload "summary"))
               (ctrs (axv:ax-map-get-kw payload "counterexamples")))
           (axv:ensure! (axv:ax-bool-p fresh) "Evidence payload requires boolean :fresh?" nil)
           (axv:ensure! (axv:ax-bool-p passed) "Evidence payload requires boolean :passed?" nil)
           (axv:ensure! (and (axv:ax-kw-p res)
                             (null (axv:ax-kw-ns res))
                             (member (axv:ax-kw-name res) +valid-evidence-results+ :test #'string=))
                        "Evidence payload :result must be :passed, :failed, or :inconclusive" nil)
           (axv:ensure! (axv:ax-kw-p rsn) "Evidence payload requires keyword :reason" nil)
           (when (axv:ax-bool-val passed)
             (axv:ensure! (and (axv:ax-bool-val comp) (axv:kw-is res nil "passed"))
                          "Passing evidence must be complete with :result :passed" nil))
           (when (axv:ax-map-contains-kw? payload "contract-digest")
             (let ((cd (axv:ax-map-get-kw payload "contract-digest")))
               (axv:ensure! (or (axv:kw-is cd nil "auto")
                                (and (axv:ax-str-p cd)
                                     (axv:digest-str-p (axv:ax-str-val cd))))
                            "Invalid :contract-digest in evidence payload" nil)))
           (axv:ensure! (and (axv:ax-map-p summary)
                             (loop for (sk . sv) across (axv:ax-map-entries summary)
                                   always (and (axv:ax-kw-p sk) (axv:non-neg-int-p sv))))
                        "Evidence payload :summary must map keywords to non-negative ints" nil)
           (axv:ensure! (and (axv:ax-vec-p ctrs)
                             (<= (length (axv:ax-vec-items ctrs)) +max-counterexamples+))
                        "Evidence payload :counterexamples must be a bounded vector" nil)))
        ((axv:kw-is ev-type nil "observation-recorded")
         (check-closed-kw-map! payload
                               +observation-payload-required-keys+
                               +observation-payload-allowed-keys+
                               "ingested-observation-payload")
         (axv:ensure! (axv:kw-is ikind nil "jsonl-facts")
                      ":observation-recorded ingest/kind must be :jsonl-facts" nil)
         (axv:ensure! (axv:ax-kw-p (axv:ax-map-get-kw payload "kind"))
                      "Observation payload requires keyword :kind" nil)
         (let ((facts (axv:ax-map-get-kw payload "facts")))
           (axv:ensure! (and (axv:ax-vec-p facts)
                             (<= 1 (length (axv:ax-vec-items facts)) +max-ingest-facts+)
                             (loop for item across (axv:ax-vec-items facts)
                                   always (valid-fact-tuple-p item)))
                        "Observation payload :facts must be a non-empty bounded vector of valid tuples" nil)))
        (t
         (axv:invalid! "Ingested event :type must be :evidence-recorded or :observation-recorded"
                       (axv:ax-map-of "type" (or ev-type axv:+nil+)))))))
  ev)

;;; ------------------------------------------------------------------
;;; Hand-written deterministic JUnit XML scanner & parser

(defun xml-ws-p (ch)
  (or (char= ch #\Space)
      (char= ch #\Tab)
      (char= ch #\Newline)
      (char= ch #\Return)))

(defun xml-name-start-p (ch)
  (let ((c (char-code ch)))
    (or (<= 65 c 90)
        (<= 97 c 122)
        (char= ch #\_)
        (char= ch #\:)
        (>= c #xC0))))

(defun xml-name-char-p (ch)
  (let ((c (char-code ch)))
    (or (xml-name-start-p ch)
        (<= 48 c 57)
        (char= ch #\-)
        (char= ch #\.)
        (= c #xB7))))

(defun valid-xml-char-code-p (cp)
  (and (integerp cp)
       (<= 1 cp #x10FFFF)
       (not (<= #xD800 cp #xDFFF))
       (or (= cp #x09)
           (= cp #x0A)
           (= cp #x0D)
           (<= #x20 cp #xD7FF)
           (<= #xE000 cp #xFFFD)
           (<= #x10000 cp #x10FFFF))))

(defun parse-xml-char-ref! (ent)
  (if (and (>= (length ent) 2) (char= (char ent 1) #\x))
      (let ((digits (subseq ent 2))
            (cp 0))
        (axv:ensure! (plusp (length digits)) "Empty hexadecimal XML character reference" nil)
        (loop for ch across digits
              for d = (axv:hex-digit-value ch)
              do (axv:ensure! d "Invalid hexadecimal XML character reference" nil)
                 (setf cp (+ (* cp 16) d))
                 (when (> cp #x10FFFF)
                   (axv:invalid! "XML character reference out of Unicode range" nil)))
        (axv:ensure! (valid-xml-char-code-p cp) "Forbidden XML character codepoint" nil)
        (code-char cp))
      (let ((digits (subseq ent 1))
            (cp 0))
        (axv:ensure! (plusp (length digits)) "Empty decimal XML character reference" nil)
        (loop for ch across digits
              do (axv:ensure! (char<= #\0 ch #\9) "Invalid decimal XML character reference" nil)
                 (setf cp (+ (* cp 10) (- (char-code ch) 48)))
                 (when (> cp #x10FFFF)
                   (axv:invalid! "XML character reference out of Unicode range" nil)))
        (axv:ensure! (valid-xml-char-code-p cp) "Forbidden XML character codepoint" nil)
        (code-char cp))))

(defun decode-xml-entities (s)
  (let ((n (length s)))
    (if (null (position #\& s))
        s
        (with-output-to-string (out)
          (let ((i 0))
            (loop while (< i n)
                  for ch = (char s i)
                  do (if (char= ch #\&)
                         (let ((semi (position #\; s :start (1+ i))))
                           (axv:ensure! semi "Unterminated XML entity reference" nil)
                           (let ((ent (subseq s (1+ i) semi)))
                             (axv:ensure! (plusp (length ent)) "Empty XML entity reference" nil)
                             (cond
                               ((string= ent "lt") (write-char #\< out))
                               ((string= ent "gt") (write-char #\> out))
                               ((string= ent "amp") (write-char #\& out))
                               ((string= ent "quot") (write-char #\" out))
                               ((string= ent "apos") (write-char #\' out))
                               ((char= (char ent 0) #\#)
                                (write-char (parse-xml-char-ref! ent) out))
                               (t (axv:invalid! "Unsupported XML entity reference"
                                                (axv:ax-map-of "entity" (axv:make-ax-str ent))))))
                           (setf i (1+ semi)))
                         (progn
                           (write-char ch out)
                           (incf i)))))))))

(defun xml-starts-at-p (text pos literal)
  (let ((llen (length literal))
        (n (length text)))
    (and (<= (+ pos llen) n)
         (string= text literal :start1 pos :end1 (+ pos llen)))))

(defun xml-attr-get (attrs name)
  (let ((pair (assoc name attrs :test #'string=)))
    (when pair (cdr pair))))

(defun xml-parse-opt-count! (attrs attr-name)
  (let ((val (xml-attr-get attrs attr-name)))
    (if val
        (parse-nonneg-digits! val attr-name)
        0)))

(defun format-junit-testcase-name (classname name)
  (let ((has-cls (and classname (axv:non-blank-str-p classname)))
        (has-name (and name (axv:non-blank-str-p name))))
    (cond
      ((and has-cls has-name)
       (concatenate 'string (axv:str-trim classname) "." (axv:str-trim name)))
      (has-name (axv:str-trim name))
      (has-cls (axv:str-trim classname))
      (t "unnamed-testcase"))))

(defun finalize-junit-issue-message (msg-attr type-attr body-chunks)
  (let ((raw-body (if body-chunks
                      (axv:str-trim (apply #'concatenate 'string (nreverse body-chunks)))
                      "")))
    (cond
      ((and msg-attr (axv:non-blank-str-p msg-attr))
       (truncate-str (axv:str-trim msg-attr) +max-message-chars+))
      ((axv:non-blank-str-p raw-body)
       (truncate-str raw-body +max-message-chars+))
      ((and type-attr (axv:non-blank-str-p type-attr))
       (truncate-str (axv:str-trim type-attr) +max-message-chars+))
      (t ""))))

(defun parse-junit-xml-summary! (raw-text)
  (when (or (search "<!DOCTYPE" raw-text :test #'char-equal)
            (search "<!ENTITY" raw-text :test #'char-equal))
    (axv:invalid! "XML DOCTYPE and ENTITY declarations are forbidden" nil))
  (let* ((text (if (and (plusp (length raw-text))
                        (= (char-code (char raw-text 0)) #xFEFF))
                   (subseq raw-text 1)
                   raw-text))
         (n (length text))
         (pos 0)
         (stack nil)
         (root-tag nil)
         (root-closed-p nil)
         (saw-testsuite-p nil)
         (tc-tests 0)
         (tc-failures 0)
         (tc-errors 0)
         (tc-skipped 0)
         (attr-tests 0)
         (attr-failures 0)
         (attr-errors 0)
         (attr-skipped 0)
         (root-attr-tests 0)
         (root-attr-failures 0)
         (root-attr-errors 0)
         (root-attr-skipped 0)
         (counterexamples nil)
         (counterexample-count 0)
         (in-testcase-p nil)
         (cur-tc-depth 0)
         (cur-tc-name nil)
         (cur-tc-classname nil)
         (cur-issue-kind nil)
         (cur-issue-depth 0)
         (cur-issue-msg-attr nil)
         (cur-issue-type-attr nil)
         (cur-issue-chunks nil)
         (cur-issue-len 0))
    (labels ((skip-ws ()
               (let ((moved nil))
                 (loop while (and (< pos n) (xml-ws-p (char text pos)))
                       do (incf pos)
                          (setf moved t))
                 moved))
             (read-name ()
               (axv:ensure! (and (< pos n) (xml-name-start-p (char text pos)))
                            "Expected valid XML name" nil)
               (let ((start pos))
                 (incf pos)
                 (loop while (and (< pos n) (xml-name-char-p (char text pos)))
                       do (incf pos))
                 (subseq text start pos)))
             (append-issue-text (chunk)
               (when (and cur-issue-kind
                          (plusp (length chunk))
                          (< cur-issue-len +max-issue-body-chars+))
                 (let* ((rem (- +max-issue-body-chars+ cur-issue-len))
                        (piece (truncate-str chunk rem)))
                   (push piece cur-issue-chunks)
                   (incf cur-issue-len (length piece)))))
             (record-counterexample (kind msg-attr type-attr body-chunks)
               (when (< counterexample-count +max-counterexamples+)
                 (push (axv:ax-map-of
                        "testcase" (axv:make-ax-str (format-junit-testcase-name cur-tc-classname cur-tc-name))
                        "kind" kind
                        "message" (axv:make-ax-str
                                   (finalize-junit-issue-message msg-attr type-attr body-chunks)))
                       counterexamples)
                 (incf counterexample-count)))
             (parse-attrs ()
               (let ((attrs nil)
                     (self-closing nil))
                 (loop
                   (let ((had-ws (skip-ws)))
                     (axv:ensure! (< pos n) "Unterminated XML start tag" nil)
                     (let ((ch (char text pos)))
                       (cond
                         ((char= ch #\>)
                          (incf pos)
                          (return (values (nreverse attrs) self-closing)))
                         ((and (char= ch #\/)
                               (< (1+ pos) n)
                               (char= (char text (1+ pos)) #\>))
                          (incf pos 2)
                          (setf self-closing t)
                          (return (values (nreverse attrs) self-closing)))
                         (t
                          (axv:ensure! had-ws "Missing whitespace before XML attribute" nil)
                          (let ((aname (read-name)))
                            (skip-ws)
                            (axv:ensure! (and (< pos n) (char= (char text pos) #\=))
                                         "Expected '=' after XML attribute name" nil)
                            (incf pos)
                            (skip-ws)
                            (axv:ensure! (and (< pos n)
                                              (or (char= (char text pos) #\")
                                                  (char= (char text pos) #\')))
                                         "Expected quoted XML attribute value" nil)
                            (let ((q (char text pos))
                                  (vstart (1+ pos)))
                              (incf pos)
                              (loop while (and (< pos n) (char/= (char text pos) q))
                                    do (when (char= (char text pos) #\<)
                                         (axv:invalid! "Unescaped '<' in XML attribute value" nil))
                                       (incf pos))
                              (axv:ensure! (< pos n) "Unterminated XML attribute value" nil)
                              (let ((aval (decode-xml-entities (subseq text vstart pos))))
                                (incf pos)
                                (when (assoc aname attrs :test #'string=)
                                  (axv:invalid! "Duplicate XML attribute"
                                                (axv:ax-map-of "attribute" (axv:make-ax-str aname))))
                                (push (cons aname aval) attrs)))))))))))
             (handle-open (tag-name attrs self-closing)
               (when root-closed-p
                 (axv:invalid! "Multiple XML root elements are not allowed" nil))
               (when (null root-tag)
                 (setf root-tag tag-name)
                 (axv:ensure! (or (string= tag-name "testsuite")
                                  (string= tag-name "testsuites"))
                              "JUnit XML root element must be <testsuite> or <testsuites>"
                              (axv:ax-map-of "root" (axv:make-ax-str tag-name))))
               (when (and (not self-closing) (>= (length stack) +max-xml-depth+))
                 (axv:invalid! "XML nesting depth limit exceeded" nil))
               (cond
                 ((string= tag-name "testsuites")
                  (let ((ts (xml-parse-opt-count! attrs "tests"))
                        (fl (xml-parse-opt-count! attrs "failures"))
                        (er (xml-parse-opt-count! attrs "errors"))
                        (sk (xml-parse-opt-count! attrs "skipped")))
                    (when (null stack)
                      (setf root-attr-tests ts
                            root-attr-failures fl
                            root-attr-errors er
                            root-attr-skipped sk))))
                 ((string= tag-name "testsuite")
                  (setf saw-testsuite-p t)
                  (incf attr-tests (xml-parse-opt-count! attrs "tests"))
                  (incf attr-failures (xml-parse-opt-count! attrs "failures"))
                  (incf attr-errors (xml-parse-opt-count! attrs "errors"))
                  (incf attr-skipped (xml-parse-opt-count! attrs "skipped")))
                 ((string= tag-name "testcase")
                  (incf tc-tests)
                  (unless self-closing
                    (setf in-testcase-p t
                          cur-tc-depth (1+ (length stack))
                          cur-tc-name (xml-attr-get attrs "name")
                          cur-tc-classname (xml-attr-get attrs "classname"))))
                 ((and in-testcase-p
                       (= (length stack) cur-tc-depth)
                       (string= tag-name "failure"))
                  (incf tc-failures)
                  (let ((ma (xml-attr-get attrs "message"))
                        (ta (xml-attr-get attrs "type")))
                    (if self-closing
                        (record-counterexample (axv:kw "failure") ma ta nil)
                        (setf cur-issue-kind (axv:kw "failure")
                              cur-issue-depth (1+ (length stack))
                              cur-issue-msg-attr ma
                              cur-issue-type-attr ta
                              cur-issue-chunks nil
                              cur-issue-len 0))))
                 ((and in-testcase-p
                       (= (length stack) cur-tc-depth)
                       (string= tag-name "error"))
                  (incf tc-errors)
                  (let ((ma (xml-attr-get attrs "message"))
                        (ta (xml-attr-get attrs "type")))
                    (if self-closing
                        (record-counterexample (axv:kw "error") ma ta nil)
                        (setf cur-issue-kind (axv:kw "error")
                              cur-issue-depth (1+ (length stack))
                              cur-issue-msg-attr ma
                              cur-issue-type-attr ta
                              cur-issue-chunks nil
                              cur-issue-len 0))))
                 ((and in-testcase-p
                       (= (length stack) cur-tc-depth)
                       (string= tag-name "skipped"))
                  (incf tc-skipped)))
               (if self-closing
                   (when (null stack)
                     (setf root-closed-p t))
                   (push tag-name stack))))
      (loop while (< pos n)
            do (if (char/= (char text pos) #\<)
                   (let* ((next-lt (or (position #\< text :start pos) n))
                          (raw-chunk (subseq text pos next-lt)))
                     (setf pos next-lt)
                     (if (null stack)
                         (unless (every #'xml-ws-p raw-chunk)
                           (axv:invalid! "Unexpected character data outside XML root element" nil))
                         (progn
                           (when (search "]]>" raw-chunk :test #'char=)
                             (axv:invalid! "Illegal ']]>' sequence in XML text content" nil))
                           (let ((decoded (decode-xml-entities raw-chunk)))
                             (append-issue-text decoded)))))
                   (cond
                     ((xml-starts-at-p text pos "<!--")
                      (let ((end (search "-->" text :start2 (+ pos 4) :test #'char=)))
                        (axv:ensure! end "Unterminated XML comment" nil)
                        (when (search "--" text :start2 (+ pos 4) :end2 end :test #'char=)
                          (axv:invalid! "Illegal '--' inside XML comment" nil))
                        (setf pos (+ end 3))))
                     ((xml-starts-at-p text pos "<![CDATA[")
                      (axv:ensure! stack "XML CDATA section outside root element" nil)
                      (let ((end (search "]]>" text :start2 (+ pos 9) :test #'char=)))
                        (axv:ensure! end "Unterminated XML CDATA section" nil)
                        (append-issue-text (subseq text (+ pos 9) end))
                        (setf pos (+ end 3))))
                     ((xml-starts-at-p text pos "<?")
                      (incf pos 2)
                      (read-name)
                      (axv:ensure! (or (xml-starts-at-p text pos "?>")
                                       (and (< pos n) (xml-ws-p (char text pos))))
                                   "Malformed XML processing instruction" nil)
                      (let ((end (search "?>" text :start2 pos :test #'char=)))
                        (axv:ensure! end "Unterminated XML processing instruction" nil)
                        (setf pos (+ end 2))))
                     ((xml-starts-at-p text pos "<!")
                      (axv:invalid! "Unsupported or forbidden XML declaration" nil))
                     ((xml-starts-at-p text pos "</")
                      (incf pos 2)
                      (let ((close-name (read-name)))
                        (skip-ws)
                        (axv:ensure! (and (< pos n) (char= (char text pos) #\>))
                                     "Malformed XML closing tag" nil)
                        (incf pos)
                        (axv:ensure! stack "Unexpected XML closing tag" nil)
                        (let ((cur-depth (length stack))
                              (open-name (pop stack)))
                          (axv:ensure! (string= open-name close-name)
                                       "Mismatched XML closing tag"
                                       (axv:ax-map-of "expected" (axv:make-ax-str open-name)
                                                      "got" (axv:make-ax-str close-name)))
                          (when (and cur-issue-kind (= cur-depth cur-issue-depth))
                            (record-counterexample cur-issue-kind
                                                   cur-issue-msg-attr
                                                   cur-issue-type-attr
                                                   cur-issue-chunks)
                            (setf cur-issue-kind nil
                                  cur-issue-depth 0
                                  cur-issue-msg-attr nil
                                  cur-issue-type-attr nil
                                  cur-issue-chunks nil
                                  cur-issue-len 0))
                          (when (and in-testcase-p (= cur-depth cur-tc-depth))
                            (setf in-testcase-p nil
                                  cur-tc-depth 0
                                  cur-tc-name nil
                                  cur-tc-classname nil))
                          (when (null stack)
                            (setf root-closed-p t)))))
                     (t
                      (incf pos)
                      (let ((tag-name (read-name)))
                        (multiple-value-bind (attrs self-closing) (parse-attrs)
                          (handle-open tag-name attrs self-closing)))))))
      (when stack
        (axv:invalid! "Unclosed XML element"
                      (axv:ax-map-of "element" (axv:make-ax-str (first stack)))))
      (axv:ensure! root-tag "Empty XML document" nil)
      (if (> tc-tests 0)
          (values tc-tests tc-failures tc-errors tc-skipped (nreverse counterexamples))
          (if saw-testsuite-p
              (values attr-tests attr-failures attr-errors attr-skipped (nreverse counterexamples))
              (values root-attr-tests root-attr-failures root-attr-errors root-attr-skipped
                      (nreverse counterexamples)))))))

(defun ingest-junit-xml (raw-text raw-digest raw-size-bytes
                         &key obligation producer observed-at contract-digest)
  (axv:ensure! (axv:id-str-p obligation) "Invalid or missing obligation ID" nil)
  (validate-raw-inputs! raw-text raw-digest raw-size-bytes)
  (let ((prod (normalize-producer! producer "axiom-ingest-junit"))
        (obs-at (normalize-observed-at! observed-at)))
    (multiple-value-bind (has-cd cd-val) (normalize-contract-digest! contract-digest)
      (multiple-value-bind (tests failures errors skipped counterexamples)
          (parse-junit-xml-summary! raw-text)
        (let* ((executed (- tests skipped))
               (passed-val (cond
                             ((<= executed 0) axv:+false+)
                             ((> (+ failures errors) 0) axv:+false+)
                             (t axv:+true+)))
               (result-kw (cond
                            ((<= executed 0) (axv:kw "inconclusive"))
                            ((> (+ failures errors) 0) (axv:kw "failed"))
                            (t (axv:kw "passed"))))
               (reason-kw (cond
                            ((<= executed 0) (axv:kw "empty-test-suite"))
                            ((> (+ failures errors) 0) (axv:kw "evidence-failed"))
                            (t (axv:kw "verified-evidence"))))
               (payload (axv:ax-map-of
                         "obligation" (axv:make-ax-str obligation)
                         "producer" (axv:make-ax-str prod)
                         "observed-at" (axv:make-ax-int obs-at)
                         "fresh?" axv:+true+
                         "complete?" axv:+true+
                         "passed?" passed-val
                         "result" result-kw
                         "reason" reason-kw
                         "artifact/digest" (axv:make-ax-str raw-digest)
                         "artifact/size-bytes" (axv:make-ax-int raw-size-bytes)
                         "artifact/media-type" (axv:make-ax-str "application/xml")
                         "ingest/kind" (axv:kw "junit-xml")
                         "summary" (axv:ax-map-of
                                    "tests" (axv:make-ax-int tests)
                                    "failures" (axv:make-ax-int failures)
                                    "errors" (axv:make-ax-int errors)
                                    "skipped" (axv:make-ax-int skipped))
                         "counterexamples" (axv:seq->ax-vec counterexamples))))
          (when has-cd
            (setf payload (axv:ax-map-assoc-kw payload "contract-digest" cd-val)))
          (validate-ingested-event!
           (axv:ax-map-of
            "id" (axv:make-ax-str (concatenate 'string "ev-ingest-" (digest-prefix-16 raw-digest)))
            "type" (axv:kw "evidence-recorded")
            "trust" +local-trust+
            "payload" payload)))))))

;;; ------------------------------------------------------------------
;;; Go `test -json` stream ingestor

(defun parse-json-line-invalid! (line line-no err-msg)
  (handler-case
      (axc:json-parse line)
    (axv:axiom-error (e)
      (axv:invalid! err-msg
                    (axv:ax-map-of "line" (axv:make-ax-int line-no)
                                   "cause" (axv:make-ax-str (axv:axiom-error-message e)))))))

(defun optional-json-str-field! (obj key line-no)
  (let ((v (axv:ax-map-get-str obj key)))
    (cond
      ((or (null v) (axv:ax-nil-p v)) nil)
      ((axv:ax-str-p v)
       (let ((s (axv:ax-str-val v)))
         (unless (axv:str-blank-p s) s)))
      (t
       (axv:invalid! "Expected string field in Go test JSON line"
                     (axv:ax-map-of "line" (axv:make-ax-int line-no)
                                    "field" (axv:make-ax-str key)))))))

(defun ingest-go-test-json (raw-text raw-digest raw-size-bytes
                            &key obligation producer observed-at contract-digest)
  (axv:ensure! (axv:id-str-p obligation) "Invalid or missing obligation ID" nil)
  (validate-raw-inputs! raw-text raw-digest raw-size-bytes)
  (let ((prod (normalize-producer! producer "axiom-ingest-go-test"))
        (obs-at (normalize-observed-at! observed-at)))
    (multiple-value-bind (has-cd cd-val) (normalize-contract-digest! contract-digest)
      (let ((lines (axv:str-split raw-text #\Newline))
            (event-count 0)
            (seen-packages nil)
            (seen-pkg-ht (make-hash-table :test #'equal))
            (pkg-terminal (make-hash-table :test #'equal))
            (pkg-has-failing-test (make-hash-table :test #'equal))
            (test-order nil)
            (test-outcomes (make-hash-table :test #'equal)))
        (loop for raw-line in lines
              for line-no from 1
              unless (axv:str-blank-p raw-line)
                do (let ((obj (parse-json-line-invalid! raw-line line-no "Malformed Go test JSON line")))
                     (axv:ensure! (axv:ax-map-p obj)
                                  "Malformed Go test JSON line: expected JSON object"
                                  (axv:ax-map-of "line" (axv:make-ax-int line-no)))
                     (let ((act-v (axv:ax-map-get-str obj "Action")))
                       (axv:ensure! (and (axv:ax-str-p act-v)
                                         (axv:non-blank-str-p (axv:ax-str-val act-v)))
                                    "Malformed Go test JSON line: missing string Action"
                                    (axv:ax-map-of "line" (axv:make-ax-int line-no)))
                       (let ((action (axv:ax-str-val act-v))
                             (pkg (optional-json-str-field! obj "Package" line-no))
                             (test-name (optional-json-str-field! obj "Test" line-no)))
                         (incf event-count)
                         (when pkg
                           (unless (gethash pkg seen-pkg-ht)
                             (setf (gethash pkg seen-pkg-ht) t)
                             (push pkg seen-packages)))
                         (when (member action '("pass" "fail" "skip") :test #'string=)
                           (if test-name
                               (let* ((tkey (if pkg
                                                (concatenate 'string pkg "/" test-name)
                                                test-name))
                                      (prev (gethash tkey test-outcomes)))
                                 (unless prev
                                   (push tkey test-order))
                                 (when (or (null prev) (string= action "fail"))
                                   (setf (gethash tkey test-outcomes) action))
                                 (when (and pkg (string= action "fail"))
                                   (setf (gethash pkg pkg-has-failing-test) t)))
                               (when pkg
                                 (let ((prev (gethash pkg pkg-terminal)))
                                   (when (or (null prev) (string= action "fail"))
                                     (setf (gethash pkg pkg-terminal) action))))))))))
        (setf seen-packages (nreverse seen-packages)
              test-order (nreverse test-order))
        (let* ((pkg-count (length seen-packages))
               (test-count (length test-order))
               (test-failures 0)
               (skipped-count 0)
               (pkg-only-failures 0)
               (counterexamples nil)
               (ctr-count 0)
               (any-pkg-incomplete
                 (or (zerop event-count)
                     (zerop pkg-count)
                     (some (lambda (p) (null (gethash p pkg-terminal))) seen-packages)))
               (any-pkg-failed nil))
          (dolist (tkey test-order)
            (let ((out (gethash tkey test-outcomes)))
              (cond
                ((string= out "fail")
                 (incf test-failures)
                 (when (< ctr-count +max-counterexamples+)
                   (push (axv:make-ax-str tkey) counterexamples)
                   (incf ctr-count)))
                ((string= out "skip")
                 (incf skipped-count)))))
          (dolist (pkg seen-packages)
            (when (equal (gethash pkg pkg-terminal) "fail")
              (setf any-pkg-failed t)
              (unless (gethash pkg pkg-has-failing-test)
                (incf pkg-only-failures)
                (when (< ctr-count +max-counterexamples+)
                  (push (axv:make-ax-str pkg) counterexamples)
                  (incf ctr-count)))))
          (setf counterexamples (nreverse counterexamples))
          (let* ((total-failures (+ test-failures pkg-only-failures))
                 (executed (- test-count skipped-count))
                 (any-failed (or (> total-failures 0) any-pkg-failed))
                 (complete-val (if any-pkg-incomplete axv:+false+ axv:+true+))
                 (passed-val (cond
                               (any-pkg-incomplete axv:+false+)
                               (any-failed axv:+false+)
                               ((<= executed 0) axv:+false+)
                               (t axv:+true+)))
                 (result-kw (cond
                              (any-pkg-incomplete (axv:kw "inconclusive"))
                              (any-failed (axv:kw "failed"))
                              ((<= executed 0) (axv:kw "inconclusive"))
                              (t (axv:kw "passed"))))
                 (reason-kw (cond
                              (any-pkg-incomplete (axv:kw "incomplete-test-stream"))
                              (any-failed (axv:kw "evidence-failed"))
                              ((<= executed 0) (axv:kw "empty-test-suite"))
                              (t (axv:kw "verified-evidence"))))
                 (final-ctrs (if (and (not any-pkg-incomplete) any-failed)
                                 counterexamples
                                 nil))
                 (payload (axv:ax-map-of
                           "obligation" (axv:make-ax-str obligation)
                           "producer" (axv:make-ax-str prod)
                           "observed-at" (axv:make-ax-int obs-at)
                           "fresh?" axv:+true+
                           "complete?" complete-val
                           "passed?" passed-val
                           "result" result-kw
                           "reason" reason-kw
                           "artifact/digest" (axv:make-ax-str raw-digest)
                           "artifact/size-bytes" (axv:make-ax-int raw-size-bytes)
                           "artifact/media-type" (axv:make-ax-str "application/x-ndjson")
                           "ingest/kind" (axv:kw "go-test-json")
                           "summary" (axv:ax-map-of
                                      "packages" (axv:make-ax-int pkg-count)
                                      "tests" (axv:make-ax-int test-count)
                                      "failures" (axv:make-ax-int total-failures)
                                      "skipped" (axv:make-ax-int skipped-count))
                           "counterexamples" (axv:seq->ax-vec final-ctrs))))
            (when has-cd
              (setf payload (axv:ax-map-assoc-kw payload "contract-digest" cd-val)))
            (validate-ingested-event!
             (axv:ax-map-of
              "id" (axv:make-ax-str (concatenate 'string "ev-ingest-" (digest-prefix-16 raw-digest)))
              "type" (axv:kw "evidence-recorded")
              "trust" +local-trust+
              "payload" payload))))))))

;;; ------------------------------------------------------------------
;;; JSONL trace facts ingestor

(defun convert-jsonl-tuple! (vec line-no)
  (axv:ensure! (axv:ax-vec-p vec)
               "JSONL fact atom must be a JSON array"
               (axv:ax-map-of "line" (axv:make-ax-int line-no)))
  (let* ((items (axv:ax-vec-items vec))
         (len (length items)))
    (axv:ensure! (plusp len)
                 "JSONL fact tuple must be non-empty"
                 (axv:ax-map-of "line" (axv:make-ax-int line-no)))
    (let ((head (svref items 0)))
      (axv:ensure! (and (axv:ax-str-p head)
                        (axv:non-blank-str-p (axv:ax-str-val head)))
                   "JSONL fact predicate must be a non-blank string"
                   (axv:ax-map-of "line" (axv:make-ax-int line-no)))
      (let ((out (make-array len)))
        (setf (svref out 0)
              (normalize-keyword-token! (axv:ax-str-val head) "jsonl-predicate"))
        (loop for i from 1 below len
              for arg = (svref items i)
              do (cond
                   ((axc::json-float-p arg)
                    (axv:invalid! "Floating-point values are forbidden in JSONL fact tuples"
                                  (axv:ax-map-of "line" (axv:make-ax-int line-no))))
                   ((axv:ax-nil-p arg)
                    (axv:invalid! "Null values are forbidden in JSONL fact tuples"
                                  (axv:ax-map-of "line" (axv:make-ax-int line-no))))
                   ((axv:ax-str-p arg)
                    (let ((s (axv:ax-str-val arg)))
                      (setf (svref out i)
                            (if (and (> (length s) 1) (char= (char s 0) #\:))
                                (normalize-keyword-token! s "jsonl-arg")
                                arg))))
                   ((or (axv:ax-int-p arg) (axv:ax-bool-p arg))
                    (setf (svref out i) arg))
                   (t
                    (axv:invalid! "Nested or unsupported value in JSONL fact tuple"
                                  (axv:ax-map-of "line" (axv:make-ax-int line-no))))))
        (axv:seq->ax-vec out)))))

(defun parse-jsonl-fact-line! (obj line-no)
  (cond
    ((axv:ax-vec-p obj)
     (values (convert-jsonl-tuple! obj line-no) t))
    ((axv:ax-map-p obj)
     (let ((atom-val nil)
           (has-atom nil)
           (line-complete t))
       (loop for (k . v) across (axv:ax-map-entries obj)
             do (axv:ensure! (axv:ax-str-p k)
                             "JSONL fact object keys must be strings"
                             (axv:ax-map-of "line" (axv:make-ax-int line-no)))
                (let ((ks (axv:ax-str-val k)))
                  (cond
                    ((string= ks "atom")
                     (setf atom-val v
                           has-atom t))
                    ((string= ks "complete")
                     (axv:ensure! (axv:ax-bool-p v)
                                  "JSONL fact object \"complete\" must be boolean"
                                  (axv:ax-map-of "line" (axv:make-ax-int line-no)))
                     (setf line-complete (axv:ax-bool-val v)))
                    (t
                     (axv:invalid! "Unknown key in JSONL fact object"
                                   (axv:ax-map-of "line" (axv:make-ax-int line-no)
                                                  "key" k))))))
       (axv:ensure! has-atom
                    "JSONL fact object requires \"atom\" array"
                    (axv:ax-map-of "line" (axv:make-ax-int line-no)))
       (values (convert-jsonl-tuple! atom-val line-no) line-complete)))
    (t
     (axv:invalid! "JSONL fact line must be a JSON array or closed {\"atom\": [...]} object"
                   (axv:ax-map-of "line" (axv:make-ax-int line-no))))))

(defun ingest-jsonl-facts (raw-text raw-digest raw-size-bytes
                           &key observation-kind producer observed-at (complete-p t))
  (let ((kind-kw (normalize-keyword-token! observation-kind "observation-kind"))
        (prod (normalize-producer! producer "axiom-ingest-jsonl"))
        (obs-at (normalize-observed-at! observed-at))
        (init-complete (cond
                         ((axv:ax-bool-p complete-p) (axv:ax-bool-val complete-p))
                         ((eq complete-p t) t)
                         ((eq complete-p nil) nil)
                         (t (axv:invalid! "Invalid complete-p flag (expected boolean)" nil)))))
    (validate-raw-inputs! raw-text raw-digest raw-size-bytes)
    (let ((lines (axv:str-split raw-text #\Newline))
          (facts nil)
          (fact-count 0)
          (all-complete init-complete))
      (loop for raw-line in lines
            for line-no from 1
            unless (axv:str-blank-p raw-line)
              do (incf fact-count)
                 (when (> fact-count +max-ingest-facts+)
                   (axv:invalid! "JSONL fact count exceeds +max-ingest-facts+ limit"
                                 (axv:ax-map-of "limit" (axv:make-ax-int +max-ingest-facts+))))
                 (let ((parsed (parse-json-line-invalid! raw-line line-no "Malformed JSONL fact line")))
                   (multiple-value-bind (tuple line-complete)
                       (parse-jsonl-fact-line! parsed line-no)
                     (push tuple facts)
                     (unless line-complete
                       (setf all-complete nil)))))
      (axv:ensure! (plusp fact-count)
                   "JSONL facts input must contain at least one fact" nil)
      (validate-ingested-event!
       (axv:ax-map-of
        "id" (axv:make-ax-str (concatenate 'string "ev-obs-" (digest-prefix-16 raw-digest)))
        "type" (axv:kw "observation-recorded")
        "trust" +local-trust+
        "payload" (axv:ax-map-of
                   "kind" kind-kw
                   "producer" (axv:make-ax-str prod)
                   "observed-at" (axv:make-ax-int obs-at)
                   "complete?" (axv:ax-bool-of all-complete)
                   "artifact/digest" (axv:make-ax-str raw-digest)
                   "artifact/size-bytes" (axv:make-ax-int raw-size-bytes)
                   "artifact/media-type" (axv:make-ax-str "application/x-ndjson")
                   "ingest/kind" (axv:kw "jsonl-facts")
                   "facts" (axv:seq->ax-vec (nreverse facts))))))))
