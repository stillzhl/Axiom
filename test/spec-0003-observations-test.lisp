;;;; Spec 0003 Git Observations, Artifacts, Evidence Ledger & Bounded Runner Tests
;;;; (ported from git_test.clj, artifacts_test.clj, observations_test.clj, runner_test.clj).

(in-package #:axiom.test)

(defun init-temp-git-repo (dir)
  (run-git dir "init" "-b" "main")
  (run-git dir "config" "user.name" "Synth Tester")
  (run-git dir "config" "user.email" "synth@example.test")
  (ensure-directories-exist (concatenate 'string dir "/src/"))
  (axfs:write-file-utf8 (concatenate 'string dir "/src/a.txt") "hello\n")
  (axfs:write-file-utf8 (concatenate 'string dir "/src/b.txt") "world\n")
  (run-git dir "add" ".")
  (run-git dir "commit" "-m" "initial"))

(deftest spec0003-pure-git-semantics
  (assert-true (axgit:path-escapes-root-p "../outside"))
  (assert-true (axgit:path-escapes-root-p "a/../../outside"))
  (assert-false (axgit:path-escapes-root-p "a/b/../c"))
  (let ((esc (axgit:classify-symlink-target "src" "../../etc/passwd"))
        (abs (axgit:classify-symlink-target "src" "/etc/passwd"))
        (safe (axgit:classify-symlink-target "src" "./other.txt")))
    (assert-ax-equal (k "unsafe") (axv:ax-map-get-kw esc "path/kind"))
    (assert-ax-equal (k "escapes-worktree") (axv:ax-map-get-kw esc "path/unsafe-reason"))
    (assert-ax-equal (k "unsafe") (axv:ax-map-get-kw abs "path/kind"))
    (assert-ax-equal (k "symlink") (axv:ax-map-get-kw safe "path/kind")))
  (assert-ax-equal (k "file") (axgit:path-kind-from-mode "100644"))
  (assert-ax-equal (k "symlink") (axgit:path-kind-from-mode "120000"))
  (assert-ax-equal (k "submodule") (axgit:path-kind-from-mode "160000"))
  (assert-ax-equal (k "added") (axgit:change-kind-from-status "A"))
  (assert-ax-equal (k "modified") (axgit:change-kind-from-status "M"))
  (assert-ax-equal (k "deleted") (axgit:change-kind-from-status "D"))
  (assert-ax-equal (k "renamed") (axgit:change-kind-from-status "R100"))
  ;; Forged producer rejected in validate-observation!
  (with-temp-dir (repo "axiom-git-pure-")
    (init-temp-git-repo repo)
    (let* ((base (axadgit:current-commit-sha repo))
           (obs (axadgit:observe! (m "repo" (s repo) "base" (s base))))
           (forged (ax-assoc-in obs '("producer" "producer/id") (s "agent-impostor"))))
      (assert-axiom-error (:invalid) (axgit:validate-observation! forged)))))

(deftest spec0003-git-adapter-real-repo-dirty-symlink-and-errors
  (with-temp-dir (repo "axiom-git-ad-")
    (init-temp-git-repo repo)
    (let ((base-sha (axadgit:current-commit-sha repo)))
      (assert-true (axv:sha40-str-p base-sha))
      ;; Modify, add, delete, and commit
      (axfs:write-file-utf8 (concatenate 'string repo "/src/a.txt") "hello v2\n")
      (axfs:write-file-utf8 (concatenate 'string repo "/src/c.txt") "added\n")
      (delete-file (concatenate 'string repo "/src/b.txt"))
      (sb-posix:symlink "../../escape" (concatenate 'string repo "/src/esc-link"))
      (run-git repo "add" "-A")
      (run-git repo "commit" "-m" "changes with symlink")
      (let* ((obs (axadgit:observe! (m "repo" (s repo) "base" (s base-sha))))
             (val (axv:ax-map-get-kw obs "value"))
             (chgs (ax-get-in* val '("changes" "changes"))))
        (assert-ax-equal (k "complete") (axv:ax-map-get-kw obs "observation/status"))
        (assert-ax-equal axv:+true+ (axv:ax-map-get-kw val "git/clean?"))
        ;; Escaping symlink classified as :unsafe with :escapes-worktree
        (let ((link-entry (find-if (lambda (c)
                                     (equal "src/esc-link"
                                            (let ((np (axv:ax-map-get-kw c "change/new-path")))
                                              (when (axv:ax-str-p np) (axv:ax-str-val np)))))
                                   (coerce (axv:ax-vec-items chgs) 'list))))
          (assert-true link-entry "symlink entry present")
          (assert-ax-equal (k "unsafe") (axv:ax-map-get-kw link-entry "path/kind"))
          (assert-ax-equal (k "escapes-worktree") (axv:ax-map-get-kw link-entry "path/unsafe-reason"))))
      ;; Dirty working tree detected honestly
      (axfs:write-file-utf8 (concatenate 'string repo "/src/a.txt") "uncommitted\n")
      (let* ((dirty-obs (axadgit:observe! (m "repo" (s repo) "base" (s base-sha))))
             (val (axv:ax-map-get-kw dirty-obs "value")))
        (assert-ax-equal axv:+false+ (axv:ax-map-get-kw val "git/clean?")))))
  ;; Non-git directory returns incomplete observation (git rev-parse fails cleanly)
  (with-temp-dir (not-git "axiom-notgit-")
    (let ((obs (axadgit:observe! (m "repo" (s not-git) "base" (s (sha-repeat #\a))))))
      (assert-ax-equal (k "incomplete") (axv:ax-map-get-kw obs "observation/status")))))

(deftest spec0003-artifacts-defaults-bounds-lifecycle-and-corruption
  (assert-true (axstore:media-type-p "application/octet-stream"))
  (assert-true (axstore:media-type-p "application/atom+xml"))
  (assert-false (axstore:media-type-p ""))
  (assert-false (axstore:media-type-p "text/plain; charset=utf-8"))
  (with-temp-store (h)
    (let* ((bounds (m "max/artifact-bytes" (i 16) "max/retained-artifacts" (i 2)))
           (b1 (axc:utf8-encode "hello"))
           (d1 (axc:sha256-bytes b1))
           (b2 (axc:utf8-encode "world2"))
           (d2 (axc:sha256-bytes b2))
           (b3 (axc:utf8-encode "third"))
           (d3 (axc:sha256-bytes b3)))
      ;; Defaults: media-type, retention, recorded-seq
      (let ((a1 (axstore:record-artifact!
                 h bounds
                 (m "artifact/digest" (s d1)
                    "artifact/size-bytes" (i (length b1))
                    "artifact/location" (s "local/a1.bin")
                    "artifact/bytes" b1))))
        (assert-ax-equal (s "application/octet-stream") (axv:ax-map-get-kw a1 "artifact/media-type"))
        (assert-ax-equal (k "retained") (axv:ax-map-get-kw a1 "artifact/retention"))
        (assert-ax-equal axv:+nil+ (axv:ax-map-get-kw a1 "artifact/recorded-seq")))
      ;; Bytes cross-check mismatch -> :invalid with :digest-mismatch / :size-mismatch
      (assert-axiom-error (:invalid :reason "digest-mismatch")
        (axstore:record-artifact!
         h bounds
         (m "artifact/digest" (s d2) "artifact/size-bytes" (i (length b1))
            "artifact/location" (s "local/bad.bin") "artifact/bytes" b1)))
      (assert-axiom-error (:invalid :reason "size-mismatch")
        (axstore:record-artifact!
         h bounds
         (m "artifact/digest" (s d1) "artifact/size-bytes" (i 99)
            "artifact/location" (s "local/bad2.bin") "artifact/bytes" b1)))
      ;; Unknown field rejected
      (assert-axiom-error (:invalid)
        (axstore:record-artifact!
         h bounds
         (m "artifact/digest" (s d2) "artifact/size-bytes" (i 1)
            "artifact/location" (s "local/x") "extra/key" (s "nope"))))
      ;; Byte cap exceeded -> :operational
      (assert-axiom-error (:operational :reason "max-artifact-bytes-exceeded")
        (axstore:record-artifact!
         h bounds
         (m "artifact/digest" (s d2) "artifact/size-bytes" (i 17) "artifact/location" (s "local/big"))))
      ;; Record second artifact (hits max/retained-artifacts = 2)
      (axstore:record-artifact!
       h bounds
       (m "artifact/digest" (s d2) "artifact/size-bytes" (i (length b2))
          "artifact/location" (s "local/a2.bin") "artifact/retention" (s "retained")))
      ;; Duplicate digest beats retained cap -> :duplicate
      (assert-axiom-error (:duplicate :reason "duplicate-artifact-digest")
        (axstore:record-artifact!
         h bounds
         (m "artifact/digest" (s d1) "artifact/size-bytes" (i (length b1))
            "artifact/location" (s "local/dup.bin"))))
      ;; Third distinct retained artifact hits count cap -> :operational
      (assert-axiom-error (:operational :reason "max-retained-artifacts-exceeded")
        (axstore:record-artifact!
         h bounds
         (m "artifact/digest" (s d3) "artifact/size-bytes" (i (length b3))
            "artifact/location" (s "local/a3.bin"))))
      ;; Expiring a1 frees a retained slot without deleting the row
      (let ((m1 (axstore:mark-artifact! h d1 (k "expired"))))
        (assert-ax-equal (k "expired") (axv:ax-map-get-kw m1 "artifact/retention")))
      (axstore:record-artifact!
       h bounds
       (m "artifact/digest" (s d3) "artifact/size-bytes" (i (length b3))
          "artifact/location" (s "local/a3.bin")))
      (assert-equal 3 (axv:ax-count (axstore:list-artifacts h)))
      (assert-equal 2 (axv:ax-count (axstore:list-artifacts h (m "retention" (k "retained")))))
      (assert-equal 1 (axv:ax-count (axstore:list-artifacts h (k "expired"))))
      (assert-axiom-error (:invalid :reason "unknown-artifact")
        (axstore:mark-artifact! h (digest-repeat #\9) (k "superseded")))
      ;; Corrupt SQLite column triggers :operational :malformed-artifact-row with exact :column
      (let ((db (axstore::store-handle-db h)))
        (axsql:db-update db "UPDATE artifacts SET retention = 'bogus' WHERE digest = ?;" d3)
        (assert-axiom-error (:operational :reason "malformed-artifact-row" :column "retention")
          (axstore:read-artifact h d3))))))

(deftest spec0003-runner-pure-and-real-bounded-and-cancel
  (let* ((reg (axadrun:load-registry!))
         (cmds (axv:ax-map-get-kw reg "commands")))
    (assert-true (axv:ax-map-p cmds)))
  (with-temp-dir (wd "axiom-runner-")
    (let* ((mk-cmd (lambda (id exe args to ocap)
                     (m "command/id" (s id)
                        "command/executable" (s exe)
                        "command/args" args
                        "command/workdir" (s wd)
                        "command/timeout-seconds" (i to)
                        "command/stdout-cap-bytes" (i ocap)
                        "command/stderr-cap-bytes" (i 1024)
                        "command/applicability" (s "synthetic runner test")
                        "runner/shell" axv:+false+)))
           (custom-reg
             (m "registry/version" (i 1)
                "commands"
                (axv:pairs->ax-map
                 (list
                  (cons (s "echo-msg")
                        (funcall mk-cmd "echo-msg" "/bin/echo"
                                 (v (m "slot/name" (s "msg") "slot/type" (k "string")
                                       "slot/values" axv:+nil+ "slot/min" axv:+nil+
                                       "slot/max" axv:+nil+ "slot/max-length" (i 128)))
                                 5 1024))
                  (cons (s "fail-cmd") (funcall mk-cmd "fail-cmd" "/usr/bin/false" (v) 5 1024))
                  (cons (s "sleep-short")
                        (funcall mk-cmd "sleep-short" "/bin/sleep"
                                 (v (m "slot/name" (s "seconds") "slot/type" (k "integer")
                                       "slot/values" axv:+nil+ "slot/min" (i 0)
                                       "slot/max" (i 30) "slot/max-length" axv:+nil+))
                                 1 1024))
                  (cons (s "sleep-cancel")
                        (funcall mk-cmd "sleep-cancel" "/bin/sleep"
                                 (v (m "slot/name" (s "seconds") "slot/type" (k "integer")
                                       "slot/values" axv:+nil+ "slot/min" (i 0)
                                       "slot/max" (i 30) "slot/max-length" axv:+nil+))
                                 10 1024))
                  (cons (s "noisy")
                        (funcall mk-cmd "noisy" "/usr/bin/seq"
                                 (v (m "slot/name" (s "n") "slot/type" (k "integer")
                                       "slot/values" axv:+nil+ "slot/min" (i 1)
                                       "slot/max" (i 10000) "slot/max-length" axv:+nil+))
                                 5 64))))))
           (cand (m "candidate/base" axv:+nil+ "candidate/head" axv:+nil+ "candidate/tree" axv:+nil+)))
      ;; Unknown command rejected
      (assert-axiom-error (:invalid)
        (axadrun:run! (m "registry" custom-reg "command/id" (s "nope") "args" (m) "candidate" cand)))
      ;; Shell metacharacters rejected when :runner/shell is false; safe args execute cleanly
      (assert-axiom-error (:invalid)
        (axadrun:run! (m "registry" custom-reg "command/id" (s "echo-msg")
                         "args" (axv:pairs->ax-map (list (cons (s "msg") (s "a; touch pwned && echo $HOME"))))
                         "candidate" cand)))
      (let* ((rec (axadrun:run! (m "registry" custom-reg "command/id" (s "echo-msg")
                                   "args" (axv:pairs->ax-map (list (cons (s "msg") (s "hello-safe"))))
                                   "candidate" cand))))
        (assert-ax-equal (k "completed") (axv:ax-map-get-kw rec "run/outcome"))
        (assert-ax-equal (k "pass") (axv:ax-map-get-kw rec "run/result"))
        (assert-false (axfs:regular-file-p (concatenate 'string wd "/pwned"))))
      ;; Non-zero exit is :completed + :fail
      (let ((rec (axadrun:run! (m "registry" custom-reg "command/id" (s "fail-cmd")
                                  "args" (m) "candidate" cand))))
        (assert-ax-equal (k "completed") (axv:ax-map-get-kw rec "run/outcome"))
        (assert-ax-equal (k "fail") (axv:ax-map-get-kw rec "run/result"))
        (assert-ax-equal axv:+true+ (axv:ax-map-get-kw rec "run/complete?")))
      ;; Output cap kills and reports :output-capped + :incomplete
      (let ((rec (axadrun:run! (m "registry" custom-reg "command/id" (s "noisy")
                                  "args" (axv:pairs->ax-map (list (cons (s "n") (i 500))))
                                  "candidate" cand))))
        (assert-ax-equal (k "output-capped") (axv:ax-map-get-kw rec "run/outcome"))
        (assert-ax-equal (k "incomplete") (axv:ax-map-get-kw rec "run/result"))
        (assert-ax-equal axv:+false+ (axv:ax-map-get-kw rec "run/complete?"))
        (assert-ax-equal (k "stdout-cap-bytes") (axv:ax-map-get-kw rec "run/bound-exceeded")))
      ;; Timeout kills and reports :timed-out + :incomplete
      (let ((rec (axadrun:run! (m "registry" custom-reg "command/id" (s "sleep-short")
                                  "args" (axv:pairs->ax-map (list (cons (s "seconds") (i 5))))
                                  "candidate" cand))))
        (assert-ax-equal (k "timed-out") (axv:ax-map-get-kw rec "run/outcome"))
        (assert-ax-equal (k "incomplete") (axv:ax-map-get-kw rec "run/result"))
        (assert-ax-equal (k "timeout-seconds") (axv:ax-map-get-kw rec "run/bound-exceeded")))
      ;; Async start! + cancel! kills promptly and reports :cancelled + :incomplete + nil bound
      (let* ((started (axadrun:start! (m "registry" custom-reg "command/id" (s "sleep-cancel")
                                         "args" (axv:pairs->ax-map (list (cons (s "seconds") (i 10))))
                                         "candidate" cand))))
        (sleep 0.05)
        (assert-true (axadrun:cancel! started) "cancel! returns true while active")
        (let ((rec (funcall (axv:ax-map-get-kw started "wait!"))))
          (assert-ax-equal (k "cancelled") (axv:ax-map-get-kw rec "run/outcome"))
          (assert-ax-equal (k "incomplete") (axv:ax-map-get-kw rec "run/result"))
          (assert-ax-equal axv:+false+ (axv:ax-map-get-kw rec "run/complete?"))
          (assert-ax-equal axv:+nil+ (axv:ax-map-get-kw rec "run/bound-exceeded"))
          (assert-false (axadrun:cancel! started) "cancel! returns false after settlement"))))))

(deftest spec0003-observation-evidence-ledger-and-cli
  (with-temp-dir (td "axiom-obs-cli-")
    (let ((f (concatenate 'string td "/sample.txt")))
      (axfs:write-file-utf8 f "abc")
      (multiple-value-bind (code out) (axcli:run-args (list "digest" "--path" f "--media-type" "text/plain"))
        (assert-equal 0 code)
        (assert-ax-equal (s "sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
                         (axv:ax-map-get-kw out "artifact/digest"))
        (assert-ax-equal (i 3) (axv:ax-map-get-kw out "artifact/size-bytes")))
      ;; Bad media type -> exit 4
      (multiple-value-bind (code _out) (axcli:run-args (list "digest" "--path" f "--media-type" "bad type!"))
        (declare (ignore _out))
        (assert-equal 4 code)))
    ;; Ledger round-trip of git observation + runner evidence
    (with-temp-store (h)
      (init-temp-git-repo td)
      (let* ((base (axadgit:current-commit-sha td))
             (obs (axadgit:observe! (m "repo" (s td) "base" (s base))))
             (e0 (axstore:append!
                  h (axled:record-observation
                     nil (m "event/id" (s "obs-0") "stream/id" (s "obs-s") "dedup/key" (s "obs-dk0")
                            "producer" (s "axiom-git-observer") "observed/time" (i 10) "ingested/time" (i 11)
                            "observation" obs))))
             (ev-rec (axadrun:run!
                      (m "command/id" (s "true-probe") "args" (m)
                         "candidate" (m "candidate/base" axv:+nil+ "candidate/head" axv:+nil+ "candidate/tree" axv:+nil+))))
             (e1 (axstore:append!
                  h (axled:record-evidence
                     e0 (m "event/id" (s "ev-1") "stream/id" (s "ev-s") "dedup/key" (s "ev-dk1")
                           "producer" (s "axiom-runner") "observed/time" (i 12) "ingested/time" (i 13)
                           "evidence" ev-rec))))
             (envs (axstore:read-range h 0 10))
             (vr (axled:verify-chain envs)))
        (assert-ax-equal (i 1) (axv:ax-map-get-kw e1 "seq"))
        (assert-ax-equal axv:+true+ (axv:ax-map-get-kw vr "chain/valid?"))))))
