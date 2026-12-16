;;;; Explicit symlink-safe filesystem adapter (axiom.adapters.fs).
;;;; Uses sb-posix lstat/readlink/opendir so symlinks are never dereferenced.

(in-package #:axiom.adapters.fs)

(defun lstat-info (path)
  "Return (VALUES kind mode size) via lstat without following symlinks, or NIL if missing."
  (let ((p (namestring path)))
    (handler-case
        (let* ((st (sb-posix:lstat p))
               (mode (sb-posix:stat-mode st))
               (size (sb-posix:stat-size st))
               (kind (cond
                       ((sb-posix:s-islnk mode) :symlink)
                       ((sb-posix:s-isreg mode) :regular)
                       ((sb-posix:s-isdir mode) :directory)
                       (t :other))))
          (values kind mode size))
      (sb-posix:syscall-error (e)
        (if (= (sb-posix:syscall-errno e) sb-posix:enoent)
            nil
            (axv:operational! "Failed to lstat path"
                              (axv:ax-map-of "path" (axv:make-ax-str p)
                                             "errno" (axv:make-ax-int (sb-posix:syscall-errno e)))))))))

(defun lstat-kind (path)
  (multiple-value-bind (kind mode size) (lstat-info path)
    (declare (ignore mode size))
    kind))

(defun readlink-raw (path)
  (let ((p (namestring path)))
    (handler-case
        (sb-posix:readlink p)
      (sb-posix:syscall-error (e)
        (axv:operational! "Failed to readlink"
                          (axv:ax-map-of "path" (axv:make-ax-str p)
                                         "errno" (axv:make-ax-int (sb-posix:syscall-errno e))))))))

(defun file-exists-nofollow-p (path)
  (not (null (lstat-kind path))))

(defun regular-file-p (path)
  (eq (lstat-kind path) :regular))

(defun directory-p (path)
  (eq (lstat-kind path) :directory))

(defun symlink-p (path)
  (eq (lstat-kind path) :symlink))

(defun file-size (path)
  (multiple-value-bind (kind mode size) (lstat-info path)
    (declare (ignore mode))
    (when kind size)))

(defun read-file-octets (path)
  (let ((p (namestring path)))
    (handler-case
        (with-open-file (in p :direction :input :element-type '(unsigned-byte 8))
          (let* ((len (file-length in))
                 (buf (make-array len :element-type '(unsigned-byte 8))))
            (read-sequence buf in)
            buf))
      (error (e)
        (axv:operational! "Failed to read file"
                          (axv:ax-map-of "path" (axv:make-ax-str p)
                                         "detail" (axv:make-ax-str (princ-to-string e))))))))

(defun write-file-octets (path octets)
  (let ((p (namestring path)))
    (ensure-directories-exist (pathname p))
    (handler-case
        (with-open-file (out p :direction :output :if-exists :supersede
                               :if-does-not-exist :create
                               :element-type '(unsigned-byte 8))
          (write-sequence octets out)
          p)
      (error (e)
        (axv:operational! "Failed to write file"
                          (axv:ax-map-of "path" (axv:make-ax-str p)
                                         "detail" (axv:make-ax-str (princ-to-string e))))))))

(defun write-file-utf8 (path text)
  (write-file-octets path (axc:utf8-encode text)))

(defun read-dir-names (dir-str)
  (let ((ds (sb-posix:opendir dir-str))
        (names nil))
    (unwind-protect
         (loop for ent = (sb-posix:readdir ds)
               until (sb-alien:null-alien ent)
               for name = (sb-posix:dirent-name ent)
               unless (or (string= name ".") (string= name ".."))
                 do (push name names))
      (sb-posix:closedir ds))
    (sort names #'axc:utf16<)))

(defun list-files-recursive (root &key include-dirs include-symlinks)
  (let ((root-str (string-right-trim "/" (namestring root)))
        (acc nil))
    (labels ((walk (abs-dir rel-prefix)
               (dolist (name (read-dir-names abs-dir))
                 (let* ((abs-p (concatenate 'string abs-dir "/" name))
                        (rel-p (if (zerop (length rel-prefix))
                                   name
                                   (concatenate 'string rel-prefix "/" name)))
                        (kind (lstat-kind abs-p)))
                   (cond
                     ((eq kind :directory)
                      (when include-dirs
                        (push (list :rel rel-p :abs abs-p :kind :directory) acc))
                      (walk abs-p rel-p))
                     ((eq kind :symlink)
                      (when include-symlinks
                        (push (list :rel rel-p :abs abs-p :kind :symlink) acc)))
                     ((eq kind :regular)
                      (push (list :rel rel-p :abs abs-p :kind :regular) acc)))))))
      (when (eq (lstat-kind root-str) :directory)
        (walk root-str ""))
      (nreverse acc))))

(defun copy-tree-preserving-attrs (src-dir dst-dir)
  (let ((src-str (string-right-trim "/" (namestring src-dir)))
        (dst-str (string-right-trim "/" (namestring dst-dir))))
    (labels ((copy-dir (s d)
               (unless (eq (lstat-kind d) :directory)
                 (sb-posix:mkdir d #o755))
               (dolist (name (read-dir-names s))
                 (let* ((sp (concatenate 'string s "/" name))
                        (dp (concatenate 'string d "/" name)))
                   (multiple-value-bind (kind mode size) (lstat-info sp)
                     (declare (ignore size))
                     (cond
                       ((eq kind :directory)
                        (copy-dir sp dp)
                        (ignore-errors (sb-posix:chmod dp (logand mode #o777))))
                       ((eq kind :symlink)
                        (sb-posix:symlink (readlink-raw sp) dp))
                       ((eq kind :regular)
                        (write-file-octets dp (read-file-octets sp))
                        (sb-posix:chmod dp (logand mode #o777)))))))))
      (copy-dir src-str dst-str)
      dst-str)))

(defun delete-tree-no-follow (path)
  (let* ((p (string-right-trim "/" (namestring path)))
         (kind (lstat-kind p)))
    (cond
      ((null kind) nil)
      ((eq kind :directory)
       (dolist (name (read-dir-names p))
         (delete-tree-no-follow (concatenate 'string p "/" name)))
       (sb-posix:rmdir p)
       t)
      (t
       (sb-posix:unlink p)
       t))))

(defparameter *temp-counter* 0)

(defun create-temp-dir (&optional (prefix "axiom-"))
  (let ((base (string-right-trim "/" (or (uiop:getenv "TMPDIR") "/tmp")))
        (pid (sb-posix:getpid)))
    (loop for attempt from 0 below 100
          for cnt = (incf *temp-counter*)
          for ts = (get-internal-real-time)
          for path = (format nil "~A/~A~D-~D-~D" base prefix pid ts cnt)
          do (handler-case
                 (progn
                   (sb-posix:mkdir path #o700)
                   (return path))
               (sb-posix:syscall-error (e)
                 (unless (= (sb-posix:syscall-errno e) sb-posix:eexist)
                   (axv:operational! "Failed to create temporary directory"
                                     (axv:ax-map-of "path" (axv:make-ax-str path))))))
          finally (axv:operational! "Exhausted temporary directory creation attempts" nil))))

(defun create-temp-file-path (dir &optional (prefix "tmp-") (suffix ""))
  (let ((d (string-right-trim "/" (namestring dir)))
        (cnt (incf *temp-counter*))
        (pid (sb-posix:getpid)))
    (format nil "~A/~A~D-~D~A" d prefix pid cnt suffix)))
