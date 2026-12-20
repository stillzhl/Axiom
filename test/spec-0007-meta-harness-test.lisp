;;;; Spec 0007 Meta-Harness Language (.axl), K3 Logic & Stratification,
;;;; Quarantine, v1 Lowering, Scaffold, Lang-Spec, JSON Output, and
;;;; Circuit Breaker Showcase Tests.

(in-package #:axiom.test)

(deftest spec0007-axl-bounds-macros-and-quasiquote
  ;; Quasiquote / unquote / unquote-splicing + pure macros (AXL vector params)
  (let ((data (axl:eval-module-to-data
               "(defmacro mk [a & bs] `[~a ~@bs])
                (mk 1 2 3)")))
    (assert-ax-equal (v (i 1) (i 2) (i 3)) data))
  ;; Step-budget termination enforced on infinite recursion
  (assert-axiom-error (:invalid)
    (axl:eval-module-to-data "(defn spin [n] (spin (+ n 1))) (spin 0)"))
  ;; Forbidden host primitives never reachable
  (assert-axiom-error (:invalid)
    (axl:eval-module-to-data "(eval '(+ 1 2))"))
  ;; Macro-expansion depth bound enforced
  (assert-axiom-error (:invalid)
    (axl:eval-module-to-data "(defmacro inf [x] `(inf ~x)) (inf 1)")))

(deftest spec0007-k3-logic-stratification-and-taint
  ;; Kleene K3 tables over :satisfied / :violated / :unknown
  (assert-ax-equal (k "unknown") (axlog:k3-and (list (k "satisfied") (k "unknown"))))
  (assert-ax-equal (k "violated") (axlog:k3-and (list (k "violated") (k "unknown"))))
  (assert-ax-equal (k "satisfied") (axlog:k3-or (list (k "satisfied") (k "unknown"))))
  (assert-ax-equal (k "unknown") (axlog:k3-not (k "unknown")))
  ;; Negative recursion / unstratifiable cycle rejected!
  (assert-axiom-error (:invalid)
    (axlog:validate-stratified!
     (list (m "id" (axv:sym "bad-a")
              "head" (v (k "p") (k "?x"))
              "body" (v (v (k "not") (v (k "q") (k "?x")))))
           (m "id" (axv:sym "bad-b")
              "head" (v (k "q") (k "?x"))
              "body" (v (v (k "not") (v (k "p") (k "?x"))))))))
  ;; Transitive taint propagation vs clean derivation when :nemesis/log is missing
  (let* ((h (axl:eval-module-to-data
             "(defharness \"taint-test\"
                :specs [(defspec \"s1\" \"r1\" :verified)]
                :required-observations #{:sim/cluster-trace :nemesis/log}
                :obligations [(defobligation \"ob-clean\" :horn-goal :goal [:hop \"run-1\"])
                              (defobligation \"ob-taint\" :horn-goal :goal [:tainted \"run-1\"])]
                :rules [(defrule r-obs [:has-trace ?id] :- [:observation :sim/cluster-trace ?id])
                        (defrule r-base [:step ?id] :- [:has-trace ?id])
                        (defrule r-hop [:hop ?id] :- [:step ?id])
                        (defrule r-taint-src [:taint-src ?id] :- [:nemesis/log ?id])
                        (defrule r-taint-hop [:tainted ?id] :- [:taint-src ?id])]
                :tasks [(deftask \"t1\" :spec \"s1\" :scope #{\"src/\"} :obligations #{\"ob-clean\" \"ob-taint\"})]
                :events [{:id \"ev1\" :type :observation-recorded
                          :payload {:observation/kind :sim/cluster-trace
                                    :complete? true
                                    :facts [[:observation :sim/cluster-trace \"run-1\"]]}}])"))
         (dec (axh:evaluate-harness h))
         (obs (axv:ax-vec-items (axv:ax-map-get-kw dec "obligations"))))
    (assert-ax-equal (k "satisfied") (axv:ax-map-get-kw (svref obs 0) "obligation/truth"))
    (assert-ax-equal (k "unknown") (axv:ax-map-get-kw (svref obs 1) "obligation/truth"))
    (assert-ax-equal (k "defer") (axv:ax-map-get-kw dec "verdict"))))

(deftest spec0007-v2-synthetic-examples-quarantine-and-lowering
  ;; 1. Allow harness & claim quarantine
  (let* ((h (axl:eval-module-to-data (read-file-utf8 "examples/synthetic-meta-harness/dist-consensus-allow.axl")))
         (dec (axh:evaluate-harness h)))
    (assert-ax-equal (k "allow") (axv:ax-map-get-kw dec "verdict"))
    (assert-equal 1 (axv:ax-count (axv:ax-map-get-kw dec "quarantined-claims"))))
  ;; 2. Split-brain deny & query goal
  (let* ((h (axl:eval-module-to-data (read-file-utf8 "examples/synthetic-meta-harness/dist-consensus-split-brain-deny.axl")))
         (dec (axh:evaluate-harness h))
         (q (axh:query-harness h (axl:eval-goal-form "[:two-leaders 7]"))))
    (assert-ax-equal (k "deny") (axv:ax-map-get-kw dec "verdict"))
    (assert-ax-equal (k "satisfied") (axv:ax-map-get-kw q "query/truth")))
  ;; 3. Missing observation defer (non-vacuous :forall over empty domain)
  (let* ((h (axl:eval-module-to-data (read-file-utf8 "examples/synthetic-meta-harness/dist-consensus-missing-trace-defer.axl")))
         (dec (axh:evaluate-harness h)))
    (assert-ax-equal (k "defer") (axv:ax-map-get-kw dec "verdict")))
  ;; 4. Lower v2 -> v1 produces exact pinned allow.edn decision digest
  (let* ((h (axl:eval-module-to-data (read-file-utf8 "examples/synthetic-meta-harness/v1-lowered-allow.axl")))
         (v1 (axh:lower-harness-to-v1 h))
         (dec (axk1:evaluate v1)))
    (assert-ax-equal (k "allow") (axv:ax-map-get-kw dec "result"))
    (assert-equal "sha256:070bc167500b6b1300e3c15022b845b8b5ed2926bd9d4de3e8d70d4670ef50a2"
                  (axv:ax-str-val (axv:ax-map-get-kw dec "decision/id")))))

(deftest spec0007-scaffold-lang-spec-json-and-circuit-breaker-showcase
  ;; lang-spec and JSON output
  (multiple-value-bind (c spec) (axcli:run-args '("lang-spec"))
    (assert-equal 0 c)
    (assert-true (axv:ax-map-p spec))
    (assert-true (plusp (length (axc:json-str spec)))))
  ;; scaffold templates evaluate & validate cleanly
  (dolist (tpl '("distributed-systems" "default"))
    (let* ((src (axh:scaffold-template "synth-proj" tpl))
           (data (axl:eval-module-to-data src)))
      (axh:validate-harness! data)
      (let ((dec (axh:evaluate-harness data)))
        (assert-true (member (axv:ax-kw-name (axv:ax-map-get-kw dec "verdict"))
                             '("allow" "deny" "defer") :test #'string=)
                     tpl))))
  ;; Circuit breaker 4-stage showcase (01 defer -> 02 deny -> 03 allow -> 04 v1-lowered allow)
  (let ((expectations '(("examples/circuit-breaker/01-bootstrap-defer.axl" 3 "defer")
                        ("examples/circuit-breaker/02-buggy-half-open-deny.axl" 2 "deny")
                        ("examples/circuit-breaker/03-verified-allow.axl" 0 "allow"))))
    (dolist (row expectations)
      (destructuring-bind (path exp-exit exp-res) row
        (multiple-value-bind (code out) (axcli:run-args (list "evaluate" "--input" path))
          (assert-equal exp-exit code path)
          (assert-ax-equal (k exp-res) (axv:ax-map-get-kw out "verdict") path)))))
  ;; Stage 4 lowers to strict v1 EDN and evaluates to :allow (exit 0)
  (multiple-value-bind (c-low v1-scen)
      (axcli:run-args '("lower-v1" "--input" "examples/circuit-breaker/04-v1-lowered-allow.axl"))
    (assert-equal 0 c-low)
    (assert-ax-equal (k "allow") (axv:ax-map-get-kw (axk1:evaluate v1-scen) "result"))))
