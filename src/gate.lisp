;;;; Pure Spec 0005 gate evaluator (axiom.gate).
;;;; Never executes candidate code, never trusts titles over workflow/check IDs,
;;;; rejects forged :trust/remote-ci claims, and enforces policy-path integrity.

(in-package #:axiom.gate)

(defparameter +terminal-conclusions+ '("failure" "cancelled" "timed-out"))

(defun non-blank-ax-str-p (v)
  (and (axv:ax-str-p v) (axv:non-blank-str-p (axv:ax-str-val v))))

(defun sha40-ax-str-p (v)
  (and (axv:ax-str-p v) (axv:sha40-str-p (axv:ax-str-val v))))

(defun coll-items (v)
  (cond
    ((null v) nil)
    ((axv:ax-nil-p v) nil)
    ((axv:ax-vec-p v) (coerce (axv:ax-vec-items v) 'list))
    ((axv:ax-set-p v) (coerce (axv:ax-set-items v) 'list))
    ((axv:ax-list-p v) (coerce (axv:ax-list-items v) 'list))
    (t nil)))

(defun policy-path-touched-p (obs reserved-paths)
  (let ((files (and (axv:ax-map-p obs) (axv:ax-map-get-kw obs "observation/changed-files")))
        (res-list (if (or (axv:ax-vec-p reserved-paths)
                          (axv:ax-set-p reserved-paths)
                          (axv:ax-list-p reserved-paths))
                      (coll-items reserved-paths)
                      (when (listp reserved-paths) reserved-paths))))
    (and files (or (axv:ax-vec-p files) (axv:ax-list-p files) (axv:ax-set-p files))
         res-list
         (loop for f in (coll-items files)
               for fstr = (if (axv:ax-str-p f) (axv:ax-str-val f) (when (stringp f) f))
               thereis (and fstr
                            (loop for r in res-list
                                  for rstr = (if (axv:ax-str-p r) (axv:ax-str-val r) (when (stringp r) r))
                                  thereis (and rstr (axv:str-starts-with-p fstr rstr))))))))

(defun match-check-run (gate check-runs)
  (let ((target-id (axv:ax-map-get-kw gate "gate/check-run-id"))
        (target-wf (axv:ax-map-get-kw gate "gate/workflow-identity")))
    (loop for r in (coll-items check-runs)
          when (and (axv:ax-map-p r)
                    (axv:ax-equal target-id (axv:ax-map-get-kw r "check/id"))
                    (axv:ax-equal target-wf (axv:ax-map-get-kw r "check/workflow-identity")))
            return r)))

(defun check-run-current-p (run obs)
  (let ((rbase (axv:ax-map-get-kw run "check/base"))
        (rhead (axv:ax-map-get-kw run "check/head"))
        (obase (axv:ax-map-get-kw obs "observation/base"))
        (ohead (axv:ax-map-get-kw obs "observation/head")))
    (and (sha40-ax-str-p rbase)
         (sha40-ax-str-p rhead)
         (axv:ax-equal rbase obase)
         (axv:ax-equal rhead ohead))))

(defun forged-remote-ci-claim-p (run trusted-evaluator obs-current-p)
  (let* ((remote-ci (axv:make-kw "trust" "remote-ci"))
         (ctrust (axv:ax-map-get-kw run "check/trust"))
         (tmarks (axv:ax-map-get-kw run "check/trust-marks"))
         (claims-p (or (axv:ax-equal ctrust remote-ci)
                       (some (lambda (m) (axv:ax-equal m remote-ci))
                             (coll-items tmarks))))
         (pub (axv:ax-map-get-kw run "check/publication"))
         (te-str (cond ((stringp trusted-evaluator) trusted-evaluator)
                       ((axv:ax-str-p trusted-evaluator) (axv:ax-str-val trusted-evaluator))
                       (t nil)))
         (bound-p (and (axv:ax-map-p pub)
                       (axv:non-blank-str-p te-str)
                       (let ((pe (axv:ax-map-get-kw pub "publication/evaluator")))
                         (and (axv:ax-str-p pe) (string= te-str (axv:ax-str-val pe)))))))
    (and claims-p (not (and bound-p obs-current-p)))))

(defun issuable-remote-ci-p (obs evaluator-id cap)
  (let ((ev-str (cond ((stringp evaluator-id) evaluator-id)
                      ((axv:ax-str-p evaluator-id) (axv:ax-str-val evaluator-id))
                      (t nil)))
        (ce-val (when (axv:ax-map-p cap) (axv:ax-map-get-kw cap "capability/trusted-evaluator")))
        (otrust (when (axv:ax-map-p obs) (axv:ax-map-get-kw obs "observation/trust"))))
    (and (axv:non-blank-str-p ev-str)
         (axv:ax-map-p cap)
         (axv:ax-str-p ce-val)
         (string= ev-str (axv:ax-str-val ce-val))
         (axv:kw-is (axv:ax-map-get-kw cap "capability/mode") nil "enforcement")
         (axv:ax-map-p obs)
         (axv:ax-truthy-p (axv:ax-map-get-kw obs "observation/current?"))
         (not (axv:ax-truthy-p (axv:ax-map-get-kw obs "observation/synthetic-fixture?")))
         (or (axv:ax-equal otrust (axv:make-kw "trust" "provider-authenticated"))
             (axv:ax-equal otrust (axv:make-kw "trust" "provider-observed"))))))

(defun evaluate-gate (gate obs trusted-evaluator)
  (let* ((base (axv:ax-map-of
                "gate/id" (axv:ax-map-get-kw gate "gate/id")
                "check/id" (axv:ax-map-get-kw gate "gate/check-run-id")
                "check/workflow-identity" (axv:ax-map-get-kw gate "gate/workflow-identity")))
         (run (match-check-run gate (axv:ax-map-get-kw obs "observation/check-runs")))
         (obs-cur (axv:ax-truthy-p (axv:ax-map-get-kw obs "observation/current?"))))
    (cond
      ((null run)
       (axv:ax-map-merge base
                         (axv:ax-map-of
                          "gate/outcome" (axv:kw "unknown")
                          "gate/reason" (axv:kw "no-matching-check-run"))))
      ((forged-remote-ci-claim-p run trusted-evaluator obs-cur)
       (axv:ax-map-merge base
                         (axv:ax-map-of
                          "gate/outcome" (axv:kw "forged")
                          "gate/reason" (axv:kw "forged-trust-mark"))))
      ((not (check-run-current-p run obs))
       (axv:ax-map-merge base
                         (axv:ax-map-of
                          "gate/outcome" (axv:kw "stale")
                          "gate/reason" (axv:kw "stale-check-run"))))
      ((let ((conc (axv:ax-map-get-kw run "check/conclusion")))
         (cond
           ((axv:kw-is conc nil "success")
            (axv:ax-map-merge base
                              (axv:ax-map-of
                               "gate/outcome" (axv:kw "satisfied")
                               "gate/reason" (axv:kw "check-satisfied"))))
           ((and (axv:ax-kw-p conc) (null (axv:ax-kw-ns conc))
                 (member (axv:ax-kw-name conc) +terminal-conclusions+ :test #'string=))
            (axv:ax-map-merge base
                              (axv:ax-map-of
                               "gate/outcome" (axv:kw "failed")
                               "gate/reason" (axv:kw "check-failed")
                               "check/conclusion" conc)))
           (t
            (axv:ax-map-merge base
                              (axv:ax-map-of
                               "gate/outcome" (axv:kw "unknown")
                               "gate/reason" (axv:kw "unknown-check-conclusion")
                               "check/conclusion" (or conc axv:+nil+))))))))))

(defun invalid-decision (candidate evaluator-id pheader reason)
  (let ((base (axv:ax-map-of
               "gate/decision" (axv:kw "invalid")
               "gate/invalid-reason" reason
               "gate/reasons" (axv:ax-vec-of)
               "gate/trust" (axv:ax-set-of))))
    (when candidate
      (setf base (axv:ax-map-assoc-kw base "gate/candidate" candidate)))
    (when evaluator-id
      (setf base (axv:ax-map-assoc-kw base "gate/evaluator"
                                     (if (stringp evaluator-id)
                                         (axv:make-ax-str evaluator-id)
                                         evaluator-id))))
    (when pheader
      (setf base (axv:ax-map-assoc-kw base "gate/policy" pheader)))
    base))

(defun valid-gate-shape-p (g)
  (and (axv:ax-map-p g)
       (axv:ax-kw-p (axv:ax-map-get-kw g "gate/id"))
       (axv:pos-int-p (axv:ax-map-get-kw g "gate/check-run-id"))
       (non-blank-ax-str-p (axv:ax-map-get-kw g "gate/workflow-identity"))
       (axv:ax-bool-p (axv:ax-map-get-kw g "gate/required"))))

(defun check-candidate (obs)
  (if (and (axv:ax-map-p obs)
           (non-blank-ax-str-p (axv:ax-map-get-kw obs "observation/repo"))
           (axv:pos-int-p (axv:ax-map-get-kw obs "observation/pr"))
           (sha40-ax-str-p (axv:ax-map-get-kw obs "observation/base"))
           (sha40-ax-str-p (axv:ax-map-get-kw obs "observation/head"))
           (sha40-ax-str-p (axv:ax-map-get-kw obs "observation/tree")))
      (values (axv:ax-map-of
               "candidate/repo" (axv:ax-map-get-kw obs "observation/repo")
               "candidate/pr" (axv:ax-map-get-kw obs "observation/pr")
               "candidate/base" (axv:ax-map-get-kw obs "observation/base")
               "candidate/head" (axv:ax-map-get-kw obs "observation/head")
               "candidate/tree" (axv:ax-map-get-kw obs "observation/tree"))
              nil)
      (values nil (axv:kw "malformed-observation"))))

(defun check-policy-header (policy)
  (cond
    ((not (axv:ax-map-p policy)) (values nil (axv:kw "malformed-policy")))
    ((not (non-blank-ax-str-p (axv:ax-map-get-kw policy "policy/id")))
     (values nil (axv:kw "malformed-policy")))
    ((let ((dig (axv:ax-map-get-kw policy "policy/digest")))
       (not (and (axv:ax-str-p dig) (axv:digest-str-p (axv:ax-str-val dig)))))
     (values nil (axv:kw "malformed-policy")))
    ((not (non-blank-ax-str-p (axv:ax-map-get-kw policy "policy/approval-event-id")))
     (values nil (axv:kw "missing-policy-approval")))
    ((let ((gs (axv:ax-map-get-kw policy "policy/gates")))
       (not (and (axv:ax-vec-p gs) (plusp (length (axv:ax-vec-items gs))))))
     (values nil (axv:kw "malformed-policy")))
    (t (values (axv:ax-map-of
                "policy/id" (axv:ax-map-get-kw policy "policy/id")
                "policy/digest" (axv:ax-map-get-kw policy "policy/digest")
                "policy/approval-event-id" (axv:ax-map-get-kw policy "policy/approval-event-id"))
               nil))))

(defun evaluate (policy obs evaluator-id capability)
  (let ((eval-ax (cond ((stringp evaluator-id) (axv:make-ax-str evaluator-id))
                       ((axv:ax-str-p evaluator-id) evaluator-id)
                       (t nil))))
    (multiple-value-bind (candidate cand-err) (check-candidate obs)
      (when cand-err
        (return-from evaluate (invalid-decision (axv:ax-map-of) eval-ax nil cand-err)))
      (multiple-value-bind (pheader pol-err) (check-policy-header policy)
        (when pol-err
          (return-from evaluate (invalid-decision candidate eval-ax nil pol-err)))
        (unless (non-blank-ax-str-p eval-ax)
          (return-from evaluate (invalid-decision candidate nil pheader (axv:kw "malformed-evaluator-id"))))
        (unless (and (axv:ax-map-p capability)
                     (let ((cm (axv:ax-map-get-kw capability "capability/mode")))
                       (or (axv:kw-is cm nil "enforcement")
                           (axv:kw-is cm nil "advisory")))
                     (non-blank-ax-str-p (axv:ax-map-get-kw capability "capability/trusted-evaluator")))
          (return-from evaluate (invalid-decision candidate eval-ax pheader (axv:kw "malformed-capability"))))
        (let ((gates (coerce (axv:ax-vec-items (axv:ax-map-get-kw policy "policy/gates")) 'list)))
          (when (some (lambda (g) (not (valid-gate-shape-p g))) gates)
            (return-from evaluate (invalid-decision candidate eval-ax pheader (axv:kw "malformed-policy-gates"))))
          (let* ((trusted-eval (axv:ax-map-get-kw capability "capability/trusted-evaluator"))
                 (req-gates (remove-if-not (lambda (g) (eq (axv:ax-map-get-kw g "gate/required") axv:+true+)) gates))
                 (gate-results (mapcar (lambda (g) (evaluate-gate g obs trusted-eval)) req-gates))
                 (reserved (axv:ax-map-get-kw policy "policy/reserved-paths"))
                 (touched-p (policy-path-touched-p obs reserved))
                 (reasons (if touched-p
                              (append gate-results
                                      (list (axv:ax-map-of
                                             "gate/id" (axv:kw "policy-integrity")
                                             "gate/outcome" (axv:kw "violated")
                                             "gate/reason" (axv:kw "policy-path-touched-by-candidate"))))
                              gate-results))
                 (runs-by-id (make-hash-table :test #'equal)))
            (dolist (r (coll-items (axv:ax-map-get-kw obs "observation/check-runs")))
              (when (axv:ax-map-p r)
                (let ((cid (axv:ax-map-get-kw r "check/id")))
                  (when (axv:ax-int-p cid)
                    (setf (gethash (axv:ax-int-val cid) runs-by-id) r)))))
            (let ((trust-set nil))
              (dolist (gr gate-results)
                (let* ((cid (axv:ax-map-get-kw gr "check/id"))
                       (run (when (axv:ax-int-p cid) (gethash (axv:ax-int-val cid) runs-by-id))))
                  (when run
                    (let ((ct (axv:ax-map-get-kw run "check/trust"))
                          (tms (axv:ax-map-get-kw run "check/trust-marks")))
                      (when (and ct (not (axv:ax-nil-p ct))) (push ct trust-set))
                      (dolist (tm (coll-items tms)) (push tm trust-set))))))
              (let ((ot (axv:ax-map-get-kw obs "observation/trust")))
                (when (and ot (not (axv:ax-nil-p ot))) (push ot trust-set)))
              (when (issuable-remote-ci-p obs eval-ax capability)
                (push (axv:make-kw "trust" "remote-ci") trust-set))
              (let* ((outcomes (mapcar (lambda (r) (axv:ax-map-get-kw r "gate/outcome")) reasons))
                     (decision-kw
                       (cond
                         (touched-p (axv:kw "deny"))
                         ((some (lambda (o) (axv:kw-is o nil "forged")) outcomes) (axv:kw "deny"))
                         ((some (lambda (o) (axv:kw-is o nil "failed")) outcomes) (axv:kw "deny"))
                         ((some (lambda (o) (axv:kw-is o nil "stale")) outcomes) (axv:kw "deny"))
                         ((some (lambda (o) (axv:kw-is o nil "unknown")) outcomes) (axv:kw "defer"))
                         (t (axv:kw "allow")))))
                (axv:ax-map-of
                 "gate/decision" decision-kw
                 "gate/reasons" (axv:seq->ax-vec reasons)
                 "gate/candidate" candidate
                 "gate/evaluator" eval-ax
                 "gate/policy" pheader
                 "gate/trust" (axv:seq->ax-set trust-set))))))))))

(defun decision-for-unresolved (resolution candidate evaluator-id)
  (let ((eval-ax (cond ((stringp evaluator-id) (axv:make-ax-str evaluator-id))
                       ((axv:ax-str-p evaluator-id) evaluator-id)
                       (t axv:+nil+))))
    (unless (and (axv:ax-map-p resolution)
                 (axv:kw-is (axv:ax-map-get-kw resolution "policy/resolution") nil "deferred"))
      (let ((rsn (or (when (axv:ax-map-p resolution) (axv:ax-map-get-kw resolution "policy/reason"))
                     (axv:kw "invalid-policy-resolution"))))
        (return-from decision-for-unresolved (invalid-decision candidate eval-ax nil rsn))))
    (let* ((pcont (axv:ax-map-get-kw resolution "policy/content"))
           (gates (when (axv:ax-map-p pcont) (axv:ax-map-get-kw pcont "policy/gates"))))
      (unless (and (axv:ax-vec-p gates)
                   (plusp (length (axv:ax-vec-items gates)))
                   (loop for g across (axv:ax-vec-items gates) always (valid-gate-shape-p g)))
        (return-from decision-for-unresolved
          (invalid-decision candidate eval-ax nil (axv:kw "malformed-policy-content"))))
      (let* ((reason (axv:ax-map-get-kw resolution "policy/reason"))
             (reasons (loop for g across (axv:ax-vec-items gates)
                            collect (axv:ax-map-of
                                     "gate/id" (axv:ax-map-get-kw g "gate/id")
                                     "gate/outcome" (axv:kw "defer")
                                     "gate/reason" reason))))
        (axv:ax-map-of
         "gate/decision" (axv:kw "defer")
         "gate/reasons" (axv:seq->ax-vec reasons)
         "gate/candidate" candidate
         "gate/evaluator" eval-ax
         "gate/policy" (axv:ax-map-of
                        "policy/id" (axv:ax-map-get-kw resolution "policy/id")
                        "policy/digest" (axv:ax-map-get-kw resolution "policy/digest")
                        "policy/approval-event-id" axv:+nil+)
         "gate/trust" (axv:ax-set-of))))))

(defun report-bypassed (decision bypass-event)
  (axv:ensure! (and (axv:ax-map-p decision)
                    (axv:ax-kw-p (axv:ax-map-get-kw decision "gate/decision")))
               "report-bypassed requires a gate decision map" nil)
  (let ((actor (when (axv:ax-map-p bypass-event) (axv:ax-map-get-kw bypass-event "governance/actor")))
        (reason (when (axv:ax-map-p bypass-event) (axv:ax-map-get-kw bypass-event "governance/reason"))))
    (axv:ensure! (and (non-blank-ax-str-p actor) (non-blank-ax-str-p reason))
                 "report-bypassed requires a valid bypass event with actor and reason" nil)
    (if (axv:kw-is (axv:ax-map-get-kw decision "gate/decision") nil "invalid")
        decision
        (let* ((cur-reasons (or (axv:ax-map-get-kw decision "gate/reasons") (axv:ax-vec-of)))
               (extra (axv:ax-map-of
                       "gate/id" (axv:kw "admin-bypass")
                       "gate/outcome" (axv:kw "bypassed")
                       "gate/reason" (axv:kw "admin-bypass-observed")
                       "bypass/actor" actor
                       "bypass/reason" reason))
               (new-reasons (axv:ax-vec-conj cur-reasons extra)))
          (axv:ax-map-merge
           decision
           (axv:ax-map-of
            "gate/decision" (axv:kw "bypassed")
            "gate/bypass" (axv:ax-map-of "bypass/actor" actor "bypass/reason" reason)
            "gate/reasons" new-reasons))))))
