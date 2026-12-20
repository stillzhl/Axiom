;;;; Pure Spec 0007 v2 Meta-Harness validator, evaluator, lowering, and catalog.
;;;; Depends strictly on pure Common Lisp packages (no I/O, FFI, or host eval).

(in-package #:axiom.harness)

(defparameter +schema-version-2+ 2)

(defparameter +report-limitations+
  (axv:ax-vec-of (axv:kw "unauthenticated-inputs")
                 (axv:kw "test-evidence-is-not-proof")
                 (axv:kw "no-execution-authorization")))

(defun obligation-kinds-catalog ()
  '(("test-suite" "Deterministic unit/integration test suite run matched against pinned digests and producers.")
    ("simulation" "Discrete-event deterministic simulation run with seed-count and invariant trace checks.")
    ("property" "Property-based / QuickCheck-style randomized test suite matched by seed count and digest.")
    ("fault-matrix" "Cartesian fault-injection campaign (fault x topology x duration) with failure tracking.")
    ("trace-invariant" "Kleene K3 quantified formula evaluated over observed execution trace predicates.")
    ("horn-goal" "Stratified Horn-clause goal query evaluated against observed facts and derived rules.")
    ("model-check" "Bounded state-space exploration checking safety/liveness properties.")))

(defparameter +valid-obligation-kinds+
  '("test-suite" "simulation" "property" "fault-matrix"
    "trace-invariant" "horn-goal" "model-check"))

(defun truth-values-catalog ()
  '(("satisfied" "Kleene K3 true: positively established by fresh pinned evidence or ground facts.")
    ("unknown" "Kleene K3 unknown: missing observations, stale/untrusted evidence, or incomplete domain.")
    ("violated" "Kleene K3 false: counterexample found, invariant falsified, or scope boundary violated.")))

(defun scaffold-templates-catalog ()
  '(("distributed-systems" "Consensus and cluster invariants with deterministic simulation and partition fault matrix.")
    ("default" "Minimal single-task unit-test meta-harness starter.")
    ("state-machine" "Lifecycle transition invariants, single-flight guards, simulation, and delivery fault matrix.")
    ("api-authz" "Multi-tenant authorization isolation invariants and property-testing obligations.")
    ("db-migration" "Schema migration safety rules, destructive-DDL guard, and rollback rehearsal Horn goal.")))

(defun is-v2-harness-p (val)
  (and (axv:ax-map-p val)
       (let ((sv (axv:ax-map-get-kw val "schema/version")))
         (and (axv:ax-int-p sv) (= 2 (axv:ax-int-val sv))))))

(defun kw-name-str (v)
  (cond
    ((axv:ax-kw-p v) (axv:kw-full-name v))
    ((axv:ax-str-p v) (axv:ax-str-val v))
    ((axv:ax-sym-p v) (axv:sym-full-name v))
    (t nil)))

