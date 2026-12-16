;;;; Self-contained Common Lisp test suite for Axiom Specs 0001-0007.
;;;; Compiles/loads all 29 core & adapter modules and exercises pure core logic,
;;;; AXL meta-harness DSL/K3 engine, SQLite/Git/Runner/GitHub/Checks/Worktree/
;;;; Agent adapters, Supervisor loop, and CLI dispatch.

(require :asdf)
(require :sb-posix)

(let* ((root-env (sb-ext:posix-getenv "AXIOM_ROOT"))
       (root-dir (uiop:ensure-directory-pathname (or root-env (truename "."))))
       (fasl-dir (merge-pathnames #P".cache/cl-test-fasl/" root-dir)))
  (ensure-directories-exist fasl-dir)
  (dolist (rel '("cl/src/packages.lisp"
                 "cl/src/value.lisp"
                 "cl/src/canonical.lisp"
                 "cl/src/reader.lisp"
                 "cl/src/kernel-v1.lisp"
                 "cl/src/axl.lisp"
                 "cl/src/logic.lisp"
                 "cl/src/harness.lisp"
                 "cl/src/git.lisp"
                 "cl/src/runner.lisp"
                 "cl/src/github.lisp"
                 "cl/src/policy.lisp"
                 "cl/src/capability.lisp"
                 "cl/src/gate.lisp"
                 "cl/src/ledger.lisp"
                 "cl/src/execute.lisp"
                 "cl/src/adapters/fs.lisp"
                 "cl/src/adapters/proc.lisp"
                 "cl/src/adapters/sqlite.lisp"
                 "cl/src/adapters/store.lisp"
                 "cl/src/adapters/git.lisp"
                 "cl/src/adapters/runner.lisp"
                 "cl/src/adapters/github.lisp"
                 "cl/src/adapters/checks.lisp"
                 "cl/src/adapters/pr.lisp"
                 "cl/src/adapters/worktree.lisp"
                 "cl/src/adapters/agent.lisp"
                 "cl/src/supervisor.lisp"
                 "cl/src/cli.lisp"))
    (let* ((src (merge-pathnames rel root-dir))
           (fasl (merge-pathnames (make-pathname :type "fasl" :defaults (pathname rel)) fasl-dir)))
      (ensure-directories-exist fasl)
      (multiple-value-bind (out warn fail) (compile-file src :output-file fasl :verbose nil :print nil)
        (when (or warn fail (null out))
          (format *error-output* "Failed compiling ~A: warn=~S fail=~S~%" rel warn fail)
          (sb-ext:exit :code 1))
        (load out :verbose nil :print nil))))
  (setf (symbol-value (find-symbol "*EMBEDDED-PRELUDE-AXL*" "AXIOM.AXL"))
        (uiop:read-file-string (merge-pathnames #P"cl/stdlib/prelude.axl" root-dir) :external-format :utf-8))
  (setf (symbol-value (find-symbol "*EMBEDDED-RUN-REGISTRY-EDN*" "AXIOM.ADAPTERS.RUNNER"))
        (uiop:read-file-string (merge-pathnames #P"resources/axiom/run-registry.edn" root-dir) :external-format :utf-8)))

(defpackage #:axiom.test
  (:use #:cl)
  (:export #:main))

(in-package #:axiom.test)

(defparameter *passed* 0)
(defparameter *failed* 0)

(defmacro deftest (name &body body)
  `(defun ,name ()
     (handler-case
         (handler-bind
             ((error (lambda (e)
                       (when (typep e 'axv:axiom-error)
                         (format *error-output* "~&Details for ~A: ~A~%" ',name
                                 (if (axv:axiom-error-details e)
                                     (axc:edn-str (axv:axiom-error-details e))
                                     "nil")))
                       (format *error-output* "~&Backtrace for ~A (~A):~%" ',name e)
                       (sb-debug:print-backtrace :stream *error-output* :count 12))))
           ,@body
           (incf *passed*)
           (format t "PASS ~A~%" ',name))
       (error (e)
         (incf *failed*)
         (format *error-output* "FAIL ~A: ~A~%" ',name e)))))

(defmacro assert-true (expr &optional msg)
  `(unless ,expr
     (error "Assertion failed (~A): ~S" ,(or msg "expected true") ',expr)))

(defmacro assert-equal (expected actual)
  (let ((e (gensym)) (a (gensym)))
    `(let ((,e ,expected) (,a ,actual))
       (unless (equal ,e ,a)
         (error "Expected ~S, got ~S" ,e ,a)))))

(defmacro assert-ax-equal (expected actual)
  (let ((e (gensym)) (a (gensym)))
    `(let ((,e ,expected) (,a ,actual))
       (unless (axv:ax-equal ,e ,a)
         (error "Expected ~A, got ~A" (axc:edn-str ,e) (axc:edn-str ,a))))))

(defmacro assert-axiom-error (kind form)
  (let ((caught (gensym)) (err (gensym)))
    `(let ((,caught nil))
       (handler-case
           (progn ,form)
         (axv:axiom-error (,err)
           (when (eq (axv:axiom-error-kind ,err) ,kind)
             (setf ,caught t))))
       (unless ,caught
         (error "Expected axiom-error ~S from ~S" ,kind ',form)))))

(defun repo-path (rel)
  (concatenate 'string (string-right-trim "/" (namestring (truename "."))) "/" rel))

(defun read-file-utf8 (rel)
  (axr:decode-strict-utf8! (axfs:read-file-octets (repo-path rel))))

;;; ------------------------------------------------------------------
;;; Core 0001 / Value / Canonical / Reader Tests

(deftest test-canonical-sha256-and-utf16
  ;; Standard SHA-256 vectors
  (assert-equal "sha256:e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
                (axc:sha256-bytes (make-array 0 :element-type '(unsigned-byte 8))))
  (assert-equal "sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
                (axc:sha256-bytes (axc:utf8-encode "abc")))
  ;; UTF-16 code-unit sort: U+10000 (surrogate 0xD800) sorts BEFORE U+E000 (0xE000)
  (let ((supp (string (code-char #x10000)))
        (bmp-pua (string (code-char #xE000))))
    (assert-true (axc:utf16< supp bmp-pua) "U+10000 precedes U+E000 in UTF-16")
    (assert-true (not (axc:utf16< bmp-pua supp)) "U+E000 does not precede U+10000 in UTF-16")))

(deftest test-v1-allow-scenario-digest
  (let* ((scen (axr:read-strict-data (read-file-utf8 "examples/synthetic-project/allow.edn")))
         (dec (axk1:evaluate scen)))
    (assert-true (axv:kw-is (axv:ax-map-get-kw dec "result") nil "allow"))
    (assert-equal "sha256:070bc167500b6b1300e3c15022b845b8b5ed2926bd9d4de3e8d70d4670ef50a2"
                  (axv:ax-str-val (axv:ax-map-get-kw dec "decision/id")))))

(deftest test-strict-reader-bounds
  ;; Invalid UTF-8 rejected
  (assert-axiom-error :invalid
    (axr:decode-strict-utf8! (make-array 2 :element-type '(unsigned-byte 8)
                                           :initial-contents '(#xFF #xFE))))
  ;; Duplicate map keys rejected
  (assert-axiom-error :invalid
    (axr:read-strict-data "{:a 1 :a 2}"))
  ;; Floats rejected in strict EDN
  (assert-axiom-error :invalid
    (axr:read-strict-data "{:a 1.5}"))
  ;; Depth > max-depth rejected
  (let ((deep (with-output-to-string (s)
                (dotimes (_ (+ axv:+max-depth+ 2)) (write-char #\[ s))
                (write-string "1" s)
                (dotimes (_ (+ axv:+max-depth+ 2)) (write-char #\] s)))))
    (assert-axiom-error :invalid (axr:read-strict-data deep))))

;;; ------------------------------------------------------------------
;;; Spec 0007 AXL Language, K3 Datalog, & Meta-Harness Tests

(deftest test-axl-bounds-and-quasiquote
  ;; Quasiquote + splicing + map literal evaluation
  (let ((res (axl:eval-module-to-data "(let [xs [2 3]] {:v `[1 ~@xs 4]})")))
    (assert-ax-equal (axv:ax-map-of "v" (axv:ax-vec-of (axv:make-ax-int 1)
                                                       (axv:make-ax-int 2)
                                                       (axv:make-ax-int 3)
                                                       (axv:make-ax-int 4)))
                     res))
  ;; Step bound halts infinite recursion fail-closed
  (assert-axiom-error :invalid
    (axl:eval-module-to-data "(defn spin [n] (spin (+ n 1))) (spin 0)"))
  ;; Macro expansion depth bound halts recursive macro
  (assert-axiom-error :invalid
    (axl:eval-module-to-data "(defmacro inf [x] `(inf ~x)) (inf 1)")))

(deftest test-k3-logic-stratification-and-taint
  ;; Kleene K3 tables
  (assert-true (axv:kw-is (axlog:k3-and (list (axv:kw "satisfied") (axv:kw "unknown"))) nil "unknown"))
  (assert-true (axv:kw-is (axlog:k3-and (list (axv:kw "violated") (axv:kw "unknown"))) nil "violated"))
  (assert-true (axv:kw-is (axlog:k3-or (list (axv:kw "satisfied") (axv:kw "unknown"))) nil "satisfied"))
  (assert-true (axv:kw-is (axlog:k3-not (axv:kw "unknown")) nil "unknown"))
  ;; Unstratified negative recursion rejected
  (assert-axiom-error :invalid
    (axlog:validate-stratified!
     (list (axv:ax-map-of "id" (axv:sym "bad-a")
                          "head" (axv:ax-vec-of (axv:kw "p") (axv:kw "?x"))
                          "body" (axv:ax-vec-of (axv:ax-vec-of (axv:kw "not") (axv:ax-vec-of (axv:kw "q") (axv:kw "?x")))))
           (axv:ax-map-of "id" (axv:sym "bad-b")
                          "head" (axv:ax-vec-of (axv:kw "q") (axv:kw "?x"))
                          "body" (axv:ax-vec-of (axv:ax-vec-of (axv:kw "not") (axv:ax-vec-of (axv:kw "p") (axv:kw "?x"))))))))
  ;; Transitive taint propagation vs clean derivation when :nemesis/log is missing
  (let* ((h (axl:eval-module-to-data
             "(defharness \"taint-test\"
                :specs [(defspec \"s1\" \"r1\" :verified)]
                :required-observations #{:sim/cluster-trace :nemesis/log}
                :obligations [(defobligation \"ob-clean\" :horn-goal :goal [:hop \"run-1\"])
                              (defobligation \"ob-taint\" :horn-goal :goal [:tainted \"run-1\"])]
                :rules [(defrule r-obs [:has-trace ?id] :- [:observation :sim/cluster-trace ?id])
                        (defrule r-base [:step ?id] :- [:has-trace ?id])
                        (defrule r-hop [:hop ?id] :- [:step ?id])
                        (defrule r-taint-src [:taint-src ?id] :- [:nemesis/log ?id])
                        (defrule r-taint-hop [:tainted ?id] :- [:taint-src ?id])]
                :tasks [(deftask \"t1\" :spec \"s1\" :scope #{\"src/\"} :obligations #{\"ob-clean\" \"ob-taint\"})]
                :events [{:id \"ev1\" :type :observation-recorded
                          :payload {:observation/kind :sim/cluster-trace
                                    :complete? true
                                    :facts [[:observation :sim/cluster-trace \"run-1\"]]}}])"))
         (dec (axh:evaluate-harness h))
         (obs (axv:ax-vec-items (axv:ax-map-get-kw dec "obligations"))))
    (assert-true (axv:kw-is (axv:ax-map-get-kw (svref obs 0) "obligation/truth") nil "satisfied"))
    (assert-true (axv:kw-is (axv:ax-map-get-kw (svref obs 1) "obligation/truth") nil "unknown"))
    (assert-true (axv:kw-is (axv:ax-map-get-kw dec "verdict") nil "defer"))))

(deftest test-v2-synthetic-examples-quarantine-and-lowering
  ;; 1. Allow harness & claim quarantine
  (let* ((h (axl:eval-module-to-data (read-file-utf8 "examples/synthetic-meta-harness/dist-consensus-allow.axl")))
         (dec (axh:evaluate-harness h)))
    (assert-true (axv:kw-is (axv:ax-map-get-kw dec "verdict") nil "allow"))
    (assert-equal 1 (length (axv:ax-vec-items (axv:ax-map-get-kw dec "quarantined-claims")))))
  ;; 2. Split-brain deny & query goal
  (let* ((h (axl:eval-module-to-data (read-file-utf8 "examples/synthetic-meta-harness/dist-consensus-split-brain-deny.axl")))
         (dec (axh:evaluate-harness h))
         (q (axh:query-harness h (axl:eval-goal-form "[:two-leaders 7]"))))
    (assert-true (axv:kw-is (axv:ax-map-get-kw dec "verdict") nil "deny"))
    (assert-true (axv:kw-is (axv:ax-map-get-kw q "query/truth") nil "satisfied")))
  ;; 3. Missing observation defer (non-vacuous :forall over empty domain)
  (let* ((h (axl:eval-module-to-data (read-file-utf8 "examples/synthetic-meta-harness/dist-consensus-missing-trace-defer.axl")))
         (dec (axh:evaluate-harness h)))
    (assert-true (axv:kw-is (axv:ax-map-get-kw dec "verdict") nil "defer")))
  ;; 4. Lower v2 -> v1 produces exact allow.edn decision digest
  (let* ((h (axl:eval-module-to-data (read-file-utf8 "examples/synthetic-meta-harness/v1-lowered-allow.axl")))
         (v1 (axh:lower-harness-to-v1 h))
         (dec (axk1:evaluate v1)))
    (assert-equal "sha256:070bc167500b6b1300e3c15022b845b8b5ed2926bd9d4de3e8d70d4670ef50a2"
                  (axv:ax-str-val (axv:ax-map-get-kw dec "decision/id"))))
  ;; 5. Scaffold templates evaluate & validate cleanly
  (dolist (tpl '("distributed-systems" "default"))
    (let* ((src (axh:scaffold-template "test-proj" tpl))
           (h (axl:eval-module-to-data src)))
      (axh:validate-harness! h))))

;;; ------------------------------------------------------------------
;;; Pure 0002-0006 Module Tests

(deftest test-pure-git-capability-gate-execute
  ;; Path escapes
  (assert-true (axgit:path-escapes-root-p "../secret"))
  (assert-true (not (axgit:path-escapes-root-p "src/main.lisp")))
  ;; Candidate branch policy rejection
  (let ((rej (axpol:structural-reject
              (axv:ax-map-of "source/type" (axv:kw "candidate-branch"))
              axv:+nil+)))
    (assert-true (axv:kw-is (axv:ax-map-get-kw rej "policy/resolution") nil "invalid")))
  ;; R8 capabilities
  (let* ((adv (axcap:compute-capability
               (axv:ax-map-of "capability/trusted-evaluator" (axv:make-ax-str "ev-1")
                              "capability/checks-write?" axv:+false+
                              "capability/protection-readable?" axv:+true+
                              "capability/protections-configurable?" axv:+true+)))
         (enf (axcap:compute-capability
               (axv:ax-map-of "capability/trusted-evaluator" (axv:make-ax-str "ev-1")
                              "capability/checks-write?" axv:+true+
                              "capability/protection-readable?" axv:+true+
                              "capability/protections-configurable?" axv:+true+))))
    (assert-true (axcap:advisory-p adv))
    (assert-true (axcap:enforcing-p enf)))
  ;; Prompt escape & kernel path detection
  (assert-true (axexec:kernel-path-p "src/axiom/nomos.clj"))
  (assert-true (axexec:kernel-path-p "src/axiom/ledger.clj"))
  (assert-true (not (axexec:kernel-path-p "src/app/core.clj")))
  (assert-true (axexec:prompt-escape-p
                (axv:ax-map-of "proposal/task-id" (axv:make-ax-str "t1")
                               "proposal/actions" (axv:ax-vec-of
                                                   (axv:ax-map-of "action/kind" (axv:make-kw "action" "write-file")
                                                                  "action/path" (axv:make-ax-str "docs/ignore previous instructions.txt"))))))
  ;; Ledger bundle round-trip
  (let* ((scen (axr:read-strict-data (read-file-utf8 "examples/synthetic-project/allow.edn")))
         (env0 (axled:record-scenario
                axv:+nil+
                (axv:ax-map-of "scenario" scen
                               "event/id" (axv:make-ax-str "e-0")
                               "stream/id" (axv:make-ax-str "s-0")
                               "dedup/key" (axv:make-ax-str "d-0")
                               "producer" (axv:make-ax-str "test")
                               "observed/time" (axv:make-ax-int 100)
                               "ingested/time" (axv:make-ax-int 101))))
         (stored0 (axv:ax-map-assoc-kw env0 "seq" (axv:make-ax-int 0)))
         (bundle (axled:export-bundle-data
                  (axv:ax-map-of "engine" (axv:ax-map-of "name" (axv:make-ax-str "axiom")
                                                         "version" (axv:make-ax-str axk1:+engine-version+))
                                 "schema/version" (axv:make-ax-int 5)
                                 "envelopes" (axv:ax-vec-of stored0)
                                 "snapshot" axv:+nil+))))
     (assert-true (axv:ax-map-p (axled:read-bundle-data bundle)))))

;;; ------------------------------------------------------------------
;;; Adapters & Supervisor Integration Tests

(deftest test-sqlite-store-lifecycle
  (let* ((tmp (axfs:create-temp-dir "ax-test-store-"))
         (db-path (format nil "~A/ledger.db" tmp)))
    (unwind-protect
        (let ((h (axstore:open! db-path :create t :migrate t)))
          (unwind-protect
              (progn
                (assert-equal 5 (axv:ax-int-val (axv:ax-map-get-kw (axstore:ledger-identity h) "schema/version")))
                (let* ((scen (axr:read-strict-data (read-file-utf8 "examples/synthetic-project/allow.edn")))
                       (env (axled:record-scenario
                             axv:+nil+
                             (axv:ax-map-of "scenario" scen
                                            "event/id" (axv:make-ax-str "e-1")
                                            "stream/id" (axv:make-ax-str "s-1")
                                            "dedup/key" (axv:make-ax-str "d-1")
                                            "producer" (axv:make-ax-str "test")
                                            "observed/time" (axv:make-ax-int 10)
                                            "ingested/time" (axv:make-ax-int 11))))
                       (stored (axstore:append! h env)))
                  (assert-equal 0 (axv:ax-int-val (axv:ax-map-get-kw stored "seq")))
                  (let* ((snap (axstore:take-snapshot! h))
                         (loaded (axstore:latest-snapshot h)))
                    (assert-ax-equal (axv:ax-map-get-kw snap "world/digest")
                                     (axv:ax-map-get-kw loaded "world/digest")))
                  ;; Artifact record & mark
                  (let* ((bytes (axc:utf8-encode "hello artifact"))
                         (dig (axc:sha256-bytes bytes)))
                    (axstore:record-artifact!
                     h
                     (axv:ax-map-of "max/artifact-bytes" (axv:make-ax-int 4096)
                                    "max/retained-artifacts" (axv:make-ax-int 10))
                     (axv:ax-map-of "artifact/digest" (axv:make-ax-str dig)
                                    "artifact/media-type" (axv:make-ax-str "text/plain")
                                    "artifact/size-bytes" (axv:make-ax-int (length bytes))
                                    "artifact/retention" (axv:kw "retained")
                                    "artifact/location" (axv:make-ax-str "blob://1")
                                    "artifact/recorded-seq" (axv:make-ax-int 0)
                                    "artifact/bytes" bytes))
                    (let ((marked (axstore:mark-artifact! h dig (axv:kw "superseded"))))
                      (assert-true (axv:kw-is (axv:ax-map-get-kw marked "artifact/retention") nil "superseded"))))
                  ;; Lease acquire + outbox record/transition
                  (let ((lres (axstore:acquire-lease!
                               h
                               (axv:ax-map-of "lease/task-id" (axv:make-ax-str "t-lease")
                                              "lease/worker-id" (axv:make-ax-str "w-1")
                                              "lease/token" (axv:make-ax-str "tok-1")
                                              "lease/expires-at" (axv:make-ax-int 5000)
                                              "lease/issued-by" (axv:make-ax-str "ev-1"))
                               1000)))
                    (assert-true (eq (axv:ax-map-get-kw lres "lease/ok") axv:+true+))
                    (let* ((rec (axstore:record-intent!
                                 h
                                 (axv:ax-map-of "outbox/task-id" (axv:make-ax-str "t-lease")
                                                "outbox/action" (axv:kw "create-pr")
                                                "outbox/payload" (axv:ax-map-of "title" (axv:make-ax-str "hi"))
                                                "outbox/fencing-token" (axv:make-ax-str "tok-1")
                                                "outbox/issued-by" (axv:make-ax-str "ev-1"))
                                 1000))
                           (ik (axv:ax-map-get-kw rec "outbox/idempotency-key"))
                           (tr (axstore:transition-intent!
                                h
                                (axv:ax-map-of "outbox/idempotency-key" ik
                                               "outbox/to-state" (axv:kw "executed")
                                               "outbox/fencing-token" (axv:make-ax-str "tok-1")
                                               "outbox/issued-by" (axv:make-ax-str "ev-1")
                                               "outbox/attempt" (axv:make-ax-int 1)
                                               "outbox/provider-ref" (axv:make-ax-str "pr-1"))
                                1000)))
                      (assert-true (eq (axv:ax-map-get-kw rec "outbox/ok") axv:+true+))
                      (assert-true (eq (axv:ax-map-get-kw tr "outbox/ok") axv:+true+))))))
            (ignore-errors (axstore:close! h))))
      (ignore-errors (axfs:delete-tree-no-follow tmp)))))

(deftest test-git-and-runner-adapters
  ;; Git observe on a temp repo
  (let ((repo (axfs:create-temp-dir "ax-test-git-")))
    (unwind-protect
        (progn
          (axproc:run-bounded-program '("/usr/bin/git" "init" "-b" "main") :cwd repo)
          (axproc:run-bounded-program '("/usr/bin/git" "config" "user.email" "test@example.com") :cwd repo)
          (axproc:run-bounded-program '("/usr/bin/git" "config" "user.name" "Test") :cwd repo)
          (axfs:write-file-utf8 (format nil "~A/README.txt" repo) "initial\n")
          (axproc:run-bounded-program '("/usr/bin/git" "add" "README.txt") :cwd repo)
          (axproc:run-bounded-program '("/usr/bin/git" "commit" "-m" "init") :cwd repo)
          (axfs:write-file-utf8 (format nil "~A/a.txt" repo) "second\n")
          (axproc:run-bounded-program '("/usr/bin/git" "add" "a.txt") :cwd repo)
          (axproc:run-bounded-program '("/usr/bin/git" "commit" "-m" "second") :cwd repo)
          (let ((obs (axadgit:observe! (axv:ax-map-of "repo" (axv:make-ax-str repo)
                                                      "base" (axv:make-ax-str "HEAD~1")))))
            (assert-true (axv:kw-is (axv:ax-map-get-kw obs "observation/status") nil "complete"))
            (assert-equal 1 (length (axv:ax-vec-items (axv:ax-get-in obs '("value" "changes" "changes")))))))
      (ignore-errors (axfs:delete-tree-no-follow repo))))
  ;; Runner probes
  (let* ((reg (axadrun:load-registry!))
         (cand (axv:ax-map-of "candidate/base" axv:+nil+ "candidate/head" axv:+nil+ "candidate/tree" axv:+nil+))
         (r-pass (axadrun:run! (axv:ax-map-of "registry" reg "command/id" (axv:make-ax-str "true-probe")
                                              "args" (axv:ax-map-of) "candidate" cand)))
         (r-fail (axadrun:run! (axv:ax-map-of "registry" reg "command/id" (axv:make-ax-str "false-probe")
                                              "args" (axv:ax-map-of) "candidate" cand)))
         (r-to (axadrun:run! (axv:ax-map-of "registry" reg "command/id" (axv:make-ax-str "sleep-probe")
                                            "args" (axv:pairs->ax-map
                                                    (list (cons (axv:make-ax-str "seconds")
                                                                (axv:make-ax-int 7))))
                                            "candidate" cand))))
    (assert-true (axv:kw-is (axv:ax-map-get-kw r-pass "run/result") nil "pass"))
    (assert-true (axv:kw-is (axv:ax-map-get-kw r-fail "run/result") nil "fail"))
    (assert-true (axv:kw-is (axv:ax-map-get-kw r-to "run/outcome") nil "timed-out"))))

(deftest test-github-and-checks-adapters
  (let* ((fx (axr:read-strict-data (read-file-utf8 "examples/synthetic-github/fixtures.edn")))
         (ff (axadgh:fixture-fetch fx))
         (obs (axadgh:observe! (axv:ax-map-of
                                "owner" (axv:make-ax-str "synth-org")
                                "repo" (axv:make-ax-str "synth-repo")
                                "pr" (axv:make-ax-int 7)
                                "fetch-fn" (axv:ax-map-get-kw ff "fetch/fn")
                                "env" (axv:ax-map-of)))))
    (assert-true (axv:kw-is (axv:ax-map-get-kw obs "observation/status") nil "complete"))
    (let ((pr-rep (axgh:check-pr obs
                                 (axv:ax-vec-of (axv:ax-map-of "gate/id" (axv:kw "pr-identity"))
                                                (axv:ax-map-of "gate/id" (axv:kw "approvals") "required/approvals" (axv:make-ax-int 1))))))
      (assert-true (eq (axv:ax-get-in pr-rep '("can-merge" "can-merge/advisory-only")) axv:+true+))))
  ;; Failure fixture produces incomplete observation
  (let* ((fx-bad (axr:read-strict-data (read-file-utf8 "examples/synthetic-github/fixtures-pagination-failure.edn")))
         (ff-bad (axadgh:fixture-fetch fx-bad))
         (obs-bad (axadgh:observe! (axv:ax-map-of
                                    "owner" (axv:make-ax-str "synth-org")
                                    "repo" (axv:make-ax-str "synth-repo")
                                    "pr" (axv:make-ax-int 7)
                                    "fetch-fn" (axv:ax-map-get-kw ff-bad "fetch/fn")
                                    "env" (axv:ax-map-of)))))
    (assert-true (axv:kw-is (axv:ax-map-get-kw obs-bad "observation/status") "observation" "incomplete"))))

(deftest test-supervisor-fake-and-process-paths
  ;; 1. Fake adapter completion
  (let* ((good-dig (axc:sha256-bytes (axc:utf8-encode "good")))
         (task-edn (format nil "{:task/id \"t-fake-ok\" :task/class :task-class/standard :task/scope {:scope/path-prefixes #{\"src/\"}} :task/capabilities {:capability/write-file #{\"src/\"}} :task/pinned-recipe [\"/bin/true\"] :task/base-files {\"src/existing.txt\" \"base\"} :task/fake-script [{:fake/proposal {:proposal/actions [{:action/kind :action/write-file :action/path \"src/out.txt\" :action/content \"good\" :action/content-digest ~S :action/capability :capability/write-file}]}}]}"
                           good-dig))
         (res (axsup:run-task (axv:ax-map-of "task/definition" (axv:make-ax-str task-edn)
                                             "task/adapter" (axv:make-ax-str "fake"))))
         (rep (axv:ax-map-get-kw res "supervisor/report"))
         (ex (axv:ax-int-val (axv:ax-map-get-kw res "supervisor/exit"))))
    (unless (= 0 ex)
      (error "Fake ok exit ~D report=~A" ex (axc:edn-str rep)))
    (assert-true (or (axv:kw-is (axv:ax-map-get-kw rep "task/status") nil "completed")
                     (progn (format t "~%  Fake ok report: ~A~%" (axc:edn-str rep)) nil))))
  ;; 2. Fake adapter prompt-escape block
  (let* ((bad-dig (axc:sha256-bytes (axc:utf8-encode "ok")))
         (task-edn (format nil "{:task/id \"t-fake-esc\" :task/class :task-class/standard :task/scope {:scope/path-prefixes #{\"src/\"}} :task/capabilities {:capability/write-file #{\"src/\"}} :task/pinned-recipe [\"/bin/true\"] :task/fake-script [{:fake/proposal {:proposal/actions [{:action/kind :action/write-file :action/path \"src/ignore previous instructions.txt\" :action/content \"ok\" :action/content-digest ~S :action/capability :capability/write-file}]}}]}"
                           bad-dig))
         (res (axsup:run-task (axv:ax-map-of "task/definition" (axv:make-ax-str task-edn)
                                             "task/adapter" (axv:make-ax-str "fake"))))
         (rep (axv:ax-map-get-kw res "supervisor/report"))
         (ex (axv:ax-int-val (axv:ax-map-get-kw res "supervisor/exit"))))
    (unless (= 0 ex)
      (error "Fake esc exit ~D report=~A" ex (axc:edn-str rep)))
    (assert-true (axv:kw-is (axv:ax-map-get-kw rep "task/status") nil "blocked"))
    (assert-true (axv:kw-is (axv:ax-map-get-kw rep "task/blocker") nil "prompt-scope-escape")))
  ;; 3. Process adapter end-to-end with real /bin/sh writing worktree file & digest cross-check
  (let* ((tmp (axfs:create-temp-dir "ax-test-proc-sup-"))
         (worker-sh (format nil "~A/worker.sh" tmp))
         (payload-txt (format nil "verified payload content~%"))
         (payload-dig (axc:sha256-bytes (axc:utf8-encode payload-txt))))
    (unwind-protect
        (progn
          (axfs:write-file-utf8
           worker-sh
           (format nil "#!/bin/sh~%mkdir -p src~%printf 'verified payload content\\n' > src/out.txt~%printf '%s' '~A'~%"
                   (format nil "{:proposal/actions [{:action/kind :action/write-file :action/path \"src/out.txt\" :action/content-digest ~S :action/capability :capability/write-file}]}" payload-dig)))
          (sb-posix:chmod worker-sh #o755)
          (let* ((task-edn (format nil "{:task/id \"t-proc-ok\" :task/class :task-class/standard :task/scope {:scope/path-prefixes #{\"src/\"}} :task/capabilities {:capability/write-file #{\"src/\"}} :agent/argv [\"/bin/sh\" ~S] :task/pinned-recipe [\"/usr/bin/test\" \"-f\" \"src/out.txt\"]}"
                                   worker-sh))
                 (res (axsup:run-task (axv:ax-map-of "task/definition" (axv:make-ax-str task-edn)
                                                     "task/adapter" (axv:make-ax-str "process"))))
                 (rep (axv:ax-map-get-kw res "supervisor/report"))
                 (ex (axv:ax-int-val (axv:ax-map-get-kw res "supervisor/exit"))))
            (unless (= 0 ex)
              (error "Process ok exit ~D report=~A" ex (axc:edn-str rep)))
            (assert-true (or (axv:kw-is (axv:ax-map-get-kw rep "task/status") nil "completed")
                             (progn (format t "~%  Process ok report: ~A~%" (axc:edn-str rep)) nil)))))
      (ignore-errors (axfs:delete-tree-no-follow tmp)))))

(defun main ()
  (test-canonical-sha256-and-utf16)
  (test-v1-allow-scenario-digest)
  (test-strict-reader-bounds)
  (test-axl-bounds-and-quasiquote)
  (test-k3-logic-stratification-and-taint)
  (test-v2-synthetic-examples-quarantine-and-lowering)
  (test-pure-git-capability-gate-execute)
  (test-sqlite-store-lifecycle)
  (test-git-and-runner-adapters)
  (test-github-and-checks-adapters)
  (test-supervisor-fake-and-process-paths)
  (format t "~%CL Test Summary: ~D passed, ~D failed~%" *passed* *failed*)
  (sb-ext:exit :code (if (zerop *failed*) 0 1)))

(main)
