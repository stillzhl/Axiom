;;; Review the contract first. Each operation is one atomic update.
;;; :active is the count before the update, :next is the count after it.
(defparameter *project-id* "synth-pool")
(defparameter *sample-limit* 2)  ; Only the observed runs use this limit.

(defun within-limit (slot-count)
  (vec :and (vec :>= slot-count 0) (vec :<= slot-count :limit)))

(defparameter *assume*
  (vec :and (vec :> :limit 0) (within-limit :active)))
(defparameter *must-always*
  (within-limit :next))
(defparameter *must-be-possible*
  (vec :not (vec := :next :active)))

;;; Operations that cannot run leave the count unchanged.
(defun reserve (op slots)
  (if (and (integerp slots) (> slots 0))
      (dict :op op
            :when (vec :<= (vec :+ :active slots) :limit)
            :then (vec :+ :active slots)
            :otherwise :active)
      (dsl-error "reserve expects a positive number of slots")))

(defun release (op slots)
  (if (and (integerp slots) (> slots 0))
      (dict :op op
            :when (vec :>= :active slots)
            :then (vec :- :active slots)
            :otherwise :active)
      (dsl-error "release expects a positive number of slots")))

(defparameter *operations*
  (list (reserve "start" 1)
        (release "finish" 1)))

;;; Harness machinery. Both checks below use the same transition.
(defun transition (operation)
  (unless (ax-truthy? (ax-map? operation))
    (dsl-error "Expected :op and either :step or :when, :then, :otherwise"))
  (let ((n (ax-int-val (ax-count operation))))
    (cond
      ((and (= n 4)
            (ax-truthy? (ax-contains? operation :op))
            (ax-truthy? (ax-contains? operation :when))
            (ax-truthy? (ax-contains? operation :then))
            (ax-truthy? (ax-contains? operation :otherwise)))
       (let ((enabled (ax-get operation :when)))
         (dict :op (ax-get operation :op)
               :step (vec :or
                          (vec :and enabled (vec := :next (ax-get operation :then)))
                          (vec :and (vec :not enabled) (vec := :next (ax-get operation :otherwise)))))))
      ((and (= n 2)
            (ax-truthy? (ax-contains? operation :op))
            (ax-truthy? (ax-contains? operation :step)))
       operation)
      (t
       (dsl-error "Expected :op and either :step or :when, :then, :otherwise")))))

(defun laws (operation)
  (let ((op (ax-get operation :op))
        (sorts (dict :limit :int :active :int :next :int))
        (premise (vec :and *assume* (ax-get operation :step))))
    (list (defproof (ax-str op "-bounds")
            :sorts sorts :premise premise :conclusion *must-always*)
          (defwitness (ax-str op "-can-change")
            :sorts sorts :premise premise :conclusion *must-be-possible*))))

;;; Implementation checks. The same transition constrains each observed row.
(defun matches-model (operation)
  (let ((op (ax-get operation :op)))
    (dict :id op
          :assert (vec :implies (vec := :op op) (ax-get operation :step)))))

(defun pool (project sample-limit steps)
  (if (and (integerp sample-limit) (> sample-limit 0))
      (defharness project
        :specs (vec (defspec "pool" "r1" :accepted))
        :tasks (vec (deftask "check-pool"
                      :spec "pool"
                      :scope (set-of "src/")
                      :obligations (set-of "model" "implementation")))
        :obligations
        (vec (defobligation "model" :formal-proof
               :suite (defformal-suite "pool-laws"
                        :declarations (apply #'vec (loop for step in steps append (laws step)))))
             (defobligation "implementation" :relation-table
               :observation-kind :pool/steps
               :relation (defrelation "pool-steps"
                           :domains (dict :op (apply #'vec (mapcar (lambda (step) (ax-get step :op)) steps))
                                          :limit (vec sample-limit)
                                          :active (apply #'vec (loop for i from 0 to sample-limit collect i)))
                           :observations (dict :next :int)
                           :invariants (apply #'vec (mapcar #'matches-model steps)))))
        :events (vec)
        :blob-bindings
        (vec (dict :blob "observations"
                   :mode :json-tuple-rows
                   :event-id "run"
                   :observation-kind :pool/steps
                   :fields #(:op :limit :active :next))))
      (dsl-error "Expected a positive sample limit")))

(pool *project-id* *sample-limit* (mapcar #'transition *operations*))