(defun coll-items (v)
  (cond
    ((null v) nil)
    ((axv:ax-nil-p v) nil)
    ((axv:ax-vec-p v) (coerce (axv:ax-vec-items v) 'list))
    ((axv:ax-set-p v) (coerce (axv:ax-set-items v) 'list))
    ((axv:ax-list-p v) (coerce (axv:ax-list-items v) 'list))
    (t (axv:invalid! "Expected vector, set, or list collection" nil))))

(defun auto-kw-p (v)
  (and (axv:ax-kw-p v) (axv:kw-is v nil "auto")))

(defun canonical-contract-basis (harness)
  (axv:ax-map-select-keys
   harness
   '("schema/version" "project/id" "specs" "tasks" "obligations"
     "rules" "invariants" "gates" "required-observations")))

(defun resolve-digest-field (val computed-digest)
  (if (and val (auto-kw-p val) computed-digest)
      (axv:make-ax-str computed-digest)
      val))

(defun bind-auto-digests (harness)
  (axv:ensure! (is-v2-harness-p harness) "Expected v2 meta-harness" nil)
  (let* ((c-dig (axc:digest (canonical-contract-basis harness)))
         (policy (axv:ax-map-get-kw harness "policy"))
         (p-dig (when (and policy (not (axv:ax-nil-p policy)) (axv:ax-map-p policy))
                  (axc:digest policy)))
         (r-dig (when (and policy (not (axv:ax-nil-p policy)) (axv:ax-map-p policy))
                  (let ((rd (axv:ax-map-get-kw policy "recipe-digest")))
                    (when (axv:ax-str-p rd) (axv:ax-str-val rd)))))
         (cand (axv:ax-map-get-kw harness "candidate"))
         (new-cand (if (and cand (not (axv:ax-nil-p cand)) (axv:ax-map-p cand))
                       (let ((m cand))
                         (setf m (axv:ax-map-assoc-kw m "contract-digest"
                                                      (resolve-digest-field
                                                       (axv:ax-map-get-kw m "contract-digest") c-dig)))
                         (when p-dig
                           (setf m (axv:ax-map-assoc-kw m "policy-digest"
                                                        (resolve-digest-field
                                                         (axv:ax-map-get-kw m "policy-digest") p-dig))))
                         (when r-dig
                           (setf m (axv:ax-map-assoc-kw m "recipe-digest"
                                                        (resolve-digest-field
                                                         (axv:ax-map-get-kw m "recipe-digest") r-dig))))
                         m)
                       cand))
         (events (axv:ax-map-get-kw harness "events"))
         (new-events
           (if (axv:ax-vec-p events)
               (axv:seq->ax-vec
                (loop for ev across (axv:ax-vec-items events)
                      for etype = (and (axv:ax-map-p ev) (axv:ax-map-get-kw ev "type"))
                      for payload = (and (axv:ax-map-p ev) (axv:ax-map-get-kw ev "payload"))
                      collect (if (and etype (axv:kw-is etype nil "evidence-recorded")
                                       payload (axv:ax-map-p payload))
                                  (let ((np payload))
                                    (when (axv:ax-map-contains-kw? np "contract-digest")
                                      (setf np (axv:ax-map-assoc-kw
                                                np "contract-digest"
                                                (resolve-digest-field
                                                 (axv:ax-map-get-kw np "contract-digest") c-dig))))
                                    (when (and p-dig (axv:ax-map-contains-kw? np "policy-digest"))
                                      (setf np (axv:ax-map-assoc-kw
                                                np "policy-digest"
                                                (resolve-digest-field
                                                 (axv:ax-map-get-kw np "policy-digest") p-dig))))
                                    (when (and r-dig (axv:ax-map-contains-kw? np "recipe-digest"))
                                      (setf np (axv:ax-map-assoc-kw
                                                np "recipe-digest"
                                                (resolve-digest-field
                                                 (axv:ax-map-get-kw np "recipe-digest") r-dig))))
                                    (axv:ax-map-assoc-kw ev "payload" np))
                                  ev)))
               events))
         (res (axv:ax-map-assoc-kw harness "candidate" (or new-cand axv:+nil+))))
    (when new-events
      (setf res (axv:ax-map-assoc-kw res "events" new-events)))
    res))

(defun check-unique-ids! (items key-name context)
  (let ((seen nil))
    (dolist (item items seen)
      (axv:ensure! (axv:ax-map-p item) "Expected a map"
                   (axv:ax-map-of "context" (axv:make-ax-str context)))
      (let* ((raw-id (axv:ax-map-get-kw item key-name))
             (id-str (cond
                       ((axv:id-val-p raw-id) (axv:ax-str-val raw-id))
                       ((axv:ax-kw-p raw-id) (axv:kw-full-name raw-id))
                       (t nil))))
        (axv:ensure! id-str "Invalid or missing identifier"
                     (axv:ax-map-of "context" (axv:make-ax-str context)))
        (when (member id-str seen :test #'string=)
          (axv:invalid! "Duplicate IDs"
                        (axv:ax-map-of "context" (axv:make-ax-str context)
                                       "id" raw-id)))
        (push id-str seen)))))

(defun check-dag! (tasks task-id-set)
  ;; Kahn's topological cycle detection
  (let ((deps-of (make-hash-table :test #'equal))
        (rev-deps (make-hash-table :test #'equal))
        (indeg (make-hash-table :test #'equal))
        (queue nil)
        (visited 0))
    (dolist (tid task-id-set)
      (setf (gethash tid indeg) 0))
    (dolist (tk tasks)
      (let ((tid (axv:ax-str-val (axv:ax-map-get-kw tk "id")))
            (deps (coll-items (axv:ax-map-get-kw tk "depends-on"))))
        (dolist (d deps)
          (axv:ensure! (axv:id-val-p d) "Task dependency must be valid ID" nil)
          (let ((ds (axv:ax-str-val d)))
            (axv:ensure! (member ds task-id-set :test #'string=)
                         "Unknown task dependency"
                         (axv:ax-map-of "task" (axv:make-ax-str tid) "depends-on" d))
            (when (string= ds tid)
              (axv:invalid! "Task dependency cycle" (axv:ax-map-of "task" d)))
            (unless (member ds (gethash tid deps-of) :test #'string=)
              (push ds (gethash tid deps-of))
              (push tid (gethash ds rev-deps))
              (incf (gethash tid indeg 0)))))))
    (dolist (tid task-id-set)
      (when (zerop (gethash tid indeg 0))
        (push tid queue)))
    (loop while queue
          for cur = (pop queue)
          do (incf visited)
             (dolist (nxt (gethash cur rev-deps))
               (decf (gethash nxt indeg))
               (when (zerop (gethash nxt indeg))
                 (push nxt queue))))
    (unless (= visited (length task-id-set))
      (axv:invalid! "Cyclic task dependency graph" nil))))

(defparameter +allowed-harness-top-keys+
  '("schema/version" "project/id" "specs" "tasks" "obligations"
    "rules" "invariants" "gates" "events" "required-observations"
    "policy" "candidate" "changes" "task" "now" "facts"))

(defun validate-harness! (raw-harness)
  (axv:check-strict-data! raw-harness)
  (axv:ensure! (is-v2-harness-p raw-harness) "Expected :schema/version 2 meta-harness" nil)
  (loop for (k . nil) across (axv:ax-map-entries raw-harness)
        do (unless (and (axv:ax-kw-p k)
                        (member (axv:kw-full-name k) +allowed-harness-top-keys+ :test #'string=))
             (axv:invalid! "Unknown field in meta-harness"
                           (axv:ax-map-of "field" k))))
  (let* ((harness (bind-auto-digests raw-harness))
         (pid (axv:ax-map-get-kw harness "project/id"))
         (specs (axv:ax-map-get-kw harness "specs"))
         (tasks (axv:ax-map-get-kw harness "tasks"))
         (obs (axv:ax-map-get-kw harness "obligations"))
         (rules (axv:ax-map-get-kw harness "rules"))
         (invs (axv:ax-map-get-kw harness "invariants"))
         (gates (axv:ax-map-get-kw harness "gates"))
         (events (axv:ax-map-get-kw harness "events"))
         (req-obs (axv:ax-map-get-kw harness "required-observations")))
    (axv:ensure! (axv:id-val-p pid) "Invalid :project/id" nil)
    (dolist (pair (list (cons specs "specs")
                        (cons tasks "tasks")
                        (cons obs "obligations")
                        (cons rules "rules")
                        (cons invs "invariants")
                        (cons gates "gates")
                        (cons events "events")))
      (axv:ensure! (or (null (car pair)) (axv:ax-nil-p (car pair)) (axv:ax-vec-p (car pair)))
                   "Expected vector field in meta-harness"
                   (axv:ax-map-of "field" (axv:kw (cdr pair)))))
    (when (and req-obs (not (axv:ax-nil-p req-obs)))
      (axv:ensure! (or (axv:ax-set-p req-obs) (axv:ax-vec-p req-obs))
                   "Expected set or vector for :required-observations" nil))
    (let* ((spec-list (coll-items specs))
           (task-list (coll-items tasks))
           (ob-list (coll-items obs))
           (rule-list (coll-items rules))
           (inv-list (coll-items invs))
           (gate-list (coll-items gates))
           (spec-ids (check-unique-ids! spec-list "id" "specs"))
           (task-ids (check-unique-ids! task-list "id" "tasks"))
           (ob-ids (check-unique-ids! ob-list "id" "obligations"))
           (inv-ids (check-unique-ids! inv-list "id" "invariants")))
      (check-unique-ids! rule-list "id" "rules")
      ;; Validate gates (accept :gate/id or :id)
      (let ((seen-gates nil))
        (dolist (g gate-list)
          (axv:ensure! (axv:ax-map-p g) "Gate must be a map" nil)
          (let* ((gid (or (axv:ax-map-get-kw g "gate/id") (axv:ax-map-get-kw g "id")))
                 (gs (kw-name-str gid)))
            (axv:ensure! (and gs (not (axv:str-blank-p gs))) "Invalid gate id" nil)
            (when (member gs seen-gates :test #'string=)
              (axv:invalid! "Duplicate gate id" (axv:ax-map-of "gate/id" gid)))
            (push gs seen-gates))))
      ;; Validate specs
      (dolist (sp spec-list)
        (let ((rev (axv:ax-map-get-kw sp "revision"))
              (st (axv:ax-map-get-kw sp "state")))
          (when (and rev (not (axv:ax-nil-p rev)))
            (axv:ensure! (axv:id-val-p rev) "Invalid spec revision" nil))
          (axv:ensure! (axv:ax-kw-p st) "Spec :state must be keyword" nil)))
      ;; Validate obligations & 7 obligation kinds
      (dolist (ob ob-list)
        (let* ((kind (axv:ax-map-get-kw ob "kind"))
               (ks (and (axv:ax-kw-p kind) (axv:kw-full-name kind))))
          (axv:ensure! (and ks (member ks +valid-obligation-kinds+ :test #'string=))
                       "Unsupported obligation kind"
                       (axv:ax-map-of "kind" (or kind axv:+nil+)))
          (when (string= ks "horn-goal")
            (axv:ensure! (axv:ax-map-get-kw ob "goal")
                         ":horn-goal obligation requires :goal" nil))
          (when (string= ks "trace-invariant")
            (let ((inv-ref (axv:ax-map-get-kw ob "invariant"))
                  (inline-expr (axv:ax-map-get-kw ob "expr")))
              (axv:ensure! (or inline-expr
                               (and inv-ref
                                    (member (kw-name-str inv-ref) inv-ids :test #'string=)))
                           ":trace-invariant obligation requires valid :invariant or :expr" nil)))))
      ;; Validate tasks (spec reference, DAG, scope paths, obligation refs)
      (dolist (tk task-list)
        (let ((sp-ref (axv:ax-map-get-kw tk "spec")))
          (when (and sp-ref (not (axv:ax-nil-p sp-ref)))
            (axv:ensure! (and (axv:id-val-p sp-ref)
                              (member (axv:ax-str-val sp-ref) spec-ids :test #'string=))
                         "Unknown spec referenced by task" nil)))
        (dolist (sc (coll-items (axv:ax-map-get-kw tk "scope")))
          (axv:ensure! (and (axv:ax-str-p sc)
                            (or (axv:path-p (axv:ax-str-val sc))
                                (axv:prefix-p (axv:ax-str-val sc))))
                       "Invalid task scope entry"
                       (axv:ax-map-of "scope" sc)))
        (dolist (ob-ref (coll-items (axv:ax-map-get-kw tk "obligations")))
          (axv:ensure! (and (axv:id-val-p ob-ref)
                            (member (axv:ax-str-val ob-ref) ob-ids :test #'string=))
                       "Unknown obligation referenced by task" nil)))
      (check-dag! task-list task-ids)
      ;; Validate selected task
      (let ((sel-task (axv:ax-map-get-kw harness "task")))
        (when (and sel-task (not (axv:ax-nil-p sel-task)))
          (axv:ensure! (and (axv:id-val-p sel-task)
                            (member (axv:ax-str-val sel-task) task-ids :test #'string=))
                       "Selected :task not found in harness" nil)))
      ;; Validate rules & stratified negation
      (dolist (r rule-list)
        (let ((hd (axv:ax-map-get-kw r "head"))
              (bd (axv:ax-map-get-kw r "body")))
          (axv:ensure! (and (axv:ax-vec-p hd) (>= (length (axv:ax-vec-items hd)) 1))
                       "Rule :head must be non-empty vector [pred args...]" nil)
          (axv:ensure! (axv:ax-vec-p bd) "Rule :body must be vector" nil)))
      (axlog:validate-stratified! rule-list)
      ;; Validate invariants
      (dolist (inv inv-list)
        (axv:ensure! (axv:ax-map-get-kw inv "expr") "Invariant requires :expr" nil)
        (let ((sev (axv:ax-map-get-kw inv "severity")))
          (when (and sev (not (axv:ax-nil-p sev)))
            (axv:ensure! (and (axv:ax-kw-p sev)
                              (or (axv:kw-is sev nil "deny")
                                  (axv:kw-is sev nil "defer")))
                         "Invariant :severity must be :deny or :defer" nil))))
      ;; Validate events basic structure
      (dolist (ev (coll-items events))
        (axv:ensure! (axv:ax-map-p ev) "Event must be map" nil)
        (axv:ensure! (axv:ax-kw-p (axv:ax-map-get-kw ev "type"))
                     "Event requires keyword :type" nil)))
    harness))

;;; ------------------------------------------------------------------
;;; Replay, Evidence Matching & 3-Valued Evaluation

(defun extract-fact-item (item)
  (cond
    ((axv:ax-vec-p item) item)
    ((axv:ax-map-p item)
     (or (axv:ax-map-get-kw item "atom")
         (axv:ax-map-get-kw item "fact")
         (axv:invalid! "Observation fact map requires :atom or :fact" nil)))
    (t (axv:invalid! "Observation fact must be tuple vector or {:atom ...}" nil))))

(defun collect-replay-state (harness)
  (let ((base-facts nil)
        (present-obs nil)
        (incomplete-obs nil)
        (quarantined nil)
        (evidence-by-ob (make-hash-table :test #'equal)))
    ;; Optional top-level :facts vector
    (dolist (f (coll-items (axv:ax-map-get-kw harness "facts")))
      (push (extract-fact-item f) base-facts))
    ;; Events replay in order
    (dolist (ev (coll-items (axv:ax-map-get-kw harness "events")))
      (let* ((etype (axv:ax-map-get-kw ev "type"))
             (ename (axv:kw-full-name etype))
             (payload (or (axv:ax-map-get-kw ev "payload") ev)))
        (cond
          ((string= ename "claim-asserted")
           ;; Unverified self-claim: ALWAYS quarantined, never becomes fact or evidence
           (push ev quarantined))
          ((string= ename "observation-recorded")
           (let ((okind (or (axv:ax-map-get-kw payload "observation/kind")
                            (axv:ax-map-get-kw payload "domain")
                            (axv:ax-map-get-kw payload "kind")))
                 (comp (axv:ax-map-get-kw payload "complete?"))
                 (facts (axv:ax-map-get-kw payload "facts")))
             (when okind
               (let ((ks (kw-name-str okind)))
                 (when ks
                   (pushnew ks present-obs :test #'string=)
                   (when (and comp (axv:ax-bool-p comp) (not (axv:ax-bool-val comp)))
                     (pushnew ks incomplete-obs :test #'string=)))))
             (dolist (f (coll-items facts))
               (push (extract-fact-item f) base-facts))))
          ((string= ename "evidence-recorded")
           (let ((ob-id (axv:ax-map-get-kw payload "obligation")))
             (when (axv:id-val-p ob-id)
               (push payload (gethash (axv:ax-str-val ob-id) evidence-by-ob))))))))
    (values (nreverse base-facts)
            (nreverse present-obs)
            (nreverse incomplete-obs)
            (nreverse quarantined)
            evidence-by-ob)))

(defun evaluate-evidence-obligation (ob evs harness)
  (let* ((ob-id (axv:ax-str-val (axv:ax-map-get-kw ob "id")))
         (ob-kind (axv:ax-map-get-kw ob "kind"))
         (policy (axv:ax-map-get-kw harness "policy"))
         (candidate (axv:ax-map-get-kw harness "candidate"))
         (now-v (axv:ax-map-get-kw harness "now"))
         (now (if (axv:ax-int-p now-v) (axv:ax-int-val now-v) 0))
         (max-age (when (and policy (axv:ax-map-p policy))
                    (let ((ma (axv:ax-map-get-kw policy "max-age-seconds")))
                      (when (axv:ax-int-p ma) (axv:ax-int-val ma)))))
         (trusted-prods (when (and policy (axv:ax-map-p policy))
                          (axv:ax-map-get-kw policy "producers")))
         (exp-cdig (or (when (and candidate (axv:ax-map-p candidate))
                         (axv:ax-str-val (or (axv:ax-map-get-kw candidate "contract-digest")
                                             (axv:make-ax-str ""))))
                       nil))
         (exp-pdig (when (and candidate (axv:ax-map-p candidate)
                              (axv:ax-str-p (axv:ax-map-get-kw candidate "policy-digest")))
                     (axv:ax-str-val (axv:ax-map-get-kw candidate "policy-digest"))))
         (exp-rdig (when (and candidate (axv:ax-map-p candidate)
                              (axv:ax-str-p (axv:ax-map-get-kw candidate "recipe-digest")))
                     (axv:ax-str-val (axv:ax-map-get-kw candidate "recipe-digest"))))
         (min-seeds (let ((ms (axv:ax-map-get-kw ob "min-seeds")))
                      (when (axv:ax-int-p ms) (axv:ax-int-val ms))))
         (min-states (let ((ms (axv:ax-map-get-kw ob "min-states")))
                       (when (axv:ax-int-p ms) (axv:ax-int-val ms)))))
    (if (null evs)
        (axv:ax-map-of
         "obligation/id" (axv:make-ax-str ob-id)
         "obligation/kind" ob-kind
         "obligation/truth" (axv:kw "unknown")
         "obligation/reason" (axv:kw "missing-evidence"))
        ;; evs was pushed in chronological order, so car is newest
        (let* ((ev (first evs))
               (fresh-v (axv:ax-map-get-kw ev "fresh?"))
               (obs-at-v (or (axv:ax-map-get-kw ev "observed-at")
                             (axv:ax-map-get-kw ev "at")))
               (prod (axv:ax-map-get-kw ev "producer"))
               (ev-cdig (axv:ax-map-get-kw ev "contract-digest"))
               (ev-pdig (axv:ax-map-get-kw ev "policy-digest"))
               (ev-rdig (axv:ax-map-get-kw ev "recipe-digest"))
               (seeds-v (axv:ax-map-get-kw ev "seed-count"))
               (states-v (axv:ax-map-get-kw ev "states-explored"))
               (ctrs (axv:ax-map-get-kw ev "counterexamples"))
               (res-kw (axv:ax-map-get-kw ev "result"))
               (passed-v (axv:ax-map-get-kw ev "passed?"))
               (stale-p
                 (or (and fresh-v (axv:ax-bool-p fresh-v) (not (axv:ax-bool-val fresh-v)))
                     (and max-age (axv:ax-int-p obs-at-v)
                          (or (> (axv:ax-int-val obs-at-v) now)
                              (> (- now (axv:ax-int-val obs-at-v)) max-age)))))
               (untrusted-prod-p
                 (and trusted-prods (axv:ax-set-p trusted-prods) (not (axv:ax-empty-p trusted-prods))
                      (or (null prod) (not (axv:ax-set-contains? trusted-prods prod)))))
               (digest-mismatch-p
                 (or (and (axv:ax-str-p ev-cdig) exp-cdig (plusp (length exp-cdig))
                          (not (string= (axv:ax-str-val ev-cdig) exp-cdig)))
                     (and (axv:ax-str-p ev-pdig) exp-pdig
                          (not (string= (axv:ax-str-val ev-pdig) exp-pdig)))
                     (and (axv:ax-str-p ev-rdig) exp-rdig
                          (not (string= (axv:ax-str-val ev-rdig) exp-rdig)))))
               (low-seeds-p
                 (and min-seeds (or (null seeds-v) (not (axv:ax-int-p seeds-v))
                                    (< (axv:ax-int-val seeds-v) min-seeds))))
               (low-states-p
                 (and min-states (or (null states-v) (not (axv:ax-int-p states-v))
                                     (< (axv:ax-int-val states-v) min-states))))
               (failed-p
                 (or (and ctrs (axv:ax-vec-p ctrs) (plusp (length (axv:ax-vec-items ctrs))))
                     (and passed-v (axv:ax-bool-p passed-v) (not (axv:ax-bool-val passed-v)))
                     (and res-kw (axv:ax-kw-p res-kw)
                          (or (axv:kw-is res-kw nil "failed")
                              (axv:kw-is res-kw nil "violated")))))
               (passed-ok-p
                 (or (and passed-v (axv:ax-bool-p passed-v) (axv:ax-bool-val passed-v))
                     (and res-kw (axv:ax-kw-p res-kw)
                          (or (axv:kw-is res-kw nil "passed")
                              (axv:kw-is res-kw nil "satisfied"))))))
          (cond
            (failed-p
             (axv:ax-map-of
              "obligation/id" (axv:make-ax-str ob-id)
              "obligation/kind" ob-kind
              "obligation/truth" (axv:kw "violated")
              "obligation/reason" (axv:kw "evidence-failed")
              "obligation/counterexamples" (or ctrs (axv:ax-vec-of))))
            (stale-p
             (axv:ax-map-of
              "obligation/id" (axv:make-ax-str ob-id)
              "obligation/kind" ob-kind
              "obligation/truth" (axv:kw "unknown")
              "obligation/reason" (axv:kw "stale-evidence")))
            (digest-mismatch-p
             (axv:ax-map-of
              "obligation/id" (axv:make-ax-str ob-id)
              "obligation/kind" ob-kind
              "obligation/truth" (axv:kw "unknown")
              "obligation/reason" (axv:kw "digest-mismatch")))
            (untrusted-prod-p
             (axv:ax-map-of
              "obligation/id" (axv:make-ax-str ob-id)
              "obligation/kind" ob-kind
              "obligation/truth" (axv:kw "unknown")
              "obligation/reason" (axv:kw "untrusted-producer")))
            (low-seeds-p
             (axv:ax-map-of
              "obligation/id" (axv:make-ax-str ob-id)
              "obligation/kind" ob-kind
              "obligation/truth" (axv:kw "unknown")
              "obligation/reason" (axv:kw "insufficient-seeds")))
            (low-states-p
             (axv:ax-map-of
              "obligation/id" (axv:make-ax-str ob-id)
              "obligation/kind" ob-kind
              "obligation/truth" (axv:kw "unknown")
              "obligation/reason" (axv:kw "insufficient-exploration")))
            (passed-ok-p
             (axv:ax-map-of
              "obligation/id" (axv:make-ax-str ob-id)
              "obligation/kind" ob-kind
              "obligation/truth" (axv:kw "satisfied")
              "obligation/reason" (axv:kw "verified-evidence")))
            (t
             (axv:ax-map-of
              "obligation/id" (axv:make-ax-str ob-id)
              "obligation/kind" ob-kind
              "obligation/truth" (axv:kw "unknown")
              "obligation/reason" (axv:kw "inconclusive-evidence"))))))))

(defun eval-single-obligation (ob kb inv-by-id evidence-by-ob harness)
  (let* ((ob-id (axv:ax-str-val (axv:ax-map-get-kw ob "id")))
         (ob-kind (axv:ax-map-get-kw ob "kind"))
         (ks (axv:kw-full-name ob-kind))
         (req-extra (coll-items (axv:ax-map-get-kw ob "required-observations"))))
    (cond
      ((string= ks "horn-goal")
       (let ((goal (axv:ax-map-get-kw ob "goal")))
         (multiple-value-bind (tr pr) (axlog:evaluate-goal kb goal nil)
           (axv:ax-map-of
            "obligation/id" (axv:make-ax-str ob-id)
            "obligation/kind" ob-kind
            "obligation/truth" tr
            "obligation/reason" (if (axv:kw-is tr nil "satisfied")
                                    (axv:kw "horn-goal-proved")
                                    (if (axv:kw-is tr nil "unknown")
                                        (axv:kw "missing-observations")
                                        (axv:kw "horn-goal-falsified")))
            "obligation/proof" pr))))
      ((string= ks "trace-invariant")
       (let* ((inv-ref (axv:ax-map-get-kw ob "invariant"))
              (inv (if inv-ref
                       (gethash (kw-name-str inv-ref) inv-by-id)
                       (axv:ax-map-of "id" (axv:kw ob-id)
                                      "severity" (axv:kw "deny")
                                      "expr" (axv:ax-map-get-kw ob "expr"))))
              (res (axlog:evaluate-invariant kb inv))
              (tr (axv:ax-map-get-kw res "invariant/truth")))
         (axv:ax-map-of
          "obligation/id" (axv:make-ax-str ob-id)
          "obligation/kind" ob-kind
          "obligation/truth" tr
          "obligation/reason" (if (axv:kw-is tr nil "satisfied")
                                  (axv:kw "invariant-holds")
                                  (if (axv:kw-is tr nil "unknown")
                                      (axv:kw "missing-domain-observations")
                                      (axv:kw "invariant-violated")))
          "obligation/proof" (axv:ax-map-get-kw res "invariant/proof"))))
      (t
       (let ((missing-ob-obs
               (loop for r in req-extra
                     for rn = (kw-name-str r)
                     when (and rn
                               (or (not (gethash rn (axiom.logic::kb-present-obs kb)))
                                   (gethash rn (axiom.logic::kb-missing-obs kb))))
                       collect (axv:kw rn))))
         (if missing-ob-obs
             (axv:ax-map-of
              "obligation/id" (axv:make-ax-str ob-id)
              "obligation/kind" ob-kind
              "obligation/truth" (axv:kw "unknown")
              "obligation/reason" (axv:kw "missing-observations")
              "obligation/missing-observations" (axv:seq->ax-vec missing-ob-obs))
             (evaluate-evidence-obligation ob (gethash ob-id evidence-by-ob) harness)))))))

(defun scope-confined-truth (tk changes)
  (if (or (null changes) (axv:ax-nil-p changes))
      (values (axv:kw "satisfied") (axv:kw "no-changes-supplied"))
      (let ((complete-p (axv:ax-map-get-kw changes "complete?"))
            (files (coll-items (axv:ax-map-get-kw changes "files")))
            (scopes (mapcar #'axv:ax-str-val (coll-items (axv:ax-map-get-kw tk "scope")))))
        (cond
          ((and (axv:ax-bool-p complete-p) (not (axv:ax-bool-val complete-p)))
           (values (axv:kw "unknown") (axv:kw "incomplete-changes")))
          ((loop for f in files
                 for kind = (axv:ax-map-get-kw f "kind")
                 for op = (axv:ax-map-get-kw f "old-path")
                 for np = (axv:ax-map-get-kw f "new-path")
                 for paths = (remove nil
                                     (list (when (axv:ax-str-p op) (axv:ax-str-val op))
                                           (when (axv:ax-str-p np) (axv:ax-str-val np))))
                 thereis (or (axv:kw-is kind nil "symlink")
                             (loop for p in paths
                                   thereis (not (some (lambda (sc)
                                                        (if (axv:str-ends-with-p sc "/")
                                                            (axv:str-starts-with-p p sc)
                                                            (string= p sc)))
                                                      scopes)))))
           (values (axv:kw "violated") (axv:kw "out-of-scope-change")))
          (t (values (axv:kw "satisfied") (axv:kw "scope-confined")))))))

(defun run-harness-analysis (raw-harness)
  (let* ((harness (validate-harness! raw-harness))
         (req-obs (mapcar #'kw-name-str (coll-items (axv:ax-map-get-kw harness "required-observations"))))
         (rules (coll-items (axv:ax-map-get-kw harness "rules")))
         (invs (coll-items (axv:ax-map-get-kw harness "invariants")))
         (obs (coll-items (axv:ax-map-get-kw harness "obligations")))
         (tasks (coll-items (axv:ax-map-get-kw harness "tasks")))
         (specs (coll-items (axv:ax-map-get-kw harness "specs")))
         (inv-by-id (make-hash-table :test #'equal))
         (spec-by-id (make-hash-table :test #'equal)))
    (dolist (inv invs)
      (setf (gethash (kw-name-str (axv:ax-map-get-kw inv "id")) inv-by-id) inv))
    (dolist (sp specs)
      (setf (gethash (axv:ax-str-val (axv:ax-map-get-kw sp "id")) spec-by-id) sp))
    (multiple-value-bind (base-facts present-obs incomplete-obs quarantined evidence-by-ob)
        (collect-replay-state harness)
      (let* ((missing-obs
               (loop for r in req-obs
                     when (or (not (member r present-obs :test #'string=))
                              (member r incomplete-obs :test #'string=))
                       collect (axv:kw r)))
             (kb (axlog:solve-rules base-facts rules
                                    :required-obs req-obs
                                    :present-obs present-obs
                                    :incomplete-obs incomplete-obs))
             (ob-results
               (mapcar (lambda (ob) (eval-single-obligation ob kb inv-by-id evidence-by-ob harness))
                       obs))
             (ob-by-id (make-hash-table :test #'equal)))
        (dolist (r ob-results)
          (setf (gethash (axv:ax-str-val (axv:ax-map-get-kw r "obligation/id")) ob-by-id) r))
        (let* ((inv-results
                 (mapcar (lambda (inv) (axlog:evaluate-invariant kb inv)) invs))
               (changes (axv:ax-map-get-kw harness "changes"))
               (task-evals
                 (mapcar (lambda (tk)
                           (let* ((tid (axv:ax-str-val (axv:ax-map-get-kw tk "id")))
                                  (sp-id (axv:ax-map-get-kw tk "spec"))
                                  (sp (when (axv:ax-str-p sp-id)
                                        (gethash (axv:ax-str-val sp-id) spec-by-id)))
                                  (sp-state (when sp (axv:ax-map-get-kw sp "state")))
                                  (sp-ok (or (null sp)
                                             (axv:kw-is sp-state nil "accepted")
                                             (axv:kw-is sp-state nil "verified")))
                                  (tk-obs (loop for oid in (coll-items (axv:ax-map-get-kw tk "obligations"))
                                                collect (gethash (axv:ax-str-val oid) ob-by-id))))
                             (multiple-value-bind (sc-tr sc-rsn) (scope-confined-truth tk changes)
                               (axv:ax-map-of
                                "task/id" (axv:make-ax-str tid)
                                "spec-accepted?" (axv:ax-bool-of sp-ok)
                                "scope-truth" sc-tr
                                "scope-reason" sc-rsn
                                "result" (cond
                                           ((or (axv:kw-is sc-tr nil "violated")
                                                (some (lambda (r)
                                                        (axv:kw-is (axv:ax-map-get-kw r "obligation/truth")
                                                                   nil "violated"))
                                                      tk-obs))
                                            (axv:kw "deny"))
                                           ((or (not sp-ok)
                                                (axv:kw-is sc-tr nil "unknown")
                                                (some (lambda (r)
                                                        (axv:kw-is (axv:ax-map-get-kw r "obligation/truth")
                                                                   nil "unknown"))
                                                      tk-obs))
                                            (axv:kw "defer"))
                                           (t (axv:kw "allow")))))))
                         tasks)))
          (values harness kb ob-results inv-results task-evals missing-obs quarantined spec-by-id))))))

(defun evaluate-harness (raw-harness)
  (multiple-value-bind (harness kb ob-results inv-results task-evals missing-obs quarantined spec-by-id)
      (run-harness-analysis raw-harness)
    (declare (ignore kb spec-by-id))
    (let* ((sel-task (axv:ax-map-get-kw harness "task"))
           (active-tasks (if (axv:ax-str-p sel-task)
                             (remove-if-not
                              (lambda (te) (string= (axv:ax-str-val (axv:ax-map-get-kw te "task/id"))
                                                    (axv:ax-str-val sel-task)))
                              task-evals)
                             task-evals))
           (any-ob-violated (some (lambda (r) (axv:kw-is (axv:ax-map-get-kw r "obligation/truth") nil "violated"))
                                  ob-results))
           (any-ob-unknown (some (lambda (r) (axv:kw-is (axv:ax-map-get-kw r "obligation/truth") nil "unknown"))
                                 ob-results))
           (any-inv-deny (some (lambda (ir)
                                 (and (axv:kw-is (axv:ax-map-get-kw ir "invariant/truth") nil "violated")
                                      (axv:kw-is (axv:ax-map-get-kw ir "invariant/severity") nil "deny")))
                               inv-results))
           (any-inv-defer (some (lambda (ir)
                                  (or (axv:kw-is (axv:ax-map-get-kw ir "invariant/truth") nil "unknown")
                                      (and (axv:kw-is (axv:ax-map-get-kw ir "invariant/truth") nil "violated")
                                           (axv:kw-is (axv:ax-map-get-kw ir "invariant/severity") nil "defer"))))
                                inv-results))
           (any-task-deny (some (lambda (te) (axv:kw-is (axv:ax-map-get-kw te "result") nil "deny"))
                                active-tasks))
           (any-task-defer (some (lambda (te) (axv:kw-is (axv:ax-map-get-kw te "result") nil "defer"))
                                 active-tasks))
           (verdict (cond
                      ((or any-ob-violated any-inv-deny any-task-deny) (axv:kw "deny"))
                      ((or any-ob-unknown any-inv-defer any-task-defer (not (null missing-obs)))
                       (axv:kw "defer"))
                      (t (axv:kw "allow"))))
           (counterexamples
             (loop for ir in inv-results
                   when (axv:kw-is (axv:ax-map-get-kw ir "invariant/truth") nil "violated")
                     collect (axv:ax-map-of
                              "source" (axv:ax-map-get-kw ir "invariant/id")
                              "proof" (axv:ax-map-get-kw ir "invariant/proof"))))
           (basis (axv:ax-map-of
                   "schema/version" (axv:make-ax-int +schema-version-2+)
                   "project/id" (axv:ax-map-get-kw harness "project/id")
                   "mode" (axv:kw "offline-meta-harness")
                   "verdict" verdict
                   "result" verdict
                   "input/digest" (axv:make-ax-str (axc:digest harness))
                   "contract/digest" (axv:make-ax-str (axc:digest (canonical-contract-basis harness)))
                   "obligations" (axv:seq->ax-vec ob-results)
                   "invariants" (axv:seq->ax-vec inv-results)
                   "tasks" (axv:seq->ax-vec task-evals)
                   "counterexamples" (axv:seq->ax-vec counterexamples)
                   "missing-observations" (axv:seq->ax-vec missing-obs)
                   "quarantined-claims" (axv:seq->ax-vec quarantined)
                   "limitations" +report-limitations+)))
      (axv:ax-map-assoc-kw basis "decision/id" (axv:make-ax-str (axc:digest basis))))))

(defun status-harness (raw-harness)
  (let* ((dec (evaluate-harness raw-harness)))
    (axv:ax-map-of
     "report" (axv:kw "status")
     "schema/version" (axv:make-ax-int +schema-version-2+)
     "project/id" (axv:ax-map-get-kw dec "project/id")
     "mode" (axv:ax-map-get-kw dec "mode")
     "verdict" (axv:ax-map-get-kw dec "verdict")
     "decision/id" (axv:ax-map-get-kw dec "decision/id")
     "tasks" (axv:ax-map-get-kw dec "tasks")
     "obligations" (axv:ax-map-get-kw dec "obligations")
     "invariants" (axv:ax-map-get-kw dec "invariants")
     "missing-observations" (axv:ax-map-get-kw dec "missing-observations")
     "limitations" +report-limitations+)))

(defun next-harness (raw-harness)
  (multiple-value-bind (harness kb ob-results inv-results task-evals missing-obs quarantined spec-by-id)
      (run-harness-analysis raw-harness)
    (declare (ignore kb ob-results inv-results quarantined spec-by-id))
    (let ((eval-by-id (make-hash-table :test #'equal))
          (eligible nil)
          (waiting nil))
      (dolist (te task-evals)
        (setf (gethash (axv:ax-str-val (axv:ax-map-get-kw te "task/id")) eval-by-id) te))
      (dolist (tk (coll-items (axv:ax-map-get-kw harness "tasks")))
        (let* ((tid (axv:ax-str-val (axv:ax-map-get-kw tk "id")))
               (deps (coll-items (axv:ax-map-get-kw tk "depends-on")))
               (unmet (loop for d in deps
                            for de = (gethash (axv:ax-str-val d) eval-by-id)
                            unless (and de (axv:kw-is (axv:ax-map-get-kw de "result") nil "allow"))
                              collect d))
               (own (gethash tid eval-by-id))
               (entry (axv:ax-map-of
                       "task" (axv:make-ax-str tid)
                       "eligible?" (axv:ax-bool-of (null unmet))
                       "result" (axv:ax-map-get-kw own "result")
                       "unmet-dependencies" (axv:seq->ax-vec unmet)
                       "missing-observations" (axv:seq->ax-vec missing-obs))))
          (if (null unmet)
              (push entry eligible)
              (push entry waiting))))
      (axv:ax-map-of
       "report" (axv:kw "next")
       "schema/version" (axv:make-ax-int +schema-version-2+)
       "project/id" (axv:ax-map-get-kw harness "project/id")
       "mode" (axv:kw "offline-meta-harness")
       "eligible" (axv:seq->ax-vec (nreverse eligible))
       "waiting" (axv:seq->ax-vec (nreverse waiting))
       "limitations" +report-limitations+))))

(defun explain-harness (raw-harness &optional expected-decision-id)
  (let* ((dec (evaluate-harness raw-harness))
         (actual (axv:ax-str-val (axv:ax-map-get-kw dec "decision/id"))))
    (if (and expected-decision-id
             (not (axv:ax-nil-p expected-decision-id))
             (not (string= expected-decision-id actual)))
        (axv:ax-map-of
         "explained?" axv:+false+
         "reason" (axv:kw "decision-id-mismatch")
         "expected/decision-id" (axv:make-ax-str expected-decision-id)
         "actual/decision-id" (axv:make-ax-str actual))
        (axv:ax-map-of
         "explained?" axv:+true+
         "schema/version" (axv:make-ax-int +schema-version-2+)
         "decision/id" (axv:make-ax-str actual)
         "verdict" (axv:ax-map-get-kw dec "verdict")
         "result" (axv:ax-map-get-kw dec "result")
         "obligations" (axv:ax-map-get-kw dec "obligations")
         "invariants" (axv:ax-map-get-kw dec "invariants")
         "counterexamples" (axv:ax-map-get-kw dec "counterexamples")
         "missing-observations" (axv:ax-map-get-kw dec "missing-observations")
         "quarantined-claims" (axv:ax-map-get-kw dec "quarantined-claims")
         "limitations" +report-limitations+))))

(defun query-harness (raw-harness goal-form)
  (multiple-value-bind (harness kb ob-results inv-results task-evals missing-obs quarantined spec-by-id)
      (run-harness-analysis raw-harness)
    (declare (ignore harness ob-results inv-results task-evals missing-obs quarantined spec-by-id))
    (axlog:query-goal kb goal-form)))

(defun lower-harness-to-v1 (data)
  (axv:check-strict-data! data)
  (cond
    ((not (axv:ax-map-p data))
     (axv:invalid! "Expected map scenario or meta-harness" nil))
    ((let ((sv (axv:ax-map-get-kw data "schema/version")))
       (and (axv:ax-int-p sv) (= 1 (axv:ax-int-val sv))))
     (axk1:validate-scenario! data)
     data)
    ((is-v2-harness-p data)
     (let* ((h (validate-harness! data))
            (contract (axv:ax-map-of
                       "schema/version" (axv:make-ax-int 1)
                       "project/id" (axv:ax-map-get-kw h "project/id")
                       "specs" (or (axv:ax-map-get-kw h "specs") (axv:ax-vec-of))
                       "tasks" (axv:seq->ax-vec
                                (loop for tk in (coll-items (axv:ax-map-get-kw h "tasks"))
                                      collect (axv:ax-map-of
                                               "id" (axv:ax-map-get-kw tk "id")
                                               "spec" (or (axv:ax-map-get-kw tk "spec")
                                                          (axv:make-ax-str "spec-1"))
                                               "depends-on" (axv:seq->ax-set (coll-items (axv:ax-map-get-kw tk "depends-on")))
                                               "scope" (axv:seq->ax-set (coll-items (axv:ax-map-get-kw tk "scope")))
                                               "obligations" (axv:seq->ax-set (coll-items (axv:ax-map-get-kw tk "obligations"))))))
                       "obligations" (axv:seq->ax-vec
                                      (loop for ob in (coll-items (axv:ax-map-get-kw h "obligations"))
                                            collect (axv:ax-map-of
                                                     "id" (axv:ax-map-get-kw ob "id")
                                                     "kind" (axv:ax-map-get-kw ob "kind")
                                                     "suite" (or (axv:ax-map-get-kw ob "suite")
                                                                 (axv:make-ax-str "default"))
                                                     "profile" (or (axv:ax-map-get-kw ob "profile")
                                                                   (axv:make-ax-str "default")))))))
            (policy (or (axv:ax-map-get-kw h "policy")
                        (axv:invalid! "Cannot lower v2 harness without :policy to v1 scenario" nil)))
            (cand (or (axv:ax-map-get-kw h "candidate")
                      (axv:invalid! "Cannot lower v2 harness without :candidate to v1 scenario" nil)))
            (c-dig (axc:digest contract))
            (p-dig (axc:digest policy))
            (r-dig (axv:ax-str-val (axv:ax-map-get-kw policy "recipe-digest")))
            (cand2 (axv:ax-map-merge
                    cand
                    (axv:ax-map-of
                     "contract-digest" (axv:make-ax-str c-dig)
                     "policy-digest" (axv:make-ax-str p-dig)
                     "recipe-digest" (axv:make-ax-str r-dig))))
            (scen (axv:ax-map-of
                   "schema/version" (axv:make-ax-int 1)
                   "contract" contract
                   "policy" policy
                   "candidate" cand2
                   "events" (or (axv:ax-map-get-kw h "events") (axv:ax-vec-of))
                   "changes" (or (axv:ax-map-get-kw h "changes")
                                 (axv:ax-map-of "complete?" axv:+true+ "files" (axv:ax-vec-of)))
                   "task" (or (axv:ax-map-get-kw h "task")
                              (let ((tks (coll-items (axv:ax-map-get-kw h "tasks"))))
                                (if tks (axv:ax-map-get-kw (first tks) "id")
                                    (axv:invalid! "Cannot lower harness with zero tasks" nil))))
                   "now" (or (axv:ax-map-get-kw h "now") (axv:make-ax-int 0)))))
       (axk1:validate-scenario! scen)
       scen))
    (t (axv:invalid! "Unsupported scenario or harness schema version" nil))))

(defun scaffold-template (project-id &optional (template "distributed-systems"))
  (unless (axv:id-str-p project-id)
    (axv:invalid! "Invalid project-id for scaffold" (axv:ax-map-of "project/id" (axv:make-ax-str project-id))))
  (cond
    ((string= template "distributed-systems")
     (format nil
";;; Axiom Meta-Harness Starter: ~A (distributed-systems template)
(defharness ~S
  :specs [(defspec \"spec-consensus\" \"r1\" :verified)]
  :required-observations #{:sim/cluster-trace :nemesis/fault-log}
  :obligations
  (into [(defobligation \"ob-no-split-brain\" :trace-invariant
           :invariant :no-split-brain)
         (defobligation \"ob-sim-baseline\" :simulation
           :suite \"cluster-sim\"
           :profile \"deterministic\"
           :min-seeds 100)]
        (deffault-matrix \"fm-partition\"
          {:faults [:partition :clock-skew]
           :topologies [:three-node :five-node]
           :durations [30]
           :suite \"nemesis-campaign\"
           :profile \"linearizability\"}))
  :rules
  [(defrule same-epoch-conflict [:two-leaders ?epoch] :-
     [:elected ?epoch ?node-a]
     [:elected ?epoch ?node-b]
     [:not= ?node-a ?node-b])]
  :invariants
  [(definvariant no-split-brain
     [:forall [?epoch :election-epoch]
       (not [:two-leaders ?epoch])]
     :severity :deny)]
  :tasks
  [(deftask \"t-core\"
     :spec \"spec-consensus\"
     :scope #{\"src/\"}
     :obligations #{\"ob-no-split-brain\" \"ob-sim-baseline\"
                    \"fm-partition-0\" \"fm-partition-1\"
                    \"fm-partition-2\" \"fm-partition-3\"})]
  :events [])
" project-id project-id))
    ((string= template "default")
     (format nil
";;; Axiom Meta-Harness Starter: ~A (default template)
(defharness ~S
  :specs [(defspec \"spec-1\" \"r1\" :verified)]
  :required-observations #{:ci/test-run}
  :obligations
  [(defobligation \"ob-unit\" :test-suite
     :suite \"unit-suite\"
     :profile \"default\")]
  :tasks
  [(deftask \"t-1\"
     :spec \"spec-1\"
     :scope #{\"src/\"}
     :obligations #{\"ob-unit\"})]
  :events [])
" project-id project-id))
    ((string= template "state-machine")
     (format nil
";;; Axiom Meta-Harness Starter: ~A (state-machine template)
(defharness ~S
  :specs [(defspec \"spec-state-machine\" \"r1\" :verified)]
  :required-observations #{:sm/transition-trace :sm/fault-log}
  :obligations
  (into [(defobligation \"ob-valid-transitions\" :trace-invariant
           :invariant :valid-transitions-only)
         (defobligation \"ob-sm-sim\" :simulation
           :suite \"sm-sim\"
           :profile \"deterministic\"
           :min-seeds 100)]
        (deffault-matrix \"fm-delivery\"
          {:faults [:timeout :duplicate-delivery]
           :topologies [:single-node]
           :durations [30]
           :suite \"sm-faults\"
           :profile \"resilience\"}))
  :rules
  [(defrule bad-transition [:illegal-transition ?tx ?from ?to] :-
     [:transition ?tx ?from ?to]
     [:forbidden-transition ?from ?to])]
  :invariants
  [(definvariant valid-transitions-only
     [:forall [?tx :transition-id]
       (not [:illegal-transition ?tx ?_ ?_])]
     :severity :deny)]
  :tasks
  [(deftask \"t-state-machine\"
     :spec \"spec-state-machine\"
     :scope #{\"src/\"}
     :obligations #{\"ob-valid-transitions\" \"ob-sm-sim\"
                    \"fm-delivery-0\" \"fm-delivery-1\"})]
  :events [])
" project-id project-id))
    ((string= template "api-authz")
     (format nil
";;; Axiom Meta-Harness Starter: ~A (api-authz template)
(defharness ~S
  :specs [(defspec \"spec-authz\" \"r1\" :verified)]
  :required-observations #{:authz/access-trace}
  :obligations
  [(defobligation \"ob-tenant-isolation\" :trace-invariant
     :invariant :strict-tenant-isolation)
   (defobligation \"ob-authz-prop\" :property
     :suite \"authz-prop\"
     :profile \"randomized\"
     :min-seeds 100)]
  :rules
  [(defrule cross-tenant [:tenant-leak ?req ?actor-tenant ?resource-tenant] :-
     [:access-granted ?req ?actor-tenant ?resource-tenant]
     [:not= ?actor-tenant ?resource-tenant])]
  :invariants
  [(definvariant strict-tenant-isolation
     [:forall [?req :access-request]
       (not [:tenant-leak ?req ?_ ?_])]
     :severity :deny)]
  :tasks
  [(deftask \"t-authz\"
     :spec \"spec-authz\"
     :scope #{\"src/\"}
     :obligations #{\"ob-tenant-isolation\" \"ob-authz-prop\"})]
  :events [])
" project-id project-id))
    ((string= template "db-migration")
     (format nil
";;; Axiom Meta-Harness Starter: ~A (db-migration template)
(defharness ~S
  :specs [(defspec \"spec-db-migration\" \"r1\" :verified)]
  :required-observations #{:db/migration-trace}
  :obligations
  [(defobligation \"ob-no-unguarded-ddl\" :trace-invariant
     :invariant :no-unguarded-ddl)
   (defobligation \"ob-rollback-rehearsal\" :horn-goal
     :goal [:rollback-verified \"mig-1\"])
   (defobligation \"ob-migration-tests\" :test-suite
     :suite \"migration-suite\"
     :profile \"default\")]
  :rules
  [(defrule unguarded-ddl [:unsafe-ddl ?step ?op] :-
     [:ddl-op ?step ?op :destructive]
     (not [:ddl-approved ?step]))
   (defrule rollback-rehearsed [:rollback-verified ?mig] :-
     [:db/migration-trace ?mig]
     [:migration-rehearsed ?mig :up-down-ok])]
  :invariants
  [(definvariant no-unguarded-ddl
     [:forall [?step :migration-step]
       (not [:unsafe-ddl ?step ?_])]
     :severity :deny)]
  :tasks
  [(deftask \"t-migration\"
     :spec \"spec-db-migration\"
     :scope #{\"src/\" \"migrations/\"}
     :obligations #{\"ob-no-unguarded-ddl\" \"ob-rollback-rehearsal\"
                    \"ob-migration-tests\"})]
  :events [])
" project-id project-id))
    (t (axv:invalid! "Unknown scaffold template"
                     (axv:ax-map-of "template" (axv:make-ax-str template))))))

(defun catalog-entries->ax-vec (entries key-field doc-field &optional sig-field)
  (axv:seq->ax-vec
   (mapcar (lambda (e)
             (if sig-field
                 (axv:ax-map-of
                  key-field (axv:make-ax-str (first e))
                  sig-field (axv:make-ax-str (second e))
                  doc-field (axv:make-ax-str (third e)))
                 (axv:ax-map-of
                  key-field (axv:kw (first e))
                  doc-field (axv:make-ax-str (second e)))))
           entries)))

(defun schemas->ax-vec ()
  (axv:seq->ax-vec
   (mapcar (lambda (entry)
             (destructuring-bind (ctx req opt) entry
               (axv:ax-map-of
                "context" (axv:make-ax-str ctx)
                "required" (axv:seq->ax-vec (mapcar #'axv:kw req))
                "optional" (axv:seq->ax-vec (mapcar #'axv:kw opt)))))
           axv:*schema-catalog*)))

(defun lang-spec-value ()
  (axv:ax-map-of
   "language" (axv:make-ax-str "axiom-axl")
   "runtime" (axv:make-ax-str "common-lisp-sbcl")
   "schema/version" (axv:make-ax-int +schema-version-2+)
   "limits" (axv:ax-map-of
             "max-bytes" (axv:make-ax-int axv:+max-bytes+)
             "max-depth" (axv:make-ax-int axv:+max-depth+)
             "max-nodes" (axv:make-ax-int axv:+max-nodes+)
             "max-steps" (axv:make-ax-int axl:+max-steps+)
             "max-macro-depth" (axv:make-ax-int axl:+max-macro-depth+)
             "max-call-depth" (axv:make-ax-int axl:+max-call-depth+)
             "max-eval-depth" (axv:make-ax-int axl:+max-eval-depth+))
   "special-forms" (catalog-entries->ax-vec (axl:special-forms-catalog) "name" "doc" "signature")
   "builtins" (catalog-entries->ax-vec (axl:builtins-catalog) "name" "doc" "signature")
   "dsl-macros" (catalog-entries->ax-vec (axl:dsl-macros-catalog) "name" "doc" "signature")
   "obligation-kinds" (catalog-entries->ax-vec (obligation-kinds-catalog) "kind" "doc")
   "truth-values" (catalog-entries->ax-vec (truth-values-catalog) "truth" "doc")
   "scaffold-templates" (catalog-entries->ax-vec (scaffold-templates-catalog) "template" "doc")
   "schemas" (schemas->ax-vec)))

;;; ------------------------------------------------------------------
;;; Spec 0009 Coding-Agent Stop-Gate Projection

(defun take-at-most (lst n)
  (loop for item in lst
        for i from 0 below n
        collect item))

(defun sanitize-untrusted-value (val redact-pred counter-box)
  (cond
    ((null val) nil)
    ((axv:ax-str-p val)
     (if (and redact-pred (funcall redact-pred (axv:ax-str-val val)))
         (progn
           (incf (car counter-box))
           (axv:make-ax-str "[redacted:prompt-escape]"))
         val))
    ((axv:ax-vec-p val)
     (axv:seq->ax-vec
      (loop for item across (axv:ax-vec-items val)
            collect (sanitize-untrusted-value item redact-pred counter-box))))
    ((axv:ax-list-p val)
     (axv:seq->ax-list
      (loop for item across (axv:ax-list-items val)
            collect (sanitize-untrusted-value item redact-pred counter-box))))
    ((axv:ax-set-p val)
     (axv:seq->ax-set
      (loop for item across (axv:ax-set-items val)
            collect (sanitize-untrusted-value item redact-pred counter-box))))
    ((axv:ax-map-p val)
     (axv:pairs->ax-map
      (loop for (k . v) across (axv:ax-map-entries val)
            collect (cons (sanitize-untrusted-value k redact-pred counter-box)
                          (sanitize-untrusted-value v redact-pred counter-box)))))
    (t val)))

(defun verdict->exit-code (verdict-kw)
  (cond
    ((axv:kw-is verdict-kw nil "allow") 0)
    ((axv:kw-is verdict-kw nil "deny") 2)
    (t 3)))

(defun extract-eligible-next-tasks (next-rep max-items)
  (let* ((elig (axv:ax-map-get-kw next-rep "eligible"))
         (ids (when (axv:ax-vec-p elig)
                (loop for entry across (axv:ax-vec-items elig)
                      for res = (and (axv:ax-map-p entry) (axv:ax-map-get-kw entry "result"))
                      for tid = (and (axv:ax-map-p entry) (axv:ax-map-get-kw entry "task"))
                      when (and (axv:ax-str-p tid)
                                (not (axv:kw-is res nil "allow")))
                        collect tid))))
    (axv:seq->ax-vec (take-at-most ids max-items))))

(defun partition-violated-first (items truth-key)
  (let ((violated nil)
        (others nil))
    (dolist (it items)
      (if (axv:kw-is (axv:ax-map-get-kw it truth-key) nil "violated")
          (push it violated)
          (push it others)))
    (nconc (nreverse violated) (nreverse others))))

(defun build-claude-stop-reason (exit-code verdict-kw dec-id-str n-blocking n-counterexamples n-missing)
  (if (zerop exit-code)
      (format nil "Axiom gate allowed (decision/id=~A)" dec-id-str)
      (let ((vstr (or (kw-name-str verdict-kw) "defer")))
        (if (plusp n-missing)
            (format nil
                    "Axiom gate ~A (exit ~D): ~D blocking obligation(s), ~D counterexample(s), ~D missing observation(s); supply missing observations or run `axiom query` to inspect proofs."
                    vstr exit-code n-blocking n-counterexamples n-missing)
            (format nil
                    "Axiom gate ~A (exit ~D): ~D blocking obligation(s), ~D counterexample(s), ~D missing observation(s); run `axiom query` to inspect derivation proofs."
                    vstr exit-code n-blocking n-counterexamples n-missing)))))

(defun project-agent-gate (scenario-or-harness &key (protocol :generic) (max-items 20) redact-pred)
  (unless (member protocol '(:generic :claude-stop-hook) :test #'eq)
    (axv:invalid! "Unsupported agent-gate protocol"
                  (axv:ax-map-of "protocol"
                                 (axv:make-ax-str (if (symbolp protocol)
                                                      (string-downcase (symbol-name protocol))
                                                      (format nil "~A" protocol))))))
  (unless (and (integerp max-items) (plusp max-items))
    (axv:invalid! "Invalid max-items for agent-gate" nil))
  (let ((counter-box (list 0)))
    (multiple-value-bind (verdict-kw decision-id all-blocking all-counterexamples
                          missing-obs-vec next-tasks-vec q-claim-count limitations)
        (if (is-v2-harness-p scenario-or-harness)
            (let* ((dec (evaluate-harness scenario-or-harness))
                   (nxt (next-harness scenario-or-harness))
                   (verdict (axv:ax-map-get-kw dec "verdict"))
                   (dec-id (axv:ax-map-get-kw dec "decision/id"))
                   (obs-vec (axv:ax-map-get-kw dec "obligations"))
                   (raw-blocking
                     (when (axv:ax-vec-p obs-vec)
                       (loop for ob across (axv:ax-vec-items obs-vec)
                             for tr = (axv:ax-map-get-kw ob "obligation/truth")
                             unless (axv:kw-is tr nil "satisfied")
                               collect (sanitize-untrusted-value
                                        (axv:ax-map-of
                                         "id" (or (axv:ax-map-get-kw ob "obligation/id") axv:+nil+)
                                         "kind" (or (axv:ax-map-get-kw ob "obligation/kind") axv:+nil+)
                                         "truth" (or tr axv:+nil+)
                                         "reason" (or (axv:ax-map-get-kw ob "obligation/reason") axv:+nil+))
                                        redact-pred counter-box))))
                   (blocking (partition-violated-first raw-blocking "truth"))
                   (inv-ctrs-vec (axv:ax-map-get-kw dec "counterexamples"))
                   (inv-ctrs
                     (when (axv:ax-vec-p inv-ctrs-vec)
                       (loop for ce across (axv:ax-vec-items inv-ctrs-vec)
                             collect (sanitize-untrusted-value ce redact-pred counter-box))))
                   (ob-ctrs
                     (when (axv:ax-vec-p obs-vec)
                       (loop for ob across (axv:ax-vec-items obs-vec)
                             for ob-id = (or (axv:ax-map-get-kw ob "obligation/id") axv:+nil+)
                             for ctrs = (axv:ax-map-get-kw ob "obligation/counterexamples")
                             when (axv:ax-vec-p ctrs)
                               append (loop for ce across (axv:ax-vec-items ctrs)
                                            collect (sanitize-untrusted-value
                                                     (axv:ax-map-of "source" ob-id
                                                                    "detail" ce)
                                                     redact-pred counter-box)))))
                   (all-ctrs (append inv-ctrs ob-ctrs))
                   (miss-obs (or (axv:ax-map-get-kw dec "missing-observations") (axv:ax-vec-of)))
                   (next-tks (extract-eligible-next-tasks nxt max-items))
                   (q-claims (or (axv:ax-map-get-kw dec "quarantined-claims") (axv:ax-vec-of)))
                   (lims (or (axv:ax-map-get-kw dec "limitations") +report-limitations+)))
              ;; Sanitize quarantined claims for counting only; never forward raw claim text.
              (sanitize-untrusted-value q-claims redact-pred counter-box)
              (values verdict dec-id blocking all-ctrs miss-obs next-tks
                      (axv:ax-count q-claims) lims))
            (let* ((dec (axk1:evaluate scenario-or-harness))
                   (nxt (axk1:next-report scenario-or-harness))
                   (verdict (axv:ax-map-get-kw dec "result"))
                   (dec-id (axv:ax-map-get-kw dec "decision/id"))
                   (rules-vec (axv:ax-map-get-kw dec "rules"))
                   (raw-blocking
                     (when (axv:ax-vec-p rules-vec)
                       (loop for r across (axv:ax-vec-items rules-vec)
                             for st = (axv:ax-map-get-kw r "status")
                             unless (axv:kw-is st nil "satisfied")
                               collect (sanitize-untrusted-value
                                        (axv:ax-map-of
                                         "rule" (or (axv:ax-map-get-kw r "rule") axv:+nil+)
                                         "subject" (or (axv:ax-map-get-kw r "subject") axv:+nil+)
                                         "status" (or st axv:+nil+)
                                         "reason" (or (axv:ax-map-get-kw r "reason") axv:+nil+))
                                        redact-pred counter-box))))
                   (blocking (partition-violated-first raw-blocking "status"))
                   (events-vec (axv:ax-map-get-kw scenario-or-harness "events"))
                   (v1-claims
                     (when (axv:ax-vec-p events-vec)
                       (loop for ev across (axv:ax-vec-items events-vec)
                             when (and (axv:ax-map-p ev)
                                       (axv:kw-is (axv:ax-map-get-kw ev "type") nil "claim"))
                               collect ev)))
                   (next-tks (extract-eligible-next-tasks nxt max-items))
                   (lims (or (axv:ax-map-get-kw dec "limitations") +report-limitations+)))
              ;; Sanitize v1 claims for counting only; never forward raw claim text.
              (sanitize-untrusted-value (axv:seq->ax-vec v1-claims) redact-pred counter-box)
              (values verdict dec-id blocking nil (axv:ax-vec-of) next-tks
                      (length v1-claims) lims)))
      (let* ((exit-code (verdict->exit-code verdict-kw))
             (bounded-blocking (axv:seq->ax-vec (take-at-most all-blocking max-items)))
             (bounded-ctrs (axv:seq->ax-vec (take-at-most all-counterexamples max-items)))
             (generic-map
               (axv:ax-map-of
                "protocol" (axv:kw (if (eq protocol :claude-stop-hook) "claude-stop-hook" "generic"))
                "verdict" verdict-kw
                "exit-code" (axv:make-ax-int exit-code)
                "decision/id" decision-id
                "blocking-obligations" bounded-blocking
                "counterexamples" bounded-ctrs
                "missing-observations" missing-obs-vec
                "next-tasks" next-tasks-vec
                "quarantined-claims" (axv:make-ax-int q-claim-count)
                "redacted-strings" (axv:make-ax-int (car counter-box))
                "limitations" limitations)))
        (if (eq protocol :generic)
            (values exit-code generic-map)
            (let* ((dec-id-str (if (axv:ax-str-p decision-id) (axv:ax-str-val decision-id) ""))
                   (reason-str (build-claude-stop-reason
                                exit-code verdict-kw dec-id-str
                                (length all-blocking)
                                (length all-counterexamples)
                                (axv:ax-count missing-obs-vec))))
              (values exit-code
                      (axv:ax-map-of
                       "decision" (axv:make-ax-str (if (zerop exit-code) "approve" "block"))
                       "reason" (axv:make-ax-str reason-str)
                       "axiom" generic-map))))))))
