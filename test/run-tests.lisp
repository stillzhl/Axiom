;;;; Master Common Lisp test runner for Axiom (Specs 0001-0009).

(let* ((this-dir (make-pathname :name nil :type nil :defaults *load-truename*)))
  (dolist (file '("test-helper.lisp"
                  "spec-0001-kernel-test.lisp"
                  "spec-0002-ledger-store-test.lisp"
                  "spec-0003-observations-test.lisp"
                  "spec-0004-github-test.lisp"
                  "spec-0005-gate-test.lisp"
                  "spec-0006-execution-test.lisp"
                  "spec-0007-meta-harness-test.lisp"
                  "spec-0009-bridges-test.lisp"
                  "spec-0012-logic-test.lisp"
                  "spec-0012-relation-test.lisp"
                  "spec-0012-smt-test.lisp"
                  "spec-0012-z3-test.lisp"
                  "spec-0012-integration-test.lisp"
                  "spec-0019-dsl-test.lisp"
                  "spec-0020-completeness-test.lisp"
                  "spec-0020-dsl-review-test.lisp"
                  "spec-0021-arch-faults-test.lisp"
                  "spec-0021-dsl-review-test.lisp"
                  "spec-0022-c4-svg-review-test.lisp"))
    (load (merge-pathnames file this-dir) :verbose nil :print nil)))

(axiom.test:run-all-tests)
