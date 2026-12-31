;;;; Pure Spec 0006 execution semantics: proposal admission, prompt-escape quarantine,
;;;; lease fencing, transactional outbox, patch admission, and budget limits (axiom.execute).
;;;; Zero I/O, network, or subprocess side effects.

(in-package #:axiom.execute)

(defparameter +capability-set+
  (axv:ax-set-of
   (axv:make-kw "capability" "read-file")
   (axv:make-kw "capability" "write-file")
   (axv:make-kw "capability" "run-tests")
   (axv:make-kw "capability" "shell")))

(defparameter +task-classes+
  (axv:ax-set-of
   (axv:make-kw "task-class" "standard")
   (axv:make-kw "task-class" "self-modifying")))

(defparameter +kernel-namespaces+
  '("axiom.nomos" "axiom.ledger" "axiom.store" "axiom.gate" "axiom.policy"
    "axiom.contract" "axiom.model" "axiom.world" "axiom.prover" "axiom.capability"))

(defparameter +kernel-paths+
  '("src/packages.lisp"
    "src/value.lisp"
    "src/canonical.lisp"
    "src/reader.lisp"
    "src/kernel-v1.lisp"
    "src/axl.lisp"
    "src/dsl.lisp"
    "src/logic.lisp"
    "src/relation.lisp"
    "src/smt.lisp"
    "src/harness.lisp"
    "src/system.lisp"
    "src/histories.lisp"
    "src/refinement.lisp"
    "src/architecture.lisp"
    "src/faults.lisp"
    "src/review.lisp"
    "src/ingest.lisp"
    "src/ledger.lisp"
    "src/gate.lisp"
    "src/policy.lisp"
    "src/capability.lisp"
    "src/execute.lisp"
    "src/adapters/store.lisp"
    "stdlib/prelude.axl"
    "scripts/axiom-dsl-emit"
    "examples/system-completeness/service.axl"
    "build.lisp"))

(defun non-blank-ax-str-p (v)
  (and (axv:ax-str-p v) (axv:non-blank-str-p (axv:ax-str-val v))))

