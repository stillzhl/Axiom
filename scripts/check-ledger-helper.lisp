;;;; Ledger seed and verification helper for scripts/check (pure Common Lisp / SBCL).
;;;; Replaces legacy inline Clojure seeding snippets for Spec 0002, 0003, 0004, and 0005 gates.

(require :asdf)
(require :sb-posix)

(let* ((root-env (sb-ext:posix-getenv "AXIOM_ROOT"))
       (root-dir (uiop:ensure-directory-pathname (or root-env (truename "."))))
       (fasl-root (merge-pathnames #P".cache/cl-fasl/" root-dir)))
  (ensure-directories-exist fasl-root)
  (dolist (rel '("src/packages.lisp"
                 "src/value.lisp"
                 "src/canonical.lisp"
                 "src/reader.lisp"
                 "src/kernel-v1.lisp"
                 "src/axl.lisp"
                 "src/logic.lisp"
                 "src/relation.lisp"
                 "src/smt.lisp"
                 "src/system.lisp"
                 "src/histories.lisp"
                 "src/refinement.lisp"
                 "src/architecture.lisp"
                 "src/faults.lisp"
                 "src/harness.lisp"
                 "src/review.lisp"
                 "src/ingest.lisp"
                 "src/git.lisp"
                 "src/runner.lisp"
                 "src/github.lisp"
                 "src/policy.lisp"
                 "src/capability.lisp"
                 "src/gate.lisp"
                 "src/ledger.lisp"
                 "src/execute.lisp"
                 "src/adapters/fs.lisp"
                 "src/adapters/proc.lisp"
                 "src/adapters/z3.lisp"
                 "src/adapters/sqlite.lisp"
                 "src/adapters/store.lisp"
                 "src/adapters/git.lisp"
                 "src/adapters/runner.lisp"
                 "src/adapters/github.lisp"
                 "src/adapters/checks.lisp"
                 "src/adapters/pr.lisp"
                 "src/adapters/worktree.lisp"
                 "src/adapters/agent.lisp"
                 "src/supervisor.lisp"
                 "src/cli.lisp"))
    (let* ((src (merge-pathnames rel root-dir))
           (fasl (merge-pathnames (make-pathname :type "fasl" :defaults (pathname rel)) fasl-root)))
      (ensure-directories-exist fasl)
      (when (or (not (probe-file fasl))
                (> (file-write-date src) (file-write-date fasl)))
        (multiple-value-bind (out warn fail)
            (compile-file src :output-file fasl :verbose nil :print nil)
          (declare (ignore warn))
          (when (or fail (null out))
            (format *error-output* "Failed compiling ~A~%" rel)
            (sb-ext:exit :code 1))))
      (load fasl :verbose nil :print nil)))
  (setf (symbol-value (find-symbol "*EMBEDDED-PRELUDE-AXL*" "AXIOM.AXL"))
        (uiop:read-file-string (merge-pathnames #P"stdlib/prelude.axl" root-dir) :external-format :utf-8))
  (setf (symbol-value (find-symbol "*SYSTEM-TEMPLATE*" "AXIOM.HARNESS"))
        (uiop:read-file-string (merge-pathnames #P"examples/system-completeness/service.axl" root-dir)
                               :external-format :utf-8))
  (setf (symbol-value (find-symbol "*EMBEDDED-RUN-REGISTRY-EDN*" "AXIOM.ADAPTERS.RUNNER"))
        (uiop:read-file-string (merge-pathnames #P"resources/axiom/run-registry.edn" root-dir) :external-format :utf-8)))

(defun load-edn-file (path)
  (axr:read-strict-data (axr:decode-strict-utf8! (axfs:read-file-octets path))))

(defun cmd-seed-0002 (db)
  (let ((handle (axstore:open! db :create t :migrate t))
        (names '("allow" "missing" "stale" "failed")))
    (unwind-protect
         (let ((prev nil))
           (loop for name in names
                 for idx from 0
                 for scen = (load-edn-file (format nil "examples/synthetic-project/~A.edn" name))
                 for stored = (axstore:append!
                               handle
                               (axled:record-scenario
                                prev
                                (axv:ax-map-of
                                 "event/id" (axv:make-ax-str (format nil "evt-~D" idx))
                                 "stream/id" (axv:make-ax-str "synthetic-project")
                                 "dedup/key" (axv:make-ax-str (format nil "submit-~D" idx))
                                 "producer" (axv:make-ax-str "synthetic-runner")
                                 "observed/time" (axv:make-ax-int (* idx 100))
                                 "ingested/time" (axv:make-ax-int (+ (* idx 100) 5))
                                 "scenario" scen)))
                 do (when (= idx 1)
                      (axstore:take-snapshot! handle))
                    (setf prev stored)))
      (axstore:close! handle))
    (format t "ledger seeded~%")))

(defun cmd-seed-0003 (db repo base)
  (let ((handle (axstore:open! db :create t :migrate t)))
    (unwind-protect
         (let* ((scen (load-edn-file "examples/synthetic-project/allow.edn"))
                (s1 (axstore:append!
                     handle
                     (axled:record-scenario
                      nil
                      (axv:ax-map-of
                       "event/id" (axv:make-ax-str "evt-0003-s1")
                       "stream/id" (axv:make-ax-str "synthetic-0003")
                       "dedup/key" (axv:make-ax-str "submit-0003-s1")
                       "producer" (axv:make-ax-str "synthetic-check")
                       "observed/time" (axv:make-ax-int 1000)
                       "ingested/time" (axv:make-ax-int 1005)
                       "scenario" scen))))
                (obs (axadgit:observe!
                      (axv:ax-map-of "repo" (axv:make-ax-str repo)
                                     "base" (axv:make-ax-str base))))
                (o1 (axstore:append!
                     handle
                     (axled:record-observation
                      s1
                      (axv:ax-map-of
                       "event/id" (axv:make-ax-str "evt-0003-o1")
                       "stream/id" (axv:make-ax-str "synthetic-0003")
                       "dedup/key" (axv:make-ax-str "submit-0003-o1")
                       "producer" (axv:make-ax-str "synthetic-check")
                       "observed/time" (axv:make-ax-int 2000)
                       "ingested/time" (axv:make-ax-int 2005)
                       "observation" obs))))
                (ev (axadrun:run!
                     (axv:ax-map-of
                      "registry" axv:+nil+
                      "command/id" (axv:make-ax-str "true-probe")
                      "args" (axv:ax-map-of)
                      "candidate" (axv:ax-map-of "candidate/base" axv:+nil+
                                                 "candidate/head" axv:+nil+
                                                 "candidate/tree" axv:+nil+)
                      "run/id" (axv:make-ax-str "check-run-1")))))
           (axstore:append!
            handle
            (axled:record-evidence
             o1
             (axv:ax-map-of
              "event/id" (axv:make-ax-str "evt-0003-e1")
              "stream/id" (axv:make-ax-str "synthetic-0003")
              "dedup/key" (axv:make-ax-str "submit-0003-e1")
              "producer" (axv:make-ax-str "synthetic-check")
              "observed/time" (axv:make-ax-int 3000)
              "ingested/time" (axv:make-ax-int 3005)
              "evidence" ev)))
           (let ((head (axv:ax-str-val (axv:ax-map-get-kw (axv:ax-map-get-kw obs "subject") "git/head")))
                 (dig (axv:ax-str-val (axv:ax-map-get-kw ev "run/stdout-digest"))))
             (format t "SEED-OBS-HEAD ~A~%SEED-EV-DIGEST ~A~%ledger seeded~%" head dig)))
      (axstore:close! handle))))

(defun cmd-seed-0004 (db fixtures-path)
  (let* ((fixtures (load-edn-file fixtures-path))
         (handle (axstore:open! db :create t :migrate t)))
    (unwind-protect
         (let* ((ff (axadgh:fixture-fetch fixtures))
                (obs (axadgh:observe!
                      (axv:ax-map-of
                       "owner" (axv:make-ax-str "synth-org")
                       "repo" (axv:make-ax-str "synth-repo")
                       "pr" (axv:make-ax-int 7)
                       "env" (axv:ax-map-of)
                       "fetch-fn" (axv:ax-map-get-kw ff "fetch/fn")
                       "sleep-fn" (lambda (ms) (declare (ignore ms)) nil)
                       "clock-fn" (lambda () 1750000000000))))
                (stored (axstore:append!
                         handle
                         (axled:record-observation
                          nil
                          (axv:ax-map-of
                           "event/id" (axv:make-ax-str "evt-0004-gh-1")
                           "stream/id" (axv:make-ax-str "synthetic-0004")
                           "dedup/key" (axv:make-ax-str "submit-0004-gh-1")
                           "producer" (axv:make-ax-str "synthetic-check")
                           "observed/time" (axv:make-ax-int 1000)
                           "ingested/time" (axv:make-ax-int 1005)
                           "observation" obs))))
                (head (axv:ax-str-val (axv:ax-map-get-kw (axv:ax-map-get-kw obs "subject") "git/head")))
                (eid (axv:ax-str-val (axv:ax-map-get-kw stored "event/id"))))
           (format t "SEED-GH-HEAD ~A~%SEED-GH-EVT ~A~%ledger seeded~%" head eid))
      (axstore:close! handle))))

(defun cmd-verify-0005-pub (db)
  (let ((handle (axstore:open! db :create nil :migrate nil)))
    (unwind-protect
         (let ((rows (axstore:read-range handle 0 0)))
           (unless (and (listp rows) (first rows))
             (error "Expected at least one ledger row at seq 0"))
           (let* ((payload (axv:ax-map-get-kw (first rows) "payload"))
                  (pub (axv:ax-map-get-kw payload "decision/publication"))
                  (ev (when (axv:ax-map-p pub) (axv:ax-map-get-kw pub "publication/evaluator")))
                  (rid (when (axv:ax-map-p pub) (axv:ax-map-get-kw pub "publication/run-id"))))
             (unless (and (axv:ax-str-p ev) (string= (axv:ax-str-val ev) "synth-evaluator"))
               (error "Expected evaluator-bound publication reference for synth-evaluator, got ~S" ev))
             (unless (and rid (not (axv:ax-nil-p rid)))
               (error "Expected non-nil publication/run-id"))
             (format t "publication reference bound to synth-evaluator~%")))
      (axstore:close! handle))))

(let ((args (rest sb-ext:*posix-argv*)))
  (cond
    ((and (string= (first args) "seed-0002") (= (length args) 2))
     (cmd-seed-0002 (second args)))
    ((and (string= (first args) "seed-0003") (= (length args) 4))
     (cmd-seed-0003 (second args) (third args) (fourth args)))
    ((and (string= (first args) "seed-0004") (= (length args) 3))
     (cmd-seed-0004 (second args) (third args)))
    ((and (string= (first args) "verify-0005-pub") (= (length args) 2))
     (cmd-verify-0005-pub (second args)))
    (t
     (format *error-output* "Usage: check-ledger-helper.lisp <seed-0002|seed-0003|seed-0004|verify-0005-pub> ...~%")
     (sb-ext:exit :code 2))))
