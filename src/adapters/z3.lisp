;;;; Explicit bounded Z3 subprocess adapter (axiom.adapters.z3).
;;;; Executes Z3 exclusively through axiom.adapters.proc:run-bounded-program
;;;; with no shell interpolation, private temp files cleaned in unwind-protect,
;;;; exact version pinning, strict UTF-8 decoding, and two-step followup runs.

(in-package #:axiom.adapters.z3)

(defconstant +default-timeout-ms+ 20000)
(defconstant +default-grace-ms+ 2000)
(defconstant +default-stdout-cap-bytes+ 4194304)
(defconstant +default-stderr-cap-bytes+ 262144)
(defconstant +probe-timeout-ms+ 5000)
(defconstant +probe-output-cap-bytes+ 65536)

;;; ------------------------------------------------------------------
;;; Internal helpers

(defun opt-str (v)
  (cond
    ((or (null v) (axv:ax-nil-p v)) nil)
    ((stringp v) v)
    ((axv:ax-str-p v) (axv:ax-str-val v))
    ((pathnamep v) (namestring v))
    (t nil)))

(defun opt-int (v)
  (cond
    ((or (null v) (axv:ax-nil-p v)) nil)
    ((integerp v) v)
    ((axv:ax-int-p v) (axv:ax-int-val v))
    (t nil)))

(defun ax-str-or-nil (s)
  (if (and s (stringp s))
      (axv:make-ax-str s)
      axv:+nil+))

(defun ax-int-or-nil (n)
  (if (integerp n)
      (axv:make-ax-int n)
      axv:+nil+))

(defun ax-kw-or-nil (name)
  (cond
    ((null name) axv:+nil+)
    ((axv:ax-kw-p name) name)
    ((stringp name) (axv:kw name))
    ((symbolp name) (axv:kw (string-downcase (symbol-name name))))
    (t axv:+nil+)))

(defun ascii-ws-p (ch)
  (or (char= ch #\Space)
      (char= ch #\Tab)
      (char= ch #\Newline)
      (char= ch #\Return)))

(defun ascii-digit-p (ch)
  (and (char>= ch #\0) (char<= ch #\9)))

(defun exact-xyz-version-p (s)
  (and (stringp s)
       (let ((parts (axv:str-split s #\.)))
         (and (= (length parts) 3)
              (every (lambda (part)
                       (and (plusp (length part))
                            (every #'ascii-digit-p part)))
                     parts)))))

(defun parse-z3-version (text)
  "Extract exact X.Y.Z version from Z3's `Z3 version X.Y.Z ...` banner."
  (when (stringp text)
    (let* ((trimmed (axv:str-trim text))
           (prefix "Z3 version "))
      (when (axv:str-starts-with-p trimmed prefix)
        (let* ((rest (subseq trimmed (length prefix)))
               (end (or (position-if #'ascii-ws-p rest) (length rest)))
               (tok (subseq rest 0 end)))
          (when (exact-xyz-version-p tok)
            tok))))))

(defun safe-decode-utf8 (octets)
  "Return (VALUES string-or-nil error-message-or-nil)."
  (handler-case
      (values (axr:decode-strict-utf8! octets) nil)
    (axv:axiom-error (e)
      (values nil (axv:axiom-error-message e)))))

(defun decode-utf8-lossy-for-cap (octets)
  "Decode capped output without failing on a mid-codepoint truncation tail."
  (multiple-value-bind (text err) (safe-decode-utf8 octets)
    (declare (ignore err))
    (or text
        (let ((n (length octets)))
          (loop for trim from 1 to (min 3 n)
                for candidate = (subseq octets 0 (- n trim))
                for decoded = (safe-decode-utf8 candidate)
                when decoded return decoded
                finally (return ""))))))

(defun executable-file-p (path)
  "True iff PATH resolves to a regular file executable by the current user."
  (when (and (stringp path) (plusp (length path)))
    (handler-case
        (let* ((st (sb-posix:stat path))
               (mode (sb-posix:stat-mode st)))
          (and (sb-posix:s-isreg mode)
               (zerop (sb-posix:access path sb-posix:x-ok))))
      (sb-posix:syscall-error () nil)
      (error () nil))))

(defun expand-explicit-path (path)
  (if (and (plusp (length path)) (char= (char path 0) #\/))
      path
      (let ((cwd (string-right-trim "/" (namestring (uiop:getcwd)))))
        (if (zerop (length cwd))
            (concatenate 'string "/" path)
            (concatenate 'string cwd "/" path)))))

(defun validate-positive-int! (value label)
  (unless (and (integerp value) (plusp value))
    (axv:invalid! (format nil "~A must be a positive integer" label)
                  (axv:ax-map-of "field" (axv:make-ax-str label)))))

(defun validate-non-neg-int! (value label)
  (unless (and (integerp value) (>= value 0))
    (axv:invalid! (format nil "~A must be a non-negative integer" label)
                  (axv:ax-map-of "field" (axv:make-ax-str label)))))

(defun split-first-status-and-rest (text)
  "Split TEXT into (VALUES first-token-or-nil remainder-string)."
  (let* ((n (length text))
         (start (or (position-if-not #'ascii-ws-p text) n)))
    (if (= start n)
        (values nil "")
        (let* ((end (or (position-if #'ascii-ws-p text :start start) n))
               (tok (subseq text start end))
               (rest-start (or (position-if-not #'ascii-ws-p text :start end) n))
               (rest (if (< rest-start n)
                         (axv:str-trim (subseq text rest-start n))
                         "")))
          (values tok rest)))))

(defun status-token-p (tok)
  (or (string= tok "sat")
      (string= tok "unsat")
      (string= tok "unknown")))

(defun make-solve-outcome (&key status raw-status followup-status exit
                                (stdout "") (stderr "")
                                reason-unknown model model-raw
                                error z3-version probed-version)
  (axv:ax-map-of
   "status" (ax-kw-or-nil status)
   "raw-status" (ax-str-or-nil raw-status)
   "followup-status" (ax-str-or-nil followup-status)
   "exit" (ax-int-or-nil exit)
   "stdout" (axv:make-ax-str (or stdout ""))
   "stderr" (axv:make-ax-str (or stderr ""))
   "reason-unknown" (ax-str-or-nil reason-unknown)
   "model" (if (and model (not (axv:ax-nil-p model))) model axv:+nil+)
   "model-raw" (ax-str-or-nil model-raw)
   "error" (ax-str-or-nil error)
   "z3-version" (ax-str-or-nil z3-version)
   "probed-version" (ax-str-or-nil probed-version)))

;;; ------------------------------------------------------------------
;;; Public binary resolution & version pinning

(defun resolve-z3-binary (&optional explicit-path)
  "Resolve EXPLICIT-PATH or search PATH for an executable `z3` binary without a shell.
Signals axiom-error :operational if missing or not executable."
  (if (and explicit-path (not (axv:ax-nil-p explicit-path)))
      (let ((raw (opt-str explicit-path)))
        (when (or (null raw) (axv:str-blank-p raw))
          (axv:operational! "Z3 binary path is empty"
                            (axv:ax-map-of "reason" (axv:kw "missing-solver"))))
        (let ((candidate (expand-explicit-path raw)))
          (unless (executable-file-p candidate)
            (axv:operational! "Z3 binary not found or not executable"
                              (axv:ax-map-of "path" (axv:make-ax-str raw)
                                             "reason" (axv:kw "missing-solver"))))
          candidate))
      (let ((path-env (or (sb-ext:posix-getenv "PATH") "")))
        (dolist (dir (axv:str-split path-env #\: :omit-empty t))
          (let* ((trimmed (string-right-trim "/" dir))
                 (candidate (if (zerop (length trimmed))
                                "/z3"
                                (concatenate 'string trimmed "/z3"))))
            (when (executable-file-p candidate)
              (return-from resolve-z3-binary candidate))))
        (axv:operational! "Z3 binary not found on PATH"
                          (axv:ax-map-of "reason" (axv:kw "missing-solver"))))))

(defun probe-z3-version (binary &key (timeout-ms +probe-timeout-ms+))
  "Execute `BINARY --version` via axproc:run-bounded-program and return exact X.Y.Z string.
Signals axiom-error :operational on spawn error, timeout, output cap, non-zero exit, or unparseable output."
  (let ((bin (opt-str binary))
        (tmo (opt-int timeout-ms)))
    (unless (and bin (not (axv:str-blank-p bin)))
      (axv:invalid! "Z3 binary path must be a non-blank string" nil))
    (validate-positive-int! tmo "timeout-ms")
    (let ((out (axproc:run-bounded-program (list bin "--version")
                                           :timeout-ms tmo
                                           :stdout-cap-bytes +probe-output-cap-bytes+
                                           :stderr-cap-bytes +probe-output-cap-bytes+)))
      (let ((bound (axproc:run-bound-exceeded out)))
        (when bound
          (axv:operational! "Z3 version probe exceeded execution bound"
                            (axv:ax-map-of "binary" (axv:make-ax-str bin)
                                           "reason" (axv:kw (cond
                                                              ((eq bound :timeout-seconds) "process-timeout")
                                                              ((or (eq bound :stdout-cap-bytes)
                                                                   (eq bound :stderr-cap-bytes))
                                                               "output-cap")
                                                              ((eq bound :cancelled) "cancelled")
                                                              (t "probe-failed")))))))
      (multiple-value-bind (stdout-str stdout-err) (safe-decode-utf8 (axproc:run-stdout out))
        (multiple-value-bind (stderr-str stderr-err) (safe-decode-utf8 (axproc:run-stderr out))
          (declare (ignore stderr-err))
          (let ((exit (axproc:run-exit out)))
            (unless (eql exit 0)
              (axv:operational! "Z3 version probe exited non-zero"
                                (axv:ax-map-of "binary" (axv:make-ax-str bin)
                                               "reason" (axv:kw "probe-failed")
                                               "exit" (ax-int-or-nil exit)
                                               "stderr" (ax-str-or-nil (or stderr-str "")))))
            (when stdout-err
              (axv:operational! "Z3 version probe emitted invalid UTF-8"
                                (axv:ax-map-of "binary" (axv:make-ax-str bin)
                                               "reason" (axv:kw "unparseable-version"))))
            (let ((ver (parse-z3-version stdout-str)))
              (unless ver
                (axv:operational! "Unable to parse Z3 version string"
                                  (axv:ax-map-of "binary" (axv:make-ax-str bin)
                                                 "reason" (axv:kw "unparseable-version")
                                                 "stdout" (axv:make-ax-str (or stdout-str "")))))
              ver)))))))

(defun require-z3-version! (binary expected-version &key (timeout-ms +probe-timeout-ms+))
  "Probe BINARY and assert exact X.Y.Z equality against EXPECTED-VERSION.
Signals axiom-error :operational with :reason :version-mismatch on mismatch."
  (let ((expected (opt-str expected-version)))
    (unless (and expected (not (axv:str-blank-p expected)))
      (axv:invalid! "Expected Z3 version must be a non-blank string" nil))
    (let ((actual (probe-z3-version binary :timeout-ms timeout-ms)))
      (unless (string= actual expected)
        (axv:operational! (format nil "Z3 version mismatch: expected ~A, got ~A" expected actual)
                          (axv:ax-map-of "reason" (axv:kw "version-mismatch")
                                         "expected" (axv:make-ax-str expected)
                                         "actual" (axv:make-ax-str actual))))
      actual)))

;;; ------------------------------------------------------------------
;;; Bounded SMT-LIB2 script execution

(defun run-smt-script (binary script &key (timeout-ms +default-timeout-ms+)
                                          (grace-ms +default-grace-ms+)
                                          (stdout-cap-bytes +default-stdout-cap-bytes+)
                                          (stderr-cap-bytes +default-stderr-cap-bytes+))
  "Write SCRIPT UTF-8 bytes into a private temp file cleaned up in unwind-protect,
run `BINARY -smt2 <tmpfile>` via axproc:run-bounded-program, and return an ax-map with
:status (:ok/:process-timeout/:output-cap/:cancelled/:spawn-error/:error),
:exit, :stdout, :stderr, :bound-exceeded, and :error."
  (let ((bin (opt-str binary))
        (script-str (opt-str script))
        (tmo (opt-int timeout-ms))
        (grace (opt-int grace-ms))
        (out-cap (opt-int stdout-cap-bytes))
        (err-cap (opt-int stderr-cap-bytes)))
    (unless (and bin (not (axv:str-blank-p bin)))
      (axv:invalid! "Z3 binary path must be a non-blank string" nil))
    (unless script-str
      (axv:invalid! "SMT-LIB2 script must be a string" nil))
    (validate-positive-int! tmo "timeout-ms")
    (validate-non-neg-int! grace "grace-ms")
    (validate-positive-int! out-cap "stdout-cap-bytes")
    (validate-positive-int! err-cap "stderr-cap-bytes")
    (let* ((script-octets (axc:utf8-encode script-str))
           (tmp-dir (axfs:create-temp-dir "axiom-z3-"))
           (tmp-file (axfs:create-temp-file-path tmp-dir "query-" ".smt2")))
      (unwind-protect
           (progn
             (axfs:write-file-octets tmp-file script-octets)
             (handler-case
                 (let* ((out (axproc:run-bounded-program
                              (list bin "-smt2" tmp-file)
                              :timeout-ms (+ tmo grace)
                              :stdout-cap-bytes out-cap
                              :stderr-cap-bytes err-cap))
                        (bound (axproc:run-bound-exceeded out))
                        (exit (axproc:run-exit out))
                        (cap-p (or (eq bound :stdout-cap-bytes)
                                   (eq bound :stderr-cap-bytes))))
                   (if cap-p
                       (axv:ax-map-of
                        "status" (axv:kw "output-cap")
                        "exit" axv:+nil+
                        "stdout" (axv:make-ax-str (decode-utf8-lossy-for-cap (axproc:run-stdout out)))
                        "stderr" (axv:make-ax-str (decode-utf8-lossy-for-cap (axproc:run-stderr out)))
                        "bound-exceeded" (ax-kw-or-nil bound)
                        "error" (axv:make-ax-str
                                 (format nil "Solver output exceeded ~A"
                                         (string-downcase (symbol-name bound)))))
                       (multiple-value-bind (stdout-str stdout-err) (safe-decode-utf8 (axproc:run-stdout out))
                         (multiple-value-bind (stderr-str stderr-err) (safe-decode-utf8 (axproc:run-stderr out))
                           (cond
                             ((eq bound :timeout-seconds)
                              (axv:ax-map-of
                               "status" (axv:kw "process-timeout")
                               "exit" axv:+nil+
                               "stdout" (axv:make-ax-str (or stdout-str ""))
                               "stderr" (axv:make-ax-str (or stderr-str ""))
                               "bound-exceeded" (axv:kw "timeout-seconds")
                               "error" (axv:make-ax-str "Solver process exceeded wall-clock timeout")))
                             ((eq bound :cancelled)
                              (axv:ax-map-of
                               "status" (axv:kw "cancelled")
                               "exit" axv:+nil+
                               "stdout" (axv:make-ax-str (or stdout-str ""))
                               "stderr" (axv:make-ax-str (or stderr-str ""))
                               "bound-exceeded" (axv:kw "cancelled")
                               "error" (axv:make-ax-str "Solver process cancelled")))
                             ((or stdout-err stderr-err)
                              (axv:ax-map-of
                               "status" (axv:kw "error")
                               "exit" (ax-int-or-nil exit)
                               "stdout" (axv:make-ax-str (or stdout-str ""))
                               "stderr" (axv:make-ax-str (or stderr-str ""))
                               "bound-exceeded" axv:+nil+
                               "error" (axv:make-ax-str (or stdout-err stderr-err))))
                             (t
                              (axv:ax-map-of
                               "status" (axv:kw "ok")
                               "exit" (ax-int-or-nil exit)
                               "stdout" (axv:make-ax-str stdout-str)
                               "stderr" (axv:make-ax-str stderr-str)
                               "bound-exceeded" axv:+nil+
                               "error" axv:+nil+)))))))
               (axv:axiom-error (e)
                 (axv:ax-map-of
                  "status" (axv:kw "spawn-error")
                  "exit" axv:+nil+
                  "stdout" (axv:make-ax-str "")
                  "stderr" (axv:make-ax-str "")
                  "bound-exceeded" axv:+nil+
                  "error" (axv:make-ax-str (axv:axiom-error-message e))))))
        (ignore-errors (axfs:delete-tree-no-follow tmp-dir))))))

;;; ------------------------------------------------------------------
;;; Bridges to axiom.smt pure parsers (aligned with axsmt contract)

(defun run-result->failure-status (run-status)
  (cond
    ((axv:kw-is run-status nil "process-timeout") "process-timeout")
    ((axv:kw-is run-status nil "output-cap") "output-cap")
    (t "error")))

(defun format-nonzero-exit-error (exit stdout stderr)
  (let ((err-trim (axv:str-trim (or stderr "")))
        (out-trim (axv:str-trim (or stdout ""))))
    (cond
      ((plusp (length err-trim)) err-trim)
      ((plusp (length out-trim)) out-trim)
      (t (format nil "Solver exited with status ~A" exit)))))

(defun invoke-parse-solver-status (stdout-str)
  "Call axsmt:parse-solver-status and return (VALUES status-str-or-nil error-str-or-nil)."
  (let ((res (axsmt:parse-solver-status stdout-str)))
    (cond
      ((axv:ax-map-p res)
       (let ((ok-v (axv:ax-map-get-kw res "ok"))
             (st-v (axv:ax-map-get-kw res "status"))
             (err-v (axv:ax-map-get-kw res "error")))
         (cond
           ((and ok-v (not (axv:ax-truthy-p ok-v)))
            (values nil (or (opt-str err-v) "Malformed solver status output")))
           ((and (axv:ax-kw-p st-v) (status-token-p (axv:ax-kw-name st-v)))
            (values (axv:ax-kw-name st-v) nil))
           ((and (axv:ax-str-p st-v) (status-token-p (axv:ax-str-val st-v)))
            (values (axv:ax-str-val st-v) nil))
           (t
            (values nil (or (opt-str err-v) "Malformed solver status output"))))))
      ((and (axv:ax-kw-p res) (status-token-p (axv:ax-kw-name res)))
       (values (axv:ax-kw-name res) nil))
      ((and (stringp res) (status-token-p res))
       (values res nil))
      (t (values nil "Malformed solver status output")))))

(defun invoke-parse-model (model-text sym-map)
  "Call axsmt:parse-model and return (VALUES model-ax-map-or-nil error-str-or-nil)."
  (let ((res (axsmt:parse-model model-text sym-map)))
    (cond
      ((axv:ax-map-p res)
       (let ((ok-v (axv:ax-map-get-kw res "ok"))
             (mod-v (axv:ax-map-get-kw res "model"))
             (err-v (axv:ax-map-get-kw res "error")))
         (cond
           ((axv:ax-map-contains-kw? res "ok")
            (if (axv:ax-truthy-p ok-v)
                (values (if (axv:ax-map-p mod-v) mod-v (axv:ax-map-of)) nil)
                (values nil (or (opt-str err-v) "Malformed solver model"))))
           ((axv:ax-map-contains-kw? res "error")
            (values nil (or (opt-str err-v) "Malformed solver model")))
           (t (values res nil)))))
      (t (values nil "Malformed solver model")))))

(defun invoke-parse-reason-unknown (reason-text)
  "Call axsmt:parse-reason-unknown and return (VALUES reason-str-or-nil timeout-p error-str-or-nil)."
  (let ((res (axsmt:parse-reason-unknown reason-text)))
    (cond
      ((axv:ax-map-p res)
       (let ((ok-v (axv:ax-map-get-kw res "ok"))
             (rsn-v (or (axv:ax-map-get-kw res "reason")
                        (axv:ax-map-get-kw res "reason-unknown")))
             (tmo-v (or (axv:ax-map-get-kw res "timeout?")
                        (axv:ax-map-get-kw res "timeout")))
             (err-v (axv:ax-map-get-kw res "error")))
         (if (and (axv:ax-map-contains-kw? res "ok") (not (axv:ax-truthy-p ok-v)))
             (values nil nil (or (opt-str err-v) "Malformed :reason-unknown reply"))
             (let* ((rsn (opt-str rsn-v))
                    (tmo (if tmo-v
                             (axv:ax-truthy-p tmo-v)
                             (and rsn (not (null (search "timeout" (axv:str-lower rsn))))))))
               (values rsn tmo nil)))))
      ((axv:ax-str-p res)
       (let ((rsn (axv:ax-str-val res)))
         (values rsn (not (null (search "timeout" (axv:str-lower rsn)))) nil)))
      ((stringp res)
       (values res (not (null (search "timeout" (axv:str-lower res)))) nil))
      (t (values nil nil "Malformed :reason-unknown reply")))))

;;; ------------------------------------------------------------------
;;; Two-step bounded solve-fn constructor

(defun make-z3-solve-fn (&key z3-path require-version
                              (timeout-ms +default-timeout-ms+ timeout-ms-p)
                              (grace-ms +default-grace-ms+)
                              (stdout-cap-bytes +default-stdout-cap-bytes+)
                              (stderr-cap-bytes +default-stderr-cap-bytes+))
  "Resolve and probe Z3, optionally enforcing REQUIRE-VERSION, and return a solve-fn
lambda `(lambda (query-map) ...)` implementing the two-step single-(check-sat) protocol."
  (let ((tmo (opt-int timeout-ms))
        (grace (opt-int grace-ms))
        (out-cap (opt-int stdout-cap-bytes))
        (err-cap (opt-int stderr-cap-bytes))
        (req-ver (opt-str require-version)))
    (validate-positive-int! tmo "timeout-ms")
    (validate-non-neg-int! grace "grace-ms")
    (validate-positive-int! out-cap "stdout-cap-bytes")
    (validate-positive-int! err-cap "stderr-cap-bytes")
    (let* ((binary (resolve-z3-binary z3-path))
           (probed-version (if req-ver
                               (require-z3-version! binary req-ver :timeout-ms +probe-timeout-ms+)
                               (probe-z3-version binary :timeout-ms +probe-timeout-ms+)))
           (pinned-version (when req-ver probed-version)))
      (lambda (query-map)
        (unless (axv:ax-map-p query-map)
          (axv:invalid! "Expected query-map ax-map" nil))
        (let* ((script (opt-str (axv:ax-map-get-kw query-map "script")))
               (extract-model-p (axv:ax-truthy-p (axv:ax-map-get-kw query-map "extract-model?")))
               (q-tmo-raw (axv:ax-map-get-kw query-map "timeout-ms"))
               (q-tmo (opt-int q-tmo-raw))
               (sym-map-raw (axv:ax-map-get-kw query-map "sym-map"))
               (sym-map (when (axv:ax-map-p sym-map-raw) sym-map-raw)))
          (unless script
            (axv:invalid! "query-map :script must be a string" nil))
          (when (and q-tmo-raw (not (axv:ax-nil-p q-tmo-raw)))
            (validate-positive-int! q-tmo "query timeout-ms"))
          (let* ((eff-tmo (if timeout-ms-p
                              (if q-tmo (min tmo q-tmo) tmo)
                              (or q-tmo tmo)))
                 (run1 (run-smt-script binary script
                                       :timeout-ms eff-tmo
                                       :grace-ms grace
                                       :stdout-cap-bytes out-cap
                                       :stderr-cap-bytes err-cap))
                 (r1-status (axv:ax-map-get-kw run1 "status"))
                 (r1-exit (opt-int (axv:ax-map-get-kw run1 "exit")))
                 (r1-stdout (or (opt-str (axv:ax-map-get-kw run1 "stdout")) ""))
                 (r1-stderr (or (opt-str (axv:ax-map-get-kw run1 "stderr")) ""))
                 (r1-err (opt-str (axv:ax-map-get-kw run1 "error"))))
            (cond
              ((not (axv:kw-is r1-status nil "ok"))
               (make-solve-outcome :status (run-result->failure-status r1-status)
                                   :exit r1-exit
                                   :stdout r1-stdout
                                   :stderr r1-stderr
                                   :error r1-err
                                   :z3-version pinned-version
                                   :probed-version probed-version))
              ((not (eql r1-exit 0))
               (make-solve-outcome :status "error"
                                   :exit r1-exit
                                   :stdout r1-stdout
                                   :stderr r1-stderr
                                   :error (format-nonzero-exit-error r1-exit r1-stdout r1-stderr)
                                   :z3-version pinned-version
                                   :probed-version probed-version))
              (t
               (multiple-value-bind (status1 parse-err1) (invoke-parse-solver-status r1-stdout)
                 (cond
                   (parse-err1
                    (make-solve-outcome :status "malformed"
                                        :exit r1-exit
                                        :stdout r1-stdout
                                        :stderr r1-stderr
                                        :error parse-err1
                                        :z3-version pinned-version
                                        :probed-version probed-version))
                   ((string= status1 "unsat")
                    (make-solve-outcome :status "unsat"
                                        :raw-status "unsat"
                                        :exit r1-exit
                                        :stdout r1-stdout
                                        :stderr r1-stderr
                                        :z3-version pinned-version
                                        :probed-version probed-version))
                   ((and (string= status1 "sat") (not extract-model-p))
                    (make-solve-outcome :status "sat"
                                        :raw-status "sat"
                                        :exit r1-exit
                                        :stdout r1-stdout
                                        :stderr r1-stderr
                                        :z3-version pinned-version
                                        :probed-version probed-version))
                   ((string= status1 "sat")
                    (let* ((f-script (axsmt:emit-followup-script script :model))
                           (run2 (run-smt-script binary f-script
                                                 :timeout-ms eff-tmo
                                                 :grace-ms grace
                                                 :stdout-cap-bytes out-cap
                                                 :stderr-cap-bytes err-cap))
                           (r2-status (axv:ax-map-get-kw run2 "status"))
                           (r2-exit (opt-int (axv:ax-map-get-kw run2 "exit")))
                           (r2-stdout (or (opt-str (axv:ax-map-get-kw run2 "stdout")) ""))
                           (r2-stderr (or (opt-str (axv:ax-map-get-kw run2 "stderr")) ""))
                           (r2-err (opt-str (axv:ax-map-get-kw run2 "error"))))
                      (cond
                        ((not (axv:kw-is r2-status nil "ok"))
                         (make-solve-outcome :status (run-result->failure-status r2-status)
                                             :raw-status "sat"
                                             :exit r2-exit
                                             :stdout r2-stdout
                                             :stderr r2-stderr
                                             :error r2-err
                                             :z3-version pinned-version
                                             :probed-version probed-version))
                        ((not (eql r2-exit 0))
                         (make-solve-outcome :status "error"
                                             :raw-status "sat"
                                             :exit r2-exit
                                             :stdout r2-stdout
                                             :stderr r2-stderr
                                             :error (format-nonzero-exit-error r2-exit r2-stdout r2-stderr)
                                             :z3-version pinned-version
                                             :probed-version probed-version))
                        (t
                         (multiple-value-bind (status2 rest2) (split-first-status-and-rest r2-stdout)
                           (cond
                             ((and status2 (status-token-p status2) (not (string= status2 "sat")))
                              (make-solve-outcome :status "nondeterministic-solver"
                                                  :raw-status "sat"
                                                  :followup-status status2
                                                  :exit r2-exit
                                                  :stdout r2-stdout
                                                  :stderr r2-stderr
                                                  :error (format nil "Followup run disagreed with initial status sat (got ~A)" status2)
                                                  :z3-version pinned-version
                                                  :probed-version probed-version))
                             ((or (null status2) (not (string= status2 "sat")))
                              (make-solve-outcome :status "malformed"
                                                  :raw-status "sat"
                                                  :followup-status status2
                                                  :exit r2-exit
                                                  :stdout r2-stdout
                                                  :stderr r2-stderr
                                                  :error "Malformed followup status on model extraction"
                                                  :z3-version pinned-version
                                                  :probed-version probed-version))
                             ((axv:str-blank-p rest2)
                              (make-solve-outcome :status "malformed"
                                                  :raw-status "sat"
                                                  :followup-status "sat"
                                                  :exit r2-exit
                                                  :stdout r2-stdout
                                                  :stderr r2-stderr
                                                  :model-raw rest2
                                                  :error "Missing model output in followup reply"
                                                  :z3-version pinned-version
                                                  :probed-version probed-version))
                             (t
                              (multiple-value-bind (model model-err) (invoke-parse-model rest2 sym-map)
                                (if model-err
                                    (make-solve-outcome :status "malformed"
                                                        :raw-status "sat"
                                                        :followup-status "sat"
                                                        :exit r2-exit
                                                        :stdout r2-stdout
                                                        :stderr r2-stderr
                                                        :model-raw rest2
                                                        :error model-err
                                                        :z3-version pinned-version
                                                        :probed-version probed-version)
                                    (make-solve-outcome :status "sat"
                                                        :raw-status "sat"
                                                        :followup-status "sat"
                                                        :exit r2-exit
                                                        :stdout r2-stdout
                                                        :stderr r2-stderr
                                                        :model model
                                                        :model-raw rest2
                                                        :z3-version pinned-version
                                                        :probed-version probed-version))))))))))
                   ((string= status1 "unknown")
                    (let* ((f-script (axsmt:emit-followup-script script :reason-unknown))
                           (run2 (run-smt-script binary f-script
                                                 :timeout-ms eff-tmo
                                                 :grace-ms grace
                                                 :stdout-cap-bytes out-cap
                                                 :stderr-cap-bytes err-cap))
                           (r2-status (axv:ax-map-get-kw run2 "status"))
                           (r2-exit (opt-int (axv:ax-map-get-kw run2 "exit")))
                           (r2-stdout (or (opt-str (axv:ax-map-get-kw run2 "stdout")) ""))
                           (r2-stderr (or (opt-str (axv:ax-map-get-kw run2 "stderr")) ""))
                           (r2-err (opt-str (axv:ax-map-get-kw run2 "error"))))
                      (cond
                        ((not (axv:kw-is r2-status nil "ok"))
                         (make-solve-outcome :status (run-result->failure-status r2-status)
                                             :raw-status "unknown"
                                             :exit r2-exit
                                             :stdout r2-stdout
                                             :stderr r2-stderr
                                             :error r2-err
                                             :z3-version pinned-version
                                             :probed-version probed-version))
                        ((not (eql r2-exit 0))
                         (make-solve-outcome :status "error"
                                             :raw-status "unknown"
                                             :exit r2-exit
                                             :stdout r2-stdout
                                             :stderr r2-stderr
                                             :error (format-nonzero-exit-error r2-exit r2-stdout r2-stderr)
                                             :z3-version pinned-version
                                             :probed-version probed-version))
                        (t
                         (multiple-value-bind (status2 rest2) (split-first-status-and-rest r2-stdout)
                           (cond
                             ((and status2 (status-token-p status2) (not (string= status2 "unknown")))
                              (make-solve-outcome :status "nondeterministic-solver"
                                                  :raw-status "unknown"
                                                  :followup-status status2
                                                  :exit r2-exit
                                                  :stdout r2-stdout
                                                  :stderr r2-stderr
                                                  :error (format nil "Followup run disagreed with initial status unknown (got ~A)" status2)
                                                  :z3-version pinned-version
                                                  :probed-version probed-version))
                             ((or (null status2) (not (string= status2 "unknown")))
                              (make-solve-outcome :status "malformed"
                                                  :raw-status "unknown"
                                                  :followup-status status2
                                                  :exit r2-exit
                                                  :stdout r2-stdout
                                                  :stderr r2-stderr
                                                  :error "Malformed followup status on :reason-unknown extraction"
                                                  :z3-version pinned-version
                                                  :probed-version probed-version))
                             (t
                              (multiple-value-bind (reason timeout-p reason-err) (invoke-parse-reason-unknown rest2)
                                (cond
                                  (reason-err
                                   (make-solve-outcome :status "malformed"
                                                       :raw-status "unknown"
                                                       :followup-status "unknown"
                                                       :exit r2-exit
                                                       :stdout r2-stdout
                                                       :stderr r2-stderr
                                                       :error reason-err
                                                       :z3-version pinned-version
                                                       :probed-version probed-version))
                                  (timeout-p
                                   (make-solve-outcome :status "solver-timeout"
                                                       :raw-status "unknown"
                                                       :followup-status "unknown"
                                                       :exit r2-exit
                                                       :stdout r2-stdout
                                                       :stderr r2-stderr
                                                       :reason-unknown reason
                                                       :z3-version pinned-version
                                                       :probed-version probed-version))
                                  (t
                                   (make-solve-outcome :status "unknown"
                                                       :raw-status "unknown"
                                                       :followup-status "unknown"
                                                       :exit r2-exit
                                                       :stdout r2-stdout
                                                       :stderr r2-stderr
                                                       :reason-unknown reason
                                                       :z3-version pinned-version
                                                       :probed-version probed-version)))))))))))))))))))))
