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

(defun fake-attempts-vec (fake)
  (axv:seq->ax-vec (reverse (fake-checks-state-attempts fake))))

(defun fake-list-runs (fake query)
  (let ((owner (non-blank-str (axv:ax-map-get-kw query "checks/owner")))
        (repo (non-blank-str (axv:ax-map-get-kw query "checks/repo")))
        (hsha (non-blank-str (axv:ax-map-get-kw query "checks/head-sha")))
        (acc nil))
    (maphash (lambda (k r)
               (declare (ignore k))
               (when (and (equal owner (non-blank-str (axv:ax-map-get-kw r "checks/owner")))
                          (equal repo (non-blank-str (axv:ax-map-get-kw r "checks/repo")))
                          (equal hsha (non-blank-str (axv:ax-map-get-kw r "check/head-sha"))))
                 (push r acc)))
             (fake-checks-state-runs fake))
    (nreverse acc)))

(defun fake-create-run! (fake payload)
  (dolist (rk '("checks/owner" "checks/repo" "check/head-sha" "check/external-id" "checks/name" "check/conclusion"))
    (axv:ensure! (axv:ax-map-contains-kw? payload rk) "Fake create-run! missing required field" nil))
  (let* ((id (incf (fake-checks-state-next-id fake)))
         (ext (axv:ax-str-val (axv:ax-map-get-kw payload "check/external-id")))
         (stored (axv:ax-map-assoc-kw payload "check/run-id" (axv:make-ax-int id))))
    (push (axv:ax-map-of
           "attempt/op" (axv:make-kw "checks" "create-run")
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
    (let ((updated (axv:ax-map-merge target-run payload)))
      (push (axv:ax-map-of
             "attempt/op" (axv:make-kw "checks" "update-run")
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
                        (axv:ax-map-of "checks/refusal" (axv:kw "capability-not-enforcing"))))
    (axv:ensure! (and owner repo) "Checks adapter requires :checks/owner and :checks/repo" nil)
    (axv:ensure! (typep api 'fake-checks-state)
                 "Live GitHub checks API requires external token; pass fake-checks-api for offline use" nil)
    (make-checks-adapter :evaluator-id ev :owner owner :repo repo :api api)))

(defun external-id-for (candidate decision)
  (let* ((rsns (axv:ax-map-get-kw decision "gate/reasons"))
         (gate-ids (loop for r across (axv:ax-vec-items rsns)
                         collect (axv:ax-map-get-kw r "gate/id")))
         (sorted-ids (sort (copy-list gate-ids) #'axc:utf16<
                           :key (lambda (k) (axc:edn-str k))))
         (pdig (axv:ax-map-get-kw (axv:ax-map-get-kw decision "gate/policy") "policy/digest"))
         (d (axc:digest (axv:ax-map-of
                         "checks/candidate" candidate
                         "checks/gate-set" (axv:seq->ax-vec sorted-ids)
                         "checks/policy-digest" pdig))))
    (format nil "axiom-gate/~A" (subseq d 7))))

(defun conclusion-for-decision (gd)
  (cond
    ((axv:kw-is gd nil "allow") (axv:kw "success"))
    ((axv:kw-is gd nil "deny") (axv:kw "failure"))
    ((axv:kw-is gd nil "defer") (axv:kw "neutral"))
    (t (axv:invalid! "Invalid gate decision for publication" nil))))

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
    (unless (and (string= gev (checks-adapter-evaluator-id adapter))
                 (string= crepo ad-repo)
                 (axv:ax-equal candidate (axv:ax-map-get-kw decision "gate/candidate")))
      (axv:operational! "Publication candidate or evaluator mismatch" nil))
    (let* ((ext-id (external-id-for candidate decision))
           (conc (conclusion-for-decision gd))
           (dec-dig (axc:digest decision))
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
                                       "checks/decision-digest" (axv:make-ax-str dec-dig)))
                    (fake-create-run! api
                                      (axv:ax-map-of
                                       "checks/owner" (axv:make-ax-str (checks-adapter-owner adapter))
                                       "checks/repo" (axv:make-ax-str (checks-adapter-repo adapter))
                                       "check/head-sha" (axv:make-ax-str chead)
                                       "check/external-id" (axv:make-ax-str ext-id)
                                       "checks/name" (axv:make-ax-str "axiom-gate")
                                       "check/conclusion" conc
                                       "checks/decision-digest" (axv:make-ax-str dec-dig))))))
      (unless (and (string= ext-id (non-blank-str (axv:ax-map-get-kw res "check/external-id")))
                   (string= chead (non-blank-str (axv:ax-map-get-kw res "check/head-sha"))))
        (axv:operational! "Provider returned mismatched check identity" nil))
      (axv:ax-map-of
       "checks/published" axv:+true+
       "checks/mode" mode-kw
       "checks/external-id" (axv:make-ax-str ext-id)
       "checks/run-id" (axv:ax-map-get-kw res "check/run-id")
       "checks/conclusion" conc
       "checks/decision-digest" (axv:make-ax-str dec-dig)))))
