;;; Synthetic durable work-queue gate demonstrating Spec 0020 completeness:
;;; - Total deterministic finite-system contract with declared :rejections & ordered :effects
;;; - Exhaustively proved model invariants with :assumptions and :premise-witness
;;; - SMT formal proof law (defproof-law) with :assumptions & live Z3 premise witness
;;; - Distinct bounded observation (:relation-table) via declarative :blob-bindings
;;; - Explicit system-level and harness-level :exclusions pinned in contract/digest

(defparameter *queue-gate*
  (defcompleteness
    :initial "empty"
    :states #("empty" "queued" "draining")
    :inputs #("enqueue" "dequeue" "drain" "reset")
    :outputs #("enqueued" "dequeued" "draining" "reset-ok" "rejected")
    :rejections #("rejected")
    :effects #("wal-append" "dispatch" "reply")

    :behavior
    (vec (on-state "empty"
           (performs "enqueue" "enqueued" "queued" #("wal-append" "reply"))
           (performs "dequeue" "rejected" nil)
           (performs "drain"   "draining" "draining" #("reply"))
           (performs "reset"   "rejected" nil))

         (on-state "queued"
           (performs "enqueue" "rejected" nil)
           (performs "dequeue" "dequeued" "empty" #("wal-append" "dispatch" "reply"))
           (performs "drain"   "draining" "draining" #("wal-append" "reply"))
           (performs "reset"   "reset-ok" "empty" #("wal-append" "reply")))

         (on-state "draining"
           (performs "enqueue" "rejected" nil)
           (performs "dequeue" "rejected" nil)
           (performs "drain"   "rejected" nil)
           (performs "reset"   "reset-ok" "empty" #("wal-append" "reply"))))

    :requirements
    (vec (must-run "enqueue-then-dequeue"
           #(#("enqueue" "enqueued") #("dequeue" "dequeued"))
           :end "empty")
         (must-run "drain-blocks-enqueue-until-reset"
           #(#("drain" "draining") #("enqueue" "rejected") #("reset" "reset-ok"))
           :end "empty")
         (must-not-run "dequeue-empty-succeeds"
           #(#("dequeue" "dequeued")))
         (must-not-run "enqueue-while-draining"
           #(#("drain" "draining") #("enqueue" "enqueued"))))

    :invariants
    (vec (rejections-preserve-state
           :assumptions #("Single-writer serialized transition dispatch"))
         (rejections-have-no-effects
           :assumptions #("Rejected requests abort before WAL or dispatch side effects"))
         (defsystem-invariant "dequeued-writes-wal-and-dispatches"
           :when #(:= :output "dequeued")
           :assert #(:and #(:has-effect "wal-append") #(:has-effect "dispatch"))
           :assumptions #("Durability barrier precedes work dispatch")))

    :exclusions
    (vec (defexclusion "sys-timing" :timing
           "Wall-clock drain timeout SLA is not modeled in the finite transition table"
           :scope "queue-gate"))))

(defparameter *queue-step-sorts*
  (dict :cap :int :depth :int :next :int))

(defparameter *queue-step-premise*
  (vec :and
       (vec :> :cap 0)
       (vec :>= :depth 0)
       (vec :<= :depth :cap)
       (vec :or
            (vec :and (vec :< :depth :cap) (vec := :next (vec :+ :depth 1)))
            (vec :and (vec :> :depth 0)    (vec := :next (vec :- :depth 1)))
            (vec := :next :depth))))

(defparameter *queue-laws*
  (defformal-suite "queue-depth-laws"
    :timeout-ms 10000
    :declarations
    (vec (defproof-law "depth-stays-within-capacity"
           :sorts *queue-step-sorts*
           :premise *queue-step-premise*
           :conclusion (vec :and (vec :>= :next 0) (vec :<= :next :cap))
           :assumptions #("Atomic single-item enqueue and dequeue steps"
                          "Unbounded mathematical integer arithmetic"))
         (defwitness "enqueue-can-advance-depth"
           :sorts *queue-step-sorts*
           :premise *queue-step-premise*
           :conclusion (vec :> :next :depth)
           :assumptions #("Atomic single-item enqueue and dequeue steps"
                          "Unbounded mathematical integer arithmetic")))))

(defparameter *depth-samples*
  (defrelation "queue-depth-samples"
    :domains (dict :op #("enqueue" "dequeue")
                   :cap #(2)
                   :depth #(0 1 2))
    :observations (dict :next :int)
    :invariants
    (vec (dict :id "sample-enqueue-step"
               :assert (vec :implies (vec := :op "enqueue")
                            (vec :or (vec :and (vec :< :depth :cap)
                                               (vec := :next (vec :+ :depth 1)))
                                     (vec :and (vec := :depth :cap)
                                               (vec := :next :depth)))))
         (dict :id "sample-dequeue-step"
               :assert (vec :implies (vec := :op "dequeue")
                            (vec :or (vec :and (vec :> :depth 0)
                                               (vec := :next (vec :- :depth 1)))
                                     (vec :and (vec := :depth 0)
                                               (vec := :next :depth))))))))

(defharness "synth-queue-completeness"
  :specs (vec (defspec "queue-gate" "r1" :accepted))
  :tasks (vec (deftask "verify-queue-gate"
                :spec "queue-gate"
                :scope (set-of "src/")
                :obligations (set-of "queue-model" "queue-laws" "depth-samples")))
  :obligations
  (vec (defobligation "queue-model" :finite-system
         :system *queue-gate*
         :observation-kind :queue/model)
       (defobligation "queue-laws" :formal-proof
         :suite *queue-laws*)
       (defobligation "depth-samples" :relation-table
         :relation *depth-samples*
         :observation-kind :queue/samples))
  :exclusions
  (vec (defexclusion "harness-concurrency" :concurrency
         "Multi-producer lock contention is outside sequential queue-gate verification"
         :scope "synth-queue-completeness")
       (defexclusion "harness-bounded-samples" :bounded-depth
         "Relation-table observations sample cap=2 only; unbounded bounds rely on queue-laws SMT proof"
         :scope "depth-samples"))
  :events (vec)
  :blob-bindings
  (vec (dict :blob "model"
             :mode :json-row
             :event-id "ev-model"
             :observation-kind :queue/model)
       (dict :blob "samples"
             :mode :json-tuple-rows
             :event-id "ev-samples"
             :observation-kind :queue/samples
             :fields #(:op :cap :depth :next))))
