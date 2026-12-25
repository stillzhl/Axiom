;;;; Tests for Spec 0012 explicit bounded Z3 subprocess adapter (axiom.adapters.z3).

(in-package #:axiom.test)

(defun z3-lines (&rest lines)
  (with-output-to-string (out)
    (dolist (line lines)
      (write-string line out)
      (terpri out))))

(defun z3-write-exec-script (dir name body)
  (let ((path (format nil "~A/~A" (string-right-trim "/" dir) name)))
    (axfs:write-file-utf8 path body)
    (sb-posix:chmod path #o755)
    path))

(defun z3-write-plain-file (dir name body &optional (mode #o644))
  (let ((path (format nil "~A/~A" (string-right-trim "/" dir) name)))
    (axfs:write-file-utf8 path body)
    (sb-posix:chmod path mode)
    path))

(defmacro with-env-var ((name value) &body body)
  (let ((old (gensym "OLD"))
        (had (gensym "HAD")))
    `(let* ((,old (sb-ext:posix-getenv ,name))
            (,had (not (null ,old))))
       (unwind-protect
            (progn
              (if ,value
                  (sb-posix:setenv ,name ,value 1)
                  (sb-posix:unsetenv ,name))
              ,@body)
         (if ,had
             (sb-posix:setenv ,name ,old 1)
             (sb-posix:unsetenv ,name))))))

(defun z3-dir-empty-p (dir)
  (null (axfs:list-files-recursive dir :include-dirs t :include-symlinks t)))

(defun z3-count-lines (path)
  (if (axfs:regular-file-p path)
      (length (remove-if #'axv:str-blank-p
                         (axv:str-split (axr:decode-strict-utf8! (axfs:read-file-octets path))
                                        #\Newline)))
      0))

(defun z3-find-live-binary ()
  (let ((env-bin (uiop:getenv "AXIOM_Z3_BIN")))
    (cond
      ((and env-bin (not (axv:str-blank-p env-bin)))
       (axadz3:resolve-z3-binary env-bin))
      (t
       (handler-case (axadz3:resolve-z3-binary)
         (axv:axiom-error () nil))))))

(defmacro with-axsmt-stubs-if-needed (&body body)
  "Install contract-matching axsmt stubs ONLY when axiom.smt is not loaded yet."
  (let ((syms (gensym "SYMS"))
        (saved (gensym "SAVED")))
    `(if (fboundp 'axsmt:parse-solver-status)
         (progn ,@body)
         (let* ((,syms '(axsmt:parse-solver-status
                         axsmt:parse-model
                         axsmt:parse-reason-unknown
                         axsmt:emit-followup-script))
                (,saved (mapcar (lambda (sym)
                                  (cons sym (when (fboundp sym) (fdefinition sym))))
                                ,syms)))
           (unwind-protect
                (progn
                  (setf (fdefinition 'axsmt:parse-solver-status)
                        (lambda (text)
                          (let ((trimmed (axv:str-trim (or text ""))))
                            (cond
                              ((member trimmed '("sat" "unsat" "unknown") :test #'string=)
                               (axv:ax-map-of "ok" axv:+true+
                                              "status" (axv:kw trimmed)
                                              "reason" axv:+nil+
                                              "raw-status" (axv:make-ax-str trimmed)
                                              "error" axv:+nil+))
                              (t
                               (axv:ax-map-of "ok" axv:+false+
                                              "status" (axv:kw "operational")
                                              "reason" (axv:kw "malformed-solver-output")
                                              "raw-status" (axv:make-ax-str trimmed)
                                              "error" (axv:make-ax-str "stub: malformed status")))))))
                  (setf (fdefinition 'axsmt:parse-model)
                        (lambda (text &optional sym-map)
                          (declare (ignore sym-map))
                          (cond
                            ((or (search "lambda" text :test #'char-equal)
                                 (search "as-array" text :test #'char-equal)
                                 (search "(error" text :test #'char-equal))
                             (axv:ax-map-of "ok" axv:+false+
                                            "status" (axv:kw "operational")
                                            "reason" (axv:kw "malformed-model")
                                            "model" axv:+nil+
                                            "error" (axv:make-ax-str "stub: unsupported model form")))
                            ((search "define-fun x () Int" text :test #'char=)
                             (axv:ax-map-of "ok" axv:+true+
                                            "status" (axv:kw "ok")
                                            "reason" axv:+nil+
                                            "model" (axv:ax-map-of (axv:make-ax-str "x") (axv:make-ax-int 3))
                                            "error" axv:+nil+))
                            (t
                             (axv:ax-map-of "ok" axv:+true+
                                            "status" (axv:kw "ok")
                                            "reason" axv:+nil+
                                            "model" (axv:ax-map-of)
                                            "error" axv:+nil+)))))
                  (setf (fdefinition 'axsmt:parse-reason-unknown)
                        (lambda (text)
                          (let ((low (axv:str-lower (or text ""))))
                            (cond
                              ((search "(error" low :test #'char=)
                               (axv:ax-map-of "ok" axv:+false+
                                              "reason" axv:+nil+
                                              "timeout?" axv:+false+
                                              "error" (axv:make-ax-str "stub: error in reason-unknown")))
                              ((search "timeout" low :test #'char=)
                               (axv:ax-map-of "ok" axv:+true+
                                              "reason" (axv:make-ax-str "timeout")
                                              "timeout?" axv:+true+
                                              "error" axv:+nil+))
                              ((search "canceled" low :test #'char=)
                               (axv:ax-map-of "ok" axv:+true+
                                              "reason" (axv:make-ax-str "canceled")
                                              "timeout?" axv:+true+
                                              "error" axv:+nil+))
                              (t
                               (axv:ax-map-of "ok" axv:+true+
                                              "reason" (axv:make-ax-str "incomplete")
                                              "timeout?" axv:+false+
                                              "error" axv:+nil+))))))
                  (setf (fdefinition 'axsmt:emit-followup-script)
                        (lambda (script kind)
                          (let* ((trimmed (string-right-trim '(#\Space #\Tab #\Newline #\Return) script))
                                 (exit-pos (search "(exit)" trimmed :from-end t))
                                 (body (if exit-pos (subseq trimmed 0 exit-pos) trimmed)))
                            (ecase kind
                              (:model
                               (format nil "(set-option :produce-models true)~%~A~%(get-model)~%(exit)~%" body))
                              (:reason-unknown
                               (format nil "~A~%(get-info :reason-unknown)~%(exit)~%" body))))))
                  ,@body)
             (dolist (pair ,saved)
               (if (cdr pair)
                   (setf (fdefinition (car pair)) (cdr pair))
                   (fmakunbound (car pair)))))))))

(deftest spec0012-z3-resolve-explicit-and-errors ()
  (with-temp-dir (td "axiom-z3-resolve-")
    (let ((missing (format nil "~A/does-not-exist" td))
          (non-exec (z3-write-plain-file td "plain-z3" (z3-lines "#!/bin/sh" "exit 0") #o644))
          (exec (z3-write-exec-script td "real-z3" (z3-lines "#!/bin/sh" "exit 0")))
          (link (format nil "~A/sym-z3" td)))
      (sb-posix:symlink exec link)
      (assert-axiom-error (:operational :reason "missing-solver")
        (axadz3:resolve-z3-binary missing))
      (assert-axiom-error (:operational :reason "missing-solver")
        (axadz3:resolve-z3-binary non-exec))
      (assert-axiom-error (:operational :reason "missing-solver")
        (axadz3:resolve-z3-binary td))
      (assert-axiom-error (:operational :reason "missing-solver")
        (axadz3:resolve-z3-binary "   "))
      (assert-equal exec (axadz3:resolve-z3-binary exec))
      (assert-equal link (axadz3:resolve-z3-binary link)))))

(deftest spec0012-z3-resolve-from-path ()
  (with-temp-dir (td1 "axiom-z3-path1-")
    (with-temp-dir (td2 "axiom-z3-path2-")
      (with-env-var ("PATH" td1)
        (assert-axiom-error (:operational :reason "missing-solver")
          (axadz3:resolve-z3-binary)))
      (let ((bin (z3-write-exec-script
                  td2 "z3"
                  (z3-lines "#!/bin/sh" "echo 'Z3 version 4.99.0 - 64 bit'"))))
        (with-env-var ("PATH" (format nil "~A:~A" td1 td2))
          (assert-equal bin (axadz3:resolve-z3-binary)))))))

(deftest spec0012-z3-probe-and-require-version ()
  (with-temp-dir (td "axiom-z3-ver-")
    (let ((ok-bin (z3-write-exec-script
                   td "z3-ok"
                   (z3-lines "#!/bin/sh" "printf 'Z3 version 4.99.1 - 64 bit\\n'")))
          (bad-banner (z3-write-exec-script
                       td "z3-bad-banner"
                       (z3-lines "#!/bin/sh" "printf 'solver 4.99.1\\n'")))
          (four-part (z3-write-exec-script
                      td "z3-four-part"
                      (z3-lines "#!/bin/sh" "printf 'Z3 version 4.99.1.2 - 64 bit\\n'")))
          (nonzero (z3-write-exec-script
                    td "z3-nonzero"
                    (z3-lines "#!/bin/sh" "printf 'boom\\n' >&2" "exit 2")))
          (bad-utf8 (z3-write-exec-script
                     td "z3-bad-utf8"
                     (z3-lines "#!/bin/sh" "printf 'Z3 version 4.13.3 \\377\\376\\n'")))
          (slow (z3-write-exec-script
                 td "z3-slow"
                 (z3-lines "#!/bin/sh" "sleep 5")))
          (loud (z3-write-exec-script
                 td "z3-loud"
                 (z3-lines "#!/bin/sh"
                           "i=0"
                           "while [ $i -lt 7000 ]; do printf '0123456789'; i=$((i+1)); done"))))
      (assert-equal "4.99.1" (axadz3:probe-z3-version ok-bin))
      (assert-equal "4.99.1" (axadz3:require-z3-version! ok-bin "4.99.1"))
      (assert-axiom-error (:operational :reason "version-mismatch")
        (axadz3:require-z3-version! ok-bin "4.99.2"))
      (assert-axiom-error (:operational :reason "version-mismatch")
        (axadz3:require-z3-version! ok-bin "4.99"))
      (assert-axiom-error (:operational :reason "unparseable-version")
        (axadz3:probe-z3-version bad-banner))
      (assert-axiom-error (:operational :reason "unparseable-version")
        (axadz3:probe-z3-version four-part))
      (assert-axiom-error (:operational :reason "probe-failed")
        (axadz3:probe-z3-version nonzero))
      (assert-axiom-error (:operational :reason "unparseable-version")
        (axadz3:probe-z3-version bad-utf8))
      (assert-axiom-error (:operational :reason "process-timeout")
        (axadz3:probe-z3-version slow :timeout-ms 150))
      (assert-axiom-error (:operational :reason "output-cap")
        (axadz3:probe-z3-version loud :timeout-ms 2000)))))

(deftest spec0012-z3-run-smt-script-bounds-and-cleanup ()
  (with-temp-dir (td "axiom-z3-run-")
    (with-temp-dir (tmp-root "axiom-z3-tmp-")
      (let ((ok-bin (z3-write-exec-script
                     td "z3-ok"
                     (z3-lines "#!/bin/sh"
                               "printf 'unsat\\n'"
                               "printf 'warn\\n' >&2"
                               "exit 0")))
            (exit3 (z3-write-exec-script
                    td "z3-exit3"
                    (z3-lines "#!/bin/sh"
                              "printf 'err-out\\n' >&2"
                              "exit 3")))
            (sleeper (z3-write-exec-script
                      td "z3-sleep"
                      (z3-lines "#!/bin/sh" "sleep 5")))
            (big-out (z3-write-exec-script
                      td "z3-bigout"
                      (z3-lines "#!/bin/sh"
                                "i=0"
                                "while [ $i -lt 200 ]; do printf 'abcdefghij'; i=$((i+1)); done")))
            (big-err (z3-write-exec-script
                      td "z3-bigerr"
                      (z3-lines "#!/bin/sh"
                                "i=0"
                                "while [ $i -lt 200 ]; do printf 'abcdefghij' >&2; i=$((i+1)); done")))
            (utf8-cap (z3-write-exec-script
                       td "z3-utf8cap"
                       (z3-lines "#!/bin/sh"
                                 "i=0"
                                 "while [ $i -lt 200 ]; do printf '\\303\\251'; i=$((i+1)); done")))
            (bad-utf8 (z3-write-exec-script
                       td "z3-badutf8"
                       (z3-lines "#!/bin/sh" "printf '\\377\\376\\n'")))
            (pwn-path (format nil "~A/should-not-exist" td)))
        (with-env-var ("TMPDIR" tmp-root)
          ;; Happy path + no shell interpolation + cleanup
          (let ((res (axadz3:run-smt-script
                      ok-bin
                      (z3-lines (format nil "; $(touch ~A)" pwn-path) "(check-sat)" "(exit)"))))
            (assert-ax-equal (k "ok") (axv:ax-map-get-kw res "status"))
            (assert-ax-equal (i 0) (axv:ax-map-get-kw res "exit"))
            (assert-substr "unsat" (axv:ax-str-val (axv:ax-map-get-kw res "stdout")))
            (assert-substr "warn" (axv:ax-str-val (axv:ax-map-get-kw res "stderr")))
            (assert-false (axfs:file-exists-nofollow-p pwn-path))
            (assert-true (z3-dir-empty-p tmp-root)))
          ;; Non-zero exit preserved + cleanup
          (let ((res (axadz3:run-smt-script exit3 (z3-lines "(check-sat)" "(exit)"))))
            (assert-ax-equal (k "ok") (axv:ax-map-get-kw res "status"))
            (assert-ax-equal (i 3) (axv:ax-map-get-kw res "exit"))
            (assert-true (z3-dir-empty-p tmp-root)))
          ;; Timeout + cleanup
          (let ((res (axadz3:run-smt-script sleeper (z3-lines "(check-sat)" "(exit)")
                                            :timeout-ms 120 :grace-ms 50)))
            (assert-ax-equal (k "process-timeout") (axv:ax-map-get-kw res "status"))
            (assert-ax-equal (k "timeout-seconds") (axv:ax-map-get-kw res "bound-exceeded"))
            (assert-true (z3-dir-empty-p tmp-root)))
          ;; Stdout & stderr caps + cleanup
          (let ((res (axadz3:run-smt-script big-out (z3-lines "(check-sat)" "(exit)")
                                            :stdout-cap-bytes 128)))
            (assert-ax-equal (k "output-cap") (axv:ax-map-get-kw res "status"))
            (assert-ax-equal (k "stdout-cap-bytes") (axv:ax-map-get-kw res "bound-exceeded"))
            (assert-true (z3-dir-empty-p tmp-root)))
          (let ((res (axadz3:run-smt-script big-err (z3-lines "(check-sat)" "(exit)")
                                            :stderr-cap-bytes 128)))
            (assert-ax-equal (k "output-cap") (axv:ax-map-get-kw res "status"))
            (assert-ax-equal (k "stderr-cap-bytes") (axv:ax-map-get-kw res "bound-exceeded"))
            (assert-true (z3-dir-empty-p tmp-root)))
          ;; Mid-codepoint UTF-8 truncation under stdout cap
          (let ((res (axadz3:run-smt-script utf8-cap (z3-lines "(check-sat)" "(exit)")
                                            :stdout-cap-bytes 129)))
            (assert-ax-equal (k "output-cap") (axv:ax-map-get-kw res "status"))
            (assert-true (axv:ax-str-p (axv:ax-map-get-kw res "stdout")))
            (assert-true (z3-dir-empty-p tmp-root)))
          ;; Invalid UTF-8 without cap fails closed as :error
          (let ((res (axadz3:run-smt-script bad-utf8 (z3-lines "(check-sat)" "(exit)"))))
            (assert-ax-equal (k "error") (axv:ax-map-get-kw res "status"))
            (assert-true (z3-dir-empty-p tmp-root)))
          ;; Spawn error + cleanup
          (let ((res (axadz3:run-smt-script (format nil "~A/missing" td)
                                            (z3-lines "(check-sat)" "(exit)"))))
            (assert-ax-equal (k "spawn-error") (axv:ax-map-get-kw res "status"))
            (assert-true (z3-dir-empty-p tmp-root))))))))

(deftest spec0012-z3-solve-fn-two-step-protocol ()
  (with-axsmt-stubs-if-needed
    (with-temp-dir (td "axiom-z3-solvefn-")
      (let* ((log (format nil "~A/invocations.log" td))
             (script-path (z3-write-exec-script
                           td "fake-z3"
                           (z3-lines
                            "#!/bin/sh"
                            "if [ \"$1\" = \"--version\" ]; then"
                            "  printf 'Z3 version 4.99.3 - 64 bit\\n'"
                            "  exit 0"
                            "fi"
                            "FILE=\"$2\""
                            (format nil "echo \"$FILE\" >> \"~A\"" log)
                            "MODE=\"${FAKE_Z3_MODE:-unsat}\""
                            "case \"$MODE\" in"
                            "  unsat)"
                            "    printf 'unsat\\n'"
                            "    ;;"
                            "  sat-model)"
                            "    if grep -q '(get-model)' \"$FILE\"; then"
                            "      if ! grep -q ':produce-models true' \"$FILE\"; then"
                            "        printf '(error \"missing produce-models\")\\n'"
                            "        exit 0"
                            "      fi"
                            "      printf 'sat\\n(model (define-fun x () Int 3))\\n'"
                            "    else"
                            "      printf 'sat\\n'"
                            "    fi"
                            "    ;;"
                            "  sat-nondet)"
                            "    if grep -q '(get-model)' \"$FILE\"; then"
                            "      printf 'unsat\\n'"
                            "    else"
                            "      printf 'sat\\n'"
                            "    fi"
                            "    ;;"
                            "  sat-empty-model)"
                            "    printf 'sat\\n'"
                            "    ;;"
                            "  sat-lambda)"
                            "    if grep -q '(get-model)' \"$FILE\"; then"
                            "      printf 'sat\\n(model (define-fun f () Int (lambda ((x Int)) x)))\\n'"
                            "    else"
                            "      printf 'sat\\n'"
                            "    fi"
                            "    ;;"
                            "  sat-followup-err)"
                            "    if grep -q '(get-model)' \"$FILE\"; then"
                            "      printf '(error \"followup failed\")\\n'"
                            "    else"
                            "      printf 'sat\\n'"
                            "    fi"
                            "    ;;"
                            "  unknown-incomplete)"
                            "    if grep -q ':reason-unknown' \"$FILE\"; then"
                            "      printf 'unknown\\n(:reason-unknown \"incomplete\")\\n'"
                            "    else"
                            "      printf 'unknown\\n'"
                            "    fi"
                            "    ;;"
                            "  unknown-timeout)"
                            "    if grep -q ':reason-unknown' \"$FILE\"; then"
                            "      printf 'unknown\\n(:reason-unknown \"timeout\")\\n'"
                            "    else"
                            "      printf 'unknown\\n'"
                            "    fi"
                            "    ;;"
                            "  unknown-nondet)"
                            "    if grep -q ':reason-unknown' \"$FILE\"; then"
                            "      printf 'sat\\n'"
                            "    else"
                            "      printf 'unknown\\n'"
                            "    fi"
                            "    ;;"
                            "  exit-nonzero-with-sat)"
                            "    printf 'sat\\n'"
                            "    exit 1"
                            "    ;;"
                            "  syntax-err-exit0)"
                            "    printf '(error \"bad command\")\\n'"
                            "    ;;"
                            "  sleep)"
                            "    sleep 5"
                            "    ;;"
                            "  cap)"
                            "    i=0"
                            "    while [ $i -lt 300 ]; do printf '0123456789'; i=$((i+1)); done"
                            "    ;;"
                            "esac")))
             (base-q (m "phase" (k "negated-conclusion")
                        "expected" (k "unsat")
                        "script" (s (z3-lines "(declare-const x Int)"
                                              "(assert (= x 3))"
                                              "(check-sat)"
                                              "(exit)"))
                        "script-digest" (s (digest-repeat #\a))
                        "extract-model?" axv:+false+
                        "timeout-ms" axv:+nil+
                        "sym-map" (m (s "x") (s "x"))))
             (model-q (axv:ax-map-assoc-kw base-q "extract-model?" axv:+true+)))
        ;; Version pin mismatch fails closed immediately
        (assert-axiom-error (:operational :reason "version-mismatch")
          (axadz3:make-z3-solve-fn :z3-path script-path :require-version "4.99.9"))
        ;; Unpinned solve-fn keeps z3-version nil while recording probed-version
        (let ((unpinned (axadz3:make-z3-solve-fn :z3-path script-path :timeout-ms 1000 :grace-ms 100)))
          (with-env-var ("FAKE_Z3_MODE" "unsat")
            (let ((r (funcall unpinned base-q)))
              (assert-ax-equal (k "unsat") (axv:ax-map-get-kw r "status"))
              (assert-ax-equal axv:+nil+ (axv:ax-map-get-kw r "z3-version"))
              (assert-ax-equal (s "4.99.3") (axv:ax-map-get-kw r "probed-version"))
              (assert-equal 1 (z3-count-lines log)))))
        ;; Pinned solve-fn exercises all two-step outcomes
        (let ((pinned (axadz3:make-z3-solve-fn :z3-path script-path
                                               :require-version "4.99.3"
                                               :timeout-ms 500 :grace-ms 100
                                               :stdout-cap-bytes 512)))
          (ignore-errors (sb-posix:unlink log))
          (with-env-var ("FAKE_Z3_MODE" "sat-model")
            (let ((r-nomodel (funcall pinned base-q)))
              (assert-ax-equal (k "sat") (axv:ax-map-get-kw r-nomodel "status"))
              (assert-ax-equal (s "4.99.3") (axv:ax-map-get-kw r-nomodel "z3-version"))
              (assert-equal 1 (z3-count-lines log)))
            (ignore-errors (sb-posix:unlink log))
            (let ((r-model (funcall pinned model-q)))
              (assert-ax-equal (k "sat") (axv:ax-map-get-kw r-model "status"))
              (assert-ax-equal (s "sat") (axv:ax-map-get-kw r-model "followup-status"))
              (assert-true (axv:ax-map-p (axv:ax-map-get-kw r-model "model")))
              (assert-substr "define-fun x" (axv:ax-str-val (axv:ax-map-get-kw r-model "model-raw")))
              (assert-equal 2 (z3-count-lines log))))
          (with-env-var ("FAKE_Z3_MODE" "sat-nondet")
            (let ((r (funcall pinned model-q)))
              (assert-ax-equal (k "nondeterministic-solver") (axv:ax-map-get-kw r "status"))
              (assert-ax-equal (s "unsat") (axv:ax-map-get-kw r "followup-status"))))
          (with-env-var ("FAKE_Z3_MODE" "sat-empty-model")
            (assert-ax-equal (k "malformed")
                             (axv:ax-map-get-kw (funcall pinned model-q) "status")))
          (with-env-var ("FAKE_Z3_MODE" "sat-lambda")
            (assert-ax-equal (k "malformed")
                             (axv:ax-map-get-kw (funcall pinned model-q) "status")))
          (with-env-var ("FAKE_Z3_MODE" "sat-followup-err")
            (assert-ax-equal (k "malformed")
                             (axv:ax-map-get-kw (funcall pinned model-q) "status")))
          (with-env-var ("FAKE_Z3_MODE" "unknown-incomplete")
            (let ((r (funcall pinned base-q)))
              (assert-ax-equal (k "unknown") (axv:ax-map-get-kw r "status"))
              (assert-ax-equal (s "incomplete") (axv:ax-map-get-kw r "reason-unknown"))))
          (with-env-var ("FAKE_Z3_MODE" "unknown-timeout")
            (let ((r (funcall pinned base-q)))
              (assert-ax-equal (k "solver-timeout") (axv:ax-map-get-kw r "status"))
              (assert-ax-equal (s "timeout") (axv:ax-map-get-kw r "reason-unknown"))))
          (with-env-var ("FAKE_Z3_MODE" "unknown-nondet")
            (let ((r (funcall pinned base-q)))
              (assert-ax-equal (k "nondeterministic-solver") (axv:ax-map-get-kw r "status"))
              (assert-ax-equal (s "sat") (axv:ax-map-get-kw r "followup-status"))))
          (with-env-var ("FAKE_Z3_MODE" "exit-nonzero-with-sat")
            (assert-ax-equal (k "error")
                             (axv:ax-map-get-kw (funcall pinned base-q) "status")))
          (with-env-var ("FAKE_Z3_MODE" "syntax-err-exit0")
            (assert-ax-equal (k "malformed")
                             (axv:ax-map-get-kw (funcall pinned base-q) "status")))
          (with-env-var ("FAKE_Z3_MODE" "sleep")
            (assert-ax-equal (k "process-timeout")
                             (axv:ax-map-get-kw (funcall pinned base-q) "status")))
          (with-env-var ("FAKE_Z3_MODE" "cap")
            (assert-ax-equal (k "output-cap")
                             (axv:ax-map-get-kw (funcall pinned base-q) "status"))))))))

(deftest spec0012-z3-live-binary-smoke ()
  (let ((bin (z3-find-live-binary)))
    (if (null bin)
        (format t "SKIP spec0012-z3-live-binary-smoke (no AXIOM_Z3_BIN or PATH z3)~%")
        (with-axsmt-stubs-if-needed
          (let* ((ver (axadz3:probe-z3-version bin))
                 (solve-fn (axadz3:make-z3-solve-fn :z3-path bin
                                                    :require-version ver
                                                    :timeout-ms 5000
                                                    :grace-ms 1000))
                 (unsat-q (m "phase" (k "negated-conclusion")
                             "expected" (k "unsat")
                             "script" (s (z3-lines "(declare-const x Int)"
                                                   "(assert (and (= x 1) (= x 2)))"
                                                   "(check-sat)"
                                                   "(exit)"))
                             "script-digest" (s (digest-repeat #\b))
                             "extract-model?" axv:+false+
                             "timeout-ms" (i 2000)
                             "sym-map" (m (s "x") (s "x"))))
                 (sat-q (m "phase" (k "witness")
                           "expected" (k "sat")
                           "script" (s (z3-lines "(declare-const x Int)"
                                                 "(assert (= x 3))"
                                                 "(check-sat)"
                                                 "(exit)"))
                           "script-digest" (s (digest-repeat #\c))
                           "extract-model?" axv:+true+
                           "timeout-ms" (i 2000)
                           "sym-map" (m (s "x") (s "x"))))
                 (timeout-q (m "phase" (k "negated-conclusion")
                               "expected" (k "unsat")
                               "script" (s (z3-lines "(set-option :timeout 50)"
                                                     "(declare-fun f (Int) Int)"
                                                     "(assert (forall ((x Int)) (exists ((y Int)) (and (> y x) (> (f y) (f x))))))"
                                                     "(check-sat)"
                                                     "(exit)"))
                               "script-digest" (s (digest-repeat #\d))
                               "extract-model?" axv:+false+
                               "timeout-ms" (i 2000)
                               "sym-map" (m))))
            (assert-equal ver (axadz3:require-z3-version! bin ver))
            (assert-ax-equal (k "unsat") (axv:ax-map-get-kw (funcall solve-fn unsat-q) "status"))
            (let ((sat-r (funcall solve-fn sat-q)))
              (assert-ax-equal (k "sat") (axv:ax-map-get-kw sat-r "status"))
              (assert-ax-equal (s ver) (axv:ax-map-get-kw sat-r "z3-version"))
              (assert-ax-equal (i 3) (axv:ax-map-get-str (axv:ax-map-get-kw sat-r "model") "x"))
              (assert-substr "define-fun x" (axv:ax-str-val (axv:ax-map-get-kw sat-r "model-raw"))))
            (let ((to-r (funcall solve-fn timeout-q)))
              (assert-ax-equal (k "solver-timeout") (axv:ax-map-get-kw to-r "status"))))))))

(deftest spec0012-z3-static-checks ()
  (let* ((src (read-file-utf8 "src/adapters/z3.lisp"))
         (low (axv:str-lower src))
         (forbidden (list (concatenate 'string "home" "kv")
                          (concatenate 'string "open" "raft")
                          (concatenate 'string "tel" "lus")
                          (concatenate 'string "bod" "ega")
                          "uiop:run-program"
                          ":shell"
                          "/usr/bin/z3"
                          "/opt/"
                          (concatenate 'string "/tm" "p/"))))
    (dolist (tok forbidden)
      (assert-false (search tok low :test #'char=)
                    (format nil "Forbidden token ~S found in src/adapters/z3.lisp" tok)))
    (assert-substr "axproc:run-bounded-program" src)
    (assert-substr "unwind-protect" src)))
