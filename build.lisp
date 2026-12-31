;;;; Build script compiling Axiom Common Lisp core and adapters into a
;;;; standalone native SBCL executable via save-lisp-and-die.

(require :asdf)
(require :sb-posix)

(let* ((env-root (uiop:getenv "AXIOM_ROOT"))
       (root-dir (uiop:ensure-directory-pathname
                  (or env-root (truename "."))))
       (fasl-root (merge-pathnames #P".cache/cl-fasl/" root-dir))
       (out-arg (or (second sb-ext:*posix-argv*)
                    (namestring (merge-pathnames #P".cache/cl-out/bin/axiom" root-dir))))
       (sqlite-loaded nil))
  (ensure-directories-exist fasl-root)
  (ensure-directories-exist (uiop:pathname-directory-pathname out-arg))

  (dolist (lib '("libsqlite3.so.0" "libsqlite3.so" "libsqlite3.dylib" "/usr/lib/x86_64-linux-gnu/libsqlite3.so.0"))
    (unless sqlite-loaded
      (handler-case
          (progn
            (sb-alien:load-shared-object lib :dont-save t)
            (setf sqlite-loaded t))
        (error () nil))))
  (unless sqlite-loaded
    (format *error-output* "Failed to load libsqlite3 shared object during build~%")
    (sb-ext:exit :code 1))

  (labels ((rel-compile (rel-path)
             (let* ((src (merge-pathnames rel-path root-dir))
                    (fasl (merge-pathnames
                           (make-pathname :type "fasl"
                                          :defaults (pathname rel-path))
                           fasl-root)))
               (ensure-directories-exist fasl)
               (multiple-value-bind (output-truename warnings-p failure-p)
                   (compile-file src :output-file fasl :verbose nil :print nil)
                 (declare (ignore warnings-p))
                 (when (or failure-p (null output-truename))
                   (format *error-output* "Compilation failed: ~A~%" rel-path)
                   (sb-ext:exit :code 1))
                 (load output-truename :verbose nil :print nil))))
           (slurp-utf8 (rel-path)
             (uiop:read-file-string (merge-pathnames rel-path root-dir)
                                    :external-format :utf-8)))

    (dolist (file '("src/packages.lisp"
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
                    "src/dsl.lisp"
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
      (rel-compile file))

    (let ((prelude-sym (find-symbol "*EMBEDDED-PRELUDE-AXL*" "AXIOM.AXL"))
          (registry-sym (find-symbol "*EMBEDDED-RUN-REGISTRY-EDN*" "AXIOM.ADAPTERS.RUNNER"))
          (toplevel-sym (find-symbol "TOPLEVEL" "AXIOM.CLI")))
      (setf (symbol-value prelude-sym) (slurp-utf8 "stdlib/prelude.axl"))
      (setf (symbol-value (find-symbol "*SYSTEM-TEMPLATE*" "AXIOM.HARNESS"))
            (slurp-utf8 "examples/system-completeness/service.axl"))
      (setf (symbol-value registry-sym) (slurp-utf8 "resources/axiom/run-registry.edn"))
      (sb-ext:save-lisp-and-die out-arg
                                :toplevel (symbol-function toplevel-sym)
                                :executable t
                                :save-runtime-options t))))
