;;;; Thin sb-alien FFI bindings for system libsqlite3.so.0 (axiom.adapters.sqlite).
;;;; Never requires Quicklisp or foreign C wrapper builds; always uses
;;;; SQLITE_TRANSIENT with pinned UTF-8 octet buffers for GC safety.

(in-package #:axiom.adapters.sqlite)

(defparameter *sqlite-loaded-p* nil)

(defun ensure-sqlite! ()
  (unless *sqlite-loaded-p*
    (let ((loaded nil))
      (dolist (lib '("libsqlite3.so.0" "libsqlite3.so" "/usr/lib/x86_64-linux-gnu/libsqlite3.so.0" "libsqlite3.dylib"))
        (unless loaded
          (handler-case
              (progn
                (sb-alien:load-shared-object lib :dont-save t)
                (setf loaded t))
            (error () nil))))
      (unless loaded
        (axv:operational! "Unable to load libsqlite3 shared object" nil))
      (setf *sqlite-loaded-p* t)))
  t)

(pushnew (lambda () (setf *sqlite-loaded-p* nil)) sb-ext:*save-hooks*)

(defconstant +sqlite-ok+ 0)
(defconstant +sqlite-row+ 100)
(defconstant +sqlite-done+ 101)
(defconstant +sqlite-open-readonly+ 1)
(defconstant +sqlite-open-readwrite+ 2)
(defconstant +sqlite-open-create+ 4)

(defconstant +sqlite-integer+ 1)
(defconstant +sqlite-float+ 2)
(defconstant +sqlite-text+ 3)
(defconstant +sqlite-blob+ 4)
(defconstant +sqlite-null+ 5)

(defun sqlite-transient-sap ()
  (sb-sys:int-sap (ldb (byte 64 0) -1)))

(sb-alien:define-alien-routine ("sqlite3_open_v2" %sqlite3-open-v2) sb-alien:int
  (filename (* sb-alien:unsigned-char))
  (ppdb (* sb-alien:system-area-pointer))
  (flags sb-alien:int)
  (zvfs sb-alien:system-area-pointer))

(sb-alien:define-alien-routine ("sqlite3_close_v2" %sqlite3-close-v2) sb-alien:int
  (db sb-alien:system-area-pointer))

(sb-alien:define-alien-routine ("sqlite3_busy_timeout" %sqlite3-busy-timeout) sb-alien:int
  (db sb-alien:system-area-pointer)
  (ms sb-alien:int))

(sb-alien:define-alien-routine ("sqlite3_exec" %sqlite3-exec) sb-alien:int
  (db sb-alien:system-area-pointer)
  (sql (* sb-alien:unsigned-char))
  (callback sb-alien:system-area-pointer)
  (arg sb-alien:system-area-pointer)
  (errmsg (* sb-alien:system-area-pointer)))

(sb-alien:define-alien-routine ("sqlite3_free" %sqlite3-free) sb-alien:void
  (ptr sb-alien:system-area-pointer))

(sb-alien:define-alien-routine ("sqlite3_prepare_v2" %sqlite3-prepare-v2) sb-alien:int
  (db sb-alien:system-area-pointer)
  (sql (* sb-alien:unsigned-char))
  (nbyte sb-alien:int)
  (ppstmt (* sb-alien:system-area-pointer))
  (pztail sb-alien:system-area-pointer))

(sb-alien:define-alien-routine ("sqlite3_step" %sqlite3-step) sb-alien:int
  (stmt sb-alien:system-area-pointer))

(sb-alien:define-alien-routine ("sqlite3_finalize" %sqlite3-finalize) sb-alien:int
  (stmt sb-alien:system-area-pointer))

(sb-alien:define-alien-routine ("sqlite3_column_count" %sqlite3-column-count) sb-alien:int
  (stmt sb-alien:system-area-pointer))

(sb-alien:define-alien-routine ("sqlite3_column_name" %sqlite3-column-name) sb-alien:system-area-pointer
  (stmt sb-alien:system-area-pointer)
  (col sb-alien:int))

(sb-alien:define-alien-routine ("sqlite3_column_type" %sqlite3-column-type) sb-alien:int
  (stmt sb-alien:system-area-pointer)
  (col sb-alien:int))

(sb-alien:define-alien-routine ("sqlite3_column_int64" %sqlite3-column-int64) sb-alien:long-long
  (stmt sb-alien:system-area-pointer)
  (col sb-alien:int))

(sb-alien:define-alien-routine ("sqlite3_column_text" %sqlite3-column-text) sb-alien:system-area-pointer
  (stmt sb-alien:system-area-pointer)
  (col sb-alien:int))

(sb-alien:define-alien-routine ("sqlite3_column_blob" %sqlite3-column-blob) sb-alien:system-area-pointer
  (stmt sb-alien:system-area-pointer)
  (col sb-alien:int))

(sb-alien:define-alien-routine ("sqlite3_column_bytes" %sqlite3-column-bytes) sb-alien:int
  (stmt sb-alien:system-area-pointer)
  (col sb-alien:int))

(sb-alien:define-alien-routine ("sqlite3_bind_null" %sqlite3-bind-null) sb-alien:int
  (stmt sb-alien:system-area-pointer)
  (idx sb-alien:int))

(sb-alien:define-alien-routine ("sqlite3_bind_int64" %sqlite3-bind-int64) sb-alien:int
  (stmt sb-alien:system-area-pointer)
  (idx sb-alien:int)
  (val sb-alien:long-long))

(sb-alien:define-alien-routine ("sqlite3_bind_text" %sqlite3-bind-text) sb-alien:int
  (stmt sb-alien:system-area-pointer)
  (idx sb-alien:int)
  (val sb-alien:system-area-pointer)
  (n sb-alien:int)
  (destructor sb-alien:system-area-pointer))

(sb-alien:define-alien-routine ("sqlite3_bind_blob" %sqlite3-bind-blob) sb-alien:int
  (stmt sb-alien:system-area-pointer)
  (idx sb-alien:int)
  (val sb-alien:system-area-pointer)
  (n sb-alien:int)
  (destructor sb-alien:system-area-pointer))

(sb-alien:define-alien-routine ("sqlite3_changes" %sqlite3-changes) sb-alien:int
  (db sb-alien:system-area-pointer))

(sb-alien:define-alien-routine ("sqlite3_errmsg" %sqlite3-errmsg) sb-alien:system-area-pointer
  (db sb-alien:system-area-pointer))

(defun c-utf8-zbytes (str)
  (let* ((oct (axc:utf8-encode str))
         (n (length oct))
         (buf (make-array (1+ n) :element-type '(unsigned-byte 8) :initial-element 0)))
    (replace buf oct)
    buf))

(defun sap->utf8-string (sap &optional nbytes)
  (if (sb-sys:sap= sap (sb-sys:int-sap 0))
      ""
      (let* ((n (or nbytes
                    (loop for i from 0
                          until (zerop (sb-sys:sap-ref-8 sap i))
                          finally (return i))))
             (buf (make-array n :element-type '(unsigned-byte 8))))
        (loop for i from 0 below n
              do (setf (aref buf i) (sb-sys:sap-ref-8 sap i)))
        (axr:decode-strict-utf8! buf))))

(defun sqlite-err-msg (db)
  (if (sb-sys:sap= db (sb-sys:int-sap 0))
      "sqlite error"
      (sap->utf8-string (%sqlite3-errmsg db))))

(defun db-open (path &key create read-only)
  (ensure-sqlite!)
  (let* ((flags (cond
                  (read-only +sqlite-open-readonly+)
                  (create (logior +sqlite-open-readwrite+ +sqlite-open-create+))
                  (t +sqlite-open-readwrite+)))
         (pbytes (c-utf8-zbytes (namestring path))))
    (sb-alien:with-alien ((pdb sb-alien:system-area-pointer))
      (setf pdb (sb-sys:int-sap 0))
      (sb-sys:with-pinned-objects (pbytes)
        (let ((rc (%sqlite3-open-v2 (sb-alien:sap-alien (sb-sys:vector-sap pbytes)
                                                        (* sb-alien:unsigned-char))
                                    (sb-alien:addr pdb)
                                    flags
                                    (sb-sys:int-sap 0))))
          (if (= rc +sqlite-ok+)
              pdb
              (let ((msg (sqlite-err-msg pdb)))
                (unless (sb-sys:sap= pdb (sb-sys:int-sap 0))
                  (%sqlite3-close-v2 pdb))
                (axv:operational! "Failed to open SQLite database"
                                  (axv:ax-map-of "path" (axv:make-ax-str (namestring path))
                                                 "detail" (axv:make-ax-str msg))))))))))

(defun db-close (db)
  (when (and db (not (sb-sys:sap= db (sb-sys:int-sap 0))))
    (%sqlite3-close-v2 db))
  t)

(defun db-busy-timeout (db ms)
  (let ((rc (%sqlite3-busy-timeout db ms)))
    (unless (= rc +sqlite-ok+)
      (axv:operational! "Failed to set sqlite busy_timeout"
                        (axv:ax-map-of "detail" (axv:make-ax-str (sqlite-err-msg db)))))
    t))

(defun db-exec (db sql)
  (let ((sbytes (c-utf8-zbytes sql)))
    (sb-alien:with-alien ((perr sb-alien:system-area-pointer))
      (setf perr (sb-sys:int-sap 0))
      (sb-sys:with-pinned-objects (sbytes)
        (let ((rc (%sqlite3-exec db
                                 (sb-alien:sap-alien (sb-sys:vector-sap sbytes)
                                                     (* sb-alien:unsigned-char))
                                 (sb-sys:int-sap 0)
                                 (sb-sys:int-sap 0)
                                 (sb-alien:addr perr))))
          (unless (= rc +sqlite-ok+)
            (let ((msg (if (sb-sys:sap= perr (sb-sys:int-sap 0))
                           (sqlite-err-msg db)
                           (prog1 (sap->utf8-string perr)
                             (%sqlite3-free perr)))))
              (axv:operational! "SQLite exec failed"
                                (axv:ax-map-of "detail" (axv:make-ax-str msg)
                                               "rc" (axv:make-ax-int rc)))))))))
  t)

(defun bind-param (db stmt idx val)
  (let ((rc
          (cond
            ((or (null val) (eq val :null) (axv:ax-nil-p val))
             (%sqlite3-bind-null stmt idx))
            ((integerp val)
             (%sqlite3-bind-int64 stmt idx val))
            ((axv:ax-int-p val)
             (%sqlite3-bind-int64 stmt idx (axv:ax-int-val val)))
            ((stringp val)
             (let ((oct (axc:utf8-encode val)))
               (sb-sys:with-pinned-objects (oct)
                 (%sqlite3-bind-text stmt idx (sb-sys:vector-sap oct)
                                     (length oct) (sqlite-transient-sap)))))
            ((axv:ax-str-p val)
             (let ((oct (axc:utf8-encode (axv:ax-str-val val))))
               (sb-sys:with-pinned-objects (oct)
                 (%sqlite3-bind-text stmt idx (sb-sys:vector-sap oct)
                                     (length oct) (sqlite-transient-sap)))))
            ((typep val '(vector (unsigned-byte 8)))
             (let ((oct (coerce val '(simple-array (unsigned-byte 8) (*)))))
               (sb-sys:with-pinned-objects (oct)
                 (%sqlite3-bind-blob stmt idx (sb-sys:vector-sap oct)
                                     (length oct) (sqlite-transient-sap)))))
            (t
             (axv:invalid! "Unsupported SQLite parameter type" nil)))))
    (unless (= rc +sqlite-ok+)
      (axv:operational! "SQLite bind failed"
                        (axv:ax-map-of "detail" (axv:make-ax-str (sqlite-err-msg db))
                                       "rc" (axv:make-ax-int rc))))))

(defun read-column-val (stmt col)
  (let ((tp (%sqlite3-column-type stmt col)))
    (cond
      ((= tp +sqlite-null+) nil)
      ((= tp +sqlite-integer+) (%sqlite3-column-int64 stmt col))
      ((= tp +sqlite-text+)
       (let ((ptr (%sqlite3-column-text stmt col))
             (n (%sqlite3-column-bytes stmt col)))
         (sap->utf8-string ptr n)))
      ((= tp +sqlite-blob+)
       (let* ((ptr (%sqlite3-column-blob stmt col))
              (n (%sqlite3-column-bytes stmt col))
              (buf (make-array n :element-type '(unsigned-byte 8))))
         (unless (sb-sys:sap= ptr (sb-sys:int-sap 0))
           (loop for i from 0 below n
                 do (setf (aref buf i) (sb-sys:sap-ref-8 ptr i))))
         buf))
      (t
       (let ((ptr (%sqlite3-column-text stmt col))
             (n (%sqlite3-column-bytes stmt col)))
         (sap->utf8-string ptr n))))))

(defun prepare-and-run (db sql params fetch-rows-p)
  (let ((sbytes (c-utf8-zbytes sql)))
    (sb-alien:with-alien ((pstmt sb-alien:system-area-pointer))
      (setf pstmt (sb-sys:int-sap 0))
      (sb-sys:with-pinned-objects (sbytes)
        (let ((rc (%sqlite3-prepare-v2 db
                                       (sb-alien:sap-alien (sb-sys:vector-sap sbytes)
                                                           (* sb-alien:unsigned-char))
                                       (1- (length sbytes))
                                       (sb-alien:addr pstmt)
                                       (sb-sys:int-sap 0))))
          (unless (= rc +sqlite-ok+)
            (axv:operational! "SQLite prepare failed"
                              (axv:ax-map-of "detail" (axv:make-ax-str (sqlite-err-msg db))
                                             "rc" (axv:make-ax-int rc))))))
      (unwind-protect
           (progn
             (loop for idx from 1
                   for p in params
                   do (bind-param db pstmt idx p))
             (if fetch-rows-p
                 (let* ((ncols (%sqlite3-column-count pstmt))
                        (colnames (loop for c from 0 below ncols
                                        collect (string-downcase
                                                 (sap->utf8-string (%sqlite3-column-name pstmt c)))))
                        (rows nil))
                   (loop for rc = (%sqlite3-step pstmt)
                         do (cond
                              ((= rc +sqlite-row+)
                               (push (loop for c from 0 below ncols
                                           for cn in colnames
                                           collect (cons cn (read-column-val pstmt c)))
                                     rows))
                              ((= rc +sqlite-done+)
                               (return (nreverse rows)))
                              (t
                               (axv:operational! "SQLite step failed"
                                                 (axv:ax-map-of "detail" (axv:make-ax-str (sqlite-err-msg db))
                                                                "rc" (axv:make-ax-int rc)))))))
                 (let ((rc (%sqlite3-step pstmt)))
                   (unless (or (= rc +sqlite-done+) (= rc +sqlite-row+))
                     (axv:operational! "SQLite update step failed"
                                       (axv:ax-map-of "detail" (axv:make-ax-str (sqlite-err-msg db))
                                                      "rc" (axv:make-ax-int rc)
                                                      "sqlite-code" (axv:make-ax-int rc))))
                   (%sqlite3-changes db))))
        (unless (sb-sys:sap= pstmt (sb-sys:int-sap 0))
          (%sqlite3-finalize pstmt))))))

(defun db-query-all (db sql &rest params)
  (prepare-and-run db sql params t))

(defun db-query-one (db sql &rest params)
  (first (prepare-and-run db sql params t)))

(defun db-update (db sql &rest params)
  (prepare-and-run db sql params nil))

(defmacro with-tx ((db) &body body)
  `(progn
     (db-exec ,db "BEGIN")
     (let ((%committed nil))
       (unwind-protect
            (prog1 (progn ,@body)
              (db-exec ,db "COMMIT")
              (setf %committed t))
         (unless %committed
           (ignore-errors (db-exec ,db "ROLLBACK")))))))

(defmacro with-immediate-tx ((db) &body body)
  `(progn
     (db-exec ,db "BEGIN IMMEDIATE")
     (let ((%committed nil))
       (unwind-protect
            (prog1 (progn ,@body)
              (db-exec ,db "COMMIT")
              (setf %committed t))
         (unless %committed
           (ignore-errors (db-exec ,db "ROLLBACK")))))))
