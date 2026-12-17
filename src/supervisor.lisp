;;;; Guarded execution supervisor for Spec 0006 (axiom.supervisor).
;;;; Drives one task end-to-end: input validation, temporary worktree & SQLite
;;;; ledger setup, lease acquisition, bounded agent proposal loop, patch
;;;; admission, real pinned-recipe verification, and gated fake PR recording.

(in-package #:axiom.supervisor)

(defparameter +evaluator-id+ "synth-evaluator-1")

(defun ax-str-or-nil (v)
  (cond
    ((or (null v) (axv:ax-nil-p v)) nil)
    ((axv:ax-str-p v) (axv:ax-str-val v))
    ((stringp v) v)
    (t nil)))

(defun coll-items (v)
  (cond
    ((or (null v) (axv:ax-nil-p v)) nil)
    ((axv:ax-vec-p v) (coerce (axv:ax-vec-items v) 'list))
    ((axv:ax-list-p v) (coerce (axv:ax-list-items v) 'list))
    ((listp v) v)
    (t nil)))

(defun seq-val-p (v)
  (or (axv:ax-vec-p v) (axv:ax-list-p v)))

(defun append-event! (handle prev-env record-fn event-key event)
  (let* ((n (if (and prev-env (not (axv:ax-nil-p prev-env)))
                (1+ (axv:ax-int-val (axv:ax-map-get-kw prev-env "seq")))
                0))
         (tid (or (ax-str-or-nil (axv:ax-map-get-kw event "task/id")) "governance"))
         (now (axproc:now-epoch-ms))
         (inputs (axv:ax-map-of
                  event-key event
                  "task/evaluator" (axv:make-ax-str +evaluator-id+)
                  "event/id" (axv:make-ax-str (format nil "evt-~D" n))
                  "stream/id" (axv:make-ax-str (format nil "synth-stream-~A" tid))
                  "dedup/key" (axv:make-ax-str (format nil "dedup-~D" n))
                  "producer" (axv:make-ax-str +evaluator-id+)
                  "observed/time" (axv:make-ax-int now)
                  "ingested/time" (axv:make-ax-int now)))
         (env (funcall record-fn prev-env inputs)))
    (axstore:append! handle env)))

(defun apply-actions! (worktree actions)
  (let ((count 0))
    (dolist (act actions)
      (when (axv:ax-equal (axv:ax-map-get-kw act "action/kind")
                          (axv:make-kw "action" "write-file"))
        (let* ((rel (ax-str-or-nil (axv:ax-map-get-kw act "action/path")))
               (resolved (when rel (axadwt:resolve-path worktree rel))))
          (when (and resolved (eq (axv:ax-map-get-kw resolved "worktree/ok") axv:+true+))
            (let ((dest (axv:ax-str-val (axv:ax-map-get-kw resolved "worktree/path")))
                  (content (or (ax-str-or-nil (axv:ax-map-get-kw act "action/content")) "")))
              (ensure-directories-exist (pathname dest))
              (axfs:write-file-utf8 dest (concatenate 'string content "synthetic content")))))))
    (incf count (length actions))
    count))

(defun validate-inputs (task adapter-kind)
  (let ((tid (axv:ax-map-get-kw task "task/id"))
        (argv (axv:ax-map-get-kw task "agent/argv")))
    (when (or (eq adapter-kind :process) (and argv (not (axv:ax-nil-p argv))))
      (unless (axled:valid-agent-argv-p argv)
        (axv:invalid! "Task :agent/argv is missing or malformed"
                      (axv:ax-map-of "task/id" tid
                                     "adapter" (axv:kw (string-downcase (symbol-name adapter-kind)))))))
    (let ((agent-to (axv:ax-map-get-kw task "task/agent-timeout-ms")))
      (let ((agent-timeout (cond
                             ((or (null agent-to) (axv:ax-nil-p agent-to)) 30000)
                             ((axv:pos-int-p agent-to) (axv:ax-int-val agent-to))
                             (t (axv:invalid! "Task :task/agent-timeout-ms must be a positive integer"
                                              (axv:ax-map-of "task/id" tid))))))
        (let ((rec-to (axv:ax-map-get-kw task "task/recipe-timeout-seconds")))
          (let ((recipe-timeout
                  (cond
                    ((or (null rec-to) (axv:ax-nil-p rec-to)) 120)
                    ((and (axv:ax-int-p rec-to) (<= 1 (axv:ax-int-val rec-to) 3600))
                     (axv:ax-int-val rec-to))
                    (t (axv:invalid! "Task :task/recipe-timeout-seconds must be an integer in 1..3600"
                                     (axv:ax-map-of "task/id" tid))))))
            (let ((seed (axv:ax-map-get-kw task "task/seed-dir")))
              (when (and seed (not (axv:ax-nil-p seed)))
                (let ((s (ax-str-or-nil seed)))
                  (unless (and s (plusp (length s)) (char= (char s 0) #\/) (axfs:directory-p s))
                    (axv:invalid! "Task :task/seed-dir must be an absolute existing directory"
                                  (axv:ax-map-of "task/id" tid))))))
            (let* ((recipe (axv:ax-map-get-kw task "task/pinned-recipe"))
                   (items (when (seq-val-p recipe) (coll-items recipe))))
              (unless (and items
                           (every (lambda (x) (and (axv:ax-str-p x) (axv:non-blank-str-p (axv:ax-str-val x))))
                                  items))
                (axv:invalid! "Task :task/pinned-recipe must be a non-empty vector of non-blank strings"
                              (axv:ax-map-of "task/id" tid))))
            (values (if (and argv (not (axv:ax-nil-p argv))) argv nil)
                    agent-timeout
                    recipe-timeout)))))))

(defun digest-mismatch (worktree actions)
  (dolist (act actions)
    (when (axv:ax-equal (axv:ax-map-get-kw act "action/kind")
                        (axv:make-kw "action" "write-file"))
      (let ((claimed (axv:ax-map-get-kw act "action/content-digest")))
        (when (and claimed (not (axv:ax-nil-p claimed)))
          (let* ((rel (ax-str-or-nil (axv:ax-map-get-kw act "action/path")))
                 (resolved (axadwt:resolve-path worktree (or rel ""))))
            (cond
              ((not (eq (axv:ax-map-get-kw resolved "worktree/ok") axv:+true+))
               (return-from digest-mismatch
                 (axv:ax-map-of "action/path" (or (axv:ax-map-get-kw act "action/path") axv:+nil+)
                                "action/claimed" claimed
                                "action/actual" (axv:kw "path-escape"))))
              ((not (axfs:regular-file-p (axv:ax-str-val (axv:ax-map-get-kw resolved "worktree/path"))))
               (return-from digest-mismatch
                 (axv:ax-map-of "action/path" (axv:ax-map-get-kw act "action/path")
                                "action/claimed" claimed
                                "action/actual" (axv:kw "missing"))))
              (t
               (let* ((full (axv:ax-str-val (axv:ax-map-get-kw resolved "worktree/path")))
                      (actual (axc:sha256-bytes (axfs:read-file-octets full))))
                 (unless (and (axv:ax-str-p claimed) (string= (axv:ax-str-val claimed) actual))
                   (return-from digest-mismatch
                     (axv:ax-map-of "action/path" (axv:ax-map-get-kw act "action/path")
                                    "action/claimed" claimed
                                    "action/actual" (axv:make-ax-str actual))))))))))))
  nil)

(defun recipe-registry (task worktree-path timeout-seconds)
  (let* ((recipe-strs (mapcar #'axv:ax-str-val (coll-items (axv:ax-map-get-kw task "task/pinned-recipe"))))
         (exe (first recipe-strs))
         (abs-exe (if (and (plusp (length exe)) (char= (char exe 0) #\/))
                      exe
                      (format nil "~A/~A" (string-right-trim "/" worktree-path) exe)))
         (rest-args (axv:seq->ax-vec (mapcar #'axv:make-ax-str (rest recipe-strs)))))
    (axv:ax-map-of
     "registry/version" (axv:make-ax-int 1)
     "commands" (axv:pairs->ax-map
                 (list
                  (cons (axv:make-ax-str "pinned-recipe")
                        (axv:ax-map-of
                         "command/id" (axv:make-ax-str "pinned-recipe")
                         "command/executable" (axv:make-ax-str abs-exe)
                         "command/args" rest-args
                         "command/workdir" (axv:make-ax-str worktree-path)
                         "command/timeout-seconds" (axv:make-ax-int timeout-seconds)
                         "command/stdout-cap-bytes" (axv:make-ax-int 16777216)
                         "command/stderr-cap-bytes" (axv:make-ax-int 16777216)
                         "command/applicability" (axv:make-ax-str "Pinned recipe for supervised task verification")
                         "runner/shell" axv:+false+)))))))

(defun verify-pinned-recipe (task patch-verdict worktree-path timeout-seconds)
  (let* ((tid (axv:ax-map-get-kw task "task/id"))
         (reg (recipe-registry task worktree-path timeout-seconds))
         (evidence
           (handler-case
               (axadrun:run!
                (axv:ax-map-of
                 "registry" reg
                 "command/id" (axv:make-ax-str "pinned-recipe")
                 "args" (axv:ax-map-of)
                 "candidate" (axv:ax-map-of
                              "candidate/base" axv:+nil+
                              "candidate/head" axv:+nil+
                              "candidate/tree" axv:+nil+)))
             (axv:axiom-error (e)
               (if (eq (axv:axiom-error-kind e) :operational)
                   :spawn-failed
                   (error e))))))
    (when (eq evidence :spawn-failed)
      (return-from verify-pinned-recipe
        (axv:ax-map-of "patch/verdict" (axv:kw "failed")
                       "patch/reason" (axv:kw "verification-spawn-failed")
                       "patch/task-id" tid)))
    (let* ((outcome (axv:ax-map-get-kw evidence "run/outcome"))
           (oname (when (axv:ax-kw-p outcome) (axv:ax-kw-name outcome))))
      (cond
        ((string= oname "completed")
         (let ((res (axv:ax-map-get-kw evidence "run/result")))
           (if (axv:kw-is res nil "pass")
               (let* ((run-id (axv:ax-str-val (axv:ax-map-get-kw evidence "run/id")))
                      (out-dig (axv:ax-str-val (axv:ax-map-get-kw evidence "run/stdout-digest")))
                      (err-dig (axv:ax-str-val (axv:ax-map-get-kw evidence "run/stderr-digest")))
                      (rec-vec (axv:seq->ax-vec (coll-items (axv:ax-map-get-kw task "task/pinned-recipe")))))
                 (axexec:verify-patch
                  patch-verdict task
                  (axv:ax-map-of
                   "verification/recipe" rec-vec
                   "verification/exit" (axv:ax-map-get-kw evidence "run/exit")
                   "verification/output" (axv:make-ax-str
                                          (format nil "run ~A stdout ~A stderr ~A" run-id out-dig err-dig)))))
               (axv:ax-map-of "patch/verdict" (axv:kw "failed")
                              "patch/reason" (axv:kw "verification-failed")
                              "patch/task-id" tid
                              "patch/exit" (or (axv:ax-map-get-kw evidence "run/exit") axv:+nil+)))))
        ((string= oname "timed-out")
         (axv:ax-map-of "patch/verdict" (axv:kw "failed")
                        "patch/reason" (axv:kw "verification-timed-out")
                        "patch/task-id" tid))
        ((string= oname "output-capped")
         (axv:ax-map-of "patch/verdict" (axv:kw "failed")
                        "patch/reason" (axv:kw "verification-output-capped")
                        "patch/task-id" tid))
        ((string= oname "cancelled")
         (axv:ax-map-of "patch/verdict" (axv:kw "failed")
                        "patch/reason" (axv:kw "verification-cancelled")
                        "patch/task-id" tid))
        (t
         (axv:ax-map-of "patch/verdict" (axv:kw "failed")
                        "patch/reason" (axv:kw "verification-failed")
                        "patch/task-id" tid))))))

(defun run-loop (task adapter-kind fake-script argv agent-timeout-ms recipe-timeout-seconds)
  (let* ((temp-root (axfs:create-temp-dir "axiom-sup-"))
         (ledger-path (format nil "~A/ledger.db" temp-root))
         (base-dir (format nil "~A/base" temp-root))
         (wt-dir (format nil "~A/wt" temp-root))
         (handle nil))
    (sb-posix:mkdir base-dir #o700)
    (sb-posix:mkdir wt-dir #o700)
    (setf handle (axstore:open! ledger-path :create t :migrate t))
    (unwind-protect
        (handler-case
            (let ((tid-ax (axv:ax-map-get-kw task "task/id"))
                  (tid (axv:ax-str-val (axv:ax-map-get-kw task "task/id")))
                  (seed (ax-str-or-nil (axv:ax-map-get-kw task "task/seed-dir")))
                  (base-files (axv:ax-map-get-kw task "task/base-files")))
              ;; Populate seed dir & base files -> copy to wt-dir preserving executable bits
              (when seed
                (axfs:copy-tree-preserving-attrs seed base-dir))
              (when (axv:ax-map-p base-files)
                (loop for (k . v) across (axv:ax-map-entries base-files)
                      for rel = (if (axv:ax-str-p k) (axv:ax-str-val k) (axc:edn-str k))
                      for txt = (cond ((axv:ax-str-p v) (axv:ax-str-val v))
                                      ((or (null v) (axv:ax-nil-p v)) "")
                                      (t (axc:edn-str v)))
                      for dest = (format nil "~A/~A" base-dir (string-left-trim "/" rel))
                      do (ensure-directories-exist (pathname dest))
                         (axfs:write-file-utf8 dest txt)))
              (axfs:copy-tree-preserving-attrs base-dir wt-dir)
              (let ((worktree (axv:ax-map-of
                               "worktree/id" (axv:make-ax-str (format nil "wt-~A" tid))
                               "worktree/path" (axv:make-ax-str wt-dir)
                               "worktree/root" (axv:make-ax-str temp-root)))
                    (prev-env nil))
                (unless (axv:ax-map-contains-kw? task "task/class")
                  (setf task (axv:ax-map-assoc-kw task "task/class" (axv:make-kw "task-class" "standard"))))
                (labels ((record! (record-fn event-key event)
                           (let ((env (append-event! handle prev-env record-fn event-key event)))
                             (setf prev-env env)
                             env)))
                  ;; 1. Task admission
                  (let* ((tclass (or (axv:ax-map-get-kw task "task/class")
                                     (axv:make-kw "task-class" "standard")))
                         (tcaps (or (axv:ax-map-get-kw task "task/capabilities") axv:+nil+))
                         (tevt (axv:ax-map-of
                                "event/kind" (axv:make-kw "task" "accepted")
                                "task/id" tid-ax
                                "task/class" tclass
                                "task/capabilities" tcaps
                                "task/evaluator" (axv:make-ax-str +evaluator-id+))))
                    (when argv
                      (setf tevt (axv:ax-map-assoc-kw tevt "agent/argv" argv)))
                    (record! #'axled:record-task "task-event" tevt))
                  ;; 1a. Optional publication authorization
                  (let* ((raw-pub (axv:ax-map-get-kw task "task/publication-authorized"))
                         (pub-auth-env (when (and raw-pub (not (axv:ax-nil-p raw-pub)))
                                         (record! #'axled:record-governance "governance-event" raw-pub))))
                    ;; 1b. Self-modifying gate check
                    (when (axv:ax-equal (axv:ax-map-get-kw task "task/class")
                                        (axv:make-kw "task-class" "self-modifying"))
                      (let ((pe (ax-str-or-nil (axv:ax-map-get-kw task "task/pinned-evaluator"))))
                        (unless (and pe (string= pe +evaluator-id+))
                          (axv:invalid! "Self-modifying task requires the pinned previous evaluator"
                                        (axv:ax-map-of "task/id" tid-ax
                                                       "task/class" (axv:ax-map-get-kw task "task/class"))))))
                    ;; 2. Lease acquisition with fencing token
                    (let* ((fencing-token (format nil "synth-fence-~A" (axc:digest tid-ax)))
                           (ft-ax (axv:make-ax-str fencing-token))
                           (wid-ax (axv:make-ax-str "synth-worker-1"))
                           (lease-evt (axv:ax-map-of
                                       "event/kind" (axv:make-kw "lease" "acquired")
                                       "lease/task-id" tid-ax
                                       "lease/worker-id" wid-ax
                                       "lease/token" ft-ax
                                       "lease/expires-at" (axv:make-ax-int (+ (axproc:now-epoch-ms) 60000))
                                       "lease/issued-by" (axv:make-ax-str +evaluator-id+))))
                      (record! #'axled:record-lease "lease-event" lease-evt)
                      (let* ((lease (axv:ax-map-of
                                     "lease/task-id" tid-ax
                                     "lease/worker-id" wid-ax
                                     "lease/token" ft-ax))
                             ;; 3. Agent creation
                             (agent (if (eq adapter-kind :fake)
                                        (axag:make-agent
                                         (axv:ax-map-of
                                          "agent/kind" (axv:kw "fake")
                                          "agent/id" (axv:make-ax-str "synth-agent-1")
                                          "agent/script" (or fake-script (axv:ax-vec-of))))
                                        (axag:make-agent
                                         (axv:ax-map-of
                                          "agent/kind" (axv:kw "process")
                                          "agent/id" (axv:make-ax-str "synth-agent-1")
                                          "agent/worktree" worktree
                                          "agent/timeout-ms" (axv:make-ax-int agent-timeout-ms)))))
                             ;; 4. Proposal loop
                             (loop-start-ms (axproc:monotonic-ms))
                             (results nil)
                             (admitted nil)
                             (attempts 0)
                             (cost-ms 0)
                             (blocker nil))
                        (loop
                          (let* ((wall-sec (max 0 (floor (- (axproc:monotonic-ms) loop-start-ms) 1000)))
                                 (usage (axv:ax-map-of
                                         "budget/attempts" (axv:make-ax-int (1+ attempts))
                                         "budget/cost" (axv:make-ax-int cost-ms)
                                         "budget/wall-seconds" (axv:make-ax-int wall-sec)))
                                 (bcheck (axexec:check-budgets task usage)))
                            (cond
                              ((and bcheck (axv:kw-is bcheck nil "budget-exhausted"))
                               (setf blocker bcheck)
                               (return))
                              ((and bcheck (axv:kw-is bcheck nil "invalid"))
                               (axv:operational! "Budget usage malformed" (axv:ax-map-of "task/id" tid-ax))))
                            (let* ((step-start-ms (axproc:monotonic-ms))
                                   (step (axag:run-agent agent (if (eq adapter-kind :process)
                                                                   (axv:ax-map-of "agent/argv" argv)
                                                                   (axv:ax-map-of))))
                                   (step-cost (- (axproc:monotonic-ms) step-start-ms)))
                              (incf attempts)
                              (incf cost-ms (max 0 step-cost))
                              (let ((reason (axv:ax-map-get-kw step "agent/reason")))
                                (cond
                                  ((and reason (axv:kw-is reason nil "script-exhausted"))
                                   (return))
                                  ((not (eq (axv:ax-map-get-kw step "agent/ok") axv:+true+))
                                   (push (axv:ax-map-of "step" (axv:kw "agent-failed")
                                                        "reason" (or reason (axv:kw "agent-failed")))
                                         results)
                                   (return))
                                  (t
                                   (let* ((raw-prop (axv:ax-map-get-kw step "agent/proposal"))
                                          (prop (if (axv:ax-map-p raw-prop)
                                                    (axv:ax-map-merge
                                                     raw-prop
                                                     (axv:ax-map-of
                                                      "proposal/task-id" tid-ax
                                                      "proposal/worker-id" wid-ax
                                                      "proposal/fencing-token" ft-ax))
                                                    raw-prop))
                                          (verdict (axexec:evaluate-proposal task prop lease))
                                          (vdec (axv:ax-map-get-kw verdict "proposal/decision")))
                                     (cond
                                       ((axv:kw-is vdec nil "deny")
                                        (let ((vrsn (axv:ax-map-get-kw verdict "proposal/reason")))
                                          (push (axv:ax-map-of "step" (axv:kw "proposal-denied")
                                                               "reason" vrsn)
                                                results)
                                          (setf blocker vrsn)
                                          (return)))
                                       ((not (axv:kw-is vdec nil "admit"))
                                        (let ((vrsn (or (axv:ax-map-get-kw verdict "proposal/reason")
                                                        (axv:kw "malformed"))))
                                          (push (axv:ax-map-of "step" (axv:kw "proposal-denied")
                                                               "reason" vrsn)
                                                results)
                                          (setf blocker vrsn)
                                          (return)))
                                       ((eq adapter-kind :process)
                                        (let ((mm (digest-mismatch worktree (coll-items (axv:ax-map-get-kw prop "proposal/actions")))))
                                          (if mm
                                              (progn
                                                (push (axv:ax-map-of "step" (axv:kw "content-digest-mismatch")
                                                                     "detail" mm)
                                                      results)
                                                (setf blocker (axv:kw "content-digest-mismatch"))
                                                (return))
                                              (progn
                                                (push (axv:ax-map-of "step" (axv:kw "proposal-admitted")
                                                                     "proposal/digest" (axv:make-ax-str (axc:digest prop)))
                                                      results)
                                                (push prop admitted)))))
                                       (t
                                        (apply-actions! worktree (coll-items (axv:ax-map-get-kw prop "proposal/actions")))
                                        (push (axv:ax-map-of "step" (axv:kw "proposal-admitted")
                                                             "proposal/digest" (axv:make-ax-str (axc:digest prop)))
                                              results)
                                        (push prop admitted))))))))))
                        (let ((prop-results (axv:seq->ax-vec (nreverse results)))
                              (admitted-vec (axv:seq->ax-vec (nreverse admitted))))
                          (when blocker
                            (record! #'axled:record-task "task-event"
                                     (axv:ax-map-of
                                      "event/kind" (axv:make-kw "task" "blocked")
                                      "task/id" tid-ax
                                      "task/evaluator" (axv:make-ax-str +evaluator-id+)
                                      "task/blockers" (axv:ax-vec-of blocker)))
                            (return-from run-loop
                              (axv:ax-map-of
                               "supervisor/exit" (axv:make-ax-int 0)
                               "supervisor/report" (axv:ax-map-of
                                                    "task/id" tid-ax
                                                    "task/status" (axv:kw "blocked")
                                                    "task/blocker" blocker
                                                    "agent/argv" (or argv axv:+nil+)
                                                    "proposal/steps" prop-results))))
                          ;; 5. Patch admission BEFORE verification
                          (let* ((diff-res (axadwt:diff-worktree worktree base-dir))
                                 (diff (axv:ax-map-get-kw diff-res "diff/operations"))
                                 (patch-verdict (axexec:admit-patch
                                                 task diff admitted-vec lease fencing-token
                                                 (axv:ax-map-of
                                                  "event/kind" (axv:make-kw "governance" "policy-approved")
                                                  "governance/policy-id" (axv:make-ax-str "synth-policy-1")))))
                            (unless (axv:kw-is (axv:ax-map-get-kw patch-verdict "patch/verdict") nil "allow")
                              (let ((prsn (axv:ax-map-get-kw patch-verdict "patch/reason")))
                                (record! #'axled:record-patch "patch-event"
                                         (axv:ax-map-of
                                          "event/kind" (axv:make-kw "patch" "rejected")
                                          "task/id" tid-ax
                                          "task/evaluator" (axv:make-ax-str +evaluator-id+)
                                          "patch/digest" (axv:make-ax-str (axexec:patch-digest diff))
                                          "patch/reason" prsn))
                                (record! #'axled:record-task "task-event"
                                         (axv:ax-map-of
                                          "event/kind" (axv:make-kw "task" "blocked")
                                          "task/id" tid-ax
                                          "task/evaluator" (axv:make-ax-str +evaluator-id+)
                                          "task/blockers" (axv:ax-vec-of prsn)))
                                (return-from run-loop
                                  (axv:ax-map-of
                                   "supervisor/exit" (axv:make-ax-int 0)
                                   "supervisor/report" (axv:ax-map-of
                                                        "task/id" tid-ax
                                                        "task/status" (axv:kw "blocked")
                                                        "task/blocker" prsn)))))
                            ;; 6. Post-action verification
                            (let ((verify-res (verify-pinned-recipe task patch-verdict wt-dir recipe-timeout-seconds)))
                              (unless (axv:kw-is (axv:ax-map-get-kw verify-res "patch/verdict") nil "verified")
                                (let ((vrsn (axv:ax-map-get-kw verify-res "patch/reason")))
                                  (record! #'axled:record-task "task-event"
                                           (axv:ax-map-of
                                            "event/kind" (axv:make-kw "task" "blocked")
                                            "task/id" tid-ax
                                            "task/evaluator" (axv:make-ax-str +evaluator-id+)
                                            "task/blockers" (axv:ax-vec-of vrsn)))
                                  (return-from run-loop
                                    (axv:ax-map-of
                                     "supervisor/exit" (axv:make-ax-int 0)
                                     "supervisor/report" (axv:ax-map-of
                                                          "task/id" tid-ax
                                                          "task/status" (axv:kw "blocked")
                                                          "task/blocker" vrsn)))))
                              ;; 7. Record completion
                              (let ((pdig-ax (axv:ax-map-get-kw patch-verdict "patch/digest"))
                                    (evdig-ax (axv:ax-map-get-kw verify-res "patch/evidence-digest")))
                                (record! #'axled:record-patch "patch-event"
                                         (axv:ax-map-of
                                          "event/kind" (axv:make-kw "patch" "admitted")
                                          "task/id" tid-ax
                                          "task/evaluator" (axv:make-ax-str +evaluator-id+)
                                          "patch/digest" pdig-ax
                                          "patch/evidence-digest" evdig-ax))
                                (record! #'axled:record-task "task-event"
                                         (axv:ax-map-of
                                          "event/kind" (axv:make-kw "task" "completed")
                                          "task/id" tid-ax
                                          "task/evaluator" (axv:make-ax-str +evaluator-id+)))
                                ;; 8. Fake PR publication if ledger-authorized
                                (let* ((pub-event (when pub-auth-env
                                                    (axv:ax-map-get-kw
                                                     (axv:ax-map-get-kw pub-auth-env "payload")
                                                     "governance/event")))
                                       (published (when (axadpr:publication-authorized-p pub-event tid-ax pdig-ax)
                                                    (axadpr:create-pr
                                                     (axv:ax-map-of
                                                      "pr/kind" (axv:kw "fake")
                                                      "pr/task-id" tid-ax
                                                      "pr/patch-digest" pdig-ax)))))
                                  (axv:ax-map-of
                                   "supervisor/exit" (axv:make-ax-int 0)
                                   "supervisor/report" (axv:ax-map-of
                                                        "task/id" tid-ax
                                                        "task/status" (axv:kw "completed")
                                                        "agent/argv" (or argv axv:+nil+)
                                                        "patch/digest" pdig-ax
                                                        "patch/evidence-digest" evdig-ax
                                                        "proposal/steps" prop-results
                                                        "pr/published" (axv:ax-bool-of
                                                                        (and published
                                                                             (eq (axv:ax-map-get-kw published "pr/ok") axv:+true+)))
                                                        "pr/reference" (if published
                                                                           (or (axv:ax-map-get-kw published "pr/reference") axv:+nil+)
                                                                           axv:+nil+))))))))))))))
          (axv:axiom-error (e)
            (let ((ek (axv:axiom-error-kind e)))
              (axv:ax-map-of
               "supervisor/exit" (axv:make-ax-int (if (eq ek :invalid) 4 5))
               "supervisor/report" (axv:ax-map-of
                                    "error" (axv:kw (string-downcase (symbol-name (or ek :operational))))
                                    "message" (axv:make-ax-str (axv:axiom-error-message e))))))
          (error (e)
            (axv:ax-map-of
             "supervisor/exit" (axv:make-ax-int 5)
             "supervisor/report" (axv:ax-map-of
                                  "error" (axv:kw "operational")
                                  "message" (axv:make-ax-str (princ-to-string e))))))
      (ignore-errors (axstore:close! handle))
      (ignore-errors (axfs:delete-tree-no-follow temp-root)))))

(defun run-task (inputs)
  (let* ((def-str (ax-str-or-nil (when (axv:ax-map-p inputs) (axv:ax-map-get-kw inputs "task/definition"))))
         (adapter-str (ax-str-or-nil (when (axv:ax-map-p inputs) (axv:ax-map-get-kw inputs "task/adapter"))))
         (task (if def-str
                   (handler-case (axr:read-strict-data def-str)
                     (error () :malformed))
                   :malformed)))
    (cond
      ((eq task :malformed)
       (axv:ax-map-of
        "supervisor/exit" (axv:make-ax-int 4)
        "supervisor/report" (axv:ax-map-of
                             "error" (axv:kw "invalid")
                             "message" (axv:make-ax-str "Task EDN is malformed"))))
      ((not (and (axv:ax-map-p task) (axv:ax-str-p (axv:ax-map-get-kw task "task/id"))))
       (axv:ax-map-of
        "supervisor/exit" (axv:make-ax-int 4)
        "supervisor/report" (axv:ax-map-of
                             "error" (axv:kw "invalid")
                             "message" (axv:make-ax-str "Task requires :task/id"))))
      ((not (and adapter-str (member adapter-str '("fake" "process") :test #'string=)))
       (axv:ax-map-of
        "supervisor/exit" (axv:make-ax-int 4)
        "supervisor/report" (axv:ax-map-of
                             "error" (axv:kw "invalid")
                             "message" (axv:make-ax-str "Adapter must be fake or process"))))
      (t
       (handler-case
           (let ((akind (if (string= adapter-str "fake") :fake :process)))
             (multiple-value-bind (argv agent-to recipe-to) (validate-inputs task akind)
               (run-loop task akind (axv:ax-map-get-kw task "task/fake-script")
                         argv agent-to recipe-to)))
         (axv:axiom-error (e)
           (let ((ek (axv:axiom-error-kind e)))
             (axv:ax-map-of
              "supervisor/exit" (axv:make-ax-int (if (eq ek :invalid) 4 5))
              "supervisor/report" (axv:ax-map-of
                                   "error" (axv:kw (string-downcase (symbol-name (or ek :operational))))
                                   "message" (axv:make-ax-str (axv:axiom-error-message e)))))))))))
