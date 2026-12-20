;;;; Pure Spec 0004 GitHub observation validator & advisory check-pr evaluator (axiom.github).
;;;; Zero I/O, network, or subprocess side effects.

(in-package #:axiom.github)

(defparameter +observation-schema-version+ 1)
(defparameter +observation-kind+ (axv:kw "github-observation"))
(defparameter +producer-id+ "axiom-github-observer")
(defparameter +anonymous-trust+ (axv:make-kw "trust" "provider-observed"))
(defparameter +authenticated-trust+ (axv:make-kw "trust" "provider-authenticated"))
(defparameter +trust-marks+ (axv:ax-set-of +anonymous-trust+ +authenticated-trust+))
(defparameter +check-schema-version+ 1)
(defparameter +check-kind+ (axv:kw "check-pr"))

(defparameter +can-merge-note+
  "Advisory only: not enforcement, not a merge, not a published check. Observations authorize nothing.")

(defparameter +change-kinds+ '("added" "modified" "removed" "renamed"))
(defparameter +pr-states+ '("open" "closed" "merged"))
(defparameter +merge-states+ '("clean" "dirty" "blocked" "behind" "unknown"))
(defparameter +review-states+ '("approved" "changes-requested" "dismissed" "commented"))
(defparameter +check-conclusions+
  '("success" "failure" "neutral" "cancelled" "skipped" "timed-out" "action-required" "stale" "unknown"))
(defparameter +failing-collections+ '("changes" "runs" "jobs" "artifacts"))
(defparameter +gate-ids+ '("pr-identity" "required-checks" "approvals" "merge-state"))
(defparameter +selection-rules+ '("all-required-matrix-jobs" "named-axes" "latest"))

(defparameter +observation-input-fields+
  '("observation/status" "producer" "trust" "subject" "value"
    "provenance" "scope" "observation/failing-step"))

(defun non-blank-ax-str-p (v)
  (and (axv:ax-str-p v) (axv:non-blank-str-p (axv:ax-str-val v))))

(defun sha40-or-nil-p (v)
  (or (axv:ax-nil-p v)
      (and (axv:ax-str-p v) (axv:sha40-str-p (axv:ax-str-val v)))))

(defun github-login-p (s)
  (and (stringp s)
       (<= 1 (length s) 39)
       (let ((c0 (char-code (char s 0)))
             (cn (char-code (char s (1- (length s))))))
         (and (or (<= 48 c0 57) (<= 65 c0 90) (<= 97 c0 122))
              (or (<= 48 cn 57) (<= 65 cn 90) (<= 97 cn 122))
              (loop for ch across s
                    for c = (char-code ch)
                    always (or (<= 48 c 57) (<= 65 c 90) (<= 97 c 122) (= c 45)))))))

(defun github-repo-p (s)
  (and (stringp s)
       (<= 1 (length s) 100)
       (let ((c0 (char-code (char s 0))))
         (and (or (<= 48 c0 57) (<= 65 c0 90) (<= 97 c0 122))
              (loop for ch across s
                    for c = (char-code ch)
                    always (or (<= 48 c 57) (<= 65 c 90) (<= 97 c 122)
                               (= c 46) (= c 95) (= c 45)))))))

(defun conclusion-from-provider (s)
  (cond
    ((not (stringp s)) (axv:kw "unknown"))
    ((string= s "success") (axv:kw "success"))
    ((string= s "failure") (axv:kw "failure"))
    ((string= s "neutral") (axv:kw "neutral"))
    ((string= s "cancelled") (axv:kw "cancelled"))
    ((string= s "skipped") (axv:kw "skipped"))
    ((string= s "timed_out") (axv:kw "timed-out"))
    ((string= s "action_required") (axv:kw "action-required"))
    ((string= s "stale") (axv:kw "stale"))
    (t (axv:kw "unknown"))))

(defun change-kind-from-provider-status (s)
  (cond
    ((not (stringp s)) axv:+nil+)
    ((string= s "added") (axv:kw "added"))
    ((string= s "modified") (axv:kw "modified"))
    ((string= s "removed") (axv:kw "removed"))
    ((string= s "renamed") (axv:kw "renamed"))
    (t axv:+nil+)))

(defun pr-state-from-provider (s &optional merged-p)
  (cond
    (merged-p (axv:kw "merged"))
    ((not (stringp s)) axv:+nil+)
    ((string= s "open") (axv:kw "open"))
    ((string= s "closed") (axv:kw "closed"))
    ((string= s "merged") (axv:kw "merged"))
    (t axv:+nil+)))

(defun merge-state-from-provider (s)
  (let ((low (when (stringp s) (axv:str-lower s))))
    (cond
      ((null low) (axv:kw "unknown"))
      ((string= low "clean") (axv:kw "clean"))
      ((string= low "dirty") (axv:kw "dirty"))
      ((string= low "blocked") (axv:kw "blocked"))
      ((string= low "behind") (axv:kw "behind"))
      (t (axv:kw "unknown")))))

(defun review-state-from-provider (s)
  (cond
    ((not (stringp s)) axv:+nil+)
    ((string= s "APPROVED") (axv:kw "approved"))
    ((string= s "CHANGES_REQUESTED") (axv:kw "changes-requested"))
    ((string= s "DISMISSED") (axv:kw "dismissed"))
    ((string= s "COMMENTED") (axv:kw "commented"))
    (t axv:+nil+)))

(defun plain-kw-in-p (v allowed)
  (and (axv:ax-kw-p v)
       (null (axv:ax-kw-ns v))
       (member (axv:ax-kw-name v) allowed :test #'string=)))

(defun validate-attempts! (vec)
  (axv:ensure! (and (axv:ax-vec-p vec) (plusp (length (axv:ax-vec-items vec))))
               "Attempts must be a non-empty vector" nil)
  (let ((prev 0))
    (loop for att across (axv:ax-vec-items vec)
          do (axv:shape! att '("github/attempt" "github/conclusion" "evidence/url") "attempt")
             (let ((num (axv:ax-map-get-kw att "github/attempt"))
                   (conc (axv:ax-map-get-kw att "github/conclusion"))
                   (url (axv:ax-map-get-kw att "evidence/url")))
               (axv:ensure! (and (axv:pos-int-p num) (> (axv:ax-int-val num) prev))
                            "Attempt numbers must be strictly ascending positive integers" nil)
               (setf prev (axv:ax-int-val num))
               (axv:ensure! (plain-kw-in-p conc +check-conclusions+) "Unknown attempt conclusion" nil)
               (axv:ensure! (non-blank-ax-str-p url) "Invalid attempt evidence URL" nil)))))

(defun validate-paginated-collection! (coll item-key complete-obs-p fail-coll)
  (axv:shape! coll (list "pagination/complete" "pagination/pages" item-key) item-key)
  (let ((pcomp (axv:ax-map-get-kw coll "pagination/complete"))
        (ppages (axv:ax-map-get-kw coll "pagination/pages"))
        (items (axv:ax-map-get-kw coll item-key)))
    (axv:ensure! (axv:ax-bool-p pcomp) "Pagination completeness must be boolean" nil)
    (axv:ensure! (axv:non-neg-int-p ppages) "Pagination page count must be non-negative" nil)
    (axv:ensure! (axv:ax-vec-p items) "Paginated items must be a vector" nil)
    (when (eq pcomp axv:+true+)
      (axv:ensure! (plusp (axv:ax-int-val ppages)) "Completed pagination requires >= 1 page" nil))
    (when complete-obs-p
      (axv:ensure! (eq pcomp axv:+true+) "Complete observation requires complete pagination" nil))
    (when (and (not complete-obs-p) fail-coll (string= item-key fail-coll))
      (axv:ensure! (eq pcomp axv:+false+) "Failing collection must mark pagination incomplete" nil))
    (when (eq pcomp axv:+false+)
      (axv:ensure! (zerop (length (axv:ax-vec-items items)))
                   "Incomplete paginated collection must not retain partial items" nil))
    items))

(defun validate-change-entry! (entry)
  (axv:shape! entry '("change/kind" "path/kind" "change/old-path" "change/new-path"
                      "change/old-mode" "change/new-mode"
                      "path/target" "path/commit" "path/unsafe-reason")
              "github-change-entry")
  (let ((ck (axv:ax-map-get-kw entry "change/kind"))
        (pk (axv:ax-map-get-kw entry "path/kind"))
        (op (axv:ax-map-get-kw entry "change/old-path"))
        (np (axv:ax-map-get-kw entry "change/new-path"))
        (om (axv:ax-map-get-kw entry "change/old-mode"))
        (nm (axv:ax-map-get-kw entry "change/new-mode"))
        (tgt (axv:ax-map-get-kw entry "path/target"))
        (cmt (axv:ax-map-get-kw entry "path/commit"))
        (ursn (axv:ax-map-get-kw entry "path/unsafe-reason")))
    (axv:ensure! (plain-kw-in-p ck +change-kinds+) "Unknown GitHub change kind" nil)
    (axv:ensure! (axv:kw-is pk nil "file") "GitHub change entries carry :path/kind :file only" nil)
    (axv:ensure! (and (axv:ax-nil-p tgt) (axv:ax-nil-p cmt) (axv:ax-nil-p ursn))
                 "GitHub change entries never carry symlink or submodule fields" nil)
    (unless (axv:ax-nil-p op)
      (axv:ensure! (and (axv:ax-str-p op) (axv:path-p (axv:ax-str-val op))) "Invalid old-path" nil))
    (unless (axv:ax-nil-p np)
      (axv:ensure! (and (axv:ax-str-p np) (axv:path-p (axv:ax-str-val np))) "Invalid new-path" nil))
    (dolist (m (list om nm))
      (axv:ensure! (or (axv:ax-nil-p m) (and (axv:ax-str-p m) (axv:file-mode-p (axv:ax-str-val m))))
                   "Invalid file mode" nil))
    (let ((cks (axv:ax-kw-name ck)))
      (axv:ensure!
       (cond
         ((string= cks "added") (and (axv:ax-nil-p op) (axv:ax-str-p np)))
         ((string= cks "removed") (and (axv:ax-str-p op) (axv:ax-nil-p np)))
         ((string= cks "modified") (and (axv:ax-str-p op) (axv:ax-str-p np) (axv:ax-equal op np)))
         ((string= cks "renamed") (and (axv:ax-str-p op) (axv:ax-str-p np) (not (axv:ax-equal op np))))
         (t nil))
       "Inconsistent GitHub change paths" nil))))

(defun validate-observation! (obs)
  (axv:check-strict-data! obs)
  (axv:ensure! (axv:ax-map-p obs) "Observation must be a map" nil)
  (let* ((st (axv:ax-map-get-kw obs "observation/status"))
         (complete-p (axv:kw-is st nil "complete"))
         (inc-p (axv:kw-is st "observation" "incomplete"))
         (base-fields '("observation/schema-version" "observation/kind" "observation/status"
                        "producer" "trust" "subject" "value" "provenance" "scope"))
         (expected (if complete-p base-fields (cons "observation/failing-step" base-fields))))
    (axv:ensure! (or complete-p inc-p) "Unknown observation status" nil)
    (axv:shape! obs expected "github-observation")
    (axv:ensure! (let ((sv (axv:ax-map-get-kw obs "observation/schema-version")))
                   (and (axv:ax-int-p sv) (= +observation-schema-version+ (axv:ax-int-val sv))))
                 "Unsupported GitHub observation schema version" nil)
    (axv:ensure! (axv:ax-equal (axv:ax-map-get-kw obs "observation/kind") +observation-kind+)
                 "Unknown observation kind" nil)
    ;; Producer & trust coupling
    (let ((prod (axv:ax-map-get-kw obs "producer"))
          (trust (axv:ax-map-get-kw obs "trust")))
      (axv:shape! prod '("producer/id" "producer/authenticated?" "github/login") "producer")
      (let ((pid (axv:ax-map-get-kw prod "producer/id"))
            (auth (axv:ax-map-get-kw prod "producer/authenticated?"))
            (login (axv:ax-map-get-kw prod "github/login")))
        (axv:ensure! (and (axv:ax-str-p pid) (string= (axv:ax-str-val pid) +producer-id+))
                     "Unknown GitHub producer" nil)
        (axv:ensure! (axv:ax-bool-p auth) "Producer authenticated flag must be boolean" nil)
        (axv:ensure! (or (axv:ax-nil-p login) (non-blank-ax-str-p login))
                     "Invalid producer login" nil)
        (axv:ensure! (axv:ax-set-contains? +trust-marks+ trust) "Invalid GitHub observation trust" nil)
        (if (eq auth axv:+true+)
            (progn
              (axv:ensure! (non-blank-ax-str-p login) "Authenticated producer requires login" nil)
              (axv:ensure! (axv:ax-equal trust +authenticated-trust+)
                           "Authenticated observation must carry :trust/provider-authenticated" nil))
            (progn
              (axv:ensure! (axv:ax-nil-p login) "Anonymous producer must not carry login" nil)
              (axv:ensure! (axv:ax-equal trust +anonymous-trust+)
                           "Anonymous observation must carry :trust/provider-observed" nil)))))
    ;; Subject & scope
    (let* ((subj (axv:ax-map-get-kw obs "subject"))
           (scope (axv:ax-map-get-kw obs "scope"))
           (fail-step (unless complete-p (axv:ax-map-get-kw obs "observation/failing-step")))
           (fail-coll nil)
           (fail-run-id nil))
      (unless complete-p
        (axv:shape! fail-step '("collection" "page" "reason" "github/run-id") "failing-step")
        (let ((fc (axv:ax-map-get-kw fail-step "collection"))
              (fp (axv:ax-map-get-kw fail-step "page"))
              (fr (axv:ax-map-get-kw fail-step "reason"))
              (frid (axv:ax-map-get-kw fail-step "github/run-id")))
          (axv:ensure! (plain-kw-in-p fc +failing-collections+) "Unknown failing collection" nil)
          (axv:ensure! (axv:pos-int-p fp) "Failing page must be positive integer" nil)
          (axv:ensure! (non-blank-ax-str-p fr) "Failing step requires reason" nil)
          (setf fail-coll (axv:ax-kw-name fc))
          (if (string= fail-coll "jobs")
              (progn
                (axv:ensure! (axv:pos-int-p frid) "Jobs failure requires positive :github/run-id" nil)
                (setf fail-run-id (axv:ax-int-val frid)))
              (axv:ensure! (axv:ax-nil-p frid) "Non-jobs failure must set :github/run-id nil" nil))))
      (axv:shape! subj '("github/owner" "github/repo" "github/pr" "git/base" "git/head" "github/head-repo") "subject")
      (let ((owner (axv:ax-map-get-kw subj "github/owner"))
            (repo (axv:ax-map-get-kw subj "github/repo"))
            (pr (axv:ax-map-get-kw subj "github/pr"))
            (base (axv:ax-map-get-kw subj "git/base"))
            (head (axv:ax-map-get-kw subj "git/head"))
            (hrepo (axv:ax-map-get-kw subj "github/head-repo")))
        (axv:ensure! (and (axv:ax-str-p owner) (github-login-p (axv:ax-str-val owner))) "Invalid owner" nil)
        (axv:ensure! (and (axv:ax-str-p repo) (github-repo-p (axv:ax-str-val repo))) "Invalid repo" nil)
        (axv:ensure! (axv:pos-int-p pr) "Invalid PR number" nil)
        (axv:ensure! (sha40-or-nil-p base) "Invalid base SHA" nil)
        (axv:ensure! (sha40-or-nil-p head) "Invalid head SHA" nil)
        (when complete-p
          (axv:ensure! (and (axv:ax-str-p base) (axv:sha40-str-p (axv:ax-str-val base))
                            (axv:ax-str-p head) (axv:sha40-str-p (axv:ax-str-val head)))
                       "Complete observation requires base and head SHAs" nil))
        (axv:shape! hrepo '("github/owner" "github/repo") "head-repo")
        (axv:ensure! (let ((ho (axv:ax-map-get-kw hrepo "github/owner"))
                           (hr (axv:ax-map-get-kw hrepo "github/repo")))
                       (and (axv:ax-str-p ho) (github-login-p (axv:ax-str-val ho))
                            (axv:ax-str-p hr) (github-repo-p (axv:ax-str-val hr))))
                     "Invalid head-repo identity" nil)
        (axv:shape! scope '("github/owner" "github/repo" "github/pr" "revisions") "scope")
        (let ((revs (axv:ax-map-get-kw scope "revisions")))
          (axv:shape! revs '("base" "head") "revisions")
          (axv:ensure! (and (axv:ax-equal owner (axv:ax-map-get-kw scope "github/owner"))
                            (axv:ax-equal repo (axv:ax-map-get-kw scope "github/repo"))
                            (axv:ax-equal pr (axv:ax-map-get-kw scope "github/pr"))
                            (axv:ax-equal base (axv:ax-map-get-kw revs "base"))
                            (axv:ax-equal head (axv:ax-map-get-kw revs "head")))
                       "Observation scope must match subject" nil)))
      ;; Value section
      (let ((val (axv:ax-map-get-kw obs "value")))
        (axv:shape! val '("pr/record" "changes" "runs" "reviews" "artifacts") "value")
        (let ((prr (axv:ax-map-get-kw val "pr/record")))
          (axv:shape! prr '("github/pr-title" "github/pr-state" "github/draft?"
                            "github/merge-state" "github/mergeable?" "evidence/url")
                      "pr-record")
          (axv:ensure! (axv:ax-str-p (axv:ax-map-get-kw prr "github/pr-title")) "Invalid PR title" nil)
          (axv:ensure! (plain-kw-in-p (axv:ax-map-get-kw prr "github/pr-state") +pr-states+) "Invalid PR state" nil)
          (axv:ensure! (axv:ax-bool-p (axv:ax-map-get-kw prr "github/draft?")) "Draft flag must be boolean" nil)
          (axv:ensure! (plain-kw-in-p (axv:ax-map-get-kw prr "github/merge-state") +merge-states+) "Invalid merge state" nil)
          (let ((mg (axv:ax-map-get-kw prr "github/mergeable?")))
            (axv:ensure! (or (axv:ax-nil-p mg) (axv:ax-bool-p mg)) "Mergeable must be boolean or nil" nil))
          (axv:ensure! (non-blank-ax-str-p (axv:ax-map-get-kw prr "evidence/url")) "Invalid PR URL" nil))
        ;; Changes
        (let ((chg-items (validate-paginated-collection!
                          (axv:ax-map-get-kw val "changes") "changes" complete-p fail-coll)))
          (loop for ch across (axv:ax-vec-items chg-items) do (validate-change-entry! ch)))
        ;; Runs & jobs
        (let* ((run-items (validate-paginated-collection!
                           (axv:ax-map-get-kw val "runs") "runs" complete-p fail-coll))
               (saw-failed-job-run nil))
          (loop for r across (axv:ax-vec-items run-items)
                do (axv:shape! r '("github/run-id" "github/workflow-name" "github/workflow-path"
                                   "github/event" "github/actor" "github/head-sha" "github/conclusion"
                                   "github/attempts" "github/jobs" "evidence/url")
                               "run")
                   (let* ((rid (axv:ax-map-get-kw r "github/run-id"))
                          (conc (axv:ax-map-get-kw r "github/conclusion"))
                          (atts (axv:ax-map-get-kw r "github/attempts"))
                          (jobs-coll (axv:ax-map-get-kw r "github/jobs"))
                          (hsha (axv:ax-map-get-kw r "github/head-sha")))
                     (axv:ensure! (axv:pos-int-p rid) "Invalid run ID" nil)
                     (dolist (kf '("github/workflow-name" "github/workflow-path" "github/event"
                                   "github/actor" "evidence/url"))
                       (axv:ensure! (non-blank-ax-str-p (axv:ax-map-get-kw r kf))
                                    "Run field must be non-blank" (axv:ax-map-of "field" (axv:kw kf))))
                     (axv:ensure! (and (axv:ax-str-p hsha) (axv:sha40-str-p (axv:ax-str-val hsha)))
                                  "Invalid run head-sha" nil)
                     (axv:ensure! (plain-kw-in-p conc +check-conclusions+) "Unknown run conclusion" nil)
                     (validate-attempts! atts)
                     (let* ((att-items (axv:ax-vec-items atts))
                            (last-att (svref att-items (1- (length att-items)))))
                       (axv:ensure! (axv:ax-equal conc (axv:ax-map-get-kw last-att "github/conclusion"))
                                    "Run conclusion must equal latest attempt conclusion" nil))
                     (let* ((is-failing-run (and (not complete-p)
                                                 (string= fail-coll "jobs")
                                                 (= (axv:ax-int-val rid) fail-run-id)))
                            (jobs-vec (validate-paginated-collection!
                                       jobs-coll "jobs"
                                       complete-p
                                       (if is-failing-run "jobs" nil))))
                       (when is-failing-run
                         (axv:ensure! (eq (axv:ax-map-get-kw jobs-coll "pagination/complete") axv:+false+)
                                      "Failing run must mark jobs pagination incomplete" nil)
                         (setf saw-failed-job-run t))
                       (loop for jb across (axv:ax-vec-items jobs-vec)
                             do (axv:shape! jb '("github/job-id" "github/job-name" "github/conclusion"
                                                 "github/selected-attempt" "github/attempts"
                                                 "matrix/axes" "evidence/url")
                                            "job")
                                (let ((jid (axv:ax-map-get-kw jb "github/job-id"))
                                      (jname (axv:ax-map-get-kw jb "github/job-name"))
                                      (jconc (axv:ax-map-get-kw jb "github/conclusion"))
                                      (jsel (axv:ax-map-get-kw jb "github/selected-attempt"))
                                      (jatts (axv:ax-map-get-kw jb "github/attempts"))
                                      (axes (axv:ax-map-get-kw jb "matrix/axes"))
                                      (jurl (axv:ax-map-get-kw jb "evidence/url")))
                                  (axv:ensure! (axv:pos-int-p jid) "Invalid job ID" nil)
                                  (axv:ensure! (non-blank-ax-str-p jname) "Invalid job name" nil)
                                  (axv:ensure! (non-blank-ax-str-p jurl) "Invalid job URL" nil)
                                  (axv:ensure! (plain-kw-in-p jconc +check-conclusions+) "Unknown job conclusion" nil)
                                  (validate-attempts! jatts)
                                  (axv:ensure! (axv:pos-int-p jsel) "Invalid selected attempt" nil)
                                  (let ((matched (loop for a across (axv:ax-vec-items jatts)
                                                       when (axv:ax-equal (axv:ax-map-get-kw a "github/attempt") jsel)
                                                         return a)))
                                    (axv:ensure! matched "Selected attempt must exist in job attempts" nil)
                                    (axv:ensure! (axv:ax-equal jconc (axv:ax-map-get-kw matched "github/conclusion"))
                                                 "Job conclusion must equal selected attempt conclusion" nil))
                                  (axv:ensure! (axv:ax-map-p axes) "Matrix axes must be a map" nil)
                                  (loop for (ak . av) across (axv:ax-map-entries axes)
                                        do (axv:ensure! (and (axv:ax-kw-p ak) (non-blank-ax-str-p av))
                                                        "Matrix axes must map keywords to non-blank strings" nil)))))))
          (when (and (not complete-p) (string= fail-coll "jobs"))
            (axv:ensure! saw-failed-job-run "Failing jobs step must match a run in :runs" nil)))
        ;; Reviews
        (let ((rev-items (validate-paginated-collection!
                          (axv:ax-map-get-kw val "reviews") "reviews" complete-p fail-coll)))
          (loop for rv across (axv:ax-vec-items rev-items)
                do (axv:shape! rv '("github/review-id" "github/reviewer" "github/state"
                                    "github/commit-sha" "github/submitted-at" "evidence/url")
                               "review")
                   (axv:ensure! (axv:pos-int-p (axv:ax-map-get-kw rv "github/review-id")) "Invalid review ID" nil)
                   (axv:ensure! (non-blank-ax-str-p (axv:ax-map-get-kw rv "github/reviewer")) "Invalid reviewer" nil)
                   (axv:ensure! (plain-kw-in-p (axv:ax-map-get-kw rv "github/state") +review-states+) "Invalid review state" nil)
                   (axv:ensure! (let ((cs (axv:ax-map-get-kw rv "github/commit-sha")))
                                  (and (axv:ax-str-p cs) (axv:sha40-str-p (axv:ax-str-val cs))))
                                "Invalid review commit SHA" nil)
                   (axv:ensure! (axv:non-neg-int-p (axv:ax-map-get-kw rv "github/submitted-at")) "Invalid review submitted-at" nil)
                   (axv:ensure! (non-blank-ax-str-p (axv:ax-map-get-kw rv "evidence/url")) "Invalid review URL" nil)))
        ;; Artifacts
        (let ((art-items (validate-paginated-collection!
                          (axv:ax-map-get-kw val "artifacts") "artifacts" complete-p fail-coll)))
          (loop for ar across (axv:ax-vec-items art-items)
                do (axv:shape! ar '("github/artifact-name" "github/digest" "github/expires-at" "evidence/url")
                               "artifact")
                   (axv:ensure! (non-blank-ax-str-p (axv:ax-map-get-kw ar "github/artifact-name")) "Invalid artifact name" nil)
                   (let ((ad (axv:ax-map-get-kw ar "github/digest"))
                         (ae (axv:ax-map-get-kw ar "github/expires-at")))
                     (axv:ensure! (or (axv:ax-nil-p ad) (and (axv:ax-str-p ad) (axv:digest-str-p (axv:ax-str-val ad))))
                                  "Invalid artifact digest" nil)
                     (axv:ensure! (or (axv:ax-nil-p ae) (axv:non-neg-int-p ae)) "Invalid artifact expiry" nil))
                   (axv:ensure! (non-blank-ax-str-p (axv:ax-map-get-kw ar "evidence/url")) "Invalid artifact URL" nil)))))
    ;; Provenance
    (let ((prov (axv:ax-map-get-kw obs "provenance")))
      (axv:shape! prov '("api/urls" "api/etags" "rate-limit" "http/client") "provenance")
      (let ((urls (axv:ax-map-get-kw prov "api/urls"))
            (etags (axv:ax-map-get-kw prov "api/etags"))
            (rl (axv:ax-map-get-kw prov "rate-limit"))
            (hc (axv:ax-map-get-kw prov "http/client")))
        (axv:ensure! (and (axv:ax-vec-p urls) (plusp (length (axv:ax-vec-items urls))))
                     "Provenance :api/urls must be non-empty" nil)
        (let ((url-strs nil))
          (loop for u across (axv:ax-vec-items urls)
                do (axv:ensure! (non-blank-ax-str-p u) "Invalid URL in :api/urls" nil)
                   (when (member (axv:ax-str-val u) url-strs :test #'string=)
                     (axv:invalid! "Duplicate URL in :api/urls" nil))
                   (push (axv:ax-str-val u) url-strs))
          (axv:ensure! (axv:ax-map-p etags) "Provenance :api/etags must be a map" nil)
          (axv:ensure! (= (length (axv:ax-map-entries etags)) (length url-strs))
                       "Provenance :api/etags keys must equal :api/urls" nil)
          (loop for (k . v) across (axv:ax-map-entries etags)
                do (axv:ensure! (and (axv:ax-str-p k)
                                     (member (axv:ax-str-val k) url-strs :test #'string=))
                                "Provenance :api/etags key not in :api/urls" nil)
                   (axv:ensure! (or (axv:ax-nil-p v) (non-blank-ax-str-p v))
                                "Invalid ETag value" nil)))
        (axv:shape! rl '("rate-limit/limit" "rate-limit/remaining" "rate-limit/reset") "rate-limit")
        (dolist (kf '("rate-limit/limit" "rate-limit/remaining" "rate-limit/reset"))
          (let ((rv (axv:ax-map-get-kw rl kf)))
            (axv:ensure! (or (axv:ax-nil-p rv) (axv:non-neg-int-p rv)) "Invalid rate-limit field" nil)))
        (axv:shape! hc '("http/timeout-ms" "http/user-agent" "http/api-version") "http-client")
        (axv:ensure! (axv:pos-int-p (axv:ax-map-get-kw hc "http/timeout-ms")) "Invalid http timeout" nil)
        (axv:ensure! (non-blank-ax-str-p (axv:ax-map-get-kw hc "http/user-agent")) "Invalid user agent" nil)
        (axv:ensure! (non-blank-ax-str-p (axv:ax-map-get-kw hc "http/api-version")) "Invalid api version" nil))))
  obs)

(defun build-observation (data)
  (axv:ensure! (axv:ax-map-p data) "Expected observation input map" nil)
  (let ((unknown nil))
    (loop for (k . nil) across (axv:ax-map-entries data)
          unless (and (axv:ax-kw-p k)
                      (member (axv:kw-full-name k) +observation-input-fields+ :test #'string=))
            do (push k unknown))
    (when unknown
      (axv:invalid! "Unknown observation input fields"
                    (axv:ax-map-of "unknown" (axv:seq->ax-vec (nreverse unknown))))))
  (let* ((status (axv:ax-map-get-kw data "observation/status"))
         (obs (axv:ax-map-of
               "observation/schema-version" (axv:make-ax-int +observation-schema-version+)
               "observation/kind" +observation-kind+
               "observation/status" (or status axv:+nil+)
               "producer" (or (axv:ax-map-get-kw data "producer") axv:+nil+)
               "trust" (or (axv:ax-map-get-kw data "trust") axv:+nil+)
               "subject" (or (axv:ax-map-get-kw data "subject") axv:+nil+)
               "value" (or (axv:ax-map-get-kw data "value") axv:+nil+)
               "provenance" (or (axv:ax-map-get-kw data "provenance") axv:+nil+)
               "scope" (or (axv:ax-map-get-kw data "scope") axv:+nil+))))
    (when (axv:kw-is status "observation" "incomplete")
      (setf obs (axv:ax-map-assoc-kw obs "observation/failing-step"
                                     (or (axv:ax-map-get-kw data "observation/failing-step") axv:+nil+))))
    (validate-observation! obs)))

(defun job-outcome (conclusion)
  (cond
    ((axv:kw-is conclusion nil "success") (axv:kw "pass"))
    ((axv:kw-is conclusion nil "failure") (axv:kw "fail"))
    (t (axv:kw "unknown"))))

(defun validate-gate-specs! (gate-specs)
  (axv:ensure! (and (axv:ax-vec-p gate-specs) (plusp (length (axv:ax-vec-items gate-specs))))
               "Gate specs must be a non-empty vector" nil)
  (let ((seen nil))
    (loop for gs across (axv:ax-vec-items gate-specs)
          do (axv:ensure! (axv:ax-map-p gs) "Gate spec must be a map" nil)
             (let* ((gid (axv:ax-map-get-kw gs "gate/id"))
                    (gname (and (axv:ax-kw-p gid) (null (axv:ax-kw-ns gid)) (axv:ax-kw-name gid))))
               (axv:ensure! (and gname (member gname +gate-ids+ :test #'string=))
                            "Unknown gate ID" nil)
               (when (member gname seen :test #'string=)
                 (axv:invalid! "Duplicate gate IDs" nil))
               (push gname seen)
               (cond
                 ((or (string= gname "pr-identity") (string= gname "merge-state"))
                  (axv:shape! gs '("gate/id") gname))
                 ((string= gname "approvals")
                  (axv:shape! gs '("gate/id" "required/approvals") gname)
                  (axv:ensure! (axv:pos-int-p (axv:ax-map-get-kw gs "required/approvals"))
                               "Required approvals must be a positive integer" nil))
                 ((string= gname "required-checks")
                  (axv:shape! gs '("gate/id" "required/checks") gname)
                  (let ((rc (axv:ax-map-get-kw gs "required/checks")))
                    (axv:ensure! (and (axv:ax-vec-p rc) (plusp (length (axv:ax-vec-items rc))))
                                 "Required checks must be non-empty vector" nil)
                    (loop for c across (axv:ax-vec-items rc)
                          do (axv:ensure! (axv:ax-map-p c) "Required check must be a map" nil)
                             (let ((job (axv:ax-map-get-kw c "required/job"))
                                   (rule (axv:ax-map-get-kw c "selection/rule"))
                                   (axes (axv:ax-map-get-kw c "selection/axes")))
                               (axv:ensure! (non-blank-ax-str-p job) "Required job name must be non-blank" nil)
                               (axv:ensure! (plain-kw-in-p rule +selection-rules+) "Unknown selection rule" nil)
                               (if (axv:kw-is rule nil "named-axes")
                                   (progn
                                     (axv:shape! c '("required/job" "selection/rule" "selection/axes") "required-check")
                                     (axv:ensure! (and (axv:ax-map-p axes) (plusp (length (axv:ax-map-entries axes)))
                                                       (loop for (ak . av) across (axv:ax-map-entries axes)
                                                             always (and (axv:ax-kw-p ak) (non-blank-ax-str-p av))))
                                                  "Named axes selection requires non-empty axes map" nil))
                                   (axv:shape! c '("required/job" "selection/rule") "required-check")))))))))))

(defun evaluate-required-check (chk all-runs head-sha)
  (let* ((job-name (axv:ax-map-get-kw chk "required/job"))
         (rule (axv:ax-map-get-kw chk "selection/rule"))
         (rname (axv:ax-kw-name rule))
         (head-runs nil)
         (ignored nil))
    (loop for r across (axv:ax-vec-items all-runs)
          do (if (axv:ax-equal (axv:ax-map-get-kw r "github/head-sha") head-sha)
                 (push r head-runs)
                 (push (axv:ax-map-get-kw r "github/run-id") ignored)))
    (setf head-runs (nreverse head-runs)
          ignored (axv:seq->ax-vec (nreverse ignored)))
    (let* ((candidates
             (loop for r in head-runs
                   nconc (loop for j across (axv:ax-vec-items (axv:ax-map-get-kw (axv:ax-map-get-kw r "github/jobs") "jobs"))
                               when (axv:ax-equal (axv:ax-map-get-kw j "github/job-name") job-name)
                                 collect j)))
           (considered (axv:seq->ax-vec (mapcar (lambda (j) (axv:ax-map-get-kw j "github/job-id")) candidates)))
           (selected nil)
           (ambiguous-p nil)
           (note nil))
      (cond
        ((null candidates)
         (setf selected nil ambiguous-p nil
               note "required job not observed on the head SHA"))
        ((string= rname "all-required-matrix-jobs")
         (setf selected candidates ambiguous-p nil
               note "all matrix jobs with this name are required"))
        ((string= rname "named-axes")
         (let ((req-axes (axv:ax-map-get-kw chk "selection/axes")))
           (setf selected
                 (remove-if-not
                  (lambda (j)
                    (let ((maxes (axv:ax-map-get-kw j "matrix/axes")))
                      (loop for (ak . av) across (axv:ax-map-entries req-axes)
                            always (axv:ax-equal av (axv:ax-map-get maxes ak)))))
                  candidates)
                 ambiguous-p nil
                 note "only jobs covering the named matrix axes count")))
        ((string= rname "latest")
         (let* ((max-att (loop for j in candidates
                               maximize (axv:ax-int-val (axv:ax-map-get-kw j "github/selected-attempt"))))
                (tied (remove-if-not
                       (lambda (j) (= (axv:ax-int-val (axv:ax-map-get-kw j "github/selected-attempt")) max-att))
                       candidates)))
           (if (= (length tied) 1)
               (setf selected tied ambiguous-p nil
                     note (format nil "latest attempt wins: attempt ~D" max-att))
               (setf selected nil ambiguous-p t
                     note (format nil "ambiguous latest: ~D jobs share attempt ~D"
                                  (length tied) max-att))))))
      (let* ((outcomes (mapcar (lambda (j) (job-outcome (axv:ax-map-get-kw j "github/conclusion"))) selected))
             (pass-n (count-if (lambda (o) (axv:kw-is o nil "pass")) outcomes))
             (fail-n (count-if (lambda (o) (axv:kw-is o nil "fail")) outcomes))
             (outcome (cond
                        ((or ambiguous-p (null selected)) (axv:kw "unknown"))
                        ((= pass-n (length selected)) (axv:kw "pass"))
                        ((plusp fail-n) (axv:kw "fail"))
                        (t (axv:kw "unknown"))))
             (detail (if ambiguous-p
                         "ambiguous latest-attempt selection"
                         (format nil "~D/~D selected jobs pass" pass-n (length selected))))
             (sel-map (axv:ax-map-of
                       "selection/considered" considered
                       "selection/selected" (axv:seq->ax-vec
                                             (mapcar (lambda (j) (axv:ax-map-get-kw j "github/job-id")) selected))
                       "selection/rule" rule
                       "selection/required-job" job-name
                       "selection/ignored-runs" ignored
                       "selection/note" (axv:make-ax-str note)))
             (ev-vec (axv:seq->ax-vec
                      (mapcar (lambda (j)
                                (axv:ax-map-of
                                 "evidence/url" (axv:ax-map-get-kw j "evidence/url")
                                 "evidence/sha" head-sha))
                              selected))))
        (when (string= rname "named-axes")
          (setf sel-map (axv:ax-map-assoc-kw sel-map "selection/axes" (axv:ax-map-get-kw chk "selection/axes"))))
        (axv:ax-map-of
         "required/job" job-name
         "check/outcome" outcome
         "check/detail" (axv:make-ax-str detail)
         "check/evidence" ev-vec
         "gate/selection" sel-map)))))

(defun check-pr (obs gate-specs)
  (validate-observation! obs)
  (validate-gate-specs! gate-specs)
  (let* ((status (axv:ax-map-get-kw obs "observation/status"))
         (complete-p (axv:kw-is status nil "complete"))
         (subj (axv:ax-map-get-kw obs "subject"))
         (val (axv:ax-map-get-kw obs "value"))
         (head-sha (axv:ax-map-get-kw subj "git/head"))
         (gate-results
           (if (not complete-p)
               (let* ((fs (axv:ax-map-get-kw obs "observation/failing-step"))
                      (fc (axv:ax-kw-name (axv:ax-map-get-kw fs "collection")))
                      (fp (axv:ax-int-val (axv:ax-map-get-kw fs "page")))
                      (fr (axv:ax-str-val (axv:ax-map-get-kw fs "reason")))
                      (msg (format nil "observation incomplete: collection ~A page ~D failed (~A)"
                                   fc fp fr)))
                 (loop for gs across (axv:ax-vec-items gate-specs)
                       collect (axv:ax-map-of
                                "gate/id" (axv:ax-map-get-kw gs "gate/id")
                                "gate/outcome" (axv:kw "unknown")
                                "gate/evidence" (axv:ax-vec-of)
                                "gate/detail" (axv:make-ax-str msg))))
               (let ((prr (axv:ax-map-get-kw val "pr/record"))
                     (runs (axv:ax-map-get-kw (axv:ax-map-get-kw val "runs") "runs"))
                     (revs (axv:ax-map-get-kw (axv:ax-map-get-kw val "reviews") "reviews")))
                 (loop for gs across (axv:ax-vec-items gate-specs)
                       for gid = (axv:ax-map-get-kw gs "gate/id")
                       for gname = (axv:ax-kw-name gid)
                       collect
                       (cond
                         ((string= gname "pr-identity")
                          (let* ((pst (axv:ax-map-get-kw prr "github/pr-state"))
                                 (draft-p (eq (axv:ax-map-get-kw prr "github/draft?") axv:+true+))
                                 (ok-p (and (axv:kw-is pst nil "open") (not draft-p)))
                                 (pr-n (axv:ax-int-val (axv:ax-map-get-kw subj "github/pr")))
                                 (det (format nil "PR #~D state ~A~A" pr-n (axv:ax-kw-name pst)
                                              (if draft-p ", draft" ""))))
                            (axv:ax-map-of
                             "gate/id" gid
                             "gate/outcome" (axv:kw (if ok-p "pass" "fail"))
                             "gate/evidence" (axv:ax-vec-of
                                              (axv:ax-map-of
                                               "evidence/url" (axv:ax-map-get-kw prr "evidence/url")
                                               "evidence/sha" head-sha))
                             "gate/detail" (axv:make-ax-str det))))
                         ((string= gname "merge-state")
                          (let* ((ms (axv:ax-map-get-kw prr "github/merge-state"))
                                 (mg (axv:ax-map-get-kw prr "github/mergeable?"))
                                 (out (cond
                                        ((and (axv:kw-is ms nil "clean") (eq mg axv:+true+)) (axv:kw "pass"))
                                        ((axv:kw-is ms nil "dirty") (axv:kw "fail"))
                                        (t (axv:kw "unknown"))))
                                 (det (format nil "merge-state ~A, mergeable? ~A"
                                              (axv:ax-kw-name ms)
                                              (cond ((eq mg axv:+true+) "true")
                                                    ((eq mg axv:+false+) "false")
                                                    (t "nil")))))
                            (axv:ax-map-of
                             "gate/id" gid
                             "gate/outcome" out
                             "gate/evidence" (axv:ax-vec-of
                                              (axv:ax-map-of
                                               "evidence/url" (axv:ax-map-get-kw prr "evidence/url")
                                               "evidence/sha" head-sha))
                             "gate/detail" (axv:make-ax-str det))))
                         ((string= gname "approvals")
                          (let* ((req (axv:ax-int-val (axv:ax-map-get-kw gs "required/approvals")))
                                 (all-revs (coerce (axv:ax-vec-items revs) 'list))
                                 (approved (remove-if-not
                                            (lambda (r)
                                              (and (axv:kw-is (axv:ax-map-get-kw r "github/state") nil "approved")
                                                   (axv:ax-equal (axv:ax-map-get-kw r "github/commit-sha") head-sha)))
                                            all-revs))
                                 (dismissed (count-if
                                             (lambda (r) (axv:kw-is (axv:ax-map-get-kw r "github/state") nil "dismissed"))
                                             all-revs))
                                 (stale (count-if
                                         (lambda (r)
                                           (and (axv:kw-is (axv:ax-map-get-kw r "github/state") nil "approved")
                                                (not (axv:ax-equal (axv:ax-map-get-kw r "github/commit-sha") head-sha))))
                                         all-revs))
                                 (ok-p (>= (length approved) req))
                                 (det (format nil "~D of ~D required approvals on head ~A; ~D dismissed, ~D on superseded SHAs (neither counts)"
                                              (length approved) req (axv:ax-str-val head-sha) dismissed stale)))
                            (axv:ax-map-of
                             "gate/id" gid
                             "gate/outcome" (axv:kw (if ok-p "pass" "unknown"))
                             "gate/evidence" (axv:seq->ax-vec
                                              (mapcar (lambda (r)
                                                        (axv:ax-map-of
                                                         "evidence/url" (axv:ax-map-get-kw r "evidence/url")
                                                         "evidence/sha" (axv:ax-map-get-kw r "github/commit-sha")))
                                                      approved))
                             "gate/detail" (axv:make-ax-str det))))
                         ((string= gname "required-checks")
                          (let* ((rc (axv:ax-map-get-kw gs "required/checks"))
                                 (chk-res (loop for c across (axv:ax-vec-items rc)
                                                collect (evaluate-required-check c runs head-sha)))
                                 (pass-n (count-if (lambda (c) (axv:kw-is (axv:ax-map-get-kw c "check/outcome") nil "pass"))
                                                   chk-res))
                                 (fail-n (count-if (lambda (c) (axv:kw-is (axv:ax-map-get-kw c "check/outcome") nil "fail"))
                                                   chk-res))
                                 (out (cond
                                        ((= pass-n (length chk-res)) (axv:kw "pass"))
                                        ((plusp fail-n) (axv:kw "fail"))
                                        (t (axv:kw "unknown"))))
                                 (ev-all (loop for c in chk-res
                                               nconc (coerce (axv:ax-vec-items (axv:ax-map-get-kw c "check/evidence")) 'list))))
                            (axv:ax-map-of
                             "gate/id" gid
                             "gate/outcome" out
                             "gate/checks" (axv:seq->ax-vec chk-res)
                             "gate/evidence" (axv:seq->ax-vec ev-all)
                             "gate/detail" (axv:make-ax-str
                                            (format nil "~D/~D required checks pass" pass-n (length chk-res)))))))))))
         (any-fail (some (lambda (g) (axv:kw-is (axv:ax-map-get-kw g "gate/outcome") nil "fail")) gate-results))
         (all-pass (every (lambda (g) (axv:kw-is (axv:ax-map-get-kw g "gate/outcome") nil "pass")) gate-results))
         (adv (cond (any-fail (axv:kw "no"))
                    (all-pass (axv:kw "yes"))
                    (t (axv:kw "unknown")))))
    (axv:ax-map-of
     "check/schema-version" (axv:make-ax-int +check-schema-version+)
     "check/kind" +check-kind+
     "check/complete-observation?" (axv:ax-bool-of complete-p)
     "subject" subj
     "gates" (axv:seq->ax-vec gate-results)
     "can-merge" (axv:ax-map-of
                  "can-merge/advisory" adv
                  "can-merge/advisory-only" axv:+true+
                  "can-merge/note" (axv:make-ax-str +can-merge-note+))
     "check/stale" axv:+false+)))

(defun stale-p (report obs)
  (validate-observation! obs)
  (let ((rs (axv:ax-map-get-kw report "subject"))
        (os (axv:ax-map-get-kw obs "subject")))
    (or (not (axv:ax-map-p rs))
        (loop for k in '("github/owner" "github/repo" "github/pr" "git/base" "git/head")
              thereis (not (axv:ax-equal (axv:ax-map-get-kw rs k)
                                         (axv:ax-map-get-kw os k)))))))

(defun report-status (report obs)
  (if (stale-p report obs) (axv:kw "stale") (axv:kw "current")))
