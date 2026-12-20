;;;; Pure Spec 0005 policy pinning, approval chains, and candidate-branch rejection.
;;;; Zero I/O, network, or subprocess side effects.

(in-package #:axiom.policy)

(defparameter +approval-event-kind+ (axv:make-kw "governance" "policy-approved"))
(defparameter +revocation-event-kind+ (axv:make-kw "governance" "policy-revoked"))

(defun content-digest (policy)
  (axv:check-strict-data! policy)
  (axc:digest policy))

(defun structural-reject (descriptor candidate-ref)
  (unless (axv:ax-map-p descriptor)
    (return-from structural-reject
      (axv:ax-map-of
       "policy/resolution" (axv:kw "invalid")
       "policy/reason" (axv:kw "malformed-policy-source"))))
  (when (and candidate-ref (not (axv:ax-nil-p candidate-ref)) (not (axv:ax-map-p candidate-ref)))
    (return-from structural-reject
      (axv:ax-map-of
       "policy/resolution" (axv:kw "invalid")
       "policy/reason" (axv:kw "malformed-candidate-ref"))))
  (let ((stype (axv:ax-map-get-kw descriptor "source/type"))
        (cflag (axv:ax-map-get-kw descriptor "source/candidate-branch"))
        (sref (axv:ax-map-get-kw descriptor "source/ref"))
        (c-head (when (axv:ax-map-p candidate-ref)
                  (axv:ax-map-get-kw candidate-ref "candidate/head")))
        (c-branch (when (axv:ax-map-p candidate-ref)
                    (axv:ax-map-get-kw candidate-ref "candidate/branch"))))
    (when (or (axv:kw-is stype nil "candidate-branch")
              (axv:kw-is stype nil "candidate-ref")
              (eq cflag axv:+true+)
              (and (axv:ax-str-p sref) (axv:ax-str-p c-head)
                   (string= (axv:ax-str-val sref) (axv:ax-str-val c-head)))
              (and (axv:ax-str-p sref) (axv:ax-str-p c-branch)
                   (string= (axv:ax-str-val sref) (axv:ax-str-val c-branch))))
      (axv:ax-map-of
       "policy/resolution" (axv:kw "invalid")
       "policy/reason" (axv:kw "policy-source-is-candidate-ref")))))

(defun policy-approve-event (policy approver &optional opts)
  (axv:ensure! (axv:ax-map-p policy) "policy-approve requires a policy content map" nil)
  (let ((approver-str (if (axv:ax-str-p approver) (axv:ax-str-val approver) approver)))
    (axv:ensure! (axv:non-blank-str-p approver-str) "policy-approve requires an approver identity" nil)
    (let* ((opt-map (or opts (axv:ax-map-of)))
           (policy-id (or (let ((v (axv:ax-map-get-kw opt-map "policy-id")))
                            (when (and v (not (axv:ax-nil-p v))) v))
                          (axv:ax-map-get-kw policy "policy/id")))
           (digest (content-digest policy))
           (event-id (let ((v (axv:ax-map-get-kw opt-map "event-id")))
                       (if (and v (not (axv:ax-nil-p v)))
                           v
                           (axv:make-ax-str (format nil "policy-approve-~A" (subseq digest 7 19))))))
           (supersedes (or (axv:ax-map-get-kw opt-map "supersedes") axv:+nil+))
           (approved-at (or (axv:ax-map-get-kw opt-map "approved-at")
                            (axv:make-ax-int 0))))
      (axv:ensure! (and (axv:ax-str-p policy-id) (axv:non-blank-str-p (axv:ax-str-val policy-id)))
                   "policy-approve requires a policy id" nil)
      (axv:ensure! (or (axv:ax-nil-p supersedes)
                       (and (axv:ax-str-p supersedes) (axv:digest-str-p (axv:ax-str-val supersedes))))
                   "policy-approve supersedes must be a sha256 digest" nil)
      (axv:ensure! (and (axv:ax-str-p event-id) (axv:non-blank-str-p (axv:ax-str-val event-id)))
                   "policy-approve requires an event id" nil)
      (axv:ax-map-of
       "event/id" event-id
       "event/kind" +approval-event-kind+
       "governance/policy-id" policy-id
       "governance/digest" (axv:make-ax-str digest)
       "governance/supersedes" supersedes
       "governance/approver" (axv:make-ax-str approver-str)
       "governance/approved-at" approved-at))))

(defun events-list (events)
  (cond
    ((null events) nil)
    ((axv:ax-nil-p events) nil)
    ((axv:ax-vec-p events) (coerce (axv:ax-vec-items events) 'list))
    ((listp events) events)
    (t nil)))

(defun unwrap-str (x)
  (cond
    ((stringp x) x)
    ((axv:ax-str-p x) (axv:ax-str-val x))
    (t nil)))

(defun revoked-p (events digest-or-pid &optional maybe-digest)
  (let ((digest (unwrap-str (or maybe-digest digest-or-pid))))
    (when digest
      (some (lambda (ev)
              (and (axv:ax-map-p ev)
                   (axv:ax-equal (axv:ax-map-get-kw ev "event/kind") +revocation-event-kind+)
                   (let ((d (axv:ax-map-get-kw ev "governance/digest")))
                     (and (axv:ax-str-p d) (string= (axv:ax-str-val d) digest)))))
            (events-list events)))))

(defun approval-for (events policy-id digest)
  (let ((pid-s (unwrap-str policy-id))
        (dig-s (unwrap-str digest))
        (best nil)
        (best-ts -1)
        (best-idx -1))
    (when (and pid-s dig-s)
      (loop for ev in (events-list events)
            for idx from 0
            when (and (axv:ax-map-p ev)
                      (axv:ax-equal (axv:ax-map-get-kw ev "event/kind") +approval-event-kind+)
                      (let ((pid (axv:ax-map-get-kw ev "governance/policy-id"))
                            (dig (axv:ax-map-get-kw ev "governance/digest")))
                        (and (axv:ax-str-p pid) (string= (axv:ax-str-val pid) pid-s)
                             (axv:ax-str-p dig) (string= (axv:ax-str-val dig) dig-s))))
              do (let* ((ts-v (axv:ax-map-get-kw ev "governance/approved-at"))
                        (ts (if (axv:ax-int-p ts-v) (axv:ax-int-val ts-v) 0)))
                   (when (or (null best)
                             (> ts best-ts)
                             (and (= ts best-ts) (> idx best-idx)))
                     (setf best ev best-ts ts best-idx idx)))))
    best))

(defun approval-chain (events policy-id digest)
  (let ((pid-s (unwrap-str policy-id))
        (dig-s (unwrap-str digest))
        (by-digest (make-hash-table :test #'equal)))
    (when (and pid-s dig-s)
      (dolist (ev (events-list events))
        (when (and (axv:ax-map-p ev)
                   (axv:ax-equal (axv:ax-map-get-kw ev "event/kind") +approval-event-kind+)
                   (let ((pid (axv:ax-map-get-kw ev "governance/policy-id"))
                         (dig (axv:ax-map-get-kw ev "governance/digest")))
                     (and (axv:ax-str-p pid) (string= (axv:ax-str-val pid) pid-s)
                          (axv:ax-str-p dig))))
          (setf (gethash (axv:ax-str-val (axv:ax-map-get-kw ev "governance/digest")) by-digest) ev)))
      (when (gethash dig-s by-digest)
        (let ((seen nil)
              (chain nil)
              (cur-dig dig-s))
          (loop while (and cur-dig (not (member cur-dig seen :test #'string=)))
                for ev = (gethash cur-dig by-digest)
                while ev
                do (push cur-dig seen)
                   (push ev chain)
                   (let ((sup (axv:ax-map-get-kw ev "governance/supersedes")))
                     (setf cur-dig (when (and (axv:ax-str-p sup) (axv:digest-str-p (axv:ax-str-val sup)))
                                     (axv:ax-str-val sup)))))
          (axv:seq->ax-vec (nreverse chain)))))))

(defun resolve-policy (descriptor policy-content events candidate-ref)
  (let ((rej (structural-reject descriptor candidate-ref)))
    (when rej (return-from resolve-policy rej)))
  (unless (axv:ax-map-p policy-content)
    (return-from resolve-policy
      (axv:ax-map-of
       "policy/resolution" (axv:kw "invalid")
       "policy/reason" (axv:kw "malformed-policy-content"))))
  (let* ((from-desc (axv:ax-map-get-kw descriptor "source/policy-id"))
         (from-cont (axv:ax-map-get-kw policy-content "policy/id"))
         (has-desc (and from-desc (not (axv:ax-nil-p from-desc))))
         (has-cont (and from-cont (not (axv:ax-nil-p from-cont)))))
    (when (and has-desc has-cont (not (axv:ax-equal from-desc from-cont)))
      (return-from resolve-policy
        (axv:ax-map-of
         "policy/resolution" (axv:kw "invalid")
         "policy/reason" (axv:kw "policy-id-mismatch"))))
    (let ((pid-v (if has-desc from-desc from-cont)))
      (unless (and (axv:ax-str-p pid-v) (axv:non-blank-str-p (axv:ax-str-val pid-v)))
        (return-from resolve-policy
          (axv:ax-map-of
           "policy/resolution" (axv:kw "invalid")
           "policy/reason" (axv:kw "missing-policy-id"))))
      (let* ((pid (axv:ax-str-val pid-v))
             (digest (content-digest policy-content))
             (approval (approval-for events pid digest)))
        (cond
          ((null approval)
           (axv:ax-map-of
            "policy/resolution" (axv:kw "deferred")
            "policy/reason" (axv:kw "no-approved-policy")
            "policy/id" pid-v
            "policy/digest" (axv:make-ax-str digest)
            "policy/content" policy-content))
          ((revoked-p events digest)
           (axv:ax-map-of
            "policy/resolution" (axv:kw "deferred")
            "policy/reason" (axv:kw "policy-approval-revoked")
            "policy/id" pid-v
            "policy/digest" (axv:make-ax-str digest)
            "policy/content" policy-content))
          (t
           (axv:ax-map-of
            "policy/resolution" (axv:kw "ok")
            "policy/id" pid-v
            "policy/digest" (axv:make-ax-str digest)
            "policy/approval-event-id" (axv:ax-map-get-kw approval "event/id")
            "policy/content" policy-content)))))))
