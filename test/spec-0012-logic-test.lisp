;;;; Spec 0012 Grounded Kleene K3 Arithmetic (:is, :count) and Set/Quorum
;;;; Builtins (:subset?, :majority) Tests.

(in-package #:axiom.test)

(defun eval-single-goal (goal &optional facts)
  (let ((kb (axlog:solve-rules facts nil)))
    (axlog:evaluate-goal kb goal nil)))

(defun query-single-goal (goal &optional facts)
  (let ((kb (axlog:solve-rules facts nil)))
    (axlog:query-goal kb goal)))

(deftest spec0012-logic-is-arithmetic-and-count
  ;; Basic operations, n-ary folds, unary negation, nested expressions
  (let ((cases (list
                (list (v (k "is") (k "?x") (v (k "+"))) 0)
                (list (v (k "is") (k "?x") (v (k "+") (i 7))) 7)
                (list (v (k "is") (k "?x") (v (k "+") (i 2) (i 3) (i 5))) 10)
                (list (v (k "is") (k "?x") (v (k "-") (i 9))) -9)
                (list (v (k "is") (k "?x") (v (k "-") (i 10) (i 3))) 7)
                (list (v (k "is") (k "?x") (v (k "-") (i 10) (i 3) (i 4))) 3)
                (list (v (k "is") (k "?x") (v (k "*"))) 1)
                (list (v (k "is") (k "?x") (v (k "*") (i 6))) 6)
                (list (v (k "is") (k "?x") (v (k "*") (i 2) (i -3) (i 4))) -24)
                (list (v (k "is") (k "?x") (v (k "abs") (i -17))) 17)
                (list (v (k "is") (k "?x") (v (k "abs") (i 0))) 0)
                (list (v (k "is") (k "?x") (v (k "abs") (i 17))) 17)
                (list (v (k "is") (k "?x") (v (k "min") (i 4))) 4)
                (list (v (k "is") (k "?x") (v (k "min") (i 4) (i -2) (i 9))) -2)
                (list (v (k "is") (k "?x") (v (k "max") (i 4))) 4)
                (list (v (k "is") (k "?x") (v (k "max") (i 4) (i -2) (i 9))) 9)
                ;; Truncating quot and rem including negative operands
                (list (v (k "is") (k "?x") (v (k "quot") (i 7) (i 3))) 2)
                (list (v (k "is") (k "?x") (v (k "rem") (i 7) (i 3))) 1)
                (list (v (k "is") (k "?x") (v (k "quot") (i -7) (i 3))) -2)
                (list (v (k "is") (k "?x") (v (k "rem") (i -7) (i 3))) -1)
                (list (v (k "is") (k "?x") (v (k "quot") (i 7) (i -3))) -2)
                (list (v (k "is") (k "?x") (v (k "rem") (i 7) (i -3))) 1)
                (list (v (k "is") (k "?x") (v (k "quot") (i -7) (i -3))) 2)
                (list (v (k "is") (k "?x") (v (k "rem") (i -7) (i -3))) -1)
                (list (v (k "is") (k "?x") (v (k "rem") (i axv:+int64-min+) (i -1))) 0)
                ;; Nested expression and :count on sets and vectors
                (list (v (k "is") (k "?x")
                         (v (k "+")
                            (v (k "*") (i 2) (v (k "-") (i 3) (i 5)))
                            (v (k "abs") (i -10))))
                      6)
                (list (v (k "is") (k "?x") (v (k "count") (st (i 1) (i 2) (i 3)))) 3)
                (list (v (k "is") (k "?x") (v (k "count") (st))) 0)
                (list (v (k "is") (k "?x") (v (k "count") (v (s "a") (s "b")))) 2)
                (list (v (k "is") (k "?x") (v (k "count") (v))) 0)
                (list (v (k "is") (k "?x")
                         (v (k "+")
                            (v (k "count") (st (i 1) (i 2)))
                            (v (k "count") (v (i 10) (i 20) (i 30)))))
                      5))))
    (dolist (pair cases)
      (destructuring-bind (goal expected) pair
        (let* ((res (query-single-goal goal))
               (matches (axv:ax-vec-items (axv:ax-map-get-kw res "query/matches")))
               (bound-goal (axv:ax-map-get-kw (svref matches 0) "goal")))
          (assert-ax-equal (k "satisfied") (axv:ax-map-get-kw res "query/truth"))
          (assert-ax-equal (i expected) (svref (axv:ax-vec-items bound-goal) 1))))))
  ;; Truncating identity a = b * quot(a, b) + rem(a, b) via :and binding chain
  (dolist (pair '((7 3) (-7 3) (7 -3) (-7 -3) (1 5) (-1 5)))
    (destructuring-bind (a b) pair
      (let* ((goal (v (k "and")
                      (v (k "is") (k "?q") (v (k "quot") (i a) (i b)))
                      (v (k "is") (k "?r") (v (k "rem") (i a) (i b)))
                      (v (k "is") (k "?recon")
                         (v (k "+") (v (k "*") (i b) (k "?q")) (k "?r")))
                      (v (k "=") (k "?recon") (i a))))
             (res (query-single-goal goal)))
        (assert-ax-equal (k "satisfied") (axv:ax-map-get-kw res "query/truth"))))))

(deftest spec0012-logic-is-binding-and-ungrounded
  ;; Already bound / ground target: match -> :satisfied, mismatch -> :violated
  (assert-ax-equal (k "satisfied")
                   (eval-single-goal (v (k "is") (i 5) (v (k "+") (i 2) (i 3)))))
  (assert-ax-equal (k "violated")
                   (eval-single-goal (v (k "is") (i 6) (v (k "+") (i 2) (i 3)))))
  ;; Wildcard target succeeds without binding
  (assert-ax-equal (k "satisfied")
                   (eval-single-goal (v (k "is") (k "?_") (v (k "+") (i 2) (i 3)))))
  ;; Ungrounded input yields :unknown without binding ?out
  (let* ((goal (v (k "is") (k "?out") (v (k "+") (k "?missing") (i 1))))
         (res (query-single-goal goal))
         (m0 (svref (axv:ax-vec-items (axv:ax-map-get-kw res "query/matches")) 0))
         (g0 (axv:ax-map-get-kw m0 "goal")))
    (assert-ax-equal (k "unknown") (axv:ax-map-get-kw res "query/truth"))
    (assert-ax-equal (k "?out") (svref (axv:ax-vec-items g0) 1)))
  ;; Self-referential ?out cannot ground itself in its own expr
  (let* ((goal (v (k "is") (k "?x") (v (k "+") (k "?x") (i 1))))
         (res (query-single-goal goal))
         (m0 (svref (axv:ax-vec-items (axv:ax-map-get-kw res "query/matches")) 0))
         (g0 (axv:ax-map-get-kw m0 "goal")))
    (assert-ax-equal (k "unknown") (axv:ax-map-get-kw res "query/truth"))
    (assert-ax-equal (k "?x") (svref (axv:ax-vec-items g0) 1)))
  ;; Ungrounded operand inside :count vector returns :unknown
  (assert-ax-equal (k "unknown")
                   (eval-single-goal (v (k "is") (k "?n") (v (k "count") (v (i 1) (k "?u"))))))
  ;; (not [:is ?out [:ungrounded]]) stays :unknown
  (assert-ax-equal (k "unknown")
                   (eval-single-goal (v (k "not") (v (k "is") (k "?out") (v (k "+") (k "?u") (i 1)))))))

(deftest spec0012-logic-is-fail-closed-errors
  ;; Division/remainder by zero and all int64 overflow/underflow cases MUST signal :invalid
  (assert-axiom-error (:invalid :reason "division-by-zero")
    (eval-single-goal (v (k "is") (k "?x") (v (k "quot") (i 1) (i 0)))))
  (assert-axiom-error (:invalid :reason "division-by-zero")
    (eval-single-goal (v (k "is") (k "?x") (v (k "rem") (i 1) (i 0)))))
  (assert-axiom-error (:invalid :reason "int64-overflow")
    (eval-single-goal (v (k "is") (k "?x") (v (k "+") (i axv:+int64-max+) (i 1)))))
  (assert-axiom-error (:invalid :reason "int64-overflow")
    (eval-single-goal (v (k "is") (k "?x") (v (k "-") (i axv:+int64-min+) (i 1)))))
  (assert-axiom-error (:invalid :reason "int64-overflow")
    (eval-single-goal (v (k "is") (k "?x") (v (k "*") (i axv:+int64-min+) (i -1)))))
  (assert-axiom-error (:invalid :reason "int64-overflow")
    (eval-single-goal (v (k "is") (k "?x") (v (k "-") (i axv:+int64-min+)))))
  (assert-axiom-error (:invalid :reason "int64-overflow")
    (eval-single-goal (v (k "is") (k "?x") (v (k "abs") (i axv:+int64-min+)))))
  (assert-axiom-error (:invalid :reason "int64-overflow")
    (eval-single-goal (v (k "is") (k "?x") (v (k "quot") (i axv:+int64-min+) (i -1)))))
  ;; Intermediate overflow is rejected even if final value would fit in int64
  (assert-axiom-error (:invalid :reason "int64-overflow")
    (eval-single-goal (v (k "is") (k "?x") (v (k "+") (i axv:+int64-max+) (i 1) (i -1)))))
  (assert-axiom-error (:invalid :reason "int64-overflow")
    (eval-single-goal (v (k "is") (k "?x") (v (k "*") (i axv:+int64-max+) (i 2) (i 0)))))
  ;; CRITICAL (S3): (not [:is ...]) MUST propagate :invalid, NEVER flip to :satisfied!
  (assert-axiom-error (:invalid :reason "division-by-zero")
    (eval-single-goal (v (k "not") (v (k "is") (k "?x") (v (k "quot") (i 1) (i 0))))))
  (assert-axiom-error (:invalid :reason "int64-overflow")
    (eval-single-goal (v (k "not") (v (k "is") (k "?x") (v (k "+") (i axv:+int64-max+) (i 1))))))
  (assert-axiom-error (:invalid :reason "int64-overflow")
    (eval-single-goal (v (k "not") (v (k "is") (k "?x") (v (k "abs") (i axv:+int64-min+))))))
  ;; Invalid expression shapes and :count on non-set/vec
  (assert-axiom-error (:invalid)
    (eval-single-goal (v (k "is") (k "?x") (v (k "count") (s "abc")))))
  (assert-axiom-error (:invalid)
    (eval-single-goal (v (k "is") (k "?x") (v (k "count") (m "a" (i 1))))))
  (assert-axiom-error (:invalid)
    (eval-single-goal (v (k "is") (k "?x") (v (k "unknown-op") (i 1) (i 2)))))
  (assert-axiom-error (:invalid)
    (eval-single-goal (v (k "is") (k "?x") (v (k "min")))))
  (assert-axiom-error (:invalid)
    (eval-single-goal (v (k "is") (k "?x") (v))))
  (assert-axiom-error (:invalid)
    (eval-single-goal (k "is"))))

(deftest spec0012-logic-subset-and-majority
  ;; :subset?
  (assert-ax-equal (k "satisfied")
                   (eval-single-goal (v (k "subset?") (st) (st))))
  (assert-ax-equal (k "satisfied")
                   (eval-single-goal (v (k "subset?") (st) (st (i 1) (i 2)))))
  (assert-ax-equal (k "satisfied")
                   (eval-single-goal (v (k "subset?") (st (i 1) (i 2)) (st (i 1) (i 2) (i 3)))))
  (assert-ax-equal (k "violated")
                   (eval-single-goal (v (k "subset?") (st (i 1) (i 4)) (st (i 1) (i 2) (i 3)))))
  (assert-ax-equal (k "unknown")
                   (eval-single-goal (v (k "subset?") (k "?a") (st (i 1) (i 2)))))
  (assert-ax-equal (k "unknown")
                   (eval-single-goal (v (k "subset?") (st (k "?a")) (st (i 1) (i 2)))))
  (assert-axiom-error (:invalid)
    (eval-single-goal (v (k "subset?") (st (i 1)) (v (i 1) (i 2)))))
  (assert-axiom-error (:invalid)
    (eval-single-goal (v (k "subset?") (st (i 1)))))
  (assert-axiom-error (:invalid)
    (eval-single-goal (v (k "not") (v (k "subset?") (st (i 1)) (v (i 1))))))
  ;; :majority (exact integer arithmetic 2 * |voters ∩ acked| > |voters|)
  (assert-ax-equal (k "satisfied")
                   (eval-single-goal (v (k "majority") (st (i 1) (i 2) (i 3)) (st (i 1) (i 2)))))
  (assert-ax-equal (k "violated")
                   (eval-single-goal (v (k "majority") (st (i 1) (i 2) (i 3)) (st (i 1)))))
  (assert-ax-equal (k "violated")
                   (eval-single-goal (v (k "majority") (st (i 1) (i 2) (i 3) (i 4)) (st (i 1) (i 2)))))
  (assert-ax-equal (k "satisfied")
                   (eval-single-goal (v (k "majority") (st (i 1) (i 2) (i 3) (i 4)) (st (i 1) (i 2) (i 3)))))
  ;; Empty voters -> 0 > 0 is false (:violated)
  (assert-ax-equal (k "violated")
                   (eval-single-goal (v (k "majority") (st) (st (i 1) (i 2)))))
  ;; Non-voter acks ignored via intersection with voters
  (assert-ax-equal (k "violated")
                   (eval-single-goal (v (k "majority") (st (i 1) (i 2) (i 3)) (st (i 1) (i 9) (i 10) (i 11)))))
  (assert-ax-equal (k "unknown")
                   (eval-single-goal (v (k "majority") (k "?v") (st (i 1)))))
  (assert-ax-equal (k "unknown")
                   (eval-single-goal (v (k "majority") (st (i 1) (i 2)) (k "?a"))))
  (assert-axiom-error (:invalid)
    (eval-single-goal (v (k "majority") (st (i 1) (i 2)) (s "bad"))))
  (assert-axiom-error (:invalid)
    (eval-single-goal (v (k "majority") (st (i 1)))))
  (assert-axiom-error (:invalid)
    (eval-single-goal (v (k "not") (v (k "majority") (st (i 1)) (s "bad"))))))

(deftest spec0012-logic-stratification-and-chaining
  ;; Builtins :is, :subset?, :majority rejected in rule heads
  (dolist (op '("is" "subset?" "majority"))
    (assert-axiom-error (:invalid)
      (axlog:validate-stratified!
       (list (m "id" (axv:sym "synth-bad-head")
                "head" (v (k op) (k "?a") (k "?b"))
                "body" (v (v (k "synth-src") (k "?a") (k "?b"))))))))
  ;; Malformed :is arity in rule body rejected
  (assert-axiom-error (:invalid)
    (axlog:validate-stratified!
     (list (m "id" (axv:sym "synth-bad-is")
              "head" (v (k "synth-out") (k "?a"))
              "body" (v (v (k "is") (k "?a")))))))
  ;; Bare :is keyword in rule body rejected
  (assert-axiom-error (:invalid)
    (axlog:validate-stratified!
     (list (m "id" (axv:sym "synth-bare-is")
              "head" (v (k "synth-out"))
              "body" (v (k "is"))))))
  ;; Rule chaining: ?out bound by :is used in subsequent [:> ?out 5] and second :is
  (let* ((facts (list (v (k "synth-sample") (s "s1") (i 4))
                      (v (k "synth-sample") (s "s2") (i 2))
                      (v (k "synth-quorum") (s "q1") (st (i 1) (i 2) (i 3)) (st (i 1) (i 2)))
                      (v (k "synth-quorum") (s "q2") (st (i 1) (i 2) (i 3)) (st (i 1) (i 9)))))
         (rules (list (m "id" (axv:sym "synth-chain")
                         "head" (v (k "synth-large-double") (k "?id") (k "?doubled"))
                         "body" (v (v (k "synth-sample") (k "?id") (k "?n"))
                                   (v (k "is") (k "?doubled") (v (k "*") (k "?n") (i 2)))
                                   (v (k ">") (k "?doubled") (i 5))))
                      ;; :is used before its input is bound -> :unknown, head remains non-ground, not derived
                      (m "id" (axv:sym "synth-bad-order")
                         "head" (v (k "synth-never") (k "?y"))
                         "body" (v (v (k "is") (k "?y") (v (k "+") (k "?n") (i 1)))
                                   (v (k "synth-sample") (s "s1") (k "?n"))))
                      ;; Bound ?out unified against second :is (match vs mismatch)
                      (m "id" (axv:sym "synth-recheck")
                         "head" (v (k "synth-even") (k "?id"))
                         "body" (v (v (k "synth-sample") (k "?id") (k "?n"))
                                   (v (k "is") (k "?out") (v (k "rem") (k "?n") (i 2)))
                                   (v (k "is") (k "?out") (i 0))))
                      ;; Majority + subset? chaining
                      (m "id" (axv:sym "synth-valid-q")
                         "head" (v (k "synth-quorum-ok") (k "?qid"))
                         "body" (v (v (k "synth-quorum") (k "?qid") (k "?voters") (k "?acked"))
                                   (v (k "subset?") (k "?acked") (k "?voters"))
                                   (v (k "majority") (k "?voters") (k "?acked"))))))
         (kb (axlog:solve-rules facts rules)))
    (assert-ax-equal (k "satisfied")
                     (axlog:evaluate-goal kb (v (k "synth-large-double") (s "s1") (i 8)) nil))
    (assert-ax-equal (k "violated")
                     (axlog:evaluate-goal kb (v (k "synth-large-double") (s "s2") (i 4)) nil))
    (assert-ax-equal (k "violated")
                     (axlog:evaluate-goal kb (v (k "synth-never") (i 5)) nil))
    (assert-ax-equal (k "satisfied")
                     (axlog:evaluate-goal kb (v (k "synth-even") (s "s1")) nil))
    (assert-ax-equal (k "satisfied")
                     (axlog:evaluate-goal kb (v (k "synth-even") (s "s2")) nil))
    (assert-ax-equal (k "satisfied")
                     (axlog:evaluate-goal kb (v (k "synth-quorum-ok") (s "q1")) nil))
    (assert-ax-equal (k "violated")
                     (axlog:evaluate-goal kb (v (k "synth-quorum-ok") (s "q2")) nil)))
  ;; Non-error negation still flips :violated -> :satisfied and :satisfied -> :violated
  (assert-ax-equal (k "satisfied")
                   (eval-single-goal (v (k "not") (v (k "is") (i 9) (v (k "+") (i 2) (i 3))))))
  (assert-ax-equal (k "violated")
                   (eval-single-goal (v (k "not") (v (k "is") (i 5) (v (k "+") (i 2) (i 3))))))
  ;; K3 taint propagation through :is + bound ?out mismatch in a rule
  (let* ((facts (list (v (k "synth-sample") (s "s1") (i 4))
                      (v (k "synth-sample") (s "s3") (i 3))))
         (rules (list (m "id" (axv:sym "synth-odd")
                         "head" (v (k "synth-odd") (k "?id"))
                         "body" (v (v (k "synth-sample") (k "?id") (k "?n"))
                                   (v (k "is") (k "?out") (v (k "rem") (k "?n") (i 2)))
                                   (v (k "is") (k "?out") (i 1))))
                      (m "id" (axv:sym "synth-tainted-is")
                         "head" (v (k "synth-tainted-sum") (k "?id") (k "?sum"))
                         "body" (v (v (k "synth-missing") (k "?id") (k "?x"))
                                   (v (k "is") (k "?sum") (v (k "+") (k "?x") (i 1)))))))
         (kb (axlog:solve-rules facts rules
                                :required-obs '("synth-missing")
                                :present-obs nil)))
    (assert-ax-equal (k "violated")
                     (axlog:evaluate-goal kb (v (k "synth-odd") (s "s1")) nil))
    (assert-ax-equal (k "satisfied")
                     (axlog:evaluate-goal kb (v (k "synth-odd") (s "s3")) nil))
    (multiple-value-bind (tr proof)
        (axlog:evaluate-goal kb (v (k "synth-tainted-sum") (s "x1") (i 5)) nil)
      (assert-ax-equal (k "unknown") tr)
      (assert-true (axv:ax-vec-p (axv:ax-map-get-kw proof "proof/missing-observations")))
      (assert-equal 1 (axv:ax-count (axv:ax-map-get-kw proof "proof/missing-observations")))))
  ;; End-to-end AXL harness integration with defrule + :is + :subset? + :majority + :forall
  (let* ((h (axl:eval-module-to-data
             "(defharness \"synth-logic-harness\"
                :specs [(defspec \"synth-s1\" \"r1\" :verified)]
                :required-observations #{:synth/batch}
                :obligations [(defobligation \"synth-ob1\" :horn-goal :goal [:synth-admitted \"b1\"])
                              (defobligation \"synth-ob2\" :horn-goal
                                :goal [:forall [:?id :synth-quorum-ok] [:synth-admitted :?id]])]
                :rules [(defrule r-synth-admit [:synth-admitted ?id] :-
                          [:synth-batch ?id ?voters ?acked ?cost]
                          [:subset? ?acked ?voters]
                          [:majority ?voters ?acked]
                          [:is ?total [:+ ?cost [:count ?acked]]]
                          [:> ?total 5])
                        (defrule r-synth-q [:synth-quorum-ok ?id] :-
                          [:synth-batch ?id ?voters ?acked ?_]
                          [:subset? ?acked ?voters]
                          [:majority ?voters ?acked])]
                :tasks [(deftask \"synth-t1\" :spec \"synth-s1\" :scope #{\"src/\"}
                          :obligations #{\"synth-ob1\" \"synth-ob2\"})]
                :events [{:id \"ev1\" :type :observation-recorded
                          :payload {:observation/kind :synth/batch
                                    :complete? true
                                    :facts [[:synth-batch \"b1\" #{1 2 3} #{1 2} 4]]}}])"))
         (dec (axh:evaluate-harness h)))
    (assert-ax-equal (k "allow") (axv:ax-map-get-kw dec "verdict"))))
