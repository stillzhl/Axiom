;;;; Pure Kleene K3 3-valued stratified Horn-clause & trace-invariant engine.
;;;; Supports pattern unification, negative-cycle rejection (stratification),
;;;; open-world missing-observation awareness, vacuous-truth :forall guards,
;;;; bounded fixpoint derivation, and structured proof/counterexample trees.

(in-package #:axiom.logic)

(defconstant +max-derivations+ 50000)

;;; ------------------------------------------------------------------
;;; Kleene K3 3-Valued Truth Algebra (:violated < :unknown < :satisfied)

(defun k3-rank (kw-val)
  (let ((nm (if (axv:ax-kw-p kw-val) (axv:ax-kw-name kw-val) (string-downcase (string kw-val)))))
    (cond
      ((string= nm "violated") -1)
      ((string= nm "unknown") 0)
      ((string= nm "satisfied") 1)
      (t (axv:invalid! "Invalid K3 truth value" nil)))))

(defun k3-min (a b)
  (if (<= (k3-rank a) (k3-rank b)) a b))

(defun k3-and (vals)
  (let ((cur (axv:kw "satisfied")))
    (dolist (v vals cur)
      (setf cur (k3-min cur v))
      (when (= (k3-rank cur) -1) (return cur)))))

(defun k3-or (vals)
  (let ((cur (axv:kw "violated")))
    (dolist (v vals cur)
      (when (> (k3-rank v) (k3-rank cur))
        (setf cur v))
      (when (= (k3-rank cur) 1) (return cur)))))

(defun k3-not (v)
  (case (k3-rank v)
    (1 (axv:kw "violated"))
    (-1 (axv:kw "satisfied"))
    (t (axv:kw "unknown"))))

;;; ------------------------------------------------------------------
;;; Logic Variables, Substitutions & Unification

(defun logic-var-p (x)
  (and (axv:ax-kw-p x)
       (null (axv:ax-kw-ns x))
       (axv:str-starts-with-p (axv:ax-kw-name x) "?")))

(defun wildcard-var-p (x)
  (and (logic-var-p x) (string= (axv:ax-kw-name x) "?_")))

(defun walk (x subst)
  (if (and (logic-var-p x) (not (wildcard-var-p x)))
      (let ((pair (assoc (axv:ax-kw-name x) subst :test #'string=)))
        (if pair (walk (cdr pair) subst) x))
      x))

(defun apply-subst (x subst)
  (let ((wx (walk x subst)))
    (cond
      ((axv:ax-vec-p wx)
       (axv:seq->ax-vec
        (loop for item across (axv:ax-vec-items wx)
              collect (apply-subst item subst))))
      ((axv:ax-set-p wx)
       (axv:seq->ax-set
        (loop for item across (axv:ax-set-items wx)
              collect (apply-subst item subst))))
      ((axv:ax-map-p wx)
       (axv:pairs->ax-map
        (loop for (k . v) across (axv:ax-map-entries wx)
              collect (cons (apply-subst k subst) (apply-subst v subst)))))
      (t wx))))

(defun ground-p (x)
  (cond
    ((logic-var-p x) nil)
    ((axv:ax-vec-p x) (every #'ground-p (coerce (axv:ax-vec-items x) 'list)))
    ((axv:ax-set-p x) (every #'ground-p (coerce (axv:ax-set-items x) 'list)))
    ((axv:ax-map-p x)
     (loop for (k . v) across (axv:ax-map-entries x)
           always (and (ground-p k) (ground-p v))))
    (t t)))

(defun occurs-p (var-name x subst)
  (let ((wx (walk x subst)))
    (cond
      ((logic-var-p wx) (string= var-name (axv:ax-kw-name wx)))
      ((axv:ax-vec-p wx) (loop for item across (axv:ax-vec-items wx)
                               thereis (occurs-p var-name item subst)))
      ((axv:ax-map-p wx) (loop for (k . v) across (axv:ax-map-entries wx)
                               thereis (or (occurs-p var-name k subst)
                                           (occurs-p var-name v subst))))
      (t nil))))

(defun unify (p1 p2 subst)
  (let ((u (walk p1 subst))
        (v (walk p2 subst)))
    (cond
      ((axv:ax-equal u v) (values subst t))
      ((or (wildcard-var-p u) (wildcard-var-p v)) (values subst t))
      ((logic-var-p u)
       (if (occurs-p (axv:ax-kw-name u) v subst)
           (values nil nil)
           (values (acons (axv:ax-kw-name u) v subst) t)))
      ((logic-var-p v)
       (if (occurs-p (axv:ax-kw-name v) u subst)
           (values nil nil)
           (values (acons (axv:ax-kw-name v) u subst) t)))
      ((and (axv:ax-vec-p u) (axv:ax-vec-p v))
       (let ((iu (axv:ax-vec-items u))
             (iv (axv:ax-vec-items v)))
         (if (/= (length iu) (length iv))
             (values nil nil)
             (let ((cur subst))
               (loop for a across iu
                     for b across iv
                     do (multiple-value-bind (next ok) (unify a b cur)
                          (unless ok (return-from unify (values nil nil)))
                          (setf cur next)))
               (values cur t)))))
      ((and (axv:ax-map-p u) (axv:ax-map-p v))
       (let ((cur subst))
         (loop for (k . val-u) across (axv:ax-map-entries u)
               for val-v = (axv:ax-map-get v k nil)
               do (unless val-v (return-from unify (values nil nil)))
                  (multiple-value-bind (next ok) (unify val-u val-v cur)
                    (unless ok (return-from unify (values nil nil)))
                    (setf cur next)))
         (values cur t)))
      (t (values nil nil)))))

;;; ------------------------------------------------------------------
;;; Predicates & Stratification Analysis

(defparameter +builtin-ops+
  '("=" "not=" "<" "<=" ">" ">=" "in" "prefix?" "and" "or" "not" "forall"))

(defun atom-pred-key (atom)
  (cond
    ((and (axv:ax-vec-p atom) (plusp (length (axv:ax-vec-items atom))))
     (let ((hd (svref (axv:ax-vec-items atom) 0)))
       (when (axv:ax-kw-p hd)
         (axv:kw-full-name hd))))
    ((axv:ax-kw-p atom) (axv:kw-full-name atom))
    (t nil)))

(defun collect-body-deps (expr negated)
  (let ((pk (atom-pred-key expr)))
    (when pk
      (cond
        ((string= pk "not")
         (let ((items (axv:ax-vec-items expr)))
           (unless (= (length items) 2)
             (axv:invalid! ":not expects 1 goal argument" nil))
           (collect-body-deps (svref items 1) (not negated))))
        ((or (string= pk "and") (string= pk "or"))
         (loop for i from 1 below (length (axv:ax-vec-items expr))
               append (collect-body-deps (svref (axv:ax-vec-items expr) i) negated)))
        ((string= pk "forall")
         (let ((items (axv:ax-vec-items expr)))
           (unless (= (length items) 3)
             (axv:invalid! ":forall expects [var domain] body" nil))
           (let* ((bind (svref items 1))
                  (dom (when (and (axv:ax-vec-p bind) (= (length (axv:ax-vec-items bind)) 2))
                         (svref (axv:ax-vec-items bind) 1)))
                  (dom-deps (when dom (collect-body-deps dom t))))
             (append dom-deps (collect-body-deps (svref items 2) negated)))))
        ((member pk +builtin-ops+ :test #'string=) nil)
        (t (list (cons pk (if negated :neg :pos))))))))

(defun validate-stratified! (rules)
  ;; Validates rule shapes and rejects any cycle containing a negative edge.
  (let ((edges (make-hash-table :test #'equal))
        (preds nil))
    (dolist (rule rules)
      (unless (axv:ax-map-p rule)
        (axv:invalid! "Rule must be a map" nil))
      (let* ((head (axv:ax-map-get-kw rule "head"))
             (body (axv:ax-map-get-kw rule "body"))
             (hpred (atom-pred-key head)))
        (unless (and hpred (not (member hpred +builtin-ops+ :test #'string=)))
          (axv:invalid! "Rule head must be a non-builtin predicate tuple/keyword" nil))
        (unless (axv:ax-vec-p body)
          (axv:invalid! "Rule body must be a vector" nil))
        (pushnew hpred preds :test #'string=)
        (loop for clause across (axv:ax-vec-items body)
              do (dolist (dep (collect-body-deps clause nil))
                   (pushnew (car dep) preds :test #'string=)
                   (push dep (gethash hpred edges))))))
    ;; Compute transitive reachability with sign tracking (:pos or :neg)
    (let ((reach (make-hash-table :test #'equal))) ; (p . q) -> :pos | :neg
      (dolist (p preds)
        (dolist (dep (gethash p edges))
          (let* ((k (cons p (car dep)))
                 (cur (gethash k reach)))
            (when (or (null cur) (eq (cdr dep) :neg))
              (setf (gethash k reach) (cdr dep))))))
      (dolist (mid preds)
        (dolist (p preds)
          (let ((pm (gethash (cons p mid) reach)))
            (when pm
              (dolist (q preds)
                (let ((mq (gethash (cons mid q) reach)))
                  (when mq
                    (let* ((sign (if (or (eq pm :neg) (eq mq :neg)) :neg :pos))
                           (k (cons p q))
                           (cur (gethash k reach)))
                      (when (or (null cur) (and (eq sign :neg) (eq cur :pos)))
                        (setf (gethash k reach) sign))))))))))
      (dolist (p preds)
        (when (eq (gethash (cons p p) reach) :neg)
          (axv:invalid! "Unstratified negation cycle in logic rules"
                        (axv:ax-map-of "reason" (axv:kw "unstratified-negation")
                                       "predicate" (axv:kw p)))))
      ;; Assign stratum numbers
      (let ((strata (make-hash-table :test #'equal)))
        (dolist (p preds) (setf (gethash p strata) 0))
        (dotimes (_ (max 1 (length preds)))
          (dolist (p preds)
            (dolist (dep (gethash p edges))
              (let ((sp (gethash p strata 0))
                    (sd (gethash (car dep) strata 0))
                    (bump (if (eq (cdr dep) :neg) 1 0)))
                (when (< sp (+ sd bump))
                  (setf (gethash p strata) (+ sd bump)))))))
        strata))))

;;; ------------------------------------------------------------------
;;; Stratified Least-Fixpoint Knowledge Base & Proof Trees

(defstruct kb
  (rules nil :type list)
  (strata (make-hash-table :test #'equal))
  ;; ground-facts: list of fact-entry (:fact ax-val :truth ax-kw :rule ax-kw :children vec :missing vec)
  (facts-by-pred (make-hash-table :test #'equal))
  (present-obs (make-hash-table :test #'equal))
  (missing-obs (make-hash-table :test #'equal))
  (tainted-preds (make-hash-table :test #'equal))
  (required-obs (make-hash-table :test #'equal)))

(defstruct fact-entry
  (atom nil)
  (truth nil)
  (rule nil)
  (children #() :type simple-vector)
  (missing #() :type simple-vector))

(declaim (ftype (function (t t t) list) match-goal-solutions)
         (ftype (function (t t t) (values t t)) evaluate-goal))

(defun make-proof-node (goal truth rule-kw &optional children missing)
  (axv:ax-map-of
   "proof/goal" goal
   "proof/truth" truth
   "proof/rule" rule-kw
   "proof/children" (axv:seq->ax-vec (or children nil))
   "proof/missing-observations" (axv:seq->ax-vec (or missing nil))))

(defun add-kb-fact! (kb entry)
  (let* ((atom (fact-entry-atom entry))
         (pk (atom-pred-key atom)))
    (when pk
      (let* ((existing (gethash pk (kb-facts-by-pred kb)))
             (prev (find atom existing :key #'fact-entry-atom :test #'axv:ax-equal)))
        (cond
          ((null prev)
           (setf (gethash pk (kb-facts-by-pred kb)) (append existing (list entry)))
           t)
          ((> (k3-rank (fact-entry-truth entry)) (k3-rank (fact-entry-truth prev)))
           (setf (fact-entry-truth prev) (fact-entry-truth entry)
                 (fact-entry-rule prev) (fact-entry-rule entry)
                 (fact-entry-children prev) (fact-entry-children entry)
                 (fact-entry-missing prev) (fact-entry-missing entry))
           t)
          (t nil))))))

(defun build-kb (base-facts rules &key required-obs present-obs incomplete-obs)
  (let* ((strata (validate-stratified! rules))
         (kb (make-kb :rules rules :strata strata)))
    (dolist (r required-obs)
      (setf (gethash r (kb-required-obs kb)) t))
    (dolist (p present-obs)
      (setf (gethash p (kb-present-obs kb)) t))
    (dolist (m incomplete-obs)
      (setf (gethash m (kb-missing-obs kb)) t))
    ;; Any required-obs not marked present in complete observations is missing
    (maphash (lambda (r _)
               (declare (ignore _))
               (unless (gethash r (kb-present-obs kb))
                 (setf (gethash r (kb-missing-obs kb)) t)))
             (kb-required-obs kb))
    ;; Propagate missing-obs taint from rule body predicates to rule heads
    (maphash (lambda (m _) (declare (ignore _)) (setf (gethash m (kb-tainted-preds kb)) (list m)))
             (kb-missing-obs kb))
    (loop for changed = nil
          do (dolist (r rules)
               (let* ((hp (atom-pred-key (axv:ax-map-get-kw r "head")))
                      (body (axv:ax-map-get-kw r "body")))
                 (loop for cl across (axv:ax-vec-items body)
                       do (dolist (dep (collect-body-deps cl nil))
                            (let ((miss-list (gethash (car dep) (kb-tainted-preds kb))))
                              (when miss-list
                                (dolist (m miss-list)
                                  (unless (member m (gethash hp (kb-tainted-preds kb)) :test #'string=)
                                    (push m (gethash hp (kb-tainted-preds kb)))
                                    (setf changed t)))))))))
          while changed)
    (dolist (f base-facts)
      (let ((pk (atom-pred-key f)))
        (when pk
          (add-kb-fact! kb (make-fact-entry :atom f
                                            :truth (axv:kw "satisfied")
                                            :rule (axv:kw "fact"))))))
    kb))

(defun pred-missing-causes (kb pk)
  (or (gethash pk (kb-tainted-preds kb))
      (when (gethash pk (kb-missing-obs kb)) (list pk))))

(defun pred-missing-p (kb pk)
  (not (null (pred-missing-causes kb pk))))

(defun any-missing-obs-list (kb)
  (let ((acc nil))
    (maphash (lambda (k _) (declare (ignore _)) (push (axv:kw k) acc)) (kb-missing-obs kb))
    (sort acc #'axc:utf16< :key #'axv:kw-full-name)))

(defun eval-builtin-goal (op args subst)
  (let ((resolved (mapcar (lambda (a) (apply-subst a subst)) args)))
    (when (some (lambda (x) (not (ground-p x))) resolved)
      (return-from eval-builtin-goal (values (axv:kw "unknown") nil)))
    (let ((ok
            (cond
              ((string= op "=")
               (and (= (length resolved) 2) (axv:ax-equal (first resolved) (second resolved))))
              ((string= op "not=")
               (and (= (length resolved) 2) (not (axv:ax-equal (first resolved) (second resolved)))))
              ((member op '("<" "<=" ">" ">=") :test #'string=)
               (and (= (length resolved) 2)
                    (axv:ax-int-p (first resolved))
                    (axv:ax-int-p (second resolved))
                    (let ((a (axv:ax-int-val (first resolved)))
                          (b (axv:ax-int-val (second resolved))))
                      (cond ((string= op "<") (< a b))
                            ((string= op "<=") (<= a b))
                            ((string= op ">") (> a b))
                            (t (>= a b))))))
              ((string= op "in")
               (and (= (length resolved) 2)
                    (let ((elem (first resolved)) (coll (second resolved)))
                      (cond
                        ((axv:ax-set-p coll) (axv:ax-set-contains? coll elem))
                        ((axv:ax-vec-p coll)
                         (loop for it across (axv:ax-vec-items coll) thereis (axv:ax-equal it elem)))
                        (t nil)))))
              ((string= op "prefix?")
               (and (= (length resolved) 2)
                    (axv:ax-str-p (first resolved))
                    (axv:ax-str-p (second resolved))
                    (axv:str-starts-with-p (axv:ax-str-val (first resolved))
                                           (axv:ax-str-val (second resolved)))))
              (t (axv:invalid! (format nil "Unsupported logic builtin: ~A" op) nil)))))
      (values (axv:kw (if ok "satisfied" "violated")) (when ok (list subst))))))

(defun eval-forall-goal (kb expr subst)
  (let* ((items (axv:ax-vec-items expr))
         (bind (svref items 1))
         (body (svref items 2)))
    (unless (and (axv:ax-vec-p bind) (= (length (axv:ax-vec-items bind)) 2))
      (axv:invalid! ":forall expects [?var domain-pattern]" nil))
    (let* ((bvar (svref (axv:ax-vec-items bind) 0))
           (dom-raw (svref (axv:ax-vec-items bind) 1))
           (dom-goal (cond
                       ((axv:ax-kw-p dom-raw) (axv:ax-vec-of dom-raw bvar))
                       ((axv:ax-vec-p dom-raw) (apply-subst dom-raw subst))
                       (t (axv:invalid! ":forall domain must be keyword or pattern" nil))))
           (dom-matches (match-goal-solutions kb dom-goal subst))
           (missing-all (any-missing-obs-list kb)))
      (cond
        ((null dom-matches)
         (let ((dom-pk (atom-pred-key dom-goal)))
           (if (or missing-all (and dom-pk (pred-missing-p kb dom-pk)))
               (values (axv:kw "unknown")
                       (make-proof-node expr (axv:kw "unknown") (axv:kw "missing-domain-observations")
                                        nil (or missing-all (list (axv:kw (or dom-pk "domain")))))
                       nil)
               (values (axv:kw "satisfied")
                       (make-proof-node expr (axv:kw "satisfied") (axv:kw "forall-empty-complete"))
                       (list subst)))))
        (t
         (let ((truths nil)
               (children nil)
               (child-missing nil))
           (dolist (m dom-matches)
             (let ((s1 (first m)))
               (multiple-value-bind (bt bproof) (evaluate-goal kb body s1)
                 (push bt truths)
                 (push bproof children)
                 (let ((pm (axv:ax-map-get-kw bproof "proof/missing-observations")))
                   (when (axv:ax-vec-p pm)
                     (loop for it across (axv:ax-vec-items pm)
                           do (pushnew it child-missing :test #'axv:ax-equal)))))))
           (setf truths (nreverse truths)
                 children (nreverse children)
                 child-missing (nreverse child-missing))
           (let ((res-truth (k3-and truths)))
             (values res-truth
                     (make-proof-node expr res-truth (axv:kw "forall") children child-missing)
                     (when (= (k3-rank res-truth) 1) (list subst))))))))))

(defun match-goal-solutions (kb goal subst)
  ;; Returns list of (new-subst truth proof-node) where truth is :satisfied or :unknown
  (let* ((g (apply-subst goal subst))
         (pk (atom-pred-key g)))
    (unless pk
      (return-from match-goal-solutions nil))
    (cond
      ((member pk '("=" "not=" "<" "<=" ">" ">=" "in" "prefix?") :test #'string=)
       (let ((args (loop for i from 1 below (length (axv:ax-vec-items g))
                         collect (svref (axv:ax-vec-items g) i))))
         (multiple-value-bind (tr sols) (eval-builtin-goal pk args subst)
           (cond
             ((= (k3-rank tr) 1)
              (mapcar (lambda (s)
                        (list s tr (make-proof-node g tr (axv:kw "builtin"))))
                      sols))
             ((= (k3-rank tr) 0)
              (list (list subst tr (make-proof-node g tr (axv:kw "builtin")))))
             (t nil)))))
      ((string= pk "and")
       (let ((items (axv:ax-vec-items g))
             (cur-sols (list (list subst (axv:kw "satisfied") nil))))
         (loop for i from 1 below (length items)
               for subgoal = (svref items i)
               do (let ((next-sols nil))
                    (dolist (sol cur-sols)
                      (destructuring-bind (s1 tr1 ch1) sol
                        (dolist (m (match-goal-solutions kb subgoal s1))
                          (destructuring-bind (s2 tr2 ch2) m
                            (push (list s2 (k3-min tr1 tr2) (append ch1 (list ch2))) next-sols)))))
                    (setf cur-sols (nreverse next-sols))
                    (unless cur-sols (return))))
         (mapcar (lambda (sol)
                   (destructuring-bind (s tr ch) sol
                     (list s tr (make-proof-node g tr (axv:kw "and") ch))))
                 cur-sols)))
      ((string= pk "or")
       (let ((items (axv:ax-vec-items g))
             (all-sols nil))
         (loop for i from 1 below (length items)
               do (dolist (m (match-goal-solutions kb (svref items i) subst))
                    (push (list (first m) (second m)
                                (make-proof-node g (second m) (axv:kw "or") (list (third m))))
                          all-sols)))
         (nreverse all-sols)))
      ((string= pk "not")
       (let ((sub (svref (axv:ax-vec-items g) 1)))
         (multiple-value-bind (tr pr) (evaluate-goal kb sub subst)
           (let ((inv (k3-not tr)))
             (when (>= (k3-rank inv) 0)
               (let ((miss (axv:ax-map-get-kw pr "proof/missing-observations")))
                 (list (list subst inv
                             (make-proof-node g inv (axv:kw "not")
                                              (list pr)
                                              (when (axv:ax-vec-p miss)
                                                (coerce (axv:ax-vec-items miss) 'list)))))))))))
      ((string= pk "forall")
       (multiple-value-bind (tr pr sols) (eval-forall-goal kb g subst)
         (when (>= (k3-rank tr) 0)
           (if sols
               (mapcar (lambda (s) (list s tr pr)) sols)
               (list (list subst tr pr))))))
      (t
       (let ((entries (gethash pk (kb-facts-by-pred kb)))
             (matches nil))
         (dolist (ent entries)
           (multiple-value-bind (ns ok) (unify g (fact-entry-atom ent) subst)
             (when ok
               (push (list ns (fact-entry-truth ent)
                           (make-proof-node (fact-entry-atom ent)
                                            (fact-entry-truth ent)
                                            (fact-entry-rule ent)
                                            (coerce (fact-entry-children ent) 'list)
                                            (coerce (fact-entry-missing ent) 'list)))
                     matches))))
         (if (and (null matches) (pred-missing-p kb pk))
             (list (list subst (axv:kw "unknown")
                         (make-proof-node g (axv:kw "unknown")
                                          (axv:kw "missing-observation")
                                          nil (list (axv:kw pk)))))
             (nreverse matches)))))))

(defun evaluate-goal (kb goal subst)
  (let* ((g (apply-subst goal subst))
         (pk (atom-pred-key g)))
    (cond
      ((string= pk "not")
       (let ((sub (svref (axv:ax-vec-items g) 1)))
         (multiple-value-bind (tr pr) (evaluate-goal kb sub subst)
           (let* ((inv (k3-not tr))
                  (miss (axv:ax-map-get-kw pr "proof/missing-observations")))
             (values inv (make-proof-node g inv (axv:kw "not") (list pr)
                                          (when (axv:ax-vec-p miss)
                                            (coerce (axv:ax-vec-items miss) 'list))))))))
      ((string= pk "and")
       (let ((items (axv:ax-vec-items g))
             (truths nil) (children nil) (missing nil))
         (loop for i from 1 below (length items)
               do (multiple-value-bind (tr pr) (evaluate-goal kb (svref items i) subst)
                    (push tr truths)
                    (push pr children)
                    (let ((pm (axv:ax-map-get-kw pr "proof/missing-observations")))
                      (when (axv:ax-vec-p pm)
                        (loop for m across (axv:ax-vec-items pm)
                              do (pushnew m missing :test #'axv:ax-equal))))))
         (let ((res (k3-and (nreverse truths))))
           (values res (make-proof-node g res (axv:kw "and")
                                        (nreverse children) (nreverse missing))))))
      ((string= pk "or")
       (let ((items (axv:ax-vec-items g))
             (truths nil) (children nil) (missing nil))
         (loop for i from 1 below (length items)
               do (multiple-value-bind (tr pr) (evaluate-goal kb (svref items i) subst)
                    (push tr truths)
                    (push pr children)
                    (let ((pm (axv:ax-map-get-kw pr "proof/missing-observations")))
                      (when (axv:ax-vec-p pm)
                        (loop for m across (axv:ax-vec-items pm)
                              do (pushnew m missing :test #'axv:ax-equal))))))
         (let ((res (k3-or (nreverse truths))))
           (values res (make-proof-node g res (axv:kw "or")
                                        (nreverse children) (nreverse missing))))))
      ((string= pk "forall")
       (multiple-value-bind (tr pr _) (eval-forall-goal kb g subst)
         (declare (ignore _))
         (values tr pr)))
      (t
       (let ((sols (match-goal-solutions kb g subst)))
         (if sols
             (let ((best (first sols)))
               (dolist (m (cdr sols))
                 (when (> (k3-rank (second m)) (k3-rank (second best)))
                   (setf best m)))
               (values (second best) (third best)))
             (if (and pk (pred-missing-p kb pk))
                 (values (axv:kw "unknown")
                         (make-proof-node g (axv:kw "unknown")
                                          (axv:kw "missing-observation")
                                          nil (list (axv:kw pk))))
                 (values (axv:kw "violated")
                         (make-proof-node g (axv:kw "violated")
                                          (axv:kw "unproved") nil nil)))))))))

(defun rule-body-matches (kb body subst)
  (let ((cur-sols (list (list subst (axv:kw "satisfied") nil nil))))
    (loop for clause across (axv:ax-vec-items body)
          do (let ((next-sols nil))
               (dolist (sol cur-sols)
                 (destructuring-bind (s1 tr1 ch1 miss1) sol
                   (dolist (m (match-goal-solutions kb clause s1))
                     (destructuring-bind (s2 tr2 ch2) m
                       (let ((cmiss (copy-list miss1)))
                         (let ((pm (axv:ax-map-get-kw ch2 "proof/missing-observations")))
                           (when (axv:ax-vec-p pm)
                             (loop for it across (axv:ax-vec-items pm)
                                   do (pushnew it cmiss :test #'axv:ax-equal))))
                         (push (list s2 (k3-min tr1 tr2)
                                     (append ch1 (list ch2))
                                     cmiss)
                               next-sols))))))
               (setf cur-sols (nreverse next-sols))
               (unless cur-sols (return))))
    cur-sols))

(defun solve-rules (base-facts rules &key required-obs present-obs incomplete-obs)
  (let* ((kb (build-kb base-facts rules
                       :required-obs required-obs
                       :present-obs present-obs
                       :incomplete-obs incomplete-obs))
         (max-stratum 0)
         (derivations 0))
    (maphash (lambda (_ s) (declare (ignore _))
               (when (> s max-stratum) (setf max-stratum s)))
             (kb-strata kb))
    (loop for stratum from 0 to max-stratum
          for stratum-rules = (remove-if-not
                               (lambda (r)
                                 (= stratum (gethash (atom-pred-key (axv:ax-map-get-kw r "head"))
                                                     (kb-strata kb) 0)))
                               rules)
          do (loop
               (let ((changed nil))
                 (dolist (r stratum-rules)
                   (let* ((rid (axv:ax-map-get-kw r "id"))
                          (head (axv:ax-map-get-kw r "head"))
                          (body (axv:ax-map-get-kw r "body")))
                     (dolist (sol (rule-body-matches kb body nil))
                       (destructuring-bind (s tr ch miss) sol
                         (let ((ground-head (apply-subst head s)))
                           (cond
                             ((ground-p ground-head)
                              (when (add-kb-fact! kb
                                                  (make-fact-entry
                                                   :atom ground-head
                                                   :truth tr
                                                   :rule rid
                                                   :children (coerce ch 'simple-vector)
                                                   :missing (coerce miss 'simple-vector)))
                                (incf derivations)
                                (when (> derivations +max-derivations+)
                                  (axv:invalid! "Logic fixpoint derivation bound exceeded" nil))
                                (setf changed t)))
                             ((= (k3-rank tr) 1)
                              (axv:invalid! "Rule derivation produced non-ground head"
                                            (axv:ax-map-of "rule" rid)))))))))
                 (unless changed (return)))))
    kb))

(defun evaluate-invariant (kb inv)
  (let* ((id (axv:ax-map-get-kw inv "id"))
         (expr (axv:ax-map-get-kw inv "expr"))
         (sev (or (axv:ax-map-get-kw inv "severity") (axv:kw "deny")))
         (extra-req (axv:ax-map-get-kw inv "required-observations"))
         (missing-extra nil))
    (when (or (axv:ax-set-p extra-req) (axv:ax-vec-p extra-req))
      (let ((items (if (axv:ax-set-p extra-req)
                       (axv:ax-set-items extra-req)
                       (axv:ax-vec-items extra-req))))
        (loop for r across items
              for rn = (if (axv:ax-kw-p r) (axv:kw-full-name r) (axv:ax-str-val r))
              when (not (gethash rn (kb-present-obs kb)))
                do (push (axv:kw rn) missing-extra))))
    (if missing-extra
        (axv:ax-map-of
         "invariant/id" id
         "invariant/severity" sev
         "invariant/truth" (axv:kw "unknown")
         "invariant/proof" (make-proof-node expr (axv:kw "unknown")
                                            (axv:kw "missing-observation")
                                            nil (nreverse missing-extra)))
        (multiple-value-bind (tr proof) (evaluate-goal kb expr nil)
          (axv:ax-map-of
           "invariant/id" id
           "invariant/severity" sev
           "invariant/truth" tr
           "invariant/proof" proof)))))

(defun query-goal (kb goal)
  (let* ((g (if (axv:ax-vec-p goal) goal
                (if (axv:ax-kw-p goal) (axv:ax-vec-of goal)
                    (axv:invalid! "Query goal must be predicate vector or keyword" nil))))
         (sols (match-goal-solutions kb g nil)))
    (if sols
        (let ((bindings (axv:seq->ax-vec
                         (mapcar (lambda (m)
                                   (axv:ax-map-of
                                    "goal" (apply-subst g (first m))
                                    "truth" (second m)
                                    "proof" (third m)))
                                 sols)))
              (best-tr (reduce (lambda (a b) (if (>= (k3-rank a) (k3-rank b)) a b))
                               (mapcar #'second sols)
                               :initial-value (axv:kw "unknown"))))
          (axv:ax-map-of
           "query/goal" g
           "query/truth" best-tr
           "query/matches" bindings))
        (multiple-value-bind (tr proof) (evaluate-goal kb g nil)
          (axv:ax-map-of
           "query/goal" g
           "query/truth" tr
           "query/matches" (axv:ax-vec-of
                            (axv:ax-map-of "goal" g "truth" tr "proof" proof)))))))
