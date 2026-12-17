;;;; Explicit symlink-safe worktree adapter (axiom.adapters.worktree).
;;;; Confines paths lexically, preserves attributes/symlinks on copy, and hashes
;;;; raw bytes without dereferencing symlinks into external roots.

(in-package #:axiom.adapters.worktree)

(defun ax-str-or-cl (v)
  (cond
    ((stringp v) v)
    ((axv:ax-str-p v) (axv:ax-str-val v))
    (t nil)))

(defun worktree-id (task-id base-identity)
  (let* ((tstr (or (ax-str-or-cl task-id) ""))
         (bstr (or (ax-str-or-cl base-identity) ""))
         (d (axc:digest (axv:make-ax-str (format nil "~A/~A" tstr bstr)))))
    (format nil "wt-~A" (subseq d 7 23))))

(defun create-worktree (opts)
  (unless (axv:ax-map-p opts)
    (return-from create-worktree
      (axv:ax-map-of "worktree/ok" axv:+false+ "worktree/reason" (axv:kw "malformed"))))
  (let ((task-id (ax-str-or-cl (axv:ax-map-get-kw opts "worktree/task-id")))
        (base-id (ax-str-or-cl (axv:ax-map-get-kw opts "worktree/base-identity")))
        (root (ax-str-or-cl (axv:ax-map-get-kw opts "worktree/root")))
        (seed-raw (axv:ax-map-get-kw opts "worktree/seed"))
        (seed (ax-str-or-cl (axv:ax-map-get-kw opts "worktree/seed"))))
    (unless (and (axv:non-blank-str-p task-id)
                 (axv:non-blank-str-p base-id)
                 (axv:non-blank-str-p root))
      (return-from create-worktree
        (axv:ax-map-of "worktree/ok" axv:+false+ "worktree/reason" (axv:kw "malformed"))))
    (when (and seed-raw (not (axv:ax-nil-p seed-raw)))
      (unless (and (stringp seed) (axfs:directory-p seed))
        (return-from create-worktree
          (axv:ax-map-of "worktree/ok" axv:+false+ "worktree/reason" (axv:kw "seed-unavailable")))))
    (let* ((wid (worktree-id task-id base-id))
           (root-clean (string-right-trim "/" root))
           (wt-path (format nil "~A/~A" root-clean wid)))
      (unless (axfs:directory-p wt-path)
        (ensure-directories-exist (uiop:ensure-directory-pathname wt-path))
        (unless (axfs:directory-p wt-path)
          (sb-posix:mkdir wt-path #o755))
        (when (and seed (stringp seed))
          (axfs:copy-tree-preserving-attrs seed wt-path)))
      (axv:ax-map-of
       "worktree/ok" axv:+true+
       "worktree/id" (axv:make-ax-str wid)
       "worktree/path" (axv:make-ax-str wt-path)
       "worktree/task-id" (axv:make-ax-str task-id)
       "worktree/base-identity" (axv:make-ax-str base-id)
       "worktree/root" (axv:make-ax-str root)))))

(defun resolve-path (worktree rel-path)
  (unless (and (axv:ax-map-p worktree)
               (axv:non-blank-str-p (ax-str-or-cl (axv:ax-map-get-kw worktree "worktree/path")))
               (stringp (ax-str-or-cl rel-path)))
    (return-from resolve-path
      (axv:ax-map-of "worktree/ok" axv:+false+ "worktree/reason" (axv:kw "malformed"))))
  (let ((wt-path (string-right-trim "/" (ax-str-or-cl (axv:ax-map-get-kw worktree "worktree/path"))))
        (rel (ax-str-or-cl rel-path)))
    (when (or (axv:str-blank-p rel)
              (char= (char rel 0) #\/)
              (position (code-char 0) rel))
      (return-from resolve-path
        (axv:ax-map-of "worktree/ok" axv:+false+ "worktree/reason" (axv:kw "path-escape"))))
    (let ((stack nil))
      (dolist (seg (axv:str-split rel #\/))
        (cond
          ((or (string= seg "") (string= seg ".")))
          ((string= seg "..")
           (if stack
               (pop stack)
               (return-from resolve-path
                 (axv:ax-map-of "worktree/ok" axv:+false+
                                "worktree/reason" (axv:kw "path-escape")))))
          (t (push seg stack))))
      (let* ((parts (nreverse stack))
             (joined (axv:str-join "/" parts))
             (full (if (zerop (length joined))
                       wt-path
                       (format nil "~A/~A" wt-path joined))))
        (axv:ax-map-of
         "worktree/ok" axv:+true+
         "worktree/path" (axv:make-ax-str full))))))

(defun destroy-worktree (worktree)
  (unless (axv:ax-map-p worktree)
    (return-from destroy-worktree
      (axv:ax-map-of "worktree/ok" axv:+false+ "worktree/reason" (axv:kw "malformed"))))
  (let ((wid (ax-str-or-cl (axv:ax-map-get-kw worktree "worktree/id")))
        (wpath (ax-str-or-cl (axv:ax-map-get-kw worktree "worktree/path")))
        (root (ax-str-or-cl (axv:ax-map-get-kw worktree "worktree/root"))))
    (unless (and (axv:non-blank-str-p wid)
                 (axv:non-blank-str-p wpath)
                 (axv:non-blank-str-p root)
                 (string= (string-right-trim "/" wpath)
                          (format nil "~A/~A" (string-right-trim "/" root) wid)))
      (return-from destroy-worktree
        (axv:ax-map-of "worktree/ok" axv:+false+ "worktree/reason" (axv:kw "malformed"))))
    (axfs:delete-tree-no-follow wpath)
    (axv:ax-map-of "worktree/ok" axv:+true+ "worktree/id" (axv:make-ax-str wid))))

(defun tree-entries-table (dir)
  (let ((tbl (make-hash-table :test #'equal)))
    (dolist (ent (axfs:list-files-recursive dir :include-symlinks t))
      (let* ((rel (getf ent :rel))
             (abs (getf ent :abs))
             (kind (getf ent :kind)))
        (cond
          ((eq kind :symlink)
           (let ((tgt (axfs:readlink-raw abs)))
             (setf (gethash rel tbl)
                   (cons (axc:sha256-bytes (axc:utf8-encode tgt)) t))))
          ((eq kind :regular)
           (setf (gethash rel tbl)
                 (cons (axc:sha256-bytes (axfs:read-file-octets abs)) nil))))))
    tbl))

(defun diff-worktree (worktree base-dir)
  (unless (axv:ax-map-p worktree)
    (return-from diff-worktree
      (axv:ax-map-of "worktree/ok" axv:+false+ "worktree/reason" (axv:kw "malformed"))))
  (let ((wpath (ax-str-or-cl (axv:ax-map-get-kw worktree "worktree/path")))
        (bdir (ax-str-or-cl base-dir)))
    (unless (and (axv:non-blank-str-p wpath) (axv:non-blank-str-p bdir))
      (return-from diff-worktree
        (axv:ax-map-of "worktree/ok" axv:+false+ "worktree/reason" (axv:kw "malformed"))))
    (unless (axfs:directory-p bdir)
      (return-from diff-worktree
        (axv:ax-map-of "worktree/ok" axv:+false+ "worktree/reason" (axv:kw "base-unavailable"))))
    (unless (axfs:directory-p wpath)
      (return-from diff-worktree
        (axv:ax-map-of "worktree/ok" axv:+false+ "worktree/reason" (axv:kw "worktree-unavailable"))))
    (let ((base-tbl (tree-entries-table bdir))
          (wt-tbl (tree-entries-table wpath))
          (all-paths (make-hash-table :test #'equal))
          (ops nil))
      (maphash (lambda (k _) (declare (ignore _)) (setf (gethash k all-paths) t)) base-tbl)
      (maphash (lambda (k _) (declare (ignore _)) (setf (gethash k all-paths) t)) wt-tbl)
      (let ((sorted-paths nil))
        (maphash (lambda (k _) (declare (ignore _)) (push k sorted-paths)) all-paths)
        (setf sorted-paths (sort sorted-paths #'axc:utf16<))
        (dolist (p sorted-paths)
          (let ((b (gethash p base-tbl))
                (w (gethash p wt-tbl)))
            (cond
              ((null b)
               (push (axv:ax-map-of
                      "diff/path" (axv:make-ax-str p)
                      "diff/op" (axv:kw "add")
                      "diff/digest" (axv:make-ax-str (car w))
                      "diff/symlink?" (axv:ax-bool-of (cdr w)))
                     ops))
              ((null w)
               (push (axv:ax-map-of
                      "diff/path" (axv:make-ax-str p)
                      "diff/op" (axv:kw "delete")
                      "diff/digest" (axv:make-ax-str (car b))
                      "diff/symlink?" axv:+false+)
                     ops))
              ((or (not (string= (car b) (car w)))
                   (not (eq (cdr b) (cdr w))))
               (push (axv:ax-map-of
                      "diff/path" (axv:make-ax-str p)
                      "diff/op" (axv:kw "modify")
                      "diff/digest" (axv:make-ax-str (car w))
                      "diff/symlink?" (axv:ax-bool-of (cdr w)))
                     ops))))))
      (axv:ax-map-of
       "worktree/ok" axv:+true+
       "diff/operations" (axv:seq->ax-vec (nreverse ops))))))
