;;;; Pure Spec 0005 capability model and reporting helpers (axiom.capability).
;;;; Zero I/O, network, or subprocess side effects.

(in-package #:axiom.capability)

(defparameter +r8-answers+
  (axv:ax-vec-of (axv:make-kw "capability" "checks-write?")
                 (axv:make-kw "capability" "protection-readable?")
                 (axv:make-kw "capability" "protections-configurable?")))

(defun compute-capability (answers)
  (axv:ensure! (axv:ax-map-p answers) "Expected capability answers map" nil)
  (let ((evaluator (axv:ax-map-get-kw answers "capability/trusted-evaluator")))
    (axv:ensure! (and (axv:ax-str-p evaluator)
                      (axv:non-blank-str-p (axv:ax-str-val evaluator)))
                 "Missing or blank :capability/trusted-evaluator" nil)
    (let* ((w (eq (axv:ax-map-get-kw answers "capability/checks-write?") axv:+true+))
           (r (eq (axv:ax-map-get-kw answers "capability/protection-readable?") axv:+true+))
           (c (eq (axv:ax-map-get-kw answers "capability/protections-configurable?") axv:+true+))
           (reasons nil))
      (unless w (push (axv:kw "no-checks-write") reasons))
      (unless r (push (axv:kw "protection-unreadable") reasons))
      (unless c (push (axv:kw "protections-unconfigurable") reasons))
      (setf reasons (nreverse reasons))
      (let ((mode (if (null reasons) (axv:kw "enforcement") (axv:kw "advisory"))))
        (axv:ax-map-of
         "capability/mode" mode
         "capability/trusted-evaluator" evaluator
         "capability/checks-write?" (axv:ax-bool-of w)
         "capability/protection-readable?" (axv:ax-bool-of r)
         "capability/protections-configurable?" (axv:ax-bool-of c)
         "capability/advisory-reasons" (axv:seq->ax-vec reasons))))))

(defun enforcing-p (capability)
  (and (axv:ax-map-p capability)
       (axv:kw-is (axv:ax-map-get-kw capability "capability/mode") nil "enforcement")
       (let ((reasons (axv:ax-map-get-kw capability "capability/advisory-reasons")))
         (or (null reasons) (axv:ax-nil-p reasons) (axv:ax-empty-p reasons)))))

(defun advisory-p (capability)
  (and (axv:ax-map-p capability)
       (axv:kw-is (axv:ax-map-get-kw capability "capability/mode") nil "advisory")))

(defun advisory-report (capability decision)
  (axv:ensure! (advisory-p capability) "Advisory report requires an advisory capability record" nil)
  (axv:ensure! (and (axv:ax-map-p decision)
                    (axv:ax-map-contains-kw? decision "gate/decision"))
               "Advisory report requires a valid gate evaluation decision" nil)
  (let ((reasons (or (axv:ax-map-get-kw capability "capability/advisory-reasons")
                     (axv:ax-vec-of))))
    (axv:ax-map-of
     "report/mode" (axv:kw "advisory")
     "report/evaluation" decision
     "report/provider-writes" (axv:make-ax-int 0)
     "report/enforcement-claimed" axv:+false+
     "report/advisory-reasons" reasons)))

(defun protection-observation (raw)
  (axv:ensure! (axv:ax-map-p raw) "Expected protection observation map" nil)
  (let ((req-checks (axv:ax-map-get-kw raw "protection/required-checks"))
        (req-approvals (axv:ax-map-get-kw raw "protection/required-approval-count"))
        (dismiss (axv:ax-map-get-kw raw "protection/dismiss-stale-reviews?"))
        (admins (axv:ax-map-get-kw raw "protection/enforce-admins?")))
    (axv:ensure! (axv:ax-vec-p req-checks) "Expected :protection/required-checks vector" nil)
    (axv:ensure! (axv:non-neg-int-p req-approvals) "Expected non-negative :protection/required-approval-count" nil)
    (axv:ensure! (axv:ax-bool-p dismiss) "Expected boolean :protection/dismiss-stale-reviews?" nil)
    (axv:ensure! (axv:ax-bool-p admins) "Expected boolean :protection/enforce-admins?" nil)
    (let ((clean-checks
            (axv:seq->ax-vec
             (loop for item across (axv:ax-vec-items req-checks)
                   do (axv:ensure! (axv:ax-map-p item) "Expected check entry map" nil)
                      (let ((cid (axv:ax-map-get-kw item "check/id")))
                        (axv:ensure! (axv:pos-int-p cid) "Expected positive integer :check/id" nil))
                   collect (axv:ax-map-of "check/id" (axv:ax-map-get-kw item "check/id"))))))
      (axv:ax-map-of
       "protection/required-checks" clean-checks
       "protection/required-approval-count" req-approvals
       "protection/dismiss-stale-reviews?" dismiss
       "protection/enforce-admins?" admins))))

(defun merge-group-candidate (raw)
  (axv:ensure! (axv:ax-map-p raw) "Expected merge-group candidate map" nil)
  (let ((head (axv:ax-map-get-kw raw "candidate/merge-group-head"))
        (prs (axv:ax-map-get-kw raw "candidate/grouped-prs")))
    (axv:ensure! (and (axv:ax-str-p head) (axv:sha40-str-p (axv:ax-str-val head)))
                 "Invalid :candidate/merge-group-head" nil)
    (axv:ensure! (and (axv:ax-vec-p prs) (plusp (length (axv:ax-vec-items prs))))
                 "Expected non-empty :candidate/grouped-prs" nil)
    (let ((clean-prs
            (axv:seq->ax-vec
             (loop for pr across (axv:ax-vec-items prs)
                   do (axv:ensure! (axv:ax-map-p pr) "Expected PR map in grouped-prs" nil)
                      (let ((repo (axv:ax-map-get-kw pr "candidate/repo"))
                            (num (axv:ax-map-get-kw pr "candidate/pr")))
                        (axv:ensure! (and (axv:ax-str-p repo) (axv:repo-slug-p (axv:ax-str-val repo)))
                                     "Invalid :candidate/repo in grouped-prs" nil)
                        (axv:ensure! (axv:pos-int-p num) "Invalid :candidate/pr in grouped-prs" nil))
                   collect (axv:ax-map-of "candidate/repo" (axv:ax-map-get-kw pr "candidate/repo")
                                          "candidate/pr" (axv:ax-map-get-kw pr "candidate/pr"))))))
      (axv:ax-map-of
       "candidate/kind" (axv:kw "merge-group")
       "candidate/merge-group-head" head
       "candidate/grouped-prs" clean-prs))))

(defun admin-bypass-event (raw)
  (axv:ensure! (axv:ax-map-p raw) "Expected admin-bypass map" nil)
  (let ((actor (axv:ax-map-get-kw raw "bypass/actor"))
        (reason (axv:ax-map-get-kw raw "bypass/reason")))
    (axv:ensure! (and (axv:ax-str-p actor) (axv:non-blank-str-p (axv:ax-str-val actor)))
                 "Missing or blank :bypass/actor" nil)
    (axv:ensure! (and (axv:ax-str-p reason) (axv:non-blank-str-p (axv:ax-str-val reason)))
                 "Missing or blank :bypass/reason" nil)
    (axv:ax-map-of
     "event/kind" (axv:make-kw "governance" "admin-bypass")
     "governance/actor" actor
     "governance/reason" reason)))