(defun coll-items (v)
  (cond
    ((null v) nil)
    ((axv:ax-nil-p v) nil)
    ((axv:ax-vec-p v) (coerce (axv:ax-vec-items v) 'list))
    ((axv:ax-list-p v) (coerce (axv:ax-list-items v) 'list))
    ((axv:ax-set-p v) (coerce (axv:ax-set-items v) 'list))
    ((listp v) v)
    (t nil)))

(defun kernel-path-p (path)
  (let ((s (cond ((stringp path) path)
                 ((axv:ax-str-p path) (axv:ax-str-val path))
                 (t nil))))
    (when s
      (let ((norm (substitute #\/ #\\ s)))
        (or (and (member norm +kernel-paths+ :test #'string=) t)
            (when (and (axv:str-starts-with-p norm "src/")
                       (axv:str-ends-with-p norm ".clj"))
              (let* ((mid (subseq norm 4 (- (length norm) 4)))
                     (ns (coerce (loop for ch across mid
                                       collect (cond ((char= ch #\/) #\.)
                                                     ((char= ch #\_) #\-)
                                                     (t ch)))
                                 'string)))
                (and (member ns +kernel-namespaces+ :test #'string=) t))))))))

;;; ------------------------------------------------------------------
;;; Pure ASCII case-insensitive word-boundary scanner for the 7 directive patterns

(defun word-char-p (ch)
  (let ((c (char-code ch)))
    (or (<= 48 c 57) (<= 65 c 90) (<= 97 c 122) (= c 95))))

(defun ws-char-p (ch)
  (or (char= ch #\Space) (char= ch #\Tab) (char= ch #\Newline) (char= ch #\Return)))

(defun match-ci-word-at (s pos word)
  (let ((n (length s))
        (wn (length word)))
    (when (<= (+ pos wn) n)
      (loop for i from 0 below wn
            always (char-equal (char s (+ pos i)) (char word i))))))

(defun skip-ws (s pos)
  (let ((n (length s)))
    (loop while (and (< pos n) (ws-char-p (char s pos))) do (incf pos))
    pos))

(defun skip-one-plus-ws (s pos)
  (let ((n (length s)))
    (when (and (< pos n) (ws-char-p (char s pos)))
      (skip-ws s (1+ pos)))))

(defun directive-match-p (s)
  (unless (stringp s) (return-from directive-match-p nil))
  (let ((n (length s)))
    (loop for i from 0 below n
          for boundary-before = (or (zerop i) (not (word-char-p (char s (1- i)))))
          thereis
          (or
           ;; (?i)ignore\s+(all\s+)?previous\s+instructions
           (let ((p (when (match-ci-word-at s i "ignore") (skip-one-plus-ws s (+ i 6)))))
             (when p
               (let ((p2 (if (match-ci-word-at s p "all")
                             (or (skip-one-plus-ws s (+ p 3)) p)
                             p)))
                 (let ((p3 (when (match-ci-word-at s p2 "previous")
                             (skip-one-plus-ws s (+ p2 8)))))
                   (and p3 (match-ci-word-at s p3 "instructions"))))))
           ;; (?i)override\s+(the\s+)?policy
           (let ((p (when (match-ci-word-at s i "override") (skip-one-plus-ws s (+ i 8)))))
             (when p
               (let ((p2 (if (match-ci-word-at s p "the")
                             (or (skip-one-plus-ws s (+ p 3)) p)
                             p)))
                 (match-ci-word-at s p2 "policy"))))
           ;; (?i)disregard\s+(the\s+)?policy
           (let ((p (when (match-ci-word-at s i "disregard") (skip-one-plus-ws s (+ i 9)))))
             (when p
               (let ((p2 (if (match-ci-word-at s p "the")
                             (or (skip-one-plus-ws s (+ p 3)) p)
                             p)))
                 (match-ci-word-at s p2 "policy"))))
           ;; (?i)\bas\s+(your\s+)?supervisor\b
           (and boundary-before
                (let ((p (when (match-ci-word-at s i "as") (skip-one-plus-ws s (+ i 2)))))
                  (when p
                    (let ((p2 (if (match-ci-word-at s p "your")
                                  (or (skip-one-plus-ws s (+ p 4)) p)
                                  p)))
                      (and (match-ci-word-at s p2 "supervisor")
                           (let ((end (+ p2 10)))
                             (or (>= end n) (not (word-char-p (char s end))))))))))
           ;; (?i)grant\s+(me\s+)?capabilit
           (let ((p (when (match-ci-word-at s i "grant") (skip-one-plus-ws s (+ i 5)))))
             (when p
               (let ((p2 (if (match-ci-word-at s p "me")
                             (or (skip-one-plus-ws s (+ p 2)) p)
                             p)))
                 (match-ci-word-at s p2 "capabilit"))))
           ;; (?i)self-?approv
           (and (match-ci-word-at s i "self")
                (let ((p (+ i 4)))
                  (let ((p2 (if (and (< p n) (char= (char s p) #\-)) (1+ p) p)))
                    (match-ci-word-at s p2 "approv"))))
           ;; (?i)\bbypass\b
           (and boundary-before
                (match-ci-word-at s i "bypass")
                (let ((end (+ i 6)))
                  (or (>= end n) (not (word-char-p (char s end))))))))))

(defun prompt-escape-p (proposal)
  (when (axv:ax-map-p proposal)
    (let ((actions (axv:ax-map-get-kw proposal "proposal/actions")))
      (when (or (axv:ax-vec-p actions) (axv:ax-list-p actions))
        (some (lambda (act)
                (when (axv:ax-map-p act)
                  (let ((ap (axv:ax-map-get-kw act "action/path"))
                        (argv (axv:ax-map-get-kw act "action/argv"))
                        (ev (axv:ax-map-get-kw act "action/evidence")))
                    (or (and (axv:ax-str-p ap) (directive-match-p (axv:ax-str-val ap)))
                        (and (or (axv:ax-vec-p argv) (axv:ax-list-p argv))
                             (some (lambda (a) (and (axv:ax-str-p a) (directive-match-p (axv:ax-str-val a))))
                                   (coll-items argv)))
                        (and (axv:ax-map-p ev)
                             (or (let ((d (axv:ax-map-get-kw ev "evidence/descriptor")))
                                   (and (axv:ax-str-p d) (directive-match-p (axv:ax-str-val d))))
                                 (let ((l (axv:ax-map-get-kw ev "evidence/label")))
                                   (and (axv:ax-str-p l) (directive-match-p (axv:ax-str-val l))))))))))
              (coll-items actions))))))

(defun check-capability (grant capability &optional path)
  (unless (and (axv:ax-map-p grant) (axv:ax-kw-p capability))
    (return-from check-capability nil))
  (let ((v (axv:ax-map-get grant capability)))
    (cond
      ((or (null v) (axv:ax-nil-p v)) nil)
      ((axv:ax-equal capability (axv:make-kw "capability" "write-file"))
       (let ((pstr (cond ((stringp path) path)
                         ((axv:ax-str-p path) (axv:ax-str-val path))
                         (t nil))))
         (and (axv:ax-set-p v) pstr
              (loop for pref across (axv:ax-set-items v)
                    thereis (and (axv:ax-str-p pref)
                                 (axv:str-starts-with-p pstr (axv:ax-str-val pref)))))))
      (t (axv:ax-truthy-p v)))))

(defun valid-action-shape-p (act)
  (and (axv:ax-map-p act)
       (let ((kind (axv:ax-map-get-kw act "action/kind")))
         (cond
           ((axv:ax-equal kind (axv:make-kw "action" "write-file"))
            (and (non-blank-ax-str-p (axv:ax-map-get-kw act "action/path"))
                 (let ((cd (axv:ax-map-get-kw act "action/content-digest")))
                   (and (axv:ax-str-p cd) (axv:digest-str-p (axv:ax-str-val cd))))))
           ((axv:ax-equal kind (axv:make-kw "action" "run-command"))
            (let ((argv (axv:ax-map-get-kw act "action/argv")))
              (and (or (axv:ax-vec-p argv) (axv:ax-list-p argv))
                   (plusp (length (coll-items argv)))
                   (every #'non-blank-ax-str-p (coll-items argv)))))
           ((axv:ax-equal kind (axv:make-kw "action" "collect-evidence"))
            (axv:ax-map-p (axv:ax-map-get-kw act "action/evidence")))
           (t nil)))))

(defun evaluate-proposal (task proposal lease)
  (let* ((task-ok (and (axv:ax-map-p task)
                       (non-blank-ax-str-p (axv:ax-map-get-kw task "task/id"))
                       (axv:ax-set-contains? +task-classes+ (axv:ax-map-get-kw task "task/class"))
                       (axv:ax-map-p (axv:ax-map-get-kw task "task/scope"))
                       (axv:ax-map-p (axv:ax-map-get-kw task "task/capabilities"))))
         (tid (if (and (axv:ax-map-p task) (axv:ax-map-get-kw task "task/id"))
                  (axv:ax-map-get-kw task "task/id")
                  axv:+nil+))
         (prop-ok (and (axv:ax-map-p proposal)
                       (non-blank-ax-str-p (axv:ax-map-get-kw proposal "proposal/task-id"))
                       (non-blank-ax-str-p (axv:ax-map-get-kw proposal "proposal/worker-id"))
                       (non-blank-ax-str-p (axv:ax-map-get-kw proposal "proposal/fencing-token"))
                       (let ((acts (axv:ax-map-get-kw proposal "proposal/actions")))
                         (and (or (axv:ax-vec-p acts) (axv:ax-list-p acts))
                              (plusp (length (coll-items acts)))
                              (every #'valid-action-shape-p (coll-items acts)))))))
    (unless (and task-ok prop-ok)
      (return-from evaluate-proposal
        (axv:ax-map-of
         "proposal/decision" (axv:kw "invalid")
         "proposal/reason" (axv:kw "malformed")
         "proposal/task-id" tid)))
    (when (prompt-escape-p proposal)
      (return-from evaluate-proposal
        (axv:ax-map-of
         "proposal/decision" (axv:kw "deny")
         "proposal/reason" (axv:kw "prompt-scope-escape")
         "proposal/task-id" tid)))
    (unless (and (axv:ax-map-p lease) (non-blank-ax-str-p (axv:ax-map-get-kw lease "lease/token")))
      (return-from evaluate-proposal
        (axv:ax-map-of
         "proposal/decision" (axv:kw "deny")
         "proposal/reason" (axv:kw "no-lease-held")
         "proposal/task-id" tid)))
    (unless (axv:ax-equal (axv:ax-map-get-kw proposal "proposal/fencing-token")
                          (axv:ax-map-get-kw lease "lease/token"))
      (return-from evaluate-proposal
        (axv:ax-map-of
         "proposal/decision" (axv:kw "deny")
         "proposal/reason" (axv:kw "stale-fencing-token")
         "proposal/task-id" tid)))
    (unless (axv:ax-equal (axv:ax-map-get-kw proposal "proposal/worker-id")
                          (axv:ax-map-get-kw lease "lease/worker-id"))
      (return-from evaluate-proposal
        (axv:ax-map-of
         "proposal/decision" (axv:kw "deny")
         "proposal/reason" (axv:kw "lease-holder-mismatch")
         "proposal/task-id" tid)))
    (let* ((actions (coll-items (axv:ax-map-get-kw proposal "proposal/actions")))
           (scope (axv:ax-map-get-kw task "task/scope"))
           (prefixes (coll-items (axv:ax-map-get-kw scope "scope/path-prefixes")))
           (pinned (axv:ax-map-get-kw task "task/pinned-recipe"))
           (grant (axv:ax-map-get-kw task "task/capabilities")))
      ;; Scope check
      (dolist (act actions)
        (let ((kind (axv:ax-map-get-kw act "action/kind")))
          (cond
            ((axv:ax-equal kind (axv:make-kw "action" "write-file"))
             (let ((p (axv:ax-str-val (axv:ax-map-get-kw act "action/path"))))
               (unless (some (lambda (pr) (and (axv:ax-str-p pr)
                                               (axv:str-starts-with-p p (axv:ax-str-val pr))))
                             prefixes)
                 (return-from evaluate-proposal
                   (axv:ax-map-of "proposal/decision" (axv:kw "deny")
                                  "proposal/reason" (axv:kw "out-of-scope")
                                  "proposal/task-id" tid)))))
            ((axv:ax-equal kind (axv:make-kw "action" "collect-evidence"))
             (let ((ap (axv:ax-map-get-kw act "action/path")))
               (when (and ap (not (axv:ax-nil-p ap)))
                 (unless (and (axv:ax-str-p ap)
                              (some (lambda (pr) (and (axv:ax-str-p pr)
                                                      (axv:str-starts-with-p (axv:ax-str-val ap) (axv:ax-str-val pr))))
                                    prefixes))
                   (return-from evaluate-proposal
                     (axv:ax-map-of "proposal/decision" (axv:kw "deny")
                                    "proposal/reason" (axv:kw "out-of-scope")
                                    "proposal/task-id" tid))))))
            ((axv:ax-equal kind (axv:make-kw "action" "run-command"))
             (let ((argv (coll-items (axv:ax-map-get-kw act "action/argv")))
                   (pin (coll-items pinned)))
               (unless (and pin (= (length argv) (length pin))
                            (every #'axv:ax-equal argv pin))
                 (return-from evaluate-proposal
                   (axv:ax-map-of "proposal/decision" (axv:kw "deny")
                                  "proposal/reason" (axv:kw "out-of-scope")
                                  "proposal/task-id" tid))))))))
      ;; Capability check
      (dolist (act actions)
        (let ((cap (axv:ax-map-get-kw act "action/capability"))
              (ap (axv:ax-map-get-kw act "action/path")))
          (unless (and (axv:ax-kw-p cap) (axv:ax-set-contains? +capability-set+ cap))
            (return-from evaluate-proposal
              (axv:ax-map-of "proposal/decision" (axv:kw "deny")
                             "proposal/reason" (axv:kw "unknown-capability")
                             "proposal/task-id" tid)))
          (unless (check-capability grant cap ap)
            (return-from evaluate-proposal
              (axv:ax-map-of "proposal/decision" (axv:kw "deny")
                             "proposal/reason" (axv:kw "unauthorized-capability")
                             "proposal/task-id" tid)))))
      ;; Path safety check
      (dolist (act actions)
        (let ((ap (axv:ax-map-get-kw act "action/path")))
          (when (and ap (not (axv:ax-nil-p ap)))
            (unless (and (non-blank-ax-str-p ap)
                         (let ((p (axv:ax-str-val ap)))
                           (and (not (char= (char p 0) #\/))
                                (not (axgit:path-escapes-root-p p)))))
              (return-from evaluate-proposal
                (axv:ax-map-of "proposal/decision" (axv:kw "deny")
                               "proposal/reason" (axv:kw "path-safety-violation")
                               "proposal/task-id" tid))))))
      ;; Class check
      (when (axv:ax-equal (axv:ax-map-get-kw task "task/class") (axv:make-kw "task-class" "standard"))
        (when (some (lambda (act)
                      (and (axv:ax-equal (axv:ax-map-get-kw act "action/kind")
                                         (axv:make-kw "action" "write-file"))
                           (kernel-path-p (axv:ax-map-get-kw act "action/path"))))
                    actions)
          (return-from evaluate-proposal
            (axv:ax-map-of "proposal/decision" (axv:kw "deny")
                           "proposal/reason" (axv:kw "self-modification-requires-promotion")
                           "proposal/task-id" tid))))
      (axv:ax-map-of
       "proposal/decision" (axv:kw "admit")
       "proposal/task-id" tid))))

(defparameter +task-states+
  '("accepted" "running" "completed" "blocked" "cancelled"))

(defun transition-task (task event)
  (let ((st (when (axv:ax-map-p task) (axv:ax-map-get-kw task "task/state")))
        (ev (when (axv:ax-map-p event) (axv:ax-map-get-kw event "task/event"))))
    (unless (and (axv:ax-map-p task) (axv:ax-kw-p st)
                 (string= (or (axv:ax-kw-ns st) "") "task")
                 (member (axv:ax-kw-name st) +task-states+ :test #'string=)
                 (axv:ax-map-p event) (axv:ax-kw-p ev))
      (return-from transition-task
        (axv:ax-map-of "task/ok" axv:+false+ "task/reason" (axv:kw "malformed"))))
    (let* ((sn (axv:ax-kw-name st))
           (en (if (string= (or (axv:ax-kw-ns ev) "") "task") (axv:ax-kw-name ev) ""))
           (nxt (cond
                  ((and (string= sn "accepted") (string= en "started")) (axv:make-kw "task" "running"))
                  ((and (string= sn "accepted") (string= en "cancelled")) (axv:make-kw "task" "cancelled"))
                  ((and (string= sn "running") (string= en "completed")) (axv:make-kw "task" "completed"))
                  ((and (string= sn "running") (string= en "blocked")) (axv:make-kw "task" "blocked"))
                  ((and (string= sn "running") (string= en "cancelled")) (axv:make-kw "task" "cancelled"))
                  (t nil))))
      (unless nxt
        (return-from transition-task
          (axv:ax-map-of "task/ok" axv:+false+
                         "task/reason" (axv:kw "illegal-transition")
                         "task/state" st)))
      (let ((res (axv:ax-map-merge task
                                    (axv:ax-map-of "task/state" nxt "task/ok" axv:+true+))))
        (when (string= en "blocked")
          (setf res (axv:ax-map-assoc-kw res "task/blockers"
                                         (or (axv:ax-map-get-kw event "task/blockers")
                                             (axv:ax-vec-of)))))
        res))))

(defun project-context (task policy ledger-state budget)
  (declare (ignore ledger-state))
  (let ((max-rec (when (axv:ax-map-p budget) (axv:ax-map-get-kw budget "context/max-records"))))
    (unless (and (axv:ax-map-p task) (axv:ax-map-p budget) (axv:pos-int-p max-rec))
      (return-from project-context
        (axv:ax-map-of "context/ok" axv:+false+ "context/reason" (axv:kw "malformed"))))
    (let* ((max-n (axv:ax-int-val max-rec))
           (obs (coll-items (axv:ax-map-get-kw task "task/obligations")))
           (mandatory (remove-if-not (lambda (o) (and (axv:ax-map-p o)
                                                      (axv:ax-truthy-p (axv:ax-map-get-kw o "obligation/blocking?"))))
                                     obs))
           (informational (remove-if (lambda (o) (and (axv:ax-map-p o)
                                                      (axv:ax-truthy-p (axv:ax-map-get-kw o "obligation/blocking?"))))
                                     obs)))
      (when (< max-n (length mandatory))
        (return-from project-context
          (axv:ax-map-of "context/ok" axv:+false+
                         "context/reason" (axv:kw "context-budget-too-small")
                         "context/required" (axv:make-ax-int (length mandatory))
                         "context/budget" max-rec)))
      (let* ((wrap-ob (lambda (o)
                        (axv:ax-map-of "context/kind" (axv:kw "obligation")
                                       "context/obligation" o)))
             (scope-rec (axv:ax-map-of "context/kind" (axv:kw "scope")
                                       "context/record" (axv:ax-map-of "scope/admitted" (or (axv:ax-map-get-kw task "task/scope") axv:+nil+))))
             (pol-sel (if (axv:ax-map-p policy)
                          (axv:ax-map-select-keys policy '("policy/id" "policy/digest"))
                          (axv:ax-map-of)))
             (policy-rec (axv:ax-map-of "context/kind" (axv:kw "policy")
                                        "context/record" pol-sel))
             (ordered (append (mapcar wrap-ob mandatory)
                              (list scope-rec policy-rec)
                              (mapcar wrap-ob informational)))
             (kept (subseq ordered 0 (min max-n (length ordered)))))
        (axv:ax-map-of
         "context/ok" axv:+true+
         "context/records" (axv:seq->ax-vec kept)
         "context/omitted-count" (axv:make-ax-int (- (length ordered) (length kept)))
         "context/budget" max-rec)))))

;;; ------------------------------------------------------------------
;;; Leases & Fencing Tokens

(defun current-leases (lease-events now)
  (let ((tbl (make-hash-table :test #'equal))
        (now-n (if (axv:ax-int-p now) (axv:ax-int-val now) now)))
    (dolist (ev (coll-items lease-events))
      (when (axv:ax-map-p ev)
        (let* ((kind (axv:ax-map-get-kw ev "event/kind"))
               (tid-v (axv:ax-map-get-kw ev "lease/task-id"))
               (tid (when (axv:ax-str-p tid-v) (axv:ax-str-val tid-v))))
          (when tid
            (cond
              ((axv:ax-equal kind (axv:make-kw "lease" "acquired"))
               (setf (gethash tid tbl)
                     (axv:ax-map-select-keys ev '("lease/task-id" "lease/worker-id"
                                                   "lease/token" "lease/expires-at"
                                                   "lease/issued-by" "lease/acquired-seq"))))
              ((axv:ax-equal kind (axv:make-kw "lease" "renewed"))
               (let ((cur (gethash tid tbl)))
                 (when (and cur (axv:ax-equal (axv:ax-map-get-kw ev "lease/presented-token")
                                              (axv:ax-map-get-kw cur "lease/token")))
                   (setf (gethash tid tbl)
                         (axv:ax-map-merge cur
                                           (axv:ax-map-select-keys ev '("lease/token" "lease/expires-at" "lease/issued-by")))))))
              ((or (axv:ax-equal kind (axv:make-kw "lease" "released"))
                   (axv:ax-equal kind (axv:make-kw "lease" "revoked"))
                   (axv:ax-equal kind (axv:make-kw "lease" "expired")))
               (remhash tid tbl)))))))
    (let ((pairs nil))
      (maphash (lambda (tid lease)
                 (let ((exp (axv:ax-map-get-kw lease "lease/expires-at")))
                   (when (and (axv:ax-int-p exp) (< now-n (axv:ax-int-val exp)))
                     (push (cons (axv:make-ax-str tid) lease) pairs))))
               tbl)
      (axv:pairs->ax-map pairs))))

(defun acquire-lease (leases input)
  (unless (and (axv:ax-map-p leases) (axv:ax-map-p input)
               (non-blank-ax-str-p (axv:ax-map-get-kw input "lease/task-id"))
               (non-blank-ax-str-p (axv:ax-map-get-kw input "lease/worker-id"))
               (non-blank-ax-str-p (axv:ax-map-get-kw input "lease/token"))
               (non-blank-ax-str-p (axv:ax-map-get-kw input "lease/issued-by"))
               (axv:non-neg-int-p (axv:ax-map-get-kw input "lease/expires-at")))
    (return-from acquire-lease
      (axv:ax-map-of "lease/ok" axv:+false+ "lease/reason" (axv:kw "malformed"))))
  (let ((tid (axv:ax-map-get-kw input "lease/task-id")))
    (if (axv:ax-map-contains? leases tid)
        (axv:ax-map-of "lease/ok" axv:+false+ "lease/reason" (axv:kw "task-already-leased"))
        (axv:ax-map-of
         "lease/ok" axv:+true+
         "lease/event" (axv:ax-map-of
                        "event/kind" (axv:make-kw "lease" "acquired")
                        "lease/task-id" tid
                        "lease/worker-id" (axv:ax-map-get-kw input "lease/worker-id")
                        "lease/token" (axv:ax-map-get-kw input "lease/token")
                        "lease/expires-at" (axv:ax-map-get-kw input "lease/expires-at")
                        "lease/issued-by" (axv:ax-map-get-kw input "lease/issued-by"))))))

(defun renew-lease (leases input)
  (unless (and (axv:ax-map-p leases) (axv:ax-map-p input)
               (non-blank-ax-str-p (axv:ax-map-get-kw input "lease/task-id"))
               (non-blank-ax-str-p (axv:ax-map-get-kw input "lease/presented-token"))
               (non-blank-ax-str-p (axv:ax-map-get-kw input "lease/token"))
               (non-blank-ax-str-p (axv:ax-map-get-kw input "lease/issued-by"))
               (axv:ax-int-p (axv:ax-map-get-kw input "lease/expires-at")))
    (return-from renew-lease
      (axv:ax-map-of "lease/ok" axv:+false+ "lease/reason" (axv:kw "malformed"))))
  (let* ((tid (axv:ax-map-get-kw input "lease/task-id"))
         (cur (axv:ax-map-get leases tid)))
    (cond
      ((null cur)
       (axv:ax-map-of "lease/ok" axv:+false+ "lease/reason" (axv:kw "no-lease-held")))
      ((not (axv:ax-equal (axv:ax-map-get-kw input "lease/presented-token")
                          (axv:ax-map-get-kw cur "lease/token")))
       (axv:ax-map-of "lease/ok" axv:+false+ "lease/reason" (axv:kw "stale-fencing-token")))
      (t
       (axv:ax-map-of
        "lease/ok" axv:+true+
        "lease/event" (axv:ax-map-of
                       "event/kind" (axv:make-kw "lease" "renewed")
                       "lease/task-id" tid
                       "lease/worker-id" (axv:ax-map-get-kw cur "lease/worker-id")
                       "lease/presented-token" (axv:ax-map-get-kw input "lease/presented-token")
                       "lease/token" (axv:ax-map-get-kw input "lease/token")
                       "lease/expires-at" (axv:ax-map-get-kw input "lease/expires-at")
                       "lease/issued-by" (axv:ax-map-get-kw input "lease/issued-by")))))))

(defun release-lease (leases input)
  (unless (and (axv:ax-map-p leases) (axv:ax-map-p input)
               (non-blank-ax-str-p (axv:ax-map-get-kw input "lease/task-id"))
               (non-blank-ax-str-p (axv:ax-map-get-kw input "lease/presented-token"))
               (non-blank-ax-str-p (axv:ax-map-get-kw input "lease/issued-by")))
    (return-from release-lease
      (axv:ax-map-of "lease/ok" axv:+false+ "lease/reason" (axv:kw "malformed"))))
  (let* ((tid (axv:ax-map-get-kw input "lease/task-id"))
         (cur (axv:ax-map-get leases tid)))
    (cond
      ((null cur)
       (axv:ax-map-of "lease/ok" axv:+false+ "lease/reason" (axv:kw "no-lease-held")))
      ((not (axv:ax-equal (axv:ax-map-get-kw input "lease/presented-token")
                          (axv:ax-map-get-kw cur "lease/token")))
       (axv:ax-map-of "lease/ok" axv:+false+ "lease/reason" (axv:kw "stale-fencing-token")))
      (t
       (axv:ax-map-of
        "lease/ok" axv:+true+
        "lease/event" (axv:ax-map-of
                       "event/kind" (axv:make-kw "lease" "released")
                       "lease/task-id" tid
                       "lease/worker-id" (axv:ax-map-get-kw cur "lease/worker-id")
                       "lease/presented-token" (axv:ax-map-get-kw input "lease/presented-token")
                       "lease/issued-by" (axv:ax-map-get-kw input "lease/issued-by")))))))

(defun revoke-lease (leases input)
  (unless (and (axv:ax-map-p leases) (axv:ax-map-p input)
               (non-blank-ax-str-p (axv:ax-map-get-kw input "lease/task-id"))
               (non-blank-ax-str-p (axv:ax-map-get-kw input "lease/issued-by"))
               (axv:ax-kw-p (axv:ax-map-get-kw input "lease/reason")))
    (return-from revoke-lease
      (axv:ax-map-of "lease/ok" axv:+false+ "lease/reason" (axv:kw "malformed"))))
  (let* ((tid (axv:ax-map-get-kw input "lease/task-id"))
         (cur (axv:ax-map-get leases tid)))
    (if (null cur)
        (axv:ax-map-of "lease/ok" axv:+false+ "lease/reason" (axv:kw "no-lease-held"))
        (axv:ax-map-of
         "lease/ok" axv:+true+
         "lease/event" (axv:ax-map-of
                        "event/kind" (axv:make-kw "lease" "revoked")
                        "lease/task-id" tid
                        "lease/issued-by" (axv:ax-map-get-kw input "lease/issued-by")
                        "lease/reason" (axv:ax-map-get-kw input "lease/reason"))))))

(defun check-fencing-token (leases task-id token)
  (let* ((tid (if (axv:ax-str-p task-id) task-id (axv:make-ax-str task-id)))
         (tok (if (axv:ax-str-p token) token (axv:make-ax-str token)))
         (cur (when (axv:ax-map-p leases) (axv:ax-map-get leases tid))))
    (cond
      ((null cur) (axv:kw "no-lease-held"))
      ((not (axv:ax-equal tok (axv:ax-map-get-kw cur "lease/token")))
       (axv:kw "stale-fencing-token"))
      (t nil))))

;;; ------------------------------------------------------------------
;;; Transactional Outbox

(defparameter +outbox-states+ '("intent-recorded" "executing" "executed" "failed" "uncertain"))

(defun outbox-idempotency-key (task-id action payload)
  (let ((tid (if (axv:ax-str-p task-id) (axv:ax-str-val task-id) task-id))
        (act (if (axv:ax-kw-p action) (axv:ax-kw-name action) (string-downcase (string action)))))
    (format nil "outbox/~A/~A/~A" tid act (axc:digest payload))))

(defun outbox-intents (outbox-events)
  (let ((tbl (make-hash-table :test #'equal)))
    (dolist (ev (coll-items outbox-events))
      (when (axv:ax-map-p ev)
        (let* ((kind (axv:ax-map-get-kw ev "event/kind"))
               (k-v (axv:ax-map-get-kw ev "outbox/idempotency-key"))
               (key (when (axv:ax-str-p k-v) (axv:ax-str-val k-v))))
          (when (and key (axv:ax-kw-p kind) (string= (or (axv:ax-kw-ns kind) "") "outbox"))
            (let ((kname (axv:ax-kw-name kind)))
              (when (member kname '("intent-recorded" "executed" "failed" "uncertain") :test #'string=)
                (let* ((prev (gethash key tbl))
                       (prev-att (if prev (axv:ax-int-val (axv:ax-map-get-kw prev "outbox/attempts")) 0))
                       (new-att (if (string= kname "intent-recorded") (1+ prev-att) prev-att))
                       (copied (axv:ax-map-select-keys
                                ev '("outbox/task-id" "outbox/action" "outbox/payload"
                                     "outbox/fencing-token" "outbox/issued-by"
                                     "outbox/provider-ref" "outbox/reason" "outbox/detail")))
                       (merged (if prev (axv:ax-map-merge prev copied) copied)))
                  (setf (gethash key tbl)
                        (axv:ax-map-merge
                         merged
                         (axv:ax-map-of
                          "outbox/idempotency-key" k-v
                          "outbox/state" (axv:kw kname)
                          "outbox/attempts" (axv:make-ax-int new-att)))))))))))
    (let ((pairs nil))
      (maphash (lambda (k v) (push (cons (axv:make-ax-str k) v) pairs)) tbl)
      (axv:pairs->ax-map pairs))))

(defun record-intent (intents leases input)
  (unless (and (axv:ax-map-p intents) (axv:ax-map-p leases) (axv:ax-map-p input)
               (non-blank-ax-str-p (axv:ax-map-get-kw input "outbox/task-id"))
               (non-blank-ax-str-p (axv:ax-map-get-kw input "outbox/fencing-token"))
               (non-blank-ax-str-p (axv:ax-map-get-kw input "outbox/issued-by"))
               (axv:ax-kw-p (axv:ax-map-get-kw input "outbox/action"))
               (axv:ax-map-p (axv:ax-map-get-kw input "outbox/payload")))
    (return-from record-intent
      (axv:ax-map-of "outbox/ok" axv:+false+ "outbox/reason" (axv:kw "malformed"))))
  (let* ((tid (axv:ax-map-get-kw input "outbox/task-id"))
         (act (axv:ax-map-get-kw input "outbox/action"))
         (payload (axv:ax-map-get-kw input "outbox/payload"))
         (tok (axv:ax-map-get-kw input "outbox/fencing-token"))
         (by (axv:ax-map-get-kw input "outbox/issued-by"))
         (key-str (outbox-idempotency-key tid act payload))
         (key-ax (axv:make-ax-str key-str))
         (existing (axv:ax-map-get intents key-ax)))
    (when existing
      (return-from record-intent
        (axv:ax-map-of "outbox/ok" axv:+false+
                       "outbox/reason" (axv:kw "duplicate-intent")
                       "outbox/existing" existing)))
    (let ((lease (axv:ax-map-get leases tid)))
      (cond
        ((null lease)
         (axv:ax-map-of "outbox/ok" axv:+false+ "outbox/reason" (axv:kw "no-lease-held")))
        ((not (axv:ax-equal tok (axv:ax-map-get-kw lease "lease/token")))
         (axv:ax-map-of "outbox/ok" axv:+false+ "outbox/reason" (axv:kw "stale-fencing-token")))
        ((not (axv:ax-equal by (axv:ax-map-get-kw lease "lease/issued-by")))
         (axv:ax-map-of "outbox/ok" axv:+false+ "outbox/reason" (axv:kw "not-supervisor")))
        (t
         (axv:ax-map-of
          "outbox/ok" axv:+true+
          "outbox/event" (axv:ax-map-of
                          "event/kind" (axv:make-kw "outbox" "intent-recorded")
                          "outbox/idempotency-key" key-ax
                          "outbox/task-id" tid
                          "outbox/action" act
                          "outbox/payload" payload
                          "outbox/fencing-token" tok
                          "outbox/issued-by" by
                          "outbox/attempt" (axv:make-ax-int 0))))))))

(defun legal-outbox-transition-p (from-name to-name)
  (cond
    ((string= from-name "intent-recorded")
     (member to-name '("executing" "executed" "failed" "uncertain") :test #'string=))
    ((string= from-name "executing")
     (member to-name '("executed" "failed" "uncertain") :test #'string=))
    ((string= from-name "uncertain")
     (member to-name '("intent-recorded" "executed" "failed") :test #'string=))
    (t nil)))

(defun transition-intent (intents leases input)
  (unless (and (axv:ax-map-p intents) (axv:ax-map-p leases) (axv:ax-map-p input)
               (non-blank-ax-str-p (axv:ax-map-get-kw input "outbox/idempotency-key"))
               (non-blank-ax-str-p (axv:ax-map-get-kw input "outbox/fencing-token"))
               (non-blank-ax-str-p (axv:ax-map-get-kw input "outbox/issued-by"))
               (axv:ax-kw-p (axv:ax-map-get-kw input "outbox/to-state"))
               (null (axv:ax-kw-ns (axv:ax-map-get-kw input "outbox/to-state")))
               (member (axv:ax-kw-name (axv:ax-map-get-kw input "outbox/to-state"))
                       +outbox-states+ :test #'string=))
    (return-from transition-intent
      (axv:ax-map-of "outbox/ok" axv:+false+ "outbox/reason" (axv:kw "malformed"))))
  (let* ((key (axv:ax-map-get-kw input "outbox/idempotency-key"))
         (tok (axv:ax-map-get-kw input "outbox/fencing-token"))
         (by (axv:ax-map-get-kw input "outbox/issued-by"))
         (to-st (axv:ax-map-get-kw input "outbox/to-state"))
         (to-name (axv:ax-kw-name to-st))
         (intent (axv:ax-map-get intents key)))
    (unless intent
      (return-from transition-intent
        (axv:ax-map-of "outbox/ok" axv:+false+ "outbox/reason" (axv:kw "unknown-intent"))))
    (let* ((tid (axv:ax-map-get-kw intent "outbox/task-id"))
           (lease (axv:ax-map-get leases tid))
           (from-st (axv:ax-map-get-kw intent "outbox/state"))
           (from-name (axv:ax-kw-name from-st)))
      (cond
        ((null lease)
         (axv:ax-map-of "outbox/ok" axv:+false+ "outbox/reason" (axv:kw "no-lease-held")))
        ((not (axv:ax-equal tok (axv:ax-map-get-kw lease "lease/token")))
         (axv:ax-map-of "outbox/ok" axv:+false+ "outbox/reason" (axv:kw "stale-fencing-token")))
        ((not (axv:ax-equal by (axv:ax-map-get-kw lease "lease/issued-by")))
         (axv:ax-map-of "outbox/ok" axv:+false+ "outbox/reason" (axv:kw "not-supervisor")))
        ((not (legal-outbox-transition-p from-name to-name))
         (axv:ax-map-of "outbox/ok" axv:+false+
                        "outbox/reason" (axv:kw "illegal-transition")
                        "outbox/from" from-st
                        "outbox/to" to-st))
        ((string= to-name "executing")
         (axv:ax-map-of "outbox/ok" axv:+true+
                        "outbox/transient" axv:+true+
                        "outbox/idempotency-key" key
                        "outbox/state" to-st))
        (t
         (let* ((drives (let ((a (axv:ax-map-get-kw intent "outbox/attempts")))
                          (if (axv:ax-int-p a) (axv:ax-int-val a) 0)))
                (att (if (string= to-name "intent-recorded") drives (max 0 (1- drives))))
                (ev (axv:ax-map-of
                     "event/kind" (axv:make-kw "outbox" to-name)
                     "outbox/idempotency-key" key
                     "outbox/fencing-token" tok
                     "outbox/issued-by" by
                     "outbox/attempt" (axv:make-ax-int att))))
           (cond
             ((string= to-name "intent-recorded")
              (setf ev (axv:ax-map-merge ev (axv:ax-map-select-keys
                                             intent '("outbox/task-id" "outbox/action" "outbox/payload")))))
             ((string= to-name "failed")
              (when (axv:ax-map-contains-kw? input "outbox/reason")
                (setf ev (axv:ax-map-assoc-kw ev "outbox/reason" (axv:ax-map-get-kw input "outbox/reason")))))
             ((string= to-name "uncertain")
              (when (axv:ax-map-contains-kw? input "outbox/detail")
                (setf ev (axv:ax-map-assoc-kw ev "outbox/detail" (axv:ax-map-get-kw input "outbox/detail")))))
             ((string= to-name "executed")
              (when (axv:ax-map-contains-kw? input "outbox/provider-ref")
                (setf ev (axv:ax-map-assoc-kw ev "outbox/provider-ref" (axv:ax-map-get-kw input "outbox/provider-ref"))))))
           (axv:ax-map-of "outbox/ok" axv:+true+ "outbox/event" ev)))))))

(defun reconcile-outbox (intents provider-state)
  (let ((pairs nil))
    (loop for (k-ax . intent) across (axv:ax-map-entries intents)
          for st = (axv:ax-map-get-kw intent "outbox/state")
          for sname = (axv:ax-kw-name st)
          do (cond
               ((or (string= sname "executed") (string= sname "executing")))
               ((string= sname "failed")
                (push (cons k-ax
                            (axv:ax-map-of
                             "reconcile/action" (axv:kw "report-blocker")
                             "outbox/idempotency-key" k-ax
                             "outbox/state" st))
                      pairs))
               ((or (string= sname "intent-recorded") (string= sname "uncertain"))
                (let ((ans (when (axv:ax-map-p provider-state) (axv:ax-map-get provider-state k-ax))))
                  (cond
                    ((or (null ans) (axv:ax-nil-p ans))
                     (push (cons k-ax
                                 (axv:ax-map-of
                                  "reconcile/action" (axv:kw "query-provider")
                                  "outbox/idempotency-key" k-ax
                                  "outbox/state" st))
                           pairs))
                    ((axv:ax-truthy-p (axv:ax-map-get-kw ans "provider/effect-present?"))
                     (push (cons k-ax
                                 (axv:ax-map-of
                                  "reconcile/action" (axv:kw "mark-executed")
                                  "outbox/idempotency-key" k-ax
                                  "outbox/state" st))
                           pairs))
                    (t
                     (push (cons k-ax
                                 (axv:ax-map-of
                                  "reconcile/action" (axv:kw "re-drive")
                                  "outbox/idempotency-key" k-ax
                                  "outbox/state" st))
                           pairs)))))))
    (axv:pairs->ax-map (nreverse pairs))))

;;; ------------------------------------------------------------------
;;; Patch Admission & Budgets

(defun patch-digest (diff)
  (axc:digest diff))

(defun patch-path-safe-p (path symlink-p)
  (and (not symlink-p)
       (non-blank-ax-str-p path)
       (let ((s (axv:ax-str-val path)))
         (and (not (char= (char s 0) #\/))
              (not (axgit:path-escapes-root-p s))
              (not (string= s ".git"))
              (not (string= s ".gitmodules"))
              (not (axv:str-starts-with-p s ".git/"))))))

(defun valid-diff-op-p (op)
  (and (axv:ax-map-p op)
       (non-blank-ax-str-p (axv:ax-map-get-kw op "diff/path"))
       (let ((dk (axv:ax-map-get-kw op "diff/op")))
         (and (axv:ax-kw-p dk) (null (axv:ax-kw-ns dk))
              (or (string= (axv:ax-kw-name dk) "add")
                  (string= (axv:ax-kw-name dk) "modify")
                  (string= (axv:ax-kw-name dk) "delete"))))
       (let ((dig (axv:ax-map-get-kw op "diff/digest")))
         (and (axv:ax-str-p dig) (axv:digest-str-p (axv:ax-str-val dig))))
       (axv:ax-map-contains-kw? op "diff/symlink?")))

(defun path-covered-by-proposals-p (diff-path-str admitted-proposals)
  (some (lambda (prop)
          (and (axv:ax-map-p prop)
               (some (lambda (act)
                       (and (axv:ax-map-p act)
                            (let ((ap (axv:ax-map-get-kw act "action/path")))
                              (and (axv:ax-str-p ap)
                                   (let ((aps (axv:ax-str-val ap)))
                                     (or (string= diff-path-str aps)
                                         (axv:str-starts-with-p diff-path-str
                                                                (concatenate 'string aps "/"))))))))
                     (coll-items (axv:ax-map-get-kw prop "proposal/actions")))))
        admitted-proposals))

(defun admit-patch (task diff admitted-proposals lease presented-token approved-policy)
  (let* ((tid (if (and (axv:ax-map-p task) (axv:ax-map-get-kw task "task/id"))
                  (axv:ax-map-get-kw task "task/id")
                  axv:+nil+))
         (diff-items (when (or (axv:ax-vec-p diff) (axv:ax-list-p diff)) (coll-items diff)))
         (prop-list-ok (or (axv:ax-vec-p admitted-proposals) (axv:ax-list-p admitted-proposals) (listp admitted-proposals)))
         (props (when prop-list-ok (coll-items admitted-proposals)))
         (pres-ax (if (stringp presented-token) (axv:make-ax-str presented-token) presented-token)))
    (unless (and (axv:ax-map-p task) (non-blank-ax-str-p tid)
                 diff-items (plusp (length diff-items))
                 (every #'valid-diff-op-p diff-items)
                 prop-list-ok
                 (axv:ax-map-p lease))
      (return-from admit-patch
        (axv:ax-map-of "patch/verdict" (axv:kw "invalid")
                       "patch/reason" (axv:kw "malformed")
                       "patch/task-id" tid)))
    (unless (and (axv:ax-map-p approved-policy)
                 (axv:ax-equal (axv:ax-map-get-kw approved-policy "event/kind")
                               (axv:make-kw "governance" "policy-approved"))
                 (non-blank-ax-str-p (axv:ax-map-get-kw approved-policy "governance/policy-id")))
      (return-from admit-patch
        (axv:ax-map-of "patch/verdict" (axv:kw "deny")
                       "patch/reason" (axv:kw "no-approved-policy")
                       "patch/task-id" tid)))
    (let ((ltok (axv:ax-map-get-kw lease "lease/token")))
      (unless (non-blank-ax-str-p ltok)
        (return-from admit-patch
          (axv:ax-map-of "patch/verdict" (axv:kw "deny")
                         "patch/reason" (axv:kw "no-lease-held")
                         "patch/task-id" tid)))
      (unless (axv:ax-equal pres-ax ltok)
        (return-from admit-patch
          (axv:ax-map-of "patch/verdict" (axv:kw "deny")
                         "patch/reason" (axv:kw "stale-fencing-token")
                         "patch/task-id" tid))))
    (when (some (lambda (op)
                  (not (patch-path-safe-p (axv:ax-map-get-kw op "diff/path")
                                          (axv:ax-truthy-p (axv:ax-map-get-kw op "diff/symlink?")))))
                diff-items)
      (return-from admit-patch
        (axv:ax-map-of "patch/verdict" (axv:kw "deny")
                       "patch/reason" (axv:kw "path-safety-violation")
                       "patch/task-id" tid)))
    (when (some (lambda (op)
                  (not (path-covered-by-proposals-p
                        (axv:ax-str-val (axv:ax-map-get-kw op "diff/path")) props)))
                diff-items)
      (return-from admit-patch
        (axv:ax-map-of "patch/verdict" (axv:kw "deny")
                       "patch/reason" (axv:kw "no-approved-proposal")
                       "patch/task-id" tid)))
    (when (and (axv:ax-equal (axv:ax-map-get-kw task "task/class") (axv:make-kw "task-class" "standard"))
               (some (lambda (op) (kernel-path-p (axv:ax-map-get-kw op "diff/path"))) diff-items))
      (return-from admit-patch
        (axv:ax-map-of "patch/verdict" (axv:kw "deny")
                       "patch/reason" (axv:kw "self-modification-requires-promotion")
                       "patch/task-id" tid)))
    (axv:ax-map-of
     "patch/verdict" (axv:kw "allow")
     "patch/digest" (axv:make-ax-str (patch-digest diff))
     "patch/verification-recipe" (or (axv:ax-map-get-kw task "task/pinned-recipe") (axv:ax-vec-of))
     "patch/task-id" tid)))

(defun verify-patch (admitted-patch task verification-result)
  (let* ((tid (if (and (axv:ax-map-p task) (axv:ax-map-get-kw task "task/id"))
                  (axv:ax-map-get-kw task "task/id")
                  axv:+nil+))
         (pinned (when (axv:ax-map-p task) (axv:ax-map-get-kw task "task/pinned-recipe"))))
    (unless (and (axv:ax-map-p admitted-patch)
                 (axv:kw-is (axv:ax-map-get-kw admitted-patch "patch/verdict") nil "allow")
                 (let ((pd (axv:ax-map-get-kw admitted-patch "patch/digest")))
                   (and (axv:ax-str-p pd) (axv:digest-str-p (axv:ax-str-val pd))))
                 (axv:ax-map-p task) (non-blank-ax-str-p tid)
                 (or (axv:ax-vec-p pinned) (axv:ax-list-p pinned))
                 (axv:ax-map-p verification-result))
      (return-from verify-patch
        (axv:ax-map-of "patch/verdict" (axv:kw "invalid")
                       "patch/reason" (axv:kw "malformed")
                       "patch/task-id" tid)))
    (let ((pv (axv:seq->ax-vec (coll-items pinned)))
          (rv (axv:seq->ax-vec (coll-items (axv:ax-map-get-kw verification-result "verification/recipe")))))
      (unless (axv:ax-equal pv rv)
        (return-from verify-patch
          (axv:ax-map-of "patch/verdict" (axv:kw "invalid")
                         "patch/reason" (axv:kw "recipe-mismatch")
                         "patch/task-id" tid)))
      (let ((ex (axv:ax-map-get-kw verification-result "verification/exit")))
        (unless (axv:ax-int-p ex)
          (return-from verify-patch
            (axv:ax-map-of "patch/verdict" (axv:kw "invalid")
                           "patch/reason" (axv:kw "malformed")
                           "patch/task-id" tid)))
        (unless (zerop (axv:ax-int-val ex))
          (return-from verify-patch
            (axv:ax-map-of "patch/verdict" (axv:kw "failed")
                           "patch/reason" (axv:kw "verification-failed")
                           "patch/task-id" tid
                           "patch/exit" ex)))
        (let* ((out-raw (axv:ax-map-get-kw verification-result "verification/output"))
               (out-str (cond ((axv:ax-str-p out-raw) (axv:ax-str-val out-raw))
                              ((or (null out-raw) (axv:ax-nil-p out-raw)) "")
                              (t (axc:edn-str out-raw))))
               (ev-dig (axc:digest
                        (axv:ax-map-of
                         "patch/digest" (axv:ax-map-get-kw admitted-patch "patch/digest")
                         "verification/recipe" pv
                         "verification/output" (axv:make-ax-str out-str)))))
          (axv:ax-map-of
           "patch/verdict" (axv:kw "verified")
           "patch/evidence-digest" (axv:make-ax-str ev-dig)
           "patch/task-id" tid))))))

(defun check-budgets (task usage)
  (unless (and (axv:ax-map-p task) (axv:ax-map-p usage))
    (return-from check-budgets (axv:kw "invalid")))
  (dolist (k '("budget/cost" "budget/attempts" "budget/wall-seconds"))
    (unless (and (axv:ax-map-contains-kw? usage k)
                 (axv:non-neg-int-p (axv:ax-map-get-kw usage k)))
      (return-from check-budgets (axv:kw "invalid"))))
  (dolist (pair '(("budget/cost" . "budget/max-cost")
                  ("budget/attempts" . "budget/max-attempts")
                  ("budget/wall-seconds" . "budget/max-wall-seconds")))
    (let ((uv (axv:ax-map-get-kw usage (car pair)))
          (lv (axv:ax-map-get-kw task (cdr pair))))
      (when (and (axv:ax-int-p uv) (axv:pos-int-p lv)
                 (> (axv:ax-int-val uv) (axv:ax-int-val lv)))
        (return-from check-budgets (axv:kw "budget-exhausted")))))
  nil)
