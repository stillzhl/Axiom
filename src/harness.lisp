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
    ("model-check" "Bounded state-space exploration checking safety/liveness properties.")
    ("contract-review" "Match a controller-supplied reviewer and canonical contract digest.")
    ("finite-refinement" "Compare every reachable concrete step to its projected model transition.")
    ("history-suite" "Check observed histories and the exact symptoms of named fault controls.")
    ("finite-system" "Check a complete finite transition table, initial state and connected required or forbidden traces. Optional :binding :bound requires [contractDigest, subjectDigest, initial, transitions]; standalone default :legacy replays [initial, transitions].")
    ("fault-injection" "Digest-bound declarative failure injection campaign verifying baseline health, negative-control fault detection, and fault tolerance/recovery.")
    ("relation-table" "Finite Cartesian relation-table completeness and row-invariant check.")
    ("formal-proof" "Bounded SMT-LIB2 formal proof, witness, or mutant suite evaluated live or against digest-bound evidence.")))

(defparameter +valid-obligation-kinds+
  '("test-suite" "simulation" "property" "fault-matrix"
    "trace-invariant" "horn-goal" "model-check" "relation-table" "finite-system" "contract-review" "history-suite" "finite-refinement" "fault-injection" "formal-proof"))

(defun truth-values-catalog ()
  '(("satisfied" "Kleene K3 true: positively established by fresh pinned evidence or ground facts.")
    ("unknown" "Kleene K3 unknown: missing observations, stale/untrusted evidence, or incomplete domain.")
    ("violated" "Kleene K3 false: counterexample found, invariant falsified, or scope boundary violated.")))

