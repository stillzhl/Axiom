;;;; Spec 0012 Integration Tests: prelude helpers, json-parse, sha256-text,
;;;; *inputs*, configurable step budget, :relation-table & :formal-proof harness
;;;; obligations (live + offline S6(b)), M3 rule-head spoofing rejection,
;;;; decision-digest sensitivity, lang-spec, and CLI validation.

(in-package #:axiom.test)

(defun make-synth-fake-solve-fn (handler)
  (lambda (q)
    (funcall handler q)))

(defun synth-proof-decl (&optional (id "synth-step") (bound 0))
  (axl:eval-module-to-data
   (format nil "(defproof ~S
                  :sorts {:x :int :y :int}
                  :premise [:and [:>= :x ~D] [:>= :y 0]]
                  :conclusion [:>= [:+ :x :y] ~D])"
           id bound bound)))

(defun synth-proof-harness (decl &key (events "[]") (extra-ob-opts "") (extra-obs ""))
  (axl:eval-module-to-data
   (format nil "(defharness \"synth-formal-proj\"
                  :specs [(defspec \"s1\" \"r1\" :accepted)]
                  :obligations [(defobligation \"ob-proof\" :formal-proof
                                  :declaration ~A ~A)
                                ~A]
                  :tasks [(deftask \"t1\"
                            :spec \"s1\"
                            :scope #{\"src/\"}
                            :obligations #{\"ob-proof\"})]
                  :events ~A)"
           (axc:edn-str decl) extra-ob-opts extra-obs events)))

(defun synth-relation-model ()
  (axl:eval-module-to-data
   "(defrelation \"synth-grid\"
      :domains {:mode [:a :b] :slot [1 2]}
      :observations {:quorum :bool :voters :ids :acked :ids}
      :invariants [{:id \"inv-q\"
                    :assert [:implies :quorum [:majority :voters :acked]]}])"))

(deftest spec0012-integration-prelude-helpers
  (let* ((rel (synth-relation-model))
         (pf (synth-proof-decl))
         (wit (axl:eval-module-to-data
               "(defwitness \"synth-w\"
                  :sorts {:x :int}
                  :premise [:>= :x 0]
                  :conclusion [:= :x 3])"))
         (mut (axl:eval-module-to-data
               "(defmutant \"synth-m\"
                  :sorts {:x :int}
                  :premise [:>= :x 0]
                  :conclusion [:> :x 5])"))
         (suite (axl:eval-module-to-data
                 "(defformal-suite \"synth-s\"
                    :timeout-ms 5000
                    :declarations [(defproof \"p1\"
                                     :sorts {:x :int}
                                     :premise [:>= :x 0]
                                     :conclusion [:>= :x 0])
                                   (defwitness \"w1\"
                                     :sorts {:x :int}
                                     :premise [:>= :x 0]
                                     :conclusion [:= :x 1])])")))
    (axrel:compile-model rel)
    (assert-ax-equal (k "proof") (axv:ax-map-get-kw (axsmt:validate-declaration! pf) "kind"))
    (assert-ax-equal (k "witness") (axv:ax-map-get-kw (axsmt:validate-declaration! wit) "kind"))
    (assert-ax-equal (k "mutant") (axv:ax-map-get-kw (axsmt:validate-declaration! mut) "kind"))
    (assert-equal 2 (axv:ax-count (axv:ax-map-get-kw (axsmt:validate-suite! suite) "declarations")))
    ;; Helper kind/id cannot be silently overridden via extra opts
    (let ((spoof (axl:eval-module-to-data
                  "(defproof \"real-id\"
                     :kind :witness
                     :id \"fake-id\"
                     :sorts {:x :int}
                     :premise [:>= :x 0]
                     :conclusion [:>= :x 0])")))
      (assert-ax-equal (k "proof") (axv:ax-map-get-kw spoof "kind"))
      (assert-ax-equal (s "real-id") (axv:ax-map-get-kw spoof "id")))
    ;; Extra unknown field still rejected by closed schema validator
    (assert-axiom-error (:invalid)
      (axsmt:validate-declaration!
       (axl:eval-module-to-data
        "(defproof \"bad\" :unknown 1 :sorts {:x :int} :premise true :conclusion true)")))))

(deftest spec0012-integration-json-parse-sha256-inputs-and-budget
  ;; json-parse basic + nested string braces don't count toward depth
  (let* ((parsed (axl:eval-module-to-data
                  "(json-parse \"{\\\"k\\\":[1,true,null,\\\"{{{{[[[[\\\"]}\")"))
         (items (axv:ax-vec-items (axv:ax-map-get parsed (s "k")))))
    (assert-ax-equal (i 1) (svref items 0))
    (assert-ax-equal axv:+true+ (svref items 1))
    (assert-ax-equal axv:+nil+ (svref items 2)))
  ;; Depth 64 allowed, depth 65 rejected with :invalid
  (let ((ok64 (concatenate 'string (make-string 64 :initial-element #\[)
                           "1"
                           (make-string 64 :initial-element #\])))
        (bad65 (concatenate 'string (make-string 65 :initial-element #\[)
                            "1"
                            (make-string 65 :initial-element #\]))))
    (assert-ax-equal axv:+true+
                     (axl:eval-module-to-data (format nil "(vector? (json-parse ~S))" ok64)))
    (assert-axiom-error (:invalid)
      (axl:eval-module-to-data (format nil "(json-parse ~S)" bad65))))
  ;; Oversized JSON (> 4 MiB) rejected with :invalid
  (let ((huge (concatenate 'string "\"" (make-string (1+ 4194304) :initial-element #\a) "\"")))
    (assert-axiom-error (:invalid)
      (axl:eval-module-to-data (format nil "(json-parse ~S)" huge))))
  ;; Malformed JSON rejected with :invalid (not :operational)
  (assert-axiom-error (:invalid)
    (axl:eval-module-to-data "(json-parse \"{bad\")"))
  (assert-axiom-error (:invalid)
    (axl:eval-module-to-data "(json-parse 123)"))
  ;; sha256-text matches empty string and UTF-8 bytes
  (assert-ax-equal (s "sha256:e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
                   (axl:eval-module-to-data "(sha256-text \"\")"))
  (let ((expected (axc:sha256-bytes (axc:utf8-encode "synth-payload"))))
    (assert-ax-equal (s expected)
                     (axl:eval-module-to-data "(sha256-text \"synth-payload\")")))
  (assert-axiom-error (:invalid)
    (axl:eval-module-to-data "(sha256-text 42)"))
  ;; *inputs* defaults to empty map and receives immutable blob map when supplied
  (assert-ax-equal (m) (axl:eval-module-to-data "*inputs*"))
  (let* ((blob-txt "{\"n\":7}")
         (blob-dig (axc:sha256-bytes (axc:utf8-encode blob-txt)))
         (inputs (axv:pairs->ax-map
                  (list (cons (s "spec")
                              (m "text" (s blob-txt) "sha256" (s blob-dig))))))
         (res (axl:eval-module-to-data
               "(let [b (get *inputs* \"spec\")
                      d (json-parse (get b :text))]
                  {:n (get d \"n\")
                   :sha (get b :sha256)
                   :recomputed (sha256-text (get b :text))})"
               :inputs inputs)))
    (assert-ax-equal (i 7) (axv:ax-map-get-kw res "n"))
    (assert-ax-equal (s blob-dig) (axv:ax-map-get-kw res "sha"))
    (assert-ax-equal (s blob-dig) (axv:ax-map-get-kw res "recomputed")))
  ;; Configurable max-steps budget
  (let ((prog "(defn countdown [n] (if (= n 0) :done (countdown (- n 1)))) (countdown 40)"))
    (assert-axiom-error (:invalid)
      (axl:eval-module-to-data prog :max-steps 50))
    (assert-ax-equal (k "done")
                     (axl:eval-module-to-data prog :max-steps 20000)))
  (let ((axl:*max-step-budget* 20))
    (assert-axiom-error (:invalid)
      (axl:eval-module-to-data "(+ 1 2)"))))

(deftest spec0012-integration-relation-table-harness-obligation
  (let* ((model (synth-relation-model))
         (mk-harness
           (lambda (rows-str)
             (axl:eval-module-to-data
              (format nil "(defharness \"synth-rel-h\"
                             :specs [(defspec \"s1\" \"r1\" :accepted)]
                             :obligations [(defobligation \"ob-rel\" :relation-table
                                             :relation ~A
                                             :rows ~A)]
                             :tasks [(deftask \"t1\" :spec \"s1\" :scope #{\"src/\"} :obligations #{\"ob-rel\"})]
                             :events [])"
                      (axc:edn-str model) rows-str)))))
    ;; Complete valid table -> :allow
    (let ((dec (axh:evaluate-harness
                (funcall mk-harness
                         "[{:mode :a :slot 1 :quorum true  :voters #{1 2 3} :acked #{1 2}}
                           {:mode :a :slot 2 :quorum false :voters #{1 2 3} :acked #{1}}
                           {:mode :b :slot 1 :quorum true  :voters #{1 2 3} :acked #{1 2 3}}
                           {:mode :b :slot 2 :quorum false :voters #{1 2 3} :acked #{}}]"))))
      (assert-ax-equal (k "allow") (axv:ax-map-get-kw dec "verdict")))
    ;; Incomplete valid table -> :defer
    (let ((dec (axh:evaluate-harness
                (funcall mk-harness
                         "[{:mode :a :slot 1 :quorum true :voters #{1 2 3} :acked #{1 2}}]"))))
      (assert-ax-equal (k "defer") (axv:ax-map-get-kw dec "verdict")))
    ;; Incomplete table WITH failing row -> :deny (outranks :defer)
    (let ((dec (axh:evaluate-harness
                (funcall mk-harness
                         "[{:mode :a :slot 1 :quorum true :voters #{1 2 3} :acked #{1}}]"))))
      (assert-ax-equal (k "deny") (axv:ax-map-get-kw dec "verdict")))
    ;; Rows delivered via :observation-recorded :rows
    (let* ((h (axl:eval-module-to-data
               (format nil "(defharness \"synth-rel-obs\"
                              :specs [(defspec \"s1\" \"r1\" :accepted)]
                              :required-observations #{:synth/rows}
                              :obligations [(defobligation \"ob-rel\" :relation-table
                                              :relation ~A
                                              :observation-kind :synth/rows)]
                              :tasks [(deftask \"t1\" :spec \"s1\" :scope #{\"src/\"} :obligations #{\"ob-rel\"})]
                              :events [{:id \"ev1\" :type :observation-recorded
                                        :payload {:kind :synth/rows :complete? true
                                                  :rows [{:mode :a :slot 1 :quorum true  :voters #{1 2 3} :acked #{1 2}}
                                                         {:mode :a :slot 2 :quorum false :voters #{1 2 3} :acked #{1}}
                                                         {:mode :b :slot 1 :quorum true  :voters #{1 2 3} :acked #{1 2 3}}
                                                         {:mode :b :slot 2 :quorum false :voters #{1 2 3} :acked #{}}]}}])"
                       (axc:edn-str model))))
           (dec (axh:evaluate-harness h)))
      (assert-ax-equal (k "allow") (axv:ax-map-get-kw dec "verdict")))))

(deftest spec0012-integration-formal-proof-live-and-offline
  (let* ((decl (synth-proof-decl "synth-p1" 0))
         (harness (synth-proof-harness decl))
         (ok-solver (make-synth-fake-solve-fn
                     (lambda (q)
                       (if (axv:kw-is (axv:ax-map-get-kw q "phase") nil "premise")
                           (m "status" (k "sat"))
                           (m "status" (k "unsat"))))))
         (cex-solver (make-synth-fake-solve-fn
                      (lambda (q)
                        (if (axv:kw-is (axv:ax-map-get-kw q "phase") nil "premise")
                            (m "status" (k "sat"))
                            (m "status" (k "sat") "model" (m "x" (i 0) "y" (i -1)))))))
         (op-solver (make-synth-fake-solve-fn
                     (lambda (q)
                       (declare (ignore q))
                       (m "status" (k "solver-timeout") "error" (s "timeout")))))
         (unk-solver (make-synth-fake-solve-fn
                      (lambda (q)
                        (declare (ignore q))
                        (m "status" (k "unknown") "reason-unknown" (s "incomplete quantifiers"))))))
    ;; Path (a): pinned live allow
    (let ((dec (axh:evaluate-harness harness :solve-fn ok-solver :z3-version "4.13.3")))
      (assert-ax-equal (k "allow") (axv:ax-map-get-kw dec "verdict"))
      (assert-true (axv:ax-map-contains-kw? dec "script-digests"))
      (assert-ax-equal (s "4.13.3") (axv:ax-map-get-kw dec "z3-version")))
    ;; Unpinned live run cannot reach :allow (S7)
    (let ((dec (axh:evaluate-harness harness :solve-fn ok-solver)))
      (assert-ax-equal (k "defer") (axv:ax-map-get-kw dec "verdict"))
      (assert-equal 3 (nth-value 0 (axh:project-agent-gate harness :solve-fn ok-solver))))
    ;; Obligation pin cannot bypass missing CLI pin on live path
    (let* ((h-ob-pin (synth-proof-harness decl :extra-ob-opts ":require-z3-version \"4.13.3\""))
           (dec-unpinned (axh:evaluate-harness h-ob-pin :solve-fn ok-solver))
           (dec-mismatch (axh:evaluate-harness h-ob-pin :solve-fn ok-solver :z3-version "4.12.0")))
      (assert-ax-equal (k "defer") (axv:ax-map-get-kw dec-unpinned "verdict"))
      (assert-ax-equal (k "operational") (axv:ax-map-get-kw dec-mismatch "verdict")))
    ;; Counterexample -> :deny (exit 2)
    (multiple-value-bind (code out)
        (axh:project-agent-gate harness :solve-fn cex-solver :z3-version "4.13.3" :protocol :claude-stop-hook)
      (assert-equal 2 code)
      (assert-ax-equal (s "block") (axv:ax-map-get-kw out "decision")))
    ;; Non-timeout unknown -> :defer (exit 3)
    (assert-equal 3 (nth-value 0 (axh:project-agent-gate harness :solve-fn unk-solver :z3-version "4.13.3")))
    ;; Solver timeout -> :operational (exit 5), never coerced to :satisfied/:unknown
    (multiple-value-bind (code out)
        (axh:project-agent-gate harness :solve-fn op-solver :z3-version "4.13.3" :protocol :claude-stop-hook)
      (assert-equal 5 code)
      (assert-ax-equal (s "block") (axv:ax-map-get-kw out "decision"))
      (assert-ax-equal (k "operational") (axv:ax-get-in out (list (k "axiom") (k "verdict")))))
    ;; Suite precedence: :deny (2) > :operational (5)
    (let* ((h-mix (synth-proof-harness
                   decl
                   :extra-obs "(defobligation \"ob-rel-bad\" :relation-table
                                 :relation {:schema/version 1 :id \"r\"
                                            :domains {:a [1]} :observations {:ok :bool}
                                            :invariants [{:id \"i\" :assert :ok}]}
                                 :rows [{:a 1 :ok false}])"))
           (dec (axh:evaluate-harness h-mix :solve-fn op-solver :z3-version "4.13.3")))
      (assert-ax-equal (k "deny") (axv:ax-map-get-kw dec "verdict")))
    ;; Path (b): Offline S6(b) digest-bound evidence
    (let* ((queries (axsmt:compile-declaration-queries decl))
           (sd-map (axv:pairs->ax-map
                    (mapcar (lambda (q)
                              (cons (axv:ax-map-get-kw q "phase")
                                    (axv:ax-map-get-kw q "script-digest")))
                            queries)))
           (dd (axsmt:declaration-digest decl :z3-version "4.13.3"))
           (ev-ok (axv:ax-vec-of
                   (m "id" (s "ev1")
                      "type" (k "evidence-recorded")
                      "payload" (m "obligation" (s "ob-proof")
                                   "declaration-digest" (s dd)
                                   "script-digests" sd-map
                                   "z3-version" (s "4.13.3")
                                   "verdict" (k "allow")
                                   "reason" (k "proved")))))
           (h-ev-ok (axv:ax-map-assoc-kw harness "events" ev-ok))
           ;; Valid offline evidence with pin -> :allow
           (dec-ok (axh:evaluate-harness h-ev-ok :z3-version "4.13.3"))
           ;; Missing pin -> :defer :unpinned-solver
           (dec-unpin (axh:evaluate-harness h-ev-ok))
           ;; Wrong expected version -> :defer :stale-evidence
           (dec-stale-ver (axh:evaluate-harness h-ev-ok :z3-version "4.12.2"))
           ;; Tampered script digest -> :defer :stale-evidence
           (bad-sd (axv:ax-map-assoc-kw sd-map "premise" (s (format nil "sha256:~64,'0D" 0))))
           (h-bad-sd (axv:ax-map-assoc-kw
                      harness "events"
                      (axv:ax-vec-of
                       (m "id" (s "ev1") "type" (k "evidence-recorded")
                          "payload" (m "obligation" (s "ob-proof")
                                       "declaration-digest" (s dd)
                                       "script-digests" bad-sd
                                       "z3-version" (s "4.13.3")
                                       "verdict" (k "allow"))))))
           (dec-bad-sd (axh:evaluate-harness h-bad-sd :z3-version "4.13.3"))
           ;; Malformed evidence record -> :invalid
           (h-mal (axv:ax-map-assoc-kw
                   harness "events"
                   (axv:ax-vec-of
                    (m "id" (s "ev1") "type" (k "evidence-recorded")
                       "payload" (m "obligation" (s "ob-proof") "passed?" axv:+true+))))))
      (assert-ax-equal (k "allow") (axv:ax-map-get-kw dec-ok "verdict"))
      (assert-ax-equal (k "defer") (axv:ax-map-get-kw dec-unpin "verdict"))
      (assert-ax-equal (k "unpinned-solver")
                       (axv:ax-map-get-kw (svref (axv:ax-vec-items (axv:ax-map-get-kw dec-unpin "obligations")) 0)
                                          "obligation/reason"))
      (assert-ax-equal (k "defer") (axv:ax-map-get-kw dec-stale-ver "verdict"))
      (assert-ax-equal (k "stale-evidence")
                       (axv:ax-map-get-kw (svref (axv:ax-vec-items (axv:ax-map-get-kw dec-stale-ver "obligations")) 0)
                                          "obligation/reason"))
      (assert-ax-equal (k "defer") (axv:ax-map-get-kw dec-bad-sd "verdict"))
      (assert-ax-equal (k "stale-evidence")
                       (axv:ax-map-get-kw (svref (axv:ax-vec-items (axv:ax-map-get-kw dec-bad-sd "obligations")) 0)
                                          "obligation/reason"))
      (assert-axiom-error (:invalid)
        (axh:evaluate-harness h-mal :z3-version "4.13.3")))))

(deftest spec0012-integration-decision-digest-sensitivity
  (let* ((d1 (synth-proof-decl "synth-dig" 0))
         (d2 (synth-proof-decl "synth-dig" 1))
         (h1 (synth-proof-harness d1))
         (h2 (synth-proof-harness d2))
         (ok-solver (make-synth-fake-solve-fn
                     (lambda (q)
                       (if (axv:kw-is (axv:ax-map-get-kw q "phase") nil "premise")
                           (m "status" (k "sat"))
                           (m "status" (k "unsat"))))))
         (b1 (axv:pairs->ax-map (list (cons (s "spec") (s (format nil "sha256:~64,'aD" 0))))))
         (b2 (axv:pairs->ax-map (list (cons (s "spec") (s (format nil "sha256:~64,'bD" 0))))))
         (id-base (axv:ax-map-get-kw (axh:evaluate-harness h1 :solve-fn ok-solver :z3-version "4.13.3" :blob-digests b1)
                                     "decision/id"))
         (id-repeat (axv:ax-map-get-kw (axh:evaluate-harness h1 :solve-fn ok-solver :z3-version "4.13.3" :blob-digests b1)
                                       "decision/id"))
         (id-ver (axv:ax-map-get-kw (axh:evaluate-harness h1 :solve-fn ok-solver :z3-version "4.13.4" :blob-digests b1)
                                    "decision/id"))
         (id-blob (axv:ax-map-get-kw (axh:evaluate-harness h1 :solve-fn ok-solver :z3-version "4.13.3" :blob-digests b2)
                                     "decision/id"))
         (id-script (axv:ax-map-get-kw (axh:evaluate-harness h2 :solve-fn ok-solver :z3-version "4.13.3" :blob-digests b1)
                                       "decision/id")))
    (assert-ax-equal id-base id-repeat)
    (assert-not-ax-equal id-base id-ver)
    (assert-not-ax-equal id-base id-blob)
    (assert-not-ax-equal id-base id-script)))

(deftest spec0012-integration-m3-rule-head-spoof-rejected
  ;; Injecting derived rule head :spec0012-meta-verified into :observation-recorded -> :invalid
  (let* ((base (axl:eval-module-to-data
                (read-file-utf8 "examples/formal-meta-capabilities/03-verified-target-allow.axl")))
         (events (axv:ax-map-get-kw base "events"))
         (spoof-ev (m "id" (s "ev-spoof")
                      "type" (k "observation-recorded")
                      "payload" (m "kind" (k "smt/proof-audit")
                                   "complete?" axv:+true+
                                   "facts" (v (v (k "spec0012-meta-verified") (s "run-2"))))))
         (h-obs-spoof (axv:ax-map-assoc-kw base "events" (axv:ax-vec-conj events spoof-ev)))
         (h-top-spoof (axv:ax-map-assoc-kw base "facts" (v (v (k "spec0012-meta-verified") (s "run-1"))))))
    (assert-axiom-error (:invalid :substr "rule-head")
      (axh:evaluate-harness h-obs-spoof))
    (assert-axiom-error (:invalid :substr "rule-head")
      (axh:evaluate-harness h-top-spoof))))

(deftest spec0012-integration-lang-spec-and-cli-validation
  (let* ((spec-json (axc:json-str (axh:lang-spec-value))))
    (dolist (tok '("relation-table" "formal-proof" "subset?" "majority"
                   "json-parse" "sha256-text" "defrelation" "defproof"
                   "defwitness" "defmutant" "defformal-suite"
                   "prove" "check-relation"))
      (assert-true (search tok spec-json :test #'char=)
                   (format nil "lang-spec missing ~S" tok))))
  ;; CLI validation errors for prove and check-relation
  (with-temp-dir (td "axiom-0012-cli-")
    (let ((blob-a (concatenate 'string td "/a.json"))
          (bad-decl (concatenate 'string td "/bad.axl")))
      (axfs:write-file-utf8 blob-a "{\"ok\":true}")
      (axfs:write-file-utf8 bad-decl "(defproof \"bad\" :sorts {:x :int :y :real} :premise [:= :x :y] :conclusion true)")
      ;; Missing input -> 4
      (assert-equal 4 (nth-value 0 (axcli:run-args '("prove"))))
      (assert-equal 4 (nth-value 0 (axcli:run-args '("check-relation"))))
      ;; Malformed / duplicate --blob -> 4
      (assert-equal 4 (nth-value 0 (axcli:run-args (list "prove" "--input" bad-decl "--blob" "noequals"))))
      (assert-equal 4 (nth-value 0 (axcli:run-args (list "prove" "--input" bad-decl
                                                         "--blob" (format nil "a=~A" blob-a)
                                                         "--blob" (format nil "a=~A" blob-a)))))
      ;; Missing blob file -> 5
      (assert-equal 5 (nth-value 0 (axcli:run-args (list "prove" "--input" bad-decl
                                                         "--blob" (format nil "a=~A/missing.json" td)))))
      ;; Mixed Int/Real declaration rejected with exit 4 before touching Z3
      (assert-equal 4 (nth-value 0 (axcli:run-args (list "prove" "--input" bad-decl "--z3" "/nonexistent/z3")))))))
