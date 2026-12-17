;;;; Explicit PR publication adapter (axiom.adapters.pr).
;;;; Supports deterministic :fake PR recording and digest-bound governance checks.

(in-package #:axiom.adapters.pr)

(defun ax-str-or-cl (v)
  (cond
    ((stringp v) v)
    ((axv:ax-str-p v) (axv:ax-str-val v))
    (t nil)))

(defun publication-authorized-p (gov-event task-id &optional patch-digest)
  (let ((tid (ax-str-or-cl task-id))
        (pdig (ax-str-or-cl patch-digest)))
    (and (axv:ax-map-p gov-event)
         (axv:kw-is (axv:ax-map-get-kw gov-event "event/kind")
                    "governance" "publication-authorized")
         (let ((ev-tid (ax-str-or-cl (axv:ax-map-get-kw gov-event "task/id")))
               (pol-id (ax-str-or-cl (axv:ax-map-get-kw gov-event "governance/policy-id")))
               (ev-pdig (ax-str-or-cl (axv:ax-map-get-kw gov-event "patch/digest"))))
           (and tid ev-tid (string= tid ev-tid)
                pol-id
                (or (null ev-pdig)
                    (and pdig (string= ev-pdig pdig))))))))

(defun create-pr (req)
  (unless (axv:ax-map-p req)
    (return-from create-pr
      (axv:ax-map-of "pr/ok" axv:+false+ "pr/reason" (axv:kw "invalid"))))
  (let ((kind (axv:ax-map-get-kw req "pr/kind")))
    (if (axv:kw-is kind nil "fake")
        (let ((tid (ax-str-or-cl (axv:ax-map-get-kw req "pr/task-id")))
              (pdig (ax-str-or-cl (axv:ax-map-get-kw req "pr/patch-digest")))
              (bh (ax-str-or-cl (axv:ax-map-get-kw req "pr/base-head"))))
          (if (and (stringp tid) (plusp (length tid))
                   (stringp pdig) (axv:digest-str-p pdig))
              (axv:ax-map-of
               "pr/ok" axv:+true+
               "pr/reference" (axv:make-ax-str (format nil "synth-pr-~A" (subseq pdig 7 15)))
               "pr/published-at" (axv:make-ax-int (axproc:now-epoch-ms))
               "pr/base-head" (axv:make-ax-str (if (and bh (plusp (length bh))) bh "synth-base")))
              (axv:ax-map-of
               "pr/ok" axv:+false+
               "pr/reason" (axv:kw "invalid"))))
        (axv:ax-map-of
         "pr/ok" axv:+false+
         "pr/reason" (axv:kw "unsupported")
         "pr/kind" (or kind axv:+nil+)))))
