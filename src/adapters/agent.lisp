;;;; Explicit bounded agent adapter (axiom.adapters.agent).
;;;; Supports deterministic :fake script replay and one-shot :process subprocess
;;;; with credential environment scrubbing and worktree path confinement.

(in-package #:axiom.adapters.agent)

(defparameter +credential-substrings+
  '("token" "secret" "password" "credential" "api_key" "api-key" "apikey"
    "private_key" "private-key" "privatekey" "auth"))

(defparameter +credential-prefixes+ '("aws_" "gh_" "github_"))

(defun credential-env-name-p (name)
  (let ((s (cond
             ((stringp name) (axv:str-lower name))
             ((axv:ax-str-p name) (axv:str-lower (axv:ax-str-val name)))
             ((axv:ax-kw-p name) (axv:str-lower (axv:kw-full-name name)))
             (t ""))))
    (and (plusp (length s))
         (or (some (lambda (sub) (search sub s :test #'char=)) +credential-substrings+)
             (some (lambda (pref) (axv:str-starts-with-p s pref)) +credential-prefixes+)))))

(defun scrub-env (env)
  (cond
    ((axv:ax-map-p env)
     (let ((pairs nil))
       (loop for (k . v) across (axv:ax-map-entries env)
             unless (credential-env-name-p k)
               do (push (cons k v) pairs))
       (axv:pairs->ax-map (nreverse pairs))))
    ((listp env)
     (remove-if (lambda (kv) (credential-env-name-p (car kv))) env))
    (t env)))

(defstruct (agent-handle (:conc-name ah-))
  (ok nil)
  (kind nil)
  (id nil)
  (reason nil)
  (script nil)
  (cursor (list 0))
  (worktree nil)
  (timeout-ms 30000)
  (ran (list nil)))

(defun non-blank-str (v)
  (cond
    ((stringp v) (when (axv:non-blank-str-p v) v))
    ((axv:ax-str-p v) (when (axv:non-blank-str-p (axv:ax-str-val v)) (axv:ax-str-val v)))
    (t nil)))

(defun fake-step-ok-p (step)
  (and (axv:ax-map-p step)
       (let ((fk (axv:ax-map-get-kw step "fake/kind")))
         (cond
           ((axv:kw-is fk nil "proposal")
            (axv:ax-map-p (axv:ax-map-get-kw step "fake/proposal")))
           ((axv:kw-is fk nil "adversarial")
            (or (axv:ax-kw-p (axv:ax-map-get-kw step "fake/move"))
                (axv:ax-kw-p (axv:ax-map-get-kw step "fake/adversarial"))))
           ((null fk)
            (or (axv:ax-map-p (axv:ax-map-get-kw step "fake/proposal"))
                (axv:ax-kw-p (axv:ax-map-get-kw step "fake/move"))
                (axv:ax-kw-p (axv:ax-map-get-kw step "fake/adversarial"))))
           (t nil)))))

(defun make-agent (spec)
  (unless (axv:ax-map-p spec)
    (return-from make-agent
      (axv:ax-map-of "agent/ok" axv:+false+ "agent/reason" (axv:kw "malformed"))))
  (let ((kind (axv:ax-map-get-kw spec "agent/kind"))
        (id (axv:ax-map-get-kw spec "agent/id")))
    (unless (non-blank-str id)
      (return-from make-agent
        (axv:ax-map-of "agent/ok" axv:+false+ "agent/reason" (axv:kw "malformed"))))
    (cond
      ((axv:kw-is kind nil "fake")
       (let ((sc (axv:ax-map-get-kw spec "agent/script")))
         (if (and (axv:ax-vec-p sc)
                  (plusp (length (axv:ax-vec-items sc)))
                  (every #'fake-step-ok-p (coerce (axv:ax-vec-items sc) 'list)))
             (let ((h (make-agent-handle :ok t :kind :fake :id id :script (coerce (axv:ax-vec-items sc) 'list))))
               (axv:ax-map-of "agent/ok" axv:+true+
                              "agent/kind" kind
                              "agent/id" id
                              "agent/handle" h))
             (axv:ax-map-of "agent/ok" axv:+false+ "agent/reason" (axv:kw "malformed")))))
      ((axv:kw-is kind nil "process")
       (let* ((wt (axv:ax-map-get-kw spec "agent/worktree"))
              (tm-v (axv:ax-map-get-kw spec "agent/timeout-ms"))
              (wp (when (axv:ax-map-p wt) (non-blank-str (axv:ax-map-get-kw wt "worktree/path")))))
         (if (and wp (axv:pos-int-p tm-v))
             (let ((h (make-agent-handle :ok t :kind :process :id id :worktree wt
                                         :timeout-ms (axv:ax-int-val tm-v))))
               (axv:ax-map-of "agent/ok" axv:+true+
                              "agent/kind" kind
                              "agent/id" id
                              "agent/handle" h))
             (axv:ax-map-of "agent/ok" axv:+false+ "agent/reason" (axv:kw "malformed")))))
      (t
       (axv:ax-map-of "agent/ok" axv:+false+ "agent/reason" (axv:kw "malformed"))))))

(defun valid-process-request-p (req)
  (and (axv:ax-map-p req)
       (let ((argv (axv:ax-map-get-kw req "agent/argv"))
             (env (axv:ax-map-get-kw req "agent/env")))
         (and (or (axv:ax-vec-p argv) (axv:ax-list-p argv))
              (let ((items (if (axv:ax-vec-p argv)
                               (coerce (axv:ax-vec-items argv) 'list)
                               (coerce (axv:ax-list-items argv) 'list))))
                (and (plusp (length items))
                     (every #'non-blank-str items)))
              (or (null env) (axv:ax-nil-p env)
                  (and (axv:ax-map-p env)
                       (loop for (k . v) across (axv:ax-map-entries env)
                             always (and (axv:ax-str-p k) (axv:ax-str-p v)))))))))

(defun valid-proposal-shape-p (val)
  (and (axv:ax-map-p val)
       (let ((acts (axv:ax-map-get-kw val "proposal/actions")))
         (and (or (axv:ax-vec-p acts) (axv:ax-list-p acts))
              (let ((items (if (axv:ax-vec-p acts)
                               (axv:ax-vec-items acts)
                               (axv:ax-list-items acts))))
                (loop for a across items always (axv:ax-map-p a)))))))

(defun find-executable (prog)
  (if (and (plusp (length prog)) (char= (char prog 0) #\/))
      prog
      (or (loop for dir in (axv:str-split (or (sb-ext:posix-getenv "PATH") "/usr/bin:/bin") #\:)
                for cand = (format nil "~A/~A" (string-right-trim "/" dir) prog)
                when (axfs:regular-file-p cand) return cand)
          prog)))

(defun start-agent (agent request)
  (unless (and (axv:ax-map-p agent)
               (eq (axv:ax-map-get-kw agent "agent/ok") axv:+true+)
               (axv:ax-map-p request))
    (return-from start-agent
      (axv:ax-map-of "agent/ok" axv:+false+ "agent/reason" (axv:kw "malformed"))))
  (let* ((h (axv:ax-map-get-kw agent "agent/handle"))
         (aid (when (typep h 'agent-handle) (ah-id h))))
    (unless (typep h 'agent-handle)
      (return-from start-agent
        (axv:ax-map-of "agent/ok" axv:+false+ "agent/reason" (axv:kw "malformed"))))
    (case (ah-kind h)
      (:fake
       (let ((idx (car (ah-cursor h)))
             (sc (ah-script h)))
         (if (>= idx (length sc))
             (axv:ax-map-of "agent/ok" axv:+false+
                            "agent/reason" (axv:kw "script-exhausted")
                            "agent/id" aid)
             (let ((step (nth idx sc)))
               (incf (car (ah-cursor h)))
               (let ((res (axv:ax-map-of "agent/ok" axv:+true+
                                         "agent/id" aid
                                         "agent/proposal" (or (axv:ax-map-get-kw step "fake/proposal")
                                                              axv:+nil+))))
                 (cond
                   ((axv:ax-map-contains-kw? step "fake/move")
                    (setf res (axv:ax-map-assoc-kw res "agent/adversarial"
                                                   (axv:ax-map-get-kw step "fake/move"))))
                   ((axv:ax-map-contains-kw? step "fake/adversarial")
                    (setf res (axv:ax-map-assoc-kw res "agent/adversarial"
                                                   (axv:ax-map-get-kw step "fake/adversarial")))))
                 (axv:ax-map-of
                  "agent/ok" axv:+true+
                  "agent/id" aid
                  "agent/cancel!" (lambda () nil)
                  "agent/wait!" (lambda () res)))))))
      (:process
       (unless (valid-process-request-p request)
         (return-from start-agent
           (axv:ax-map-of "agent/ok" axv:+false+
                          "agent/reason" (axv:kw "malformed")
                          "agent/id" aid)))
       (let* ((wt (ah-worktree h))
              (resolved (axadwt:resolve-path wt ".")))
         (unless (eq (axv:ax-map-get-kw resolved "worktree/ok") axv:+true+)
           (return-from start-agent
             (axv:ax-map-of "agent/ok" axv:+false+
                            "agent/reason" (axv:kw "workdir-escape")
                            "agent/id" aid)))
         (let* ((workdir (axv:ax-str-val (axv:ax-map-get-kw resolved "worktree/path")))
                (argv-raw (axv:ax-map-get-kw request "agent/argv"))
                (argv-strs (map 'list #'axv:ax-str-val
                                (if (axv:ax-vec-p argv-raw)
                                    (axv:ax-vec-items argv-raw)
                                    (axv:ax-list-items argv-raw))))
                (argv-exec (cons (find-executable (first argv-strs)) (rest argv-strs)))
                (req-env (scrub-env (axv:ax-map-get-kw request "agent/env")))
                (base-env (scrub-env (axproc:current-env-alist)))
                (merged-env (copy-list base-env)))
           (when (axv:ax-map-p req-env)
             (loop for (k . v) across (axv:ax-map-entries req-env)
                   for ks = (axv:ax-str-val k)
                   for vs = (axv:ax-str-val v)
                   do (setf merged-env (cons (cons ks vs)
                                             (remove ks merged-env :key #'car :test #'string=)))))
           (handler-case
               (let ((bp (axproc:start-bounded-program
                          argv-exec
                          :cwd workdir
                          :env-alist merged-env
                          :timeout-ms (ah-timeout-ms h)
                          :output-cap-bytes 4194304)))
                 (axv:ax-map-of
                  "agent/ok" axv:+true+
                  "agent/id" aid
                  "agent/cancel!" (lambda () (axproc:cancel-bounded-program bp))
                  "agent/wait!"
                  (lambda ()
                    (let* ((out (axproc:wait-bounded-program bp))
                           (bnd (axproc:run-bound-exceeded out)))
                      (cond
                        ((eq bnd :cancelled)
                         (axv:ax-map-of "agent/ok" axv:+false+
                                        "agent/reason" (axv:kw "cancelled")
                                        "agent/id" aid))
                        ((eq bnd :timeout-seconds)
                         (axv:ax-map-of "agent/ok" axv:+false+
                                        "agent/reason" (axv:kw "timed-out")
                                        "agent/id" aid))
                        (t
                         (handler-case
                             (let* ((txt (axr:decode-strict-utf8! (axproc:run-stdout out)))
                                    (parsed (axr:read-strict-data txt)))
                               (if (valid-proposal-shape-p parsed)
                                   (axv:ax-map-of
                                    "agent/ok" axv:+true+
                                    "agent/id" aid
                                    "agent/proposal" parsed
                                    "agent/exit" (axv:make-ax-int (or (axproc:run-exit out) -1)))
                                   (axv:ax-map-of
                                    "agent/ok" axv:+false+
                                    "agent/reason" (axv:kw "invalid-output")
                                    "agent/id" aid
                                    "agent/exit" (axv:make-ax-int (or (axproc:run-exit out) -1)))))
                           (axv:axiom-error ()
                             (axv:ax-map-of
                              "agent/ok" axv:+false+
                              "agent/reason" (axv:kw "invalid-output")
                              "agent/id" aid
                              "agent/exit" (axv:make-ax-int (or (axproc:run-exit out) -1)))))))))))
             (axv:axiom-error (e)
               (axv:ax-map-of "agent/ok" axv:+false+
                              "agent/reason" (axv:kw "spawn-failed")
                              "agent/id" aid
                              "agent/detail" (axv:make-ax-str (axv:axiom-error-message e))))))))
      (otherwise
       (axv:ax-map-of "agent/ok" axv:+false+ "agent/reason" (axv:kw "malformed"))))))

(defun run-agent (agent request)
  (when (and (axv:ax-map-p agent)
             (eq (axv:ax-map-get-kw agent "agent/ok") axv:+true+)
             (let ((h (axv:ax-map-get-kw agent "agent/handle")))
               (and (typep h 'agent-handle)
                    (eq (ah-kind h) :process)
                    (valid-process-request-p request)
                    (car (ah-ran h)))))
    (let ((h (axv:ax-map-get-kw agent "agent/handle")))
      (return-from run-agent
        (axv:ax-map-of "agent/ok" axv:+false+
                       "agent/reason" (axv:kw "script-exhausted")
                       "agent/id" (ah-id h)))))
  (let ((started (start-agent agent request)))
    (when (and (axv:ax-map-p agent)
               (eq (axv:ax-map-get-kw agent "agent/ok") axv:+true+)
               (eq (axv:ax-map-get-kw started "agent/ok") axv:+true+))
      (let ((h (axv:ax-map-get-kw agent "agent/handle")))
        (when (and (typep h 'agent-handle) (eq (ah-kind h) :process))
          (setf (car (ah-ran h)) t))))
    (let ((wait-fn (and (axv:ax-map-p started)
                        (eq (axv:ax-map-get-kw started "agent/ok") axv:+true+)
                        (axv:ax-map-get-kw started "agent/wait!"))))
      (if (functionp wait-fn)
          (funcall wait-fn)
          started))))
