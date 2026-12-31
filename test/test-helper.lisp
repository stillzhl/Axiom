;;;; Shared test harness, module loader, assertions, and fixtures for Axiom CL tests.

(require :asdf)
(require :sb-posix)

(let* ((root-env (sb-ext:posix-getenv "AXIOM_ROOT"))
       (root-dir (uiop:ensure-directory-pathname (or root-env (truename "."))))
       (src-prefix "src/")
       (prelude-rel "stdlib/prelude.axl")
       (fasl-dir (merge-pathnames #P".cache/cl-test-fasl/" root-dir)))
  (ensure-directories-exist fasl-dir)
  (dolist (mod '("packages.lisp"
                 "value.lisp"
                 "canonical.lisp"
                 "reader.lisp"
                 "kernel-v1.lisp"
                 "axl.lisp"
                 "logic.lisp"
                 "relation.lisp"
                 "smt.lisp"
                 "system.lisp"
                 "histories.lisp"
                 "refinement.lisp"
                 "architecture.lisp"
                 "faults.lisp"
                 "harness.lisp"
                 "review.lisp"
                 "dsl.lisp"
                 "ingest.lisp"
                 "git.lisp"
                 "runner.lisp"
                 "github.lisp"
                 "policy.lisp"
                 "capability.lisp"
                 "gate.lisp"
                 "ledger.lisp"
                 "execute.lisp"
                 "adapters/fs.lisp"
                 "adapters/proc.lisp"
                 "adapters/z3.lisp"
                 "adapters/sqlite.lisp"
                 "adapters/store.lisp"
                 "adapters/git.lisp"
                 "adapters/runner.lisp"
                 "adapters/github.lisp"
                 "adapters/checks.lisp"
                 "adapters/pr.lisp"
                 "adapters/worktree.lisp"
                 "adapters/agent.lisp"
                 "supervisor.lisp"
                 "cli.lisp"))
    (let* ((rel (concatenate 'string src-prefix mod))
           (src (merge-pathnames rel root-dir))
           (fasl (merge-pathnames (make-pathname :type "fasl" :defaults (pathname rel)) fasl-dir)))
      (ensure-directories-exist fasl)
      (multiple-value-bind (out warn fail) (compile-file src :output-file fasl :verbose nil :print nil)
        (when (or warn fail (null out))
          (format *error-output* "Failed compiling ~A: warn=~S fail=~S~%" rel warn fail)
          (sb-ext:exit :code 1))
        (load out :verbose nil :print nil))))
  (setf (symbol-value (find-symbol "*EMBEDDED-PRELUDE-AXL*" "AXIOM.AXL"))
        (uiop:read-file-string (merge-pathnames prelude-rel root-dir) :external-format :utf-8))
  (setf (symbol-value (find-symbol "*SYSTEM-TEMPLATE*" "AXIOM.HARNESS"))
        (uiop:read-file-string (merge-pathnames #P"examples/system-completeness/service.axl" root-dir)
                               :external-format :utf-8))
  (setf (symbol-value (find-symbol "*EMBEDDED-RUN-REGISTRY-EDN*" "AXIOM.ADAPTERS.RUNNER"))
        (uiop:read-file-string (merge-pathnames #P"resources/axiom/run-registry.edn" root-dir) :external-format :utf-8)))

(defpackage #:axiom.test
  (:use #:cl)
  (:export
   #:*tests* #:*passed* #:*failed* #:*assertions*
   #:deftest #:run-all-tests
   #:assert-true #:assert-false #:assert-equal #:assert-not-equal
   #:assert-ax-equal #:assert-not-ax-equal #:assert-substr #:assert-axiom-error
   #:s #:i #:k #:m #:v #:st #:edn #:edn-file #:repo-path #:read-file-utf8
   #:source-root-prefix #:test-root-prefix
   #:ax-assoc-in #:ax-get-in* #:ax-deep-merge
   #:with-temp-dir #:with-temp-store #:run-git
   #:sha-repeat #:digest-repeat
   #:make-v1-scenario #:rebind-v1-scenario))

(in-package #:axiom.test)

(defparameter *tests* nil)
(defparameter *passed* 0)
(defparameter *failed* 0)
(defparameter *assertions* 0)

(defun repo-root ()
  (string-right-trim "/" (namestring (truename "."))))

(defun repo-path (rel)
  (concatenate 'string (repo-root) "/" rel))

(defun source-root-prefix () "src/")

(defun test-root-prefix () "test/")

(defun read-file-utf8 (rel)
  (axr:decode-strict-utf8! (axfs:read-file-octets (repo-path rel))))

(defun s (str) (axv:make-ax-str str))
(defun i (n) (axv:make-ax-int n))
(defun k (name) (axv:kw name))
(defun m (&rest kv) (apply #'axv:ax-map-of kv))
(defun v (&rest items) (apply #'axv:ax-vec-of items))
(defun st (&rest items) (apply #'axv:ax-set-of items))
(defun edn (str) (axr:read-strict-data str))
(defun edn-file (rel) (axr:read-strict-data (read-file-utf8 rel)))

(defun sha-repeat (ch)
  (make-string 40 :initial-element ch))

(defun digest-repeat (ch)
  (concatenate 'string "sha256:" (make-string 64 :initial-element ch)))

;;; Nested immutable ax-map / ax-vec helper
(defun ax-get-in* (root path)
  (let ((cur root))
    (dolist (step path cur)
      (setf cur
            (cond
              ((null cur) nil)
              ((axv:ax-nil-p cur) nil)
              ((and (integerp step) (axv:ax-vec-p cur))
               (let ((arr (axv:ax-vec-items cur)))
                 (when (and (>= step 0) (< step (length arr)))
                   (svref arr step))))
              ((and (stringp step) (axv:ax-map-p cur))
               (or (axv:ax-map-get-kw cur step)
                   (axv:ax-map-get-str cur step)))
              ((axv:ax-map-p cur)
               (axv:ax-map-get cur step))
              (t nil))))))

(defun ax-assoc-in (root path val)
  (if (null path)
      val
      (let ((step (first path))
            (more (rest path)))
        (cond
          ((and (integerp step) (axv:ax-vec-p root))
           (let* ((items (copy-seq (axv:ax-vec-items root)))
                  (sub (if more
                           (ax-assoc-in (svref items step) more val)
                           val)))
             (setf (svref items step) sub)
             (axv:seq->ax-vec (coerce items 'list))))
          ((and (stringp step) (axv:ax-map-p root))
           (let ((sub (if more
                          (ax-assoc-in (or (axv:ax-map-get-kw root step) (axv:ax-map-of)) more val)
                          val)))
             (axv:ax-map-assoc-kw root step sub)))
          ((axv:ax-map-p root)
           (let ((sub (if more
                          (ax-assoc-in (or (axv:ax-map-get root step) (axv:ax-map-of)) more val)
                          val)))
             (axv:ax-map-assoc root step sub)))
          (t (error "ax-assoc-in: cannot descend ~S into ~S" step root))))))

(defun ax-deep-merge (a b)
  (if (and (axv:ax-map-p a) (axv:ax-map-p b))
      (let ((res a))
        (loop for (bk . bv) across (axv:ax-map-entries b)
              do (let ((av (axv:ax-map-get res bk)))
                   (setf res (axv:ax-map-assoc res bk
                                               (if (and av (axv:ax-map-p av) (axv:ax-map-p bv))
                                                   (ax-deep-merge av bv)
                                                   bv)))))
        res)
      b))

(defmacro deftest (name &body body)
  `(progn
     (defun ,name ()
       (handler-case
           (handler-bind
               ((error (lambda (e)
                         (unless (and (boundp '*suppress-error-backtrace*) *suppress-error-backtrace*)
                           (when (typep e 'axv:axiom-error)
                             (format *error-output* "~&Details for ~A: ~A~%" ',name
                                     (if (axv:axiom-error-details e)
                                         (axc:edn-str (axv:axiom-error-details e))
                                         "nil")))
                           (format *error-output* "~&Backtrace for ~A (~A):~%" ',name e)
                           (sb-debug:print-backtrace :stream *error-output* :count 12)))))
             ,@body
             (incf *passed*)
             (format t "PASS ~A~%" ',name))
         (error (e)
           (incf *failed*)
           (format *error-output* "FAIL ~A: ~A~%" ',name e))))
     (setf *tests* (append (remove ',name *tests*) (list ',name)))))

(defvar *suppress-error-backtrace* nil)

(defmacro assert-true (expr &optional msg)
  `(progn
     (incf *assertions*)
     (unless ,expr
       (error "Assertion failed (~A): ~S" ,(or msg "expected true") ',expr))))

(defmacro assert-false (expr &optional msg)
  `(progn
     (incf *assertions*)
     (when ,expr
       (error "Assertion failed (~A): ~S" ,(or msg "expected false") ',expr))))

(defmacro assert-equal (expected actual &optional msg)
  (let ((e (gensym)) (a (gensym)))
    `(progn
       (incf *assertions*)
       (let ((,e ,expected) (,a ,actual))
         (unless (equal ,e ,a)
           (error "Expected ~S, got ~S~@[ (~A)~]" ,e ,a ,msg))))))

(defmacro assert-not-equal (unexpected actual &optional msg)
  (let ((u (gensym)) (a (gensym)))
    `(progn
       (incf *assertions*)
       (let ((,u ,unexpected) (,a ,actual))
         (when (equal ,u ,a)
           (error "Expected value different from ~S~@[ (~A)~]" ,u ,msg))))))

(defun safe-ax-str (x)
  (if (null x) "CL-NIL" (axc:edn-str x)))

(defmacro assert-ax-equal (expected actual &optional msg)
  (let ((e (gensym)) (a (gensym)))
    `(progn
       (incf *assertions*)
       (let ((,e ,expected) (,a ,actual))
         (unless (and ,e ,a (axv:ax-equal ,e ,a))
           (error "Expected ~A, got ~A~@[ (~A)~]" (safe-ax-str ,e) (safe-ax-str ,a) ,msg))))))

(defmacro assert-not-ax-equal (unexpected actual &optional msg)
  (let ((u (gensym)) (a (gensym)))
    `(progn
       (incf *assertions*)
       (let ((,u ,unexpected) (,a ,actual))
         (when (and ,u ,a (axv:ax-equal ,u ,a))
           (error "Expected ax-value different from ~A~@[ (~A)~]" (safe-ax-str ,u) ,msg))))))

(defmacro assert-substr (needle haystack &optional msg)
  (let ((n (gensym)) (h (gensym)))
    `(progn
       (incf *assertions*)
       (let ((,n ,needle) (,h ,haystack))
         (unless (and (stringp ,h) (search ,n ,h :test #'char=))
           (error "Expected substring ~S in ~S~@[ (~A)~]" ,n ,h ,msg))))))

(defmacro assert-axiom-error ((kind &key reason field column status refusal mismatch substr) form)
  (let ((caught (gensym)) (err (gensym)) (det (gensym)))
    `(progn
       (incf *assertions*)
       (let ((,caught nil)
             (*suppress-error-backtrace* t))
         (handler-case
             (progn ,form)
           (axv:axiom-error (,err)
             (when (eq (axv:axiom-error-kind ,err) ,kind)
               (let ((,det (axv:axiom-error-details ,err)))
                 (when ,reason
                   (let ((got (when (axv:ax-map-p ,det) (axv:ax-map-get-kw ,det "reason"))))
                     (unless (axv:ax-equal (if (stringp ,reason) (axv:kw ,reason) ,reason) got)
                       (error "Expected error :reason ~S, got ~S (details=~S)"
                              ,reason got (and ,det (axc:edn-str ,det))))))
                 (when ,field
                   (let ((got (when (axv:ax-map-p ,det) (axv:ax-map-get-kw ,det "field"))))
                     (unless (axv:ax-equal (if (stringp ,field) (axv:make-ax-str ,field) ,field) got)
                       (error "Expected error :field ~S, got ~S" ,field got))))
                 (when ,column
                   (let ((got (when (axv:ax-map-p ,det) (axv:ax-map-get-kw ,det "column"))))
                     (unless (axv:ax-equal (if (stringp ,column) (axv:kw ,column) ,column) got)
                       (error "Expected error :column ~S, got ~S" ,column got))))
                 (when ,status
                   (let ((got (when (axv:ax-map-p ,det) (axv:ax-map-get-kw ,det "status"))))
                     (unless (axv:ax-equal (axv:make-ax-int ,status) got)
                       (error "Expected error :status ~S, got ~S" ,status got))))
                 (when ,refusal
                   (let ((got (when (axv:ax-map-p ,det) (axv:ax-map-get-kw ,det "checks/refusal"))))
                     (unless (axv:ax-equal (if (stringp ,refusal) (axv:kw ,refusal) ,refusal) got)
                       (error "Expected error :checks/refusal ~S, got ~S" ,refusal got))))
                 (when ,mismatch
                   (let ((got (when (axv:ax-map-p ,det) (axv:ax-map-get-kw ,det "checks/mismatch"))))
                     (unless (axv:ax-equal (if (stringp ,mismatch) (axv:kw ,mismatch) ,mismatch) got)
                       (error "Expected error :checks/mismatch ~S, got ~S" ,mismatch got))))
                 (when ,substr
                   (unless (search ,substr (axv:axiom-error-message ,err) :test #'char-equal)
                     (error "Expected error message containing ~S, got ~S"
                            ,substr (axv:axiom-error-message ,err)))))
               (setf ,caught t))))
         (unless ,caught
           (error "Expected axiom-error ~S from ~S" ,kind ',form))))))

(defmacro with-temp-dir ((var &optional (prefix "axiom-test-")) &body body)
  `(let ((,var (axfs:create-temp-dir ,prefix)))
     (unwind-protect
          (progn ,@body)
       (ignore-errors (axfs:delete-tree-no-follow ,var)))))

(defmacro with-temp-store ((handle-var &key (migrate t) (create t)) &body body)
  (let ((td (gensym "TD"))
        (dbp (gensym "DBP")))
    `(with-temp-dir (,td "axiom-store-test-")
       (let* ((,dbp (concatenate 'string ,td "/ledger.sqlite"))
              (,handle-var (axstore:open! ,dbp :create ,create :migrate ,migrate)))
         (unwind-protect
              (progn ,@body)
           (ignore-errors (axstore:close! ,handle-var)))))))

(defun run-git (dir &rest args)
  (let ((out (axproc:run-bounded-program (cons "/usr/bin/git" args)
                                         :cwd dir :timeout-seconds 15)))
    (unless (eql 0 (axproc:run-exit out))
      (error "git ~S failed (exit=~S): ~A"
             args (axproc:run-exit out)
             (axr:decode-strict-utf8! (axproc:run-stderr out))))
    (axv:str-trim (axr:decode-strict-utf8! (axproc:run-stdout out)))))

;;; ------------------------------------------------------------------
;;; Shared Spec 0001 v1 Scenario Fixture Builder

(defun rebind-v1-scenario (scen)
  (let* ((c-dig (s (axc:digest (axv:ax-map-get-kw scen "contract"))))
         (p-dig (s (axc:digest (axv:ax-map-get-kw scen "policy"))))
         (cand (axv:ax-map-merge (axv:ax-map-get-kw scen "candidate")
                                 (m "contract-digest" c-dig "policy-digest" p-dig)))
         (evs (axv:ax-map-get-kw scen "events"))
         (new-evs (axv:seq->ax-vec
                   (loop for ev across (axv:ax-vec-items evs)
                         collect (if (axv:kw-is (axv:ax-map-get-kw ev "type") nil "evidence")
                                     (ax-assoc-in ev '("payload" "candidate") cand)
                                     ev)))))
    (axv:ax-map-merge scen (m "candidate" cand "events" new-evs))))

(defun make-v1-scenario ()
  (edn-file "examples/synthetic-project/allow.edn"))

(defun run-all-tests ()
  (setf *passed* 0 *failed* 0 *assertions* 0)
  (dolist (fn *tests*)
    (funcall fn))
  (format t "~%CL Test Summary: ~D passed, ~D failed (~D assertions)~%"
          *passed* *failed* *assertions*)
  (sb-ext:exit :code (if (zerop *failed*) 0 1)))
