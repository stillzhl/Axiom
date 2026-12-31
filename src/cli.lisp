;;;; Unified Axiom CLI entrypoint (axiom.cli) for Specs 0001-0007.
;;;; Dispatches read-only v1/v2 evaluation, SQLite replay/bundles, Git/Runner/
;;;; GitHub observations, enforced Gate publication, guarded Supervisor execution,
;;;; and .axl meta-harness commands with EDN, JSON and optional Markdown reviews.

(in-package #:axiom.cli)

(defun non-blank-string-p (s)
  (and (stringp s) (axv:non-blank-str-p s)))

(defun sha256-digest-p (s)
  (and (stringp s) (axv:digest-str-p s)))

(defun usage ()
  (values
   4
   (axv:ax-map-of
    "error" (axv:kw "usage")
    "message" (axv:make-ax-str
               (concatenate 'string
                            "axiom {validate|evaluate|status|next} --input SCENARIO.edn"
                            " | axiom evaluate --input HARNESS.axl [--blob name=path ...] [--format edn|json|markdown|html]"
                            " | axiom review --input HARNESS.edn [--blob name=path ...] [--format edn|json|markdown|html]"
                            " | axiom {status|next} --input HARNESS.axl [--blob name=path ...]"
                            " | axiom explain --input PATH [--blob name=path ...] [--decision DECISION_ID]"
                            " | axiom replay --ledger LEDGER.db [--through SEQ]"
                            " | axiom replay --bundle BUNDLE.edn"
                            " | axiom export-bundle --ledger LEDGER.db --output BUNDLE.edn [--through SEQ]")))))

(defun usage-observations ()
  (values
   4
   (axv:ax-map-of
    "error" (axv:kw "usage")
    "message" (axv:make-ax-str
               (concatenate 'string
                            "axiom observe-git --repo PATH [--base REV]"
                            " | axiom digest --path FILE [--media-type TYPE]"
                            " | axiom run --command ID [--args k=v ...]")))))

(defun usage-0004 ()
  (values
   4
   (axv:ax-map-of
    "error" (axv:kw "usage")
    "message" (axv:make-ax-str
               (concatenate 'string
                            "axiom observe-github --repo OWNER/NAME --pr N [--sha SHA] [--token-file PATH]"
                            " | axiom check-pr --repo OWNER/NAME --pr N [--token-file PATH]")))))

(defun usage-0005 ()
  (values
   4
   (axv:ax-map-of
    "error" (axv:kw "usage")
    "message" (axv:make-ax-str
               (concatenate 'string
                            "axiom gate --repo OWNER/NAME --pr N [--policy DIGEST]"
                            " | axiom publish-check --repo OWNER/NAME --pr N [--ledger PATH]"
                            " | axiom policy-approve --policy PATH --approver ID [--ledger PATH]")))))

(defun usage-0006 ()
  (values
   4
   (axv:ax-map-of
    "error" (axv:kw "usage")
    "message" (axv:make-ax-str "axiom run-task --task TASK-EDN --adapter fake|process"))))

(defun usage-0007 ()
  (values
   4
   (axv:ax-map-of
    "error" (axv:kw "usage")
    "message" (axv:make-ax-str
               (concatenate 'string
                            "axiom {macroexpand|lower-v1} --input MODULE.axl"
                            " | axiom query --input PATH [--blob name=path ...] --goal EXPR"
                            " | axiom scaffold [--template distributed-systems|default|state-machine|api-authz|db-migration|project-dsl|system-completeness] [--project-id ID]"
                            " | axiom lang-spec")))))

(defun usage-0009 ()
  (values
   4
   (axv:ax-map-of
    "error" (axv:kw "usage")
    "message" (axv:make-ax-str
               (concatenate 'string
                            "axiom ingest --kind junit-xml|go-test-json|jsonl-facts --input PATH"
                            " {--obligation ID | --observation-kind KW}"
                            " [--producer ID] [--observed-at EPOCH] [--contract-digest DIGEST] [--ledger PATH]"
                            " | axiom agent-gate --input MODULE.axl|SCENARIO.edn"
                            " [--protocol generic|claude-stop-hook] [--max-items N]"
                            " [--blob name=path ...] [--z3 PATH] [--require-z3-version VER] [--timeout-ms MS] [--max-steps N]")))))

(defun usage-0012 ()
  (values
   4
   (axv:ax-map-of
    "error" (axv:kw "usage")
    "message" (axv:make-ax-str
               (concatenate 'string
                            "axiom prove --input PATH [--blob name=path ...] [--z3 PATH]"
                            " [--require-z3-version VER] [--timeout-ms MS] [--max-steps N] [--format edn|json|markdown]"
                            " | axiom check-relation --model PATH --rows PATH [--format edn|json]")))))

(defconstant +max-blob-bytes+ 4194304)

(defun read-bounded-bytes (path &key (io-error-kind :operational) (io-error-msg "Cannot read input file"))
  (let ((buf (make-array (1+ axv:+max-bytes+) :element-type '(unsigned-byte 8)))
        (n 0))
    (handler-case
        (with-open-file (st path :direction :input :element-type '(unsigned-byte 8))
          (setf n (read-sequence buf st)))
      (error ()
        (if (eq io-error-kind :invalid)
            (axv:invalid! io-error-msg (axv:ax-map-of "path" (axv:make-ax-str path)))
            (axv:operational! io-error-msg nil))))
    (when (> n axv:+max-bytes+)
      (axv:invalid! "EDN byte limit exceeded" nil))
    (subseq buf 0 n)))

(defun read-blob-bytes (path)
  (let ((kind (axfs:lstat-kind path)))
    (unless kind
      (axv:operational! "Blob file does not exist" (axv:ax-map-of "path" (axv:make-ax-str path))))
    (unless (or (eq kind :regular)
                (and (eq kind :symlink)
                     (ignore-errors (sb-posix:s-isreg (sb-posix:stat-mode (sb-posix:stat path))))))
      (axv:operational! "Blob path is not a regular file" (axv:ax-map-of "path" (axv:make-ax-str path)))))
  (let ((buf (make-array (1+ +max-blob-bytes+) :element-type '(unsigned-byte 8)))
        (n 0))
    (handler-case
        (with-open-file (st path :direction :input :element-type '(unsigned-byte 8))
          (setf n (read-sequence buf st)))
      (error ()
        (axv:operational! "Cannot read blob file" (axv:ax-map-of "path" (axv:make-ax-str path)))))
    (when (> n +max-blob-bytes+)
      (axv:invalid! "Blob byte limit exceeded (max 4 MiB)"
                    (axv:ax-map-of "limit" (axv:make-ax-int +max-blob-bytes+)
                                   "path" (axv:make-ax-str path))))
    (subseq buf 0 n)))

(defun load-blobs! (blob-specs)
  (let ((seen nil)
        (input-pairs nil)
        (digest-pairs nil))
    (dolist (spec blob-specs)
      (let ((pos (and (stringp spec) (position #\= spec))))
        (unless (and pos (> pos 0) (< (1+ pos) (length spec)))
          (axv:invalid! "Malformed --blob argument; expected name=path"
                        (axv:ax-map-of "blob" (axv:make-ax-str (or spec "")))))
        (let ((name (subseq spec 0 pos))
              (path (subseq spec (1+ pos))))
          (when (or (axv:str-blank-p name) (axv:str-blank-p path))
            (axv:invalid! "Malformed --blob argument; name and path must be non-blank"
                          (axv:ax-map-of "blob" (axv:make-ax-str spec))))
          (when (member name seen :test #'string=)
            (axv:invalid! "Duplicate --blob name"
                          (axv:ax-map-of "name" (axv:make-ax-str name))))
          (push name seen)
          (let* ((bytes (read-blob-bytes path))
                 (digest (axc:sha256-bytes bytes))
                 (text (axr:decode-strict-utf8! bytes))
                 (name-ax (axv:make-ax-str name))
                 (dig-ax (axv:make-ax-str digest)))
            (push (cons name-ax (axv:ax-map-of "text" (axv:make-ax-str text) "sha256" dig-ax))
                  input-pairs)
            (push (cons name-ax dig-ax) digest-pairs)))))
    (values (axv:pairs->ax-map (sort input-pairs #'axc:utf16< :key (lambda (p) (axv:ax-str-val (car p)))))
            (axv:pairs->ax-map (sort digest-pairs #'axc:utf16< :key (lambda (p) (axv:ax-str-val (car p))))))))

(defun read-ingest-bytes (path)
  (let ((kind (axfs:lstat-kind path)))
    (unless kind
      (axv:invalid! "Ingest input file does not exist" (axv:ax-map-of "path" (axv:make-ax-str path))))
    (unless (or (eq kind :regular)
                (and (eq kind :symlink)
                     (ignore-errors (sb-posix:s-isreg (sb-posix:stat-mode (sb-posix:stat path))))))
      (axv:invalid! "Ingest input path is not a regular file" (axv:ax-map-of "path" (axv:make-ax-str path)))))
  (let ((buf (make-array (1+ axing:+max-ingest-bytes+) :element-type '(unsigned-byte 8)))
        (n 0))
    (handler-case
        (with-open-file (st path :direction :input :element-type '(unsigned-byte 8))
          (setf n (read-sequence buf st)))
      (error ()
        (axv:invalid! "Cannot read ingest input file" (axv:ax-map-of "path" (axv:make-ax-str path)))))
    (when (> n axing:+max-ingest-bytes+)
      (axv:invalid! "Ingest input byte limit exceeded"
                    (axv:ax-map-of "limit" (axv:make-ax-int axing:+max-ingest-bytes+)
                                   "path" (axv:make-ax-str path))))
    (subseq buf 0 n)))

(defconstant +max-symlink-hops+ 16)

(defparameter +lisp-reject-message+
  "Offline evaluator never executes Common Lisp source as policy; expand reviewed .lisp contracts into canonical .edn data with scripts/axiom-dsl-emit")

(defun lisp-suffix-p (path)
  (when (stringp path)
    (let* ((trimmed (string-right-trim "/" path))
           (len (length trimmed)))
      (or (and (>= len 5) (string-equal ".lisp" trimmed :start2 (- len 5)))
          (and (>= len 4) (string-equal ".lsp" trimmed :start2 (- len 4)))
          (and (>= len 3) (string-equal ".cl" trimmed :start2 (- len 3)))))))

(defun components->abs-path (rev-components)
  (if (null rev-components)
      "/"
      (concatenate 'string "/" (axv:str-join "/" (reverse rev-components)))))

(defun split-nonempty-segments (path)
  (remove-if (lambda (s) (zerop (length s)))
             (axv:str-split path #\/)))

(defun reject-lisp-source! (path)
  (unless (stringp path)
    (return-from reject-lisp-source! nil))
  (when (lisp-suffix-p path)
    (axv:invalid! +lisp-reject-message+
                  (axv:ax-map-of "path" (axv:make-ax-str path))))
  (when (zerop (length path))
    (return-from reject-lisp-source! nil))
  (let* ((abs-p (char= (char path 0) #\/))
         (resolved (if abs-p
                       nil
                       (nreverse (split-nonempty-segments (sb-posix:getcwd)))))
         (remaining (split-nonempty-segments path))
         (seen-symlinks (make-hash-table :test #'equal))
         (hops 0))
    (loop while remaining
          for seg = (pop remaining)
          do (cond
               ((string= seg ".") nil)
               ((string= seg "..")
                (when resolved (pop resolved)))
               (t
                (let* ((cand-rev (cons seg resolved))
                       (cand-path (components->abs-path cand-rev)))
                  (when (and (null remaining) (lisp-suffix-p cand-path))
                    (axv:invalid! +lisp-reject-message+
                                  (axv:ax-map-of "path" (axv:make-ax-str cand-path))))
                  (let ((kind (handler-case (axfs:lstat-kind cand-path)
                                (axv:axiom-error (e)
                                  (let* ((det (axv:axiom-error-details e))
                                         (eno (and (axv:ax-map-p det) (axv:ax-map-get-kw det "errno"))))
                                    (if (and (axv:ax-int-p eno) (= (axv:ax-int-val eno) sb-posix:eloop))
                                        (axv:invalid! "Symlink loop detected while inspecting input path"
                                                      (axv:ax-map-of "path" (axv:make-ax-str path)))
                                        nil))))))
                    (cond
                      ((eq kind :symlink)
                       (let ((state-key (cons cand-path (copy-list remaining))))
                         (when (gethash state-key seen-symlinks)
                           (axv:invalid! "Symlink loop detected while inspecting input path"
                                         (axv:ax-map-of "path" (axv:make-ax-str path))))
                         (when (>= hops +max-symlink-hops+)
                           (axv:invalid! "Symlink hop limit exceeded while inspecting input path"
                                         (axv:ax-map-of "path" (axv:make-ax-str path)
                                                        "limit" (axv:make-ax-int +max-symlink-hops+))))
                         (setf (gethash state-key seen-symlinks) t)
                         (incf hops))
                       (let ((target (axfs:readlink-raw cand-path)))
                         (when (and (null remaining) (lisp-suffix-p target))
                           (axv:invalid! +lisp-reject-message+
                                         (axv:ax-map-of "path" (axv:make-ax-str target))))
                         (when (and (plusp (length target)) (char= (char target 0) #\/))
                           (setf resolved nil))
                         (setf remaining (nconc (split-nonempty-segments target) remaining))))
                      ((null kind)
                       (return-from reject-lisp-source! nil))
                      (t
                       (setf resolved cand-rev))))))))
    (let ((final-path (components->abs-path resolved)))
      (when (lisp-suffix-p final-path)
        (axv:invalid! +lisp-reject-message+
                      (axv:ax-map-of "path" (axv:make-ax-str final-path)))))
    nil))

(defun read-input-text (path &key (io-error-kind :operational) (io-error-msg "Cannot read input file"))
  (reject-lisp-source! path)
  (let ((bytes (read-bounded-bytes path :io-error-kind io-error-kind :io-error-msg io-error-msg)))
    (axr:decode-strict-utf8! bytes)))

(defun read-input (path &key (io-error-kind :operational) (io-error-msg "Cannot read input file"))
  (axr:read-strict-data
   (read-input-text path :io-error-kind io-error-kind :io-error-msg io-error-msg)))

(defun axl-path-p (path)
  (and (stringp path)
       (>= (length path) 4)
       (string-equal ".axl" (subseq path (- (length path) 4)))))

(defun load-scenario-or-harness! (path &key inputs max-steps)
  (reject-lisp-source! path)
  (let ((txt (read-input-text path :io-error-kind :operational :io-error-msg "Cannot read input file")))
    (if (axl-path-p path)
        (axl:eval-module-to-data txt :inputs inputs :max-steps max-steps)
        (axh:resolve-blob-bindings! (axr:read-strict-data txt) inputs))))

(defun extract-format-flag (args)
  "Split --format out of ARGS. Dispatch checks command-specific formats."
  (let ((fmt nil)
        (rest-args nil)
        (cur args))
    (loop while cur
          for item = (pop cur)
          do (if (string= item "--format")
                 (progn
                   (when (or (null cur) (not (null fmt)))
                     (return-from extract-format-flag (values nil nil nil)))
                   (let ((v (pop cur)))
                     (cond
                       ((string= v "edn") (setf fmt :edn))
                       ((string= v "json") (setf fmt :json))
                       ((string= v "markdown") (setf fmt :markdown))
                       ((string= v "html") (setf fmt :html))
                       (t (return-from extract-format-flag (values nil nil nil))))))
                 (push item rest-args)))
    (values (or fmt :edn) (nreverse rest-args) t)))

(defun parse-strict-int (s)
  (when (and (stringp s) (plusp (length s)))
    (let ((start (if (or (char= (char s 0) #\-) (char= (char s 0) #\+)) 1 0)))
      (when (and (< start (length s))
                 (every (lambda (ch) (char<= #\0 ch #\9)) (subseq s start)))
        (let ((n (ignore-errors (parse-integer s))))
          (when (and (integerp n) (axv:int64-p n))
            n))))))

(defun parse-through (s)
  (let ((n (parse-strict-int s)))
    (when (and n (>= n 0)) n)))

(defun resolve-through (through-s last-seq)
  (let ((through (if through-s
                     (or (parse-through through-s)
                         (axv:invalid! "Invalid --through sequence"
                                       (axv:ax-map-of "value" (axv:make-ax-str through-s))))
                     last-seq)))
    (when (or (< through -1) (> through last-seq))
      (axv:invalid! "Through sequence out of range"
                    (axv:ax-map-of "through" (axv:make-ax-int through)
                                   "head" (axv:make-ax-int last-seq))))
    through))

(defun open-ledger! (path)
  (axstore:open! path :create nil :migrate nil))

(defun parse-flag-pairs (operands allowed &key (allow-empty nil))
  (cond
    ((null operands)
     (when allow-empty (make-hash-table :test #'equal)))
    ((oddp (length operands)) nil)
    (t
     (let ((tbl (make-hash-table :test #'equal))
           (cur operands))
       (loop while cur
             for f = (pop cur)
             for v = (pop cur)
             do (unless (and (stringp f) (stringp v)
                             (member f allowed :test #'string=)
                             (null (gethash f tbl)))
                  (return-from parse-flag-pairs nil))
                (setf (gethash f tbl) v))
       tbl))))

(defun parse-multi-flag-pairs (operands single-flags &key multi-flags (allow-empty nil))
  (cond
    ((null operands)
     (when allow-empty
       (values (make-hash-table :test #'equal) (make-hash-table :test #'equal) t)))
    ((oddp (length operands)) (values nil nil nil))
    (t
     (let ((singles (make-hash-table :test #'equal))
           (multis (make-hash-table :test #'equal))
           (cur operands))
       (loop while cur
             for f = (pop cur)
             for v = (pop cur)
             do (cond
                  ((and (stringp f) (stringp v) (member f single-flags :test #'string=))
                   (when (gethash f singles)
                     (return-from parse-multi-flag-pairs (values nil nil nil)))
                   (setf (gethash f singles) v))
                  ((and (stringp f) (stringp v) (member f multi-flags :test #'string=))
                   (push v (gethash f multis)))
                  (t
                   (return-from parse-multi-flag-pairs (values nil nil nil)))))
       (maphash (lambda (k vals)
                  (setf (gethash k multis) (nreverse vals)))
                multis)
       (values singles multis t)))))

(defun parse-pos-int-flag! (s flag-name)
  (let ((n (parse-strict-int s)))
    (unless (and n (plusp n))
      (axv:invalid! (format nil "Invalid ~A (must be positive integer)" flag-name)
                    (axv:ax-map-of "flag" (axv:make-ax-str flag-name)
                                   "value" (axv:make-ax-str s))))
    n))

(defun build-cli-solve-fn! (z3-path req-ver tmo)
  (if tmo
      (axadz3:make-z3-solve-fn :z3-path z3-path
                               :require-version req-ver
                               :timeout-ms tmo)
      (axadz3:make-z3-solve-fn :z3-path z3-path
                               :require-version req-ver)))

(defun parse-repo-slug (slug)
  (when (stringp slug)
    (let ((parts (axv:str-split slug #\/)))
      (when (= (length parts) 2)
        parts))))

(defun parse-pr-number (s)
  (or (parse-strict-int s)
      (axv:invalid! "Invalid --pr number" (axv:ax-map-of "pr" (axv:make-ax-str s)))))

;;; ------------------------------------------------------------------
;;; Spec 0001 / 0007 Core Scenario & Meta-Harness Commands

(defun cmd-validate (operands)
  (if (and (= (length operands) 2) (string= (first operands) "--input") (stringp (second operands)))
      (progn
        (reject-lisp-source! (second operands))
        (let ((val (load-scenario-or-harness! (second operands))))
          (if (axh:is-v2-harness-p val)
              (progn
                (axh:validate-harness! (axh:bind-auto-digests val))
                (values 0 (axv:ax-map-of "valid?" axv:+true+ "mode" (axv:kw "offline-meta-harness"))))
              (progn
                (axk1:validate-scenario! val)
                (values 0 (axv:ax-map-of "valid?" axv:+true+ "mode" (axv:kw "offline-advisory")))))))
      (usage)))

(defun cmd-evaluate (operands fmt)
  (multiple-value-bind (opts multis ok-p)
      (parse-multi-flag-pairs operands
                              '("--input" "--z3" "--require-z3-version" "--timeout-ms" "--max-steps")
                              :multi-flags '("--blob"))
    (unless (and ok-p (gethash "--input" opts))
      (return-from cmd-evaluate (usage)))
    (let* ((input-path (gethash "--input" opts))
           (z3-path (gethash "--z3" opts))
           (req-ver (gethash "--require-z3-version" opts))
           (tmo (when (gethash "--timeout-ms" opts)
                  (parse-pos-int-flag! (gethash "--timeout-ms" opts) "--timeout-ms")))
           (max-steps (when (gethash "--max-steps" opts)
                        (parse-pos-int-flag! (gethash "--max-steps" opts) "--max-steps")))
           (blob-specs (gethash "--blob" multis)))
      (reject-lisp-source! input-path)
      (multiple-value-bind (inputs blob-digests) (load-blobs! blob-specs)
        (let* ((val (load-scenario-or-harness! input-path :inputs inputs :max-steps max-steps))
               (solve-fn (when (and (axh:is-v2-harness-p val) z3-path)
                           (axh:validate-harness! (axh:bind-auto-digests val))
                           (build-cli-solve-fn! z3-path req-ver tmo)))
               (dec (cond
                      ((axh:is-v2-harness-p val)
                       (axh:evaluate-harness val
                                             :solve-fn solve-fn
                                             :z3-version req-ver
                                             :blob-digests (when (plusp (axv:ax-count blob-digests))
                                                             blob-digests)))
                      ((eq fmt :markdown)
                       (axv:invalid! "Markdown evaluation requires a v2 harness" nil))
                      ((eq fmt :html)
                       (axv:invalid! "HTML evaluation requires a v2 harness" nil))
                      (t (axk1:evaluate val))))
               (res (axv:ax-map-get-kw dec "result"))
               (code (cond
                       ((axv:kw-is res nil "allow") 0)
                       ((axv:kw-is res nil "deny") 2)
                       ((axv:kw-is res nil "operational") 5)
                       (t 3))))
          (cond
            ((eq fmt :markdown) (values code (axreview:harness-markdown val dec) t))
            ((eq fmt :html) (values code (axreview:visual-review-html val dec) t))
            (t (values code dec))))))))

(defun cmd-review (operands fmt)
  (multiple-value-bind (opts multis ok-p)
      (parse-multi-flag-pairs operands
                              '("--input" "--z3" "--require-z3-version" "--timeout-ms" "--max-steps")
                              :multi-flags '("--blob"))
    (unless (and ok-p (gethash "--input" opts))
      (return-from cmd-review (usage)))
    (let* ((input-path (gethash "--input" opts))
           (z3-path (gethash "--z3" opts))
           (req-ver (gethash "--require-z3-version" opts))
           (tmo (when (gethash "--timeout-ms" opts)
                  (parse-pos-int-flag! (gethash "--timeout-ms" opts) "--timeout-ms")))
           (max-steps (when (gethash "--max-steps" opts)
                        (parse-pos-int-flag! (gethash "--max-steps" opts) "--max-steps")))
           (blob-specs (gethash "--blob" multis)))
      (reject-lisp-source! input-path)
      (multiple-value-bind (inputs blob-digests) (load-blobs! blob-specs)
        (let ((val (load-scenario-or-harness! input-path :inputs inputs :max-steps max-steps)))
          (unless (axh:is-v2-harness-p val)
            (axv:invalid! "Review requires a v2 harness" nil))
          (let* ((solve-fn (when z3-path
                             (axh:validate-harness! (axh:bind-auto-digests val))
                             (build-cli-solve-fn! z3-path req-ver tmo)))
                 (dec (axh:evaluate-harness val
                                            :solve-fn solve-fn
                                            :z3-version req-ver
                                            :blob-digests (when (plusp (axv:ax-count blob-digests))
                                                            blob-digests))))
            (cond
              ((eq fmt :html) (values 0 (axreview:visual-review-html val dec) t))
              ((eq fmt :markdown) (values 0 (axreview:review-markdown val dec) t))
              (t (values 0 (axarch:project-failure-review val dec))))))))))

(defun cmd-report (command operands)
  (multiple-value-bind (opts multis valid)
      (parse-multi-flag-pairs operands
                              (if (eq command :explain) '("--input" "--decision") '("--input"))
                              :multi-flags '("--blob"))
    (unless (and valid (gethash "--input" opts))
      (return-from cmd-report (usage)))
    (let ((input-path (gethash "--input" opts)))
      (reject-lisp-source! input-path)
      (multiple-value-bind (inputs digests) (load-blobs! (gethash "--blob" multis))
        (let* ((val (load-scenario-or-harness! input-path :inputs inputs))
               (id (gethash "--decision" opts))
               (blobs (unless (axv:ax-empty-p digests) digests)))
          (values 0
                  (if (axh:is-v2-harness-p val)
                      (ecase command
                        (:status (axh:status-harness val :blob-digests blobs))
                        (:next (axh:next-harness val :blob-digests blobs))
                        (:explain (axh:explain-harness val id :blob-digests blobs)))
                      (ecase command
                        (:status (axk1:status-report val))
                        (:next (axk1:next-report val))
                        (:explain (axk1:explain-decision (axk1:evaluate val) id))))))))))

(defun cmd-macroexpand (operands)
  (if (and (= (length operands) 2) (string= (first operands) "--input") (stringp (second operands)))
      (progn
        (reject-lisp-source! (second operands))
        (let ((txt (read-input-text (second operands) :io-error-kind :operational :io-error-msg "Cannot read input file")))
          (values 0 (axl:expand-module txt))))
      (usage-0007)))

(defun cmd-query (operands)
  (multiple-value-bind (opts multis ok-p)
      (parse-multi-flag-pairs operands
                              '("--input" "--goal" "--max-steps")
                              :multi-flags '("--blob"))
    (unless (and ok-p (gethash "--input" opts) (gethash "--goal" opts))
      (return-from cmd-query (usage-0007)))
    (let* ((input-path (gethash "--input" opts))
           (goal-str (gethash "--goal" opts))
           (max-steps (when (gethash "--max-steps" opts)
                        (parse-pos-int-flag! (gethash "--max-steps" opts) "--max-steps")))
           (blob-specs (gethash "--blob" multis)))
      (reject-lisp-source! input-path)
      (multiple-value-bind (inputs blob-digests) (load-blobs! blob-specs)
        (declare (ignore blob-digests))
        (let ((harness (load-scenario-or-harness! input-path :inputs inputs :max-steps max-steps))
              (goal (axl:eval-goal-form goal-str)))
          (values 0 (axh:query-harness harness goal)))))))

(defun cmd-lower-v1 (operands)
  (if (and (= (length operands) 2) (string= (first operands) "--input") (stringp (second operands)))
      (progn
        (reject-lisp-source! (second operands))
        (let ((val (load-scenario-or-harness! (second operands))))
          (values 0 (axh:lower-harness-to-v1 val))))
      (usage-0007)))

(defun cmd-scaffold (operands fmt)
  (let ((opts (parse-flag-pairs operands '("--template" "--project-id") :allow-empty t)))
    (if opts
        (let* ((tpl (or (gethash "--template" opts) "distributed-systems"))
               (pid (or (gethash "--project-id" opts) "starter-project"))
               (axl-txt (axh:scaffold-template pid tpl)))
          (if (eq fmt :json)
              (values 0 (axv:ax-map-of
                         "template" (axv:make-ax-str tpl)
                         "project/id" (axv:make-ax-str pid)
                         "axl" (axv:make-ax-str axl-txt)))
              (values 0 axl-txt t)))
        (usage-0007))))

(defun cmd-lang-spec (operands)
  (if (null operands)
      (values 0 (axh:lang-spec-value))
      (usage-0007)))

;;; ------------------------------------------------------------------
;;; Spec 0002 Ledger Replay & Export

(defun cmd-replay (operands)
  (cond
    ((and (member (length operands) '(2 4))
          (string= (first operands) "--ledger")
          (stringp (second operands))
          (or (= (length operands) 2)
              (and (= (length operands) 4)
                   (string= (third operands) "--through")
                   (stringp (fourth operands)))))
     (let* ((path (second operands))
            (through-s (fourth operands))
            (handle (open-ledger! path)))
       (unwind-protect
           (let* ((ident (axstore:ledger-identity handle))
                  (last-seq (1- (axv:ax-int-val (axv:ax-map-get-kw ident "event/count"))))
                  (through (resolve-through through-s last-seq))
                  (envs (if (>= through 0) (axstore:read-range handle 0 through) nil))
                  (snap (or (axstore:latest-snapshot handle) axv:+nil+))
                  (rep (axled:replay-report
                        (axv:ax-map-of
                         "source" (axv:ax-map-of "kind" (axv:kw "ledger")
                                                 "path" (axv:make-ax-str path))
                         "schema/version" (axv:ax-map-get-kw ident "schema/version")
                         "envelopes" (axv:seq->ax-vec envs)
                         "snapshot" snap))))
             (values 0 rep))
         (ignore-errors (axstore:close! handle)))))
    ((and (= (length operands) 2)
          (string= (first operands) "--bundle")
          (stringp (second operands)))
     (let* ((path (second operands))
            (raw (read-input path :io-error-kind :invalid :io-error-msg "Cannot read bundle file"))
            (bundle (axled:read-bundle-data raw))
            (rep (axled:replay-report
                  (axv:ax-map-of
                   "source" (axv:ax-map-of "kind" (axv:kw "bundle")
                                           "path" (axv:make-ax-str path))
                   "schema/version" (axv:ax-map-get-kw (axv:ax-map-get-kw bundle "ledger") "schema/version")
                   "envelopes" (axv:ax-map-get-kw bundle "events")
                   "snapshot" (or (axv:ax-map-get-kw bundle "snapshot") axv:+nil+)))))
       (values 0 rep)))
    (t (usage))))

(defun cmd-export-bundle (operands)
  (if (and (member (length operands) '(4 6))
           (string= (first operands) "--ledger") (stringp (second operands))
           (string= (third operands) "--output") (stringp (fourth operands))
           (or (= (length operands) 4)
               (and (= (length operands) 6)
                    (string= (fifth operands) "--through")
                    (stringp (sixth operands)))))
      (let* ((path (second operands))
             (output (fourth operands))
             (through-s (sixth operands))
             (handle (open-ledger! path)))
        (unwind-protect
            (let* ((ident (axstore:ledger-identity handle))
                   (last-seq (1- (axv:ax-int-val (axv:ax-map-get-kw ident "event/count"))))
                   (through (resolve-through through-s last-seq))
                   (envs (if (>= through 0) (axstore:read-range handle 0 through) nil))
                   (snap (axstore:latest-snapshot handle))
                   (usable (if (and snap (not (axv:ax-nil-p snap))
                                    (<= (axv:ax-int-val (axv:ax-map-get-kw snap "snapshot/seq")) through))
                               snap
                               axv:+nil+))
                   (sha-s (axadgit:current-commit-sha))
                   (sha (if (stringp sha-s) (axv:make-ax-str sha-s) axv:+nil+))
                   (engine (axv:ax-map-of
                            "axiom/version" (axv:make-ax-str axk1:+engine-version+)
                            "axiom/commit" sha
                            "sbcl/version" (axv:make-ax-str (lisp-implementation-version))
                            "reducer/version" (axv:make-ax-str axled:+reducer-version+)))
                   (bundle (axled:export-bundle-data
                            (axv:ax-map-of
                             "engine" engine
                             "schema/version" (axv:ax-map-get-kw ident "schema/version")
                             "envelopes" (axv:seq->ax-vec envs)
                             "snapshot" usable))))
              (handler-case
                  (progn
                    (ensure-directories-exist (pathname output))
                    (axfs:write-file-utf8 output (axc:edn-str bundle)))
                (axv:axiom-error (e) (error e))
                (error () (axv:operational! "Cannot write bundle file" nil)))
              (values 0 (axv:ax-map-of
                         "exported?" axv:+true+
                         "path" (axv:make-ax-str output)
                         "bundle/digest" (axv:ax-map-get-kw bundle "bundle/digest")
                         "through/seq" (axv:make-ax-int through)
                         "event/count" (axv:make-ax-int (length envs)))))
          (ignore-errors (axstore:close! handle))))
      (usage)))

;;; ------------------------------------------------------------------
;;; Spec 0003 Observation & Runner Commands

(defun cmd-observe-git (operands)
  (let ((n (length operands)))
    (if (and (member n '(2 4))
             (string= (first operands) "--repo") (stringp (second operands))
             (or (= n 2)
                 (and (= n 4) (string= (third operands) "--base") (stringp (fourth operands)))))
        (let* ((opts (axv:ax-map-of "repo" (axv:make-ax-str (second operands))))
               (opts (if (fourth operands)
                         (axv:ax-map-assoc-kw opts "base" (axv:make-ax-str (fourth operands)))
                         opts))
               (obs (axadgit:observe! opts))
               (st (axv:ax-map-get-kw obs "observation/status")))
          (values (if (axv:kw-is st nil "complete") 0 5) obs))
        (usage-observations))))

(defun cmd-digest (operands)
  (let ((n (length operands)))
    (if (and (member n '(2 4))
             (string= (first operands) "--path") (stringp (second operands))
             (or (= n 2)
                 (and (= n 4) (string= (third operands) "--media-type") (stringp (fourth operands)))))
        (let* ((path (second operands))
               (mt (or (fourth operands) axstore:+default-media-type+))
               (kind (axfs:lstat-kind path)))
          (unless (axstore:media-type-p mt)
            (axv:invalid! "Invalid media type" (axv:ax-map-of "media-type" (axv:make-ax-str mt))))
          (unless kind
            (axv:invalid! "File does not exist" (axv:ax-map-of "path" (axv:make-ax-str path))))
          ;; Allow symlinks pointing to regular files just as Files/isRegularFile? Wait: Clojure's
          ;; `(.isFile file)` follows symlinks to regular files. Let `probe-file` / `open` check or lstat+stat.
          (unless (or (eq kind :regular)
                      (and (eq kind :symlink) (ignore-errors (sb-posix:s-isreg (sb-posix:stat-mode (sb-posix:stat path))))))
            (axv:invalid! "Not a regular file" (axv:ax-map-of "path" (axv:make-ax-str path))))
          (let ((bytes (handler-case (axfs:read-file-octets path)
                         (error () (axv:operational! "Cannot read file" (axv:ax-map-of "path" (axv:make-ax-str path)))))))
            (values 0 (axv:ax-map-of
                       "artifact/digest" (axv:make-ax-str (axc:sha256-bytes bytes))
                       "artifact/media-type" (axv:make-ax-str mt)
                       "artifact/size-bytes" (axv:make-ax-int (length bytes))
                       "artifact/location" (axv:make-ax-str path)))))
        (usage-observations))))

(defun parse-arg-kv (s)
  (when (stringp s)
    (let ((pos (position #\= s)))
      (when (and pos (> pos 0))
        (cons (subseq s 0 pos) (subseq s (1+ pos)))))))

(defun coerce-slot-value (command-id slot-name slot-type s)
  (if (and slot-type (axv:kw-is slot-type nil "integer"))
      (let ((n (parse-strict-int s)))
        (if n
            (axv:make-ax-int n)
            (axv:invalid! "Integer argument requires an integer value"
                          (axv:ax-map-of "command/id" (axv:make-ax-str command-id)
                                         "slot/name" (axv:make-ax-str slot-name)
                                         "value" (axv:make-ax-str s)))))
      (axv:make-ax-str s)))

(defun cmd-run (operands)
  (let ((n (length operands)))
    (if (and (>= n 2)
             (string= (first operands) "--command")
             (non-blank-string-p (second operands))
             (or (= n 2)
                 (and (>= n 4) (string= (third operands) "--args"))))
        (let* ((cid (second operands))
               (kvs (if (= n 2) nil (nthcdr 3 operands)))
               (pairs (mapcar #'parse-arg-kv kvs))
               (keys (mapcar #'car pairs)))
          (if (or (some #'null pairs)
                  (/= (length keys) (length (remove-duplicates keys :test #'string=))))
              (usage-observations)
              (let* ((reg (axadrun:load-registry!))
                     (cmds (axv:ax-map-get-kw reg "commands"))
                     (cmd (axv:ax-map-get cmds (axv:make-ax-str cid))))
                (unless (and cmd (not (axv:ax-nil-p cmd)))
                  (axv:invalid! "Unknown command ID" (axv:ax-map-of "command/id" (axv:make-ax-str cid))))
                (let ((slot-types (make-hash-table :test #'equal)))
                  (let ((cargs (axv:ax-map-get-kw cmd "command/args")))
                    (when (axv:ax-vec-p cargs)
                      (loop for item across (axv:ax-vec-items cargs)
                            when (axv:ax-map-p item)
                              do (setf (gethash (axv:ax-str-val (axv:ax-map-get-kw item "slot/name")) slot-types)
                                       (axv:ax-map-get-kw item "slot/type")))))
                  (let* ((arg-pairs
                           (mapcar (lambda (kv)
                                     (let ((k (car kv)) (v (cdr kv)))
                                       (cons (axv:make-ax-str k)
                                             (coerce-slot-value cid k (gethash k slot-types) v))))
                                   pairs))
                         (args-map (axv:pairs->ax-map arg-pairs))
                         (rec (axadrun:run!
                               (axv:ax-map-of
                                "registry" reg
                                "command/id" (axv:make-ax-str cid)
                                "args" args-map
                                "candidate" (axv:ax-map-of
                                             "candidate/base" axv:+nil+
                                             "candidate/head" axv:+nil+
                                             "candidate/tree" axv:+nil+))))
                         (complete? (eq (axv:ax-map-get-kw rec "run/complete?") axv:+true+)))
                    (values (if complete? 0 5) rec))))))
        (usage-observations))))

;;; ------------------------------------------------------------------
;;; Spec 0006 Supervisor Command

(defun cmd-run-task (operands)
  (if (and (= (length operands) 4)
           (string= (first operands) "--task") (stringp (second operands))
           (string= (third operands) "--adapter") (stringp (fourth operands)))
      (let* ((def-txt (read-input-text (second operands)
                                       :io-error-kind :operational
                                       :io-error-msg "Cannot read input file"))
             (res (axsup:run-task
                   (axv:ax-map-of
                    "task/definition" (axv:make-ax-str def-txt)
                    "task/adapter" (axv:make-ax-str (fourth operands)))))
             (ex (axv:ax-int-val (axv:ax-map-get-kw res "supervisor/exit")))
             (rep (axv:ax-map-get-kw res "supervisor/report")))
        (values ex rep))
      (usage-0006)))

;;; ------------------------------------------------------------------
;;; Spec 0004 GitHub Observation Commands

(defun github-fixture-fetch-fn ()
  (let ((path (sb-ext:posix-getenv "AXIOM_GITHUB_FIXTURES")))
    (when (non-blank-string-p path)
      (let ((ff (axadgh:fixture-fetch
                 (read-input path :io-error-kind :operational :io-error-msg "Cannot read input file"))))
        (axv:ax-map-get-kw ff "fetch/fn")))))

(defun github-env-map ()
  (axv:pairs->ax-map
   (loop for (k . v) in (axproc:current-env-alist)
         collect (cons (axv:make-ax-str k) (axv:make-ax-str v)))))

(defun github-args! (operands allowed)
  (let ((opts (parse-flag-pairs operands allowed)))
    (unless (and opts (gethash "--repo" opts) (gethash "--pr" opts))
      (return-from github-args! :usage))
    (let ((parts (parse-repo-slug (gethash "--repo" opts))))
      (unless parts
        (axv:invalid! "Malformed --repo slug; expected OWNER/NAME"
                      (axv:ax-map-of "repo" (axv:make-ax-str (gethash "--repo" opts)))))
      (let ((owner (first parts))
            (repo (second parts))
            (pr (parse-pr-number (gethash "--pr" opts)))
            (sha (gethash "--sha" opts))
            (tf (gethash "--token-file" opts)))
        (when (and sha (not (axv:sha40-str-p sha)))
          (axv:invalid! "Invalid --sha; expected a 40-hex commit SHA"
                        (axv:ax-map-of "sha" (axv:make-ax-str sha))))
        (list owner repo pr sha tf)))))

(defun build-github-observe-opts (owner repo pr tf)
  (let ((base (axv:ax-map-of
               "owner" (axv:make-ax-str owner)
               "repo" (axv:make-ax-str repo)
               "pr" (axv:make-ax-int pr)
               "env" (github-env-map)))
        (fetch-fn (github-fixture-fetch-fn)))
    (when tf
      (setf base (axv:ax-map-assoc-kw base "token-file" (axv:make-ax-str tf))))
    (when fetch-fn
      (setf base (axv:ax-map-assoc-kw base "fetch-fn" fetch-fn)))
    base))

(defparameter +default-check-pr-gates+
  (axv:ax-vec-of
   (axv:ax-map-of "gate/id" (axv:kw "pr-identity"))
   (axv:ax-map-of "gate/id" (axv:kw "approvals")
                  "required/approvals" (axv:make-ax-int 1))
   (axv:ax-map-of "gate/id" (axv:kw "merge-state"))))

(defun cmd-observe-github (operands)
  (let ((parsed (github-args! operands '("--repo" "--pr" "--sha" "--token-file"))))
    (when (eq parsed :usage)
      (return-from cmd-observe-github (usage-0004)))
    (destructuring-bind (owner repo pr sha tf) parsed
      (let* ((obs (axadgh:observe! (build-github-observe-opts owner repo pr tf)))
             (st (axv:ax-map-get-kw obs "observation/status")))
        (if (axv:kw-is st nil "complete")
            (progn
              (when sha
                (let* ((subj (axv:ax-map-get-kw obs "subject"))
                       (head-ax (when (axv:ax-map-p subj) (axv:ax-map-get-kw subj "git/head")))
                       (head-s (when (axv:ax-str-p head-ax) (axv:ax-str-val head-ax))))
                  (unless (and head-s (string= sha head-s))
                    (axv:invalid! "Observed head SHA does not match --sha"
                                  (axv:ax-map-of "expected" (axv:make-ax-str sha)
                                                 "observed" (or head-ax axv:+nil+))))))
              (values 0 obs))
            (values 5 obs))))))

(defun cmd-check-pr (operands)
  (let ((parsed (github-args! operands '("--repo" "--pr" "--token-file"))))
    (when (eq parsed :usage)
      (return-from cmd-check-pr (usage-0004)))
    (destructuring-bind (owner repo pr _sha tf) parsed
      (declare (ignore _sha))
      (let* ((obs (axadgh:observe! (build-github-observe-opts owner repo pr tf)))
             (st (axv:ax-map-get-kw obs "observation/status")))
        (if (axv:kw-is st nil "complete")
            (values 0 (axgh:check-pr obs +default-check-pr-gates+))
            (values 5 obs))))))

;;; ------------------------------------------------------------------
;;; Spec 0005 Enforced Gate / Publication / Policy Approval Commands

(defvar *gate-fixture-fn* nil)
(defvar *gate-ledger-env* nil)

(defun validate-gate-fixture-map! (fx)
  (unless (and (axv:ax-map-p fx)
               (let ((ev (axv:ax-map-get-kw fx "fixture/evaluator-id")))
                 (and (axv:ax-str-p ev) (axv:non-blank-str-p (axv:ax-str-val ev))))
               (axv:ax-map-p (axv:ax-map-get-kw fx "fixture/policy-content"))
               (axv:ax-map-p (axv:ax-map-get-kw fx "fixture/capability"))
               (axv:ax-map-p (axv:ax-map-get-kw fx "fixture/observations")))
    (axv:operational! "AXIOM_GATE_FIXTURES names a malformed fixture map" nil))
  fx)

(defun gate-fixtures! ()
  (if *gate-fixture-fn*
      (let ((fx (funcall *gate-fixture-fn*)))
        (unless fx
          (axv:operational!
           "No gate observation source configured: set AXIOM_GATE_FIXTURES to a fixture file (live provider wiring is deployment-specific)"
           nil))
        (validate-gate-fixture-map! fx))
      (let ((path (sb-ext:posix-getenv "AXIOM_GATE_FIXTURES")))
        (unless (non-blank-string-p path)
          (axv:operational!
           "No gate observation source configured: set AXIOM_GATE_FIXTURES to a fixture file (live provider wiring is deployment-specific)"
           nil))
        (validate-gate-fixture-map!
         (read-input path :io-error-kind :operational :io-error-msg "Cannot read input file")))))

(defun fixture-approval-events (fixtures)
  (let ((content (axv:ax-map-get-kw fixtures "fixture/policy-content"))
        (approval (axv:ax-map-get-kw fixtures "fixture/policy-approval")))
    (if (or (null approval) (axv:ax-nil-p approval))
        (axv:ax-vec-of)
        (axv:ax-vec-of
         (axpol:policy-approve-event
          content
          (axv:ax-map-get-kw approval "approver")
          (axv:ax-map-of
           "event-id" (or (axv:ax-map-get-kw approval "event-id") axv:+nil+)
           "policy-id" (or (axv:ax-map-get-kw content "policy/id") axv:+nil+)
           "approved-at" (or (axv:ax-map-get-kw approval "approved-at") (axv:make-ax-int 0))))))))

(defun gate-ledger-env ()
  (let ((v (or *gate-ledger-env* (sb-ext:posix-getenv "AXIOM_GATE_LEDGER"))))
    (when (non-blank-string-p v) v)))

(defun gate-cli-args! (operands allowed)
  (let ((opts (parse-flag-pairs operands allowed)))
    (unless (and opts (gethash "--repo" opts) (gethash "--pr" opts))
      (return-from gate-cli-args! :usage))
    (let ((parts (parse-repo-slug (gethash "--repo" opts))))
      (unless parts
        (axv:invalid! "Malformed --repo slug; expected OWNER/NAME"
                      (axv:ax-map-of "repo" (axv:make-ax-str (gethash "--repo" opts)))))
      (let* ((owner (first parts))
             (repo (second parts))
             (pr (parse-pr-number (gethash "--pr" opts)))
             (digest (gethash "--policy" opts))
             (ledger (or (gethash "--ledger" opts) (gate-ledger-env))))
        (when (and digest (not (sha256-digest-p digest)))
          (axv:invalid! "Invalid --policy digest; expected sha256:<64 hex>"
                        (axv:ax-map-of "policy" (axv:make-ax-str digest))))
        (list (format nil "~A/~A" owner repo) pr digest ledger)))))

(defun gate-observation! (fixtures slug pr)
  (let* ((obs-by-repo (axv:ax-map-get-kw fixtures "fixture/observations"))
         (repo-obs (when (axv:ax-map-p obs-by-repo)
                     (axv:ax-map-get obs-by-repo (axv:make-ax-str slug))))
         (obs (when (axv:ax-map-p repo-obs)
                (axv:ax-map-get repo-obs (axv:make-ax-int pr)))))
    (unless (and obs (not (axv:ax-nil-p obs)))
      (axv:invalid! "Unknown PR for the configured gate fixtures"
                    (axv:ax-map-of "repo" (axv:make-ax-str slug)
                                   "pr" (axv:make-ax-int pr))))
    obs))

(defun candidate-identity (obs)
  (when (axv:ax-map-p obs)
    (let ((repo (axv:ax-map-get-kw obs "observation/repo"))
          (pr (axv:ax-map-get-kw obs "observation/pr"))
          (base (axv:ax-map-get-kw obs "observation/base"))
          (head (axv:ax-map-get-kw obs "observation/head"))
          (tree (axv:ax-map-get-kw obs "observation/tree")))
      (when (and (axv:ax-str-p repo) (axv:non-blank-str-p (axv:ax-str-val repo))
                 (axv:pos-int-p pr)
                 (axv:ax-str-p base) (axv:sha40-str-p (axv:ax-str-val base))
                 (axv:ax-str-p head) (axv:sha40-str-p (axv:ax-str-val head))
                 (axv:ax-str-p tree) (axv:sha40-str-p (axv:ax-str-val tree)))
        (axv:ax-map-of
         "candidate/repo" repo
         "candidate/pr" pr
         "candidate/base" base
         "candidate/head" head
         "candidate/tree" tree)))))

(defun evaluate-candidate! (fixtures slug pr requested-digest)
  (let* ((obs (gate-observation! fixtures slug pr))
         (ev-id (axv:ax-map-get-kw fixtures "fixture/evaluator-id"))
         (cap (axv:ax-map-get-kw fixtures "fixture/capability"))
         (content (axv:ax-map-get-kw fixtures "fixture/policy-content"))
         (src (or (let ((s (axv:ax-map-get-kw fixtures "fixture/policy-source")))
                    (when (and s (not (axv:ax-nil-p s))) s))
                  (axv:ax-map-of
                   "source/type" (axv:kw "pinned-path")
                   "source/policy-id" (or (axv:ax-map-get-kw content "policy/id") axv:+nil+))))
         (computed (axpol:content-digest content)))
    (when (and requested-digest (not (string= requested-digest computed)))
      (axv:invalid! "The requested --policy digest does not match the deployment's configured policy content"
                    (axv:ax-map-of "requested" (axv:make-ax-str requested-digest)
                                   "configured" (axv:make-ax-str computed))))
    (let* ((res (axpol:resolve-policy src content (fixture-approval-events fixtures) axv:+nil+))
           (rstatus (axv:ax-map-get-kw res "policy/resolution")))
      (cond
        ((axv:kw-is rstatus nil "ok")
         (let* ((rc (axv:ax-map-get-kw res "policy/content"))
                (pol (axv:ax-map-of
                      "policy/id" (axv:ax-map-get-kw res "policy/id")
                      "policy/digest" (axv:ax-map-get-kw res "policy/digest")
                      "policy/approval-event-id" (axv:ax-map-get-kw res "policy/approval-event-id")
                      "policy/gates" (or (axv:ax-map-get-kw rc "policy/gates") axv:+nil+)
                      "policy/reserved-paths" (or (axv:ax-map-get-kw rc "policy/reserved-paths") axv:+nil+))))
           (axgate:evaluate pol obs ev-id cap)))
        ((axv:kw-is rstatus nil "deferred")
         (let ((cand (candidate-identity obs)))
           (unless cand
             (axv:operational! "Configured gate fixture observation is malformed"
                               (axv:ax-map-of "repo" (axv:make-ax-str slug)
                                              "pr" (axv:make-ax-int pr))))
           (axgate:decision-for-unresolved res cand ev-id)))
        (t
         (axv:operational! "Configured gate policy source is structurally refused"
                           (axv:ax-map-of "reason" (or (axv:ax-map-get-kw res "policy/reason") axv:+nil+))))))))

(defun cmd-gate (operands)
  (let ((parsed (gate-cli-args! operands '("--repo" "--pr" "--policy"))))
    (when (eq parsed :usage)
      (return-from cmd-gate (usage-0005)))
    (destructuring-bind (slug pr digest _ledger) parsed
      (declare (ignore _ledger))
      (let* ((dec (evaluate-candidate! (gate-fixtures!) slug pr digest))
             (gd (axv:ax-map-get-kw dec "gate/decision")))
        (values (if (axv:kw-is gd nil "invalid") 5 0) dec)))))

(defun ledger-head-envelope (handle)
  (or (axstore:head handle) axv:+nil+))

(defun ledger-governance-events (handle)
  (let* ((ident (axstore:ledger-identity handle))
         (n (axv:ax-int-val (axv:ax-map-get-kw ident "event/count"))))
    (when (plusp n)
      (loop for env in (axstore:read-range handle 0 (1- n))
            for pl = (axv:ax-map-get-kw env "payload")
            when (axv:kw-is (axv:ax-map-get-kw pl "record/kind") nil "governance")
              collect (axv:ax-map-get-kw pl "governance/event")))))

(defun record-gate-decision! (ledger-path decision published evaluator-id)
  (when ledger-path
    (let ((handle (axstore:open! ledger-path :create t :migrate t)))
      (unwind-protect
          (let* ((now (axproc:now-epoch-ms))
                 (ext-ax (when (and published (axv:ax-map-p published))
                           (axv:ax-map-get-kw published "checks/external-id")))
                 (ext-s (when (axv:ax-str-p ext-ax) (axv:ax-str-val ext-ax)))
                 (eid (if ext-s
                          (format nil "gate-publish-~A-~D"
                                  (subseq ext-s 11 (min 27 (length ext-s))) now)
                          (format nil "gate-advisory-~D" now)))
                 (pub (if (and published (axv:ax-map-p published))
                          (axv:ax-map-of
                           "publication/evaluator" evaluator-id
                           "publication/run-id" (axv:ax-map-get-kw published "checks/run-id")
                           "publication/published-at" (axv:make-ax-int now))
                          axv:+nil+))
                 (env (axled:record-gate-decision
                       (ledger-head-envelope handle)
                       (axv:ax-map-of
                        "event/id" (axv:make-ax-str eid)
                        "stream/id" (axv:make-ax-str "gate")
                        "dedup/key" (axv:make-ax-str eid)
                        "producer" evaluator-id
                        "observed/time" (axv:make-ax-int now)
                        "ingested/time" (axv:make-ax-int now)
                        "decision" decision
                        "publication" pub)))
                 (stored (axstore:append! handle env)))
            (axv:ax-map-of
             "recorded?" axv:+true+
             "event/id" (axv:make-ax-str eid)
             "event/seq" (axv:ax-map-get-kw stored "seq")
             "publication?" (axv:ax-bool-of (and published (axv:ax-map-p published)))))
        (ignore-errors (axstore:close! handle))))))

(defun cmd-publish-check (operands)
  (let ((parsed (gate-cli-args! operands '("--repo" "--pr" "--ledger"))))
    (when (eq parsed :usage)
      (return-from cmd-publish-check (usage-0005)))
    (destructuring-bind (slug pr _digest ledger-path) parsed
      (declare (ignore _digest))
      (let* ((fixtures (gate-fixtures!))
             (ev-id (axv:ax-map-get-kw fixtures "fixture/evaluator-id"))
             (cap (axv:ax-map-get-kw fixtures "fixture/capability")))
        (unless (and (axv:ax-map-p cap)
                     (let ((cm (axv:ax-map-get-kw cap "capability/mode")))
                       (or (axv:kw-is cm nil "enforcement")
                           (axv:kw-is cm nil "advisory")))
                     (let ((te (axv:ax-map-get-kw cap "capability/trusted-evaluator")))
                       (and (axv:ax-str-p te) (axv:non-blank-str-p (axv:ax-str-val te)))))
          (axv:operational! "Configured capability record is malformed" nil))
        (let* ((dec (evaluate-candidate! fixtures slug pr nil))
               (gpol (axv:ax-map-get-kw dec "gate/policy"))
               (app-id (when (axv:ax-map-p gpol) (axv:ax-map-get-kw gpol "policy/approval-event-id")))
               (gd (axv:ax-map-get-kw dec "gate/decision")))
          (when (or (null app-id) (axv:ax-nil-p app-id))
            (axv:operational! "Missing policy approval: publish-check cannot publish a decision that names no policy approval"
                              (axv:ax-map-of "repo" (axv:make-ax-str slug)
                                             "pr" (axv:make-ax-int pr))))
          (when (axv:kw-is gd nil "invalid")
            (axv:operational! "Cannot publish an :invalid gate decision"
                              (axv:ax-map-of "repo" (axv:make-ax-str slug)
                                             "pr" (axv:make-ax-int pr))))
          (if (axcap:advisory-p cap)
              (let* ((adv (axcap:advisory-report cap dec))
                     (rec (record-gate-decision! ledger-path dec nil ev-id))
                     (out (axv:ax-map-assoc-kw adv "report/command" (axv:make-ax-str "publish-check"))))
                (setf out (axv:ax-map-assoc-kw
                           out "report/ledger"
                           (or rec (axv:ax-map-of
                                    "recorded?" axv:+false+
                                    "reason" (axv:make-ax-str "no ledger configured: pass --ledger PATH")))))
                (values 0 out))
              (let* ((cand (axv:ax-map-get-kw dec "gate/candidate"))
                     (parts (parse-repo-slug (axv:ax-str-val (axv:ax-map-get-kw cand "candidate/repo"))))
                     (owner (first parts))
                     (repo (second parts))
                     (fake (axadchk:fake-checks-api))
                     (adapter (axadchk:construct!
                               (axv:ax-map-of
                                "capability" cap
                                "evaluator/id" ev-id
                                "checks/owner" (axv:make-ax-str owner)
                                "checks/repo" (axv:make-ax-str repo)
                                "checks/api" fake)))
                     (published (axadchk:publish! adapter dec cand))
                     (rec (record-gate-decision! ledger-path dec published ev-id))
                     (attempts (axadchk:fake-checks-attempts fake))
                     (out (axv:ax-map-of
                           "publish/command" (axv:make-ax-str "publish-check")
                           "publish/api" (axv:kw "fake-checks-api")
                           "publish/evaluation" dec
                           "publish/result" published
                           "publish/attempts" attempts
                           "publish/ledger" (or rec
                                                (axv:ax-map-of
                                                 "recorded?" axv:+false+
                                                 "reason" (axv:make-ax-str
                                                           "no ledger configured: pass --ledger PATH or set AXIOM_GATE_LEDGER"))))))
                (values 0 out))))))))

(defun latest-approval-supersedes (events policy-id)
  (let ((best nil)
        (best-ts -1))
    (dolist (ev events)
      (when (and (axv:ax-map-p ev)
                 (axv:ax-equal (axv:ax-map-get-kw ev "event/kind") axpol:+approval-event-kind+)
                 (axv:ax-equal (axv:ax-map-get-kw ev "governance/policy-id") policy-id))
        (let* ((ts-ax (axv:ax-map-get-kw ev "governance/approved-at"))
               (ts (if (axv:ax-int-p ts-ax) (axv:ax-int-val ts-ax) 0)))
          (when (or (null best) (>= ts best-ts))
            (setf best ev best-ts ts)))))
    (if best
        (or (axv:ax-map-get-kw best "governance/digest") axv:+nil+)
        axv:+nil+)))

(defun cmd-policy-approve (operands)
  (let ((opts (parse-flag-pairs operands '("--policy" "--approver" "--ledger"))))
    (unless (and opts
                 (gethash "--policy" opts)
                 (gethash "--approver" opts)
                 (non-blank-string-p (gethash "--approver" opts)))
      (return-from cmd-policy-approve (usage-0005)))
    (let* ((policy-path (gethash "--policy" opts))
           (approver (gethash "--approver" opts))
           (ledger-path (or (gethash "--ledger" opts) (gate-ledger-env))))
      (unless ledger-path
        (axv:operational! "No governance ledger configured: pass --ledger PATH or set AXIOM_GATE_LEDGER" nil))
      (let ((content (read-input policy-path :io-error-kind :invalid :io-error-msg "Cannot read policy file")))
        (unless (axv:ax-map-p content)
          (axv:invalid! "Policy file must contain a policy content map"
                        (axv:ax-map-of "path" (axv:make-ax-str policy-path))))
        (let ((pid (axv:ax-map-get-kw content "policy/id")))
          (unless (and (axv:ax-str-p pid) (axv:non-blank-str-p (axv:ax-str-val pid)))
            (axv:invalid! "Policy file must carry a non-blank :policy/id"
                          (axv:ax-map-of "path" (axv:make-ax-str policy-path))))
          (let ((handle (axstore:open! ledger-path :create t :migrate t)))
            (unwind-protect
                (let* ((now (axproc:now-epoch-ms))
                       (digest (axpol:content-digest content))
                       (supersedes (latest-approval-supersedes (ledger-governance-events handle) pid))
                       (eid (format nil "policy-approve-~A" (subseq digest 7 23)))
                       (event (axpol:policy-approve-event
                               content approver
                               (axv:ax-map-of
                                "event-id" (axv:make-ax-str eid)
                                "policy-id" pid
                                "supersedes" supersedes
                                "approved-at" (axv:make-ax-int now))))
                       (approver-ax (axv:make-ax-str approver))
                       (eid-ax (axv:make-ax-str eid))
                       (env (axled:record-governance
                             (ledger-head-envelope handle)
                             (axv:ax-map-of
                              "governance-event" event
                              "event/id" eid-ax
                              "stream/id" (axv:make-ax-str "governance")
                              "dedup/key" eid-ax
                              "producer" approver-ax
                              "observed/time" (axv:make-ax-int now)
                              "ingested/time" (axv:make-ax-int now)))))
                  (handler-case
                      (let ((stored (axstore:append! handle env)))
                        (values 0 (axv:ax-map-of
                                   "approved?" axv:+true+
                                   "governance/event" event
                                   "event/id" eid-ax
                                   "event/seq" (axv:ax-map-get-kw stored "seq")
                                   "ledger" (axv:make-ax-str ledger-path))))
                    (axv:axiom-error (e)
                      (if (eq (axv:axiom-error-kind e) :duplicate)
                          (axv:operational! (format nil "Policy digest already approved: ~A" digest)
                                            (axv:ax-map-of "governance/digest" (axv:make-ax-str digest)))
                          (error e)))))
              (ignore-errors (axstore:close! handle)))))))))

;;; ------------------------------------------------------------------
;;; Spec 0009 Test/Trace Ingestion & Coding-Agent Stop-Gate Commands

(defun cmd-ingest (operands)
  (let ((opts (parse-flag-pairs operands
                                '("--kind" "--input" "--obligation" "--observation-kind"
                                  "--producer" "--observed-at" "--contract-digest" "--ledger"))))
    (unless (and opts (gethash "--kind" opts) (gethash "--input" opts))
      (return-from cmd-ingest (usage-0009)))
    (let* ((kind (gethash "--kind" opts))
           (input-path (gethash "--input" opts))
           (obligation (gethash "--obligation" opts))
           (obs-kind (gethash "--observation-kind" opts))
           (producer (gethash "--producer" opts))
           (obs-at-s (gethash "--observed-at" opts))
           (cdig (gethash "--contract-digest" opts))
           (ledger-path (gethash "--ledger" opts))
           (obs-at (when obs-at-s
                     (let ((n (parse-strict-int obs-at-s)))
                       (unless (and n (>= n 0))
                         (axv:invalid! "Invalid --observed-at epoch integer"
                                       (axv:ax-map-of "observed-at" (axv:make-ax-str obs-at-s))))
                       n)))
           (bytes (read-ingest-bytes input-path))
           (raw-digest (axc:sha256-bytes bytes))
           (raw-size (length bytes))
           (raw-text (axr:decode-strict-utf8! bytes))
           (event
             (cond
               ((string= kind "junit-xml")
                (unless obligation
                  (axv:invalid! "junit-xml ingest requires --obligation ID" nil))
                (axing:ingest-junit-xml raw-text raw-digest raw-size
                                        :obligation obligation
                                        :producer producer
                                        :observed-at obs-at
                                        :contract-digest cdig))
               ((string= kind "go-test-json")
                (unless obligation
                  (axv:invalid! "go-test-json ingest requires --obligation ID" nil))
                (axing:ingest-go-test-json raw-text raw-digest raw-size
                                           :obligation obligation
                                           :producer producer
                                           :observed-at obs-at
                                           :contract-digest cdig))
               ((string= kind "jsonl-facts")
                (unless obs-kind
                  (axv:invalid! "jsonl-facts ingest requires --observation-kind KW" nil))
                (axing:ingest-jsonl-facts raw-text raw-digest raw-size
                                          :observation-kind obs-kind
                                          :producer producer
                                          :observed-at obs-at))
               (t
                (axv:invalid! "Unsupported --kind for ingest"
                              (axv:ax-map-of "kind" (axv:make-ax-str kind)))))))
      (when ledger-path
        (let ((handle (axstore:open! ledger-path :create t :migrate t)))
          (unwind-protect
               (let* ((now (axproc:now-epoch-ms))
                      (eid (axv:ax-map-get-kw event "id"))
                      (payload (axv:ax-map-get-kw event "payload"))
                      (prod-ax (axv:ax-map-get-kw payload "producer"))
                      (obs-time (or obs-at now))
                      (env (axled:record-ingested-event
                            (ledger-head-envelope handle)
                            (axv:ax-map-of
                             "ingested-event" event
                             "event/id" eid
                             "stream/id" (axv:make-ax-str "ingest")
                             "dedup/key" eid
                             "producer" prod-ax
                             "observed/time" (axv:make-ax-int obs-time)
                             "ingested/time" (axv:make-ax-int now)))))
                 (axstore:append! handle env))
            (ignore-errors (axstore:close! handle)))))
      (values 0 event))))

(defun cmd-agent-gate (operands)
  (multiple-value-bind (opts multis ok-p)
      (parse-multi-flag-pairs operands
                              '("--input" "--protocol" "--max-items"
                                "--z3" "--require-z3-version" "--timeout-ms" "--max-steps")
                              :multi-flags '("--blob"))
    (unless (and ok-p (gethash "--input" opts))
      (return-from cmd-agent-gate (usage-0009)))
    (let* ((input-path (gethash "--input" opts))
           (proto-s (or (gethash "--protocol" opts) "generic"))
           (proto-kw (cond
                       ((string= proto-s "generic") :generic)
                       ((string= proto-s "claude-stop-hook") :claude-stop-hook)
                       (t (axv:invalid! "Unsupported --protocol for agent-gate"
                                        (axv:ax-map-of "protocol" (axv:make-ax-str proto-s))))))
           (max-s (gethash "--max-items" opts))
           (max-items (if max-s
                          (parse-pos-int-flag! max-s "--max-items")
                          20))
           (z3-path (gethash "--z3" opts))
           (req-ver (gethash "--require-z3-version" opts))
           (tmo (when (gethash "--timeout-ms" opts)
                  (parse-pos-int-flag! (gethash "--timeout-ms" opts) "--timeout-ms")))
           (max-steps (when (gethash "--max-steps" opts)
                        (parse-pos-int-flag! (gethash "--max-steps" opts) "--max-steps")))
           (blob-specs (gethash "--blob" multis)))
      (reject-lisp-source! input-path)
      (multiple-value-bind (inputs blob-digests) (load-blobs! blob-specs)
        (let* ((val (load-scenario-or-harness! input-path :inputs inputs :max-steps max-steps))
               (solve-fn (when (and (axh:is-v2-harness-p val) z3-path)
                           (axh:validate-harness! (axh:bind-auto-digests val))
                           (build-cli-solve-fn! z3-path req-ver tmo))))
          (axh:project-agent-gate val
                                  :protocol proto-kw
                                  :max-items max-items
                                  :redact-pred #'axexec:directive-match-p
                                  :solve-fn solve-fn
                                  :z3-version req-ver
                                  :blob-digests (when (plusp (axv:ax-count blob-digests))
                                                  blob-digests)))))))

;;; ------------------------------------------------------------------
;;; Spec 0012 Formal Proofs & Finite Relation Tables Commands

(defun coerce-formal-suite! (data)
  (unless (axv:ax-map-p data)
    (axv:invalid! "Formal proof input must be a suite or declaration map" nil))
  (cond
    ((axv:ax-map-contains-kw? data "declarations")
     (axsmt:validate-suite! data))
    ((axv:ax-map-contains-kw? data "kind")
     (let* ((decl (axsmt:validate-declaration! data))
            (did (axv:ax-map-get-kw decl "id"))
            (suite (axv:ax-map-of
                    "schema/version" (axv:make-ax-int 1)
                    "id" did
                    "declarations" (axv:ax-vec-of decl))))
       (if (axv:ax-map-contains-kw? decl "timeout-ms")
           (axsmt:validate-suite! (axv:ax-map-assoc-kw suite "timeout-ms"
                                                       (axv:ax-map-get-kw decl "timeout-ms")))
           (axsmt:validate-suite! suite))))
    (t (axv:invalid! "Formal proof input must contain :declarations or :kind" nil))))

(defun cmd-prove (operands fmt)
  (multiple-value-bind (opts multis ok-p)
      (parse-multi-flag-pairs operands
                              '("--input" "--z3" "--require-z3-version" "--timeout-ms" "--max-steps")
                              :multi-flags '("--blob"))
    (unless (and ok-p (gethash "--input" opts))
      (return-from cmd-prove (usage-0012)))
    (let* ((input-path (gethash "--input" opts))
           (z3-path (gethash "--z3" opts))
           (req-ver (gethash "--require-z3-version" opts))
           (tmo (when (gethash "--timeout-ms" opts)
                  (parse-pos-int-flag! (gethash "--timeout-ms" opts) "--timeout-ms")))
           (max-steps (when (gethash "--max-steps" opts)
                        (parse-pos-int-flag! (gethash "--max-steps" opts) "--max-steps")))
           (blob-specs (gethash "--blob" multis)))
      (reject-lisp-source! input-path)
      (multiple-value-bind (inputs blob-digests) (load-blobs! blob-specs)
        ;; Evaluate and validate suite upfront before probing Z3 so invalid inputs always exit 4.
        (let* ((raw-data (load-scenario-or-harness! input-path :inputs inputs :max-steps max-steps))
               (suite (coerce-formal-suite! raw-data))
               (solve-fn (build-cli-solve-fn! z3-path req-ver tmo))
               (rep (axsmt:evaluate-suite suite
                                          :solve-fn solve-fn
                                          :z3-version req-ver
                                          :blob-digests (when (plusp (axv:ax-count blob-digests))
                                                          blob-digests)
                                          :timeout-ms tmo
                                          :admission-p nil))
               (code (axv:ax-int-val (axv:ax-map-get-kw rep "exit-code"))))
          (if (eq fmt :markdown)
              (values code (axreview:proof-markdown suite rep) t)
              (values code rep)))))))

(defun cmd-check-relation (operands)
  (let ((opts (parse-flag-pairs operands '("--model" "--rows"))))
    (unless (and opts (gethash "--model" opts) (gethash "--rows" opts))
      (return-from cmd-check-relation (usage-0012)))
    (let ((model-path (gethash "--model" opts))
          (rows-path (gethash "--rows" opts)))
      (reject-lisp-source! model-path)
      (reject-lisp-source! rows-path)
      (let* ((model (load-scenario-or-harness! model-path))
             (rows (read-input rows-path
                               :io-error-kind :operational
                               :io-error-msg "Cannot read relation rows file"))
             (rep (axrel:check model rows))
             (res (axv:ax-map-get-kw rep "result"))
             (code (cond
                     ((axv:kw-is res nil "allow") 0)
                     ((axv:kw-is res nil "deny") 2)
                     (t 3))))
        (values code rep)))))

;;; ------------------------------------------------------------------
;;; Top-Level Dispatcher & Standalone Binary Entrypoint

(defun format-error-output (kind msg details)
  (let* ((kname (string-downcase (symbol-name (or kind :operational))))
         (base (axv:ax-map-of
                "error" (axv:kw kname)
                "message" (axv:make-ax-str (or msg "Error")))))
    (if (axv:ax-map-p details)
        (axv:ax-map-assoc-kw base "details" details)
        (axv:ax-map-assoc-kw base "details" (axv:ax-map-of)))))

(defun dispatch-command (args)
  (multiple-value-bind (fmt clean-args fmt-ok) (extract-format-flag args)
    (unless fmt-ok
      (multiple-value-bind (ex out) (usage)
        (return-from dispatch-command (values ex out :edn nil))))
    (handler-case
        (let ((command (first clean-args))
              (operands (rest clean-args)))
          (when (and (eq fmt :markdown)
                     (not (member command '("evaluate" "prove" "review") :test #'equal)))
            (axv:invalid! "Markdown is available for evaluate, prove, and review" nil))
          (when (and (eq fmt :html)
                     (not (member command '("evaluate" "review") :test #'equal)))
            (axv:invalid! "HTML is available for evaluate and review" nil))
          (multiple-value-bind (ex out raw?)
              (cond
                ((string= command "validate") (cmd-validate operands))
                ((string= command "evaluate") (cmd-evaluate operands fmt))
                ((string= command "review") (cmd-review operands fmt))
                ((string= command "status") (cmd-report :status operands))
                ((string= command "next") (cmd-report :next operands))
                ((string= command "explain") (cmd-report :explain operands))
                ((string= command "replay") (cmd-replay operands))
                ((string= command "export-bundle") (cmd-export-bundle operands))
                ((string= command "observe-git") (cmd-observe-git operands))
                ((string= command "digest") (cmd-digest operands))
                ((string= command "run") (cmd-run operands))
                ((string= command "observe-github") (cmd-observe-github operands))
                ((string= command "check-pr") (cmd-check-pr operands))
                ((string= command "gate") (cmd-gate operands))
                ((string= command "publish-check") (cmd-publish-check operands))
                ((string= command "policy-approve") (cmd-policy-approve operands))
                ((string= command "run-task") (cmd-run-task operands))
                ((string= command "macroexpand") (cmd-macroexpand operands))
                ((string= command "query") (cmd-query operands))
                ((string= command "lower-v1") (cmd-lower-v1 operands))
                ((string= command "scaffold") (cmd-scaffold operands fmt))
                ((string= command "lang-spec") (cmd-lang-spec operands))
                ((string= command "ingest") (cmd-ingest operands))
                ((string= command "agent-gate") (cmd-agent-gate operands))
                ((string= command "prove") (cmd-prove operands fmt))
                ((string= command "check-relation") (cmd-check-relation operands))
                (t (usage)))
            (values ex out fmt raw?)))
      (axv:axiom-error (e)
        (let* ((ek (axv:axiom-error-kind e))
               (ex (if (eq ek :invalid) 4 5)))
          (values ex (format-error-output ek (axv:axiom-error-message e) (axv:axiom-error-details e)) fmt nil)))
      (error (e)
        (values 5 (format-error-output :operational (princ-to-string e) nil) fmt nil)))))

(defun run-args (args &key (output-stream *standard-output*))
  (multiple-value-bind (exit-code out fmt raw?) (dispatch-command args)
    (let ((rendered (cond
                      ((and raw? (stringp out)) out)
                      ((eq fmt :html) (axreview:diagnostic-html out))
                      ((eq fmt :markdown) (axreview:diagnostic-markdown out))
                      ((eq fmt :json) (axc:json-str out))
                      (t (axc:edn-str out)))))
      (write-string rendered output-stream)
      (unless (and (plusp (length rendered))
                   (char= (char rendered (1- (length rendered))) #\Newline))
        (terpri output-stream))
      (finish-output output-stream)
      (values exit-code out))))

(defun toplevel ()
  (setf *read-eval* nil)
  (sb-ext:disable-debugger)
  (let ((exit-code 5))
    (handler-case
        (with-simple-restart (abort "Exit Axiom CLI")
          (setf exit-code (nth-value 0 (run-args (cdr sb-ext:*posix-argv*)))))
      (error (e)
        (format *error-output* "Fatal CLI error: ~A~%" e)
        (setf exit-code 5)))
    (sb-ext:exit :code exit-code :abort t)))
