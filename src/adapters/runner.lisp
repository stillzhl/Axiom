;;;; Explicit bounded diagnostic runner adapter (axiom.adapters.runner).
;;;; Loads pinned command registry, enforces typed argument slots, runs subprocess
;;;; without shell interpolation, and computes raw byte SHA-256 evidence digests.

(in-package #:axiom.adapters.runner)

(defparameter *embedded-run-registry-edn* nil)
(defparameter *run-id-counter* 0)

(defun load-registry! (&optional path)
  (handler-case
      (let ((txt (cond
                   ((and path (not (axv:ax-nil-p path)))
                    (let ((p (if (axv:ax-str-p path) (axv:ax-str-val path) (namestring path))))
                      (axr:decode-strict-utf8! (axfs:read-file-octets p))))
                   (*embedded-run-registry-edn* *embedded-run-registry-edn*)
                   ((axfs:regular-file-p "resources/axiom/run-registry.edn")
                    (axr:decode-strict-utf8! (axfs:read-file-octets "resources/axiom/run-registry.edn")))
                   (t (axv:operational! "Run registry resource not found" nil)))))
        (axrun:validate-registry! (axr:read-strict-data txt)))
    (axv:axiom-error (e) (error e))
    (error (e)
      (axv:operational! "Failed to load run registry"
                        (axv:ax-map-of "detail" (axv:make-ax-str (princ-to-string e)))))))

(defun next-run-id ()
  (format nil "run-~D-~D" (sb-posix:getpid) (incf *run-id-counter*)))

(defun prepare-plan! (opts)
  (axv:ensure! (axv:ax-map-p opts) "Expected runner options map" nil)
  (let* ((reg (let ((r (axv:ax-map-get-kw opts "registry")))
                (if (and r (not (axv:ax-nil-p r)))
                    (axrun:validate-registry! r)
                    (load-registry!))))
         (rid (let ((r (axv:ax-map-get-kw opts "run/id")))
                (if (and r (not (axv:ax-nil-p r))) r (axv:make-ax-str (next-run-id)))))
         (req (axv:ax-map-of
               "command/id" (or (axv:ax-map-get-kw opts "command/id") axv:+nil+)
               "args" (or (axv:ax-map-get-kw opts "args") (axv:ax-map-of))
               "candidate" (or (axv:ax-map-get-kw opts "candidate")
                               (axv:ax-map-of "candidate/base" axv:+nil+
                                              "candidate/head" axv:+nil+
                                              "candidate/tree" axv:+nil+))
               "run/id" rid
               "applicability" (or (axv:ax-map-get-kw opts "applicability") axv:+nil+))))
    (axrun:validate-run-request! reg req)))

(defun outcome->record (plan out)
  (let* ((bnd (axproc:run-bound-exceeded out))
         (outcome (cond
                    ((eq bnd :cancelled) :cancelled)
                    ((eq bnd :timeout-seconds) :timed-out)
                    ((or (eq bnd :stdout-cap-bytes) (eq bnd :stderr-cap-bytes)) :output-capped)
                    (t :completed)))
         (rec-bound (if (eq outcome :cancelled) nil bnd)))
    (axrun:build-run-record
     plan
     (list :outcome outcome
           :exit (when (eq outcome :completed) (axproc:run-exit out))
           :stdout-bytes (axproc:run-stdout out)
           :stderr-bytes (axproc:run-stderr out)
           :bound-exceeded rec-bound))))

(defun start! (opts)
  (let* ((plan (prepare-plan! opts))
         (cmd (axv:ax-map-get-kw plan "command"))
         (argv (map 'list #'axv:ax-str-val (axv:ax-vec-items (axv:ax-map-get-kw plan "argv"))))
         (workdir (axv:ax-str-val (axv:ax-map-get-kw cmd "command/workdir")))
         (to (axv:ax-int-val (axv:ax-map-get-kw cmd "command/timeout-seconds")))
         (ocap (axv:ax-int-val (axv:ax-map-get-kw cmd "command/stdout-cap-bytes")))
         (ecap (axv:ax-int-val (axv:ax-map-get-kw cmd "command/stderr-cap-bytes")))
         (lock (sb-thread:make-mutex :name "axiom-runner-lock"))
         (cancelled-p nil)
         (settled-p nil)
         (bp nil)
         (result nil)
         (err nil)
         (thr nil))
    (setf thr
          (sb-thread:make-thread
           (lambda ()
             (handler-case
                 (let ((started-bp (axproc:start-bounded-program
                                    argv
                                    :cwd workdir
                                    :timeout-seconds to
                                    :stdout-cap-bytes ocap
                                    :stderr-cap-bytes ecap)))
                   (sb-thread:with-mutex (lock)
                     (setf bp started-bp)
                     (when cancelled-p
                       (axproc:cancel-bounded-program started-bp)))
                   (let* ((out (axproc:wait-bounded-program started-bp))
                          (rec (outcome->record plan out)))
                     (sb-thread:with-mutex (lock)
                       (setf result rec
                             settled-p t))))
               (error (e)
                 (sb-thread:with-mutex (lock)
                   (setf err e
                         settled-p t)))))))
    (axv:ax-map-of
     "run/id" (axv:ax-map-get-kw plan "run/id")
     "plan" plan
     "wait!" (lambda ()
               (sb-thread:join-thread thr)
               (if err (error err) result))
     "cancel!" (lambda ()
                 (sb-thread:with-mutex (lock)
                   (cond
                     ((or settled-p cancelled-p) nil)
                     (t
                      (setf cancelled-p t)
                      (when bp (axproc:cancel-bounded-program bp))
                      t)))))))

(defun cancel! (started)
  (and (axv:ax-map-p started)
       (let ((fn (axv:ax-map-get-kw started "cancel!")))
         (and (functionp fn) (not (null (funcall fn)))))))

(defun run! (opts)
  (let* ((started (start! opts))
         (wait-fn (axv:ax-map-get-kw started "wait!")))
    (funcall wait-fn)))
