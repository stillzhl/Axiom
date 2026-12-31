;;;; Spec 0004 GitHub PR Observation, Check-PR, Retries, ETag Cache,
;;;; Payload Validation & Static GET-Only/Zero-Socket Tests
;;;; (ported from github_test.clj, adapters_github_test.clj,
;;;;  github_cli_ledger_test.clj, github_adversarial_test.clj).

(in-package #:axiom.test)

(defun gh-base-fixtures ()
  (edn-file "examples/synthetic-github/fixtures.edn"))

(defun gh-observe-fixtures (fx &rest extra)
  (let* ((ff (axadgh:fixture-fetch fx))
         (opts (apply #'axv:ax-map-of
                      "owner" (s "synth-org")
                      "repo" (s "synth-repo")
                      "pr" (i 7)
                      "fetch-fn" (axv:ax-map-get-kw ff "fetch/fn")
                      "env" (m)
                      extra)))
    (values (axadgh:observe! opts) ff)))

(deftest spec0004-pure-github-semantics-and-check-pr
  (assert-true (axgh:github-login-p "synth-org"))
  (assert-false (axgh:github-login-p "-bad-login"))
  (assert-true (axgh:github-repo-p "synth-repo.1"))
  (assert-false (axgh:github-repo-p "bad/repo"))
  (assert-ax-equal (k "success") (axgh:conclusion-from-provider "success"))
  (assert-ax-equal (k "failure") (axgh:conclusion-from-provider "failure"))
  (assert-ax-equal (k "unknown") (axgh:conclusion-from-provider "invented-state"))
  (assert-ax-equal (k "added") (axgh:change-kind-from-provider-status "added"))
  (assert-ax-equal axv:+nil+ (axgh:change-kind-from-provider-status "bogus"))
  ;; Complete observation -> check-pr pass, current vs stale report-status
  (let* ((obs (gh-observe-fixtures (gh-base-fixtures)))
         (gates (v (m "gate/id" (k "pr-identity"))
                   (m "gate/id" (k "approvals") "required/approvals" (i 1))
                   (m "gate/id" (k "merge-state"))
                   (m "gate/id" (k "required-checks")
                      "required/checks" (v (m "required/job" (s "build") "selection/rule" (k "latest"))))))
         (rep (axgh:check-pr obs gates)))
    (assert-ax-equal (k "yes") (ax-get-in* rep '("can-merge" "can-merge/advisory")))
    (assert-ax-equal axv:+true+ (ax-get-in* rep '("can-merge" "can-merge/advisory-only")))
    (assert-false (axgh:stale-p rep obs))
    (assert-ax-equal (k "current") (axgh:report-status rep obs))
    ;; Advancing head SHA marks previous report stale
    (let* ((new-head (s (sha-repeat #\f)))
           (obs2 (ax-assoc-in (ax-assoc-in obs '("subject" "git/head") new-head)
                              '("scope" "revisions" "head") new-head)))
      (assert-true (axgh:stale-p rep obs2))
      (assert-ax-equal (k "stale") (axgh:report-status rep obs2)))
    ;; Forged producer rejected in validate-observation!
    (assert-axiom-error (:invalid)
      (axgh:validate-observation! (ax-assoc-in obs '("producer" "producer/id") (s "agent-impostor"))))
    ;; Incomplete observation cannot produce :yes merge advice
    (let* ((inc-fx (edn-file "examples/synthetic-github/fixtures-pagination-failure.edn"))
           (inc-obs (gh-observe-fixtures inc-fx "config" (m "max-attempts" (i 2) "base-backoff-ms" (i 1))))
           (inc-rep (axgh:check-pr inc-obs gates)))
      (assert-ax-equal (k "observation/incomplete") (axv:ax-map-get-kw inc-obs "observation/status"))
      (assert-not-ax-equal (k "yes") (ax-get-in* inc-rep '("can-merge" "can-merge/advisory"))))))

(deftest spec0004-adapter-pagination-auth-and-credentials
  (let ((fx (gh-base-fixtures)))
    ;; Anonymous observation over multi-page files fixture
    (let ((obs (gh-observe-fixtures fx)))
      (assert-ax-equal (k "complete") (axv:ax-map-get-kw obs "observation/status"))
      (assert-ax-equal (k "trust/provider-observed") (axv:ax-map-get-kw obs "trust"))
      (assert-equal 3 (axv:ax-count (ax-get-in* obs '("value" "changes" "changes"))))
      (assert-ax-equal (i 2) (ax-get-in* obs '("value" "changes" "pagination/pages"))))
    ;; Authenticated observation via :env resolves /user login
    (let* ((fx-auth (axv:ax-map-assoc
                     fx (s "https://api.github.com/user")
                     (m "fetch/status" (i 200)
                        "fetch/headers" (m)
                        "fetch/body" (axv:pairs->ax-map (list (cons (s "login") (s "synth-bot")))))))
           (obs (gh-observe-fixtures fx-auth "env" (axv:pairs->ax-map (list (cons (s "AXIOM_GITHUB_TOKEN") (s "tok-secret-xyz")))))))
      (assert-ax-equal (k "trust/provider-authenticated") (axv:ax-map-get-kw obs "trust"))
      (assert-ax-equal (s "synth-bot") (ax-get-in* obs '("producer" "github/login")))
      ;; Secret token never leaks into printed observation
      (assert-false (search "tok-secret-xyz" (axc:edn-str obs))))
    ;; Authenticated via :token-file
    (with-temp-dir (td "axiom-gh-tok-")
      (let* ((tf (concatenate 'string td "/tok.txt"))
             (fx-auth (axv:ax-map-assoc
                       fx (s "https://api.github.com/user")
                       (m "fetch/status" (i 200) "fetch/headers" (m)
                          "fetch/body" (axv:pairs->ax-map (list (cons (s "login") (s "synth-file-bot"))))))))
        (axfs:write-file-utf8 tf (format nil "  secret-from-file ~%"))
        (let ((obs (gh-observe-fixtures fx-auth "token-file" (s tf))))
          (assert-ax-equal (s "synth-file-bot") (ax-get-in* obs '("producer" "github/login")))
          (assert-false (search "secret-from-file" (axc:edn-str obs)))))
      ;; Blank token file -> :invalid
      (let ((blank-f (concatenate 'string td "/blank.txt")))
        (axfs:write-file-utf8 blank-f (format nil "   ~%"))
        (assert-axiom-error (:invalid) (gh-observe-fixtures fx "token-file" (s blank-f)))))
    ;; Raw :token option forbidden -> :invalid
    (assert-axiom-error (:invalid) (gh-observe-fixtures fx "token" (s "raw-forbidden")))))

(deftest spec0004-adapter-retries-backoff-terminal-and-etag
  (let* ((fx (gh-base-fixtures))
         (files-url "https://api.github.com/repos/synth-org/synth-repo/pulls/7/files?per_page=100")
         (orig-files (axv:ax-map-get fx (s files-url)))
         (sleeps nil))
    ;; 429 with Retry-After + 503 then 200 succeeds with deterministic backoff
    (let* ((fx-retry (axv:ax-map-assoc
                      fx (s files-url)
                      (v (m "fetch/status" (i 429)
                            "fetch/headers" (axv:pairs->ax-map (list (cons (s "retry-after") (v (s "3")))))
                            "fetch/body" axv:+nil+)
                         (m "fetch/status" (i 503)
                            "fetch/headers" (axv:pairs->ax-map (list (cons (s "x-ratelimit-reset") (v (s "1005")))))
                            "fetch/body" axv:+nil+)
                         orig-files)))
           (obs (gh-observe-fixtures fx-retry
                                     "clock-fn" (lambda () 1000000)
                                     "sleep-fn" (lambda (ms) (push ms sleeps))
                                     "config" (m "max-attempts" (i 4) "base-backoff-ms" (i 500) "max-wait-ms" (i 10000)))))
      (assert-ax-equal (k "complete") (axv:ax-map-get-kw obs "observation/status"))
      (assert-equal '(3000 5000) (nreverse sleeps)))
    ;; Terminal 403 on collection propagates as :operational (never swallowed into incomplete!)
    (let ((fx-403 (axv:ax-map-assoc fx (s files-url)
                                    (m "fetch/status" (i 403) "fetch/headers" (m) "fetch/body" axv:+nil+))))
      (assert-axiom-error (:operational :status 403)
        (gh-observe-fixtures fx-403)))
    ;; Retry exhaustion on PR object (single resource) -> :operational naming attempts
    (let* ((pr-url "https://api.github.com/repos/synth-org/synth-repo/pulls/7")
           (fx-pr500 (axv:ax-map-assoc
                      fx (s pr-url)
                      (v (m "fetch/status" (i 502) "fetch/headers" (m) "fetch/body" axv:+nil+)
                         (m "fetch/status" (i 502) "fetch/headers" (m) "fetch/body" axv:+nil+)))))
      (assert-axiom-error (:operational :status 502 :substr "2 attempts")
        (gh-observe-fixtures fx-pr500
                             "sleep-fn" (lambda (ms) (declare (ignore ms)) nil)
                             "config" (m "max-attempts" (i 2) "base-backoff-ms" (i 1)))))
    ;; ETag 304 cache hit on same (base, head), then stale 304 rejected on head change!
    (let* ((cache (axadgh:new-etag-cache))
           (fx-etag1 (axv:ax-map-assoc
                      fx (s files-url)
                      (axv:ax-map-assoc-kw orig-files "fetch/headers"
                                           (axv:pairs->ax-map
                                            (list (cons (s "etag") (v (s "\"etag-files-1\"")))
                                                  (cons (s "link") (v (s "<https://api.github.com/repos/synth-org/synth-repo/pulls/7/files?per_page=100&page=2>; rel=\"next\""))))))))
           (obs1 (gh-observe-fixtures fx-etag1 "etag-cache" cache))
           (fx-304 (axv:ax-map-assoc
                    fx (s files-url)
                    (m "fetch/status" (i 304) "fetch/headers" (m) "fetch/body" axv:+nil+)))
           (obs2 (gh-observe-fixtures fx-304 "etag-cache" cache)))
      (assert-ax-equal (k "complete") (axv:ax-map-get-kw obs1 "observation/status"))
      (assert-ax-equal (k "complete") (axv:ax-map-get-kw obs2 "observation/status"))
      (assert-equal 3 (axv:ax-count (ax-get-in* obs2 '("value" "changes" "changes"))))
      ;; Stale 304 when head SHA moved must signal :operational (never reuse old files!)
      (let* ((pr-url "https://api.github.com/repos/synth-org/synth-repo/pulls/7")
             (orig-pr (axv:ax-map-get fx (s pr-url)))
             (moved-body (axv:ax-map-assoc
                          (axv:ax-map-get-kw orig-pr "fetch/body")
                          (s "head")
                          (axv:pairs->ax-map
                           (list (cons (s "sha") (s (sha-repeat #\9)))
                                 (cons (s "repo")
                                       (axv:pairs->ax-map
                                        (list (cons (s "owner") (axv:pairs->ax-map (list (cons (s "login") (s "synth-org")))))
                                              (cons (s "name") (s "synth-repo")))))))))
             (fx-stale-304 (axv:ax-map-assoc fx-304 (s pr-url) (axv:ax-map-assoc-kw orig-pr "fetch/body" moved-body))))
        (assert-axiom-error (:operational :substr "Stale ETag")
          (gh-observe-fixtures fx-stale-304 "etag-cache" cache))))))

(deftest spec0004-adapter-malformed-provider-payload-checks
  (let* ((fx (gh-base-fixtures))
         (pr-url "https://api.github.com/repos/synth-org/synth-repo/pulls/7")
         (files-url "https://api.github.com/repos/synth-org/synth-repo/pulls/7/files?per_page=100")
         (runs-url "https://api.github.com/repos/synth-org/synth-repo/actions/runs?per_page=100")
         (jobs-url "https://api.github.com/repos/synth-org/synth-repo/actions/runs/101/jobs?per_page=100")
         (arts-url "https://api.github.com/repos/synth-org/synth-repo/actions/artifacts?per_page=100"))
    ;; 1. Missing PR title -> :operational :field "title"
    (let* ((pr (axv:ax-map-get fx (s pr-url)))
           (b (axv:ax-map-dissoc (axv:ax-map-get-kw pr "fetch/body") (s "title"))))
      (assert-axiom-error (:operational :field "title")
        (gh-observe-fixtures (axv:ax-map-assoc fx (s pr-url) (axv:ax-map-assoc-kw pr "fetch/body" b)))))
    ;; 2. PR number mismatch -> :operational
    (let* ((pr (axv:ax-map-get fx (s pr-url)))
           (b (axv:ax-map-assoc (axv:ax-map-get-kw pr "fetch/body") (s "number") (i 999))))
      (assert-axiom-error (:operational :substr "PR identity mismatch")
        (gh-observe-fixtures (axv:ax-map-assoc fx (s pr-url) (axv:ax-map-assoc-kw pr "fetch/body" b)))))
    ;; 3. Unknown file status -> :operational :field "status"
    (let ((fx-bad-st (axv:ax-map-assoc
                      fx (s files-url)
                      (m "fetch/status" (i 200) "fetch/headers" (m)
                         "fetch/body" (v (axv:pairs->ax-map (list (cons (s "filename") (s "src/a.lisp"))
                                                                  (cons (s "status") (s "exploded")))))))))
      (assert-axiom-error (:operational :field "status")
        (gh-observe-fixtures fx-bad-st)))
    ;; 4. Renamed file missing previous_filename -> :operational :field "previous_filename"
    (let ((fx-bad-ren (axv:ax-map-assoc
                       fx (s files-url)
                       (m "fetch/status" (i 200) "fetch/headers" (m)
                          "fetch/body" (v (axv:pairs->ax-map (list (cons (s "filename") (s "src/new.lisp"))
                                                                   (cons (s "status") (s "renamed")))))))))
      (assert-axiom-error (:operational :field "previous_filename")
        (gh-observe-fixtures fx-bad-ren)))
    ;; 5. Duplicate workflow run ID -> :operational
    (let* ((runs-resp (axv:ax-map-get fx (s runs-url)))
           (r0 (svref (axv:ax-vec-items (axv:ax-map-get-str (axv:ax-map-get-kw runs-resp "fetch/body") "workflow_runs")) 0))
           (dup-body (axv:pairs->ax-map (list (cons (s "workflow_runs") (v r0 r0))))))
      (assert-axiom-error (:operational :substr "duplicate run ID")
        (gh-observe-fixtures (axv:ax-map-assoc fx (s runs-url) (axv:ax-map-assoc-kw runs-resp "fetch/body" dup-body)))))
    ;; 6. Run conclusion disagrees with latest attempt -> :operational
    (let* ((runs-resp (axv:ax-map-get fx (s runs-url)))
           (r0 (svref (axv:ax-vec-items (axv:ax-map-get-str (axv:ax-map-get-kw runs-resp "fetch/body") "workflow_runs")) 0))
           (bad-r (axv:ax-map-assoc r0 (s "conclusion") (s "failure")))
           (bad-body (axv:pairs->ax-map (list (cons (s "workflow_runs") (v bad-r))))))
      (assert-axiom-error (:operational :substr "latest attempt")
        (gh-observe-fixtures (axv:ax-map-assoc fx (s runs-url) (axv:ax-map-assoc-kw runs-resp "fetch/body" bad-body)))))
    ;; 7. Job run_id mismatch -> :operational
    (let* ((jobs-resp (axv:ax-map-get fx (s jobs-url)))
           (j0 (svref (axv:ax-vec-items (axv:ax-map-get-str (axv:ax-map-get-kw jobs-resp "fetch/body") "jobs")) 0))
           (bad-j (axv:ax-map-assoc j0 (s "run_id") (i 999)))
           (bad-body (axv:pairs->ax-map (list (cons (s "jobs") (v bad-j))))))
      (assert-axiom-error (:operational :substr "run association")
        (gh-observe-fixtures (axv:ax-map-assoc fx (s jobs-url) (axv:ax-map-assoc-kw jobs-resp "fetch/body" bad-body)))))
    ;; 8. Artifact bad digest and bad expires_at -> :operational naming field
    (let* ((arts-resp (axv:ax-map-get fx (s arts-url)))
           (a0 (svref (axv:ax-vec-items (axv:ax-map-get-str (axv:ax-map-get-kw arts-resp "fetch/body") "artifacts")) 0))
           (bad-dig (axv:pairs->ax-map (list (cons (s "artifacts") (v (axv:ax-map-assoc a0 (s "digest") (s "md5:1234")))))))
           (bad-exp (axv:pairs->ax-map (list (cons (s "artifacts") (v (axv:ax-map-assoc a0 (s "expires_at") (s "not-a-date"))))))))
      (assert-axiom-error (:operational :field "digest")
        (gh-observe-fixtures (axv:ax-map-assoc fx (s arts-url) (axv:ax-map-assoc-kw arts-resp "fetch/body" bad-dig))))
      (assert-axiom-error (:operational :field "expires_at")
        (gh-observe-fixtures (axv:ax-map-assoc fx (s arts-url) (axv:ax-map-assoc-kw arts-resp "fetch/body" bad-exp)))))))

(defun strip-lisp-comments (src)
  (axv:str-join
   (string #\Newline)
   (mapcar (lambda (line)
             (let ((semi (position #\; line)))
               (if semi (subseq line 0 semi) line)))
           (axv:str-split src #\Newline))))

(deftest spec0004-static-get-only-and-zero-socket-scans
  ;; Verify adapters/github.lisp is strictly GET-only and never follows redirects or mutates
  (let* ((gh-src (strip-lisp-comments (read-file-utf8 (concatenate 'string (source-root-prefix) "adapters/github.lisp")))))
    (dolist (forbidden '("-X POST" "-X PUT" "-X PATCH" "-X DELETE"
                         "--request" "--location" " -L "
                         "sb-bsd-sockets" "usocket" "drakma" "dexador"))
      (assert-false (search forbidden gh-src :test #'char-equal)
                    (format nil "Forbidden pattern ~S in adapters/github.lisp" forbidden))))
  ;; Verify pure core modules never import socket/network/process/file primitives
  (dolist (core-mod '("value.lisp" "canonical.lisp" "reader.lisp" "kernel-v1.lisp"
                      "axl.lisp" "logic.lisp" "relation.lisp" "smt.lisp" "system.lisp" "histories.lisp" "refinement.lisp" "architecture.lisp" "faults.lisp" "harness.lisp" "review.lisp"
                      "ingest.lisp" "git.lisp" "runner.lisp"
                      "github.lisp" "policy.lisp" "capability.lisp" "gate.lisp"
                      "ledger.lisp" "execute.lisp"))
    (let ((src (strip-lisp-comments (read-file-utf8 (concatenate 'string (source-root-prefix) core-mod)))))
      (dolist (forbidden '("sb-ext:run-program" "sb-alien:" "sb-bsd-sockets" "sb-posix:" "(eval " "cl:eval"))
        (assert-false (search forbidden src :test #'char-equal)
                      (format nil "Forbidden ~S in pure core ~A" forbidden core-mod)))))
  ;; Spec 0012/0021 stricter static purity checks for strict pure core modules
  (dolist (strict-mod '("relation.lisp" "smt.lisp" "system.lisp" "histories.lisp" "refinement.lisp" "architecture.lisp" "faults.lisp"))
    (let ((src (strip-lisp-comments (read-file-utf8 (concatenate 'string (source-root-prefix) strict-mod)))))
      (dolist (forbidden '("with-open-file" "(open " "probe-file" "delete-file"
                           "(load " "uiop:" "sb-ext:" "intern"))
        (assert-false (search forbidden src :test #'char-equal)
                      (format nil "Forbidden ~S in strict pure core ~A" forbidden strict-mod)))
      ;; Forbid read-from-string unless *read-eval* is lexically bound to nil in the file
      (when (search "read-from-string" src :test #'char-equal)
        (assert-true (search "(*read-eval* nil)" src :test #'char-equal)
                     (format nil "Unguarded read-from-string in ~A" strict-mod)))))
  ;; Verify pure core packages :use only #:cl (live image + source defpackage)
  (dolist (pkg-name '("AXIOM.RELATION" "AXIOM.SMT" "AXIOM.SYSTEM" "AXIOM.ARCHITECTURE" "AXIOM.FAULTS"))
    (let ((pkg (find-package pkg-name)))
      (assert-true pkg (format nil "Package ~A not defined" pkg-name))
      (assert-equal '("COMMON-LISP")
                    (mapcar #'package-name (package-use-list pkg))
                    (format nil "Package ~A must :use only COMMON-LISP" pkg-name))))
  (flet ((check-defpackage-use-cl (rel-file targets)
           (let* ((src (strip-lisp-comments (read-file-utf8 (concatenate 'string (source-root-prefix) rel-file))))
                  (forms (let ((*read-eval* nil))
                           (with-input-from-string (st src)
                             (loop for form = (read st nil :eof)
                                   until (eq form :eof)
                                   collect form)))))
             (dolist (target targets)
               (let* ((dp (find-if (lambda (f)
                                     (and (consp f)
                                          (string-equal (symbol-name (first f)) "DEFPACKAGE")
                                          (string-equal (string (second f)) target)))
                                   forms))
                      (use-clause (when dp (assoc :use (cddr dp)))))
                 (assert-true dp (format nil "defpackage ~A missing from ~A" target rel-file))
                 (assert-true (and use-clause
                                   (= (length (cdr use-clause)) 1)
                                   (string-equal (string (second use-clause)) "CL"))
                              (format nil "defpackage ~A in ~A must have (:use #:cl) only" target rel-file)))))))
    (check-defpackage-use-cl "packages.lisp" '("axiom.relation" "axiom.smt" "axiom.architecture" "axiom.faults"))
    (check-defpackage-use-cl "system.lisp" '("axiom.system"))))