(defun scaffold-templates-catalog ()
  '(("distributed-systems" "Consensus and cluster invariants with deterministic simulation and partition fault matrix.")
    ("default" "Minimal single-task unit-test meta-harness starter.")
    ("state-machine" "Lifecycle transition invariants, single-flight guards, simulation, and delivery fault matrix.")
    ("api-authz" "Multi-tenant authorization isolation invariants and property-testing obligations.")
    ("db-migration" "Schema migration safety rules, destructive-DDL guard, and rollback rehearsal Horn goal.")
    ("system-completeness" "Specify all state/input outcomes and named journeys before supplying a candidate finite model.")
    ("project-dsl" "Define project operations once, prove their bounds and check observed transitions.")))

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
  (let ((keys '("schema/version" "project/id" "specs" "tasks" "obligations"
                "rules" "invariants" "gates" "required-observations")))
    (when (axv:ax-map-contains-kw? harness "exclusions")
      (setf keys (append keys '("exclusions"))))
    (when (axv:ax-map-contains-kw? harness "architecture")
      (setf keys (append keys '("architecture"))))
    (axv:ax-map-select-keys harness keys)))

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
                         ;; Bind only explicit placeholders. Missing fields must
                         ;; stay absent rather than introducing a host NIL.
                         (flet ((resolve (name digest)
                                  (when (and digest (auto-kw-p (axv:ax-map-get-kw m name)))
                                    (setf m (axv:ax-map-assoc-kw m name (axv:make-ax-str digest))))))
                           (resolve "contract-digest" c-dig)
                           (resolve "policy-digest" p-dig)
                           (resolve "recipe-digest" r-dig))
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

(defun check-unique-ids! (items key-name context &key allow-keywords)
  (let ((seen nil))
    (dolist (item items seen)
      (axv:ensure! (axv:ax-map-p item) "Expected a map"
                   (axv:ax-map-of "context" (axv:make-ax-str context)))
      (let* ((raw-id (axv:ax-map-get-kw item key-name))
             (id-str (cond
                       ((axv:id-val-p raw-id) (axv:ax-str-val raw-id))
                       ((and allow-keywords (axv:ax-kw-p raw-id)) (axv:kw-full-name raw-id))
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
    "policy" "candidate" "changes" "task" "now" "facts" "blob-bindings" "exclusions" "architecture"))

(axv:defschema finite-obligation-shape! "finite-system obligation"
    ("id" "kind" "system" "observation-kind") ("binding"))

(axv:defschema review-obligation-shape! "contract-review obligation"
    ("id" "kind" "reviewer" "observation-kind"))
(axv:defschema history-obligation-shape! "history-suite obligation"
    ("id" "kind" "model" "campaign" "observation-kind"))

(axv:defschema refinement-obligation-shape! "finite-refinement obligation"
    ("id" "kind" "model" "concrete" "observation-kind"))

(axv:defschema fault-injection-obligation-shape! "fault-injection obligation"
    ("id" "kind" "model" "campaign" "observation-kind"))

(defun check-refinement-links! (ob tasks specs obligations)
  ;; Raw harnesses must preserve the same review prerequisite and the
  ;; same abstract model as the convenience constructor.
  (flet ((field (obj key) (axv:ax-map-get-kw obj key)))
    (let ((id (field ob "id")) (model (field ob "model")) (used nil))
      (labels ((lookup (ref objects)
                 (find ref objects :key (lambda (entry) (field entry "id")) :test #'axv:ax-equal))
               (requires (task ref)
                 (member ref (coll-items (field task "obligations")) :test #'axv:ax-equal))
               (prior-review (task ref)
                 (loop for dep in (coll-items (field task "depends-on"))
                       for prior = (lookup dep tasks)
                       thereis (and (axv:ax-equal (field prior "spec") (field task "spec"))
                                    (requires prior ref)))))
        (dolist (task tasks)
          (when (requires task id)
            (setf used t)
            (let* ((spec (lookup (field task "spec") specs))
                   (refs (coll-items (field task "obligations")))
                   (obs (mapcar (lambda (ref) (lookup ref obligations)) refs))
                   (reviews (remove-if-not (lambda (entry)
                                             (axv:kw-is (field entry "kind") nil "contract-review"))
                                           obs)))
              (axv:ensure!
               (and (axv:kw-is (field spec "state") nil "review-required")
                    (requires task model)
                    (some (lambda (entry)
                            (and (axv:kw-is (field entry "kind") nil "history-suite")
                                 (axv:ax-equal (field entry "model") model))) obs)
                    reviews
                    (every (lambda (review) (prior-review task (field review "id"))) reviews))
               "Refinement requires a prior review and a history suite on the same model" nil))))
        (axv:ensure! used "Refinement requires a reviewed task" nil)))))

(defun referenced-finite-system-ids (harness)
  "Collect string :model IDs referenced by :history-suite, :finite-refinement, or :fault-injection obligations."
  (let ((ids (make-hash-table :test #'equal)))
    (dolist (ob (coll-items (axv:ax-map-get-kw harness "obligations")) ids)
      (when (axv:ax-map-p ob)
        (let ((kind (axv:ax-map-get-kw ob "kind")))
          (when (or (axv:kw-is kind nil "history-suite")
                    (axv:kw-is kind nil "finite-refinement")
                    (axv:kw-is kind nil "fault-injection"))
            (let ((ref (axv:ax-map-get-kw ob "model")))
              (when (axv:ax-str-p ref)
                (setf (gethash (axv:ax-str-val ref) ids) t)))))))))

(defun finite-system-binding! (ob referenced-ids)
  "Validate optional :binding (:bound | :legacy) and return effective binding keyword."
  (let* ((id (axv:ax-map-get-kw ob "id"))
         (referenced-p (and (axv:ax-str-p id)
                            (not (null (gethash (axv:ax-str-val id) referenced-ids)))))
         (has-binding (axv:ax-map-contains-kw? ob "binding"))
         (binding (when has-binding (axv:ax-map-get-kw ob "binding"))))
    (when has-binding
      (axv:ensure! (or (axv:kw-is binding nil "bound")
                       (axv:kw-is binding nil "legacy"))
                   "Expected :binding to be :bound or :legacy"
                   (axv:ax-map-of "binding" (or binding axv:+nil+))))
    (when (and referenced-p has-binding (axv:kw-is binding nil "legacy"))
      (axv:invalid! "Referenced finite-system obligation cannot use :binding :legacy"
                    (axv:ax-map-of "reason" (axv:kw "legacy-binding-forbidden")
                                   "obligation" id)))
    (if (or referenced-p (and has-binding (axv:kw-is binding nil "bound")))
        :bound
        :legacy)))

(defun bound-finite-system-p (ob referenced-ids)
  (eq (finite-system-binding! ob referenced-ids) :bound))

(defun referenced-system (ob harness)
  (let* ((ref (axv:ax-map-get-kw ob "model"))
         (model (find ref (coll-items (axv:ax-map-get-kw harness "obligations"))
                      :key (lambda (entry) (axv:ax-map-get-kw entry "id"))
                      :test #'axv:ax-equal)))
    (axv:ensure! (and (axv:id-val-p ref)
                      (axv:kw-is (axv:ax-map-get-kw model "kind") nil "finite-system"))
                 "Expected a reference to a finite-system obligation" nil)
    (values (axv:ax-map-get-kw model "system") (axv:ax-map-get-kw model "observation-kind"))))

(axv:defschema receipt-event-shape! "receipt event" ("type" "payload") ("id"))
(axv:defschema receipt-payload-shape! "receipt payload" ("kind" "rows") ("complete?"))

(defun canonical-source-p (value)
  (and (axv:ax-kw-p value) (axv:ax-equal value (axv:kw (axv:kw-full-name value)))))

(defun observation-kinds (map)
  (loop for alias in '("kind" "domain" "observation/kind")
        for value = (axv:ax-map-get-kw map alias)
        when value collect value))

(defun validate-model-event! (event sources)
  ;; Legacy model events support aliases. Reviewed runs require one closed
  ;; receipt envelope so an inner value cannot mask another completion flag.
  (when (axv:kw-is (axv:ax-map-get-kw event "type") nil "observation-recorded")
    (let* ((payload (or (axv:ax-map-get-kw event "payload") event))
           (kinds (observation-kinds payload)))
      (when (and (not (eq event payload))
                 (some (lambda (k) (gethash (kw-name-str k) sources)) (observation-kinds event)))
        (axv:invalid! "A model observation cannot mix envelope and payload fields" nil))
      (when (some (lambda (k) (gethash (kw-name-str k) sources)) kinds)
        (axv:ensure! (and (= 1 (length kinds)) (canonical-source-p (first kinds)))
                     "A model observation needs one unambiguous keyword source" nil)
        (let ((name (axv:kw-full-name (first kinds))))
          (case (gethash name sources)
            (:receipt
             (receipt-event-shape! event)
             (receipt-payload-shape! payload)
             (setf (gethash name sources) :recorded))
            (:recorded (axv:invalid! "Duplicate receipt event" nil))))
        (when (axv:ax-map-contains-kw? payload "complete?")
          (axv:ensure! (axv:ax-bool-p (axv:ax-map-get-kw payload "complete?"))
                       "Model :complete? must be Boolean" nil))
        (when (axv:ax-map-contains-kw? payload "rows")
          (axv:ensure! (axv:ax-vec-p (axv:ax-map-get-kw payload "rows"))
                       "Model :rows must be a vector" nil))))))

(defconstant +max-blob-json-bytes+ 4194304)
(defconstant +max-blob-json-depth+ 64)

(defun check-blob-json-limits! (text)
  (let ((bytes (axc:utf8-encode text)))
    (when (> (length bytes) +max-blob-json-bytes+)
      (axv:invalid! "JSON input exceeds 4 MiB byte cap"
                    (axv:ax-map-of "limit" (axv:make-ax-int +max-blob-json-bytes+)
                                   "bytes" (axv:make-ax-int (length bytes))))))
  (let ((depth 0)
        (in-str nil)
        (escaped nil)
        (n (length text)))
    (loop for i from 0 below n
          for ch = (char text i)
          do (cond
               (in-str
                (cond
                  (escaped (setf escaped nil))
                  ((char= ch #\\) (setf escaped t))
                  ((char= ch #\") (setf in-str nil))))
               ((char= ch #\") (setf in-str t))
               ((or (char= ch #\{) (char= ch #\[))
                (incf depth)
                (when (> depth +max-blob-json-depth+)
                  (axv:invalid! "JSON nesting depth exceeds limit"
                                (axv:ax-map-of "limit" (axv:make-ax-int +max-blob-json-depth+)))))
               ((or (char= ch #\}) (char= ch #\]))
                (when (plusp depth) (decf depth))))))
  t)

(defun check-json-strict-values! (val)
  (let ((stack (list val)))
    (loop while stack
          for x = (pop stack)
          do (cond
               ((or (axv:ax-nil-p x) (axv:ax-bool-p x)) nil)
               ((axv:ax-int-p x)
                (unless (axv:int64-p (axv:ax-int-val x))
                  (axv:invalid! "JSON integer outside signed 64-bit range" nil)))
               ((axv:ax-str-p x)
                (axv:valid-text! (axv:ax-str-val x)))
               ((axv:ax-vec-p x)
                (loop for item across (axv:ax-vec-items x)
                      do (push item stack)))
               ((axv:ax-map-p x)
                (loop for (k . v) across (axv:ax-map-entries x)
                      do (push v stack)
                         (push k stack)))
               (t (axv:invalid! "JSON floats and non-strict values are unsupported" nil))))
    val))

(defun parse-blob-json! (text)
  (unless (stringp text)
    (axv:invalid! "Expected string JSON input" nil))
  (check-blob-json-limits! text)
  (let ((parsed (handler-case
                    (axc:json-parse text)
                  (axv:axiom-error (e)
                    (axv:invalid! (axv:axiom-error-message e)
                                  (axv:axiom-error-details e))))))
    (check-json-strict-values! parsed)))

(defun validate-blob-bindings! (harness)
  (axv:ensure! (axv:ax-map-p harness) "Expected harness map for :blob-bindings validation" nil)
  (unless (axv:ax-map-contains-kw? harness "blob-bindings")
    (return-from validate-blob-bindings! harness))
  (let ((bindings (axv:ax-map-get-kw harness "blob-bindings"))
        (static-event-ids (make-hash-table :test #'equal))
        (seen-blobs (make-hash-table :test #'equal))
        (seen-event-ids (make-hash-table :test #'equal))
        (subject-count 0))
    (axv:ensure! (axv:ax-vec-p bindings)
                 ":blob-bindings must be a vector of binding maps" nil)
    (let ((static-events (axv:ax-map-get-kw harness "events")))
      (when (axv:ax-vec-p static-events)
        (loop for ev across (axv:ax-vec-items static-events)
              when (axv:ax-map-p ev)
                do (let ((eid (axv:ax-map-get-kw ev "id")))
                     (when (axv:ax-str-p eid)
                       (setf (gethash (axv:ax-str-val eid) static-event-ids) t))))))
    (loop for entry across (axv:ax-vec-items bindings)
          do (axv:ensure! (axv:ax-map-p entry) "Each :blob-bindings entry must be a map" nil)
             (let ((blob (axv:ax-map-get-kw entry "blob"))
                   (mode (axv:ax-map-get-kw entry "mode")))
               (axv:ensure! (and (axv:ax-str-p blob)
                                 (axv:non-blank-str-p (axv:ax-str-val blob)))
                            "Blob-binding :blob must be a non-empty string" nil)
               (let ((bname (axv:ax-str-val blob)))
                 (when (gethash bname seen-blobs)
                   (axv:invalid! "Duplicate :blob name in :blob-bindings"
                                 (axv:ax-map-of "blob" blob)))
                 (setf (gethash bname seen-blobs) t))
               (axv:ensure! (axv:ax-kw-p mode)
                            "Blob-binding :mode must be a keyword" nil)
               (cond
                 ((axv:kw-is mode nil "subject-json")
                  (axv:shape! entry '("blob" "mode") "subject-json blob-binding")
                  (incf subject-count)
                  (axv:ensure! (<= subject-count 1)
                               "At most one :subject-json entry is allowed in :blob-bindings" nil)
                  (let ((cand (axv:ax-map-get-kw harness "candidate")))
                    (axv:ensure! (or (null cand) (axv:ax-nil-p cand))
                                 "Static :candidate must be nil or absent when :subject-json blob-binding is declared" nil)))
                 ((or (axv:kw-is mode nil "json-row")
                      (axv:kw-is mode nil "json-tuple-rows"))
                  (if (axv:kw-is mode nil "json-row")
                      (axv:shape! entry '("blob" "mode" "event-id" "observation-kind") "json-row blob-binding")
                      (axv:shape! entry '("blob" "mode" "event-id" "observation-kind" "fields") "json-tuple-rows blob-binding"))
                  (let ((eid (axv:ax-map-get-kw entry "event-id"))
                        (okind (axv:ax-map-get-kw entry "observation-kind")))
                    (axv:ensure! (and (axv:ax-str-p eid)
                                      (axv:non-blank-str-p (axv:ax-str-val eid)))
                                 "Blob-binding :event-id must be a non-empty string" nil)
                    (let ((eid-str (axv:ax-str-val eid)))
                      (when (gethash eid-str seen-event-ids)
                        (axv:invalid! "Duplicate :event-id in :blob-bindings"
                                      (axv:ax-map-of "event-id" eid)))
                      (when (gethash eid-str static-event-ids)
                        (axv:invalid! "Blob-binding :event-id collides with static :events ID"
                                      (axv:ax-map-of "event-id" eid)))
                      (setf (gethash eid-str seen-event-ids) t))
                    (axv:ensure! (canonical-source-p okind)
                                 "Blob-binding :observation-kind must be a canonical keyword" nil)
                    (when (axv:kw-is mode nil "json-tuple-rows")
                      (let ((fields (axv:ax-map-get-kw entry "fields"))
                            (seen-fields (make-hash-table :test #'equal)))
                        (axv:ensure! (and (axv:ax-vec-p fields)
                                          (plusp (axv:ax-count fields)))
                                     "json-tuple-rows :fields must be a non-empty vector of keywords" nil)
                        (loop for f across (axv:ax-vec-items fields)
                              do (axv:ensure! (canonical-source-p f)
                                              "json-tuple-rows :fields entries must be canonical keywords" nil)
                                 (let ((fname (axv:kw-full-name f)))
                                   (when (gethash fname seen-fields)
                                     (axv:invalid! "Duplicate keyword in json-tuple-rows :fields"
                                                   (axv:ax-map-of "field" f)))
                                   (setf (gethash fname seen-fields) t)))))))
                 (t
                  (axv:invalid! "Unsupported :mode in :blob-bindings"
                                (axv:ax-map-of "mode" mode))))))
    harness))

(defun normalize-blob-inputs! (inputs)
  (cond
    ((or (null inputs) (axv:ax-nil-p inputs))
     (axv:pairs->ax-map nil))
    ((axv:ax-map-p inputs)
     (loop for (k . v) across (axv:ax-map-entries inputs)
           do (unless (and (axv:ax-str-p k)
                           (axv:ax-map-p v)
                           (axv:ax-str-p (axv:ax-map-get-kw v "text")))
                (axv:invalid! "Blob inputs must map string names to {:text <string>} maps" nil)))
     inputs)
    (t (axv:invalid! "Blob inputs must be a map or nil" nil))))

(defun resolve-blob-bindings! (value inputs)
  (let* ((inputs-map (normalize-blob-inputs! inputs))
         (has-inputs-p (plusp (axv:ax-count inputs-map))))
    (unless (is-v2-harness-p value)
      (when has-inputs-p
        (axv:invalid! "Blob inputs are not permitted on non-v2 EDN data" nil))
      (return-from resolve-blob-bindings! value))
    (unless (axv:ax-map-contains-kw? value "blob-bindings")
      (when has-inputs-p
        (axv:invalid! "Blob inputs require declared :blob-bindings on v2 EDN harness" nil))
      (return-from resolve-blob-bindings! value))
    (validate-blob-bindings! value)
    (let* ((bindings (axv:ax-map-get-kw value "blob-bindings"))
           (binding-items (axv:ax-vec-items bindings))
           (declared (make-hash-table :test #'equal)))
      (when (and has-inputs-p (zerop (length binding-items)))
        (axv:invalid! "Blob inputs supplied to harness with empty :blob-bindings" nil))
      (loop for entry across binding-items
            do (setf (gethash (axv:ax-str-val (axv:ax-map-get-kw entry "blob")) declared) t))
      (loop for (k . nil) across (axv:ax-map-entries inputs-map)
            do (unless (gethash (axv:ax-str-val k) declared)
                 (axv:invalid! "Undeclared blob input"
                               (axv:ax-map-of "blob" k))))
      (let ((new-cand nil)
            (cand-set-p nil)
            (new-events nil))
        (loop for entry across binding-items
              for bname = (axv:ax-str-val (axv:ax-map-get-kw entry "blob"))
              for blob = (axv:ax-map-get-str inputs-map bname nil)
              when blob
                do (let* ((text (axv:ax-str-val (axv:ax-map-get-kw blob "text")))
                          (parsed (parse-blob-json! text))
                          (mode (axv:ax-map-get-kw entry "mode")))
                     (cond
                       ((axv:kw-is mode nil "subject-json")
                        (setf new-cand (axv:ax-map-of
                                        "contract-digest" (axv:kw "auto")
                                        "source-digest" parsed)
                              cand-set-p t))
                       ((axv:kw-is mode nil "json-row")
                        (push (axv:ax-map-of
                               "id" (axv:ax-map-get-kw entry "event-id")
                               "type" (axv:kw "observation-recorded")
                               "payload" (axv:ax-map-of
                                          "kind" (axv:ax-map-get-kw entry "observation-kind")
                                          "rows" (axv:ax-vec-of parsed)))
                              new-events))
                       ((axv:kw-is mode nil "json-tuple-rows")
                        (axv:ensure! (axv:ax-vec-p parsed)
                                     "Expected a JSON array of tuple rows for :json-tuple-rows"
                                     (axv:ax-map-of "blob" (axv:make-ax-str bname)))
                        (let* ((fields (axv:ax-vec-items (axv:ax-map-get-kw entry "fields")))
                               (arity (length fields))
                               (mapped-rows
                                 (loop for row across (axv:ax-vec-items parsed)
                                       do (axv:ensure! (and (axv:ax-vec-p row)
                                                            (= (axv:ax-count row) arity))
                                                       "Tuple row arity mismatch for :json-tuple-rows"
                                                       (axv:ax-map-of "blob" (axv:make-ax-str bname)
                                                                      "expected-arity" (axv:make-ax-int arity)))
                                       collect (let ((row-items (axv:ax-vec-items row)))
                                                 (axv:pairs->ax-map
                                                  (loop for i from 0 below arity
                                                        collect (cons (svref fields i)
                                                                      (svref row-items i))))))))
                          (push (axv:ax-map-of
                                 "id" (axv:ax-map-get-kw entry "event-id")
                                 "type" (axv:kw "observation-recorded")
                                 "payload" (axv:ax-map-of
                                            "kind" (axv:ax-map-get-kw entry "observation-kind")
                                            "rows" (axv:seq->ax-vec mapped-rows)))
                                new-events))))))
        (let ((res (axv:ax-map-dissoc-kw value "blob-bindings")))
          (when cand-set-p
            (setf res (axv:ax-map-assoc-kw res "candidate" new-cand)))
          (when new-events
            (let* ((existing (axv:ax-map-get-kw res "events"))
                   (existing-list (cond
                                    ((or (null existing) (axv:ax-nil-p existing)) nil)
                                    ((axv:ax-vec-p existing) (coerce (axv:ax-vec-items existing) 'list))
                                    (t (axv:invalid! "Expected vector field in meta-harness"
                                                     (axv:ax-map-of "field" (axv:kw "events")))))))
              (setf res (axv:ax-map-assoc-kw res "events"
                                             (axv:seq->ax-vec (append existing-list (nreverse new-events)))))))
          res)))))

(defun validate-harness! (raw-harness)
  (axv:check-strict-data! raw-harness)
  (axv:ensure! (is-v2-harness-p raw-harness) "Expected :schema/version 2 meta-harness" nil)
  (loop for (k . nil) across (axv:ax-map-entries raw-harness)
        do (unless (and (axv:ax-kw-p k)
                        (member (axv:kw-full-name k) +allowed-harness-top-keys+ :test #'string=))
             (axv:invalid! "Unknown field in meta-harness"
                           (axv:ax-map-of "field" k))))
  (when (axv:ax-map-contains-kw? raw-harness "blob-bindings")
    (validate-blob-bindings! raw-harness))
  (when (axv:ax-map-contains-kw? raw-harness "exclusions")
    (axsys:validate-exclusions! (axv:ax-map-get-kw raw-harness "exclusions")))
  (let* ((harness (bind-auto-digests raw-harness))
         (pid (axv:ax-map-get-kw harness "project/id"))
         (specs (axv:ax-map-get-kw harness "specs"))
         (tasks (axv:ax-map-get-kw harness "tasks"))
         (obs (axv:ax-map-get-kw harness "obligations"))
         (rules (axv:ax-map-get-kw harness "rules"))
         (invs (axv:ax-map-get-kw harness "invariants"))
         (gates (axv:ax-map-get-kw harness "gates"))
         (events (axv:ax-map-get-kw harness "events"))
         (req-obs (axv:ax-map-get-kw harness "required-observations"))
         (cand (axv:ax-map-get-kw harness "candidate")))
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
    (when (and cand (not (axv:ax-nil-p cand)))
      (axv:ensure! (axv:ax-map-p cand) "Expected map or nil for :candidate" nil))
    (let* ((spec-list (coll-items specs))
           (task-list (coll-items tasks))
           (ob-list (coll-items obs))
           (rule-list (coll-items rules))
           (inv-list (coll-items invs))
           (gate-list (coll-items gates))
           (model-sources (make-hash-table :test #'equal))
           (referenced-ids (referenced-finite-system-ids harness))
           (needs-bound-candidate nil)
           (spec-ids (check-unique-ids! spec-list "id" "specs"))
           (task-ids (check-unique-ids! task-list "id" "tasks"))
           (ob-ids (check-unique-ids! ob-list "id" "obligations"))
           (inv-ids (check-unique-ids! inv-list "id" "invariants" :allow-keywords t)))
      (check-unique-ids! rule-list "id" "rules" :allow-keywords t)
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
      ;; Pass 1: validate obligation kinds and all :finite-system obligations upfront
      ;; so :architecture and Pass 2 obligations never inspect an unvalidated :system.
      (dolist (ob ob-list)
        (let* ((kind (axv:ax-map-get-kw ob "kind"))
               (ks (and (axv:ax-kw-p kind) (axv:kw-full-name kind))))
          (axv:ensure! (and ks (member ks +valid-obligation-kinds+ :test #'string=))
                       "Unsupported obligation kind"
                       (axv:ax-map-of "kind" (or kind axv:+nil+)))
          (when (string= ks "finite-system")
            (let ((source (axv:ax-map-get-kw ob "observation-kind")))
              (axv:ensure! (canonical-source-p source)
                           "Expected a canonical keyword observation kind" nil)
              (finite-obligation-shape! ob)
              (axsys:validate-system! (axv:ax-map-get-kw ob "system"))
              (let* ((name (axv:kw-full-name source))
                     (bound-p (bound-finite-system-p ob referenced-ids)))
                (when (gethash name model-sources)
                  (axv:invalid! "Duplicate observation-kind across system/receipt obligations"
                                (axv:ax-map-of "observation-kind" source)))
                (when bound-p (setf needs-bound-candidate t))
                (setf (gethash name model-sources) (if bound-p :receipt :model)))))))
      ;; Validate optional :architecture against validated :finite-system obligations and ob-ids
      (let ((arch-index
              (when (axv:ax-map-contains-kw? harness "architecture")
                (nth-value 1 (axarch:validate-architecture!
                              (axv:ax-map-get-kw harness "architecture")
                              harness)))))
        ;; Pass 2: validate all remaining typed obligations (including :fault-injection)
        (dolist (ob ob-list)
          (let* ((kind (axv:ax-map-get-kw ob "kind"))
                 (ks (axv:kw-full-name kind)))
            (when (string= ks "horn-goal")
              (axv:ensure! (axv:ax-map-get-kw ob "goal")
                           ":horn-goal obligation requires :goal" nil))
            (when (string= ks "trace-invariant")
              (let ((inv-ref (axv:ax-map-get-kw ob "invariant"))
                    (inline-expr (axv:ax-map-get-kw ob "expr")))
                (axv:ensure! (or inline-expr
                                 (and inv-ref
                                      (member (kw-name-str inv-ref) inv-ids :test #'string=)))
                             ":trace-invariant obligation requires valid :invariant or :expr" nil)))
            (when (member ks '("contract-review" "history-suite" "finite-refinement" "fault-injection") :test #'string=)
              (let ((source (axv:ax-map-get-kw ob "observation-kind")))
                (axv:ensure! (canonical-source-p source)
                             "Expected a canonical keyword observation kind" nil)
                (cond
                  ((string= ks "contract-review")
                   (review-obligation-shape! ob)
                   (let ((reviewer (axv:ax-map-get-kw ob "reviewer")))
                     (axv:ensure! (and (axv:ax-str-p reviewer)
                                       (axv:non-blank-str-p (axv:ax-str-val reviewer)
                                                            axsys:+max-label-length+))
                                  "Expected nonblank reviewer name" nil)))
                  (t
                   (cond
                     ((string= ks "history-suite") (history-obligation-shape! ob))
                     ((string= ks "finite-refinement") (refinement-obligation-shape! ob))
                     ((string= ks "fault-injection") (fault-injection-obligation-shape! ob)))
                   (multiple-value-bind (system ref-source) (referenced-system ob harness)
                     (declare (ignore ref-source))
                     (cond
                       ((string= ks "history-suite")
                        (axsys:plan-histories system (axv:ax-map-get-kw ob "campaign")))
                       ((string= ks "finite-refinement")
                        (axsys:validate-refinement! system (axv:ax-map-get-kw ob "concrete")))
                       ((string= ks "fault-injection")
                        (axfault:validate-fault-campaign! system (axv:ax-map-get-kw ob "campaign") arch-index))))))
                (let ((name (axv:kw-full-name source)))
                  (when (gethash name model-sources)
                    (axv:invalid! "Duplicate observation-kind across system/receipt obligations"
                                  (axv:ax-map-of "observation-kind" source)))
                  (setf needs-bound-candidate t
                        (gethash name model-sources) :receipt))))
            (when (string= ks "relation-table")
              (let ((rel-model (axv:ax-map-get-kw ob "relation"))
                    (rel-rows (axv:ax-map-get-kw ob "rows")))
                (axv:ensure! (and rel-model (axv:ax-map-p rel-model))
                             ":relation-table obligation requires :relation model map" nil)
                (axrel:compile-model rel-model)
                (when (and rel-rows (not (axv:ax-nil-p rel-rows)))
                  (axv:ensure! (axv:ax-vec-p rel-rows)
                               ":relation-table :rows must be a vector" nil))))
            (when (string= ks "formal-proof")
              (let ((suite (axv:ax-map-get-kw ob "suite"))
                    (decl (axv:ax-map-get-kw ob "declaration")))
                (axv:ensure! (or (and suite (not (axv:ax-nil-p suite)) (axv:ax-map-p suite))
                                 (and decl (not (axv:ax-nil-p decl)) (axv:ax-map-p decl)))
                             ":formal-proof obligation requires :suite or :declaration map" nil)
                (when (and suite (not (axv:ax-nil-p suite))
                           decl (not (axv:ax-nil-p decl)))
                  (axv:invalid! ":formal-proof obligation accepts :suite or :declaration, not both" nil))
                (if (and suite (not (axv:ax-nil-p suite)))
                    (axsmt:validate-suite! suite)
                    (axsmt:validate-declaration! decl))
                (when (axv:ax-map-contains-kw? ob "require-z3-version")
                  (let ((rv (axv:ax-map-get-kw ob "require-z3-version")))
                    (unless (or (axv:ax-nil-p rv) (axv:ax-str-p rv))
                      (axv:invalid! ":require-z3-version must be a string or nil" nil)))))))))
      ;; Validate :candidate digests once whenever any bound receipt obligation is present
      (when (and needs-bound-candidate (axv:ax-map-p cand))
        (let ((subject (axv:ax-map-get-kw cand "source-digest"))
              (pin (axv:ax-map-get-kw cand "contract-digest")))
          (when subject (axsys:digest! subject))
          (when pin
            (axv:ensure! (string= (axv:ax-str-val (axsys:digest! pin))
                                  (axc:digest (canonical-contract-basis harness)))
                         "Conflicting candidate contract digest" nil))))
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
      (dolist (ob ob-list)
        (when (axv:kw-is (axv:ax-map-get-kw ob "kind") nil "finite-refinement")
          (check-refinement-links! ob task-list spec-list ob-list)))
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
                     "Event requires keyword :type" nil)
        (when (plusp (hash-table-count model-sources))
          (validate-model-event! ev model-sources))))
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

(defun collect-rule-head-preds (harness)
  (let ((preds (make-hash-table :test #'equal)))
    (dolist (r (coll-items (axv:ax-map-get-kw harness "rules")))
      (let ((hd (axv:ax-map-get-kw r "head")))
        (when (and (axv:ax-vec-p hd) (plusp (length (axv:ax-vec-items hd))))
          (let ((pred (kw-name-str (svref (axv:ax-vec-items hd) 0))))
            (when pred
              (setf (gethash pred preds) t))))))
    preds))

(defun reject-spoofed-rule-head! (fact-vec rule-head-preds source)
  (when (and (axv:ax-vec-p fact-vec)
             (plusp (length (axv:ax-vec-items fact-vec))))
    (let ((pred (kw-name-str (svref (axv:ax-vec-items fact-vec) 0))))
      (when (and pred (gethash pred rule-head-preds))
        (axv:invalid! "Observation fact cannot assert derived rule-head predicate"
                      (axv:ax-map-of "reason" (axv:kw "rule-head-spoof")
                                     "predicate" (axv:kw pred)
                                     "source" (axv:kw source)))))))

(defun collect-replay-state (harness)
  (let ((rule-head-preds (collect-rule-head-preds harness))
        (base-facts nil)
        (present-obs nil)
        (incomplete-obs nil)
        (quarantined nil)
        (evidence-by-ob (make-hash-table :test #'equal))
        (rows-by-kind (make-hash-table :test #'equal)))
    ;; Optional top-level :facts vector
    (dolist (f (coll-items (axv:ax-map-get-kw harness "facts")))
      (let ((fv (extract-fact-item f)))
        (reject-spoofed-rule-head! fv rule-head-preds "facts")
        (push fv base-facts)))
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
                 (facts (axv:ax-map-get-kw payload "facts"))
                 (rows (axv:ax-map-get-kw payload "rows"))
                 (okind-str nil))
             (when okind
               (let ((ks (kw-name-str okind)))
                 (when ks
                   (setf okind-str ks)
                   (pushnew ks present-obs :test #'string=)
                   (when (and comp (axv:ax-bool-p comp) (not (axv:ax-bool-val comp)))
                     (pushnew ks incomplete-obs :test #'string=)))))
             (dolist (f (coll-items facts))
               (let ((fv (extract-fact-item f)))
                 (reject-spoofed-rule-head! fv rule-head-preds "observation-recorded")
                 (push fv base-facts)))
             (when (and okind-str rows (not (axv:ax-nil-p rows)))
               (axv:ensure! (axv:ax-vec-p rows) "Observation :rows must be a vector" nil)
               (setf (gethash okind-str rows-by-kind)
                     (append (gethash okind-str rows-by-kind)
                             (coerce (axv:ax-vec-items rows) 'list))))))
          ((string= ename "evidence-recorded")
           (let ((ob-id (axv:ax-map-get-kw payload "obligation")))
             (when (axv:id-val-p ob-id)
               (push payload (gethash (axv:ax-str-val ob-id) evidence-by-ob))))))))
    (values (nreverse base-facts)
            (nreverse present-obs)
            (nreverse incomplete-obs)
            (nreverse quarantined)
            evidence-by-ob
            rows-by-kind)))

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

(defun extract-first-reason (decls target-verdict)
  (when (axv:ax-vec-p decls)
    (loop for d across (axv:ax-vec-items decls)
          when (axv:kw-is (axv:ax-map-get-kw d "verdict") nil target-verdict)
            do (let ((r (axv:ax-map-get-kw d "reason")))
                 (when (and r (not (axv:ax-nil-p r)))
                   (return r))))))

(defun collect-suite-script-digests (decls-vec)
  (let ((pairs nil))
    (when (axv:ax-vec-p decls-vec)
      (loop for d across (axv:ax-vec-items decls-vec)
            for did = (axv:ax-map-get-kw d "id")
            for sd = (axv:ax-map-get-kw d "script-digests")
            when (and (axv:ax-str-p did) (axv:ax-map-p sd))
              do (push (cons did sd) pairs)))
    (axv:pairs->ax-map (nreverse pairs))))

(defun normalize-opt-z3-ver-str (v)
  (cond
    ((or (null v) (axv:ax-nil-p v)) nil)
    ((stringp v) v)
    ((axv:ax-str-p v) (axv:ax-str-val v))
    (t (axv:invalid! "z3-version must be a string or nil" nil))))

(defun evaluate-system-obligation (ob rows-by-kind incomplete-obs harness &optional arch-index)
  ;; Only recorded candidate data can discharge this obligation. Evidence
  ;; assertions and the architecture view never supply behavior.
  (let* ((source (axv:kw-full-name (axv:ax-map-get-kw ob "observation-kind")))
         (kind (axv:ax-map-get-kw ob "kind"))
         (system (axv:ax-map-get-kw ob "system"))
         (rows (axv:seq->ax-vec (gethash source rows-by-kind)))
         (bound-p (and system (bound-finite-system-p ob (referenced-finite-system-ids harness))))
         (contract (when (or (not system) bound-p)
                     (axv:make-ax-str (axc:digest (canonical-contract-basis harness)))))
         (subject (axv:ax-map-get-kw (axv:ax-map-get-kw harness "candidate") "source-digest"))
         (checked (cond (system (if bound-p
                                    (axsys:check system rows :contract contract :subject subject :bound t)
                                    (axsys:check system rows)))
                        ((axv:kw-is kind nil "contract-review")
                         (axsys:check-review (axv:ax-map-get-kw ob "reviewer") contract rows))
                        ((axv:kw-is kind nil "finite-refinement")
                         (axsys:check-refinement (referenced-system ob harness)
                                                 (axv:ax-map-get-kw ob "concrete")
                                                 contract subject rows))
                        ((axv:kw-is kind nil "fault-injection")
                         (axfault:check-fault-injection (referenced-system ob harness)
                                                        (axv:ax-map-get-kw ob "campaign")
                                                        contract subject rows arch-index))
                        (t (axsys:check-histories (referenced-system ob harness)
                                                  (axv:ax-map-get-kw ob "campaign")
                                                  contract subject rows))))
         (report (if (and (member source incomplete-obs :test #'string=)
                          (axv:kw-is (axv:ax-map-get-kw checked "result") nil "allow"))
                     (axv:ax-map-assoc-kw
                      (axv:ax-map-assoc-kw checked "result" (axv:kw "defer"))
                      "reason" (axv:kw "incomplete-observation"))
                     checked))
         (result (axv:ax-map-get-kw report "result"))
         (truth (cond ((axv:kw-is result nil "allow") (axv:kw "satisfied"))
                      ((axv:kw-is result nil "deny") (axv:kw "violated"))
                      (t (axv:kw "unknown"))))
         (out (axv:ax-map-of
               "obligation/id" (axv:ax-map-get-kw ob "id")
               "obligation/kind" (axv:ax-map-get-kw ob "kind")
               "obligation/truth" truth
               "obligation/reason" (axv:ax-map-get-kw report "reason")
               "obligation/report" report)))
    (when system (setf out (axv:ax-map-assoc-kw out "obligation/system" system)))
    (if (axv:kw-is result nil "deny")
        (axv:ax-map-assoc-kw out "obligation/counterexamples"
                             (axv:ax-vec-of (axv:ax-map-get-kw report "counterexample")))
        out)))

(defun evaluate-relation-obligation (ob rows-by-kind)
  (let* ((ob-id (axv:ax-str-val (axv:ax-map-get-kw ob "id")))
         (ob-kind (axv:ax-map-get-kw ob "kind"))
         (model (axv:ax-map-get-kw ob "relation"))
         (inline-rows (axv:ax-map-get-kw ob "rows"))
         (obs-kind (or (axv:ax-map-get-kw ob "observation-kind")
                       (axv:ax-map-get-kw ob "from-observation")))
         (rows (cond
                 ((and inline-rows (not (axv:ax-nil-p inline-rows))) inline-rows)
                 ((and obs-kind (not (axv:ax-nil-p obs-kind)))
                  (let ((ks (kw-name-str obs-kind)))
                    (axv:seq->ax-vec (when ks (gethash ks rows-by-kind)))))
                 (t (axv:ax-vec-of))))
         (rep (axrel:check model rows))
         (res (axv:ax-map-get-kw rep "result"))
         (truth (cond
                  ((axv:kw-is res nil "allow") (axv:kw "satisfied"))
                  ((axv:kw-is res nil "deny") (axv:kw "violated"))
                  (t (axv:kw "unknown"))))
         (reason (cond
                   ((axv:kw-is res nil "allow") (axv:kw "relation-complete"))
                   ((axv:kw-is res nil "deny") (axv:kw "relation-violation"))
                   (t (or (axv:ax-map-get-kw rep "reason") (axv:kw "incomplete-coverage")))))
         (out (axv:ax-map-of
               "obligation/id" (axv:make-ax-str ob-id)
               "obligation/kind" ob-kind
               "obligation/truth" truth
               "obligation/reason" reason
               "obligation/report" rep)))
    (when (axv:kw-is res nil "deny")
      (setf out (axv:ax-map-assoc-kw
                 out "obligation/counterexamples"
                 (axv:ax-vec-of (axv:ax-map-get-kw rep "counterexample")))))
    out))

(defun normalize-formal-suite-from-ob (ob)
  (let* ((ob-id (axv:ax-str-val (axv:ax-map-get-kw ob "id")))
         (suite (axv:ax-map-get-kw ob "suite"))
         (decl (axv:ax-map-get-kw ob "declaration"))
         (ob-tmo (axv:ax-map-get-kw ob "timeout-ms")))
    (cond
      ((and suite (not (axv:ax-nil-p suite)))
       (if (and ob-tmo (not (axv:ax-nil-p ob-tmo)) (not (axv:ax-map-contains-kw? suite "timeout-ms")))
           (axv:ax-map-assoc-kw suite "timeout-ms" ob-tmo)
           suite))
      (t
       (let ((base (axv:ax-map-of
                    "schema/version" (axv:make-ax-int 1)
                    "id" (axv:make-ax-str ob-id)
                    "declarations" (axv:ax-vec-of decl))))
         (if (and ob-tmo (not (axv:ax-nil-p ob-tmo)))
             (axv:ax-map-assoc-kw base "timeout-ms" ob-tmo)
             base))))))

(defun evaluate-formal-proof-obligation (ob evs harness &key solve-fn z3-version blob-digests)
  (let* ((ob-id (axv:ax-str-val (axv:ax-map-get-kw ob "id")))
         (ob-kind (axv:ax-map-get-kw ob "kind"))
         (suite (normalize-formal-suite-from-ob ob))
         (norm-suite (axsmt:validate-suite! suite))
         (cli-ver (normalize-opt-z3-ver-str z3-version))
         (ob-ver (normalize-opt-z3-ver-str (axv:ax-map-get-kw ob "require-z3-version")))
         (eff-ver (cond
                    ((and cli-ver ob-ver (string/= cli-ver ob-ver))
                     (return-from evaluate-formal-proof-obligation
                       (axv:ax-map-of
                        "obligation/id" (axv:make-ax-str ob-id)
                        "obligation/kind" ob-kind
                        "obligation/truth" (axv:kw "operational")
                        "obligation/reason" (axv:kw "version-mismatch"))))
                    (t (or cli-ver ob-ver))))
         (suite-tmo (when (axv:ax-map-contains-kw? norm-suite "timeout-ms")
                      (axv:ax-int-val (axv:ax-map-get-kw norm-suite "timeout-ms")))))
    (cond
      ;; Path (a): Live solver injection (always requires CLI pin via cli-ver)
      (solve-fn
       (let* ((rep (axsmt:evaluate-suite norm-suite
                                         :solve-fn solve-fn
                                         :z3-version cli-ver
                                         :blob-digests blob-digests
                                         :timeout-ms suite-tmo
                                         :admission-p t))
              (verdict (axv:ax-map-get-kw rep "verdict"))
              (decls (axv:ax-map-get-kw rep "declarations"))
              (sdigs (collect-suite-script-digests decls))
              (truth (cond
                       ((axv:kw-is verdict nil "allow") (axv:kw "satisfied"))
                       ((axv:kw-is verdict nil "deny") (axv:kw "violated"))
                       ((axv:kw-is verdict nil "operational") (axv:kw "operational"))
                       (t (axv:kw "unknown"))))
              (rep-reason (axv:ax-map-get-kw rep "reason"))
              (reason (cond
                        ((axv:kw-is verdict nil "allow") (axv:kw "formal-proof-verified"))
                        ((axv:kw-is verdict nil "deny")
                         (or (extract-first-reason decls "deny") (axv:kw "formal-proof-failed")))
                        ((axv:kw-is verdict nil "operational")
                         (or (extract-first-reason decls "operational") (axv:kw "solver-error")))
                        (t (or (when (and rep-reason (not (axv:ax-nil-p rep-reason))) rep-reason)
                               (extract-first-reason decls "defer")
                               (axv:kw "solver-unknown")))))
              (out (axv:ax-map-of
                    "obligation/id" (axv:make-ax-str ob-id)
                    "obligation/kind" ob-kind
                    "obligation/truth" truth
                    "obligation/reason" reason
                    "obligation/script-digests" sdigs
                    "obligation/report" rep)))
         (when (axv:kw-is verdict nil "deny")
           (let ((ctrs (loop for d across (axv:ax-vec-items decls)
                             when (axv:kw-is (axv:ax-map-get-kw d "verdict") nil "deny")
                               collect (axv:ax-map-of
                                        "declaration" (axv:ax-map-get-kw d "id")
                                        "reason" (axv:ax-map-get-kw d "reason")
                                        "model" (axv:ax-map-get-kw d "model")))))
             (setf out (axv:ax-map-assoc-kw out "obligation/counterexamples" (axv:seq->ax-vec ctrs)))))
         out))
      ;; Path (b): Offline digest-bound evidence verification
      ((null evs)
       (axv:ax-map-of
        "obligation/id" (axv:make-ax-str ob-id)
        "obligation/kind" ob-kind
        "obligation/truth" (axv:kw "unknown")
        "obligation/reason" (axv:kw "missing-evidence")))
      (t
       (let* ((ev (first evs))
              (decls-arr (axv:ax-vec-items (axv:ax-map-get-kw norm-suite "declarations")))
              (cand (axv:ax-map-get-kw harness "candidate"))
              (exp-cdig (when (and cand (axv:ax-map-p cand)
                                   (axv:ax-str-p (axv:ax-map-get-kw cand "contract-digest")))
                          (axv:ax-str-val (axv:ax-map-get-kw cand "contract-digest"))))
              (ev-cdig (axv:ax-map-get-kw ev "contract-digest"))
              (ev-blobs (axv:ax-map-get-kw ev "blob-digests"))
              (ev-decls (axv:ax-map-get-kw ev "declarations"))
              (single-p (= (length decls-arr) 1)))
         (when (and ev-decls (not (axv:ax-nil-p ev-decls))
                    (not (or (axv:ax-map-p ev-decls) (axv:ax-vec-p ev-decls))))
           (axv:invalid! "Formal-proof evidence :declarations must be a map or vector"
                         (axv:ax-map-of "reason" (axv:kw "malformed-evidence"))))
         (when (and (not single-p) (or (null ev-decls) (axv:ax-nil-p ev-decls)))
           (axv:invalid! "Multi-declaration formal-proof evidence requires :declarations"
                         (axv:ax-map-of "reason" (axv:kw "malformed-evidence"))))
         (let ((decls-by-id (make-hash-table :test #'equal)))
           (when (and ev-decls (axv:ax-map-p ev-decls))
             (loop for (k . v) across (axv:ax-map-entries ev-decls)
                   for ks = (kw-name-str k)
                   when ks do (setf (gethash ks decls-by-id) v)))
           (when (and ev-decls (axv:ax-vec-p ev-decls))
             (loop for item across (axv:ax-vec-items ev-decls)
                   do (unless (and (axv:ax-map-p item) (axv:ax-map-contains-kw? item "id"))
                        (axv:invalid! "Each declaration evidence entry must be a map with :id"
                                      (axv:ax-map-of "reason" (axv:kw "malformed-evidence"))))
                      (setf (gethash (axv:ax-str-val (axv:ax-map-get-kw item "id")) decls-by-id) item)))
           (let* ((suite-defs (when (axv:ax-map-contains-kw? norm-suite "defs")
                                (axv:ax-map-get-kw norm-suite "defs")))
                  (decl-results
                   (loop for d across decls-arr
                         for did = (axv:ax-str-val (axv:ax-map-get-kw d "id"))
                         for d-tmo = (if (axv:ax-map-contains-kw? d "timeout-ms")
                                         (axv:ax-int-val (axv:ax-map-get-kw d "timeout-ms"))
                                         suite-tmo)
                         for de = (if (and ev-decls (not (axv:ax-nil-p ev-decls)))
                                      (gethash did decls-by-id)
                                      ev)
                         collect (if (null de)
                                     (axv:ax-map-of
                                      "id" (axv:make-ax-str did)
                                      "verdict" (axv:kw "defer")
                                      "reason" (axv:kw "missing-evidence")
                                      "exit-code" (axv:make-ax-int 3)
                                      "z3-version" (if eff-ver (axv:make-ax-str eff-ver) axv:+nil+)
                                      "model" axv:+nil+)
                                     (let* ((vr (axsmt:verify-proof-evidence d de
                                                                             :expected-z3-version eff-ver
                                                                             :timeout-ms d-tmo
                                                                             :suite-defs suite-defs))
                                            (enriched (axv:ax-map-assoc-kw vr "id" (axv:make-ax-str did))))
                                       enriched)))))
             (let* ((stale-contract-p
                      (and (axv:ax-str-p ev-cdig) exp-cdig
                           (string/= (axv:ax-str-val ev-cdig) exp-cdig)))
                    (stale-blobs-p
                      (and blob-digests (axv:ax-map-p blob-digests) (plusp (axv:ax-count blob-digests))
                           (or (null ev-blobs) (axv:ax-nil-p ev-blobs)
                               (not (axv:ax-equal ev-blobs blob-digests)))))
                    (decls-vec (axv:seq->ax-vec decl-results))
                    (sdigs (collect-suite-script-digests decls-vec))
                    (agg (axsmt:aggregate-verdicts decl-results))
                    (eff-verdict (if (and (or stale-contract-p stale-blobs-p)
                                          (not (axv:kw-is agg nil "deny"))
                                          (not (axv:kw-is agg nil "operational")))
                                     (axv:kw "defer")
                                     agg))
                    (truth (cond
                             ((axv:kw-is eff-verdict nil "allow") (axv:kw "satisfied"))
                             ((axv:kw-is eff-verdict nil "deny") (axv:kw "violated"))
                             ((axv:kw-is eff-verdict nil "operational") (axv:kw "operational"))
                             (t (axv:kw "unknown"))))
                    (reason (cond
                              ((axv:kw-is eff-verdict nil "allow") (axv:kw "evidence-verified"))
                              ((axv:kw-is eff-verdict nil "deny")
                               (or (extract-first-reason decls-vec "deny") (axv:kw "evidence-deny")))
                              ((axv:kw-is eff-verdict nil "operational")
                               (or (extract-first-reason decls-vec "operational") (axv:kw "evidence-operational")))
                              ((or stale-contract-p stale-blobs-p) (axv:kw "stale-evidence"))
                              (t (or (extract-first-reason decls-vec "defer") (axv:kw "stale-evidence")))))
                    (out (axv:ax-map-of
                          "obligation/id" (axv:make-ax-str ob-id)
                          "obligation/kind" ob-kind
                          "obligation/truth" truth
                          "obligation/reason" reason
                          "obligation/script-digests" sdigs
                          "obligation/report" (axv:ax-map-of
                                               "mode" (axv:kw "offline-proof-evidence")
                                               "verdict" eff-verdict
                                               "reason" reason
                                               "z3-version" (if eff-ver (axv:make-ax-str eff-ver) axv:+nil+)
                                               "declarations" decls-vec))))
               (when (axv:kw-is eff-verdict nil "deny")
                 (let ((ctrs (loop for d in decl-results
                                   when (axv:kw-is (axv:ax-map-get-kw d "verdict") nil "deny")
                                     collect (axv:ax-map-of
                                              "declaration" (axv:ax-map-get-kw d "id")
                                              "reason" (axv:ax-map-get-kw d "reason")
                                              "model" (axv:ax-map-get-kw d "model")))))
                   (setf out (axv:ax-map-assoc-kw out "obligation/counterexamples" (axv:seq->ax-vec ctrs)))))
               out))))))))

(defun classify-obligation-evidence (ob-kind)
  "Classify a v2 obligation kind into (values evidence-class-kw bounded-bool)."
  (let ((ks (if (axv:ax-kw-p ob-kind) (axv:kw-full-name ob-kind) "")))
    (cond
      ((string= ks "formal-proof")
       (values (axv:kw "formal-proof") axv:+false+))
      ((string= ks "finite-system")
       (values (axv:kw "exhaustive-finite-model") axv:+false+))
      ((string= ks "finite-refinement")
       (values (axv:kw "finite-refinement") axv:+false+))
      ((string= ks "contract-review")
       (values (axv:kw "governance-attestation") axv:+false+))
      ((string= ks "fault-injection")
       (values (axv:kw "bounded-observation") axv:+true+))
      (t
       (values (axv:kw "bounded-observation") axv:+true+)))))

(defun eval-single-obligation (ob kb inv-by-id evidence-by-ob rows-by-kind harness
                               &key incomplete-obs solve-fn z3-version blob-digests arch-index)
  (let* ((ob-id (axv:ax-str-val (axv:ax-map-get-kw ob "id")))
         (ob-kind (axv:ax-map-get-kw ob "kind"))
         (ks (axv:kw-full-name ob-kind))
         (req-extra (coll-items (axv:ax-map-get-kw ob "required-observations")))
         (res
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
             ((member ks '("finite-system" "contract-review" "history-suite" "finite-refinement" "fault-injection") :test #'string=)
              (evaluate-system-obligation ob rows-by-kind incomplete-obs harness arch-index))
             ((string= ks "relation-table")
              (evaluate-relation-obligation ob rows-by-kind))
             ((string= ks "formal-proof")
              (evaluate-formal-proof-obligation ob (gethash ob-id evidence-by-ob) harness
                                                :solve-fn solve-fn
                                                :z3-version z3-version
                                                :blob-digests blob-digests))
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
    (multiple-value-bind (ev-class bounded-p) (classify-obligation-evidence ob-kind)
      (axv:ax-map-assoc-kw
       (axv:ax-map-assoc-kw res "obligation/evidence-class" ev-class)
       "obligation/bounded?" bounded-p))))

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

(defun required-reviews-satisfied-p (results)
  ;; Only the explicitly opted-in state uses review evidence. An ordinary
  ;; draft cannot become accepted by adding a review event.
  (let ((reviews (remove-if-not
                  (lambda (r) (axv:kw-is (axv:ax-map-get-kw r "obligation/kind") nil "contract-review"))
                  results)))
    (and reviews (every (lambda (r)
                          (axv:kw-is (axv:ax-map-get-kw r "obligation/truth") nil "satisfied"))
                        reviews))))

(defun run-harness-analysis (raw-harness &key solve-fn z3-version blob-digests)
  (let* ((harness (validate-harness! raw-harness))
         (arch-index (when (axv:ax-map-contains-kw? harness "architecture")
                       (nth-value 1 (axarch:validate-architecture!
                                     (axv:ax-map-get-kw harness "architecture")
                                     harness))))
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
    (multiple-value-bind (base-facts present-obs incomplete-obs quarantined evidence-by-ob rows-by-kind)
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
               (mapcar (lambda (ob)
                         (eval-single-obligation ob kb inv-by-id evidence-by-ob rows-by-kind harness
                                                 :incomplete-obs incomplete-obs
                                                 :solve-fn solve-fn
                                                 :z3-version z3-version
                                                 :blob-digests blob-digests
                                                 :arch-index arch-index))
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
                                  (tk-obs (loop for oid in (coll-items (axv:ax-map-get-kw tk "obligations"))
                                                collect (gethash (axv:ax-str-val oid) ob-by-id)))
                                  (sp-ok (or (null sp)
                                             (axv:kw-is sp-state nil "accepted")
                                             (axv:kw-is sp-state nil "verified")
                                             (and (axv:kw-is sp-state nil "review-required")
                                                  (required-reviews-satisfied-p tk-obs)))))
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
                                           ((some (lambda (r)
                                                    (axv:kw-is (axv:ax-map-get-kw r "obligation/truth")
                                                               nil "operational"))
                                                  tk-obs)
                                            (axv:kw "operational"))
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

(defun evaluate-harness (raw-harness &key solve-fn z3-version blob-digests)
  (multiple-value-bind (harness kb ob-results inv-results task-evals missing-obs quarantined spec-by-id)
      (run-harness-analysis raw-harness
                            :solve-fn solve-fn
                            :z3-version z3-version
                            :blob-digests blob-digests)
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
           (any-ob-operational (some (lambda (r) (axv:kw-is (axv:ax-map-get-kw r "obligation/truth") nil "operational"))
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
           (any-task-operational (some (lambda (te) (axv:kw-is (axv:ax-map-get-kw te "result") nil "operational"))
                                       active-tasks))
           (any-task-defer (some (lambda (te) (axv:kw-is (axv:ax-map-get-kw te "result") nil "defer"))
                                 active-tasks))
           (verdict (cond
                      ((or any-ob-violated any-inv-deny any-task-deny) (axv:kw "deny"))
                      ((or any-ob-operational any-task-operational) (axv:kw "operational"))
                      ((or any-ob-unknown any-inv-defer any-task-defer (not (null missing-obs)))
                       (axv:kw "defer"))
                      (t (axv:kw "allow"))))
           (counterexamples
             (loop for ir in inv-results
                   when (axv:kw-is (axv:ax-map-get-kw ir "invariant/truth") nil "violated")
                     collect (axv:ax-map-of
                              "source" (axv:ax-map-get-kw ir "invariant/id")
                              "proof" (axv:ax-map-get-kw ir "invariant/proof"))))
           (script-digests-pairs
             (loop for r in ob-results
                   for sd = (axv:ax-map-get-kw r "obligation/script-digests")
                   when (and sd (axv:ax-map-p sd) (plusp (axv:ax-count sd)))
                     collect (cons (axv:ax-map-get-kw r "obligation/id") sd)))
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
      (when (axv:ax-map-contains-kw? harness "exclusions")
        (setf basis (axv:ax-map-assoc-kw basis "exclusions" (axv:ax-map-get-kw harness "exclusions"))))
      (when (axv:ax-map-contains-kw? harness "architecture")
        (setf basis (axv:ax-map-assoc-kw basis "architecture" (axv:ax-map-get-kw harness "architecture"))))
      (when (and blob-digests (axv:ax-map-p blob-digests) (plusp (axv:ax-count blob-digests)))
        (setf basis (axv:ax-map-assoc-kw basis "blob-digests" blob-digests)))
      (when z3-version
        (setf basis (axv:ax-map-assoc-kw basis "z3-version" (axv:make-ax-str (normalize-opt-z3-ver-str z3-version)))))
      (when script-digests-pairs
        (setf basis (axv:ax-map-assoc-kw basis "script-digests" (axv:pairs->ax-map script-digests-pairs))))
      (axv:ax-map-assoc-kw basis "decision/id" (axv:make-ax-str (axc:digest basis))))))

(defun status-harness (raw-harness &key solve-fn z3-version blob-digests)
  (let* ((dec (evaluate-harness raw-harness
                                :solve-fn solve-fn
                                :z3-version z3-version
                                :blob-digests blob-digests)))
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

(defun next-harness (raw-harness &key solve-fn z3-version blob-digests)
  (multiple-value-bind (harness kb ob-results inv-results task-evals missing-obs quarantined spec-by-id)
      (run-harness-analysis raw-harness
                            :solve-fn solve-fn
                            :z3-version z3-version
                            :blob-digests blob-digests)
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

(defun explain-harness (raw-harness &optional expected-decision-id &key solve-fn z3-version blob-digests)
  (let* ((dec (evaluate-harness raw-harness
                                :solve-fn solve-fn
                                :z3-version z3-version
                                :blob-digests blob-digests))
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

;; Embed the same source that readers can run from the example directory.
(defvar *system-template* nil)

(defun scaffold-template (project-id &optional (template "distributed-systems"))
  (unless (axv:id-str-p project-id)
    (axv:invalid! "Invalid project-id for scaffold" (axv:ax-map-of "project/id" (axv:make-ax-str project-id))))
  (cond
    ((string= template "system-completeness")
     (let* ((placeholder "synth-service")
            (pos (and *system-template* (search placeholder *system-template*))))
       (unless pos (axv:invalid! "System template not embedded" nil))
       (concatenate 'string (subseq *system-template* 0 pos) project-id
                    (subseq *system-template* (+ pos (length placeholder))))))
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
    ((string= template "project-dsl")
     (format nil
";;; Review the contract first. Each operation is one atomic update.
;;; active is the count before the update, next is the count after it.
(def project-id ~S)
(def sample-limit 2)  ; Only the observed runs use this limit.

(defn within-limit [count]
  [:and [:>= count 0] [:<= count :limit]])

(def assume           [:and [:> :limit 0] (within-limit :active)])
(def must-always      (within-limit :next))
(def must-be-possible [:not [:= :next :active]])

;;; Operations that cannot run leave the count unchanged.
(defn reserve [op slots]
  (if (and (integer? slots) (> slots 0))
    {:op op
     :when [:<= [:+ :active slots] :limit]
     :then [:+ :active slots]
     :otherwise :active}
    (error \"reserve expects a positive number of slots\")))

(defn release [op slots]
  (if (and (integer? slots) (> slots 0))
    {:op op
     :when [:>= :active slots]
     :then [:- :active slots]
     :otherwise :active}
    (error \"release expects a positive number of slots\")))

(def operations
  [(reserve \"start\" 1)
   (release \"finish\" 1)])

;;; Harness machinery. Both checks below use the same transition.
(defn transition [operation]
  (let [enabled (:when operation)]
    (if (= (set (keys operation)) #{:op :when :then :otherwise})
      {:op (:op operation)
       :step [:or [:and enabled [:= :next (:then operation)]]
                  [:and [:not enabled] [:= :next (:otherwise operation)]]]}
      (if (= (set (keys operation)) #{:op :step})
        operation
        (error \"Expected :op and either :step or :when, :then, :otherwise\")))))

(defn laws [operation]
  (let [op (:op operation)
        sorts {:limit :int :active :int :next :int}
        premise [:and assume (:step operation)]]
    [(defproof (str op \"-bounds\")
       :sorts sorts :premise premise :conclusion must-always)
     (defwitness (str op \"-can-change\")
       :sorts sorts :premise premise :conclusion must-be-possible)]))

;;; Implementation checks. The same transition constrains each observed row.
(defn matches-model [operation]
  {:id (:op operation)
   :assert [:implies [:= :op (:op operation)] (:step operation)]})

(defn observation [row]
  (if (and (vector? row) (= (count row) 4))
    {:op (nth row 0) :limit (nth row 1) :active (nth row 2) :next (nth row 3)}
    (error \"Expected [operation, limit, active, next]\")))

(defn observations [input]
  (if input
    (let [rows (json-parse (:text input))]
      (if (vector? rows)
        [{:id \"run\" :type :observation-recorded
          :payload {:kind :pool/steps :rows (map observation rows)}}]
        (error \"Expected a JSON array of observations\")))
    []))

(defn pool [project sample-limit steps]
  (if (and (integer? sample-limit) (> sample-limit 0))
    (defharness project
      :specs [(defspec \"pool\" \"r1\" :accepted)]
      :tasks [(deftask \"check-pool\" :spec \"pool\" :scope #{\"src/\"}
                :obligations #{\"model\" \"implementation\"})]
      :obligations
      [(defobligation \"model\" :formal-proof
         :suite (defformal-suite \"pool-laws\" :declarations (mapcat laws steps)))
       (defobligation \"implementation\" :relation-table
         :observation-kind :pool/steps
         :relation (defrelation \"pool-steps\"
                     :domains {:op (map :op steps) :limit [sample-limit]
                               :active (range (+ sample-limit 1))}
                     :observations {:next :int}
                     :invariants (map matches-model steps)))]
      :events (observations (get *inputs* \"observations\")))
    (error \"Expected a positive sample limit\")))

(pool project-id sample-limit (map transition operations))
" project-id))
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

(defun logic-builtins-catalog ()
  '(("is" "[:is ?out expr]" "Evaluate grounded int64 arithmetic (+, -, *, quot, rem, abs, min, max) or count expr and unify with ?out (?out bound only after :is; arithmetic error signals :invalid).")
    ("subset?" "[:subset? a b]" "True iff ground set a is a subset of ground set b (:unknown if ungrounded).")
    ("majority" "[:majority voters acked]" "True iff 2 * |voters ∩ acked| > |voters| over ground sets using exact integer arithmetic.")))

(defun cli-commands-catalog ()
  '(("validate" "axiom validate --input PATH" "Validate v1 scenario or v2 meta-harness.")
    ("evaluate" "axiom evaluate --input PATH [--blob name=path ...] [--z3 PATH] [--require-z3-version VER] [--timeout-ms MS] [--max-steps N] [--format edn|json|markdown|html]" "Evaluate a v1 scenario or v2 meta-harness. Markdown and HTML reviews require a v2 harness.")
    ("review" "axiom review --input PATH [--blob name=path ...] [--z3 PATH] [--require-z3-version VER] [--timeout-ms MS] [--max-steps N] [--format edn|json|markdown|html]" "Emit a read-only C4 architecture & failure-injection review projection with interactive offline SVG C4 diagrams, shortest witnessed replays, and C4 component ownership.")
    ("status" "axiom status --input PATH [--blob name=path ...]" "Summarize current decision status.")
    ("next" "axiom next --input PATH [--blob name=path ...]" "List eligible and waiting tasks from the task DAG.")
    ("explain" "axiom explain --input PATH [--blob name=path ...] [--decision DECISION_ID]" "Explain a decision and verify its decision/id digest.")
    ("query" "axiom query --input PATH [--blob name=path ...] --goal EXPR" "Query derived K3 Horn-clause proof trees.")
    ("prove" "axiom prove --input PATH [--blob name=path ...] [--z3 PATH] [--require-z3-version VER] [--timeout-ms MS] [--max-steps N] [--format edn|json|markdown]" "Check formal declarations with Z3 and optionally render a Markdown review.")
    ("check-relation" "axiom check-relation --model PATH --rows PATH" "Check finite Cartesian relation-table completeness and row invariants.")
    ("agent-gate" "axiom agent-gate --input PATH [--protocol generic|claude-stop-hook] [--max-items N] [--blob name=path ...] [--z3 PATH] [--require-z3-version VER] [--timeout-ms MS] [--max-steps N]" "Project a deterministic fail-closed coding-agent stop gate.")
    ("lang-spec" "axiom lang-spec" "Emit the machine-readable Axiom language and CLI specification.")))

(defun evidence-classes-catalog ()
  '(("formal-proof" "Unbounded SMT-LIB2 formal proof or mutant check across all assignments within stated assumptions.")
    ("exhaustive-finite-model" "Exhaustive deterministic check over every declared (state, input) transition pair and model invariant.")
    ("finite-refinement" "Exhaustive forward-simulation check across every reachable concrete state and input.")
    ("governance-attestation" "Digest-bound human or controller contract-review attestation.")
    ("bounded-observation" "Bounded check over observed rows, finite history depths, sampled seeds, or trace runs.")))

(defun lang-spec-value ()
  (axv:ax-map-of
   "language" (axv:make-ax-str "axiom-axl")
   "runtime" (axv:make-ax-str "common-lisp-sbcl")
   "schema/version" (axv:make-ax-int +schema-version-2+)
   "axl-deprecation"
   (axv:ax-map-of
    "status" (axv:kw "deprecated")
    "replacement" (axv:kw "common-lisp-dsl")
    "authoring-package" (axv:make-ax-str "axiom.dsl")
    "authoring-emitter" (axv:make-ax-str "scripts/axiom-dsl-emit")
    "offline-evaluator-format" (axv:kw "canonical-edn-v1")
    "sunset-criteria"
    (axv:ax-vec-of
     (axv:make-ax-str "All scaffold templates have Common Lisp equivalents")
     (axv:make-ax-str "All examples and self-hosting harnesses migrate to Common Lisp + canonical EDN")
     (axv:make-ax-str "Real consumer pilot (Order 6) validates the Common Lisp authoring workflow")
     (axv:make-ax-str "Maintainer approves a follow-up cutover spec retiring src/axl.lisp and stdlib/prelude.axl")))
   "limits" (axv:ax-map-of
             "max-bytes" (axv:make-ax-int axv:+max-bytes+)
             "max-depth" (axv:make-ax-int axv:+max-depth+)
             "max-nodes" (axv:make-ax-int axv:+max-nodes+)
             "max-steps" (axv:make-ax-int axl:+max-steps+)
             "max-macro-depth" (axv:make-ax-int axl:+max-macro-depth+)
             "max-call-depth" (axv:make-ax-int axl:+max-call-depth+)
             "max-eval-depth" (axv:make-ax-int axl:+max-eval-depth+)
             "max-history-steps" (axv:make-ax-int axsys:+history-budget+)
             "max-history-length" (axv:make-ax-int axsys:+max-history-length+)
             "max-system-pairs" (axv:make-ax-int axsys:+max-pairs+)
             "max-system-trace-steps" (axv:make-ax-int axsys:+max-trace-steps+)
             "max-system-label-length" (axv:make-ax-int axsys:+max-label-length+)
             "max-system-invariants" (axv:make-ax-int axsys:+max-system-invariants+)
             "max-invariant-assumptions" (axv:make-ax-int axsys:+max-invariant-assumptions+)
             "max-assumption-length" (axv:make-ax-int axsys:+max-assumption-length+)
             "max-inv-expr-depth" (axv:make-ax-int axsys:+max-inv-expr-depth+)
             "max-inv-expr-nodes" (axv:make-ax-int axsys:+max-inv-expr-nodes+)
             "max-exclusions" (axv:make-ax-int axsys:+max-exclusions+)
             "max-exclusion-reason-length" (axv:make-ax-int axsys:+max-exclusion-reason-length+)
             "max-components" (axv:make-ax-int axarch:+max-components+)
             "max-component-dependencies" (axv:make-ax-int axarch:+max-component-dependencies+)
             "max-fault-scenarios" (axv:make-ax-int axfault:+max-fault-scenarios+)
             "max-fault-steps-per-scenario" (axv:make-ax-int axfault:+max-fault-steps-per-scenario+)
             "max-fault-campaign-steps" (axv:make-ax-int axfault:+max-fault-campaign-steps+)
             "max-relation-cases" (axv:make-ax-int axrel:+max-cases+)
             "max-smt-ast-nodes" (axv:make-ax-int axsmt:+max-ast-nodes+)
             "max-smt-bigint-digits" (axv:make-ax-int axsmt:+max-bigint-digits+)
             "max-smt-pow2-exp" (axv:make-ax-int axsmt:+max-pow2-exp+)
             "max-smt-script-bytes" (axv:make-ax-int axsmt:+max-script-bytes+)
             "max-smt-bitvec-width" (axv:make-ax-int axsmt:+max-bitvec-width+)
             "max-json-depth" (axv:make-ax-int 64)
             "max-blob-bytes" (axv:make-ax-int 4194304))
   "special-forms" (catalog-entries->ax-vec (axl:special-forms-catalog) "name" "doc" "signature")
   "builtins" (catalog-entries->ax-vec (axl:builtins-catalog) "name" "doc" "signature")
   "logic-builtins" (catalog-entries->ax-vec (logic-builtins-catalog) "name" "doc" "signature")
   "dsl-macros" (catalog-entries->ax-vec (axl:dsl-macros-catalog) "name" "doc" "signature")
   "obligation-kinds" (catalog-entries->ax-vec (obligation-kinds-catalog) "kind" "doc")
   "evidence-classes" (catalog-entries->ax-vec (evidence-classes-catalog) "class" "doc")
   "exclusion-categories" (axv:seq->ax-vec (mapcar #'axv:kw axsys:+exclusion-categories+))
   "fault-kinds" (axv:seq->ax-vec (mapcar #'axv:kw axfault:+fault-kinds+))
   "truth-values" (catalog-entries->ax-vec (truth-values-catalog) "truth" "doc")
   "scaffold-templates" (catalog-entries->ax-vec (scaffold-templates-catalog) "template" "doc")
   "cli-commands" (catalog-entries->ax-vec (cli-commands-catalog) "name" "doc" "signature")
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
    ((axv:kw-is verdict-kw nil "operational") 5)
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

(defun project-agent-gate (scenario-or-harness &key (protocol :generic) (max-items 20) redact-pred
                                                    solve-fn z3-version blob-digests)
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
                          missing-obs-vec next-tasks-vec q-claim-count limitations refinements)
        (if (is-v2-harness-p scenario-or-harness)
            (let* ((dec (evaluate-harness scenario-or-harness
                                          :solve-fn solve-fn
                                          :z3-version z3-version
                                          :blob-digests blob-digests))
                   (nxt (next-harness scenario-or-harness
                                      :solve-fn solve-fn
                                      :z3-version z3-version
                                      :blob-digests blob-digests))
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
                      (axv:ax-count q-claims) lims
                      (loop for ob across (axv:ax-vec-items obs-vec)
                            when (axv:kw-is (axv:ax-map-get-kw ob "obligation/kind") nil "finite-refinement")
                              collect (sanitize-untrusted-value
                                       (axv:ax-map-assoc-kw
                                        (axv:ax-map-select-keys (axv:ax-map-get-kw ob "obligation/report")
                                                                '("scope" "observed" "expected" "result" "reason"))
                                        "id" (axv:ax-map-get-kw ob "obligation/id"))
                                       redact-pred counter-box))))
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
        (when refinements
          (setf generic-map (axv:ax-map-assoc-kw
                             generic-map "refinements"
                             (axv:seq->ax-vec (take-at-most refinements max-items)))))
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
