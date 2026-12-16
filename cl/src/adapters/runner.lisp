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

(defun run! (opts)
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
               "applicability" (or (axv:ax-map-get-kw opts "applicability") axv:+nil+)))
         (plan (axrun:validate-run-request! reg req))
         (cmd (axv:ax-map-get-kw plan "command"))
         (argv (map 'list #'axv:ax-str-val (axv:ax-vec-items (axv:ax-map-get-kw plan "argv"))))
         (workdir (axv:ax-str-val (axv:ax-map-get-kw cmd "command/workdir")))
         (to (axv:ax-int-val (axv:ax-map-get-kw cmd "command/timeout-seconds")))
         (ocap (axv:ax-int-val (axv:ax-map-get-kw cmd "command/stdout-cap-bytes")))
         (ecap (axv:ax-int-val (axv:ax-map-get-kw cmd "command/stderr-cap-bytes")))
         (out (axproc:run-bounded-program
               argv
               :cwd workdir
               :timeout-seconds to
               :stdout-cap-bytes ocap
               :stderr-cap-bytes ecap))
         (bnd (axproc:run-bound-exceeded out))
         (outcome (cond
                    ((eq bnd :timeout-seconds) :timed-out)
                    ((or (eq bnd :stdout-cap-bytes) (eq bnd :stderr-cap-bytes)) :output-capped)
                    (t :completed))))
    (axrun:build-run-record
     plan
     (list :outcome outcome
           :exit (when (eq outcome :completed) (axproc:run-exit out))
           :stdout-bytes (axproc:run-stdout out)
           :stderr-bytes (axproc:run-stderr out)
           :bound-exceeded bnd))))
