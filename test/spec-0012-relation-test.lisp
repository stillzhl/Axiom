;;;; Spec 0012 Pure Finite Cartesian Relation-Table Engine Tests (axiom.relation).

(in-package #:axiom.test)

(defun rel-synth-model (&rest overrides)
  (let ((base (edn "{:schema/version 1
                     :id \"synth-grid\"
                     :domains {:mode [:a :b] :node [1 2]}
                     :observations {:quorum :bool :voters :ids :acked :ids :label :text}
                     :invariants [{:id \"inv-quorum\"
                                   :assert [:implies :quorum [:majority :voters :acked]]}]}")))
    (if overrides
        (axv:ax-map-merge base (apply #'m overrides))
        base)))

(defun rel-synth-rows-allow ()
  (edn "[{:mode :a :node 1 :quorum true  :voters #{1 2 3} :acked #{1 2} :label \"ok-a1\"}
         {:mode :a :node 2 :quorum false :voters #{1 2 3} :acked #{1}   :label \"ok-a2\"}
         {:mode :b :node 1 :quorum false :voters #{1 2}   :acked #{1}   :label \"ok-b1\"}
         {:mode :b :node 2 :quorum true  :voters #{1 2 3} :acked #{1 2 3} :label \"ok-b2\"}]"))

(deftest spec0012-relation-allow-and-compiled-reuse
  (assert-equal 4096 axrel:+max-cases+)
  (let* ((model (rel-synth-model))
         (compiled (axrel:compile-model model))
         (rows (rel-synth-rows-allow))
         (rep1 (axrel:check-relation compiled rows))
         (rep2 (axrel:check-relation model rows))
         (rep3 (axrel:check model rows)))
    (assert-ax-equal (k "bounded-observation") (axv:ax-map-get-kw rep1 "mode"))
    (assert-ax-equal (s "synth-grid") (axv:ax-map-get-kw rep1 "model"))
    (assert-ax-equal (s (axc:digest model)) (axv:ax-map-get-kw rep1 "model-digest"))
    (assert-ax-equal (s (axc:digest rows)) (axv:ax-map-get-kw rep1 "rows-digest"))
    (assert-ax-equal (i 4) (axv:ax-map-get-kw rep1 "expected"))
    (assert-ax-equal (i 4) (axv:ax-map-get-kw rep1 "observed"))
    (assert-ax-equal (k "allow") (axv:ax-map-get-kw rep1 "result"))
    (assert-ax-equal (v (s "inv-quorum")) (axv:ax-map-get-kw rep1 "rules"))
    (assert-false (axv:ax-map-contains-kw? rep1 "counterexample"))
    (assert-false (axv:ax-map-contains-kw? rep1 "reason"))
    (assert-ax-equal rep1 rep2)
    (assert-ax-equal rep1 rep3)))

(deftest spec0012-relation-all-column-types-and-empty-sets
  (let* ((model (edn "{:schema/version 1
                       :id \"synth-all-types\"
                       :domains {:delta [-1 0 1] :phase [:init :run]}
                       :observations {:slot :nat
                                      :offset :int
                                      :ok :bool
                                      :tag :text
                                      :state :kw
                                      :ids :ids
                                      :names :names}
                       :invariants [{:id \"inv-types\"
                                     :assert [:and
                                              [:>= :slot 0]
                                              [:<= :offset :delta]
                                              [:not= :tag \"\"]
                                              [:or [:= :phase :init] [:= :phase :run]]
                                              [:= :phase :state]
                                              [:implies :ok [:and [:subset? #{} :ids]
                                                                  [:subset? #{} :names]]]
                                              [:>= [:count :ids] 0]
                                              [:>= [:count :names] 0]]}]}"))
         (rows (edn "[{:delta -1 :phase :init :slot 0 :offset -2 :ok true  :tag \"t1\" :state :init :ids #{}    :names #{}}
                      {:delta -1 :phase :run  :slot 1 :offset -1 :ok false :tag \"t2\" :state :run  :ids #{1}   :names #{\"a\"}}
                      {:delta  0 :phase :init :slot 2 :offset  0 :ok true  :tag \"t3\" :state :init :ids #{1 2} :names #{\"a\" \"b\"}}
                      {:delta  0 :phase :run  :slot 3 :offset  0 :ok false :tag \"t4\" :state :run  :ids #{}    :names #{\"c\"}}
                      {:delta  1 :phase :init :slot 4 :offset  0 :ok true  :tag \"t5\" :state :init :ids #{9}   :names #{}}
                      {:delta  1 :phase :run  :slot 5 :offset  1 :ok false :tag \"t6\" :state :run  :ids #{0 7} :names #{\"z\"}}]"))
         (rep (axrel:check model rows)))
    (assert-ax-equal (k "allow") (axv:ax-map-get-kw rep "result"))
    (assert-ax-equal (i 6) (axv:ax-map-get-kw rep "expected"))
    (assert-ax-equal (i 6) (axv:ax-map-get-kw rep "observed"))))

(deftest spec0012-relation-all-operators
  (let* ((model (edn "{:schema/version 1
                       :id \"synth-all-ops\"
                       :domains {:k [1 2]}
                       :observations {:n :nat
                                      :s :int
                                      :flag :bool
                                      :lbl :text
                                      :voters :ids
                                      :acked :ids
                                      :roles :names
                                      :active :names}
                       :invariants [{:id \"inv-bool\"
                                     :assert [:and
                                              [:or :flag [:not :flag]]
                                              [:or false false true]
                                              [:implies [:= :lbl \"ok\"] [:not= :lbl \"bad\"]]
                                              [:not [:= :k 9]]]}
                                    {:id \"inv-cmp-arith\"
                                     :assert [:and
                                              [:< :s [:+ :n :k 1]]
                                              [:<= [:- :n :k] :n]
                                              [:> [:* :k 2 3] 5]
                                              [:>= [:- :s] -10]
                                              [:= [:- 10 3 2] 5]
                                              [:= [:+ :k :n] [:+ :n :k]]]}
                                    {:id \"inv-sets\"
                                     :assert [:and
                                              [:member :voters :k]
                                              [:member :roles \"lead\"]
                                              [:not [:member #{} 1]]
                                              [:not [:member #{} \"none\"]]
                                              [:subset? :acked :voters]
                                              [:subset? :active :roles]
                                              [:majority :voters :acked]
                                              [:majority :roles :active]
                                              [:= [:count :voters] 3]
                                              [:<= [:count :active] [:count :roles]]]}]}"))
         (rows (edn "[{:k 1 :n 4 :s -3 :flag true  :lbl \"ok\" :voters #{1 2 3} :acked #{1 2}   :roles #{\"lead\" \"p1\" \"p2\"} :active #{\"lead\" \"p1\"}}
                      {:k 2 :n 5 :s  0 :flag false :lbl \"ok\" :voters #{1 2 3} :acked #{2 3}   :roles #{\"lead\" \"p1\" \"p2\"} :active #{\"lead\" \"p2\"}}]"))
         (rep (axrel:check model rows)))
    (assert-ax-equal (k "allow") (axv:ax-map-get-kw rep "result")))
  ;; Majority edge cases: even tie is false, empty voters is false, extra non-voter acks ignored
  (let* ((m-maj (edn "{:schema/version 1
                       :id \"synth-majority\"
                       :domains {:case [1]}
                       :observations {:voters :ids :acked :ids}
                       :invariants [{:id \"inv-maj\" :assert [:majority :voters :acked]}]}"))
         (r-tie (edn "[{:case 1 :voters #{1 2 3 4} :acked #{1 2 99}}]"))
         (r-empty (edn "[{:case 1 :voters #{} :acked #{1 2}}]"))
         (r-extra-ok (edn "[{:case 1 :voters #{1 2 3} :acked #{1 2 99}}]")))
    (assert-ax-equal (k "deny") (axv:ax-map-get-kw (axrel:check m-maj r-tie) "result"))
    (assert-ax-equal (k "deny") (axv:ax-map-get-kw (axrel:check m-maj r-empty) "result"))
    (assert-ax-equal (k "allow") (axv:ax-map-get-kw (axrel:check m-maj r-extra-ok) "result"))))

(deftest spec0012-relation-defer-and-deny-precedence-and-determinism
  ;; Incomplete coverage with no violations -> :defer (:incomplete-coverage)
  (let* ((model (rel-synth-model))
         (partial-rows (edn "[{:mode :a :node 1 :quorum true :voters #{1 2 3} :acked #{1 2} :label \"ok\"}]"))
         (rep-defer (axrel:check model partial-rows))
         (rep-empty (axrel:check model (edn "[]"))))
    (assert-ax-equal (k "defer") (axv:ax-map-get-kw rep-defer "result"))
    (assert-ax-equal (k "incomplete-coverage") (axv:ax-map-get-kw rep-defer "reason"))
    (assert-ax-equal (i 4) (axv:ax-map-get-kw rep-defer "expected"))
    (assert-ax-equal (i 1) (axv:ax-map-get-kw rep-defer "observed"))
    (assert-false (axv:ax-map-contains-kw? rep-defer "counterexample"))
    (assert-ax-equal (k "defer") (axv:ax-map-get-kw rep-empty "result"))
    (assert-ax-equal (i 0) (axv:ax-map-get-kw rep-empty "observed")))
  ;; Concrete violation outranks incomplete coverage and witness is deterministic across row shuffles
  (let* ((model (edn "{:schema/version 1
                       :id \"synth-det\"
                       :domains {:mode [:a :b] :node [1 2]}
                       :observations {:ok :bool :n :nat}
                       :invariants [{:id \"inv-first\" :assert :ok}
                                    {:id \"inv-second\" :assert [:> :n 0]}]}"))
         (rows-a (edn "[{:mode :b :node 2 :ok false :n 0}
                        {:mode :a :node 2 :ok false :n 0}
                        {:mode :b :node 1 :ok true  :n 1}]"))
         (rows-b (edn "[{:mode :b :node 1 :ok true  :n 1}
                        {:mode :b :node 2 :ok false :n 0}
                        {:mode :a :node 2 :ok false :n 0}]"))
         (rep-a (axrel:check model rows-a))
         (rep-b (axrel:check model rows-b))
         (expected-witness (edn "{:mode :a :node 2 :ok false :n 0}")))
    ;; :rows-digest is computed over canonically sorted rows, so shuffled inputs produce identical reports.
    (assert-ax-equal (k "deny") (axv:ax-map-get-kw rep-a "result"))
    (assert-equal 3 (axv:ax-int-val (axv:ax-map-get-kw rep-a "observed")))
    (assert-equal 4 (axv:ax-int-val (axv:ax-map-get-kw rep-a "expected")))
    (assert-ax-equal (s "inv-first") (ax-get-in* rep-a '("counterexample" "rule")))
    (assert-ax-equal expected-witness (ax-get-in* rep-a '("counterexample" "witness")))
    (assert-false (axv:ax-map-contains-kw? rep-a "reason"))
    (assert-equal (axc:canonical-str rep-a) (axc:canonical-str rep-b))
    (assert-ax-equal (axv:ax-map-get-kw rep-a "rows-digest")
                     (axv:ax-map-get-kw rep-b "rows-digest"))))

(deftest spec0012-relation-case-limit-boundaries
  ;; Exact boundary: 64 * 64 = 4096 compiles cleanly
  (let* ((d64 (axv:seq->ax-vec (loop for idx from 0 below 64 collect (i idx))))
         (m-ok (m "schema/version" (i 1)
                  "id" (s "synth-limit-ok")
                  "domains" (m "x" d64 "y" d64)
                  "observations" (m "ok" (k "bool"))
                  "invariants" (v (m "id" (s "inv-ok") "assert" (v (k "=") (k "ok") axv:+true+)))))
         (compiled (axrel:compile-model m-ok)))
    (assert-ax-equal (k "defer") (axv:ax-map-get-kw (axrel:check-relation compiled (edn "[]")) "result")))
  ;; Over boundary: 4097 * 1 = 4097 fails with :invalid
  (let* ((d4097 (axv:seq->ax-vec (loop for idx from 0 below 4097 collect (i idx))))
         (m-too-big (m "schema/version" (i 1)
                       "id" (s "synth-limit-over")
                       "domains" (m "x" d4097)
                       "observations" (m "ok" (k "bool"))
                       "invariants" (v (m "id" (s "inv-ok") "assert" (v (k "=") (k "ok") axv:+true+))))))
    (assert-axiom-error (:invalid :substr "case limit")
      (axrel:compile-model m-too-big))))

(deftest spec0012-relation-invalid-models-and-rows
  ;; Schema / version / id / domains / observations / invariants rejections
  (assert-axiom-error (:invalid)
    (axrel:compile-model (axv:ax-map-assoc-kw (rel-synth-model) "schema/version" (i 2))))
  (assert-axiom-error (:invalid)
    (axrel:compile-model (axv:ax-map-assoc-kw (rel-synth-model) "extra" axv:+true+)))
  (assert-axiom-error (:invalid)
    (axrel:compile-model (axv:ax-map-assoc-kw (rel-synth-model) "id" (s "-bad-id"))))
  (assert-axiom-error (:invalid)
    (axrel:compile-model (rel-synth-model "domains" (m))))
  (assert-axiom-error (:invalid)
    (axrel:compile-model (rel-synth-model "domains" (m "x" (v)))))
  (assert-axiom-error (:invalid)
    (axrel:compile-model (rel-synth-model "observations" (m))))
  (assert-axiom-error (:invalid)
    (axrel:compile-model (rel-synth-model "observations" (m "bad" (k "float")))))
  ;; Domain/observation overlap
  (assert-axiom-error (:invalid)
    (axrel:compile-model (rel-synth-model "observations" (m "mode" (k "kw")))))
  ;; Non-homogeneous domains
  (assert-axiom-error (:invalid)
    (axrel:compile-model (rel-synth-model "domains" (m "x" (edn "[1 \"a\"]")))))
  (assert-axiom-error (:invalid)
    (axrel:compile-model (rel-synth-model "domains" (m "x" (edn "[true 1]")))))
  (assert-axiom-error (:invalid)
    (axrel:compile-model (rel-synth-model "domains" (m "x" (edn "[#{1} #{\"a\"}]")))))
  (assert-axiom-error (:invalid)
    (axrel:compile-model (rel-synth-model "domains" (m "x" (edn "[:a \"a\"]")))))
  ;; Duplicate domain values (including equal sets with different literal order)
  (assert-axiom-error (:invalid)
    (axrel:compile-model (rel-synth-model "domains" (m "x" (edn "[1 1]")))))
  (assert-axiom-error (:invalid)
    (axrel:compile-model (rel-synth-model "domains" (m "x" (edn "[#{1 2} #{2 1}]")))))
  ;; Duplicate invariant IDs
  (assert-axiom-error (:invalid :substr "Duplicate invariant")
    (axrel:compile-model
     (rel-synth-model "invariants"
                      (edn "[{:id \"dup\" :assert [:and :quorum true]}
                             {:id \"dup\" :assert [:or :quorum true]}]"))))
  ;; Non-boolean invariant, unknown column, undeclared kw literal, type/arity mismatches
  (assert-axiom-error (:invalid)
    (axrel:compile-model (rel-synth-model "invariants" (edn "[{:id \"bad\" :assert [:+ :node 1]}]"))))
  (assert-axiom-error (:invalid :substr "Unknown relation column")
    (axrel:compile-model (rel-synth-model "invariants" (edn "[{:id \"bad\" :assert [:= :missing 1]}]"))))
  (assert-axiom-error (:invalid :substr "Unknown relation column")
    (axrel:compile-model (rel-synth-model "invariants" (edn "[{:id \"bad\" :assert [:= :mode :undeclared]}]"))))
  ;; Domain kw literal works on left-hand side too, while unknown left-hand col fails
  (let* ((m-kw (edn "{:schema/version 1
                      :id \"synth-kw-lhs\"
                      :domains {:mode [:a :b]}
                      :observations {:flag :bool}
                      :invariants [{:id \"inv-lhs\" :assert [:implies [:= :a :mode] :flag]}]}"))
         (r-kw (edn "[{:mode :a :flag true} {:mode :b :flag false}]")))
    (assert-ax-equal (k "allow") (axv:ax-map-get-kw (axrel:check m-kw r-kw) "result")))
  (assert-axiom-error (:invalid :substr "Unknown relation column")
    (axrel:compile-model (rel-synth-model "invariants" (edn "[{:id \"bad\" :assert [:= :missing :mode]}]"))))
  (assert-axiom-error (:invalid)
    (axrel:compile-model (rel-synth-model "invariants" (edn "[{:id \"bad\" :assert [:member :voters -1]}]"))))
  (assert-axiom-error (:invalid)
    (axrel:compile-model (rel-synth-model "invariants" (edn "[{:id \"bad\" :assert [:subset? :voters #{\"a\"}]}]"))))
  (assert-axiom-error (:invalid)
    (axrel:compile-model (rel-synth-model "invariants" (edn "[{:id \"bad\" :assert [:and :quorum]}]"))))
  (assert-axiom-error (:invalid)
    (axrel:compile-model (rel-synth-model "invariants" (edn "[{:id \"bad\" :assert [:bogus :quorum]}]"))))
  (assert-axiom-error (:invalid)
    (axrel:compile-model (rel-synth-model "invariants" (edn "[123]"))))
  (assert-axiom-error (:invalid)
    (axrel:check-relation (s "not-a-model") (edn "[]")))
  ;; Row validation failures
  (let ((model (rel-synth-model)))
    ;; Non-vector rows
    (assert-axiom-error (:invalid) (axrel:check model (m)))
    ;; observed > expected rejected upfront (even with malformed rows inside!)
    (assert-axiom-error (:invalid :substr "observation count")
      (axrel:check model (edn "[1 2 3 4 5]")))
    ;; Missing/extra column
    (assert-axiom-error (:invalid)
      (axrel:check model (edn "[{:mode :a :node 1 :quorum true :voters #{1} :acked #{1}}]")))
    (assert-axiom-error (:invalid)
      (axrel:check model (edn "[{:mode :a :node 1 :quorum true :voters #{1} :acked #{1} :label \"x\" :extra 1}]")))
    ;; Out-of-domain value
    (assert-axiom-error (:invalid)
      (axrel:check model (edn "[{:mode :c :node 1 :quorum true :voters #{1} :acked #{1} :label \"x\"}]")))
    ;; nil value rejected
    (assert-axiom-error (:invalid)
      (axrel:check model (edn "[{:mode :a :node 1 :quorum nil :voters #{1} :acked #{1} :label \"x\"}]")))
    ;; Type mismatch: negative in :nat, negative inside :ids
    (assert-axiom-error (:invalid)
      (axrel:check (rel-synth-model "observations" (m "n" (k "nat"))
                                    "invariants" (edn "[{:id \"ok\" :assert [:>= :n 0]}]"))
                   (edn "[{:mode :a :node 1 :n -1}]")))
    (assert-axiom-error (:invalid)
      (axrel:check model (edn "[{:mode :a :node 1 :quorum true :voters #{-1} :acked #{} :label \"x\"}]")))
    ;; Duplicate domain tuple
    (assert-axiom-error (:invalid :reason "duplicate-tuple")
      (axrel:check model (edn "[{:mode :a :node 1 :quorum true :voters #{1} :acked #{1} :label \"x\"}
                                {:mode :a :node 1 :quorum true :voters #{2} :acked #{2} :label \"y\"}]"))))
  ;; Duplicate domain tuple with set-typed domain written in different order
  (let ((m-set-dom (edn "{:schema/version 1
                          :id \"synth-set-dom\"
                          :domains {:pair [#{1 2} #{1 3}]}
                          :observations {:ok :bool}
                          :invariants [{:id \"inv-ok\" :assert :ok}]}"))
        (r-dup (edn "[{:pair #{1 2} :ok true} {:pair #{2 1} :ok true}]")))
    (assert-axiom-error (:invalid :reason "duplicate-tuple")
      (axrel:check m-set-dom r-dup))))

(deftest spec0012-relation-int64-overflow-and-underflow
  ;; Compile-time constant overflow
  (assert-axiom-error (:invalid :reason "integer-overflow")
    (axrel:compile-model
     (edn "{:schema/version 1
            :id \"synth-const-ovf\"
            :domains {:k [1]}
            :observations {:ok :bool}
            :invariants [{:id \"inv\" :assert [:= [:+ 9223372036854775807 1] 0]}]}")))
  ;; Intermediate step overflow even if final sum would fit
  (assert-axiom-error (:invalid :reason "integer-overflow")
    (axrel:compile-model
     (edn "{:schema/version 1
            :id \"synth-mid-ovf\"
            :domains {:k [1]}
            :observations {:ok :bool}
            :invariants [{:id \"inv\" :assert [:= [:+ 9223372036854775807 1 -1] 9223372036854775807]}]}")))
  ;; Runtime row-dependent overflow/underflow for +, unary -, binary -, and *
  (let ((row-max (edn "[{:k 1 :v 9223372036854775807}]"))
        (row-min (edn "[{:k 1 :v -9223372036854775808}]"))
        (mk (lambda (expr)
              (m "schema/version" (i 1)
                 "id" (s "synth-rt-ovf")
                 "domains" (m "k" (v (i 1)))
                 "observations" (m "v" (k "int"))
                 "invariants" (v (m "id" (s "inv") "assert" (edn expr)))))))
    (assert-axiom-error (:invalid :reason "integer-overflow")
      (axrel:check (funcall mk "[:= [:+ :v 1] 0]") row-max))
    (assert-axiom-error (:invalid :reason "integer-overflow")
      (axrel:check (funcall mk "[:= [:- :v] 0]") row-min))
    (assert-axiom-error (:invalid :reason "integer-overflow")
      (axrel:check (funcall mk "[:= [:- :v 1] 0]") row-min))
    (assert-axiom-error (:invalid :reason "integer-overflow")
      (axrel:check (funcall mk "[:= [:* :v -1] 0]") row-min))
    (assert-axiom-error (:invalid :reason "integer-overflow")
      (axrel:check (funcall mk "[:= [:* :v 2] 0]") row-max))))

(defun rel-strip-lisp-comments (src)
  (axv:str-join
   (string #\Newline)
   (mapcar (lambda (line)
             (let ((semi (position #\; line)))
               (if semi (subseq line 0 semi) line)))
           (axv:str-split src #\Newline))))

(deftest spec0012-relation-static-purity
  (let* ((pkg (find-package "AXIOM.RELATION"))
         (uses (mapcar #'package-name (package-use-list pkg)))
         (raw-src (read-file-utf8 (concatenate 'string (source-root-prefix) "relation.lisp")))
         (src (rel-strip-lisp-comments raw-src)))
    (assert-equal '("COMMON-LISP") uses)
    (dolist (forbidden '("sb-ext:" "sb-alien:" "sb-bsd-sockets" "sb-posix:"
                         "uiop:" "with-open-file" "(open " "probe-file"
                         "delete-file" "(load " "intern" "(eval " "cl:eval"
                         "read-from-string"))
      (assert-false (search forbidden src :test #'char-equal)
                    (format nil "Forbidden token ~S in src/relation.lisp" forbidden)))))
