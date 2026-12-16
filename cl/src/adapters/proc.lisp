;;;; Explicit bounded subprocess and clock adapter (axiom.adapters.proc).
;;;; Captures raw bytes via :iso-8859-1 streams under dual pump threads with
;;;; monotonic wall-clock timeout and strict output byte cap.

(in-package #:axiom.adapters.proc)

(defstruct (run-outcome (:conc-name run-))
  (exit nil)
  (stdout (make-array 0 :element-type '(unsigned-byte 8)) :type (simple-array (unsigned-byte 8) (*)))
  (stderr (make-array 0 :element-type '(unsigned-byte 8)) :type (simple-array (unsigned-byte 8) (*)))
  (bound-exceeded nil))

(defun now-epoch-ms ()
  (multiple-value-bind (sec usec) (sb-ext:get-time-of-day)
    (+ (* sec 1000) (floor usec 1000))))

(defun monotonic-ms ()
  (floor (* 1000 (get-internal-real-time)) internal-time-units-per-second))

(defun current-env-alist ()
  (loop for entry in (sb-ext:posix-environ)
        for pos = (position #\= entry)
        when pos
          collect (cons (subseq entry 0 pos) (subseq entry (1+ pos)))))

(defun make-pump-thread (stream cap exceeded-flag stream-kind)
  (sb-thread:make-thread
   (lambda ()
     (let ((buf (make-array (min cap 4096) :element-type '(unsigned-byte 8)
                                           :fill-pointer 0 :adjustable t))
           (hit nil))
       (handler-case
           (loop for ch = (read-char stream nil nil)
                 while ch
                 do (if (< (length buf) cap)
                        (vector-push-extend (logand #xFF (char-code ch)) buf)
                        (progn
                          (setf hit stream-kind)
                          (unless (car exceeded-flag)
                            (setf (car exceeded-flag) stream-kind))
                          (return))))
         (error () nil))
       (let ((res (make-array (length buf) :element-type '(unsigned-byte 8))))
         (replace res buf)
         (cons res hit))))))

(defun run-bounded-program (argv &key cwd env-alist (timeout-seconds 30)
                                   (output-cap-bytes 1048576)
                                   stdout-cap-bytes
                                   stderr-cap-bytes)
  (unless (and (consp argv) (every #'stringp argv) (plusp (length (first argv))))
    (axv:invalid! "Command argv must be non-empty list of strings" nil))
  (let* ((prog (first argv))
         (args (rest argv))
         (out-cap (or stdout-cap-bytes output-cap-bytes))
         (err-cap (or stderr-cap-bytes output-cap-bytes))
         (dir (when cwd (uiop:ensure-directory-pathname (namestring cwd))))
         (env-list (when env-alist
                     (mapcar (lambda (kv) (format nil "~A=~A" (car kv) (cdr kv))) env-alist)))
         (proc nil)
         (exceeded-flag (list nil))
         (timed-out nil))
    (handler-case
        (setf proc
              (if env-list
                  (sb-ext:run-program prog args
                                      :search nil
                                      :wait nil
                                      :directory dir
                                      :environment env-list
                                      :external-format :iso-8859-1
                                      :input nil
                                      :output :stream
                                      :error :stream)
                  (sb-ext:run-program prog args
                                      :search nil
                                      :wait nil
                                      :directory dir
                                      :external-format :iso-8859-1
                                      :input nil
                                      :output :stream
                                      :error :stream)))
      (error (e)
        (axv:operational! "Failed to start subprocess"
                          (axv:ax-map-of "program" (axv:make-ax-str prog)
                                         "detail" (axv:make-ax-str (princ-to-string e))))))
    (let* ((out-stream (sb-ext:process-output proc))
           (err-stream (sb-ext:process-error proc))
           (t-out (make-pump-thread out-stream out-cap exceeded-flag :stdout-cap-bytes))
           (t-err (make-pump-thread err-stream err-cap exceeded-flag :stderr-cap-bytes))
           (deadline (+ (monotonic-ms) (* timeout-seconds 1000))))
      (unwind-protect
           (progn
             (loop while (sb-ext:process-alive-p proc)
                   do (cond
                        ((car exceeded-flag)
                         (ignore-errors (sb-ext:process-kill proc 9 :process))
                         (ignore-errors (sb-ext:process-kill proc 9 :pid))
                         (return))
                        ((>= (monotonic-ms) deadline)
                         (setf timed-out t)
                         (ignore-errors (sb-ext:process-kill proc 9 :process))
                         (ignore-errors (sb-ext:process-kill proc 9 :pid))
                         (return))
                        (t (sleep 0.005))))
             (sb-ext:process-wait proc))
        (let ((r-out (ignore-errors (sb-thread:join-thread t-out)))
              (r-err (ignore-errors (sb-thread:join-thread t-err))))
          (ignore-errors (sb-ext:process-close proc))
          (let* ((out-bytes (if (consp r-out) (car r-out) (make-array 0 :element-type '(unsigned-byte 8))))
                 (err-bytes (if (consp r-err) (car r-err) (make-array 0 :element-type '(unsigned-byte 8))))
                 (cap-kind (or (car exceeded-flag)
                               (and (consp r-out) (cdr r-out))
                               (and (consp r-err) (cdr r-err))))
                 (bound (cond
                          (cap-kind cap-kind)
                          (timed-out :timeout-seconds)
                          (t nil)))
                 (exit-code (if bound nil (ignore-errors (sb-ext:process-exit-code proc)))))
            (return-from run-bounded-program
              (make-run-outcome
               :exit exit-code
               :stdout out-bytes
               :stderr err-bytes
               :bound-exceeded bound))))))))
