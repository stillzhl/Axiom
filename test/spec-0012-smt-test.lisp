;;;; Offline unit tests for pure SMT-LIB2 compiler, DAG-shared emitter,
;;;; bounded S-expression parser, S1 decision table, S6(b) evidence verifier,
;;;; S7 unpinned guard, and suite evaluator (axiom.smt).
;;;; Zero live solver binary required; all names are strictly synthetic.

(in-package #:axiom.test)

;;; ------------------------------------------------------------------
;;; Helpers

(defun make-decl (kind id sorts premise conclusion &key defs timeout-ms)
  (let ((pairs (list (cons (k "kind") (k kind))
                     (cons (k "id") (s id))
                     (cons (k "sorts") sorts)
                     (cons (k "premise") premise)
                     (cons (k "conclusion") conclusion))))
    (when defs
      (setf pairs (append pairs (list (cons (k "defs") defs)))))
    (when timeout-ms
      (setf pairs (append pairs (list (cons (k "timeout-ms") (i timeout-ms))))))
    (axv:pairs->ax-map pairs)))

(defun make-suite (decls &key (id "synth-suite") defs timeout-ms)
  (let ((pairs (list (cons (k "id") (s id))
                     (cons (k "declarations") (axv:seq->ax-vec decls)))))
    (when defs
      (setf pairs (append pairs (list (cons (k "defs") defs)))))
    (when timeout-ms
      (setf pairs (append pairs (list (cons (k "timeout-ms") (i timeout-ms))))))
    (axv:pairs->ax-map pairs)))

(defun count-substr (needle haystack)
  (let ((count 0)
        (start 0)
        (nlen (length needle)))
    (loop for pos = (search needle haystack :start2 start :test #'char=)
          while pos
          do (incf count)
             (setf start (+ pos nlen)))
    count))

(defun make-fake-solve-map (status &key raw-status followup-status reason-unknown model model-raw error)
  (axv:ax-map-of "status" (k status)
                 "raw-status" (if raw-status (s raw-status) axv:+nil+)
                 "followup-status" (if followup-status (s followup-status) axv:+nil+)
                 "exit" (i 0)
                 "stdout" (s (or raw-status status))
                 "stderr" (s "")
                 "reason-unknown" (if reason-unknown (s reason-unknown) axv:+nil+)
                 "model" (or model axv:+nil+)
                 "model-raw" (if model-raw (s model-raw) axv:+nil+)
                 "error" (if error (s error) axv:+nil+)
                 "z3-version" axv:+nil+))

;;; ------------------------------------------------------------------
;;; 1. Sorts, Constructors, Operators & Strict No-Coercion Matrix

(deftest spec0012-smt-constants-and-basic-proof
  (assert-equal 65536 axsmt:+max-ast-nodes+)
  (assert-equal 4096 axsmt:+max-bigint-digits+)
  (assert-equal 1024 axsmt:+max-pow2-exp+)
  (assert-equal 4194304 axsmt:+max-script-bytes+)
  (assert-equal 256 axsmt:+max-bitvec-width+)
  (let* ((d (make-decl "proof" "synth-basic"
                       (m "x" (k "int") "y" (k "int"))
                       (v (k "and") (v (k ">=") (k "x") (i 0)) (v (k ">=") (k "y") (i 0)))
                       (v (k ">=") (v (k "+") (k "x") (k "y")) (i 0))))
         (norm (axsmt:validate-declaration! d))
         (queries (axsmt:compile-declaration-queries norm :timeout-ms 5000)))
    (assert-equal 2 (length queries))
    (let ((q1 (first queries))
          (q2 (second queries)))
      (assert-ax-equal (k "premise") (axv:ax-map-get-kw q1 "phase"))
      (assert-ax-equal (k "sat") (axv:ax-map-get-kw q1 "expected"))
      (assert-ax-equal axv:+false+ (axv:ax-map-get-kw q1 "extract-model?"))
      (assert-ax-equal (k "negated-conclusion") (axv:ax-map-get-kw q2 "phase"))
      (assert-ax-equal (k "unsat") (axv:ax-map-get-kw q2 "expected"))
      (assert-ax-equal axv:+true+ (axv:ax-map-get-kw q2 "extract-model?"))
      ;; S2: exactly one (check-sat) and NO (get-model) in initial scripts
      (dolist (q queries)
        (let ((scr (axv:ax-str-val (axv:ax-map-get-kw q "script"))))
          (assert-equal 1 (count-substr "(check-sat)" scr))
          (assert-equal 0 (count-substr "(get-model)" scr))
          (assert-substr "(set-option :timeout 5000)" scr)
          (assert-substr "(declare-const v_x Int)" scr)
          (assert-substr "(declare-const v_y Int)" scr)
          (assert-true (axv:digest-str-p (axv:ax-str-val (axv:ax-map-get-kw q "script-digest")))))))))

(deftest spec0012-smt-no-implicit-int-real-coercion
  (let ((bad-eq (make-decl "proof" "synth-mix-eq"
                           (m "x" (k "int") "r" (k "real"))
                           axv:+true+
                           (v (k "=") (k "x") (k "r"))))
        (bad-add (make-decl "proof" "synth-mix-add"
                            (m "x" (k "int") "r" (k "real"))
                            axv:+true+
                            (v (k ">") (v (k "+") (k "x") (k "r")) (i 0))))
        (bad-lt (make-decl "proof" "synth-mix-lt"
                           (m "x" (k "int") "r" (k "real"))
                           axv:+true+
                           (v (k "<") (k "x") (k "r"))))
        (bad-ite (make-decl "proof" "synth-mix-ite"
                            (m "b" (k "bool") "x" (k "int") "r" (k "real"))
                            axv:+true+
                            (v (k "=") (v (k "ite") (k "b") (k "x") (k "r")) (i 0))))
        (good-conv (make-decl "proof" "synth-conv-ok"
                              (m "x" (k "int") "r" (k "real"))
                              (v (k "is_int") (k "r"))
                              (v (k "and")
                                 (v (k "=") (v (k "to_real") (k "x")) (k "r"))
                                 (v (k "=") (v (k "to_int") (k "r")) (k "x"))))))
    (assert-axiom-error (:invalid :reason "sort-mismatch") (axsmt:validate-declaration! bad-eq))
    (assert-axiom-error (:invalid :reason "sort-mismatch") (axsmt:validate-declaration! bad-add))
    (assert-axiom-error (:invalid :reason "sort-mismatch") (axsmt:validate-declaration! bad-lt))
    (assert-axiom-error (:invalid :reason "sort-mismatch") (axsmt:validate-declaration! bad-ite))
    (let ((scr (axsmt:emit-script good-conv :negated-conclusion)))
      (assert-substr "(is_int v_r)" scr)
      (assert-substr "(to_real v_x)" scr)
      (assert-substr "(to_int v_r)" scr))))

(deftest spec0012-smt-pow2-bigint-rat-and-int-ops
  (let* ((d (make-decl "proof" "synth-arith"
                       (m "x" (k "int") "r" (k "real"))
                       (v (k "and")
                          (v (k "not=") (k "x") (i 0))
                          (v (k ">") (k "x") (v (k "-") (i 5)))
                          (v (k "=") (v (k "pow2") (i 64))
                             (v (k "bigint") (s "18446744073709551616")))
                          (v (k "<") (v (k "bigint") (s "-99999999999999999999999999")) (i 0))
                          (v (k "=") (k "r") (v (k "/") (v (k "rat") (i -3) (i 4)) (v (k "rat") (i 1) (i 2)))))
                       (v (k "and")
                          (v (k ">=") (v (k "abs") (v (k "mod") (k "x") (i 3))) (i 0))
                          (v (k "=") (v (k "+") (v (k "*") (i 3) (v (k "div") (k "x") (i 3)))
                                         (v (k "mod") (k "x") (i 3)))
                             (k "x"))
                          (v (k "=") (v (k "+") (v (k "-") (k "r")) (k "r")) (v (k "rat") (i 0) (i 1))))))
         (scr (axsmt:emit-script d :negated-conclusion)))
    (assert-substr "18446744073709551616" scr)
    (assert-substr "(- 99999999999999999999999999)" scr)
    (assert-substr "(/ (- 3) 4)" scr)
    (assert-substr "(/ 1 2)" scr)
    (assert-substr "(div v_x 3)" scr)
    (assert-substr "(mod v_x 3)" scr)
    (assert-substr "(abs " scr)))

(deftest spec0012-smt-bool-and-cardinality-ops
  (let* ((d (make-decl "proof" "synth-card"
                       (m "a" (k "bool") "b" (k "bool") "c" (k "bool"))
                       (v (k "and")
                          (v (k "implies") (k "a") (k "b"))
                          (v (k "iff") (k "b") (k "c"))
                          (v (k "xor") (k "a") (k "b") (k "c"))
                          (v (k "distinct") (k "a") (k "b")))
                       (v (k "and")
                          (v (k ">=") (v (k "count-true") (k "a") (k "b") (k "c")) (i 0))
                          (v (k "at-least") (i 2) (k "a") (k "b") (k "c"))
                          (v (k "majority") (k "a") (k "b") (k "c")))))
         (scr (axsmt:emit-script d :negated-conclusion)))
    (assert-substr "(=> v_a v_b)" scr)
    (assert-substr "(= v_b v_c)" scr)
    (assert-substr "(xor (xor v_a v_b) v_c)" scr)
    (assert-substr "(distinct v_a v_b)" scr)
    (assert-substr "(ite v_a 1 0)" scr)
    (assert-substr "(>= " scr)
    (assert-substr "(> (* 2 " scr)
    ;; Empty count-true and majority
    (let* ((d2 (make-decl "witness" "synth-empty-card"
                          (m)
                          (v (k "=") (v (k "count-true")) (i 0))
                          (v (k "not") (v (k "majority")))))
           (s2 (axsmt:emit-script d2 :witness)))
      (assert-substr "(= 0 0)" s2)
      (assert-substr "(not false)" s2))))

(deftest spec0012-smt-bitvector-matrix
  (let* ((d (make-decl "proof" "synth-bv"
                       (m "a" (v (k "bitvec") (i 8))
                          "b" (v (k "bitvec") (i 8))
                          "n" (k "int"))
                       (v (k "and")
                          (v (k "bvule") (k "a") (v (k "bv") (i 255) (i 8)))
                          (v (k "bvult") (k "a") (k "b"))
                          (v (k "bvugt") (k "b") (k "a"))
                          (v (k "bvuge") (k "b") (k "a"))
                          (v (k "bvslt") (k "a") (k "b"))
                          (v (k "bvsle") (k "a") (k "b"))
                          (v (k "bvsgt") (k "b") (k "a"))
                          (v (k "bvsge") (k "b") (k "a")))
                       (v (k "and")
                          (v (k "=") (v (k "bv2nat") (v (k "int2bv") (i 8) (k "n")))
                             (v (k "mod") (k "n") (v (k "pow2") (i 8))))
                          (v (k "=")
                             (v (k "concat")
                                (v (k "extract") (i 7) (i 4) (v (k "bvadd") (k "a") (k "b")))
                                (v (k "extract") (i 3) (i 0) (v (k "bvsub") (k "a") (k "b"))))
                             (v (k "bvand") (v (k "bvor") (v (k "bvxor") (k "a") (k "b"))
                                                        (v (k "bvnot") (v (k "bvneg") (k "a"))))
                                            (v (k "bvmul") (v (k "bvudiv") (k "a") (v (k "bv") (i 1) (i 8)))
                                                           (v (k "bvurem") (k "b") (v (k "bv") (i 2) (i 8))))))
                          (v (k "=")
                             (v (k "zero_extend") (i 8) (v (k "bvshl") (k "a") (v (k "bv") (i 1) (i 8))))
                             (v (k "sign_extend") (i 8)
                                (v (k "bvsdiv")
                                   (v (k "bvsrem") (k "a") (v (k "bv") (i 3) (i 8)))
                                   (v (k "bvlshr") (k "b") (v (k "bvashr") (k "a") (v (k "bv") (i 1) (i 8))))))))))
         (scr (axsmt:emit-script d :negated-conclusion)))
    (assert-substr "(_ BitVec 8)" scr)
    (assert-substr "(_ bv255 8)" scr)
    (assert-substr "(bv2nat ((_ int2bv 8) v_n))" scr)
    (assert-substr "((_ extract 7 4)" scr)
    (assert-substr "(concat " scr)
    (assert-substr "((_ zero_extend 8)" scr)
    (assert-substr "((_ sign_extend 8)" scr)
    (assert-substr "(bvneg v_a)" scr)
    (assert-substr "(bvashr " scr)))

(deftest spec0012-smt-let-shadowing-quantifiers-and-defs
  (let* ((d (make-decl "proof" "synth-let-q"
                       (m "x" (k "int") "y" (k "int"))
                       (v (k "and")
                          (v (k ">=") (k "x") (i 0))
                          (v (k "=")
                             (v (k "let")
                                (v (v (k "x") (v (k "+") (k "x") (i 1))))
                                (v (k "let")
                                   (v (v (k "x") (v (k "+") (k "x") (i 10))))
                                   (k "x")))
                             (v (k "+") (k "x") (i 11))))
                       (v (k "and")
                          (v (k "helper-nonneg") (k "x"))
                          (v (k "forall")
                             (v (v (k "x") (k "int")))
                             (v (k "exists")
                                (v (v (k "y") (k "int")))
                                (v (k ">") (k "y") (k "x")))))
                       :defs (m "helper-nonneg"
                                (m "params" (v (v (k "z") (k "int")))
                                   "return" (k "bool")
                                   "body" (v (k ">=") (k "z") (i 0))))))
         (scr (axsmt:emit-script d :negated-conclusion)))
    (assert-substr "(define-fun f_helper_mnonneg" scr)
    (assert-substr "(forall ((b_" scr)
    (assert-substr "(exists ((b_" scr)
    ;; Outer global v_x must remain distinct from shadowed binder names b_*_x
    (assert-substr "(+ v_x 1)" scr)
    (assert-substr "(let ((b_" scr)
    ;; Ensure lexical binder expressions are NOT hoisted outside their binder
    (assert-false (search "(let ((_s0 (+ b_" scr :test #'char=)))
  ;; Repeated expression mentioning a let-bound variable must NEVER be hoisted outside its binder
  (let* ((d2 (make-decl "proof" "synth-no-hoist"
                        (m "x" (k "int"))
                        (v (k "let")
                           (v (v (k "x") (v (k "+") (k "x") (i 1))))
                           (v (k "and")
                              (v (k ">=") (v (k "+") (k "x") (i 2)) (i 0))
                              (v (k ">=") (v (k "+") (k "x") (i 2)) (i 0))))
                        (v (k ">=") (k "x") (i 0))))
         (s2 (axsmt:emit-script d2 :premise)))
    (assert-false (search "_s0" s2 :test #'char=))))

(deftest spec0012-smt-dag-subterm-sharing-compact
  ;; Build an 18-step repeated expression using nested :let sharing
  (let* ((shared-leaf (v (k "+") (v (k "*") (k "a") (k "b")) (v (k "+") (k "c") (k "d"))))
         ;; Repeat identical compound expression 20 times in a single assertion without let
         (terms (loop repeat 20 collect (v (k ">=") shared-leaf (i 0))))
         (d-shared (make-decl "proof" "synth-dag-share"
                              (m "a" (k "int") "b" (k "int") "c" (k "int") "d" (k "int"))
                              (axv:seq->ax-vec (cons (k "and") terms))
                              (v (k ">=") shared-leaf (i 0))))
         (scr (axsmt:emit-script d-shared :premise)))
    ;; Repeated leaf (+ (* a b) (+ c d)) MUST be factored into _s0 / _s1!
    (assert-substr "_s0" scr)
    (assert-equal 1 (count-substr "(* v_a v_b)" scr))
    (assert-true (< (length scr) 1200)))
  ;; 18-step doubling chain via :let stays strictly linear in script size
  (let* ((bindings
           (loop for step from 1 to 18
                 for prev = (if (= step 1) (k "x") (k (format nil "t~D" (1- step))))
                 for cur = (k (format nil "t~D" step))
                 collect (v cur (v (k "+") prev prev))))
         ;; SMT-LIB2 let is parallel so nest sequentially for chain semantics
         (body (v (k ">=") (k "t18") (i 0))))
    (dolist (pair (reverse bindings))
      (setf body (v (k "let") (v pair) body)))
    (let* ((d-chain (make-decl "proof" "synth-chain18"
                               (m "x" (k "int"))
                               (v (k ">=") (k "x") (i 0))
                               body))
           (scr (axsmt:emit-script d-chain :negated-conclusion)))
      (assert-true (< (length scr) 4000)))))

(deftest spec0012-smt-injection-and-caps-rejected
  ;; Identifier injection attempts
  (assert-axiom-error (:invalid :reason "invalid-identifier")
    (axsmt:validate-declaration!
     (make-decl "proof" "synth-inj1"
                (m "x) (check-sat) (;" (k "int"))
                axv:+true+ axv:+true+)))
  (assert-axiom-error (:invalid :reason "invalid-identifier")
    (axsmt:validate-declaration!
     (make-decl "proof" "synth-inj2"
                (m "x|y" (k "int"))
                axv:+true+ axv:+true+)))
  (assert-axiom-error (:invalid :reason "invalid-id")
    (axsmt:validate-declaration!
     (make-decl "proof" "bad) (check-sat"
                (m "x" (k "int"))
                axv:+true+ axv:+true+)))
  ;; Caps: bitvec width, pow2 exp, bigint digits, rat den <= 0, extract bounds
  (assert-axiom-error (:invalid :reason "invalid-bitvec-width")
    (axsmt:validate-declaration!
     (make-decl "proof" "synth-bv0" (m "x" (v (k "bitvec") (i 0))) axv:+true+ axv:+true+)))
  (assert-axiom-error (:invalid :reason "invalid-bitvec-width")
    (axsmt:validate-declaration!
     (make-decl "proof" "synth-bv257" (m "x" (v (k "bitvec") (i 257))) axv:+true+ axv:+true+)))
  (assert-axiom-error (:invalid :reason "pow2-limit-exceeded")
    (axsmt:validate-declaration!
     (make-decl "proof" "synth-pow2-big" (m) axv:+true+ (v (k "=") (v (k "pow2") (i 1025)) (i 0)))))
  (assert-axiom-error (:invalid :reason "bigint-limit-exceeded")
    (axsmt:validate-declaration!
     (make-decl "proof" "synth-bi-big" (m) axv:+true+
                (v (k "=") (v (k "bigint") (s (make-string 4097 :initial-element #\9))) (i 0)))))
  (assert-axiom-error (:invalid :reason "invalid-rational")
    (axsmt:validate-declaration!
     (make-decl "proof" "synth-rat0" (m) axv:+true+ (v (k "=") (v (k "rat") (i 1) (i 0)) (v (k "rat") (i 1) (i 1))))))
  (assert-axiom-error (:invalid :reason "invalid-extract-bounds")
    (axsmt:validate-declaration!
     (make-decl "proof" "synth-ext-bad" (m "b" (v (k "bitvec") (i 8))) axv:+true+
                (v (k "=") (v (k "extract") (i 8) (i 0) (k "b")) (k "b")))))
  ;; Duplicate declaration IDs in suite
  (let ((d1 (make-decl "proof" "synth-dup" (m "x" (k "int")) (v (k ">=") (k "x") (i 0)) (v (k ">=") (k "x") (i 0))))
        (d2 (make-decl "witness" "synth-dup" (m "x" (k "int")) (v (k ">=") (k "x") (i 0)) (v (k "=") (k "x") (i 1)))))
    (assert-axiom-error (:invalid :reason "duplicate-declaration-id")
      (axsmt:validate-suite! (make-suite (list d1 d2)))))
  ;; AST node cap (> 65536 nodes)
  (let ((big-expr (i 1)))
    (dotimes (_ 16)
      (setf big-expr (v (k "+") big-expr big-expr)))
    (assert-axiom-error (:invalid :reason "ast-node-limit")
      (axsmt:validate-declaration!
       (make-decl "proof" "synth-ast-cap" (m) axv:+true+ (v (k ">=") big-expr (i 0)))))))

;;; ------------------------------------------------------------------
;;; 2. S2 Followup Script & Standalone S-Expression / Model Parser

(deftest spec0012-smt-followup-script
  (let* ((d (make-decl "proof" "synth-fup"
                       (m "x" (k "int"))
                       (v (k ">=") (k "x") (i 0))
                       (v (k ">") (k "x") (i 5))))
         (base (axsmt:emit-script d :negated-conclusion :timeout-ms 1000))
         (m-scr (axsmt:emit-followup-script base :model))
         (r-scr (axsmt:emit-followup-script base :reason-unknown)))
    (assert-equal 1 (count-substr "(check-sat)" base))
    (assert-equal 0 (count-substr "(get-model)" base))
    (assert-equal 1 (count-substr "(check-sat)" m-scr))
    (assert-substr "(set-option :produce-models true)" m-scr)
    (assert-substr "(get-model)" m-scr)
    (assert-true (< (search "(set-option :produce-models true)" m-scr)
                    (search "(check-sat)" m-scr)))
    (assert-true (< (search "(check-sat)" m-scr)
                    (search "(get-model)" m-scr)))
    (assert-true (< (search "(get-model)" m-scr)
                    (search "(exit)" m-scr)))
    (assert-equal 1 (count-substr "(check-sat)" r-scr))
    (assert-substr "(get-info :reason-unknown)" r-scr)
    (assert-true (< (search "(get-info :reason-unknown)" r-scr)
                    (search "(exit)" r-scr)))))

(deftest spec0012-smt-status-and-reason-parsers
  (let ((r-sat (axsmt:parse-solver-status (format nil "sat~%")))
        (r-unsat (axsmt:parse-solver-status (format nil "  unsat  ~%")))
        (r-unk (axsmt:parse-solver-status (format nil "; comment~%unknown~%")))
        (r-err (axsmt:parse-solver-status (format nil "(error \"line 1 column 1: bad\")~%")))
        (r-trail (axsmt:parse-solver-status (format nil "sat~%unsat~%")))
        (r-empty (axsmt:parse-solver-status (format nil "   ~%")))
        (r-bogus (axsmt:parse-solver-status (format nil "maybe~%")))
        (ru-to1 (axsmt:parse-reason-unknown "(:reason-unknown \"timeout\")"))
        (ru-to2 (axsmt:parse-reason-unknown "(:reason-unknown timeout)"))
        (ru-inc (axsmt:parse-reason-unknown "(:reason-unknown \"incomplete quantifiers\")"))
        (ru-err (axsmt:parse-reason-unknown "(error \"no reason\")")))
    (assert-ax-equal axv:+true+ (axv:ax-map-get-kw r-sat "ok"))
    (assert-ax-equal (k "sat") (axv:ax-map-get-kw r-sat "status"))
    (assert-ax-equal (k "unsat") (axv:ax-map-get-kw r-unsat "status"))
    (assert-ax-equal (k "unknown") (axv:ax-map-get-kw r-unk "status"))
    (assert-ax-equal axv:+false+ (axv:ax-map-get-kw r-err "ok"))
    (assert-ax-equal (k "operational") (axv:ax-map-get-kw r-err "status"))
    (assert-ax-equal (k "malformed-solver-output") (axv:ax-map-get-kw r-err "reason"))
    (assert-ax-equal axv:+false+ (axv:ax-map-get-kw r-trail "ok"))
    (assert-ax-equal axv:+false+ (axv:ax-map-get-kw r-empty "ok"))
    (assert-ax-equal axv:+false+ (axv:ax-map-get-kw r-bogus "ok"))
    (assert-ax-equal axv:+true+ (axv:ax-map-get-kw ru-to1 "timeout?"))
    (assert-ax-equal axv:+true+ (axv:ax-map-get-kw ru-to2 "timeout?"))
    (assert-ax-equal axv:+true+ (axv:ax-map-get-kw ru-inc "ok"))
    (assert-ax-equal axv:+false+ (axv:ax-map-get-kw ru-inc "timeout?"))
    (assert-ax-equal axv:+false+ (axv:ax-map-get-kw ru-err "ok"))))

(deftest spec0012-smt-model-parser-valid-and-rejections
  (let* ((sym-map (axv:pairs->ax-map
                   (list (cons (s "v_flag") (s "flag"))
                         (cons (s "v_pos") (s "pos"))
                         (cons (s "v_neg") (s "neg"))
                         (cons (s "v_r1") (s "r1"))
                         (cons (s "v_r2") (s "r2"))
                         (cons (s "v_r3") (s "r3"))
                         (cons (s "v_h") (s "h"))
                         (cons (s "v_b") (s "b"))
                         (cons (s "v_i") (s "i")))))
         (model-text "(model
                        (define-fun v_flag () Bool true)
                        (define-fun v_pos () Int 42)
                        (define-fun v_neg () Int (- 17))
                        (define-fun v_r1 () Real (/ 3 4))
                        (define-fun v_r2 () Real (/ (- 5) 2))
                        (define-fun v_r3 () Real ((- 7) / 8))
                        (define-fun v_h () (_ BitVec 8) #x0f)
                        (define-fun v_b () (_ BitVec 4) #b1010)
                        (define-fun v_i () (_ BitVec 8) (_ bv25 8)))")
         (res (axsmt:parse-model model-text sym-map)))
    (assert-ax-equal axv:+true+ (axv:ax-map-get-kw res "ok"))
    (let ((mdl (axv:ax-map-get-kw res "model")))
      (assert-ax-equal axv:+true+ (axv:ax-map-get-str mdl "flag"))
      (assert-ax-equal (i 42) (axv:ax-map-get-str mdl "pos"))
      (assert-ax-equal (i -17) (axv:ax-map-get-str mdl "neg"))
      (assert-ax-equal (v (k "rat") (i 3) (i 4)) (axv:ax-map-get-str mdl "r1"))
      (assert-ax-equal (v (k "rat") (i -5) (i 2)) (axv:ax-map-get-str mdl "r2"))
      (assert-ax-equal (v (k "rat") (i -7) (i 8)) (axv:ax-map-get-str mdl "r3"))
      (assert-ax-equal (v (k "bv") (i 15) (i 8)) (axv:ax-map-get-str mdl "h"))
      (assert-ax-equal (v (k "bv") (i 10) (i 4)) (axv:ax-map-get-str mdl "b"))
      (assert-ax-equal (v (k "bv") (i 25) (i 8)) (axv:ax-map-get-str mdl "i"))))
  ;; Bare list without leading `model` token (Z3 >= 4.8 format)
  (let ((bare (axsmt:parse-model "((define-fun v_x () Int 9))")))
    (assert-ax-equal axv:+true+ (axv:ax-map-get-kw bare "ok"))
    (assert-ax-equal (i 9) (axv:ax-map-get-str (axv:ax-map-get-kw bare "model") "v_x")))
  ;; Reject lambda, as-array, error, trailing token, non-zero-arity define-fun, bad rational
  (dolist (bad '("(model (define-fun f () Int (lambda ((x Int)) x)))"
                 "(model (define-fun a () Int (_ as-array k!0)))"
                 "(model (define-fun a () Int (as-array k!0)))"
                 "(error \"model is not available\")"
                 "(model (define-fun x () Int 1)) extra"
                 "(model (define-fun f ((x Int)) Int x))"
                 "(model (define-fun r () Real (/ 1 0)))"
                 "(model (define-fun x () Int 1) (define-fun x () Int 2))"))
    (let ((r (axsmt:parse-model bad)))
      (assert-ax-equal axv:+false+ (axv:ax-map-get-kw r "ok") bad)
      (assert-ax-equal (k "operational") (axv:ax-map-get-kw r "status") bad)
      (assert-ax-equal (k "malformed-model") (axv:ax-map-get-kw r "reason") bad))))

;;; ------------------------------------------------------------------
;;; 3. S1 Decision Table, Precedence, S6(b) Offline Evidence, S7 Unpinned

(deftest spec0012-smt-s1-decision-table-and-precedence
  (flet ((chk (kind phase outcome exp-v exp-r exp-ec &key reason)
           (let ((res (axsmt:classify-query-outcome kind phase outcome :reason reason)))
             (assert-ax-equal (k exp-v) (axv:ax-map-get-kw res "verdict"))
             (assert-ax-equal (k exp-r) (axv:ax-map-get-kw res "reason"))
             (if exp-ec
                 (assert-ax-equal (i exp-ec) (axv:ax-map-get-kw res "exit-code"))
                 (assert-ax-equal axv:+nil+ (axv:ax-map-get-kw res "exit-code"))))))
    ;; :proof
    (chk :proof :premise :sat "continue" "premise-sat" nil)
    (chk :proof :premise :unsat "deny" "vacuous-premise" 2)
    (chk :proof :premise :unknown "defer" "solver-unknown" 3)
    (chk :proof :premise :solver-timeout "operational" "solver-timeout" 5)
    (chk :proof :premise :process-timeout "operational" "process-timeout" 5)
    (chk :proof :premise :output-cap "operational" "output-cap" 5)
    (chk :proof :premise :malformed "operational" "malformed-solver-output" 5)
    (chk :proof :premise :nondeterministic-solver "operational" "nondeterministic-solver" 5)
    (chk :proof :negated-conclusion :unsat "allow" "proved" 0)
    (chk :proof :negated-conclusion :sat "deny" "counterexample-found" 2)
    (chk :proof :negated-conclusion :sat "operational" "malformed-model" 5 :reason :malformed-model)
    (chk :proof :negated-conclusion :sat "operational" "nondeterministic-solver" 5 :reason :nondeterministic-solver)
    (chk :proof :negated-conclusion :unknown "defer" "solver-unknown" 3)
    (chk :proof :negated-conclusion :solver-timeout "operational" "solver-timeout" 5)
    ;; :witness
    (chk :witness :witness :sat "allow" "witness-sat" 0)
    (chk :witness :witness :sat "operational" "malformed-model" 5 :reason :malformed-model)
    (chk :witness :witness :unsat "deny" "unreachable-witness" 2)
    (chk :witness :witness :unknown "defer" "solver-unknown" 3)
    (chk :witness :witness :error "operational" "solver-error" 5)
    ;; :mutant
    (chk :mutant :premise :sat "continue" "premise-sat" nil)
    (chk :mutant :premise :unsat "deny" "vacuous-premise" 2)
    (chk :mutant :negated-conclusion :sat "allow" "mutant-falsified" 0)
    (chk :mutant :negated-conclusion :unsat "deny" "mutant-survived" 2)
    (chk :mutant :negated-conclusion :unknown "defer" "solver-unknown" 3)
    (chk :mutant :negated-conclusion :process-timeout "operational" "process-timeout" 5))
  ;; Precedence: :deny > :operational > :defer > :allow
  (assert-ax-equal (k "allow") (axsmt:aggregate-verdicts '(:allow :allow)))
  (assert-ax-equal (k "defer") (axsmt:aggregate-verdicts '(:allow :defer)))
  (assert-ax-equal (k "operational") (axsmt:aggregate-verdicts '(:defer :operational :allow)))
  (assert-ax-equal (k "deny") (axsmt:aggregate-verdicts '(:operational :deny :defer :allow))))

(deftest spec0012-smt-evaluate-suite-and-s7-unpinned
  (let* ((d-proof (make-decl "proof" "synth-p1"
                             (m "x" (k "int"))
                             (v (k ">=") (k "x") (i 0))
                             (v (k ">=") (v (k "+") (k "x") (i 1)) (i 1))))
         (d-wit (make-decl "witness" "synth-w1"
                           (m "x" (k "int"))
                           (v (k ">=") (k "x") (i 0))
                           (v (k "=") (k "x") (i 3))))
         (d-mut (make-decl "mutant" "synth-m1"
                           (m "x" (k "int"))
                           (v (k ">=") (k "x") (i 0))
                           (v (k ">") (k "x") (i 5))))
         (suite (make-suite (list d-proof d-wit d-mut) :timeout-ms 5000))
         (blobs (m "spec" (s (digest-repeat #\a)))))
    ;; S7: admission-p with nil z3-version -> :defer :unpinned-solver without calling solve-fn
    (let* ((called nil)
           (rep (axsmt:evaluate-suite suite
                                      :admission-p t
                                      :z3-version nil
                                      :blob-digests blobs
                                      :solve-fn (lambda (q) (declare (ignore q)) (setf called t) (make-fake-solve-map "sat")))))
      (assert-false called)
      (assert-ax-equal (k "defer") (axv:ax-map-get-kw rep "verdict"))
      (assert-ax-equal (k "unpinned-solver") (axv:ax-map-get-kw rep "reason"))
      (assert-ax-equal (i 3) (axv:ax-map-get-kw rep "exit-code"))
      (assert-ax-equal (k "unpinned") (axv:ax-map-get-kw rep "version-state")))
    ;; All passing pinned run -> :allow (exit 0) and deterministic byte-identical digests
    (let ((solve-ok (lambda (q)
                      (let ((exp (axv:kw-full-name (axv:ax-map-get-kw q "expected"))))
                        (make-fake-solve-map exp :raw-status exp :followup-status exp)))))
      (let ((rep1 (axsmt:evaluate-suite suite :solve-fn solve-ok :z3-version "4.13.0" :blob-digests blobs :admission-p t))
            (rep2 (axsmt:evaluate-suite suite :solve-fn solve-ok :z3-version "4.13.0" :blob-digests blobs :admission-p t)))
        (assert-ax-equal (k "allow") (axv:ax-map-get-kw rep1 "verdict"))
        (assert-ax-equal (i 0) (axv:ax-map-get-kw rep1 "exit-code"))
        (assert-ax-equal (k "pinned") (axv:ax-map-get-kw rep1 "version-state"))
        (assert-ax-equal (axv:ax-map-get-kw rep1 "digest") (axv:ax-map-get-kw rep2 "digest"))
        ;; Changing blob digest changes report digest
        (let ((rep3 (axsmt:evaluate-suite suite :solve-fn solve-ok :z3-version "4.13.0"
                                          :blob-digests (m "spec" (s (digest-repeat #\b))) :admission-p t)))
          (assert-not-ax-equal (axv:ax-map-get-kw rep1 "digest") (axv:ax-map-get-kw rep3 "digest")))
        ;; S6(b): feed declaration result directly into verify-proof-evidence
        (let* ((ev (svref (axv:ax-vec-items (axv:ax-map-get-kw rep1 "declarations")) 0))
               (vr-ok (axsmt:verify-proof-evidence d-proof ev :expected-z3-version "4.13.0" :timeout-ms 5000))
               (vr-ver-drift (axsmt:verify-proof-evidence d-proof ev :expected-z3-version "4.12.2" :timeout-ms 5000))
               (vr-unpinned (axsmt:verify-proof-evidence d-proof ev :expected-z3-version nil :timeout-ms 5000))
               (ev-bad-sd (axv:ax-map-assoc-kw ev "script-digests"
                                               (m "premise" (s (digest-repeat #\f))
                                                  "negated-conclusion" (s (digest-repeat #\f)))))
               (vr-sd-drift (axsmt:verify-proof-evidence d-proof ev-bad-sd :expected-z3-version "4.13.0" :timeout-ms 5000)))
          (assert-ax-equal (k "allow") (axv:ax-map-get-kw vr-ok "verdict"))
          (assert-ax-equal (i 0) (axv:ax-map-get-kw vr-ok "exit-code"))
          (assert-ax-equal (k "defer") (axv:ax-map-get-kw vr-ver-drift "verdict"))
          (assert-ax-equal (k "stale-evidence") (axv:ax-map-get-kw vr-ver-drift "reason"))
          (assert-ax-equal (k "defer") (axv:ax-map-get-kw vr-unpinned "verdict"))
          (assert-ax-equal (k "unpinned-solver") (axv:ax-map-get-kw vr-unpinned "reason"))
          (assert-ax-equal (k "defer") (axv:ax-map-get-kw vr-sd-drift "verdict"))
          (assert-ax-equal (k "stale-evidence") (axv:ax-map-get-kw vr-sd-drift "reason"))
          ;; Malformed evidence -> axv:invalid! (exit 4)
          (assert-axiom-error (:invalid :reason "malformed-evidence")
            (axsmt:verify-proof-evidence d-proof (axv:ax-map-assoc-kw ev "declaration-digest" (s "not-a-digest"))
                                         :expected-z3-version "4.13.0" :timeout-ms 5000)))))
    ;; Nondeterministic second-run status mismatch -> :operational (exit 5)
    (let* ((solve-nondet (lambda (q)
                           (if (axv:kw-is (axv:ax-map-get-kw q "phase") nil "premise")
                               (make-fake-solve-map "sat")
                               (make-fake-solve-map "unsat" :raw-status "unsat" :followup-status "sat"))))
           (rep (axsmt:evaluate-suite (make-suite (list d-proof))
                                      :solve-fn solve-nondet :z3-version "4.13.0")))
      (assert-ax-equal (k "operational") (axv:ax-map-get-kw rep "verdict"))
      (assert-ax-equal (i 5) (axv:ax-map-get-kw rep "exit-code"))
      (let ((p2 (svref (axv:ax-vec-items (axv:ax-map-get-kw
                                          (svref (axv:ax-vec-items (axv:ax-map-get-kw rep "declarations")) 0)
                                          "phases"))
                       1)))
        (assert-ax-equal (k "nondeterministic-solver") (axv:ax-map-get-kw p2 "reason"))))
    ;; Unknown with timeout reason -> :operational :solver-timeout (exit 5)
    (let* ((solve-to (lambda (q)
                       (declare (ignore q))
                       (make-fake-solve-map "unknown" :reason-unknown "timeout")))
           (rep (axsmt:evaluate-suite (make-suite (list d-wit))
                                      :solve-fn solve-to :z3-version "4.13.0")))
      (assert-ax-equal (k "operational") (axv:ax-map-get-kw rep "verdict"))
      (assert-ax-equal (i 5) (axv:ax-map-get-kw rep "exit-code")))))

(deftest spec0012-smt-model-decimals-and-div-helpers
  (let* ((sym-map (axv:pairs->ax-map
                   (list (cons (s "v_z") (s "z"))
                         (cons (s "v_w") (s "w"))
                         (cons (s "v_q") (s "q"))
                         (cons (s "v_nz") (s "nz"))
                         (cons (s "v_nh") (s "nh"))
                         (cons (s "v_f1") (s "f1"))
                         (cons (s "v_f2") (s "f2"))
                         (cons (s "v_f3") (s "f3"))
                         (cons (s "v_f4") (s "f4"))
                         (cons (s "v_x") (s "x"))
                         (cons (s "v_y") (s "y")))))
         (model-text "((define-fun v_z () Real 0.0)
                       (define-fun v_w () Real 120.0)
                       (define-fun v_q () Real 1.25)
                       (define-fun v_nz () Real (- 0.0))
                       (define-fun v_nh () Real (- 1.5))
                       (define-fun v_f1 () Real (/ 1.0 2.0))
                       (define-fun v_f2 () Real (/ (- 1.5) 2.0))
                       (define-fun v_f3 () Real (- (/ 1.0 2.0)))
                       (define-fun v_f4 () Real (/ 6 4))
                       (define-fun v_x () Int 7)
                       (define-fun v_y () Int 2)
                       (define-fun /0 ((x!0 Real) (x!1 Real)) Real
                         (ite (and (= x!0 120.0) (= x!1 1.0)) 120.0 0.0))
                       (define-fun div0 ((x!0 Int) (x!1 Int)) Int 3)
                       (define-fun mod0 ((x!0 Int) (x!1 Int)) Int 0))")
         (res (axsmt:parse-model model-text sym-map)))
    (assert-ax-equal axv:+true+ (axv:ax-map-get-kw res "ok"))
    (let ((mdl (axv:ax-map-get-kw res "model")))
      (assert-equal 11 (axv:ax-count mdl))
      (assert-ax-equal (v (k "rat") (i 0) (i 1)) (axv:ax-map-get-str mdl "z"))
      (assert-ax-equal (v (k "rat") (i 120) (i 1)) (axv:ax-map-get-str mdl "w"))
      (assert-ax-equal (v (k "rat") (i 5) (i 4)) (axv:ax-map-get-str mdl "q"))
      (assert-ax-equal (v (k "rat") (i 0) (i 1)) (axv:ax-map-get-str mdl "nz"))
      (assert-ax-equal (v (k "rat") (i -3) (i 2)) (axv:ax-map-get-str mdl "nh"))
      (assert-ax-equal (v (k "rat") (i 1) (i 2)) (axv:ax-map-get-str mdl "f1"))
      (assert-ax-equal (v (k "rat") (i -3) (i 4)) (axv:ax-map-get-str mdl "f2"))
      (assert-ax-equal (v (k "rat") (i -1) (i 2)) (axv:ax-map-get-str mdl "f3"))
      (assert-ax-equal (v (k "rat") (i 3) (i 2)) (axv:ax-map-get-str mdl "f4"))
      (assert-ax-equal (i 7) (axv:ax-map-get-str mdl "x"))
      (assert-ax-equal (i 2) (axv:ax-map-get-str mdl "y"))
      (assert-false (axv:ax-map-contains? mdl (s "/0")))
      (assert-false (axv:ax-map-contains? mdl (s "div0")))
      (assert-false (axv:ax-map-contains? mdl (s "mod0")))))
  ;; Reject malformed decimals, zero denominators, digit-cap overflow, and invalid helpers
  (let ((over-cap (concatenate 'string
                               (make-string 2048 :initial-element #\1)
                               "."
                               (make-string 2049 :initial-element #\2))))
    (dolist (bad (list "(model (define-fun r () Real 1.))"
                       "(model (define-fun r () Real .5))"
                       "(model (define-fun r () Real 1.2.3))"
                       "(model (define-fun r () Real (- 1.)))"
                       "(model (define-fun r () Real (/ 1.0 0.0)))"
                       "(model (define-fun r () Real (/ 1.5 (- 0.0))))"
                       "(model (define-fun r () Real (/ 1. 2.0)))"
                       (format nil "(model (define-fun r () Real ~A))" over-cap)
                       (format nil "(model (define-fun r () Real (- ~A)))" over-cap)
                       (format nil "(model (define-fun r () Real (/ ~A 2.0)))" over-cap)
                       "(model (define-fun f ((x Int)) Int x))"
                       "(model (define-fun /0 ((x!0 Int) (x!1 Int)) Int 0))"
                       "(model (define-fun /0 ((x!0 Real)) Real 0.0))"
                       "(model (define-fun /0 ((x!0 Real) (x!0 Real)) Real 0.0))"
                       "(model (define-fun div0 ((x!0 Real) (x!1 Real)) Real 0.0))"
                       "(model (define-fun mod0 ((x!0 Int) (x!1 Int)) Real 0.0))"
                       "(model (define-fun /0 () Real (lambda ((x Real)) x)))"
                       "(model (define-fun /0 ((x!0 Real) (x!1 Real)) Real 0.0) (define-fun /0 ((x!0 Real) (x!1 Real)) Real 1.0))"
                       "(model (define-fun f () Int (lambda ((x Int)) x)))"
                       "(model (define-fun a () Int (as-array k!0)))"))
      (let ((r (axsmt:parse-model bad)))
        (assert-ax-equal axv:+false+ (axv:ax-map-get-kw r "ok") bad)
        (assert-ax-equal (k "operational") (axv:ax-map-get-kw r "status") bad)
        (assert-ax-equal (k "malformed-model") (axv:ax-map-get-kw r "reason") bad)))))

(deftest spec0012-smt-suite-level-defs
  (let* ((sdefs (v (m "name" (s "base-ok")
                      "params" (v (v (k "z") (k "int")))
                      "return" (k "bool")
                      "body" (v (k ">=") (k "z") (i 0)))
                   (m "name" (s "derived-ok")
                      "params" (v (v (k "z") (k "int")))
                      "return" (k "bool")
                      "body" (v (k "and") (v (k "base-ok") (k "z")) (v (k "<=") (k "z") (i 10))))))
         (sdefs-alt (v (m "name" (s "base-ok")
                          "params" (v (v (k "z") (k "int")))
                          "return" (k "bool")
                          "body" (v (k ">=") (k "z") (i 1)))
                       (m "name" (s "derived-ok")
                          "params" (v (v (k "z") (k "int")))
                          "return" (k "bool")
                          "body" (v (k "and") (v (k "base-ok") (k "z")) (v (k "<=") (k "z") (i 10))))))
         (d-shared (make-decl "proof" "synth-sd-p1"
                              (m "x" (k "int"))
                              (v (k "derived-ok") (k "x"))
                              (v (k "base-ok") (k "x"))))
         (d-wit (make-decl "witness" "synth-sd-w1"
                           (m "x" (k "int"))
                           (v (k "derived-ok") (k "x"))
                           (v (k "=") (k "x") (i 3))))
         (d-shadow (make-decl "proof" "synth-sd-shadow"
                              (m "x" (k "int"))
                              (v (k "extra-ok") (k "x"))
                              (v (k ">=") (k "x") (i 5))
                              :defs (v (m "name" (s "base-ok")
                                          "params" (v (v (k "z") (k "int")))
                                          "return" (k "bool")
                                          "body" (v (k ">=") (k "z") (i 5)))
                                       (m "name" (s "extra-ok")
                                          "params" (v (v (k "z") (k "int")))
                                          "return" (k "bool")
                                          "body" (v (k "derived-ok") (k "z"))))))
         (suite (make-suite (list d-shared d-wit d-shadow) :defs sdefs :timeout-ms 5000))
         (suite-alt (make-suite (list d-shared d-wit d-shadow) :defs sdefs-alt :timeout-ms 5000))
         (norm (axsmt:validate-suite! suite)))
    ;; Suite-level :defs preserved on normalized suite, not duplicated onto declarations
    (assert-true (axv:ax-map-contains-kw? norm "defs"))
    (assert-false (axv:ax-map-contains-kw?
                   (svref (axv:ax-vec-items (axv:ax-map-get-kw norm "declarations")) 0)
                   "defs"))
    ;; Emitted script for d-shadow replaces base-ok in place (exactly 1 define-fun f_base_mok)
    (let ((scr-shadow (axsmt:emit-script d-shadow :negated-conclusion :suite-defs sdefs)))
      (assert-equal 1 (count-substr "(define-fun f_base_mok " scr-shadow))
      (assert-substr "(define-fun f_derived_mok " scr-shadow)
      (assert-substr "(define-fun f_extra_mok " scr-shadow)
      (assert-substr "(>= b_" scr-shadow)
      (assert-false (search " 0)" scr-shadow :test #'char=))
      (assert-substr " 5)" scr-shadow))
    ;; suite-digest sensitivity (including empty declarations suite)
    (assert-not-equal (axsmt:suite-digest suite :z3-version "4.13.3")
                      (axsmt:suite-digest suite-alt :z3-version "4.13.3"))
    (assert-not-equal (axsmt:suite-digest (make-suite nil :defs sdefs) :z3-version "4.13.3")
                      (axsmt:suite-digest (make-suite nil :defs sdefs-alt) :z3-version "4.13.3"))
    ;; evaluate-suite + verify-proof-evidence match with :suite-defs, defer without/with drifted :suite-defs
    (let* ((solve-ok (lambda (q)
                       (let ((exp (axv:kw-full-name (axv:ax-map-get-kw q "expected"))))
                         (make-fake-solve-map exp :raw-status exp :followup-status exp))))
           (rep (axsmt:evaluate-suite suite :solve-fn solve-ok :z3-version "4.13.3" :admission-p t))
           (ev0 (svref (axv:ax-vec-items (axv:ax-map-get-kw rep "declarations")) 0))
           (ev2 (svref (axv:ax-vec-items (axv:ax-map-get-kw rep "declarations")) 2))
           (vr0-ok (axsmt:verify-proof-evidence d-shared ev0 :expected-z3-version "4.13.3" :timeout-ms 5000 :suite-defs sdefs))
           (vr2-ok (axsmt:verify-proof-evidence d-shadow ev2 :expected-z3-version "4.13.3" :timeout-ms 5000 :suite-defs sdefs))
           (vr0-drift (axsmt:verify-proof-evidence d-shared ev0 :expected-z3-version "4.13.3" :timeout-ms 5000 :suite-defs sdefs-alt)))
      (assert-ax-equal (k "allow") (axv:ax-map-get-kw rep "verdict"))
      (assert-ax-equal (k "allow") (axv:ax-map-get-kw vr0-ok "verdict"))
      (assert-ax-equal (k "allow") (axv:ax-map-get-kw vr2-ok "verdict"))
      (assert-ax-equal (k "defer") (axv:ax-map-get-kw vr0-drift "verdict"))
      (assert-ax-equal (k "stale-evidence") (axv:ax-map-get-kw vr0-drift "reason"))
      ;; Invalid suite :defs rejected with :invalid even with empty :declarations
      (assert-axiom-error (:invalid :reason "invalid-def")
        (axsmt:validate-suite! (make-suite nil :defs (i 42))))
      (assert-axiom-error (:invalid :reason "sort-mismatch")
        (axsmt:validate-suite!
         (make-suite nil :defs (m "bad" (m "params" (v (v (k "x") (k "int")))
                                           "return" (k "bool")
                                           "body" (v (k "+") (k "x") (i 1)))))))
      (assert-axiom-error (:invalid :reason "invalid-def")
        (axsmt:validate-suite!
         (make-suite nil :defs (m "and" (m "params" (v (v (k "x") (k "int")))
                                           "return" (k "bool")
                                           "body" axv:+true+)))))
      (assert-axiom-error (:invalid :reason "duplicate-def")
        (axsmt:validate-suite!
         (make-suite nil :defs (v (m "name" (s "f") "params" (v) "return" (k "bool") "body" axv:+true+)
                                  (m "name" (s "f") "params" (v) "return" (k "bool") "body" axv:+false+)))))
      ;; Even when declaration shadows a suite def name, broken suite :defs still fails verify-proof-evidence
      (assert-axiom-error (:invalid :reason "sort-mismatch")
        (axsmt:verify-proof-evidence
         d-shadow ev2
         :expected-z3-version "4.13.3" :timeout-ms 5000
         :suite-defs (v (m "name" (s "base-ok")
                           "params" (v (v (k "z") (k "int")))
                           "return" (k "bool")
                           "body" (v (k "+") (k "z") (i 1)))))))))
