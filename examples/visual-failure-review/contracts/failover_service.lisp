;;; Synthetic Primary/Standby Failover Write-Authority Service demonstrating Spec 0021:
;;; - Total deterministic finite-system completeness contract (defcompleteness)
;;;   with declared :rejections, ordered 5-tuple :effects, model invariants, and :exclusions
;;; - First-class C4 :architecture (defarchitecture + defcomponent) with total unambiguous
;;;   input routing and relative :code pointers into probe.py
;;; - First-class declarative :fault-injection campaign (deffault-campaign + deffault-scenario)
;;;   combining :detect-fault (negative control with post-fault trailing step) and :tolerate-fault
;;;   (resilience/recovery), :require-component-coverage? true, and :required-fault-kinds
;;; - Live SMT formal proof law (defproof-law with :assumptions and :premise-witness? true)
;;; - Single visual-fault-gate wiring subject, model, and faults receipt blobs

(defparameter *failover-system*
  (defcompleteness
    :initial "serving"
    :states #("serving" "down" "waiting")
    :inputs #("write" "heartbeat-loss" "fence" "promote")
    :outputs #("committed" "marked-down" "fenced" "promoted" "rejected")
    :rejections #("rejected")
    :effects #("fence-old-primary" "wal-append" "audit-log" "reply")

    :behavior
    (vec (on-state "serving"
           (performs "write"          "committed"   "serving" #("wal-append" "reply"))
           (performs "heartbeat-loss" "marked-down" "down"    #("audit-log" "reply"))
           (performs "fence"          "rejected"    nil       #())
           (performs "promote"        "rejected"    nil       #()))

         (on-state "down"
           (performs "write"          "rejected"    nil       #())
           (performs "heartbeat-loss" "rejected"    nil       #())
           (performs "fence"          "fenced"      "waiting" #("fence-old-primary" "audit-log" "reply"))
           (performs "promote"        "rejected"    nil       #()))

         (on-state "waiting"
           (performs "write"          "rejected"    nil       #())
           (performs "heartbeat-loss" "rejected"    nil       #())
           (performs "fence"          "rejected"    nil       #())
           (performs "promote"        "promoted"    "serving" #("fence-old-primary" "wal-append" "reply"))))

    :requirements
    (vec (must-run "write-while-serving"
           #(#("write" "committed"))
           :end "serving")
         (must-run "failover-and-promote"
           #(#("heartbeat-loss" "marked-down")
             #("fence" "fenced")
             #("promote" "promoted"))
           :end "serving")
         (must-not-run "write-while-down"
           #(#("heartbeat-loss" "marked-down")
             #("write" "committed")))
         (must-not-run "promote-without-fence"
           #(#("heartbeat-loss" "marked-down")
             #("promote" "promoted"))))

    :invariants
    (vec (rejections-preserve-state
           :assumptions #("Single-writer serialized failover state dispatch"))
         (rejections-have-no-effects
           :assumptions #("Rejected commands abort before fencing, WAL, or audit side effects"))
         (defsystem-invariant "promoted-fences-and-appends-wal"
           :when #(:= :output "promoted")
           :assert #(:and #(:has-effect "fence-old-primary") #(:has-effect "wal-append"))
           :assumptions #("Standby promotion fences the prior primary before opening the new WAL epoch")))

    :exclusions
    (vec (defexclusion "sys-clock-skew" :timing
           "Heartbeat lease timeout clock skew is outside the deterministic finite state table"
           :scope "failover-service"))))

(defparameter *failover-architecture*
  (defarchitecture
    :system (dict :name "Failover Write Authority"
                  :purpose "Single-writer primary/standby failover state machine with fencing and fault verification")
    :container (dict :name "Authority Controller"
                     :technology "Python 3"
                     :purpose "Evaluates write, health, fencing, and promotion transitions deterministically")
    :model "behavior"
    :components
    (vec (defcomponent "write-ingress"
           :name "Write Ingress"
           :purpose "Admits client writes only while serving and appends to the WAL"
           :caller "Write Client"
           :relationship "Submits durable writes"
           :inputs #("write")
           :obligations #("behavior" "faults")
           :depends-on (vec (c4-dep "health-monitor" "Checks primary serving authority"))
           :code (dict :file "examples/visual-failure-review/contracts/probe.py"
                       :symbol "handle_write"
                       :lines "L19-L23"))
         (defcomponent "health-monitor"
           :name "Health & Fence Monitor"
           :purpose "Detects primary heartbeat loss and fences the failed primary before promotion"
           :caller "Cluster Watchdog"
           :relationship "Reports outages and drives fencing"
           :inputs #("heartbeat-loss" "fence")
           :obligations #("behavior" "faults")
           :code (dict :file "examples/visual-failure-review/contracts/probe.py"
                       :symbol "handle_health_and_fence"
                       :lines "L26-L36"))
         (defcomponent "recovery-controller"
           :name "Recovery Controller"
           :purpose "Promotes a fenced standby back to serving authority"
           :caller "Failover Orchestrator"
           :relationship "Triggers standby promotion"
           :inputs #("promote")
           :obligations #("behavior" "faults" "proofs")
           :depends-on (vec (c4-dep "health-monitor" "Verifies old primary is fenced before promotion")
                            (c4-dep "write-ingress" "Reopens durable write ingress after promotion"))
           :code (dict :file "examples/visual-failure-review/contracts/probe.py"
                       :symbol "handle_promote"
                       :lines "L39-L45")))))

(defparameter *failover-faults*
  (deffault-campaign
    :require-component-coverage? +ax-true+
    :required-fault-kinds #(:effect-leak :wrong-reply :partition :crash-recovery)
    :scenarios
    (vec (deffault-scenario "detect-write-effect-leak"
           :fault-kind :effect-leak
           :mode :detect-fault
           :component "write-ingress"
           :inputs #("heartbeat-loss" "write" "fence")
           :inject-at 2
           :expect-fault #("rejected" "down" #("wal-append"))
           :description "Injected write while down leaks a WAL append before rejection; trailing fence step must still match healthy post-fault behavior")
         (deffault-scenario "detect-unpromoted-wrong-reply"
           :fault-kind :wrong-reply
           :mode :detect-fault
           :component "recovery-controller"
           :inputs #("heartbeat-loss" "promote")
           :inject-at 2
           :expect-fault #("promoted" "down" #("reply"))
           :description "Injected unfenced promotion replies promoted instead of rejected")
         (deffault-scenario "tolerate-partition-fence"
           :fault-kind :partition
           :mode :tolerate-fault
           :component "health-monitor"
           :inputs #("heartbeat-loss" "fence" "write")
           :inject-at 2
           :expect-recovery #(#("fenced" "waiting" #("fence-old-primary" "audit-log" "reply"))
                              #("rejected" "waiting" #()))
           :description "Transient partition during fencing still fences old primary cleanly and rejects writes until promotion")
         (deffault-scenario "tolerate-crash-recovery-promote"
           :fault-kind :crash-recovery
           :mode :tolerate-fault
           :component "recovery-controller"
           :inputs #("heartbeat-loss" "fence" "promote" "write")
           :inject-at 3
           :expect-recovery #(#("promoted" "serving" #("fence-old-primary" "wal-append" "reply"))
                              #("committed" "serving" #("wal-append" "reply")))
           :description "Controller restart during promotion completes fenced promotion and resumes healthy writes"))))

(defparameter *epoch-sorts*
  (dict :old-epoch :int :fenced-epoch :int :new-epoch :int))

(defparameter *epoch-premise*
  (vec :and
       (vec :>= :old-epoch 1)
       (vec := :fenced-epoch (vec :+ :old-epoch 1))
       (vec := :new-epoch (vec :+ :fenced-epoch 1))))

(defparameter *epoch-proof-suite*
  (defformal-suite "failover-epoch-laws"
    :timeout-ms 10000
    :declarations
    (vec (defproof-law "promotion-epoch-strictly-exceeds-fenced-primary"
           :sorts *epoch-sorts*
           :premise *epoch-premise*
           :conclusion (vec :and
                            (vec :> :fenced-epoch :old-epoch)
                            (vec :> :new-epoch :fenced-epoch)
                            (vec :> :new-epoch :old-epoch))
           :premise-witness? +ax-true+
           :assumptions #("Fencing increments the durable epoch before standby promotion"
                          "Unbounded mathematical integer epoch counters"))
         (defwitness "promotion-epoch-advance-reachable"
           :sorts *epoch-sorts*
           :premise *epoch-premise*
           :conclusion (vec :>= :new-epoch 3)
           :assumptions #("Initial primary starts at epoch >= 1")))))

(visual-fault-gate "synth-failover-service"
  *failover-system*
  *failover-architecture*
  *failover-faults*
  :formal-suite *epoch-proof-suite*
  :exclusions (vec (defexclusion "harness-network-jitter" :timing
                     "Packet reordering and transport latency distributions are outside the deterministic fault scenarios"
                     :scope "synth-failover-service")
                   (defexclusion "harness-bounded-fault-scenarios" :bounded-depth
                     "Fault-injection verifies declared 2-to-4-step scenarios only; unbounded epoch monotonicity is proved by proofs"
                     :scope "faults")))
