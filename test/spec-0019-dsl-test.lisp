;;;; Unit tests for Spec 0019: pure Common Lisp project DSL (axiom.dsl),
;;;; :/ EDN reader round-trip, declarative :blob-bindings, and deprecation catalog.

(in-package #:axiom.test)

;;; ------------------------------------------------------------------
;;; 1. 6-way value disjointness, 5 Canonical v1 digests & fail-closed lists/syms

(deftest spec0019-six-way-disjointness-and-five-digests
  (let* ((v-nil axdsl:+ax-nil+)
         (v-false axdsl:+ax-false+)
         (v-vec (axdsl:->ax #()))
         (v-list (axdsl:lst))
         (v-set (axdsl:set-of))
         (v-map (axdsl:dict))
         (all6 (list v-nil v-false v-vec v-list v-set v-map))
         (edns (mapcar #'axc:edn-str all6))
         (strict5 (list v-nil v-false v-vec v-set v-map))
         (encs5 (mapcar #'axc:encode-v1 strict5))
         (digs5 (mapcar #'axc:digest strict5)))
    ;; Pairwise unequal under ax-equal (all 15 pairs)
    (loop for i from 0 below (length all6)
          do (loop for j from (1+ i) below (length all6)
                   do (assert-not-ax-equal (nth i all6) (nth j all6))))
    ;; Exact 6 distinct EDN renderings
    (assert-equal '("nil" "false" "[]" "()" "#{}" "{}") edns)
    (assert-equal 6 (length (remove-duplicates edns :test #'string=)))
    ;; Exact 5 distinct Canonical v1 encodings and SHA-256 digests
    (assert-equal 5 (length (remove-duplicates encs5 :test #'string=)))
    (assert-equal 5 (length (remove-duplicates digs5 :test #'string=)))
    ;; (vec) and #() agree, nil and +ax-nil+ agree, (bool nil) and +ax-false+ agree
    (assert-ax-equal v-vec (axdsl:vec))
    (assert-ax-equal v-nil (axdsl:->ax nil))
    (assert-ax-equal v-nil (axdsl:->ax :ax/nil))
    (assert-ax-equal axdsl:+ax-true+ (axdsl:->ax t))
    (assert-ax-equal axdsl:+ax-true+ (axdsl:->ax :ax/true))
    (assert-ax-equal v-false (axdsl:->ax :ax/false))
    (assert-ax-equal v-false (axdsl:bool nil))
    (assert-ax-equal v-false (axdsl:bool axdsl:+ax-false+))
    (assert-ax-equal v-false (axdsl:bool axdsl:+ax-nil+))
    (assert-ax-equal axdsl:+ax-true+ (axdsl:bool 0))
    ;; (lst ...) and (sym ...) fail closed in check-strict-data!, emit-edn, emit-json, digest
    (dolist (bad (list (axdsl:lst) (axdsl:lst 1 2) (axdsl:sym "foo") (axdsl:sym "ns" "bar")))
      (assert-axiom-error (:invalid) (axv:check-strict-data! bad))
      (assert-axiom-error (:invalid) (axdsl:emit-edn bad))
      (assert-axiom-error (:invalid) (axdsl:emit-json bad))
      (assert-axiom-error (:invalid) (axc:digest bad)))))

;;; ------------------------------------------------------------------
;;; 2. Keyword lowering, recursive ->ax, and :/ EDN round-trip

(deftest spec0019-keywords-slash-roundtrip-and-nested-vectors
  (assert-ax-equal (axv:make-kw "schema" "version") (axdsl:->ax :schema/version))
  (assert-ax-equal (axv:make-kw nil "/") (axdsl:->ax :/))
  (assert-ax-equal (axv:make-kw nil ">=") (axdsl:->ax :>=))
  (assert-ax-equal (axv:make-kw "Exact" "Case") (axdsl:kw "Exact" "Case"))
  (assert-ax-equal (axv:make-kw "Exact" "Case") (axdsl:kw "Exact/Case"))
  (assert-ax-equal (axv:make-kw nil "/") (axdsl:kw "/"))
  (assert-ax-equal (axv:make-kw nil "/") (axdsl:kw nil "/"))
  (assert-ax-equal (axv:make-sym "Ns" "Name") (axdsl:sym "Ns" "Name"))
  (assert-ax-equal (axv:make-sym nil "/") (axdsl:sym "/"))
  ;; Malformed slash keywords fail closed
  (assert-axiom-error (:invalid) (axdsl:->ax (intern "/BAD" :keyword)))
  (assert-axiom-error (:invalid) (axdsl:->ax (intern "BAD/" :keyword)))
  (assert-axiom-error (:invalid) (axdsl:->ax (intern "A/B/C" :keyword)))
  (assert-axiom-error (:invalid) (axdsl:kw "/bad"))
  (assert-axiom-error (:invalid) (axdsl:kw "bad/"))
  (assert-axiom-error (:invalid) (axdsl:kw "a/b/c"))
  (assert-axiom-error (:invalid) (axdsl:kw "a/b" "c"))
  (assert-axiom-error (:invalid) (axdsl:kw "a" "b/c"))
  (assert-axiom-error (:invalid) (axdsl:kw ""))
  ;; Non-EDN-representable whitespace, delimiters, control chars, and leading ':' fail closed
  (dolist (bad (list "a b" "a,b" "a;b" "a\"b" "a[b]" "a{b}" "a(b)" "a\\b" "a#b"
                     "a'b" "a`b" "a~b" "a@b" "a^b"
                     (format nil "a~Cb" #\Tab)
                     (format nil "a~Cb" #\Newline)
                     (format nil "a~Cb" (code-char 0))))
    (assert-axiom-error (:invalid) (axdsl:kw bad))
    (assert-axiom-error (:invalid) (axdsl:kw "ns" bad))
    (assert-axiom-error (:invalid) (axdsl:kw bad "name"))
    (assert-axiom-error (:invalid) (axdsl:->ax (intern bad :keyword)))
    (assert-axiom-error (:invalid) (axdsl:emit-edn (axv:make-kw nil bad))))
  (assert-axiom-error (:invalid) (axdsl:kw ":foo"))
  (assert-axiom-error (:invalid) (axdsl:kw ":ns" "name"))
  (assert-axiom-error (:invalid) (axdsl:->ax :|:foo|))
  (assert-axiom-error (:invalid) (axdsl:emit-edn (axv:make-kw nil ":foo")))
  (assert-axiom-error (:invalid) (axdsl:kw :|a b|))
  (assert-axiom-error (:invalid) (axdsl:->ax :|a;b|))
  (assert-axiom-error (:invalid) (axdsl:->ax :|ns/a b|))
  (assert-axiom-error (:invalid) (axdsl:kw "ns" "a/b"))
  (assert-axiom-error (:invalid) (axdsl::%rule-or-inv-id->kw '|bad name|))
  ;; Recursive ->ax over nested CL simple-vectors
  (let ((nested (axdsl:->ax #(#("tap" "admitted") #("reload" "loaded")))))
    (assert-equal "[[\"tap\" \"admitted\"] [\"reload\" \"loaded\"]]" (axdsl:emit-edn nested)))
  ;; :/ round-trips cleanly through emit-edn -> read-strict-data and SMT validation
  (let* ((div-expr (axdsl:->ax #(:= #(:/ :a :b) #(:rat 1 1))))
         (edn-str (axdsl:emit-edn div-expr))
         (parsed (axr:read-strict-data edn-str)))
    (assert-equal "[:= [:/ :a :b] [:rat 1 1]]" edn-str)
    (assert-ax-equal div-expr parsed)
    ;; Validate a proof declaration containing :/
    (let* ((proof (axdsl:defproof "div-roundtrip"
                    :sorts (axdsl:dict :a :real :b :real)
                    :premise #(:and #(:= :a #(:rat 2 1)) #(:= :b #(:rat 2 1)))
                    :conclusion div-expr))
           (proof-roundtrip (axr:read-strict-data (axdsl:emit-edn proof))))
      (assert-ax-equal proof proof-roundtrip)
      (assert-true (axv:ax-map-p (axsmt:validate-declaration! proof-roundtrip)))))
  ;; Malformed EDN slash keywords still fail closed in reader
  (assert-axiom-error (:invalid) (axr:read-strict-data "://"))
  (assert-axiom-error (:invalid) (axr:read-strict-data ":/a"))
  (assert-axiom-error (:invalid) (axr:read-strict-data ":a/"))
  (assert-axiom-error (:invalid) (axr:read-strict-data ":a/b/c")))

;;; ------------------------------------------------------------------
;;; 3. Malformed constructors and host-object rejection

(deftest spec0019-malformed-constructors-fail-closed
  (assert-axiom-error (:invalid) (axdsl:dict :a 1 :b))
  (assert-axiom-error (:invalid) (axdsl:dict :a 1 :a 2))
  (assert-axiom-error (:invalid) (axdsl:->ax '(1 2)))
  (assert-axiom-error (:invalid) (axdsl:->ax (lambda (x) x)))
  (assert-axiom-error (:invalid) (axdsl:->ax (make-hash-table)))
  (assert-axiom-error (:invalid) (axdsl:->ax 1.5))
  (assert-axiom-error (:invalid) (axdsl:->ax 1/2))
  (assert-axiom-error (:invalid) (axdsl:->ax #P"/tmp/foo"))
  (assert-axiom-error (:invalid) (axdsl:->ax 'bare-symbol))
  (assert-axiom-error (:invalid) (axdsl:->ax (expt 2 63)))
  (assert-axiom-error (:invalid) (axdsl:defsystem :initial "s" :transitions #()))
  (assert-axiom-error (:invalid) (axdsl:defsystem :initial "s" :behavior #()))
  (assert-axiom-error (:invalid) (axdsl:defsystem :initial "s" :behavior #(#())))
  (assert-axiom-error (:invalid) (axdsl:defsystem :initial))
  (assert-axiom-error (:invalid) (axdsl:responds "a" "b" "c" "extra"))
  (assert-axiom-error (:invalid) (axdsl:on-state "s"))
  (assert-axiom-error (:invalid) (axdsl:must-run "r" #(#("a" "b")) :bogus "s")))

;;; ------------------------------------------------------------------
;;; 4. defrule and definvariant CL macros (including cross-package & literals)

(defpackage #:axiom.test.dsl-caller
  (:use #:cl))

(deftest spec0019-defrule-and-definvariant-macros
  ;; Basic rule with :- separator, connectives, set-of, dict, vec, kw, bool, val, literals
  (let* ((limit-val 42)
         (flag-val nil)
         (r (axdsl:defrule check-sample #(bad-exit ?run ?code) :-
              #(dsl/audit ?run)
              #(:in ?code (set-of 1 2 3))
              #(:meta (dict :limit (val limit-val) :ok (bool flag-val) :none nil :yes t :no +ax-false+))
              #(:tag (kw "Exact" "Tag") (vec :a ?run) :/)
              (not #(waived ?run)))))
    (assert-ax-equal (axv:kw "check-sample") (axv:ax-map-get-kw r "id"))
    (assert-equal "[:bad-exit :?run :?code]" (axc:edn-str (axv:ax-map-get-kw r "head")))
    (assert-equal
     "[[:dsl/audit :?run] [:in :?code #{1 2 3}] [:meta {:limit 42, :no false, :none nil, :ok false, :yes true}] [:tag :Exact/Tag [:a :?run] :/] [:not [:waived :?run]]]"
     (axc:edn-str (axv:ax-map-get-kw r "body"))))
  ;; Rule without :- separator matches AXL defrule byte-for-byte
  (let* ((cl-rule (axdsl:defrule same-epoch-conflict #(:two-leaders ?epoch) :-
                    #(:elected ?epoch ?node-a)
                    #(:elected ?epoch ?node-b)
                    #(:not= ?node-a ?node-b)))
         (axl-rule (axl:eval-module-to-data
                    "(defrule same-epoch-conflict [:two-leaders ?epoch] :-
                        [:elected ?epoch ?node-a]
                        [:elected ?epoch ?node-b]
                        [:not= ?node-a ?node-b])")))
    (assert-ax-equal axl-rule cl-rule))
  ;; definvariant: forall connective, default :severity :deny, omitted :required-observations when nil
  (let* ((sev-var :defer)
         (obs-nil nil)
         (obs-set (axdsl:set-of :sim/trace))
         (inv1 (axdsl:definvariant no-split-brain
                 (forall #(?epoch :election-epoch)
                   (not #(:two-leaders ?epoch)))))
         (inv2 (axdsl:definvariant no-split-brain
                 #(:forall #(?epoch :election-epoch)
                   (not #(:two-leaders ?epoch)))
                 :severity :deny
                 :required-observations obs-nil))
         (inv3 (axdsl:definvariant soft-check
                 (and #(ok ?x) (or #(a ?x) #(b ?x)))
                 :severity sev-var
                 :required-observations obs-set))
         (axl-inv (axl:eval-module-to-data
                   "(definvariant no-split-brain
                      [:forall [?epoch :election-epoch]
                        (not [:two-leaders ?epoch])]
                      :severity :deny)")))
    (assert-ax-equal axl-inv inv1)
    (assert-ax-equal axl-inv inv2)
    (assert-false (axv:ax-map-contains-kw? inv1 "required-observations"))
    (assert-false (axv:ax-map-contains-kw? inv2 "required-observations"))
    (assert-ax-equal (axv:kw "defer") (axv:ax-map-get-kw inv3 "severity"))
    (assert-ax-equal obs-set (axv:ax-map-get-kw inv3 "required-observations")))
  ;; Cross-package symbol-name matching (symbols interned in axiom.test.dsl-caller)
  (let* ((caller-rule (axdsl:defrule axiom.test.dsl-caller::xpkg-rule
                        #(axiom.test.dsl-caller::bad axiom.test.dsl-caller::?x)
                        :-
                        (axiom.test.dsl-caller::not #(axiom.test.dsl-caller::good axiom.test.dsl-caller::?x))
                        #(:in axiom.test.dsl-caller::?x (axiom.test.dsl-caller::set-of 1 2))
                        #(axiom.test.dsl-caller::flag axiom.test.dsl-caller::+ax-false+
                                                      axiom.test.dsl-caller::+ax-nil+
                                                      axiom.test.dsl-caller::+ax-true+))))
    (assert-ax-equal (axv:kw "xpkg-rule") (axv:ax-map-get-kw caller-rule "id"))
    (assert-equal "[[:not [:good :?x]] [:in :?x #{1 2}] [:flag false nil true]]"
                  (axc:edn-str (axv:ax-map-get-kw caller-rule "body"))))
  ;; Fail-closed error cases in defrule / definvariant
  (assert-axiom-error (:invalid) (axdsl:definvariant bad-opt #(p ?x) :bogus 1))
  (assert-axiom-error (:invalid) (axdsl:definvariant odd-opt #(p ?x) :severity))
  (assert-axiom-error (:invalid) (axdsl:defrule bad-list #(h ?x) (unknown-fn 1 2)))
  (assert-axiom-error (:invalid) (axdsl:defrule bad-slash #(h ?x) #(|a/b/c| ?x))))

;;; ------------------------------------------------------------------
;;; 5. Scalar/collection helpers, blob helpers, json-parse, dsl-error

(deftest spec0019-helpers-blobs-and-json-parse
  ;; ax-truthy? eliminates CL struct truthiness trap
  (assert-false (axdsl:ax-truthy? nil))
  (assert-false (axdsl:ax-truthy? axdsl:+ax-nil+))
  (assert-false (axdsl:ax-truthy? axdsl:+ax-false+))
  (assert-true (axdsl:ax-truthy? axdsl:+ax-true+))
  (assert-true (axdsl:ax-truthy? (axdsl:->ax 0)))
  (assert-true (axdsl:ax-truthy? (axdsl:->ax "")))
  (assert-true (axdsl:ax-truthy? (axdsl:vec)))
  ;; ax-str matches AXL str without #S(...) leaks
  (assert-equal "start-bounds:ok-3-false-true-"
                (axdsl:ax-string-val
                 (axdsl:ax-str (axdsl:->ax "start") "-bounds" :ok "-" 3 "-"
                               axdsl:+ax-false+ "-" axdsl:+ax-true+ "-" axdsl:+ax-nil+)))
  (assert-equal 7 (axdsl:ax-int-val (axdsl:->ax 7)))
  (assert-equal 7 (axdsl:ax-int-val 7))
  (assert-axiom-error (:invalid) (axdsl:ax-int-val "7"))
  (assert-axiom-error (:invalid) (axdsl:ax-string-val 7))
  ;; Collection helpers
  (let ((m (axdsl:dict :a 1 :b 2)))
    (assert-true (axdsl:ax-map? m))
    (assert-true (axdsl:ax-contains? m :a))
    (assert-false (axdsl:ax-contains? m :c))
    (assert-ax-equal (axdsl:->ax 1) (axdsl:ax-get m :a))
    (assert-ax-equal axdsl:+ax-nil+ (axdsl:ax-get m :c))
    (assert-ax-equal (axdsl:->ax 9) (axdsl:ax-get m :c 9))
    (assert-ax-equal (axdsl:set-of :a :b) (axdsl:ax-into (axdsl:set-of) (axdsl:ax-keys m)))
    (assert-ax-equal (axdsl:set-of 1 2) (axdsl:ax-into (axdsl:set-of) (axdsl:ax-vals m)))
    (assert-equal 2 (axdsl:ax-count m))
    (assert-ax-equal (axdsl:dict :a 1 :b 3 :c 4) (axdsl:ax-assoc m :b 3 :c 4))
    (assert-ax-equal (axdsl:dict :a 1) (axdsl:ax-dissoc m :b))
    (assert-ax-equal (axdsl:dict :a 1 :b 9 :d 5) (axdsl:ax-merge m (axdsl:dict :b 9 :d 5)))
    (assert-ax-equal (axdsl:vec 1 2 3 4) (axdsl:ax-concat #(1 2) (axdsl:vec 3) '(4))))
  ;; dsl-error
  (assert-axiom-error (:invalid :substr "boom") (axdsl:dsl-error "boom"))
  ;; blob-get / blob-text / validate-blob-inputs
  (let* ((good-inputs (axdsl:dict "model" (axdsl:dict :text "{\"ok\":true}" :sha256 "sha256:abc")))
         (nil-val-inputs (axdsl:dict "model" axdsl:+ax-nil+)))
    (assert-ax-equal good-inputs (axdsl:validate-blob-inputs "test" good-inputs))
    (assert-true (null (axdsl:blob-get good-inputs "missing")))
    (assert-equal "{\"ok\":true}" (axdsl:ax-string-val (axdsl:blob-text (axdsl:blob-get good-inputs "model"))))
    (assert-axiom-error (:invalid) (axdsl:validate-blob-inputs "test" nil-val-inputs))
    (assert-axiom-error (:invalid) (axdsl:blob-get nil-val-inputs "model"))
    (assert-axiom-error (:invalid) (axdsl:blob-text nil)))
  ;; json-parse bounds & float rejection
  (assert-ax-equal (axdsl:dict "a" 1 "b" (axdsl:vec t axdsl:+ax-false+ axdsl:+ax-nil+))
                   (axdsl:json-parse "{\"a\": 1, \"b\": [true, false, null]}"))
  (assert-ax-equal (axdsl:dict "a" 1 "b" #(t :ax/false :ax/nil))
                   (axdsl:json-parse "{\"a\": 1, \"b\": [true, false, null]}"))
  (assert-axiom-error (:invalid) (axdsl:json-parse "1.5"))
  (assert-axiom-error (:invalid) (axdsl:json-parse "{\"x\": 2.25}"))
  (assert-axiom-error (:invalid) (axdsl:json-parse "{broken"))
  ;; Depth 65 exceeds limit 64
  (let ((deep (concatenate 'string
                           (make-string 65 :initial-element #\[)
                           (make-string 65 :initial-element #\]))))
    (assert-axiom-error (:invalid) (axdsl:json-parse deep))))

;;; ------------------------------------------------------------------
;;; 6. Declarative :blob-bindings validation & resolution (src/harness.lisp)

(defun %minimal-v2-harness (&rest extra)
  (apply #'axdsl:defharness "test-proj"
         :specs (axdsl:vec (axdsl:defspec "s1" "r1" :accepted))
         :tasks (axdsl:vec (axdsl:deftask "t1" :spec "s1" :scope (axdsl:set-of "src/") :obligations (axdsl:set-of "ob1")))
         :obligations (axdsl:vec (axdsl:defobligation "ob1" :test-suite :suite "u" :profile "p"))
         extra))

(deftest spec0019-blob-bindings-validation-and-resolution
  ;; Valid bindings across all 3 modes
  (let* ((h (%minimal-v2-harness
             :blob-bindings
             (axdsl:vec
              (axdsl:dict :blob "subject" :mode :subject-json)
              (axdsl:dict :blob "model" :mode :json-row :event-id "ev-model" :observation-kind :system/model)
              (axdsl:dict :blob "rows" :mode :json-tuple-rows :event-id "ev-rows"
                          :observation-kind :pool/steps :fields #(:op :limit :active :next)))))
         (h-plain (%minimal-v2-harness)))
    (assert-true (axv:ax-map-p (axh:validate-harness! h)))
    ;; :blob-bindings does NOT alter contract/digest
    (assert-equal (axdsl:contract-digest h-plain) (axdsl:contract-digest h))
    ;; Resolving with empty inputs strips :blob-bindings
    (let ((empty-res (axh:resolve-blob-bindings! h (axv:pairs->ax-map nil))))
      (assert-false (axv:ax-map-contains-kw? empty-res "blob-bindings")))
    ;; Resolving with declared blobs produces exact events in declared order & strips :blob-bindings
    (let* ((subj-dig (digest-repeat #\a))
           (inputs (axdsl:dict
                    "rows" (axdsl:dict :text "[[\"start\", 2, 0, 1]]")
                    "subject" (axdsl:dict :text (format nil "~S" subj-dig))
                    "model" (axdsl:dict :text "{\"initial\":\"s\"}")))
           (resolved (axh:resolve-blob-bindings! h inputs))
           (evs (axdsl:ax-items (axv:ax-map-get-kw resolved "events"))))
      (assert-false (axv:ax-map-contains-kw? resolved "blob-bindings"))
      (assert-ax-equal (axdsl:dict :contract-digest :auto :source-digest subj-dig)
                       (axv:ax-map-get-kw resolved "candidate"))
      (assert-equal 2 (length evs))
      (assert-equal "ev-model" (axdsl:ax-string-val (axv:ax-map-get-kw (first evs) "id")))
      (assert-equal "ev-rows" (axdsl:ax-string-val (axv:ax-map-get-kw (second evs) "id")))
      (assert-ax-equal (axdsl:vec (axdsl:dict :op "start" :limit 2 :active 0 :next 1))
                       (axv:ax-get-in (second evs) '("payload" "rows")))))
  ;; Static validation error cases
  ;; 1) Unknown key on :subject-json / :json-row / :json-tuple-rows
  (assert-axiom-error (:invalid)
    (axh:validate-harness!
     (%minimal-v2-harness :blob-bindings (axdsl:vec (axdsl:dict :blob "s" :mode :subject-json :extra 1)))))
  (assert-axiom-error (:invalid)
    (axh:validate-harness!
     (%minimal-v2-harness :blob-bindings (axdsl:vec (axdsl:dict :blob "m" :mode :json-row :event-id "e" :observation-kind :a/b :extra 1)))))
  (assert-axiom-error (:invalid)
    (axh:validate-harness!
     (%minimal-v2-harness :blob-bindings (axdsl:vec (axdsl:dict :blob "r" :mode :json-tuple-rows :event-id "e" :observation-kind :a/b :fields #(:a) :extra 1)))))
  ;; 2) Duplicate :subject-json or non-nil static :candidate
  (assert-axiom-error (:invalid)
    (axh:validate-harness!
     (%minimal-v2-harness :blob-bindings (axdsl:vec (axdsl:dict :blob "s1" :mode :subject-json)
                                                    (axdsl:dict :blob "s2" :mode :subject-json)))))
  (assert-axiom-error (:invalid)
    (axh:validate-harness!
     (%minimal-v2-harness :candidate (axdsl:dict :contract-digest :auto)
                          :blob-bindings (axdsl:vec (axdsl:dict :blob "s" :mode :subject-json)))))
  ;; 3) Duplicate :blob, blank :blob, duplicate :event-id, collision with static :events
  (assert-axiom-error (:invalid)
    (axh:validate-harness!
     (%minimal-v2-harness :blob-bindings (axdsl:vec (axdsl:dict :blob "x" :mode :json-row :event-id "e1" :observation-kind :a/b)
                                                    (axdsl:dict :blob "x" :mode :json-row :event-id "e2" :observation-kind :a/c)))))
  (assert-axiom-error (:invalid)
    (axh:validate-harness!
     (%minimal-v2-harness :blob-bindings (axdsl:vec (axdsl:dict :blob "" :mode :subject-json)))))
  (assert-axiom-error (:invalid)
    (axh:validate-harness!
     (%minimal-v2-harness :blob-bindings (axdsl:vec (axdsl:dict :blob "x" :mode :json-row :event-id "dup" :observation-kind :a/b)
                                                    (axdsl:dict :blob "y" :mode :json-row :event-id "dup" :observation-kind :a/c)))))
  (assert-axiom-error (:invalid)
    (axh:validate-harness!
     (%minimal-v2-harness :events (axdsl:vec (axdsl:dict :id "static-ev" :type :observation-recorded))
                          :blob-bindings (axdsl:vec (axdsl:dict :blob "x" :mode :json-row :event-id "static-ev" :observation-kind :a/b)))))
  ;; 4) Empty / duplicate / non-keyword :fields
  (assert-axiom-error (:invalid)
    (axh:validate-harness!
     (%minimal-v2-harness :blob-bindings (axdsl:vec (axdsl:dict :blob "r" :mode :json-tuple-rows :event-id "e" :observation-kind :a/b :fields #())))))
  (assert-axiom-error (:invalid)
    (axh:validate-harness!
     (%minimal-v2-harness :blob-bindings (axdsl:vec (axdsl:dict :blob "r" :mode :json-tuple-rows :event-id "e" :observation-kind :a/b :fields #(:a :a))))))
  (assert-axiom-error (:invalid)
    (axh:validate-harness!
     (%minimal-v2-harness :blob-bindings (axdsl:vec (axdsl:dict :blob "r" :mode :json-tuple-rows :event-id "e" :observation-kind :a/b :fields #("a"))))))
  ;; Anti-spoofing in resolve-blob-bindings!
  (let ((spoof-inputs (axdsl:dict "spoof" (axdsl:dict :text "{}")))
        (suite (axdsl:defformal-suite "s" :declarations #())))
    ;; Non-v2 input + non-empty inputs -> :invalid
    (assert-axiom-error (:invalid) (axh:resolve-blob-bindings! suite spoof-inputs))
    ;; v2 without :blob-bindings + non-empty inputs -> :invalid
    (assert-axiom-error (:invalid) (axh:resolve-blob-bindings! (%minimal-v2-harness) spoof-inputs))
    ;; v2 with empty :blob-bindings + non-empty inputs -> :invalid
    (assert-axiom-error (:invalid) (axh:resolve-blob-bindings! (%minimal-v2-harness :blob-bindings #()) spoof-inputs))
    ;; v2 with :blob-bindings + undeclared blob name -> :invalid
    (assert-axiom-error (:invalid)
      (axh:resolve-blob-bindings!
       (%minimal-v2-harness :blob-bindings (axdsl:vec (axdsl:dict :blob "declared" :mode :subject-json)))
       spoof-inputs))
    ;; Tuple arity mismatch & float rejection during resolution
    (let ((th (%minimal-v2-harness
               :blob-bindings (axdsl:vec (axdsl:dict :blob "r" :mode :json-tuple-rows :event-id "e"
                                                     :observation-kind :pool/steps :fields #(:a :b))))))
      (assert-axiom-error (:invalid)
        (axh:resolve-blob-bindings! th (axdsl:dict "r" (axdsl:dict :text "[[1, 2, 3]]"))))
      (assert-axiom-error (:invalid)
        (axh:resolve-blob-bindings! th (axdsl:dict "r" (axdsl:dict :text "[[1, 2.5]]")))))))

;;; ------------------------------------------------------------------
;;; 7. Exact equivalence with .axl examples & *blobs-supplied-p* pre-embedding

(deftest spec0019-axl-equivalence-service-pass-refined-pool
  ;; 1) service.axl (system-completeness)
  (let* ((axl-src (read-file-utf8 "examples/system-completeness/service.axl"))
         (model-json (read-file-utf8 "examples/system-completeness/good.json"))
         (broken-json (read-file-utf8 "examples/system-completeness/broken.json"))
         (inputs (axdsl:dict "model" (axdsl:dict :text model-json :sha256 (axc:sha256-bytes (axc:utf8-encode model-json)))))
         (broken-inputs (axdsl:dict "model" (axdsl:dict :text broken-json :sha256 (axc:sha256-bytes (axc:utf8-encode broken-json)))))
         (accepts-write (lambda (req) (axdsl:responds req "written")))
         (after-handover (lambda (old-reply)
                           (axdsl:vec #("crash" "stopped")
                                      #("reboot" "reopened")
                                      #("promote" "promoted")
                                      (axdsl:vec "oldWrite" old-reply)
                                      #("newWrite" "written"))))
         (svc (axdsl:defsystem
                :initial "serving"
                :states #("serving" "down" "waiting" "transferred")
                :inputs #("crash" "reboot" "promote" "oldWrite" "newWrite")
                :outputs #("stopped" "reopened" "promoted" "written" "rejected")
                :requirements
                (axdsl:vec (axdsl:must-run "healthy-write" #(#("oldWrite" "written")) :end "serving")
                           (axdsl:must-run "failover" (funcall after-handover "rejected") :end "transferred")
                           (axdsl:must-not-run "stale-write" (funcall after-handover "written")))
                :behavior
                (axdsl:vec
                 (axdsl:on-state "serving"
                   (axdsl:responds "crash" "stopped" "down")
                   (axdsl:rejects "reboot")
                   (axdsl:rejects "promote")
                   (funcall accepts-write "oldWrite")
                   (axdsl:rejects "newWrite"))
                 (axdsl:on-state "down"
                   (axdsl:rejects "crash")
                   (axdsl:responds "reboot" "reopened" "waiting")
                   (axdsl:rejects "promote")
                   (axdsl:rejects "oldWrite")
                   (axdsl:rejects "newWrite"))
                 (axdsl:on-state "waiting"
                   (axdsl:rejects "crash")
                   (axdsl:rejects "reboot")
                   (axdsl:responds "promote" "promoted" "transferred")
                   (axdsl:rejects "oldWrite")
                   (axdsl:rejects "newWrite"))
                 (axdsl:on-state "transferred"
                   (axdsl:rejects "crash")
                   (axdsl:rejects "reboot")
                   (axdsl:rejects "promote")
                   (axdsl:rejects "oldWrite")
                   (funcall accepts-write "newWrite")))))
         (cl-static (axdsl:system-gate "synth-service" svc))
         ;; Round-trip static EDN with zero blobs and with model blob
         (edn-parsed (axr:read-strict-data (axdsl:emit-edn cl-static)))
         (cl-missing (axh:resolve-blob-bindings! edn-parsed nil))
         (axl-missing (axl:eval-module-to-data axl-src))
         (cl-healthy (axh:resolve-blob-bindings! edn-parsed inputs))
         (axl-healthy (axl:eval-module-to-data axl-src :inputs inputs))
         (cl-broken (axh:resolve-blob-bindings! edn-parsed broken-inputs))
         (axl-broken (axl:eval-module-to-data axl-src :inputs broken-inputs)))
    (assert-ax-equal axl-missing cl-missing)
    (assert-ax-equal axl-healthy cl-healthy)
    (assert-ax-equal axl-broken cl-broken)
    (assert-ax-equal (axh:evaluate-harness axl-missing) (axh:evaluate-harness cl-missing))
    (assert-ax-equal (axh:evaluate-harness axl-healthy) (axh:evaluate-harness cl-healthy))
    (assert-ax-equal (axh:evaluate-harness axl-broken) (axh:evaluate-harness cl-broken))
    ;; *blobs-supplied-p* = t pre-embeds and strips :blob-bindings
    (let* ((axdsl:*inputs* inputs)
           (axdsl:*blobs-supplied-p* t)
           (pre-embedded (axdsl:system-gate "synth-service" svc)))
      (assert-false (axv:ax-map-contains-kw? pre-embedded "blob-bindings"))
      (assert-ax-equal axl-healthy pre-embedded)))
  ;; 2) pass.axl & refined.axl (history-checks)
  (let* ((pass-axl (read-file-utf8 "examples/history-checks/pass.axl"))
         (ref-axl (read-file-utf8 "examples/history-checks/refined.axl"))
         (single-ride-pass
           (axdsl:defsystem
             :initial "valid"
             :states #("valid" "spent")
             :inputs #("tap" "reload")
             :outputs #("admitted" "loaded" "rejected")
             :behavior
             (axdsl:vec (axdsl:on-state "valid" (axdsl:responds "tap" "admitted" "spent") (axdsl:rejects "reload"))
                        (axdsl:on-state "spent" (axdsl:rejects "tap") (axdsl:responds "reload" "loaded" "valid")))
             :requirements
             (axdsl:vec (axdsl:must-run "ride-again-after-reload"
                          #(#("tap" "admitted") #("reload" "loaded") #("tap" "admitted"))
                          :end "spent")
                        (axdsl:must-not-run "two-rides-on-one-fare"
                          #(#("tap" "admitted") #("tap" "admitted"))))))
         (campaign (axdsl:dict :reviewer "synthetic-fare-reviewer"
                               :through 2
                               :controls (axdsl:vec (axdsl:dict :id "retry-credit"
                                                                :inputs #("tap" "tap" "tap" "tap")
                                                                :expect #("admitted" "spent")))))
         (concrete (axdsl:dict :states #("ready" "spent0" "spent1" "spent2" "spent3")
                               :initial "ready"
                               :projection #(#("ready" "valid")
                                             #("spent0" "spent")
                                             #("spent1" "spent")
                                             #("spent2" "spent")
                                             #("spent3" "spent"))))
         (cl-pass-static (axdsl:history-gate "synth-transit" single-ride-pass campaign))
         (cl-ref-static (axdsl:refinement-gate "synth-transit" single-ride-pass campaign concrete))
         (axl-pass-empty (axl:eval-module-to-data pass-axl))
         (axl-ref-empty (axl:eval-module-to-data ref-axl)))
    (assert-ax-equal axl-pass-empty (axh:resolve-blob-bindings! (axr:read-strict-data (axdsl:emit-edn cl-pass-static)) nil))
    (assert-ax-equal axl-ref-empty (axh:resolve-blob-bindings! (axr:read-strict-data (axdsl:emit-edn cl-ref-static)) nil))
    (assert-equal (axdsl:contract-digest cl-pass-static)
                  (axv:ax-str-val (axv:ax-map-get-kw (axh:evaluate-harness axl-pass-empty) "contract/digest")))
    (assert-equal (axdsl:contract-digest cl-ref-static)
                  (axv:ax-str-val (axv:ax-map-get-kw (axh:evaluate-harness axl-ref-empty) "contract/digest"))))
  ;; 3) project-dsl scaffold (synth-pool) with :json-tuple-rows
  (let* ((pool-axl (axh:scaffold-template "synth-pool" "project-dsl"))
         (obs-json "[[\"start\",2,0,1],[\"start\",2,1,2],[\"start\",2,2,2],[\"finish\",2,0,0],[\"finish\",2,1,0],[\"finish\",2,2,1]]")
         (inputs (axdsl:dict "observations" (axdsl:dict :text obs-json)))
         (within-limit (lambda (cnt) (axdsl:vec :and (axdsl:vec :>= cnt 0) (axdsl:vec :<= cnt :limit))))
         (assume (axdsl:vec :and #(:> :limit 0) (funcall within-limit :active)))
         (must-always (funcall within-limit :next))
         (must-be-possible #(:not #(:= :next :active)))
         (reserve (lambda (op slots)
                    (axdsl:dict :op op :when (axdsl:vec :<= (axdsl:vec :+ :active slots) :limit)
                                :then (axdsl:vec :+ :active slots) :otherwise :active)))
         (release (lambda (op slots)
                    (axdsl:dict :op op :when (axdsl:vec :>= :active slots)
                                :then (axdsl:vec :- :active slots) :otherwise :active)))
         (to-step (lambda (op-map)
                    (let ((en (axdsl:ax-get op-map :when)))
                      (axdsl:dict :op (axdsl:ax-get op-map :op)
                                  :step (axdsl:vec :or
                                                   (axdsl:vec :and en (axdsl:vec := :next (axdsl:ax-get op-map :then)))
                                                   (axdsl:vec :and (axdsl:vec :not en) (axdsl:vec := :next (axdsl:ax-get op-map :otherwise))))))))
         (steps (mapcar to-step (list (funcall reserve "start" 1) (funcall release "finish" 1))))
         (sorts (axdsl:dict :limit :int :active :int :next :int))
         (decls (loop for st in steps
                      for op = (axdsl:ax-get st :op)
                      for prem = (axdsl:vec :and assume (axdsl:ax-get st :step))
                      append (list (axdsl:defproof (axdsl:ax-str op "-bounds") :sorts sorts :premise prem :conclusion must-always)
                                   (axdsl:defwitness (axdsl:ax-str op "-can-change") :sorts sorts :premise prem :conclusion must-be-possible))))
         (invs (loop for st in steps
                     for op = (axdsl:ax-get st :op)
                     collect (axdsl:dict :id op :assert (axdsl:vec :implies (axdsl:vec := :op op) (axdsl:ax-get st :step)))))
         (cl-pool
           (axdsl:defharness "synth-pool"
             :specs (axdsl:vec (axdsl:defspec "pool" "r1" :accepted))
             :tasks (axdsl:vec (axdsl:deftask "check-pool" :spec "pool" :scope (axdsl:set-of "src/")
                                 :obligations (axdsl:set-of "model" "implementation")))
             :obligations
             (axdsl:vec
              (axdsl:defobligation "model" :formal-proof
                :suite (axdsl:defformal-suite "pool-laws" :declarations (axdsl:ax-into (axdsl:vec) decls)))
              (axdsl:defobligation "implementation" :relation-table
                :observation-kind :pool/steps
                :relation (axdsl:defrelation "pool-steps"
                            :domains (axdsl:dict :op (axdsl:ax-into (axdsl:vec) (mapcar (lambda (st) (axdsl:ax-get st :op)) steps))
                                                 :limit #(2)
                                                 :active #(0 1 2))
                            :observations (axdsl:dict :next :int)
                            :invariants (axdsl:ax-into (axdsl:vec) invs))))
             :events (axdsl:vec)
             :blob-bindings (axdsl:vec (axdsl:dict :blob "observations"
                                                   :mode :json-tuple-rows
                                                   :event-id "run"
                                                   :observation-kind :pool/steps
                                                   :fields #(:op :limit :active :next)))))
         (axl-pool-missing (axl:eval-module-to-data pool-axl))
         (axl-pool-obs (axl:eval-module-to-data pool-axl :inputs inputs))
         (cl-pool-edn (axr:read-strict-data (axdsl:emit-edn cl-pool)))
         (cl-pool-missing (axh:resolve-blob-bindings! cl-pool-edn nil))
         (cl-pool-obs (axh:resolve-blob-bindings! cl-pool-edn inputs)))
    (assert-ax-equal axl-pool-missing cl-pool-missing)
    (assert-ax-equal axl-pool-obs cl-pool-obs)
    (assert-ax-equal (axh:evaluate-harness axl-pool-missing) (axh:evaluate-harness cl-pool-missing))
    (assert-ax-equal (axh:evaluate-harness axl-pool-obs) (axh:evaluate-harness cl-pool-obs))))

;;; ------------------------------------------------------------------
;;; 8. inspect-markdown (v2 and non-v2), deffault-matrix, lower-v1-scenario, lang-spec

(deftest spec0019-inspect-markdown-and-lang-spec-deprecation
  ;; v2 harness inspect-markdown
  (let* ((h (%minimal-v2-harness
             :blob-bindings (axdsl:vec (axdsl:dict :blob "model" :mode :json-row
                                                   :event-id "ev-m" :observation-kind :system/model))))
         (cdig (axdsl:contract-digest h))
         (md (axdsl:inspect-markdown "(defharness \"test-proj\")" h :source-path "contract.lisp")))
    (assert-substr cdig md)
    (assert-substr "(defharness \"test-proj\")" md)
    (assert-substr "```lisp" md)
    (assert-substr "```edn" md)
    (assert-substr "Declared Blob Bindings" md)
    (assert-false (search "decision/id" md :test #'char-equal)))
  ;; Non-v2 inspect-markdown: defformal-suite, defrelation, general strict data
  (let* ((suite (axdsl:defformal-suite "arith"
                  :declarations (axdsl:vec (axdsl:defproof "p1"
                                             :sorts (axdsl:dict :x :int)
                                             :premise #(:> :x 0)
                                             :conclusion #(:>= :x 1)))))
         (rel (axdsl:defrelation "r1"
                :domains (axdsl:dict :x #(0 1))
                :observations (axdsl:dict :y :int)
                :invariants (axdsl:vec (axdsl:dict :id "pos" :assert #(:>= :y 0)))))
         (plain (axdsl:dict :hello "world"))
         (md-suite (axdsl:inspect-markdown "(defformal-suite \"arith\" ...)" suite))
         (md-rel (axdsl:inspect-markdown "(defrelation \"r1\" ...)" rel))
         (md-plain (axdsl:inspect-markdown "(dict :hello \"world\")" plain)))
    (assert-substr "formal-suite" md-suite)
    (assert-substr (axc:digest suite) md-suite)
    (assert-substr "relation-model" md-rel)
    (assert-substr (axc:digest rel) md-rel)
    (assert-substr "canonical-data" md-plain)
    (assert-substr (axc:digest plain) md-plain))
  ;; deffault-matrix parity with stdlib/prelude.axl
  (let ((cl-fm (axdsl:deffault-matrix "fm" (axdsl:dict :faults #(:partition :skew) :topologies #(:single) :durations #(10))))
        (axl-fm (axl:eval-module-to-data "(deffault-matrix \"fm\" {:faults [:partition :skew] :topologies [:single] :durations [10]})")))
    (assert-ax-equal axl-fm cl-fm))
  ;; lang-spec-value includes :axl-deprecation and updated query command signature
  (let* ((ls (axh:lang-spec-value))
         (dep (axv:ax-map-get-kw ls "axl-deprecation"))
         (cmds (axdsl:ax-items (axv:ax-map-get-kw ls "cli-commands")))
         (query-cmd (find "query" cmds :key (lambda (c) (axv:ax-str-val (axv:ax-map-get-kw c "name"))) :test #'string=)))
    (assert-true (axv:ax-map-p dep))
    (assert-ax-equal (axv:kw "deprecated") (axv:ax-map-get-kw dep "status"))
    (assert-ax-equal (axv:kw "common-lisp-dsl") (axv:ax-map-get-kw dep "replacement"))
    (assert-equal "axiom.dsl" (axv:ax-str-val (axv:ax-map-get-kw dep "authoring-package")))
    (assert-equal "scripts/axiom-dsl-emit" (axv:ax-str-val (axv:ax-map-get-kw dep "authoring-emitter")))
    (assert-ax-equal (axv:kw "canonical-edn-v1") (axv:ax-map-get-kw dep "offline-evaluator-format"))
    (assert-true (plusp (axv:ax-count (axv:ax-map-get-kw dep "sunset-criteria"))))
    (assert-substr "PATH [--blob name=path ...]"
                   (axv:ax-str-val (axv:ax-map-get-kw query-cmd "signature")))))

;;; ------------------------------------------------------------------
;;; 9. Regression tests: explicit-blob gates under *blobs-supplied-p* & symlinked dir + .. hop

(deftest spec0019-explicit-blob-gates-and-symlink-dir-dotdot
  ;; Explicit-blob calls to system-gate / bound-system-gate / history-gate / refinement-gate
  ;; succeed when *blobs-supplied-p* is t, while raw defharness without :blob-bindings still fails closed.
  (let* ((sys (axdsl:defsystem
                :initial "valid"
                :states #("valid" "spent")
                :inputs #("tap" "reload")
                :outputs #("admitted" "loaded" "rejected")
                :behavior (axdsl:vec
                           (axdsl:on-state "valid" (axdsl:responds "tap" "admitted" "spent") (axdsl:rejects "reload"))
                           (axdsl:on-state "spent" (axdsl:rejects "tap") (axdsl:responds "reload" "loaded" "valid")))
                :requirements (axdsl:vec (axdsl:must-run "tap-once" #(#("tap" "admitted")) :end "spent"))))
         (camp (axdsl:dict :reviewer "rev" :through 1 :controls #()))
         (conc (axdsl:dict :states #("s0" "s1") :initial "s0" :projection #(#("s0" "valid") #("s1" "spent"))))
         (model-text "{\"initial\":\"valid\",\"transitions\":[]}")
         (axdsl:*inputs* (axdsl:dict "model" (axdsl:dict :text model-text)))
         (axdsl:*blobs-supplied-p* t))
    (let ((g1 (axdsl:system-gate "p" sys (axdsl:blob-get axdsl:*inputs* "model")))
          (g2 (axdsl:system-gate "p" sys nil))
          (g3 (axdsl:bound-system-gate "p" sys axdsl:*inputs*))
          (g4 (axdsl:history-gate "p" sys camp axdsl:*inputs*))
          (g5 (axdsl:refinement-gate "p" sys camp conc axdsl:*inputs*)))
      (assert-false (axv:ax-map-contains-kw? g1 "blob-bindings"))
      (assert-equal 1 (axdsl:ax-count (axv:ax-map-get-kw g1 "events")))
      (assert-equal 0 (axdsl:ax-count (axv:ax-map-get-kw g2 "events")))
      (assert-equal 1 (axdsl:ax-count (axv:ax-map-get-kw g3 "events")))
      (assert-equal 1 (axdsl:ax-count (axv:ax-map-get-kw g4 "events")))
      (assert-equal 1 (axdsl:ax-count (axv:ax-map-get-kw g5 "events"))))
    ;; Raw defharness without :blob-bindings still fails closed when *blobs-supplied-p* is t
    (assert-axiom-error (:invalid) (%minimal-v2-harness)))
  ;; POSIX symlinked directory component + .. hop bypass must fail closed (:invalid)
  (with-temp-dir (td "axiom-0019-symdir-")
    (let ((realdir (concatenate 'string td "/realdir"))
          (realsub (concatenate 'string td "/realdir/sub"))
          (dir1 (concatenate 'string td "/dir1")))
      (sb-posix:mkdir realdir #o700)
      (sb-posix:mkdir realsub #o700)
      (sb-posix:mkdir dir1 #o700)
      (axfs:write-file-utf8 (concatenate 'string realdir "/real_hostile.lisp") "(error \"hostile\")")
      (sb-posix:symlink "real_hostile.lisp" (concatenate 'string realdir "/hop2"))
      (sb-posix:symlink "../hop2" (concatenate 'string realsub "/evil.axl"))
      (sb-posix:symlink (concatenate 'string realsub) (concatenate 'string dir1 "/linkdir"))
      (assert-axiom-error (:invalid :substr "Offline evaluator never executes Common Lisp")
        (axcli::reject-lisp-source! (concatenate 'string dir1 "/linkdir/evil.axl")))
      ;; Also check relative symlinked directory target (dir1/linkdir2 -> ../realdir/sub)
      (sb-posix:symlink "../realdir/sub" (concatenate 'string dir1 "/linkdir2"))
      (assert-axiom-error (:invalid :substr "Offline evaluator never executes Common Lisp")
        (axcli::reject-lisp-source! (concatenate 'string dir1 "/linkdir2/evil.axl")))
      ;; Simulate macOS /var -> /private/var: symlinked prefix dir traversed twice via absolute target
      (let ((alias-dir (concatenate 'string td "/alias-root")))
        (sb-posix:symlink td alias-dir)
        (sb-posix:symlink (concatenate 'string alias-dir "/realdir/sub")
                          (concatenate 'string dir1 "/linkdir-mac"))
        (assert-axiom-error (:invalid :substr "Offline evaluator never executes Common Lisp")
          (axcli::reject-lisp-source! (concatenate 'string alias-dir "/dir1/linkdir-mac/evil.axl"))))
      ;; True mutual symlink loop must still fail closed with symlink loop error
      (sb-posix:symlink (concatenate 'string dir1 "/loop-b") (concatenate 'string dir1 "/loop-a"))
      (sb-posix:symlink (concatenate 'string dir1 "/loop-a") (concatenate 'string dir1 "/loop-b"))
      (assert-axiom-error (:invalid :substr "Symlink loop detected")
        (axcli::reject-lisp-source! (concatenate 'string dir1 "/loop-a"))))))

