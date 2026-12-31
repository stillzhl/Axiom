;;; One request produces a reply and a successor state. Rejections and
;;; successful writes preserve the current state. Only the owner may write.
(defun accepts-write (request)
  (responds request "written"))

;;; Reuse the same handover sequence for a required and a forbidden outcome.
(defun after-handover (old-reply)
  (vec #("crash"    "stopped")
       #("reboot"   "reopened")
       #("promote"  "promoted")
       (vec "oldWrite" old-reply)
       #("newWrite" "written")))

(defparameter *service*
  (defsystem
    :initial "serving"
    :states #("serving" "down" "waiting" "transferred")
    :inputs #("crash" "reboot" "promote" "oldWrite" "newWrite")
    :outputs #("stopped" "reopened" "promoted" "written" "rejected")

    :requirements
    (vec (must-run "healthy-write" #(#("oldWrite" "written")) :end "serving")
         (must-run "failover" (after-handover "rejected") :end "transferred")
         (must-not-run "stale-write" (after-handover "written")))

    :behavior
    (vec (on-state "serving"
           (responds "crash" "stopped" "down")
           (rejects "reboot")
           (rejects "promote")
           (accepts-write "oldWrite")
           (rejects "newWrite"))

         (on-state "down"
           (rejects "crash")
           (responds "reboot" "reopened" "waiting")
           (rejects "promote")
           (rejects "oldWrite")
           (rejects "newWrite"))

         (on-state "waiting"
           (rejects "crash")
           (rejects "reboot")
           (responds "promote" "promoted" "transferred")
           (rejects "oldWrite")
           (rejects "newWrite"))

         (on-state "transferred"
           (rejects "crash")
           (rejects "reboot")
           (rejects "promote")
           (rejects "oldWrite")
           (accepts-write "newWrite")))))

(system-gate "synth-service" *service*)
