;;;; Explicit capability-gated check publication adapter and fake Checks API (axiom.adapters.checks).
;;;; Enforces R8 capability gating before construction and binds external-id/evaluator digests.

(in-package #:axiom.adapters.checks)

(defstruct fake-checks-state
  (runs (make-hash-table :test #'equal))
  (attempts nil)
  (next-id 900000 :type fixnum))

(defstruct checks-adapter
  (evaluator-id "" :type string)
  (owner "" :type string)
  (repo "" :type string)
  (api nil))

(defun non-blank-str (v)
  (cond
    ((stringp v) (when (axv:non-blank-str-p v) v))
    ((axv:ax-str-p v) (when (axv:non-blank-str-p (axv:ax-str-val v)) (axv:ax-str-val v)))
    (t nil)))

(defun fake-checks-api ()
  (make-fake-checks-state))

(defun fake-checks-runs (fake)
  (let ((pairs nil))
    (maphash (lambda (k v)
               (push (cons (axv:make-ax-str k) v) pairs))
             (fake-checks-state-runs fake))
    (axv:pairs->ax-map pairs)))

(defun fake-checks-attempts (fake)
  (axv:seq->ax-vec (reverse (fake-checks-state-attempts fake))))

(defun fake-checks-api-ops (&optional fake)
  (declare (ignore fake))
  (axv:ax-set-of
   (axv:make-kw "checks" "list-runs")
   (axv:make-kw "checks" "create-run!")
   (axv:make-kw "checks" "update-run!")))

(defun fake-list-runs (fake query)
  (let ((owner (non-blank-str (axv:ax-map-get-kw query "checks/owner")))
        (repo (non-blank-str (axv:ax-map-get-kw query "checks/repo")))
        (hsha (non-blank-str (axv:ax-map-get-kw query "checks/head-sha")))
        (acc nil))
    (maphash (lambda (k r)
               (declare (ignore k))
               (when (and (equal owner (non-blank-str (or (axv:ax-map-get-kw r "check/owner")
                                                          (axv:ax-map-get-kw r "checks/owner"))))
                          (equal repo (non-blank-str (or (axv:ax-map-get-kw r "check/repo")
                                                         (axv:ax-map-get-kw r "checks/repo"))))
                          (equal hsha (non-blank-str (axv:ax-map-get-kw r "check/head-sha"))))
                 (push r acc)))
             (fake-checks-state-runs fake))
    (nreverse acc)))

(defun fake-create-run! (fake payload)
  (dolist (rk '("checks/owner" "checks/repo" "check/head-sha" "check/external-id" "checks/name" "check/conclusion"))
    (axv:ensure! (axv:ax-map-contains-kw? payload rk) "Fake create-run! missing required field" nil))
  (let* ((id (incf (fake-checks-state-next-id fake)))
         (ext (axv:ax-str-val (axv:ax-map-get-kw payload "check/external-id")))
         (owner (axv:ax-map-get-kw payload "checks/owner"))
         (repo (axv:ax-map-get-kw payload "checks/repo"))
         (stored (axv:ax-map-merge
                  payload
                  (axv:ax-map-of
                   "check/run-id" (axv:make-ax-int id)
                   "check/owner" owner
                   "check/repo" repo
                   "check/name" (axv:ax-map-get-kw payload "checks/name")
                   "check/title" (or (axv:ax-map-get-kw payload "checks/title") axv:+nil+)
                   "check/summary" (or (axv:ax-map-get-kw payload "checks/summary") axv:+nil+)
                   "check/decision-digest" (or (axv:ax-map-get-kw payload "checks/decision-digest") axv:+nil+)))))
    (push (axv:ax-map-of
           "attempt/op" (axv:make-kw "checks" "create-run")
           "attempt/params" (axv:ax-map-of "owner" owner "repo" repo)
           "attempt/body" payload
           "attempt/payload" payload
           "check/run-id" (axv:make-ax-int id))
          (fake-checks-state-attempts fake))
    (setf (gethash ext (fake-checks-state-runs fake)) stored)
    stored))

(defun fake-update-run! (fake payload)
  (let* ((rid (axv:ax-int-val (axv:ax-map-get-kw payload "check/run-id")))
         (target-ext nil)
         (target-run nil))
    (maphash (lambda (k r)
               (when (= rid (axv:ax-int-val (axv:ax-map-get-kw r "check/run-id")))
                 (setf target-ext k target-run r)))
             (fake-checks-state-runs fake))
    (unless target-run
      (axv:operational! "Fake checks run not found for update" nil))
    (let* ((owner (or (axv:ax-map-get-kw target-run "check/owner")
                      (axv:ax-map-get-kw target-run "checks/owner")))
           (repo (or (axv:ax-map-get-kw target-run "check/repo")
                     (axv:ax-map-get-kw target-run "checks/repo")))
           (updated (axv:ax-map-merge
                     target-run
                     (axv:ax-map-merge
                      payload
                      (axv:ax-map-of
                       "check/title" (or (axv:ax-map-get-kw payload "checks/title")
                                         (axv:ax-map-get-kw target-run "check/title") axv:+nil+)
                       "check/summary" (or (axv:ax-map-get-kw payload "checks/summary")
                                           (axv:ax-map-get-kw target-run "check/summary") axv:+nil+)
                       "check/decision-digest" (or (axv:ax-map-get-kw payload "checks/decision-digest")
                                                   (axv:ax-map-get-kw target-run "check/decision-digest") axv:+nil+))))))
      (push (axv:ax-map-of
             "attempt/op" (axv:make-kw "checks" "update-run")
             "attempt/params" (axv:ax-map-of "owner" owner "repo" repo "run-id" (axv:make-ax-int rid))
             "attempt/body" payload
             "attempt/payload" payload
             "check/run-id" (axv:make-ax-int rid))
            (fake-checks-state-attempts fake))
      (setf (gethash target-ext (fake-checks-state-runs fake)) updated)
      updated)))

(defun constructable-p (capability evaluator-id)
  (let ((ev (non-blank-str evaluator-id)))
    (and (axv:ax-map-p capability)
         ev
         (axv:kw-is (axv:ax-map-get-kw capability "capability/mode") nil "enforcement")
         (eq (axv:ax-map-get-kw capability "capability/checks-write?") axv:+true+)
         (eq (axv:ax-map-get-kw capability "capability/protection-readable?") axv:+true+)
         (eq (axv:ax-map-get-kw capability "capability/protections-configurable?") axv:+true+)
         (let ((te (non-blank-str (axv:ax-map-get-kw capability "capability/trusted-evaluator"))))
           (and te (string= ev te))))))

(defun construct! (opts)
  (axv:ensure! (axv:ax-map-p opts) "Checks construct! requires options map" nil)
  (let ((cap (axv:ax-map-get-kw opts "capability"))
        (ev (non-blank-str (axv:ax-map-get-kw opts "evaluator/id")))
        (owner (non-blank-str (axv:ax-map-get-kw opts "checks/owner")))
        (repo (non-blank-str (axv:ax-map-get-kw opts "checks/repo")))
        (api (axv:ax-map-get-kw opts "checks/api")))
    (unless (constructable-p cap ev)
      (axv:operational! "Checks adapter refused: capability is not enforcing"
                        (axv:ax-map-of "checks/refusal" (axv:kw "capability-not-enforcing")
                                       "capability/mode" (if (axv:ax-map-p cap)
                                                             (or (axv:ax-map-get-kw cap "capability/mode") axv:+nil+)
                                                             axv:+nil+))))
    (axv:ensure! (and owner repo) "Checks adapter requires :checks/owner and :checks/repo" nil)
    (axv:ensure! (typep api 'fake-checks-state)
                 "Live GitHub checks API requires external token; pass fake-checks-api for offline use" nil)
    (make-checks-adapter :evaluator-id ev :owner owner :repo repo :api api)))

(defun distinct-sorted-gates (gate-list)
  (let ((seen (make-hash-table :test #'equal))
        (uniq nil))
    (dolist (g gate-list)
      (let ((k (axc:edn-str g)))
        (unless (gethash k seen)
          (setf (gethash k seen) t)
          (push g uniq))))
    (sort uniq #'axc:utf16< :key #'axc:edn-str)))

(defun external-id-for (candidate decision-or-gates &optional policy-digest)
  (multiple-value-bind (gate-ids pdig)
      (if policy-digest
          (values (cond
                    ((axv:ax-vec-p decision-or-gates) (coerce (axv:ax-vec-items decision-or-gates) 'list))
                    ((axv:ax-set-p decision-or-gates) (coerce (axv:ax-set-items decision-or-gates) 'list))
                    ((axv:ax-list-p decision-or-gates) (coerce (axv:ax-list-items decision-or-gates) 'list))
                    ((listp decision-or-gates) decision-or-gates)
                    (t nil))
                  (if (stringp policy-digest) (axv:make-ax-str policy-digest) policy-digest))
          (let* ((rsns (axv:ax-map-get-kw decision-or-gates "gate/reasons"))
                 (gids (when (axv:ax-vec-p rsns)
                         (loop for r across (axv:ax-vec-items rsns)
                               for gid = (axv:ax-map-get-kw r "gate/id")
                               when (and gid (not (axv:ax-nil-p gid))) collect gid)))
                 (pd (axv:ax-map-get-kw (axv:ax-map-get-kw decision-or-gates "gate/policy") "policy/digest")))
            (values gids pd)))
    (let* ((sorted-ids (distinct-sorted-gates gate-ids))
           (d (axc:digest (axv:ax-map-of
                           "checks/candidate" candidate
                           "checks/gate-set" (axv:seq->ax-vec sorted-ids)
                           "checks/policy-digest" pdig))))
      (format nil "axiom-gate/~A" (subseq d 7)))))

(defun conclusion-for-decision (gd)
  (cond
    ((axv:kw-is gd nil "allow") (axv:kw "success"))
    ((axv:kw-is gd nil "deny") (axv:kw "failure"))
    ((axv:kw-is gd nil "defer") (axv:kw "neutral"))
    (t (axv:invalid! "Invalid gate decision for publication" nil))))

(defun build-run-summary (decision candidate evaluator-id decision-digest)
  (let* ((gd (axv:ax-kw-name (axv:ax-map-get-kw decision "gate/decision")))
         (pol (axv:ax-map-get-kw decision "gate/policy"))
         (pid (or (non-blank-str (axv:ax-map-get-kw pol "policy/id")) ""))
         (pdig (or (non-blank-str (axv:ax-map-get-kw pol "policy/digest")) ""))
         (papp (or (non-blank-str (axv:ax-map-get-kw pol "policy/approval-event-id")) "nil"))
         (crepo (or (non-blank-str (axv:ax-map-get-kw candidate "candidate/repo")) ""))
         (cpr (axv:ax-int-val (axv:ax-map-get-kw candidate "candidate/pr")))
         (cbase (or (non-blank-str (axv:ax-map-get-kw candidate "candidate/base")) ""))
         (chead (or (non-blank-str (axv:ax-map-get-kw candidate "candidate/head")) ""))
         (ctree (or (non-blank-str (axv:ax-map-get-kw candidate "candidate/tree")) ""))
         (rsns (axv:ax-map-get-kw decision "gate/reasons"))
         (rsn-lines (when (axv:ax-vec-p rsns)
                      (loop for r across (axv:ax-vec-items rsns)
                            for gid = (axv:ax-map-get-kw r "gate/id")
                            for out = (axv:ax-map-get-kw r "gate/outcome")
                            for rsn = (axv:ax-map-get-kw r "gate/reason")
                            collect (format nil "  - ~A: ~A (~A)"
                                            (if gid (axc:edn-str gid) "nil")
                                            (if (axv:ax-kw-p out) (axv:ax-kw-name out) "")
                                            (if (axv:ax-kw-p rsn) (axv:ax-kw-name rsn) ""))))))
    (axv:str-join
     (string #\Newline)
     (append
      (list (format nil "axiom enforced gate: ~A" gd)
            (format nil "evaluator: ~A" evaluator-id)
            (format nil "policy: ~A digest ~A approval ~A" pid pdig papp)
            (format nil "candidate: ~A PR #~D base ~A head ~A tree ~A" crepo cpr cbase chead ctree)
            (format nil "decision digest: ~A" decision-digest)
            "reasons:")
      rsn-lines))))

(defun publish! (adapter decision candidate)
  (axv:ensure! (typep adapter 'checks-adapter) "Invalid checks adapter" nil)
  (axv:ensure! (axv:ax-map-p decision) "Invalid gate decision" nil)
  (axv:ensure! (axv:ax-map-p candidate) "Invalid candidate identity" nil)
  (let* ((gd (axv:ax-map-get-kw decision "gate/decision"))
         (gev (non-blank-str (axv:ax-map-get-kw decision "gate/evaluator")))
         (pol (axv:ax-map-get-kw decision "gate/policy"))
         (pdig (when (axv:ax-map-p pol) (non-blank-str (axv:ax-map-get-kw pol "policy/digest"))))
         (crepo (non-blank-str (axv:ax-map-get-kw candidate "candidate/repo")))
         (cpr (axv:ax-map-get-kw candidate "candidate/pr"))
         (cbase (non-blank-str (axv:ax-map-get-kw candidate "candidate/base")))
         (chead (non-blank-str (axv:ax-map-get-kw candidate "candidate/head")))
         (ctree (non-blank-str (axv:ax-map-get-kw candidate "candidate/tree")))
         (ad-repo (format nil "~A/~A" (checks-adapter-owner adapter) (checks-adapter-repo adapter))))
    (axv:ensure! (and (or (axv:kw-is gd nil "allow") (axv:kw-is gd nil "deny") (axv:kw-is gd nil "defer"))
                      gev pdig (axv:digest-str-p pdig))
                 "Malformed gate decision for publication" nil)
    (axv:ensure! (and crepo (axv:repo-slug-p crepo) (axv:pos-int-p cpr)
                      (axv:sha40-str-p cbase) (axv:sha40-str-p chead) (axv:sha40-str-p ctree))
                 "Malformed candidate identity for publication" nil)
    (unless (string= gev (checks-adapter-evaluator-id adapter))
      (axv:operational! "Evaluator identity mismatch"
                        (axv:ax-map-of "checks/refusal" (axv:kw "evaluator-mismatch")
                                       "adapter/evaluator" (axv:make-ax-str (checks-adapter-evaluator-id adapter))
                                       "decision/evaluator" (axv:make-ax-str gev))))
    (unless (string= crepo ad-repo)
      (axv:operational! "Candidate repo mismatch"
                        (axv:ax-map-of "checks/mismatch" (axv:kw "candidate-repo")
                                       "adapter/repo" (axv:make-ax-str ad-repo)
                                       "candidate/repo" (axv:make-ax-str crepo))))
    (unless (axv:ax-equal candidate (axv:ax-map-get-kw decision "gate/candidate"))
      (axv:operational! "Candidate identity mismatch"
                        (axv:ax-map-of "checks/mismatch" (axv:kw "candidate-identity")
                                       "evaluation/input" candidate
                                       "decision/candidate" (or (axv:ax-map-get-kw decision "gate/candidate") axv:+nil+))))
    (let* ((ext-id (external-id-for candidate decision))
           (conc (conclusion-for-decision gd))
           (dec-dig (axc:digest decision))
           (title (format nil "axiom gate: ~A" (axv:ax-kw-name gd)))
           (summary (build-run-summary decision candidate (checks-adapter-evaluator-id adapter) dec-dig))
           (api (checks-adapter-api adapter))
           (existing (find ext-id (fake-list-runs
                                   api (axv:ax-map-of
                                        "checks/owner" (axv:make-ax-str (checks-adapter-owner adapter))
                                        "checks/repo" (axv:make-ax-str (checks-adapter-repo adapter))
                                        "checks/head-sha" (axv:make-ax-str chead)))
                           :key (lambda (r) (non-blank-str (axv:ax-map-get-kw r "check/external-id")))
                           :test #'string=))
           (mode-kw (if existing (axv:kw "updated") (axv:kw "created")))
           (res (if existing
                    (fake-update-run! api
                                      (axv:ax-map-of
                                       "check/run-id" (axv:ax-map-get-kw existing "check/run-id")
                                       "check/external-id" (axv:make-ax-str ext-id)
                                       "check/head-sha" (axv:make-ax-str chead)
                                       "check/conclusion" conc
                                       "checks/conclusion" conc
                                       "checks/title" (axv:make-ax-str title)
                                       "checks/summary" (axv:make-ax-str summary)
                                       "checks/decision-digest" (axv:make-ax-str dec-dig)))
                    (fake-create-run! api
                                      (axv:ax-map-of
                                       "checks/owner" (axv:make-ax-str (checks-adapter-owner adapter))
                                       "checks/repo" (axv:make-ax-str (checks-adapter-repo adapter))
                                       "check/head-sha" (axv:make-ax-str chead)
                                       "checks/head-sha" (axv:make-ax-str chead)
                                       "check/external-id" (axv:make-ax-str ext-id)
                                       "checks/external-id" (axv:make-ax-str ext-id)
                                       "checks/name" (axv:make-ax-str "axiom-gate")
                                       "check/conclusion" conc
                                       "checks/conclusion" conc
                                       "checks/title" (axv:make-ax-str title)
                                       "checks/summary" (axv:make-ax-str summary)
                                       "checks/decision-digest" (axv:make-ax-str dec-dig))))))
      (unless (and (string= ext-id (non-blank-str (axv:ax-map-get-kw res "check/external-id")))
                   (string= chead (non-blank-str (axv:ax-map-get-kw res "check/head-sha"))))
        (axv:operational! "Provider returned mismatched check identity"
                          (axv:ax-map-of "checks/defect" (axv:kw "run-identity-mismatch"))))
      (axv:ax-map-of
       "checks/published" axv:+true+
       "checks/mode" mode-kw
       "checks/external-id" (axv:make-ax-str ext-id)
       "checks/run-id" (axv:ax-map-get-kw res "check/run-id")
       "checks/conclusion" conc
       "checks/decision-digest" (axv:make-ax-str dec-dig)))))
