;;;; Human review of validated AXL and the decision from the same evaluation.
;;;; The formatter never solves a query or decides whether to admit a task.
(in-package #:axiom.review)

(defun field (object key)
  (let ((value (axv:ax-map-get-kw object key)))
    (unless (axv:ax-nil-p value) value)))

(defun items (value)
  (when (axv:ax-vec-p value)
    (coerce (axv:ax-vec-items value) 'list)))

(defun label (value)
  (cond ((axv:ax-str-p value) (axv:ax-str-val value))
        ((axv:ax-kw-p value) (axv:kw-full-name value))
        (value (axc:edn-str value))
        (t "unavailable")))

(defun code (text &key literal)
  ;; A label or counterexample must never close the span or start a new line.
  (with-output-to-string (out)
    (write-char #\` out)
    (loop for c across text for n = (char-code c) for i from 0
          do (if (or (< n 32) (<= 127 n 159) (= n 96) (= n 124)
                     (and literal (or (find c "<>&\\")
                                      (and (= n 32) (or (zerop i) (= i (1- (length text)))))))
                     (<= #x200b n #x200f) (<= #x2028 n #x202e)
                     (<= #x2060 n #x206f) (= n #xfeff))
                 (format out "\\u~4,'0X" n)
                 (write-char c out)))
    (write-char #\` out)))

(defun system-text (value)
  ;; Keep literal backslashes distinct from encoded control characters.
  (code (label value) :literal t))

(defun diagnostic-markdown (error-data)
  (format nil "# Review unavailable~%~%~A · ~A~%"
          (code (label (field error-data "error"))) (code (label (field error-data "message")))))

(defun pairs (map)
  (when (axv:ax-map-p map)
    (sort (coerce (axv:ax-map-entries map) 'list)
          #'axc:utf16< :key (lambda (pair) (label (car pair))))))

(defun assignments (map)
  (let ((entries (pairs map)))
    (if entries
        (code (axv:str-join ", " (loop for (key . value) in entries
                                        collect (format nil "~A = ~A" (label key) (axc:edn-str value)))))
        (code "(no variables)"))))

(defun form-p (form op nargs)
  (and (axv:ax-vec-p form) (= (axv:ax-count form) (1+ nargs))
       (axv:kw-is (aref (axv:ax-vec-items form) 0) nil op)))

(defun arg (form index)
  (aref (axv:ax-vec-items form) index))

(defun conditional-parts (form)
  ;; Only shorten (g AND a) OR ((NOT g) AND b) when g is identical.
  (cond ((form-p form "ite" 3) (rest (items form)))
        ((form-p form "or" 2)
         (let ((yes (arg form 1)) (no (arg form 2)))
           (when (and (form-p yes "and" 2) (form-p no "and" 2)
                      (form-p (arg no 1) "not" 1)
                      (axv:ax-equal (arg yes 1) (arg (arg no 1) 1)))
             (list (arg yes 1) (arg yes 2) (arg no 2)))))))

(defun group-in-logic-p (child parent)
  (let ((op (first (items child))))
    (or (conditional-parts child)
        (axv:kw-is op nil "implies")
        (axv:kw-is op nil (if (equal parent "and") "or" "and")))))

(defun expression (form &optional nested)
  "Use readable notation only for recognized shapes. Retain all other AXL."
  (let* ((parts (items form))
         (op (when (axv:ax-kw-p (first parts)) (label (first parts))))
         (branches (conditional-parts form))
         (infix (and op (cdr (assoc op '(("=" . "=") ("not=" . "≠") ("<=" . "≤")
                                         (">=" . "≥") ("<" . "<") (">" . ">")
                                         ("+" . "+") ("-" . "−") ("*" . "×")
                                         ("implies" . "⇒")) :test #'string=)))))
    (flet ((group (s) (if nested (format nil "(~A)" s) s)))
      (cond
        ((axv:ax-kw-p form) (label form))
        (branches
         (group (format nil "if ~A then ~A else ~A"
                        (expression (first branches) (conditional-parts (first branches)))
                        (expression (second branches) (conditional-parts (second branches)))
                        (expression (third branches) (conditional-parts (third branches))))))
        ((and infix (= 3 (length parts)))
         (group (format nil "~A ~A ~A" (expression (second parts) t)
                        infix (expression (third parts) t))))
        ((and (form-p form "not" 1) (form-p (second parts) "=" 2))
         (group (format nil "~A ≠ ~A" (expression (arg (second parts) 1) t)
                        (expression (arg (second parts) 2) t))))
        ((form-p form "not" 1) (format nil "not (~A)" (expression (second parts))))
        ((and (member op '("and" "or") :test #'equal) (rest parts))
         (group (axv:str-join (format nil " ~A " op)
                              (loop for x in (rest parts)
                                    collect (expression x (group-in-logic-p x op))))))
        (t (axc:edn-str form))))))

(defun show-premise (out decl)
  (let* ((sorts (field decl "sorts"))
         (vars (pairs sorts))
         (premise (field decl "premise"))
         (assumptions (items (field decl "assumptions")))
         (step (and (form-p premise "and" 2)
                    (conditional-parts (arg premise 2)))))
    (when vars
      (if (every (lambda (p) (axv:kw-is (cdr p) nil "int")) vars)
          (format out "- **Integer variables** ~A~%"
                  (code (axv:str-join ", " (mapcar (lambda (p) (label (car p))) vars))))
          (format out "- **Variable types** ~A~%" (assignments sorts))))
    (when (field decl "defs")
      (format out "- **Definitions** ~A~%" (code (axc:edn-str (field decl "defs")))))
    (when assumptions
      (format out "- **Assumptions** ~A~%"
              (axv:str-join "; " (mapcar #'system-text assumptions))))
    (if step
        (format out "- **Assume** ~A~%- **Update** ~A~%"
                (code (expression (arg premise 1))) (code (expression (arg premise 2))))
        (format out "- **Assume** ~A~%" (code (expression premise))))))

(defun show-result (out kind result live)
  (let ((reason (when result (field result "reason")))
        (model (when result (field result "model")))
        (premise-witness (when result (field result "premise-witness"))))
    (cond
      ((not result) (format out "- **Unchecked.** No result is available for this claim.~%"))
      ((not live)
       (format out "- **Recorded evidence** ~A. No live solver run.~%" (code (label reason))))
      ((and (axv:kw-is kind nil "proof") (axv:kw-is reason nil "proved")
            (axv:kw-is (field result "verdict") nil "allow"))
       (format out "- **Proved.** Z3 found a valid case (`sat`) and ruled out every violation under these assumptions (`unsat`).~%"))
      ((axv:kw-is reason nil "counterexample-found")
       (format out "- **Disproved.** A permitted case breaks the guarantee.~%"))
      ((axv:kw-is reason nil "witness-sat")
       (unless (axv:ax-map-p model) (format out "- **Example found.**~%")))
      ((axv:kw-is reason nil "unreachable-witness")
       (format out "- **Unreachable.** No permitted case meets this condition.~%"))
      ((axv:kw-is reason nil "vacuous-premise")
       (format out "- **Rejected.** The assumptions have no solution.~%"))
      ((axv:kw-is reason nil "mutant-falsified")
       (format out "- **Control passed.** Z3 found a violation of the deliberately false claim.~%"))
      ((axv:kw-is reason nil "mutant-survived")
       (format out "- **Control failed.** The deliberately false claim survived.~%"))
      ((axv:kw-is reason nil "unpinned-solver")
       (format out "- **Unchecked.** Pin a Z3 version to run this gate.~%"))
      (t (format out "- **Unresolved** ~A~%" (code (label reason)))))
    (when (and result (axv:ax-map-p premise-witness))
      (format out "- **Premise witness** ~A~%" (assignments premise-witness)))
    (when (and live (axv:ax-map-p model))
      (format out "- **~A** ~A~%"
              (if (axv:kw-is kind nil "witness") "One possible case" "Counterexample")
              (assignments model)))))

(defun show-phases (out report)
  (let ((results (items (field report "declarations"))))
    (when (some (lambda (r) (items (field r "phases"))) results)
      (format out "~%<details>~%<summary>Inspect solver checks and script digests</summary>~%~%")
      (format out "| Claim | Check | Result | Script digest |~%| --- | --- | --- | --- |~%")
      (dolist (result results)
        (dolist (phase (items (field result "phases")))
          (format out "| ~A | ~A | ~A | ~A |~%"
                  (code (label (field result "id"))) (code (label (field phase "phase")))
                  (code (label (field phase "status"))) (code (label (field phase "script-digest"))))))
      (format out "~%</details>~%"))))

(defun show-declarations (out suite report)
  (let* ((decls (if (field suite "declaration") (list (field suite "declaration"))
                    (items (field suite "declarations"))))
         (results (items (field report "declarations")))
         (live (axv:kw-is (field report "mode") nil "formal-proof"))
         (previous nil))
    (when (field suite "defs")
      (format out "Shared definitions ~A~%~%" (code (axc:edn-str (field suite "defs")))))
    (loop for decl in decls
          for id = (field decl "id")
          for kind = (field decl "kind")
          for result = (pop results)
          for together = (and previous (axv:kw-is kind nil "witness")
                              (axv:kw-is (field previous "kind") nil "proof")
                              (every (lambda (key) (axv:ax-equal (field previous key) (field decl key)))
                                     '("sorts" "defs" "premise" "assumptions")))
          do (when (and result (not (axv:ax-equal id (field result "id"))))
               (axv:operational! "Declaration and result IDs differ" nil))
             (unless together
               (format out "~%### ~A~%~%" (code (label id)))
               (show-premise out decl))
             (format out "- **~A** ~A~A~%"
                     (cond ((axv:kw-is kind nil "proof") "Must always hold")
                           ((axv:kw-is kind nil "witness") "Must be possible")
                           (t "Negative control"))
                     (code (expression (field decl "conclusion")))
                     (if together (format nil " (~A)" (code (label id))) ""))
             (show-result out kind result live)
             (setf previous decl))
    (when live (show-phases out report))))

(defun show-table (out relation report)
  (let ((found (field report "counterexample")))
    (format out "**~A of ~A rows received.** ~A~%~%"
            (label (field report "observed")) (label (field report "expected"))
            (cond (found "At least one observed result violates a rule.")
                  ((axv:kw-is (field report "result") nil "allow")
                   "All declared cases match the rules.")
                  (t "Coverage is incomplete.")))
    (when found
      (format out "**Failed rule** ~A~%~%**Observed row** ~A~%~%"
              (code (label (field found "rule"))) (assignments (field found "witness"))))
    (format out "Required inputs~%~%")
    (loop for (key . values) in (pairs (field relation "domains"))
          do (format out "- ~A~%" (code (format nil "~A ∈ {~A}" (label key)
                                                (axv:str-join ", " (mapcar #'axc:edn-str (items values)))))))
    (format out "~%Rules applied to the observed rows~%~%")
    (dolist (rule (items (field relation "invariants")))
      (format out "- ~A requires ~A~%" (code (label (field rule "id")))
              (code (expression (field rule "assert")))))
    (format out "~%This check covers only the declared cases and relies on the supplied observations.~%")))

;; Mermaid interprets directives, HTML and its own escape syntax. Only short
;; identifier-like labels enter a diagram. Map everything else to a numbered
;; alias, including spaces so that a user label cannot impersonate an alias.
(defun diagram-label (value aliases)
  (let ((s (label value)))
    (if (and (<= 1 (length s) 24)
             (every (lambda (c) (and (< (char-code c) 128)
                                     (or (alphanumericp c) (find c "_-")))) s)
             (alphanumericp (char s 0)))
        s
        (or (gethash s aliases)
            (setf (gethash s aliases) (format nil "Label ~D" (1+ (hash-table-count aliases))))))))

(defun show-state-diagram (out system aliases)
  (let* ((states (items (field system "states")))
         (rows (items (field system "transitions")))
         (edges (remove-if (lambda (row) (axv:ax-equal (arg row 0) (arg row 3))) rows)))
    (cond
      ((or (> (length states) 12) (> (length edges) 20))
       (format out "State diagram omitted above 12 states or 20 state changes. See the table below.~%~%"))
      (t
       (format out "Edges show state changes, labeled by input / reply. The table includes unchanged states.~%~%")
       (format out "```mermaid~%flowchart LR~%")
       (loop for state in states for i from 0
             do (format out "    S~D[\"~A\"]~%" i (diagram-label state aliases)))
       (flet ((node (state) (position state states :test #'axv:ax-equal)))
         (format out "    Start([\"Initial\"]) --> S~D~%" (node (field system "initial")))
         (dolist (row edges)
           (format out "    S~D -->|\"~A / ~A\"| S~D~%"
                   (node (arg row 0)) (diagram-label (arg row 1) aliases)
                   (diagram-label (arg row 2) aliases) (node (arg row 3)))))
       (format out "```~%~%")))))

(defun show-simulation (out steps aliases comparison target)
  ;; Each message comes from a step returned by the checker. Never synthesize
  ;; missing steps, even when the contract prescribes a unique continuation.
  (format out "```mermaid~%sequenceDiagram~%    participant A as Caller~%    participant B as Candidate~%")
  (format out "    Note over B: Start in ~A~%" (diagram-label (arg (first steps) 0) aliases))
  (loop for row in steps for i from 1
        do (format out "    A->>B: ~D. ~A~%    B-->>A: Reply ~A~%    Note over B: Now in ~A~%"
                   i (diagram-label (arg row 1) aliases) (diagram-label (arg row 2) aliases)
                   (diagram-label (arg row 3) aliases)))
  (when target
    (format out "    Note over A,B: ~A ~A~%" comparison (diagram-label target aliases)))
  (format out "```~%~%"))

(defun format-effects (effs)
  (let ((els (items effs)))
    (if els
        (format nil "[~A]" (axv:str-join ", " (mapcar #'system-text els)))
        "`[]`")))

(defun format-row-witness (row-map)
  (let* ((base (format nil "state ~A, input ~A, reply ~A, next ~A"
                       (system-text (field row-map "state"))
                       (system-text (field row-map "input"))
                       (system-text (field row-map "output"))
                       (system-text (field row-map "next"))))
         (effs (field row-map "effects")))
    (if effs
        (format nil "~A, effects ~A" base (format-effects effs))
        base)))

(defun show-exclusions (out exclusions &key (heading "### Exclusions"))
  (when exclusions
    (format out "~A~%~%" heading)
    (format out "| ID | Category | Scope | Reason |~%| --- | --- | --- | --- |~%")
    (dolist (ex exclusions)
      (let ((scope (field ex "scope")))
        (format out "| ~A | ~A | ~A | ~A |~%"
                (system-text (field ex "id"))
                (system-text (field ex "category"))
                (if scope (system-text scope) "—")
                (system-text (field ex "reason")))))
    (terpri out)))

(defun show-system-invariants (out invs)
  (when invs
    (format out "### Model invariants~%~%")
    (dolist (inv invs)
      (let ((id (field inv "id"))
            (status (field inv "status"))
            (checked (field inv "checked-transitions"))
            (total (field inv "total-transitions"))
            (matched (field inv "matched-transitions"))
            (when-expr (field inv "when"))
            (assert-expr (field inv "assert"))
            (assumptions (items (field inv "assumptions")))
            (witness (field inv "premise-witness"))
            (cand-status (field inv "candidate-status"))
            (cand-cex (field inv "candidate-counterexample")))
        (format out "#### ~A · ~A · checked ~A of ~A transitions (~A matched)~%~%"
                (system-text id)
                (string-upcase (label status))
                (label checked) (label total) (label matched))
        (format out "- **When** ~A~%" (system-text when-expr))
        (format out "- **Assert** ~A~%" (system-text assert-expr))
        (when assumptions
          (format out "- **Assumptions** ~A~%"
                  (axv:str-join "; " (mapcar #'system-text assumptions))))
        (when (axv:ax-map-p witness)
          (format out "- **Premise witness** ~A~%" (format-row-witness witness)))
        (when cand-status
          (format out "- **Candidate status** ~A~A~%"
                  (system-text cand-status)
                  (if (axv:ax-map-p cand-cex)
                      (format nil " · counterexample ~A" (format-row-witness cand-cex))
                      "")))
        (terpri out)))))

(defun show-trace-result (out claim result aliases index)
  (let* ((forbidden (axv:kw-is (field claim "kind") nil "forbidden"))
         (reason (field result "reason"))
         (trace (items (field claim "trace")))
         (steps (items (field result "steps")))
         (n (length steps))
         (end (field claim "end"))
         (wrong-reply (axv:kw-is reason nil "output-mismatch"))
         (wrong-end (axv:kw-is reason nil "end-mismatch"))
         (target (cond (wrong-reply (arg (nth (1- n) trace) 1))
                       (wrong-end end))))
    (format out "#### ~A · ~A · ~A~%~%"
            (system-text (field claim "id")) (if forbidden "Forbidden" "Required")
            (string-upcase (label (field result "result"))))
    (when end (format out "The specified final state is ~A. " (system-text end)))
    (cond
      ((axv:kw-is reason nil "trace-matched")
       (format out "The candidate followed the ~A sequence." (if forbidden "forbidden" "required")))
      (wrong-reply
       (format out "Step ~D rules out this ~A sequence. The candidate replied ~A instead of ~A."
               n (if forbidden "forbidden" "required")
               (system-text (arg (car (last steps)) 2)) (system-text target))
       (when (< n (length trace))
         (format out " The simulation stopped here. Later steps remain unchecked in this trace.")))
      (wrong-end
       (format out "The replies match, but the candidate ended in ~A." (system-text (field result "end"))))
      ((axv:kw-is reason nil "missing-transition")
       (format out "Step ~D has no candidate rule for ~A in ~A."
               (1+ n) (system-text (arg (nth n trace) 0)) (system-text (field result "end"))))
      (t (format out "No candidate path was checked.")))
    (format out "~%~%")
    (when steps
      (if (and (<= index 8) (<= n 12))
          (show-simulation out steps aliases
                           (if wrong-reply "Trace specifies reply" "Trace specifies final state")
                           target)
          (format out "Diagram omitted beyond eight simulations or twelve executed steps. See the table below.~%~%")))
    (format out "| Step | Input | ~A reply | Candidate reply | Next state |~%| --- | --- | --- | --- | --- |~%"
            (if forbidden "Forbidden sequence" "Required"))
    (loop for pair in trace for i from 1 for row = (pop steps)
          do (format out "| ~D | ~A | ~A | ~A | ~A |~%"
                     i (system-text (arg pair 0)) (system-text (arg pair 1))
                     (if row (system-text (arg row 2)) "Unchecked")
                     (if row (system-text (arg row 3)) "—")))
    (terpri out)))

(defun show-disagreement (out report)
  (let ((reason (field report "reason")) (problem (field report "counterexample")))
    (cond
      ((axv:kw-is reason nil "transition-mismatch")
       (let* ((expected (field problem "expected"))
              (actual (field problem "actual"))
              (with-effects-p (and (= (axv:ax-count expected) 3)
                                   (= (axv:ax-count actual) 3))))
         (if with-effects-p
             (progn
               (format out "**First disagreement** · In ~A, input ~A should return ~A, leave the system in ~A, and emit effects ~A. "
                       (system-text (field problem "state")) (system-text (field problem "input"))
                       (system-text (arg expected 0)) (system-text (arg expected 1))
                       (format-effects (arg expected 2)))
               (format out "The candidate returns ~A, ends in ~A, and emits effects ~A.~%~%"
                       (system-text (arg actual 0)) (system-text (arg actual 1))
                       (format-effects (arg actual 2))))
             (progn
               (format out "**First disagreement** · In ~A, input ~A should return ~A and leave the system in ~A. "
                       (system-text (field problem "state")) (system-text (field problem "input"))
                       (system-text (arg expected 0)) (system-text (arg expected 1)))
               (format out "The candidate returns ~A and ends in ~A.~%~%"
                       (system-text (arg actual 0)) (system-text (arg actual 1)))))))
      ((axv:kw-is reason nil "initial-mismatch")
       (format out "**First disagreement** · The initial states differ.~%~%"))
      ((axv:kw-is reason nil "requirement-violated")
       (format out "**First disagreement** · See simulation ~A.~%~%" (system-text (field problem "id")))))))

(defun show-aliases (out aliases)
  (when (plusp (hash-table-count aliases))
    (format out "#### Diagram labels~%~%")
    (dolist (name (sort (loop for k being the hash-keys of aliases collect k) #'axc:utf16<))
      (format out "- ~A means ~A~%" (gethash name aliases) (code name :literal t)))
    (terpri out)))

(defun show-system (out system report)
  (let* ((aliases (make-hash-table :test #'equal))
         (missing (items (field report "missing")))
         (initial (field report "initial"))
         (binding (field report "binding"))
         (bound-p (axv:kw-is binding nil "bound"))
         (reason (field report "reason"))
         (contract (field report "contract-digest"))
         (subject (field report "subject-digest"))
         (stale-bound-p (and bound-p (null initial)
                             (or (axv:kw-is reason nil "stale-contract")
                                 (axv:kw-is reason nil "stale-subject")
                                 (axv:kw-is reason nil "missing-subject"))))
         (has-rejections-p (axv:ax-map-contains-kw? system "rejections"))
         (rejections (items (field system "rejections")))
         (has-effects-p (axv:ax-map-contains-kw? system "effects"))
         (effects (items (field system "effects")))
         (invariants (items (field report "invariants")))
         (exclusions (items (or (field system "exclusions") (field report "exclusions"))))
         (claims (items (field system "requirements")))
         (results (items (field report "requirements"))))
    (if stale-bound-p
        (format out "**0 of ~A current transitions checked.** Required start ~A. No current bound model observation was used.~%~%"
                (label (field report "expected"))
                (system-text (field system "initial")))
        (format out "**~A of ~A transitions supplied.** Required start ~A. Candidate start ~A.~%~%"
                (label (field report "observed")) (label (field report "expected"))
                (system-text (field system "initial")) (if initial (system-text initial) "unavailable")))
    (when has-rejections-p
      (if rejections
          (format out "Declared rejections ~A.~%~%"
                  (axv:str-join ", " (mapcar #'system-text rejections)))
          (format out "Declared rejections: none (explicit `:no-rejections` exclusion).~%~%")))
    (when has-effects-p
      (if effects
          (format out "Declared effects ~A.~%~%"
                  (axv:str-join ", " (mapcar #'system-text effects)))
          (format out "Declared effects: none.~%~%")))
    (show-disagreement out report)
    (when missing
      (format out "~D missing state/input pair~:P. First missing input ~A in ~A.~%~%"
              (length missing) (system-text (arg (first missing) 1)) (system-text (arg (first missing) 0))))
    (when initial
      (format out "Known reachable candidate states ~A.~%~%"
              (axv:str-join ", " (mapcar #'system-text (items (field report "reachable"))))))
    (format out "### Required transitions~%~%")
    (show-state-diagram out system aliases)
    (format out "<details>~%<summary>All required transitions</summary>~%~%")
    (if has-effects-p
        (progn
          (format out "| State | Input | Reply | Next state | Effects |~%| --- | --- | --- | --- | --- |~%")
          (dolist (row (items (field system "transitions")))
            (let ((effs (items (arg row 4))))
              (format out "| ~A | ~A | ~A | ~A | ~A |~%"
                      (system-text (arg row 0))
                      (system-text (arg row 1))
                      (system-text (arg row 2))
                      (system-text (arg row 3))
                      (if effs
                          (axv:str-join ", " (mapcar #'system-text effs))
                          "—")))))
        (progn
          (format out "| State | Input | Reply | Next state |~%| --- | --- | --- | --- |~%")
          (dolist (row (items (field system "transitions")))
            (format out "| ~{~A~^ | ~} |~%" (mapcar #'system-text (items row))))))
    (format out "~%</details>~%~%")
    (show-system-invariants out invariants)
    (show-exclusions out exclusions)
    (format out "### Simulations~%~%")
    (format out "Simulations start at the candidate’s initial state. A forbidden trace is a violation only when every reply and any specified final state match. Each verdict applies to that exact trace.~%~%")
    (unless (= (length claims) (length results))
      (axv:operational! "Requirement and result counts differ" nil))
    (loop for claim in claims for result in results for i from 1
          do (unless (axv:ax-equal (field claim "id") (field result "id"))
               (axv:operational! "Requirement and result IDs differ" nil))
             (show-trace-result out claim result aliases i))
    (show-aliases out aliases)
    (format out "**Model boundary** · The check covers the declared deterministic model, including rules for unreachable states. ")
    (format out "Equal starts and identical transitions imply identical behavior for every finite input sequence. ")
    (format out "Runtime behavior, atomicity and progress need separate evidence.~%~%")
    (if bound-p
        (progn
          (when contract (format out "Contract digest ~A~%" (system-text contract)))
          (when subject (format out "~%Expected subject ~A~%" (system-text subject)))
          (format out "~%The controller must authenticate the subject measurement and probe provenance.~%~%"))
        (format out "**Legacy unbound receipt.** This standalone finite-system model has no contract or subject digest pin. Migrate to `bound-system-gate` and `[contractDigest, subjectDigest, initial, transitions]` to bind model receipts.~%~%"))
    (format out "System digest ~A~%" (system-text (field report "system-digest")))
    (when initial (format out "~%Candidate digest ~A~%" (system-text (field report "model-digest"))))))

(defun show-solver (out report)
  (cond ((axv:kw-is (field report "mode") nil "offline-proof-evidence")
         (format out "Reading saved proof evidence. No solver ran in this evaluation.~%"))
        ((field report "z3-version")
         (format out "Pinned solver ~A~%" (code (format nil "Z3 ~A" (label (field report "z3-version"))))))
        ((field report "version-state")
         (format out "The solver version is unpinned.~%"))))

(defun show-scope (out)
  (format out "~%## Review the assumptions~%~%")
  (format out "A proof covers the stated claim for all assignments satisfying its assumptions. ")
  (format out "A witness shows one possible case. Check that the code follows the modeled steps ")
  (format out "and that any required atomicity holds in the implementation.~%~%")
  (format out "Solver results and digests record what was checked. Independent verification would require a proof certificate.~%"))

(defun proof-markdown (suite report)
  (with-output-to-string (out)
    (format out "# Proof review~%~%**~A**~%~%" (string-upcase (label (field report "verdict"))))
    (show-solver out report)
    (show-declarations out suite report)
    (show-scope out)
    (format out "~%Report digest ~A~%" (code (label (field report "digest"))))))

(defun show-contract-review (out report)
  (format out "Required reviewer ~A. The record must match contract ~A.~%~%"
          (system-text (field report "reviewer"))
          (system-text (field report "contract-digest")))
  (format out "The controller must authenticate the reviewer and establish when review happened.~%"))

(defun show-histories (out report)
  (let ((controls (items (field report "controls")))
        (problem (field report "counterexample"))
        (missing (items (field report "missing")))
        (subject (field report "subject-digest")))
    (format out "**~A of ~A runs checked.** The plan includes every nonempty input sequence through length ~A and all named scenarios and controls.~%~%"
            (label (field report "observed")) (label (field report "expected"))
            (label (field report "through")))
    (when problem
      (format out "**Shortest failing prefix** · ~A · step ~A · ~A~%~%"
              (system-text (field problem "variant")) (label (field problem "step"))
              (system-text (field problem "reason")))
      (format out "| Step | Before | Input | Reply | After |~%| --- | --- | --- | --- | --- |~%")
      (loop for row in (items (field problem "steps")) for n from 1
            do (format out "| ~D | ~{~A~^ | ~} |~%" n (mapcar #'system-text (items row))))
      (format out "| Expected last step | ~{~A~^ | ~} |~%~%"
              (mapcar #'system-text (items (field problem "expected")))))
    (when missing
      (format out "~D missing run~:P. First required run ~A with inputs ~A.~%~%"
              (length missing) (system-text (arg (first missing) 0))
              (system-text (arg (first missing) 1))))
    (format out "### Fault controls · ~A of ~D detected~%~%"
            (label (field report "detected")) (length controls))
    (format out "Each control requires a matching healthy run. Only the final step may differ.~%~%")
    (format out "| Fault | Inputs | Required faulty reply | Next state | Result |~%| --- | --- | --- | --- | --- |~%")
    (dolist (control controls)
      (format out "| ~A | ~A | ~A | ~A | ~A |~%"
              (system-text (field control "id"))
              (system-text (field control "inputs"))
              (system-text (arg (field control "expect") 0))
              (system-text (arg (field control "expect") 1))
              (system-text (field control "status"))))
    (when subject (format out "~%Expected subject ~A.~%" (system-text subject)))
    (format out "~%**Bounded evidence.** These observations cannot establish agreement on longer, untested histories or authenticate the producer.~%")))

(defun show-refinement (out concrete report)
  (let* ((projection (items (field report "projection")))
         (reachable (items (field report "reachable")))
         (missing (items (field report "missing")))
         (failure (field report "counterexample"))
         (start (field report "initial"))
         (matched (axv:kw-is (field report "result") nil "allow")))
    (cond
      (matched
       (format out "**All finite input sequences.** Equal starts under projection and agreement at every reachable step imply equal replies and projected final states by induction.~%~%"))
      (failure
       (let ((expected (field failure "expected")) (actual (field failure "actual"))
             (steps (items (field failure "steps"))))
         (if steps
             (progn
               (format out "**Shortest observed failure at step ~D.** The model requires reply ~A and state ~A. The concrete machine returned ~A and projected to ~A.~%~%"
                       (length steps) (system-text (arg expected 0)) (system-text (arg expected 1))
                       (system-text (arg actual 0)) (system-text (arg actual 1)))
               (when (<= (length steps) 12)
                 (let ((aliases (make-hash-table :test #'equal)))
                   (show-simulation out steps aliases nil nil)
                   (show-aliases out aliases)))
               (format out "| Step | Concrete state | Input | Reply | Next concrete state |~%| --- | --- | --- | --- | --- |~%")
               (loop for row in steps for i from 1
                     do (format out "| ~D | ~{~A~^ | ~} |~%" i (mapcar #'system-text (items row))))
               (terpri out))
             (format out "**Initial state mismatch.** Expected ~A and observed ~A before any input.~%~%"
                     (system-text expected) (system-text actual)))))
      (t (format out "Evidence is incomplete. Agreement on all input sequences remains open.~%~%")))
    (format out "The contract requires concrete start ~A. " (system-text (field concrete "initial")))
    (if start
        (format out "From ~A the checker found ~D of ~D declared states and checked ~A of ~A outgoing transitions.~%~%"
                (system-text start) (length reachable) (length projection)
                (label (field report "observed")) (label (field report "expected")))
        (format out "No current concrete observation was used.~%~%"))
    (when missing
      (format out "The first missing input is ~A in ~A. Additional states may still be reachable.~%~%"
              (system-text (arg (first missing) 1)) (system-text (arg (first missing) 0))))
    (format out "| Concrete state | Model state | Reached |~%| --- | --- | --- |~%")
    (dolist (entry projection)
      (format out "| ~A | ~A | ~A |~%" (system-text (arg entry 0)) (system-text (arg entry 1))
              (cond ((member (arg entry 0) reachable :test #'axv:ax-equal) "Yes")
                    ((or (null start) missing) "Unknown")
                    (t "No"))))
    (format out "~%**Proof boundary.** The result covers the supplied deterministic machine from its start. Applying it to running code requires complete state capture and faithful atomic steps.~%")))

(defun obligation-evidence-meta (ob result)
  (let* ((ev-cls (field result "obligation/evidence-class"))
         (bnd (field result "obligation/bounded?"))
         (kind (field ob "kind")))
    (if (and ev-cls (axv:ax-bool-p bnd))
        (values (label ev-cls) (axv:ax-bool-val bnd))
        (cond
          ((axv:kw-is kind nil "formal-proof") (values "formal-proof" nil))
          ((axv:kw-is kind nil "finite-system") (values "exhaustive-finite-model" nil))
          ((axv:kw-is kind nil "finite-refinement") (values "finite-refinement" nil))
          ((axv:kw-is kind nil "contract-review") (values "governance-attestation" nil))
          (t (values "bounded-observation" t))))))

(defun show-obligation (out ob result ev-class bounded-p)
  (let ((id (field ob "id"))
        (kind (field ob "kind"))
        (report (field result "obligation/report")))
    (format out "~%### ~A · ~A~%~%**~A** · ~A · Evidence class: ~A (~A)~%~%"
            (cond ((axv:kw-is kind nil "formal-proof") "Model checks")
                  ((axv:kw-is kind nil "relation-table") "Observed behavior")
                  ((axv:kw-is kind nil "finite-system") "Finite system")
                  ((axv:kw-is kind nil "contract-review") "Contract review")
                  ((axv:kw-is kind nil "history-suite") "Implementation histories")
                  ((axv:kw-is kind nil "finite-refinement") "Finite refinement")
                  (t "Obligation"))
            (code (label id))
            (string-capitalize (label (field result "obligation/truth")))
            (code (label (field result "obligation/reason")))
            (code ev-class)
            (if bounded-p "bounded" "unbounded-within-model"))
    (cond ((axv:kw-is kind nil "formal-proof")
           (show-solver out report)
           (show-declarations out (or (field ob "suite") ob) report))
          ((axv:kw-is kind nil "relation-table")
           (show-table out (field ob "relation") report))
          ((axv:kw-is kind nil "contract-review") (show-contract-review out report))
          ((axv:kw-is kind nil "history-suite") (show-histories out report))
          ((axv:kw-is kind nil "finite-refinement")
           (show-refinement out (field ob "concrete") report))
          ((axv:kw-is kind nil "finite-system")
           (show-system out (field ob "system") report)))))

(defun harness-markdown (harness decision)
  (with-output-to-string (out)
    (format out "# Correctness review for ~A~%~%**~A**~%"
            (code (label (field decision "project/id")))
            (string-upcase (label (field decision "verdict"))))
    (when (items (field decision "missing-observations"))
      (format out "~%Missing observations ~A~%" (code (axc:edn-str (field decision "missing-observations")))))
    (let ((obs (items (field harness "obligations")))
          (results (items (field decision "obligations")))
          (governance nil)
          (formal nil)
          (bounded nil))
      (unless (= (length obs) (length results))
        (axv:operational! "Obligation and result counts differ" nil))
      (loop for ob in obs
            for result in results
            do (unless (axv:ax-equal (field ob "id") (field result "obligation/id"))
                 (axv:operational! "Obligation and result IDs differ" nil))
               (multiple-value-bind (ev-class bounded-p) (obligation-evidence-meta ob result)
                 (let ((entry (list ob result ev-class bounded-p)))
                   (cond
                     (bounded-p (push entry bounded))
                     ((string= ev-class "governance-attestation") (push entry governance))
                     (t (push entry formal))))))
      (setf governance (nreverse governance)
            formal (nreverse formal)
            bounded (nreverse bounded))
      (when governance
        (format out "~%## Governance attestations~%")
        (dolist (entry governance)
          (apply #'show-obligation out entry)))
      (when formal
        (format out "~%## Formal proofs and exhaustive model checks~%~%")
        (format out "These obligations check all assignments within stated assumptions, every declared deterministic state/input pair, or every reachable concrete step.~%")
        (dolist (entry formal)
          (apply #'show-obligation out entry)))
      (when bounded
        (format out "~%## Bounded observations~%~%")
        (format out "These obligations check only observed rows, bounded history depths, sampled seeds, or trace runs. Passing bounded observations does not establish an unbounded proof.~%")
        (dolist (entry bounded)
          (apply #'show-obligation out entry))))
    (when (items (field decision "invariants"))
      (format out "~%## Trace invariants~%~%Evaluated over observed trace facts only.~%~%")
      (dolist (inv (items (field decision "invariants")))
        (format out "- ~A · ~A~%" (code (label (field inv "invariant/id")))
                (code (label (field inv "invariant/truth"))))))
    (let ((harness-exclusions (items (or (field harness "exclusions")
                                         (field decision "exclusions")))))
      (when harness-exclusions
        (format out "~%## Declared exclusions~%~%")
        (show-exclusions out harness-exclusions :heading "### Exclusions")))
    (dolist (task (items (field decision "tasks")))
      (unless (axv:kw-is (field task "result") nil "allow")
        (format out "~%Task ~A · ~A~%" (code (label (field task "task/id")))
                (code (label (field task "result"))))
        (when (axv:ax-equal (field task "spec-accepted?") axv:+false+)
          (format out "The task specification is awaiting acceptance.~%"))
        (unless (axv:kw-is (field task "scope-truth") nil "satisfied")
          (format out "Scope check ~A~%" (code (label (field task "scope-reason")))))))
    (when (some (lambda (o) (axv:kw-is (field o "kind") nil "formal-proof"))
                (items (field harness "obligations")))
      (show-scope out))
    (format out "~%Contract ~A~%~%Decision ~A~%"
            (code (label (field decision "contract/digest")))
            (code (label (field decision "decision/id"))))))
