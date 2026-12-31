;;;; Pure Common Lisp unit tests for Spec 0020 T3:
;;;; Native Common Lisp Completeness DSL (axiom.dsl) & Structured Markdown Review (axiom.review).

(in-package #:axiom.test)

;;; ------------------------------------------------------------------
;;; Helpers

(defun %spec0020-t3-effects-system (&key (invariants nil inv-p) (exclusions nil excl-p)
                                         (rejections nil rej-p) (extra-transitions nil))
  (let ((args (list :states #("idle" "busy")
                    :inputs #("start" "stop")
                    :outputs #("ok" "rejected")
                    :rejections (if rej-p rejections (axdsl:vec "rejected"))
                    :effects (axdsl:vec "wal" "reply")
                    :initial "idle"
                    :behavior (or extra-transitions
                                  (axdsl:vec
                                   (axdsl:on-state "idle"
                                     (axdsl:performs "start" "ok" "busy" '("wal" "reply"))
                                     (axdsl:performs "stop" "rejected" nil))
                                   (axdsl:on-state "busy"
                                     (axdsl:performs "start" "rejected" nil #())
                                     (axdsl:performs "stop" "ok" "idle" (axdsl:vec "wal" "reply")))))
                    :requirements (axdsl:vec
                                   (axdsl:must-run "cycle" #(#("start" "ok") #("stop" "ok")) :end "idle")
                                   (axdsl:must-not-run "no-double-start" #(#("start" "ok") #("start" "ok")))))))
    (when inv-p
      (setf args (append args (list :invariants invariants))))
    (when excl-p
      (setf args (append args (list :exclusions exclusions))))
    (apply #'axdsl:defcompleteness args)))

;;; ------------------------------------------------------------------
;;; 1. Exports, defcompleteness, performs, on-state & fail-closed guards

(deftest spec0020-t3-exports-and-completeness-verbs
  ;; All 7 new symbols are exported from AXIOM.DSL and inherited by AXIOM.DSL.USER
  (dolist (name '("DEFCOMPLETENESS" "PERFORMS" "DEFSYSTEM-INVARIANT"
                  "REJECTIONS-PRESERVE-STATE" "REJECTIONS-HAVE-NO-EFFECTS"
                  "DEFEXCLUSION" "DEFPROOF-LAW"))
    (multiple-value-bind (sym status) (find-symbol name :axiom.dsl)
      (assert-true (and sym (eq status :external))))
    (multiple-value-bind (sym status) (find-symbol name :axiom.dsl.user)
      (assert-true (and sym (eq status :inherited)))))

  ;; defcompleteness + performs + on-state (omitted effects, #(), vec, proper list, nil next-state)
  (let* ((inv1 (axdsl:rejections-preserve-state :assumptions '("Single-threaded transitions")))
         (inv2 (axdsl:rejections-have-no-effects))
         (excl (axdsl:defexclusion "ex-timing" :timing "Timing bounds out of scope" :scope "clock"))
         (sys (%spec0020-t3-effects-system :invariants (axdsl:vec inv1 inv2)
                                           :exclusions (axdsl:vec excl))))
    (assert-ax-equal axv:+true+ (axv:ax-map-get-kw sys "strict?"))
    (assert-true (axsys:completeness-mode-p sys))
    (axsys:validate-system! sys)
    ;; Check 5-tuple expansion and nil next-state resolution
    (let* ((trs (axv:ax-vec-items (axv:ax-map-get-kw sys "transitions")))
           (r0 (svref trs 0))
           (r1 (svref trs 1))
           (r2 (svref trs 2)))
      (assert-equal 4 (length trs))
      (assert-equal 5 (axv:ax-count r0))
      (assert-equal "[\"idle\" \"start\" \"ok\" \"busy\" [\"wal\" \"reply\"]]" (axc:edn-str r0))
      ;; nil next-state resolved to enclosing "idle" and omitted effects defaulted to []
      (assert-equal "[\"idle\" \"stop\" \"rejected\" \"idle\" []]" (axc:edn-str r1))
      ;; nil next-state resolved to enclosing "busy" and #() effects became []
      (assert-equal "[\"busy\" \"start\" \"rejected\" \"busy\" []]" (axc:edn-str r2))))

  ;; Explicit :strict? t / +ax-true+ accepted; false / nil / +ax-nil+ / scalars rejected fail-closed
  (let ((sys-ok (axdsl:defcompleteness
                  :strict? t
                  :states #("idle") :inputs #("noop") :outputs #("rejected")
                  :rejections #("rejected") :initial "idle"
                  :behavior (axdsl:vec (axdsl:on-state "idle" (axdsl:rejects "noop")))
                  :requirements (axdsl:vec (axdsl:must-run "r1" #(#("noop" "rejected")))))))
    (axsys:validate-system! sys-ok))
  (dolist (bad-strict (list nil axdsl:+ax-nil+ axdsl:+ax-false+ "true" 1 :true))
    (assert-axiom-error (:invalid :reason "contradictory-strict-flag")
      (axdsl:defcompleteness
        :strict? bad-strict
        :states #("idle") :inputs #("noop") :outputs #("rejected")
        :rejections #("rejected") :initial "idle"
        :behavior (axdsl:vec (axdsl:on-state "idle" (axdsl:rejects "noop")))
        :requirements (axdsl:vec (axdsl:must-run "r1" #(#("noop" "rejected")))))))

  ;; Strict sequence coercion in performs effects & defcompleteness sequence options
  (dolist (bad-seq (list nil axdsl:+ax-nil+ (axdsl:dict :a 1) (axdsl:set-of "wal") "wal" 42 (cons "a" "b")))
    (assert-axiom-error (:invalid)
      (axdsl:performs "start" "ok" "busy" bad-seq)))
  (dolist (bad-seq (list nil axdsl:+ax-nil+ (axdsl:dict :a 1) (axdsl:set-of "x") "x" 7))
    (assert-axiom-error (:invalid)
      (axdsl:defcompleteness
        :states #("idle") :inputs #("noop") :outputs #("rejected")
        :rejections bad-seq :initial "idle"
        :behavior (axdsl:vec (axdsl:on-state "idle" (axdsl:rejects "noop")))
        :requirements (axdsl:vec (axdsl:must-run "r1" #(#("noop" "rejected"))))))
    (assert-axiom-error (:invalid)
      (axdsl:defcompleteness
        :states #("idle") :inputs #("noop") :outputs #("rejected")
        :rejections #("rejected") :exclusions bad-seq :initial "idle"
        :behavior (axdsl:vec (axdsl:on-state "idle" (axdsl:rejects "noop")))
        :requirements (axdsl:vec (axdsl:must-run "r1" #(#("noop" "rejected")))))))

  ;; Legacy on-state with responds/rejects remains 100% compatible; malformed 4th elem fails closed
  (let ((leg (axdsl:on-state "idle" (axdsl:responds "go" "ok" "busy") (axdsl:rejects "stop"))))
    (assert-equal "[[\"idle\" \"go\" \"ok\" \"busy\"] [\"idle\" \"stop\" \"rejected\" \"idle\"]]"
                  (axc:edn-str leg)))
  (assert-axiom-error (:invalid)
    (axdsl:on-state "idle" #("go" "ok" "busy" "not-a-vec"))))

;;; ------------------------------------------------------------------
;;; 2. defsystem-invariant, rejections-*, defexclusion, defproof-law

(deftest spec0020-t3-invariants-exclusions-and-defproof-law
  ;; defsystem-invariant valid + fail-closed cases
  (let ((i1 (axdsl:defsystem-invariant "ok-has-wal"
              :when #(:= :output "ok")
              :assert #(:has-effect "wal")))
        (i2 (axdsl:defsystem-invariant "ok-has-wal-2"
              :when #(:= :output "ok")
              :assert #(:has-effect "wal")
              :assumptions #("WAL durability enabled"))))
    (assert-false (axv:ax-map-contains-kw? i1 "assumptions"))
    (assert-true (axv:ax-map-contains-kw? i2 "assumptions"))
    (axsys:validate-system! (%spec0020-t3-effects-system :invariants (axdsl:vec i1 i2))))
  (assert-axiom-error (:invalid) (axdsl:defsystem-invariant "bad" :when #(:is-rejection)))
  (assert-axiom-error (:invalid) (axdsl:defsystem-invariant "bad" :assert #(:no-effects)))
  (assert-axiom-error (:invalid) (axdsl:defsystem-invariant "bad" :when nil :assert #(:no-effects)))
  (assert-axiom-error (:invalid) (axdsl:defsystem-invariant "bad" :when #(:is-rejection) :assert #(:no-effects) :bogus 1))
  (dolist (bad-assump (list nil axdsl:+ax-nil+ (axdsl:dict :a 1) (axdsl:set-of "a") "a"))
    (assert-axiom-error (:invalid)
      (axdsl:defsystem-invariant "bad" :when #(:is-rejection) :assert #(:no-effects) :assumptions bad-assump))
    (assert-axiom-error (:invalid)
      (axdsl:rejections-preserve-state :assumptions bad-assump))
    (assert-axiom-error (:invalid)
      (axdsl:rejections-have-no-effects :assumptions bad-assump)))

  ;; rejections-preserve-state and rejections-have-no-effects catch buggy rejection rules
  (let ((mutating-rej (axdsl:vec
                       (axdsl:on-state "idle"
                         (axdsl:performs "start" "ok" "busy" #("wal" "reply"))
                         (axdsl:performs "stop" "rejected" "busy"))
                       (axdsl:on-state "busy"
                         (axdsl:performs "start" "rejected" nil)
                         (axdsl:performs "stop" "ok" "idle" #("wal" "reply")))))
        (effectful-rej (axdsl:vec
                        (axdsl:on-state "idle"
                          (axdsl:performs "start" "ok" "busy" #("wal" "reply"))
                          (axdsl:performs "stop" "rejected" nil #("wal")))
                        (axdsl:on-state "busy"
                          (axdsl:performs "start" "rejected" nil)
                          (axdsl:performs "stop" "ok" "idle" #("wal" "reply"))))))
    (assert-axiom-error (:invalid :reason "invariant-contradicts-model")
      (axsys:validate-system!
       (%spec0020-t3-effects-system :extra-transitions mutating-rej
                                    :invariants (axdsl:vec (axdsl:rejections-preserve-state)))))
    (assert-axiom-error (:invalid :reason "invariant-contradicts-model")
      (axsys:validate-system!
       (%spec0020-t3-effects-system :extra-transitions effectful-rej
                                    :invariants (axdsl:vec (axdsl:rejections-have-no-effects))))))

  ;; defexclusion omits :scope when absent/nil and includes when supplied
  (let ((e1 (axdsl:defexclusion "e1" :concurrency "Single writer only"))
        (e2 (axdsl:defexclusion "e2" :concurrency "Single writer only" :scope nil))
        (e3 (axdsl:defexclusion "e3" :hardware "ECC memory assumed" :scope "dram")))
    (assert-false (axv:ax-map-contains-kw? e1 "scope"))
    (assert-false (axv:ax-map-contains-kw? e2 "scope"))
    (assert-equal "dram" (axv:ax-str-val (axv:ax-map-get-kw e3 "scope")))
    (axsys:validate-exclusions! (axdsl:vec e1 e3)))

  ;; defproof-law defaults :premise-witness? true and fails closed on false/nil/non-bool/bad assumptions
  (let* ((law (axdsl:defproof-law "bounded-inc"
                :sorts (axdsl:dict :x :int)
                :premise #(:>= :x 0)
                :conclusion #(:>= #(:+ :x 1) 1)
                :assumptions #("Unbounded integer arithmetic")))
         (law-explicit (axdsl:defproof-law "bounded-inc-2"
                         :premise-witness? t
                         :sorts (axdsl:dict :x :int)
                         :premise #(:>= :x 0)
                         :conclusion #(:>= #(:+ :x 1) 1))))
    (assert-ax-equal axv:+true+ (axv:ax-map-get-kw law "premise-witness?"))
    (assert-ax-equal axv:+true+ (axv:ax-map-get-kw law-explicit "premise-witness?"))
    (assert-true (axv:ax-map-p (axsmt:validate-declaration! law)))
    (assert-true (axv:ax-map-p (axsmt:validate-declaration! law-explicit))))
  (dolist (bad-pw (list nil axdsl:+ax-nil+ axdsl:+ax-false+ "true" 1))
    (assert-axiom-error (:invalid :reason "invalid-premise-witness")
      (axdsl:defproof-law "bad-law"
        :premise-witness? bad-pw
        :sorts (axdsl:dict :x :int)
        :premise #(:>= :x 0)
        :conclusion #(:>= :x 0))))
  (dolist (bad-assump (list nil axdsl:+ax-nil+ (axdsl:dict :a 1) (axdsl:set-of "a") "a"))
    (assert-axiom-error (:invalid)
      (axdsl:defproof-law "bad-law-assump"
        :sorts (axdsl:dict :x :int)
        :premise #(:>= :x 0)
        :conclusion #(:>= :x 0)
        :assumptions bad-assump))))

;;; ------------------------------------------------------------------
;;; 3. defharness :exclusions, contract-digest pinning & inspect-markdown

(deftest spec0020-t3-harness-exclusions-digest-and-inspect-markdown
  (let* ((base-h (axdsl:defharness "excl-proj"
                   :specs (axdsl:vec (axdsl:defspec "s1" "r1" :accepted))
                   :tasks (axdsl:vec (axdsl:deftask "t1" :spec "s1" :scope (axdsl:set-of "src/")))
                   :obligations (axdsl:vec)
                   :events (axdsl:vec)))
         (e1 (axdsl:defexclusion "ex-env" :environment "Host <svg> `pipe|char` & \\ \u202E" :scope " vm "))
         (e2 (axdsl:defexclusion "ex-env" :environment "Updated reason"))
         (h-with-e1 (axdsl:defharness "excl-proj"
                      :specs (axdsl:vec (axdsl:defspec "s1" "r1" :accepted))
                      :tasks (axdsl:vec (axdsl:deftask "t1" :spec "s1" :scope (axdsl:set-of "src/")))
                      :obligations (axdsl:vec)
                      :events (axdsl:vec)
                      :exclusions (axdsl:vec e1)))
         (h-with-e2 (axdsl:defharness "excl-proj"
                      :specs (axdsl:vec (axdsl:defspec "s1" "r1" :accepted))
                      :tasks (axdsl:vec (axdsl:deftask "t1" :spec "s1" :scope (axdsl:set-of "src/")))
                      :obligations (axdsl:vec)
                      :events (axdsl:vec)
                      :exclusions (axdsl:vec e2))))
    ;; Legacy harness omits :exclusions completely
    (assert-false (axv:ax-map-contains-kw? base-h "exclusions"))
    ;; Digest parity with axh:evaluate-harness for both legacy and exclusion harnesses
    (assert-equal (axv:ax-str-val (axv:ax-map-get-kw (axh:evaluate-harness base-h) "contract/digest"))
                  (axdsl:contract-digest base-h))
    (assert-equal (axv:ax-str-val (axv:ax-map-get-kw (axh:evaluate-harness h-with-e1) "contract/digest"))
                  (axdsl:contract-digest h-with-e1))
    ;; Adding or editing :exclusions changes contract/digest deterministically
    (assert-true (string/= (axdsl:contract-digest base-h) (axdsl:contract-digest h-with-e1)))
    (assert-true (string/= (axdsl:contract-digest h-with-e1) (axdsl:contract-digest h-with-e2)))
    ;; Fail closed on malformed :exclusions in defharness
    (dolist (bad-ex (list nil axdsl:+ax-nil+ (axdsl:dict :a 1) (axdsl:set-of "e") "e" 99))
      (assert-axiom-error (:invalid)
        (axdsl:defharness "excl-proj" :exclusions bad-ex)))
    ;; inspect-markdown renders ## Declared Exclusions and escapes <svg>, &, \, `, |, bidi, spaces
    (let* ((bidi-str (format nil "Host <svg> `pipe|char` & \\ ~C~C" (code-char #x202E) (code-char #x200B)))
           (e-bidi (axdsl:defexclusion "ex-bidi" :environment bidi-str :scope " edge "))
           (h-bidi (axdsl:defharness "excl-proj"
                     :specs (axdsl:vec (axdsl:defspec "s1" "r1" :accepted))
                     :tasks (axdsl:vec (axdsl:deftask "t1" :spec "s1" :scope (axdsl:set-of "src/")))
                     :obligations (axdsl:vec)
                     :events (axdsl:vec)
                     :exclusions (axdsl:vec e-bidi)))
           (md-h (axdsl:inspect-markdown "(defharness \"excl-proj\" ...)" h-bidi))
           (sys-ex (%spec0020-t3-effects-system :exclusions (axdsl:vec e-bidi)))
           (md-s (axdsl:inspect-markdown "(defcompleteness ...)" sys-ex)))
      (dolist (md (list md-h md-s))
        (let ((before-src (subseq md 0 (search "## Common Lisp Source" md))))
          (assert-substr "## Declared Exclusions" before-src)
          (assert-substr "`ex-bidi`" before-src)
          (assert-false (search "<svg>" before-src))
          (assert-substr "\\u003Csvg\\u003E" before-src)
          (assert-substr "\\u0026" before-src)
          (assert-substr "\\u005C" before-src)
          (assert-substr "\\u0060" before-src)
          (assert-substr "\\u007C" before-src)
          (assert-substr "\\u202E" before-src)
          (assert-substr "\\u200B" before-src)
          (assert-substr "`\\u0020edge\\u0020`" before-src))))))

;;; ------------------------------------------------------------------
;;; 4. Markdown review: empty {} witness, together grouping, live + offline premise witness

(deftest spec0020-t3-review-empty-witness-together-and-offline-premise
  ;; 4a. Zero-variable {} premise witness formats as `(no variables)` (never empty ``)
  (let* ((d0 (axdsl:defproof-law "zero-var-law"
               :sorts (axdsl:dict)
               :premise t
               :conclusion t
               :assumptions (axdsl:vec "No free variables <svg>&\\")))
         (suite (axdsl:defformal-suite "zero-suite" :declarations (axdsl:vec d0)))
         (solve-fn (lambda (q)
                     (let ((ph (axv:kw-full-name (axv:ax-map-get-kw q "phase"))))
                       (if (string= ph "premise")
                           (axv:ax-map-of "status" (axv:make-ax-str "sat")
                                          "model" (axv:pairs->ax-map nil))
                           (axv:ax-map-of "status" (axv:make-ax-str "unsat"))))))
         (rep (axsmt:evaluate-suite suite :solve-fn solve-fn :z3-version "4.8.12"))
         (md (axreview:proof-markdown suite rep)))
    (assert-substr "- **Premise witness** `(no variables)`" md)
    (assert-false (search "**Premise witness** ``" md))
    (assert-substr "- **Assumptions**" md)
    (assert-false (search "<svg>" md))
    (assert-substr "\\u003Csvg\\u003E" md)
    (assert-false (search "**One possible case**" md)))

  ;; 4b. together grouping separates :proof and :witness when :assumptions differ, groups when equal
  (let* ((p-a (axdsl:defproof-law "p-shared"
                :sorts (axdsl:dict :x :int)
                :premise #(:> :x 0)
                :conclusion #(:>= :x 1)
                :assumptions #("Assume A")))
         (w-same (axdsl:defwitness "w-same"
                   :sorts (axdsl:dict :x :int)
                   :premise #(:> :x 0)
                   :conclusion #(:= :x 5)
                   :assumptions #("Assume A")))
         (p-b (axdsl:defproof-law "p-diff"
                :sorts (axdsl:dict :x :int)
                :premise #(:> :x 0)
                :conclusion #(:>= :x 1)
                :assumptions #("Assume A")))
         (w-diff (axdsl:defwitness "w-diff"
                   :sorts (axdsl:dict :x :int)
                   :premise #(:> :x 0)
                   :conclusion #(:= :x 5)
                   :assumptions #("Assume B")))
         (suite-same (axdsl:defformal-suite "s-same" :declarations (axdsl:vec p-a w-same)))
         (suite-diff (axdsl:defformal-suite "s-diff" :declarations (axdsl:vec p-b w-diff)))
         (solve-fn (lambda (q)
                     (let ((ph (axv:kw-full-name (axv:ax-map-get-kw q "phase"))))
                       (cond
                         ((string= ph "premise")
                          (axv:ax-map-of "status" (axv:make-ax-str "sat")
                                         "model" (axv:ax-map-of (axv:kw "x") (axv:make-ax-int 1))))
                         ((string= ph "witness")
                          (axv:ax-map-of "status" (axv:make-ax-str "sat")
                                         "model" (axv:ax-map-of (axv:kw "x") (axv:make-ax-int 5))))
                         (t (axv:ax-map-of "status" (axv:make-ax-str "unsat")))))))
         (md-same (axreview:proof-markdown suite-same (axsmt:evaluate-suite suite-same :solve-fn solve-fn :z3-version "4.8.12")))
         (md-diff (axreview:proof-markdown suite-diff (axsmt:evaluate-suite suite-diff :solve-fn solve-fn :z3-version "4.8.12"))))
    ;; Same assumptions: grouped under ### `p-shared` (no ### `w-same`), distinct labels preserved
    (assert-substr "### `p-shared`" md-same)
    (assert-false (search "### `w-same`" md-same))
    (assert-substr "- **Premise witness** `x = 1`" md-same)
    (assert-substr "- **One possible case** `x = 5`" md-same)
    ;; Differing assumptions: MUST NOT be grouped together!
    (assert-substr "### `p-diff`" md-diff)
    (assert-substr "### `w-diff`" md-diff)
    (assert-substr "`Assume A`" md-diff)
    (assert-substr "`Assume B`" md-diff))

  ;; 4c. Offline proof evidence renders - **Premise witness** when verified
  (let* ((law (axdsl:defproof-law "offline-law"
                :sorts (axdsl:dict :x :int)
                :premise #(:> :x 0)
                :conclusion #(:>= :x 1)
                :assumptions #("Offline assumption")))
         (suite (axdsl:defformal-suite "off-suite" :declarations (axdsl:vec law)))
         (compiled (axsmt:compile-declaration-queries law))
         (ddig (axsmt:declaration-digest law :z3-version "4.8.12"))
         (sdigs (axv:pairs->ax-map
                 (loop for q in compiled
                       collect (cons (axv:ax-map-get-kw q "phase")
                                     (axv:ax-map-get-kw q "script-digest")))))
         (ev-decl (axv:ax-map-of "id" (axv:make-ax-str "offline-law")
                                 "verdict" (axv:kw "allow")
                                 "reason" (axv:kw "proved")
                                 "z3-version" (axv:make-ax-str "4.8.12")
                                 "declaration-digest" (axv:make-ax-str ddig)
                                 "script-digests" sdigs
                                 "premise-witness" (axv:ax-map-of (axv:kw "x") (axv:make-ax-int 7))))
         (h (axdsl:defharness "off-proj"
              :specs (axdsl:vec (axdsl:defspec "s1" "r1" :accepted))
              :tasks (axdsl:vec (axdsl:deftask "t1" :spec "s1" :scope (axdsl:set-of "src/")
                                  :obligations (axdsl:set-of "proof-ob")))
              :obligations (axdsl:vec (axdsl:defobligation "proof-ob" :formal-proof
                                        :suite suite :require-z3-version "4.8.12"))
              :events (axdsl:vec (axdsl:dict :id "ev1" :type :evidence-recorded
                                             :payload (axdsl:dict :obligation "proof-ob"
                                                                  :z3-version "4.8.12"
                                                                  :declarations (axdsl:vec ev-decl))))))
         (dec (axh:evaluate-harness h :z3-version "4.8.12"))
         (md (axreview:harness-markdown h dec)))
    (assert-ax-equal (axv:kw "allow") (axv:ax-map-get-kw dec "verdict"))
    (assert-substr "Reading saved proof evidence. No solver ran in this evaluation." md)
    (assert-substr "- **Assumptions** `Offline assumption`" md)
    (assert-substr "- **Premise witness** `x = 7`" md)
    (assert-false (search "**One possible case**" md))))

;;; ------------------------------------------------------------------
;;; 5. Full mixed completeness harness Markdown separation, model invariants, effects & escaping

(deftest spec0020-t3-mixed-harness-sections-invariants-effects-and-escaping
  (let* ((bidi-a (format nil "Assume <svg> & \\ ~C" (code-char #x202E)))
         (bidi-ex (format nil "Unmodeled <svg> | `backtick` ~C" (code-char #x200B)))
         (sys-invs (axdsl:vec
                    (axdsl:rejections-preserve-state :assumptions (axdsl:vec bidi-a))
                    (axdsl:rejections-have-no-effects)))
         (sys-excls (axdsl:vec (axdsl:defexclusion "sys-ex1" :timing bidi-ex :scope "wall-clock")))
         (sys (%spec0020-t3-effects-system :invariants sys-invs :exclusions sys-excls))
         (rel (axdsl:defrelation "rel-obs"
                :domains (axdsl:dict :k #(1))
                :observations (axdsl:dict :v :int)
                :invariants (axdsl:vec (axdsl:dict :id "v-pos" :assert #(:>= :v 0)))))
         (h-excl (axdsl:defexclusion "h-ex1" :concurrency "Single writer <svg>&\\" :scope "process"))
         (good-rows (axv:ax-map-get-kw sys "transitions"))
         (base-h (axdsl:defharness "mix-proj"
                   :specs (axdsl:vec (axdsl:defspec "s1" "r1" :accepted))
                   :tasks (axdsl:vec (axdsl:deftask "t1" :spec "s1" :scope (axdsl:set-of "src/")
                                       :obligations (axdsl:set-of "rev" "sys" "rel")))
                   :obligations (axdsl:vec
                                 (axdsl:defobligation "rel" :relation-table
                                   :relation rel :observation-kind :obs/rel)
                                 (axdsl:defobligation "sys" :finite-system
                                   :system sys :observation-kind :sys/model)
                                 (axdsl:defobligation "rev" :contract-review
                                   :reviewer "alice" :observation-kind :sys/rev))
                   :invariants (axdsl:vec (axdsl:definvariant trace-ok #(ok ?x)))
                   :exclusions (axdsl:vec h-excl)
                   :events (axdsl:vec)))
         (cdig (axdsl:contract-digest base-h))
         (h-good (axdsl:ax-assoc base-h
                   :events (axdsl:vec
                            (axdsl:dict :id "e-rev" :type :observation-recorded
                                        :payload (axdsl:dict :kind :sys/rev
                                                             :rows (axdsl:vec (axdsl:vec "alice" cdig))))
                            (axdsl:dict :id "e-sys" :type :observation-recorded
                                        :payload (axdsl:dict :kind :sys/model
                                                             :rows (axdsl:vec (axdsl:vec "idle" good-rows))))
                            (axdsl:dict :id "e-rel" :type :observation-recorded
                                        :payload (axdsl:dict :kind :obs/rel
                                                             :rows (axdsl:vec (axdsl:dict :k 1 :v 2))))
                            (axdsl:dict :id "e-ok" :type :observation-recorded
                                        :payload (axdsl:dict :kind :obs/ok
                                                             :facts (axdsl:vec (axdsl:vec :ok 1)))))))
         (dec-good (axh:evaluate-harness h-good))
         (md-good (axreview:harness-markdown h-good dec-good))
         (pos-gov (search "## Governance attestations" md-good))
         (pos-formal (search "## Formal proofs and exhaustive model checks" md-good))
         (pos-bounded (search "## Bounded observations" md-good))
         (pos-sys (search "### Finite system · `sys`" md-good))
         (pos-rel (search "### Observed behavior · `rel`" md-good)))
    (assert-ax-equal (axv:kw "allow") (axv:ax-map-get-kw dec-good "verdict"))
    ;; Distinct top-level section ordering: Governance < Formal < Bounded, obligations in proper section
    (assert-true (and pos-gov pos-formal pos-bounded pos-sys pos-rel))
    (assert-true (< pos-gov pos-formal pos-sys pos-bounded pos-rel))
    ;; Scope banners and evidence-class badges
    (assert-substr "Passing bounded observations does not establish an unbounded proof." md-good)
    (assert-substr "Evidence class: `exhaustive-finite-model` (unbounded-within-model)" md-good)
    (assert-substr "Evidence class: `bounded-observation` (bounded)" md-good)
    (assert-substr "Evidence class: `governance-attestation` (unbounded-within-model)" md-good)
    ;; Trace invariants scope note
    (assert-substr "## Trace invariants" md-good)
    (assert-substr "Evaluated over observed trace facts only." md-good)
    ;; Finite-system completeness sections: rejections, effects, 5-col table, Model invariants, Exclusions
    (assert-substr "Declared rejections `rejected`." md-good)
    (assert-substr "Declared effects `wal`, `reply`." md-good)
    (assert-substr "| State | Input | Reply | Next state | Effects |" md-good)
    (assert-substr "### Model invariants" md-good)
    (assert-substr "PROVED · checked 4 of 4 transitions" md-good)
    (assert-substr "- **When** `[:is-rejection]`" md-good)
    (assert-substr "- **Assert** `[:= :next :state]`" md-good)
    (assert-substr "- **Premise witness** state `idle`, input `stop`, reply `rejected`, next `idle`, effects `[]`" md-good)
    (assert-substr "- **Candidate status** `proved`" md-good)
    ;; System & harness exclusions + full literal escaping (zero raw <svg> or bidi chars)
    (assert-substr "## Declared exclusions" md-good)
    (assert-substr "### Exclusions" md-good)
    (assert-substr "`sys-ex1`" md-good)
    (assert-substr "`h-ex1`" md-good)
    (assert-false (search "<svg>" md-good))
    (assert-false (find (code-char #x202E) md-good))
    (assert-false (find (code-char #x200B) md-good))
    (assert-substr "\\u003Csvg\\u003E" md-good)
    (assert-substr "\\u202E" md-good)
    (assert-substr "\\u200B" md-good)

    ;; Ordered-effect mismatch disagreement + candidate violated invariant counterexample
    (let* ((reordered-rows (axdsl:vec
                            #("idle" "start" "ok" "busy" #("reply" "wal"))
                            #("idle" "stop" "rejected" "busy" #("wal"))
                            #("busy" "start" "rejected" "busy" #())
                            #("busy" "stop" "ok" "idle" #("wal" "reply"))))
           (h-bad (axdsl:ax-assoc base-h
                    :events (axdsl:vec
                             (axdsl:dict :id "e-sys" :type :observation-recorded
                                         :payload (axdsl:dict :kind :sys/model
                                                              :rows (axdsl:vec (axdsl:vec "idle" reordered-rows)))))))
           (dec-bad (axh:evaluate-harness h-bad))
           (md-bad (axreview:harness-markdown h-bad dec-bad)))
      (assert-ax-equal (axv:kw "deny") (axv:ax-map-get-kw dec-bad "verdict"))
      (assert-substr "emit effects [`wal`, `reply`]" md-bad)
      (assert-substr "emits effects [`reply`, `wal`]" md-bad)
      (assert-substr "- **Candidate status** `violated` · counterexample state `idle`, input `stop`, reply `rejected`, next `busy`, effects [`wal`]" md-bad))))
