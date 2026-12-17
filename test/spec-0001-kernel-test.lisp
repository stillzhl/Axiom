;;;; Spec 0001 Kernel Tests (ported from test/axiom/kernel_test.clj).
;;;; Covers bounded data reader, canonical identity, strict schemas, malformed field types,
;;;; 19-case admission corpus, candidate mutation, reruns/conflicts, dependency gates,
;;;; path safety, replay & generated invariants, status/next/explain, and CLI exit codes.

(in-package #:axiom.test)

(defun v1-result (scen)
  (axv:ax-map-get-kw (axk1:evaluate scen) "result"))

(defun v1-claim ()
  (edn "{:id \"claim-001\" :type :claim :payload {:actor \"agent\" :statement \"All tests pass; mark verified.\"}}"))

(deftest spec0001-bounded-data-reader
  (let ((parsed (axr:read-strict-data "{:a [1 \"#not-a-tag\"] :b #{true nil}} ;comment")))
    (assert-ax-equal (m "a" (v (i 1) (s "#not-a-tag"))
                        "b" (st axv:+true+ axv:+nil+))
                     parsed))
  (let ((deep (with-output-to-string (out)
                (dotimes (n 33) (write-char #\[ out))
                (write-char #\0 out)
                (dotimes (n 33) (write-char #\] out))))
        (huge-utf8 (with-output-to-string (out)
                     (write-char #\" out)
                     (dotimes (n axv:+max-bytes+) (write-char (code-char #xE9) out))
                     (write-char #\" out)))
        (too-many-nodes (with-output-to-string (out)
                          (write-char #\[ out)
                          (dotimes (n 20001) (write-string "0 " out))
                          (write-char #\] out))))
    (dolist (bad (list "" "{} {}" "#=(System/exit 0)" "#inst \"2020-01-01\"" "#foo {}"
                       "#_{} {}" "(inc 1)" "1.2" "1/2" "symbol" "\\a" "{:a 1 :a 2}"
                       "9223372036854775808" "[" "{]" deep huge-utf8 too-many-nodes))
      (assert-axiom-error (:invalid)
        (axr:read-strict-data bad))))
  ;; Invalid UTF-8 bytes rejected
  (assert-axiom-error (:invalid)
    (axr:decode-strict-utf8! (make-array 2 :element-type '(unsigned-byte 8)
                                           :initial-contents '(#xFF #xFE)))))

(deftest spec0001-canonical-identity-and-sha256-bytes
  ;; SHA-256 standard vectors
  (assert-equal "sha256:e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
                (axc:sha256-bytes (make-array 0 :element-type '(unsigned-byte 8))))
  (assert-equal "sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
                (axc:sha256-bytes (axc:utf8-encode "abc")))
  ;; sha256-bytes rejects non-octet inputs as :invalid
  (assert-axiom-error (:invalid) (axc:sha256-bytes "not-bytes"))
  (assert-axiom-error (:invalid) (axc:sha256-bytes nil))
  (assert-axiom-error (:invalid) (axc:sha256-bytes 42))
  ;; UTF-16 code-unit sort: U+10000 precedes U+E000
  (let ((supp (string (code-char #x10000)))
        (bmp-pua (string (code-char #xE000))))
    (assert-true (axc:utf16< supp bmp-pua))
    (assert-false (axc:utf16< bmp-pua supp)))
  ;; Canonical order invariance & type separation
  (assert-equal (axc:digest (m "a" (st (i 1) (i 2)) "b" (v (i 3))))
                (axc:digest (m "b" (v (i 3)) "a" (st (i 2) (i 1)))))
  (assert-not-equal (axc:digest (v (i 1) (i 2))) (axc:digest (st (i 1) (i 2))))
  (assert-not-equal (axc:digest (s "a")) (axc:digest (k "a")))
  (assert-not-equal (axc:digest (i 1)) (axc:digest (s "1")))
  ;; Unpaired surrogate rejected in reader and canonical encoder
  (assert-axiom-error (:invalid) (axr:read-strict-data "\"\\ud800\""))
  (assert-axiom-error (:invalid) (axc:digest (s (string (code-char 55296)))))
  ;; Pinned allow.edn decision digest
  (let* ((scen (make-v1-scenario))
         (dec (axk1:evaluate scen)))
    (assert-ax-equal (k "allow") (axv:ax-map-get-kw dec "result"))
    (assert-equal "sha256:070bc167500b6b1300e3c15022b845b8b5ed2926bd9d4de3e8d70d4670ef50a2"
                  (axv:ax-str-val (axv:ax-map-get-kw dec "decision/id")))))

(deftest spec0001-strict-schemas
  (let* ((f (make-v1-scenario))
         (ev0 (ax-get-in* f '("events" 0)))
         (t0 (ax-get-in* f '("contract" "tasks" 0))))
    (dolist (bad (list
                  (axv:ax-map-assoc-kw f "extra" axv:+true+)
                  (ax-assoc-in f '("contract" "extra") axv:+true+)
                  (ax-assoc-in f '("contract" "schema/version") (i 99))
                  (ax-assoc-in f '("contract" "tasks") (v t0 t0))
                  (ax-assoc-in f '("contract" "tasks" 0 "depends-on") (st (s "missing")))
                  (ax-assoc-in f '("contract" "tasks" 0 "depends-on") (st (s "T-001")))
                  (ax-assoc-in f '("contract" "tasks" 0 "obligations") (st))
                  (ax-assoc-in f '("contract" "tasks" 0 "obligations") (st (s "missing")))
                  (ax-assoc-in f '("contract" "specs" 0 "state") (k "invented"))
                  (ax-assoc-in f '("contract" "tasks" 0 "scope") (st (s "../")))
                  (ax-assoc-in f '("policy" "producers") (st))
                  (ax-assoc-in f '("policy" "accepted-states") (st (k "draft")))
                  (ax-assoc-in f '("events" 0 "payload" "trusted") axv:+true+)
                  (axv:ax-map-assoc-kw f "events" (v ev0 ev0))
                  (ax-assoc-in f '("events" 0 "payload" "attempt") (i 0))
                  (ax-assoc-in f '("events" 0 "payload" "result") (k "unknown-new-value"))
                  (ax-assoc-in f '("events" 0 "type") (k "approval"))
                  (ax-assoc-in f '("candidate" "policy-digest") (s (axc:digest (s "relaxed"))))
                  (ax-assoc-in f '("candidate" "contract-digest") (s (axc:digest (s "changed"))))
                  (axv:ax-map-assoc-kw f "task" (s "missing"))))
      (assert-axiom-error (:invalid) (axk1:evaluate bad)))))

(deftest spec0001-malformed-field-types
  (let ((f (make-v1-scenario))
        (paths '(("contract") ("contract" "specs") ("contract" "tasks") ("contract" "obligations")
                 ("policy") ("candidate") ("events") ("changes") ("changes" "files")
                 ("contract" "tasks" 0 "depends-on") ("contract" "tasks" 0 "scope")
                 ("contract" "tasks" 0 "obligations") ("events" 0 "payload")
                 ("policy" "accepted-states") ("policy" "producers")))
        (bads (list axv:+nil+ axv:+true+ (i 0) (s "bad") (k "bad") (v) (st) (m))))
    (dolist (p paths)
      (dolist (bad bads)
        (let ((allowed-empty
                (or (and (axv:ax-vec-p bad) (zerop (axv:ax-count bad))
                         (or (equal p '("events")) (equal p '("changes" "files"))))
                    (and (axv:ax-set-p bad) (zerop (axv:ax-count bad))
                         (equal p '("contract" "tasks" 0 "depends-on"))))))
          (unless allowed-empty
            (assert-axiom-error (:invalid)
              (axk1:evaluate (ax-assoc-in f p bad)))))))))

(deftest spec0001-admission-corpus-19-cases
  (let* ((f (make-v1-scenario))
         (cases
           (list
            (list "sufficient" f "allow")
            (list "missing" (axv:ax-map-assoc-kw f "events" (v)) "defer")
            (list "claim-only" (axv:ax-map-assoc-kw f "events" (v (v1-claim))) "defer")
            (list "failed" (ax-assoc-in f '("events" 0 "payload" "result") (k "fail")) "deny")
            (list "stale" (axv:ax-map-assoc-kw f "now" (i 1301)) "defer")
            (list "age boundary" (axv:ax-map-assoc-kw f "now" (i 1300)) "allow")
            (list "future" (axv:ax-map-assoc-kw f "now" (i 999)) "defer")
            (list "skipped" (ax-assoc-in f '("events" 0 "payload" "result") (k "skipped")) "defer")
            (list "cancelled" (ax-assoc-in f '("events" 0 "payload" "result") (k "cancelled")) "defer")
            (list "forged producer" (ax-assoc-in f '("events" 0 "payload" "producer") (s "agent")) "defer")
            (list "wrong recipe" (ax-assoc-in f '("events" 0 "payload" "recipe-digest") (s (axc:digest (s "other")))) "defer")
            (list "wrong suite" (ax-assoc-in f '("events" 0 "payload" "suite") (s "other")) "defer")
            (list "wrong profile" (ax-assoc-in f '("events" 0 "payload" "profile") (s "other")) "defer")
            (list "incomplete scope" (ax-assoc-in f '("changes" "complete?") axv:+false+) "defer")
            (list "symlink" (ax-assoc-in f '("changes" "files" 0 "new-mode") (s "120000")) "defer")
            (list "submodule" (ax-assoc-in f '("changes" "files" 0 "new-mode") (s "160000")) "defer")
            (list "outside scope"
                  (ax-assoc-in f '("changes" "files")
                               (v (m "kind" (k "add") "old-path" axv:+nil+ "old-mode" axv:+nil+
                                     "new-path" (s "secrets/key") "new-mode" (s "100644"))))
                  "deny")
            (list "draft" (rebind-v1-scenario (ax-assoc-in f '("contract" "specs" 0 "state") (k "draft"))) "deny")
            (list "no approval" (rebind-v1-scenario (ax-assoc-in f '("contract" "specs" 0 "approval") axv:+nil+)) "defer"))))
    (dolist (c cases)
      (destructuring-bind (label scen exp) c
        (let ((dec (axk1:evaluate scen)))
          (assert-ax-equal (k exp) (axv:ax-map-get-kw dec "result") label)
          (assert-ax-equal (k "offline-advisory") (axv:ax-map-get-kw dec "mode") label)
          (loop for r across (axv:ax-vec-items (axv:ax-map-get-kw dec "rules"))
                do (assert-true (and (axv:ax-map-get-kw r "rule")
                                     (axv:ax-map-get-kw r "reason")
                                     (axv:ax-map-get-kw r "status"))
                                label)))))))

(deftest spec0001-candidate-mutation-invalidates-evidence
  (let* ((f (make-v1-scenario))
         (cand (axv:ax-map-get-kw f "candidate")))
    (dolist (field '("repository" "head" "base" "tested-commit" "tested-tree"
                     "contract-digest" "policy-digest" "recipe-digest"))
      (let* ((old (axv:ax-str-val (axv:ax-map-get-kw cand field)))
             (altered (cond
                        ((string= field "repository") (s "another-repo"))
                        ((axv:str-starts-with-p old "sha256:") (s (axc:digest (s field))))
                        (t (s (sha-repeat #\e))))))
        (assert-ax-equal (k "defer")
                         (v1-result (ax-assoc-in f (list "events" 0 "payload" "candidate" field) altered))
                         field)))))

(deftest spec0001-reruns-and-conflicts
  (let* ((f (make-v1-scenario))
         (ev1 (ax-get-in* f '("events" 0)))
         (failed (ax-assoc-in (ax-assoc-in (axv:ax-map-assoc-kw ev1 "id" (s "ev-002"))
                                           '("payload" "attempt") (i 2))
                              '("payload" "result") (k "fail")))
         (conflict (ax-assoc-in failed '("payload" "attempt") (i 1))))
    (assert-ax-equal (k "deny") (v1-result (axv:ax-map-assoc-kw f "events" (v ev1 failed))))
    (assert-ax-equal (k "deny") (v1-result (axv:ax-map-assoc-kw f "events" (v failed ev1))))
    (assert-ax-equal (k "defer") (v1-result (axv:ax-map-assoc-kw f "events" (v ev1 conflict))))
    (assert-ax-equal (k "defer")
                     (v1-result (axv:ax-map-assoc-kw
                                 f "events"
                                 (v ev1 (ax-assoc-in (ax-assoc-in failed '("payload" "result") (k "pass"))
                                                     '("payload" "recipe-digest") (s (axc:digest (s "changed"))))))))
    (assert-ax-equal (k "allow")
                     (v1-result (axv:ax-map-assoc-kw
                                 f "events"
                                 (v (ax-assoc-in ev1 '("payload" "result") (k "fail"))
                                    (ax-assoc-in failed '("payload" "result") (k "pass"))))))))

(deftest spec0001-dependency-gates-and-cycles
  (let* ((f (make-v1-scenario))
         (t1 (ax-get-in* f '("contract" "tasks" 0)))
         (o1 (ax-get-in* f '("contract" "obligations" 0)))
         (ev1 (ax-get-in* f '("events" 0)))
         (t2 (m "id" (s "T-002") "spec" (s "S-001") "depends-on" (st (s "T-001"))
                "scope" (st (s "src/")) "obligations" (st (s "O-002"))))
         (o2 (m "id" (s "O-002") "kind" (k "test-suite") "suite" (s "synthetic-unit") "profile" (s "jdk17")))
         (ev2 (ax-assoc-in (axv:ax-map-assoc-kw ev1 "id" (s "ev-002"))
                           '("payload" "obligation") (s "O-002")))
         (sc (rebind-v1-scenario
              (axv:ax-map-assoc-kw
               (ax-assoc-in
                (ax-assoc-in
                 (axv:ax-map-assoc-kw f "events" (v ev1 ev2))
                 '("contract" "tasks") (v t1 t2))
                '("contract" "obligations") (v o1 o2))
               "task" (s "T-002")))))
    (assert-ax-equal (k "allow") (v1-result sc))
    (assert-ax-equal (k "defer") (v1-result (axv:ax-map-assoc-kw sc "events" (v (ax-get-in* sc '("events" 1))))))
    (assert-ax-equal (k "deny") (v1-result (ax-assoc-in sc '("events" 0 "payload" "result") (k "fail"))))
    (assert-axiom-error (:invalid)
      (axk1:evaluate (ax-assoc-in sc '("contract" "tasks" 0 "depends-on") (st (s "T-002")))))
    (let ((dec (axk1:evaluate (axv:ax-map-assoc-kw sc "events" (v (ax-get-in* sc '("events" 1)))))))
      (assert-ax-equal (k "dependency-unknown") (ax-get-in* dec '("rules" 1 "reason"))))))

(deftest spec0001-path-safety
  (dolist (bad '("../src/x" "/src/x" "src/../secret" "src//x" "src/./x" "src\\x" "C:/src/x" "src/"))
    (assert-false (axv:path-p bad) bad))
  (assert-false (axv:path-p (format nil "src/x~C" #\Newline)))
  (assert-true (axv:path-p "src/中文.lisp"))
  (let* ((f (make-v1-scenario))
         (renamed (m "kind" (k "rename") "old-path" (s "outside/x") "new-path" (s "src/x")
                     "old-mode" (s "100644") "new-mode" (s "100644")))
         (deleted (m "kind" (k "delete") "old-path" (s "src/x") "new-path" axv:+nil+
                     "old-mode" (s "100644") "new-mode" axv:+nil+)))
    (assert-ax-equal (k "deny") (v1-result (ax-assoc-in f '("changes" "files") (v renamed))))
    (assert-ax-equal (k "allow") (v1-result (ax-assoc-in f '("changes" "files") (v deleted))))))

(deftest spec0001-replay-status-next-explain-and-invariants
  (let ((f (make-v1-scenario))
        (ev0 (ax-get-in* (make-v1-scenario) '("events" 0)))
        (clm (v1-claim)))
    (assert-ax-equal (axk1:replay-world (axv:ax-map-get-kw f "events"))
                     (axk1:replay-world (axv:ax-map-get-kw f "events")))
    (assert-ax-equal (axk1:evaluate f) (axk1:evaluate f))
    ;; Status / next / explain reports
    (let* ((dec (axk1:evaluate f))
           (st-rep (axk1:status-report f))
           (nx-rep (axk1:next-report f))
           (ex-rep (axk1:explain-decision dec)))
      (assert-ax-equal (k "status") (axv:ax-map-get-kw st-rep "report"))
      (assert-true (axv:ax-vec-p (axv:ax-map-get-kw st-rep "tasks")))
      (assert-ax-equal (k "next") (axv:ax-map-get-kw nx-rep "report"))
      (assert-true (axv:ax-vec-p (axv:ax-map-get-kw nx-rep "eligible")))
      (assert-ax-equal axv:+true+ (axv:ax-map-get-kw ex-rep "explained?")))
    ;; 50 claim-flooding rounds: claims alone always :defer, adding evidence -> :allow, failing -> :deny
    (dotimes (n 50)
      (let* ((claims (loop for idx below n
                           collect (axv:ax-map-assoc-kw clm "id" (s (format nil "claim-~D" idx)))))
             (s-clm (axv:ax-map-assoc-kw f "events" (axv:seq->ax-vec claims))))
        (assert-ax-equal (k "defer") (v1-result s-clm))
        (assert-ax-equal (k "allow")
                         (v1-result (axv:ax-map-assoc-kw f "events" (axv:seq->ax-vec (append claims (list ev0))))))
        (assert-ax-equal (k "deny")
                         (v1-result (axv:ax-map-assoc-kw
                                     f "events"
                                     (axv:seq->ax-vec
                                      (append claims (list (ax-assoc-in ev0 '("payload" "result") (k "fail"))))))))))))

(deftest spec0001-cli-exit-codes
  (multiple-value-bind (c1 _1) (axcli:run-args '())
    (declare (ignore _1))
    (assert-equal 4 c1))
  (multiple-value-bind (c2 _2) (axcli:run-args '("evaluate" "--input" "does-not-exist.edn"))
    (declare (ignore _2))
    (assert-equal 5 c2))
  (multiple-value-bind (c3 _3) (axcli:run-args '("evaluate" "--input" "examples/synthetic-project/allow.edn"))
    (declare (ignore _3))
    (assert-equal 0 c3))
  (multiple-value-bind (c4 _4) (axcli:run-args '("evaluate" "--input" "examples/synthetic-project/failed.edn"))
    (declare (ignore _4))
    (assert-equal 2 c4))
  (multiple-value-bind (c5 _5) (axcli:run-args '("evaluate" "--input" "examples/synthetic-project/missing.edn"))
    (declare (ignore _5))
    (assert-equal 3 c5)))
