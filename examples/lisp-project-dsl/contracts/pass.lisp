;;; Finite single-ride transit pass contract with reviewed history controls.
(defun spend-ride () (responds "tap" "admitted" "spent"))
(defun load-ride () (responds "reload" "loaded" "valid"))

(defparameter *single-ride-pass*
  (defsystem
    :initial "valid"
    :states #("valid" "spent")
    :inputs #("tap" "reload")
    :outputs #("admitted" "loaded" "rejected")

    :behavior
    (vec (on-state "valid" (spend-ride) (rejects "reload"))
         (on-state "spent" (rejects "tap") (load-ride)))

    :requirements
    (vec (must-run "ride-again-after-reload"
           #(#("tap" "admitted") #("reload" "loaded") #("tap" "admitted"))
           :end "spent")
         (must-not-run "two-rides-on-one-fare"
           #(#("tap" "admitted") #("tap" "admitted"))))))

(history-gate "synth-transit" *single-ride-pass*
  (dict :reviewer "synthetic-fare-reviewer"
        :through 2
        :controls (vec (dict :id "retry-credit"
                             :inputs #("tap" "tap" "tap" "tap")
                             :expect #("admitted" "spent")))))
