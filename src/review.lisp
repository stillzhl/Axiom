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

(defun show-fault-injection (out report)
  (let* ((scenarios (items (field report "scenarios")))
         (problem (field report "counterexample"))
         (missing (items (field report "missing")))
         (subject (field report "subject-digest")))
    (format out "**~A of ~A fault runs checked.** Detected **~A of ~A** negative-control faults; tolerated **~A of ~A** resilience scenarios.~%~%"
            (label (field report "observed")) (label (field report "expected"))
            (label (field report "detected")) (label (field report "expected-detect"))
            (label (field report "tolerated")) (label (field report "expected-tolerate")))
    (when problem
      (let* ((variant-s (label (field problem "variant")))
             (inj (let ((iv (field problem "inject-at")))
                    (if (axv:ax-int-p iv) (axv:ax-int-val iv) -1)))
             (exp-row (field problem "expected"))
             (with-effects-p (and (axv:ax-vec-p exp-row) (= (axv:ax-count exp-row) 5))))
        (format out "**Shortest failing fault run** · scenario ~A · ~A · fault ~A (~A) · inject-at ~A · step ~A · ~A~%~%"
                (system-text (field problem "scenario-id"))
                (system-text (field problem "variant"))
                (system-text (field problem "fault-kind"))
                (system-text (field problem "mode"))
                (label (field problem "inject-at"))
                (label (field problem "step"))
                (system-text (field problem "reason")))
        (if with-effects-p
            (progn
              (format out "| Step | Before | Input | Reply | After | Effects |~%| --- | --- | --- | --- | --- | --- |~%")
              (loop for row in (items (field problem "steps")) for n from 1
                    for step-lbl = (if (and (string= variant-s "injected") (= n inj))
                                       (format nil "~D `inject-at`" n)
                                       (format nil "~D" n))
                    do (format out "| ~A | ~A | ~A | ~A | ~A | ~A |~%"
                               step-lbl
                               (system-text (arg row 0)) (system-text (arg row 1))
                               (system-text (arg row 2)) (system-text (arg row 3))
                               (format-effects (arg row 4))))
              (format out "| Expected last step | ~A | ~A | ~A | ~A | ~A |~%~%"
                      (system-text (arg exp-row 0)) (system-text (arg exp-row 1))
                      (system-text (arg exp-row 2)) (system-text (arg exp-row 3))
                      (format-effects (arg exp-row 4))))
            (progn
              (format out "| Step | Before | Input | Reply | After |~%| --- | --- | --- | --- | --- |~%")
              (loop for row in (items (field problem "steps")) for n from 1
                    for step-lbl = (if (and (string= variant-s "injected") (= n inj))
                                       (format nil "~D `inject-at`" n)
                                       (format nil "~D" n))
                    do (format out "| ~A | ~{~A~^ | ~} |~%"
                               step-lbl (mapcar #'system-text (items row))))
              (format out "| Expected last step | ~{~A~^ | ~} |~%~%"
                      (mapcar #'system-text (items exp-row)))))))
    (when missing
      (format out "~D missing fault run~:P. First missing scenario ~A (~A).~%~%"
              (length missing) (system-text (arg (first missing) 0))
              (system-text (arg (first missing) 1))))
    (when scenarios
      (format out "| Scenario | Fault kind | Mode | Inject at | Component | Status |~%| --- | --- | --- | --- | --- | --- |~%")
      (dolist (sc scenarios)
        (let ((comp (field sc "component")))
          (format out "| ~A | ~A | ~A | ~A | ~A | ~A |~%"
                  (system-text (field sc "id"))
                  (system-text (field sc "fault-kind"))
                  (system-text (field sc "mode"))
                  (label (field sc "inject-at"))
                  (if comp (system-text comp) "—")
                  (system-text (field sc "status")))))
      (terpri out))
    (when subject (format out "Expected subject ~A.~%~%" (system-text subject)))
    (format out "**Bounded evidence.** Fault injection verifies only the declared scenarios and relies on controller-supplied baseline and injected runs.~%")))

(defun format-code-pointer (code-map)
  (if (axv:ax-map-p code-map)
      (let ((file (field code-map "file"))
            (sym (field code-map "symbol"))
            (lines (field code-map "lines")))
        (if lines
            (format nil "~A · ~A (~A)" (system-text file) (system-text sym) (system-text lines))
            (format nil "~A · ~A" (system-text file) (system-text sym))))
      "—"))

(defun show-architecture-markdown (out review-proj)
  (let ((arch (field review-proj "architecture")))
    (when (axv:ax-map-p arch)
      (let* ((sys (field arch "system"))
             (cont (field arch "container"))
             (model (field arch "model"))
             (comps (items (field review-proj "components"))))
        (format out "~%## C4 Architecture~%~%")
        (format out "- **System** ~A — ~A~%"
                (system-text (field sys "name"))
                (system-text (field sys "purpose")))
        (format out "- **Container** ~A (~A) — ~A~%"
                (system-text (field cont "name"))
                (system-text (field cont "technology"))
                (system-text (field cont "purpose")))
        (when model
          (format out "- **Target model** ~A~%" (system-text model)))
        (format out "~%| ID | Component | Caller | Inputs | Code pointer | Status |~%| --- | --- | --- | --- | --- | --- |~%")
        (dolist (comp comps)
          (format out "| ~A | ~A | ~A | ~A | ~A | ~A |~%"
                  (system-text (field comp "id"))
                  (system-text (field comp "name"))
                  (system-text (field comp "caller"))
                  (axv:str-join ", " (mapcar #'system-text (items (field comp "inputs"))))
                  (format-code-pointer (field comp "code"))
                  (system-text (field comp "status"))))
        (terpri out)
        (let ((dep-rows
                (loop for comp in comps
                      append (loop for dep in (items (field comp "depends-on"))
                                   collect (cons comp dep)))))
          (when dep-rows
            (format out "### Component dependencies~%~%")
            (format out "| Source | Target | Relationship |~%| --- | --- | --- |~%")
            (dolist (pair dep-rows)
              (let* ((src (car pair))
                     (dep (cdr pair))
                     (tid (field dep "target"))
                     (tname (field dep "target-name")))
                (format out "| ~A | ~A~A | ~A |~%"
                        (system-text (field src "id"))
                        (system-text tid)
                        (if tname (format nil " (~A)" (system-text tname)) "")
                        (system-text (field dep "relationship")))))
            (terpri out)))
        (if (> (length comps) 16)
            (format out "Architecture diagram omitted above 16 components. See the table above.~%")
            (let ((aliases (make-hash-table :test #'equal))
                  (caller-ids (make-hash-table :test #'equal))
                  (comp-idx-by-id (make-hash-table :test #'equal))
                  (caller-order nil)
                  (failed-indices nil))
              (loop for comp in comps for i from 0
                    do (setf (gethash (label (field comp "id")) comp-idx-by-id) i)
                       (let ((cstr (label (field comp "caller"))))
                         (unless (gethash cstr caller-ids)
                           (let ((uid (format nil "U~D" (length caller-order))))
                             (setf (gethash cstr caller-ids) uid)
                             (push (cons uid (field comp "caller")) caller-order)))))
              (setf caller-order (nreverse caller-order))
              (format out "```mermaid~%flowchart LR~%")
              (dolist (pair caller-order)
                (format out "    ~A[\"~A\"]~%" (car pair) (diagram-label (cdr pair) aliases)))
              (format out "    subgraph G0[\"~A\"]~%" (diagram-label (field cont "name") aliases))
              (loop for comp in comps for i from 0
                    do (format out "        C~D[\"~A\"]~%" i (diagram-label (field comp "name") aliases))
                       (when (axv:kw-is (field comp "status") nil "failed")
                         (push i failed-indices)))
              (format out "    end~%")
              (loop for comp in comps for i from 0
                    for uid = (gethash (label (field comp "caller")) caller-ids)
                    do (format out "    ~A -->|\"~A\"| C~D~%"
                               uid (diagram-label (field comp "relationship") aliases) i))
              (loop for comp in comps for i from 0
                    do (dolist (dep (items (field comp "depends-on")))
                         (let ((j (gethash (label (field dep "target")) comp-idx-by-id)))
                           (when j
                             (format out "    C~D -.->|\"~A\"| C~D~%"
                                     i (diagram-label (field dep "relationship") aliases) j)))))
              (when failed-indices
                (format out "    classDef failed fill:#fde2e2,stroke:#b91c1c,stroke-width:2px,color:#7f1d1d~%")
                (dolist (fi (nreverse failed-indices))
                  (format out "    class C~D failed~%" fi)))
              (format out "```~%~%")
              (show-aliases out aliases)))))))

(defun show-failure-sequence-diagram (out steps aliases)
  (format out "```mermaid~%sequenceDiagram~%    participant A as Caller~%    participant B as Candidate~%")
  (format out "    Note over B: Start in ~A~%" (diagram-label (field (first steps) "before") aliases))
  (dolist (st steps)
    (let ((snum (label (field st "step")))
          (inp (field st "input"))
          (act-rep (field st "actual-reply"))
          (act-nxt (field st "actual-next"))
          (exp-rep (field st "expected-reply"))
          (exp-nxt (field st "expected-next"))
          (inj-p (axv:ax-equal (field st "injected?") axv:+true+))
          (mis-p (axv:ax-equal (field st "mismatch?") axv:+true+)))
      (when inj-p
        (format out "    Note over A,B: INJECT ~A (~A)~%"
                (diagram-label (field st "fault-kind") aliases)
                (diagram-label (field st "mode") aliases)))
      (format out "    A->>B: ~A. ~A~%    B-->>A: Actual ~A -> ~A~%"
              snum (diagram-label inp aliases)
              (diagram-label act-rep aliases) (diagram-label act-nxt aliases))
      (when mis-p
        (format out "    Note over A,B: Expected ~A -> ~A~%"
                (diagram-label exp-rep aliases) (diagram-label exp-nxt aliases)))))
  (format out "```~%~%"))

(defun show-shortest-failures-markdown (out review-proj)
  (let ((failures (items (field review-proj "failures"))))
    (when failures
      (format out "~%## Shortest witnessed failures~%")
      (dolist (fail failures)
        (let* ((oid (field fail "obligation-id"))
               (okind (field fail "obligation-kind"))
               (reason (field fail "reason"))
               (comp (field fail "component"))
               (fctx (field fail "fault-context"))
               (finput (field fail "failing-input"))
               (unreach (axv:ax-equal (field fail "unreachable-from-initial?") axv:+true+))
               (reqs (items (field fail "affected-requirements")))
               (rel-obs (items (field fail "related-obligations")))
               (steps (items (field fail "shortest-replay"))))
          (format out "~%### ~A · ~A · ~A~%~%"
                  (system-text oid) (system-text okind) (system-text reason))
          (when (axv:ax-map-p comp)
            (format out "- **Responsible component** ~A (~A) · caller ~A · ~A~%"
                    (system-text (field comp "name"))
                    (system-text (field comp "id"))
                    (system-text (field comp "caller"))
                    (system-text (field comp "relationship")))
            (when (field comp "code")
              (format out "- **Code pointer** ~A~%" (format-code-pointer (field comp "code")))))
          (when unreach
            (format out "- **Unreachable from initial state** · Direct 1-step disagreement shown below.~%"))
          (when (axv:ax-map-p fctx)
            (format out "- **Fault context** scenario ~A · fault ~A · mode ~A · variant ~A · inject-at step ~A~%"
                    (system-text (field fctx "scenario-id"))
                    (system-text (field fctx "fault-kind"))
                    (system-text (field fctx "mode"))
                    (system-text (field fctx "variant"))
                    (label (field fctx "inject-at"))))
          (when finput
            (format out "- **Failing input** ~A~%" (system-text finput)))
          (when reqs
            (format out "- **Affected requirements** ~A~%"
                    (axv:str-join ", " (mapcar #'system-text reqs))))
          (when rel-obs
            (format out "- **Related obligations** ~A~%"
                    (axv:str-join ", " (mapcar #'system-text rel-obs))))
          (terpri out)
          (cond
            (steps
             (if (<= (length steps) 12)
                 (let ((aliases (make-hash-table :test #'equal)))
                   (show-failure-sequence-diagram out steps aliases)
                   (show-aliases out aliases))
                 (format out "Replay diagram omitted beyond twelve steps. See the table below.~%~%"))
             (let* ((first-st (first steps))
                    (with-effects-p (axv:ax-map-contains-kw? first-st "expected-effects"))
                    (with-concrete-p (axv:ax-map-contains-kw? first-st "concrete-before")))
               (cond
                 (with-effects-p
                  (format out "| Step | Before | Input | Expected reply | Expected next | Expected effects | Actual reply | Actual next | Actual effects | Status |~%| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |~%"))
                 (with-concrete-p
                  (format out "| Step | Concrete before | Before | Input | Expected reply | Expected next | Actual reply | Actual next | Concrete after | Status |~%| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |~%"))
                 (t
                  (format out "| Step | Before | Input | Expected reply | Expected next | Actual reply | Actual next | Status |~%| --- | --- | --- | --- | --- | --- | --- | --- |~%")))
               (dolist (st steps)
                 (let* ((inj-p (axv:ax-equal (field st "injected?") axv:+true+))
                        (mis-p (axv:ax-equal (field st "mismatch?") axv:+true+))
                        (forb-p (axv:ax-equal (field st "forbidden-matched?") axv:+true+))
                        (status-cell (cond
                                       ((and inj-p mis-p) "`inject-at` · `MISMATCH`")
                                       (forb-p "`FORBIDDEN MATCH`")
                                       (mis-p "`MISMATCH`")
                                       (inj-p "`inject-at`")
                                       (t "`ok`"))))
                   (cond
                     (with-effects-p
                      (format out "| ~A | ~A | ~A | ~A | ~A | ~A | ~A | ~A | ~A | ~A |~%"
                              (label (field st "step"))
                              (system-text (field st "before"))
                              (system-text (field st "input"))
                              (system-text (field st "expected-reply"))
                              (system-text (field st "expected-next"))
                              (format-effects (field st "expected-effects"))
                              (system-text (field st "actual-reply"))
                              (system-text (field st "actual-next"))
                              (format-effects (field st "actual-effects"))
                              status-cell))
                     (with-concrete-p
                      (format out "| ~A | ~A | ~A | ~A | ~A | ~A | ~A | ~A | ~A | ~A |~%"
                              (label (field st "step"))
                              (system-text (field st "concrete-before"))
                              (system-text (field st "before"))
                              (system-text (field st "input"))
                              (system-text (field st "expected-reply"))
                              (system-text (field st "expected-next"))
                              (system-text (field st "actual-reply"))
                              (system-text (field st "actual-next"))
                              (system-text (field st "concrete-after"))
                              status-cell))
                     (t
                      (format out "| ~A | ~A | ~A | ~A | ~A | ~A | ~A | ~A |~%"
                              (label (field st "step"))
                              (system-text (field st "before"))
                              (system-text (field st "input"))
                              (system-text (field st "expected-reply"))
                              (system-text (field st "expected-next"))
                              (system-text (field st "actual-reply"))
                              (system-text (field st "actual-next"))
                              status-cell)))))))
            ((field fail "failed-rule")
             (format out "- **Failed rule** ~A~%- **Witness** ~A~%"
                     (system-text (field fail "failed-rule"))
                     (if (axv:ax-map-p (field fail "witness"))
                         (assignments (field fail "witness"))
                         (system-text (field fail "witness")))))
            ((items (field fail "failed-declarations"))
             (dolist (fd (items (field fail "failed-declarations")))
               (format out "- **Failed declaration** ~A · ~A~A~%"
                       (system-text (field fd "declaration"))
                       (system-text (field fd "reason"))
                       (if (axv:ax-map-p (field fd "model"))
                           (format nil " · model ~A" (assignments (field fd "model")))
                           ""))))
            (t
             (format out "- **Expected** ~A~%- **Actual** ~A~%"
                     (system-text (field fail "expected"))
                     (system-text (field fail "actual"))))))))))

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
                  ((axv:kw-is kind nil "fault-injection") "Fault injection")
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
          ((axv:kw-is kind nil "fault-injection") (show-fault-injection out report))
          ((axv:kw-is kind nil "finite-refinement")
           (show-refinement out (field ob "concrete") report))
          ((axv:kw-is kind nil "finite-system")
           (show-system out (field ob "system") report)))))

(defun write-harness-obligations-and-footer (out harness decision)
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
          (code (label (field decision "decision/id")))))

(defun harness-markdown (harness decision)
  (let* ((has-arch (axv:ax-map-contains-kw? harness "architecture"))
         (has-faults (some (lambda (o) (axv:kw-is (field o "kind") nil "fault-injection"))
                           (items (field harness "obligations"))))
         (review-proj (when (or has-arch has-faults)
                        (axarch:project-failure-review harness decision))))
    (with-output-to-string (out)
      (format out "# Correctness review for ~A~%~%**~A**~%"
              (code (label (field decision "project/id")))
              (string-upcase (label (field decision "verdict"))))
      (when (items (field decision "missing-observations"))
        (format out "~%Missing observations ~A~%" (code (axc:edn-str (field decision "missing-observations")))))
      (when (and review-proj has-arch)
        (show-architecture-markdown out review-proj))
      (when review-proj
        (show-shortest-failures-markdown out review-proj))
      (write-harness-obligations-and-footer out harness decision))))

(defun review-markdown (harness decision)
  (let ((review-proj (axarch:project-failure-review harness decision)))
    (with-output-to-string (out)
      (format out "# C4 architecture & failure-injection review for ~A~%~%**~A**~%~%"
              (code (label (field decision "project/id")))
              (string-upcase (label (field decision "verdict"))))
      (format out "> Verdicts are computed exclusively by Axiom's offline evaluator; this visual view is advisory.~%")
      (when (items (field decision "missing-observations"))
        (format out "~%Missing observations ~A~%" (code (axc:edn-str (field decision "missing-observations")))))
      (show-architecture-markdown out review-proj)
      (if (items (field review-proj "failures"))
          (show-shortest-failures-markdown out review-proj)
          (format out "~%## Shortest witnessed failures~%~%No violated obligations.~%"))
      (write-harness-obligations-and-footer out harness decision))))

;;; ------------------------------------------------------------------
;;; Pure Self-Contained Offline HTML Visual Failure Reviewer

(defparameter +offline-html-csp+
  "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; base-uri 'none'")

(defparameter +advisory-banner-text+
  "Verdicts are computed exclusively by Axiom's offline evaluator; this visual view is advisory.")

(defun html-escape (text)
  (let ((s (if (stringp text) text (label text))))
    (with-output-to-string (out)
      (loop for c across s
            for n = (char-code c)
            do (cond
                 ((char= c #\&) (write-string "&amp;" out))
                 ((char= c #\<) (write-string "&lt;" out))
                 ((char= c #\>) (write-string "&gt;" out))
                 ((char= c #\") (write-string "&quot;" out))
                 ((char= c #\') (write-string "&#39;" out))
                 ((or (<= #x200b n #x200f)
                      (<= #x2028 n #x202e)
                      (<= #x2060 n #x206f)
                      (= n #xfeff))
                  (format out "&#x~4,'0X;" n))
                 (t (write-char c out)))))))

(defun json-script-safe (value)
  "Serialize VALUE as JSON escaped for embedding inside <script type=\"application/json\">."
  (let ((raw (axc:json-str value)))
    (with-output-to-string (out)
      (loop for c across raw
            for n = (char-code c)
            do (cond
                 ((char= c #\<) (write-string "\\u003c" out))
                 ((char= c #\>) (write-string "\\u003e" out))
                 ((char= c #\&) (write-string "\\u0026" out))
                 ((or (<= #x200b n #x200f)
                      (<= #x2028 n #x202e)
                      (<= #x2060 n #x206f)
                      (= n #xfeff))
                  (format out "\\u~(~4,'0X~)" n))
                 (t (write-char c out)))))))

(defun diagnostic-html (error-data)
  (let* ((err-kind (html-escape (label (field error-data "error"))))
         (err-msg (html-escape (label (field error-data "message"))))
         (details (field error-data "details"))
         (det-str (when (and details (not (axv:ax-empty-p details)))
                    (html-escape (axc:edn-str details)))))
    (with-output-to-string (out)
      (format out "<!DOCTYPE html>~%<html lang=\"en\">~%<head>~%")
      (format out "<meta charset=\"utf-8\">~%")
      (format out "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">~%")
      (format out "<meta http-equiv=\"Content-Security-Policy\" content=\"~A\">~%" +offline-html-csp+)
      (format out "<title>Axiom Review Unavailable</title>~%")
      (format out "<style>body{font-family:system-ui,-apple-system,sans-serif;background:#0f172a;color:#e2e8f0;margin:0;padding:2rem}main{max-width:760px;margin:0 auto;background:#1e293b;border:1px solid #475569;border-radius:10px;padding:1.5rem}h1{margin:0 0 .75rem;font-size:1.35rem;color:#fca5a5}.badge{display:inline-block;padding:.2rem .6rem;border-radius:999px;background:#7f1d1d;color:#fecaca;font-family:ui-monospace,monospace;font-size:.85rem}.msg{margin:1rem 0;font-size:1rem;line-height:1.5}pre{background:#0f172a;padding:.85rem;border-radius:6px;overflow-x:auto;font-family:ui-monospace,monospace;font-size:.85rem;border:1px solid #334155}</style>~%")
      (format out "</head>~%<body>~%<main>~%")
      (format out "<h1>Axiom Review Unavailable</h1>~%")
      (format out "<span class=\"badge\">~A</span>~%" err-kind)
      (format out "<p class=\"msg\">~A</p>~%" err-msg)
      (when det-str
        (format out "<pre>~A</pre>~%" det-str))
      (format out "</main>~%</body>~%</html>~%"))))

(defparameter +visual-review-css+
"*{box-sizing:border-box}
body{margin:0;font-family:system-ui,-apple-system,Segoe UI,Roboto,sans-serif;background:#0b1120;color:#e2e8f0;line-height:1.45}
code,pre,.mono{font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace}
.wrap{max-width:1360px;margin:0 auto;padding:1.25rem}
.advisory{background:#172554;border:1px solid #1d4ed8;color:#bfdbfe;padding:.6rem .95rem;border-radius:8px;font-size:.88rem;margin-bottom:1rem}
.header{display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:1rem;background:#111827;border:1px solid #1f2937;border-radius:10px;padding:1rem 1.25rem;margin-bottom:1rem}
.header h1{margin:0;font-size:1.25rem;color:#f8fafc}
.meta{display:flex;flex-wrap:wrap;gap:.75rem;margin-top:.35rem;font-size:.8rem;color:#94a3b8}
.verdict{padding:.35rem .85rem;border-radius:999px;font-weight:700;letter-spacing:.05em;font-size:.9rem;text-transform:uppercase}
.verdict-allow{background:#064e3b;color:#6ee7b7;border:1px solid #059669}
.verdict-deny{background:#7f1d1d;color:#fecaca;border:1px solid #dc2626}
.verdict-defer{background:#78350f;color:#fde68a;border:1px solid #d97706}
.verdict-operational{background:#4c1d95;color:#ddd6fe;border:1px solid #7c3aed}
.panel{background:#111827;border:1px solid #1f2937;border-radius:10px;padding:1rem 1.15rem;margin-bottom:1rem}
.panel-head{display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:.6rem;margin-bottom:.75rem}
.panel h2{margin:0;font-size:1.02rem;color:#f1f5f9}
.panel h3{margin:.75rem 0 .45rem;font-size:.92rem;color:#cbd5e1}
.grid2{display:grid;grid-template-columns:320px 1fr;gap:1rem}
@media(max-width:960px){.grid2{grid-template-columns:1fr}}
.btn-row{display:flex;flex-wrap:wrap;gap:.45rem;align-items:center}
button{background:#1e293b;color:#e2e8f0;border:1px solid #334155;border-radius:6px;padding:.35rem .7rem;font-size:.83rem;cursor:pointer}
button:hover{background:#334155}
button.active{background:#2563eb;border-color:#60a5fa;color:#fff}
button:disabled{opacity:.45;cursor:not-allowed}
.c4-stage{display:flex;flex-direction:column;gap:.85rem}
.c4-svg-wrap{overflow-x:auto;background:#0a0f1e;border:1px solid #1e293b;border-radius:10px;padding:.55rem}
.c4-svg{display:block;width:100%;height:auto;min-width:680px}
.c4-svg text{font-family:system-ui,-apple-system,Segoe UI,Roboto,sans-serif;user-select:none}
.c4-svg .c4-svg-mono{font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace}
.c4-svg-boundary-sys{fill:#0d1526;stroke:#475569;stroke-width:1.5;stroke-dasharray:7 4}
.c4-svg-boundary-cont{fill:#111c33;stroke:#3b82f6;stroke-width:1.5;stroke-dasharray:6 4}
.c4-svg-boundary-lbl{fill:#93c5fd;font-size:12px;font-weight:600}
.c4-svg-caller rect{fill:#1e293b;stroke:#64748b;stroke-width:1.5}
.c4-svg-sys rect{fill:#172554;stroke:#3b82f6;stroke-width:2}
.c4-svg-sys.verdict-allow rect{fill:#052e2b;stroke:#10b981}
.c4-svg-sys.verdict-deny rect{fill:#2a1215;stroke:#ef4444}
.c4-svg-sys.verdict-defer rect{fill:#2d1b06;stroke:#f59e0b}
.c4-svg-cont rect{fill:#172554;stroke:#60a5fa;stroke-width:2}
.c4-comp-node{cursor:pointer;outline:none}
.c4-node-rect{fill:#111827;stroke:#475569;stroke-width:2;transition:stroke .12s,fill .12s}
.c4-comp-node.status-healthy .c4-node-rect{stroke:#10b981;fill:#0d211c}
.c4-comp-node.status-deferred .c4-node-rect{stroke:#f59e0b;fill:#241908}
.c4-comp-node.status-failed .c4-node-rect{stroke:#ef4444;fill:#2a1215}
.c4-comp-node.active-owner .c4-node-rect{stroke:#38bdf8;stroke-width:3}
.c4-comp-node.selected .c4-node-rect{stroke:#f8fafc;stroke-width:3}
.c4-comp-node:hover .c4-node-rect,.c4-comp-node:focus .c4-node-rect{filter:brightness(1.15)}
.c4-svg-stereo{fill:#94a3b8;font-size:10.5px;font-weight:600}
.c4-svg-title{fill:#f8fafc;font-size:13px;font-weight:700}
.c4-svg-sub{fill:#cbd5e1;font-size:11px}
.c4-svg-meta{fill:#94a3b8;font-size:10.5px}
.c4-svg-status-ok{fill:#6ee7b7;font-size:10px;font-weight:700}
.c4-svg-status-defer{fill:#fde68a;font-size:10px;font-weight:700}
.c4-svg-status-fail{fill:#fca5a5;font-size:10px;font-weight:700}
.c4-edge{fill:none;stroke:#60a5fa;stroke-width:1.75}
.c4-edge-dep{fill:none;stroke:#a78bfa;stroke-width:1.75;stroke-dasharray:6 4}
.c4-edge-fail{stroke:#f87171;stroke-width:2.2}
.c4-edge-highlight{stroke-width:2.5}
.c4-edge-pill{fill:#0b1120;fill-opacity:.92;stroke:#334155;stroke-width:1}
.c4-edge-pill-dep{stroke:#6d28d9}
.c4-edge-pill-fail{stroke:#dc2626}
.c4-svg-edge-lbl{fill:#cbd5e1;font-size:10.5px}
.c4-svg-legend{display:flex;flex-wrap:wrap;gap:1rem;font-size:.78rem;color:#94a3b8;padding:.15rem .25rem}
.c4-legend-item{display:inline-flex;align-items:center;gap:.4rem}
.c4-legend-swatch{display:inline-block;width:22px;height:0;border-top:2px solid #60a5fa}
.c4-legend-swatch-dep{border-top:2px dashed #a78bfa}
.c4-legend-swatch-fail{border-top:2px solid #f87171}
.c4-inspector{background:#0f172a;border:1px solid #334155;border-radius:9px;padding:.8rem .95rem;display:flex;flex-direction:column;gap:.45rem}
.c4-inspector-head{display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:.5rem}
.c4-inspector-title{font-weight:700;font-size:.94rem;color:#f8fafc}
.c4-inspector-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(240px,1fr));gap:.55rem .9rem;font-size:.82rem}
.c4-inspector-label{color:#94a3b8;font-size:.75rem;text-transform:uppercase;letter-spacing:.04em;margin-bottom:.15rem}
.c4-dep-btn{background:#2e1065;border:1px solid #7c3aed;color:#ddd6fe;border-radius:5px;padding:.16rem .48rem;font-size:.76rem}
.c4-dep-btn:hover{background:#4c1d95}
.c4-cards{display:grid;grid-template-columns:repeat(auto-fill,minmax(250px,1fr));gap:.7rem}
.c4-card{text-align:left;background:#111827;border:2px solid #334155;border-radius:8px;padding:.75rem;display:flex;flex-direction:column;gap:.35rem}
.c4-card.status-healthy{border-color:#059669}
.c4-card.status-deferred{border-color:#d97706}
.c4-card.status-failed{border-color:#ef4444;background:#2a1215}
.c4-card.active-owner{box-shadow:0 0 0 3px #38bdf8}
.c4-card.selected{box-shadow:0 0 0 3px #f8fafc}
.c4-card.active-owner.selected{box-shadow:0 0 0 3px #38bdf8,0 0 0 5px #f8fafc}
.c4-card-title{font-weight:700;font-size:.92rem;color:#f8fafc}
.c4-card-sub{font-size:.78rem;color:#94a3b8}
.chips{display:flex;flex-wrap:wrap;gap:.3rem}
.chip{background:#1e293b;border:1px solid #334155;border-radius:5px;padding:.12rem .42rem;font-size:.76rem;color:#cbd5e1}
.chip-fail{background:#7f1d1d;border-color:#ef4444;color:#fecaca}
.chip-inject{background:#7c2d12;border-color:#f97316;color:#fed7aa;font-weight:700}
.chip-ok{background:#064e3b;border-color:#10b981;color:#a7f3d0}
.chip-defer{background:#78350f;border-color:#f59e0b;color:#fde68a}
.chip-dep{background:#2e1065;border-color:#7c3aed;color:#ddd6fe}
.fail-list{display:flex;flex-direction:column;gap:.5rem}
.fail-item{text-align:left;background:#1f1215;border:1px solid #7f1d1d;border-radius:8px;padding:.65rem .75rem;width:100%}
.fail-item.selected{border-color:#f87171;background:#35161b;box-shadow:0 0 0 2px #ef4444}
.warn-banner{background:#451a03;border:1px solid #f59e0b;color:#fde68a;padding:.55rem .8rem;border-radius:7px;font-size:.84rem;margin-bottom:.75rem}
.diff-grid{display:grid;grid-template-columns:1fr 1fr;gap:.75rem;margin:.75rem 0}
@media(max-width:720px){.diff-grid{grid-template-columns:1fr}}
.diff-box{background:#0f172a;border:1px solid #334155;border-radius:8px;padding:.7rem .85rem}
.diff-box.mismatch{border-color:#ef4444;background:#241114}
.diff-row{display:flex;justify-content:space-between;gap:.6rem;padding:.25rem 0;border-bottom:1px solid #1e293b;font-size:.84rem}
.diff-row:last-child{border-bottom:none}
.diff-val-bad{color:#fca5a5;font-weight:700}
.diff-val-good{color:#6ee7b7;font-weight:700}
table{width:100%;border-collapse:collapse;font-size:.82rem;margin-top:.45rem}
th,td{text-align:left;padding:.45rem .55rem;border-bottom:1px solid #1f2937;vertical-align:top}
th{color:#94a3b8;font-weight:600;background:#0f172a}
tr.step-row{cursor:pointer}
tr.step-row:hover{background:#1e293b}
tr.step-row.step-active{background:#172554}
tr.step-row.step-mismatch td{color:#fecaca}
.scrubber{width:100%;margin:.5rem 0}
.muted{color:#94a3b8;font-size:.84rem}
.code-loc{background:#0f172a;border:1px solid #334155;border-radius:7px;padding:.55rem .75rem;font-size:.84rem;color:#93c5fd;margin:.4rem 0}")

(defparameter +visual-review-js+
"(function(){
  var dataEl = document.getElementById('axiom-review-data');
  var app = document.getElementById('axiom-app');
  if (!dataEl || !app) { return; }
  var svgProbe = document.getElementById('c4-svg-ns');
  var SVG_NS = (svgProbe && svgProbe.namespaceURI) ? svgProbe.namespaceURI : null;
  var data = JSON.parse(dataEl.textContent);
  var state = { c4View: 'components', failIdx: 0, stepIdx: 0, playing: false, timer: null, selectedCompId: null };

  function clear(el) { while (el.firstChild) { el.removeChild(el.firstChild); } }
  function mk(tag, cls, text) {
    var el = document.createElement(tag);
    if (cls) { el.className = cls; }
    if (text !== undefined && text !== null) { el.textContent = String(text); }
    return el;
  }
  function mkSvg(tag, attrs, text) {
    var el = SVG_NS ? document.createElementNS(SVG_NS, tag) : document.createElement(tag);
    if (attrs) {
      Object.keys(attrs).forEach(function(k) {
        if (attrs[k] !== undefined && attrs[k] !== null) {
          el.setAttribute(k, String(attrs[k]));
        }
      });
    }
    if (text !== undefined && text !== null) { el.textContent = String(text); }
    return el;
  }
  function svgClip(text, maxLen) {
    var s = (text === null || text === undefined) ? '' : String(text);
    if (s.length > maxLen) { return s.slice(0, Math.max(0, maxLen - 3)) + '...'; }
    return s;
  }
  function mkSvgDefs() {
    var defs = mkSvg('defs');
    var specs = [
      ['c4-arrow', '#60a5fa'],
      ['c4-arrow-dep', '#a78bfa'],
      ['c4-arrow-fail', '#f87171']
    ];
    specs.forEach(function(sp) {
      var m = mkSvg('marker', {
        id: sp[0], viewBox: '0 0 10 10', refX: '9', refY: '5',
        markerWidth: '7', markerHeight: '7', orient: 'auto-start-reverse'
      });
      m.appendChild(mkSvg('path', { d: 'M 0 1 L 10 5 L 0 9 z', fill: sp[1] }));
      defs.appendChild(m);
    });
    return defs;
  }
  function mkSvgEdgeLabel(x, y, rawText, fullTitle, anchor, pillCls) {
    var clipped = svgClip(rawText, 28);
    var w = Math.max(46, Math.round(clipped.length * 6.3 + 14));
    var h = 18;
    var rx = (anchor === 'start') ? x : Math.round(x - w / 2);
    var ry = Math.round(y - h / 2);
    var tx = (anchor === 'start') ? (rx + 7) : x;
    var g = mkSvg('g', { 'class': 'c4-edge-lbl-g' });
    g.appendChild(mkSvg('title', null, fullTitle || rawText));
    g.appendChild(mkSvg('rect', { x: rx, y: ry, width: w, height: h, rx: 4, 'class': 'c4-edge-pill' + (pillCls ? ' ' + pillCls : '') }));
    g.appendChild(mkSvg('text', { x: tx, y: ry + 13, 'text-anchor': anchor || 'middle', 'class': 'c4-svg-edge-lbl' }, clipped));
    return g;
  }
  function fmtVal(v) {
    if (v === null || v === undefined) { return 'none'; }
    if (Array.isArray(v)) { return '[' + v.map(fmtVal).join(', ') + ']'; }
    if (typeof v === 'object') { return JSON.stringify(v); }
    return String(v);
  }
  function fmtCode(code) {
    if (!code || typeof code !== 'object') { return 'no code pointer'; }
    var loc = code.file || '';
    if (code.lines) { loc = loc + ':' + code.lines; }
    if (code.symbol) { loc = loc + ' (' + code.symbol + ')'; }
    return loc;
  }
  function stopPlay() {
    if (state.timer !== null) { clearInterval(state.timer); state.timer = null; }
    state.playing = false;
  }
  function activeFailure() {
    var fails = data.failures || [];
    if (!fails.length) { return null; }
    if (state.failIdx < 0 || state.failIdx >= fails.length) { state.failIdx = 0; }
    return fails[state.failIdx];
  }
  function activeStepOwnerId() {
    var f = activeFailure();
    if (!f) { return null; }
    var steps = f['shortest-replay'] || [];
    var ops = data.operations || [];
    if (steps.length) {
      var idx = Math.max(0, Math.min(state.stepIdx, steps.length - 1));
      var inp = steps[idx].input;
      for (var i = 0; i < ops.length; i++) {
        if (ops[i].input === inp && ops[i].component) { return ops[i].component; }
      }
    }
    return f.component && f.component.id ? f.component.id : null;
  }
  function selectComponent(compId) {
    state.selectedCompId = compId;
    var fails = data.failures || [];
    for (var i = 0; i < fails.length; i++) {
      if (fails[i].component && fails[i].component.id === compId) {
        stopPlay();
        state.failIdx = i;
        state.stepIdx = 0;
        break;
      }
    }
    render();
  }

  function renderHeader(root) {
    var hdr = mk('section', 'header');
    var left = mk('div');
    left.appendChild(mk('h1', null, 'Axiom C4 Architecture & Failure Injection Review: ' + fmtVal(data['project/id'])));
    var meta = mk('div', 'meta');
    meta.appendChild(mk('span', 'mono', 'contract: ' + fmtVal(data['contract/digest'])));
    meta.appendChild(mk('span', 'mono', 'decision: ' + fmtVal(data['decision/id'])));
    left.appendChild(meta);
    hdr.appendChild(left);
    var v = String(data.verdict || 'unknown').toLowerCase();
    var vCls = 'verdict verdict-' + (v === 'allow' || v === 'deny' || v === 'defer' ? v : 'operational');
    hdr.appendChild(mk('span', vCls, v.toUpperCase()));
    root.appendChild(hdr);
  }

  function buildC4ContextSvg(arch, comps, callers, callerComps) {
    var calX = 24, calW = 220, calH = 68, calGap = 20, calY0 = 36;
    var callersBottom = callers.length ? (calY0 + callers.length * calH + (callers.length - 1) * calGap) : 120;
    var sysW = 360, sysH = 152, sysX = 460;
    var sysY = Math.max(32, Math.round((callersBottom + 24 - sysH) / 2));
    var rightBoxBottom = sysY + sysH;
    var svgW = 860;
    var svgH = Math.max(callersBottom + 24, rightBoxBottom + 24, 220);

    var sysName = fmtVal(arch.system && arch.system.name);
    var sysPurpose = fmtVal(arch.system && arch.system.purpose);
    var v = String(data.verdict || 'unknown').toLowerCase();
    var vCls = (v === 'allow' || v === 'deny' || v === 'defer') ? (' verdict-' + v) : '';

    var svg = mkSvg('svg', {
      'class': 'c4-svg',
      role: 'img',
      'aria-label': 'C4 Context diagram for ' + sysName,
      viewBox: '0 0 ' + svgW + ' ' + svgH
    });
    svg.appendChild(mkSvgDefs());

    callers.forEach(function(cal, idx) {
      var cy = calY0 + idx * (calH + calGap);
      var owned = callerComps[cal] || [];
      var hasFail = owned.some(function(c) { return String(c.status || '').toLowerCase() === 'failed'; });
      var rels = [];
      owned.forEach(function(c) { if (c.relationship && rels.indexOf(c.relationship) < 0) { rels.push(c.relationship); } });
      var relText = rels.length === 1 ? rels[0] : (rels.length > 1 ? (rels[0] + ' (+' + (rels.length - 1) + ')') : 'Uses');
      var fullRel = cal + ' -> ' + sysName + ': ' + (rels.join('; ') || 'Uses');

      var sy = cy + Math.round(calH / 2);
      var ty = sysY + Math.round(((idx + 1) / (callers.length + 1)) * sysH);
      var sx = calX + calW;
      var cx1 = sx + 68;
      var cx2 = sysX - 68;
      var edge = mkSvg('path', {
        d: 'M ' + sx + ' ' + sy + ' C ' + cx1 + ' ' + sy + ', ' + cx2 + ' ' + ty + ', ' + (sysX - 4) + ' ' + ty,
        'class': 'c4-edge' + (hasFail ? ' c4-edge-fail' : ''),
        'marker-end': hasFail ? 'url(#c4-arrow-fail)' : 'url(#c4-arrow)'
      });
      edge.appendChild(mkSvg('title', null, fullRel));
      svg.appendChild(edge);
      svg.appendChild(mkSvgEdgeLabel(Math.round((sx + sysX) / 2), Math.round((sy + ty) / 2), relText, fullRel, 'middle', hasFail ? 'c4-edge-pill-fail' : ''));

      var cg = mkSvg('g', { 'class': 'c4-svg-caller' });
      cg.appendChild(mkSvg('title', null, 'Caller: ' + cal));
      cg.appendChild(mkSvg('rect', { x: calX, y: cy, width: calW, height: calH, rx: 8 }));
      cg.appendChild(mkSvg('text', { x: calX + 12, y: cy + 22, 'class': 'c4-svg-stereo' }, '[Person / Caller]'));
      cg.appendChild(mkSvg('text', { x: calX + 12, y: cy + 44, 'class': 'c4-svg-title' }, svgClip(cal, 26)));
      svg.appendChild(cg);
    });

    var sg = mkSvg('g', { 'class': 'c4-svg-sys' + vCls });
    sg.appendChild(mkSvg('title', null, sysName + ' — ' + sysPurpose));
    sg.appendChild(mkSvg('rect', { x: sysX, y: sysY, width: sysW, height: sysH, rx: 10 }));
    sg.appendChild(mkSvg('text', { x: sysX + 16, y: sysY + 26, 'class': 'c4-svg-stereo' }, '[Software System]'));
    sg.appendChild(mkSvg('text', { x: sysX + 16, y: sysY + 52, 'class': 'c4-svg-title' }, svgClip(sysName, 40)));
    sg.appendChild(mkSvg('text', { x: sysX + 16, y: sysY + 78, 'class': 'c4-svg-sub' }, svgClip(sysPurpose, 48)));
    var summary = comps.length + ' component' + (comps.length === 1 ? '' : 's') + ' · ' + v.toUpperCase();
    sg.appendChild(mkSvg('text', { x: sysX + 16, y: sysY + 114, 'class': 'c4-svg-meta c4-svg-mono' }, summary));
    svg.appendChild(sg);
    return svg;
  }

  function buildC4ContainerSvg(arch, comps, callers, callerComps) {
    var calX = 24, calW = 220, calH = 68, calGap = 20, calY0 = 56;
    var callersBottom = callers.length ? (calY0 + callers.length * calH + (callers.length - 1) * calGap) : 140;
    var sysX = 430, sysW = 414, sysH = 224;
    var sysY = Math.max(24, Math.round((callersBottom + 24 - sysH) / 2));
    var rightBoxBottom = sysY + sysH;
    var contX = sysX + 24, contY = sysY + 46, contW = sysW - 48, contH = 152;
    var svgW = 870;
    var svgH = Math.max(callersBottom + 24, rightBoxBottom + 24, 272);

    var sysName = fmtVal(arch.system && arch.system.name);
    var contName = fmtVal(arch.container && arch.container.name);
    var contTech = fmtVal(arch.container && arch.container.technology);
    var contPurpose = fmtVal(arch.container && arch.container.purpose);
    var failedCount = comps.filter(function(c) { return String(c.status || '').toLowerCase() === 'failed'; }).length;

    var svg = mkSvg('svg', {
      'class': 'c4-svg',
      role: 'img',
      'aria-label': 'C4 Container diagram for ' + sysName,
      viewBox: '0 0 ' + svgW + ' ' + svgH
    });
    svg.appendChild(mkSvgDefs());

    svg.appendChild(mkSvg('rect', { x: sysX, y: sysY, width: sysW, height: sysH, rx: 10, 'class': 'c4-svg-boundary-sys' }));
    var sysLbl = mkSvg('text', { x: sysX + 14, y: sysY + 24, 'class': 'c4-svg-boundary-lbl' }, '[Software System] ' + svgClip(sysName, 44));
    sysLbl.appendChild(mkSvg('title', null, sysName));
    svg.appendChild(sysLbl);

    callers.forEach(function(cal, idx) {
      var cy = calY0 + idx * (calH + calGap);
      var owned = callerComps[cal] || [];
      var hasFail = owned.some(function(c) { return String(c.status || '').toLowerCase() === 'failed'; });
      var rels = [];
      owned.forEach(function(c) { if (c.relationship && rels.indexOf(c.relationship) < 0) { rels.push(c.relationship); } });
      var relText = rels.length === 1 ? rels[0] : (rels.length > 1 ? (rels[0] + ' (+' + (rels.length - 1) + ')') : 'Uses');
      var fullRel = cal + ' -> ' + contName + ': ' + (rels.join('; ') || 'Uses');

      var sy = cy + Math.round(calH / 2);
      var ty = contY + Math.round(((idx + 1) / (callers.length + 1)) * contH);
      var sx = calX + calW;
      var cx1 = sx + 66;
      var cx2 = contX - 66;
      var edge = mkSvg('path', {
        d: 'M ' + sx + ' ' + sy + ' C ' + cx1 + ' ' + sy + ', ' + cx2 + ' ' + ty + ', ' + (contX - 4) + ' ' + ty,
        'class': 'c4-edge' + (hasFail ? ' c4-edge-fail' : ''),
        'marker-end': hasFail ? 'url(#c4-arrow-fail)' : 'url(#c4-arrow)'
      });
      edge.appendChild(mkSvg('title', null, fullRel));
      svg.appendChild(edge);
      svg.appendChild(mkSvgEdgeLabel(Math.round((sx + contX) / 2) - 10, Math.round((sy + ty) / 2), relText, fullRel, 'middle', hasFail ? 'c4-edge-pill-fail' : ''));

      var cg = mkSvg('g', { 'class': 'c4-svg-caller' });
      cg.appendChild(mkSvg('title', null, 'Caller: ' + cal));
      cg.appendChild(mkSvg('rect', { x: calX, y: cy, width: calW, height: calH, rx: 8 }));
      cg.appendChild(mkSvg('text', { x: calX + 12, y: cy + 22, 'class': 'c4-svg-stereo' }, '[Person / Caller]'));
      cg.appendChild(mkSvg('text', { x: calX + 12, y: cy + 44, 'class': 'c4-svg-title' }, svgClip(cal, 26)));
      svg.appendChild(cg);
    });

    var contG = mkSvg('g', { 'class': 'c4-svg-cont' });
    contG.appendChild(mkSvg('title', null, contName + ' [' + contTech + '] — ' + contPurpose));
    contG.appendChild(mkSvg('rect', { x: contX, y: contY, width: contW, height: contH, rx: 9 }));
    contG.appendChild(mkSvg('text', { x: contX + 14, y: contY + 26, 'class': 'c4-svg-stereo' }, '[Container: ' + svgClip(contTech, 32) + ']'));
    contG.appendChild(mkSvg('text', { x: contX + 14, y: contY + 52, 'class': 'c4-svg-title' }, svgClip(contName, 40)));
    contG.appendChild(mkSvg('text', { x: contX + 14, y: contY + 78, 'class': 'c4-svg-sub' }, svgClip(contPurpose, 48)));
    var contMeta = comps.length + ' component' + (comps.length === 1 ? '' : 's') + ' · ' + failedCount + ' failed';
    contG.appendChild(mkSvg('text', { x: contX + 14, y: contY + 114, 'class': 'c4-svg-meta c4-svg-mono' }, contMeta));
    svg.appendChild(contG);
    return svg;
  }

  function buildC4ComponentsSvg(arch, comps, callers, ownerId, inspectedId) {
    var calX = 24, calW = 210, calH = 64, calGap = 20, calY0 = 96;
    var callersBottom = callers.length ? (calY0 + callers.length * calH + (callers.length - 1) * calGap) : 180;
    var twoCol = comps.length > 6;
    var compW = twoCol ? 260 : 300;
    var compH = 92;
    var compGapY = 22;
    var compGapX = 28;
    var sysX = 344, sysY = 18;
    var contX = 364, contY = 56;
    var compX0 = 384, compY0 = 96;

    var callerPos = {};
    callers.forEach(function(cal, idx) {
      callerPos[cal] = { x: calX, y: calY0 + idx * (calH + calGap), w: calW, h: calH, idx: idx };
    });

    var compPos = {};
    comps.forEach(function(comp, idx) {
      var x = twoCol ? (compX0 + (idx % 2) * (compW + compGapX)) : compX0;
      var y = twoCol ? (compY0 + Math.floor(idx / 2) * (compH + compGapY)) : (compY0 + idx * (compH + compGapY));
      compPos[comp.id] = { x: x, y: y, w: compW, h: compH, idx: idx, comp: comp };
    });

    var gridRight = twoCol ? (compX0 + 2 * compW + compGapX) : (compX0 + compW);
    var numRows = twoCol ? Math.ceil(comps.length / 2) : Math.max(1, comps.length);
    var gridBottom = compY0 + numRows * compH + Math.max(0, numRows - 1) * compGapY;

    var depEdges = [];
    comps.forEach(function(src) {
      (src['depends-on'] || []).forEach(function(dep) {
        if (compPos[dep.target]) {
          depEdges.push({ src: src, dst: compPos[dep.target].comp, rel: dep.relationship || '', targetId: dep.target });
        }
      });
    });

    var laneBaseX = gridRight + 48;
    var maxArcX = gridRight;
    depEdges.forEach(function(de, k) {
      var arcX = laneBaseX + (k % 12) * 26 + Math.floor(k / 12) * 14;
      de.arcX = arcX;
      if (arcX > maxArcX) { maxArcX = arcX; }
    });

    var contRight = depEdges.length ? (maxArcX + 210) : (gridRight + 24);
    var contW = contRight - contX;
    var sysW = contW + 40;
    var svgW = Math.max(880, sysX + sysW + 24);
    var contH = (gridBottom - contY) + 24;
    var sysH = (contY + contH - sysY) + 20;
    var svgH = Math.max(callersBottom + 24, sysY + sysH + 24, 260);

    var sysName = fmtVal(arch.system && arch.system.name);
    var contName = fmtVal(arch.container && arch.container.name);
    var contTech = fmtVal(arch.container && arch.container.technology);

    var svg = mkSvg('svg', {
      'class': 'c4-svg',
      role: 'img',
      'aria-label': 'C4 Components diagram for ' + sysName,
      viewBox: '0 0 ' + svgW + ' ' + svgH
    });
    svg.appendChild(mkSvgDefs());

    svg.appendChild(mkSvg('rect', { x: sysX, y: sysY, width: sysW, height: sysH, rx: 10, 'class': 'c4-svg-boundary-sys' }));
    var sysLbl = mkSvg('text', { x: sysX + 14, y: sysY + 24, 'class': 'c4-svg-boundary-lbl' }, '[Software System] ' + svgClip(sysName, 56));
    sysLbl.appendChild(mkSvg('title', null, sysName));
    svg.appendChild(sysLbl);

    svg.appendChild(mkSvg('rect', { x: contX, y: contY, width: contW, height: contH, rx: 9, 'class': 'c4-svg-boundary-cont' }));
    var contLbl = mkSvg('text', { x: contX + 14, y: contY + 24, 'class': 'c4-svg-boundary-lbl' }, '[Container: ' + svgClip(contTech, 28) + '] ' + svgClip(contName, 44));
    contLbl.appendChild(mkSvg('title', null, contName + ' [' + contTech + ']'));
    svg.appendChild(contLbl);

    // Caller -> Component solid Bezier edges
    comps.forEach(function(comp, idx) {
      var cp = callerPos[comp.caller];
      var dp = compPos[comp.id];
      if (!cp || !dp) { return; }
      var st = String(comp.status || 'healthy').toLowerCase();
      var isAlert = (st === 'failed' || comp.id === inspectedId || comp.id === ownerId);
      var sx = cp.x + cp.w;
      var sy = cp.y + Math.round(cp.h / 2) + ((idx % 3) - 1) * 8;
      var dx = dp.x - 4;
      var dy = dp.y + Math.round(dp.h / 2);
      var midX = Math.round((sx + dx) / 2);
      var fullRel = comp.caller + ' -> ' + comp.name + ': ' + (comp.relationship || 'Uses');
      var path = mkSvg('path', {
        d: 'M ' + sx + ' ' + sy + ' C ' + (sx + 60) + ' ' + sy + ', ' + (dx - 60) + ' ' + dy + ', ' + dx + ' ' + dy,
        'class': 'c4-edge' + (isAlert ? ' c4-edge-fail' : '') + (comp.id === inspectedId ? ' c4-edge-highlight' : ''),
        'marker-end': isAlert ? 'url(#c4-arrow-fail)' : 'url(#c4-arrow)'
      });
      path.appendChild(mkSvg('title', null, fullRel));
      svg.appendChild(path);
      svg.appendChild(mkSvgEdgeLabel(midX - 8, Math.round((sy + dy) / 2), comp.relationship || '', fullRel, 'middle', isAlert ? 'c4-edge-pill-fail' : ''));
    });

    // Inter-Component :depends-on dashed right-lane Bezier edges
    depEdges.forEach(function(de, k) {
      var sp = compPos[de.src.id];
      var dp = compPos[de.dst.id];
      if (!sp || !dp) { return; }
      var srcSt = String(de.src.status || 'healthy').toLowerCase();
      var dstSt = String(de.dst.status || 'healthy').toLowerCase();
      var isHi = (de.src.id === inspectedId || de.dst.id === inspectedId || de.src.id === ownerId || de.dst.id === ownerId || srcSt === 'failed' || dstSt === 'failed');
      var yJitter = ((k % 5) - 2) * 6;
      var sx = sp.x + sp.w;
      var sy = sp.y + Math.round(sp.h * 0.42) + yJitter;
      var dx = dp.x + dp.w + 4;
      var dy = dp.y + Math.round(dp.h * 0.62) + yJitter;
      var arcX = de.arcX;
      var fullRel = de.src.name + ' -> ' + de.dst.name + ': ' + de.rel;
      var path = mkSvg('path', {
        d: 'M ' + sx + ' ' + sy + ' C ' + arcX + ' ' + sy + ', ' + arcX + ' ' + dy + ', ' + dx + ' ' + dy,
        'class': 'c4-edge c4-edge-dep' + (isHi ? ' c4-edge-fail c4-edge-highlight' : ''),
        'stroke-dasharray': '6 4',
        'marker-end': isHi ? 'url(#c4-arrow-fail)' : 'url(#c4-arrow-dep)'
      });
      path.appendChild(mkSvg('title', null, fullRel));
      svg.appendChild(path);
      var mx = Math.round(0.125 * (sx + dx) + 0.75 * arcX);
      var my = Math.round((sy + dy) / 2);
      svg.appendChild(mkSvgEdgeLabel(mx + 6, my, de.rel, fullRel, 'start', isHi ? 'c4-edge-pill-fail' : 'c4-edge-pill-dep'));
    });

    // Caller boxes
    callers.forEach(function(cal) {
      var cp = callerPos[cal];
      var cg = mkSvg('g', { 'class': 'c4-svg-caller' });
      cg.appendChild(mkSvg('title', null, 'Caller: ' + cal));
      cg.appendChild(mkSvg('rect', { x: cp.x, y: cp.y, width: cp.w, height: cp.h, rx: 8 }));
      cg.appendChild(mkSvg('text', { x: cp.x + 12, y: cp.y + 22, 'class': 'c4-svg-stereo' }, '[Person / Caller]'));
      cg.appendChild(mkSvg('text', { x: cp.x + 12, y: cp.y + 44, 'class': 'c4-svg-title' }, svgClip(cal, 24)));
      svg.appendChild(cg);
    });

    // Clickable SVG Component nodes
    comps.forEach(function(comp) {
      var p = compPos[comp.id];
      var st = String(comp.status || 'healthy').toLowerCase();
      var isOwner = (ownerId === comp.id);
      var isSel = (state.selectedCompId === comp.id);
      var cls = 'c4-node c4-comp-node status-' + st + (isOwner ? ' active-owner' : '') + (isSel ? ' selected' : '');
      var g = mkSvg('g', {
        'class': cls,
        role: 'button',
        tabindex: '0',
        'data-comp-id': comp.id,
        'aria-label': comp.name + ' (' + comp.id + ') status ' + st
      });
      var tip = comp.name + ' (' + comp.id + ') [' + st.toUpperCase() + ']\nPurpose: ' + (comp.purpose || '') + '\nCaller: ' + (comp.caller || '') + ' -> ' + (comp.relationship || '') + '\nCode: ' + fmtCode(comp.code);
      g.appendChild(mkSvg('title', null, tip));
      g.appendChild(mkSvg('rect', { x: p.x, y: p.y, width: p.w, height: p.h, rx: 8, 'class': 'c4-node-rect' }));
      g.appendChild(mkSvg('text', { x: p.x + 12, y: p.y + 20, 'class': 'c4-svg-stereo' }, '[Component]'));
      var stCls = st === 'failed' ? 'c4-svg-status-fail' : (st === 'deferred' ? 'c4-svg-status-defer' : 'c4-svg-status-ok');
      g.appendChild(mkSvg('text', { x: p.x + p.w - 12, y: p.y + 20, 'text-anchor': 'end', 'class': stCls + ' c4-svg-mono' }, st.toUpperCase()));
      g.appendChild(mkSvg('text', { x: p.x + 12, y: p.y + 42, 'class': 'c4-svg-title' }, svgClip(comp.name, twoCol ? 28 : 34)));
      g.appendChild(mkSvg('text', { x: p.x + 12, y: p.y + 59, 'class': 'c4-svg-meta c4-svg-mono' }, svgClip('(' + comp.id + ')', twoCol ? 32 : 38)));
      var inpCount = (comp.inputs || []).length;
      var metaStr = inpCount + ' input' + (inpCount === 1 ? '' : 's') + (comp.code ? (' · ' + fmtCode(comp.code)) : '');
      g.appendChild(mkSvg('text', { x: p.x + 12, y: p.y + 78, 'class': 'c4-svg-meta c4-svg-mono' }, svgClip(metaStr, twoCol ? 34 : 42)));
      g.addEventListener('click', function() { selectComponent(comp.id); });
      g.addEventListener('keydown', function(ev) {
        if (ev.key === 'Enter' || ev.key === ' ') { ev.preventDefault(); selectComponent(comp.id); }
      });
      svg.appendChild(g);
    });

    return svg;
  }

  function renderC4Inspector(stage, comps, ownerId, inspectedId) {
    if (!inspectedId) { return; }
    var comp = null;
    comps.forEach(function(c) { if (c.id === inspectedId) { comp = c; } });
    if (!comp) { return; }

    var insp = mk('div', 'c4-inspector');
    var head = mk('div', 'c4-inspector-head');
    var left = mk('div', 'chips');
    left.appendChild(mk('span', 'c4-inspector-title', comp.name + ' (' + comp.id + ')'));
    var st = String(comp.status || 'healthy').toLowerCase();
    left.appendChild(mk('span', 'chip ' + (st === 'failed' ? 'chip-fail' : (st === 'deferred' ? 'chip-defer' : 'chip-ok')), st.toUpperCase()));
    if (state.selectedCompId === comp.id) { left.appendChild(mk('span', 'chip', 'Selected')); }
    if (ownerId === comp.id) { left.appendChild(mk('span', 'chip chip-inject', 'Active Replay Owner')); }
    head.appendChild(left);
    if (state.selectedCompId) {
      var clrBtn = mk('button', null, 'Clear Selection');
      clrBtn.addEventListener('click', function() { state.selectedCompId = null; render(); });
      head.appendChild(clrBtn);
    }
    insp.appendChild(head);

    var grid = mk('div', 'c4-inspector-grid');
    var d1 = mk('div');
    d1.appendChild(mk('div', 'c4-inspector-label', 'Purpose'));
    d1.appendChild(mk('div', null, comp.purpose || '—'));
    grid.appendChild(d1);

    var d2 = mk('div');
    d2.appendChild(mk('div', 'c4-inspector-label', 'Caller & Relationship'));
    d2.appendChild(mk('div', null, (comp.caller || '—') + ' -> ' + (comp.relationship || '—')));
    grid.appendChild(d2);

    var d3 = mk('div');
    d3.appendChild(mk('div', 'c4-inspector-label', 'Code Pointer'));
    d3.appendChild(mk('div', 'mono', fmtCode(comp.code)));
    grid.appendChild(d3);

    var d4 = mk('div');
    d4.appendChild(mk('div', 'c4-inspector-label', 'Owned Inputs'));
    var iChips = mk('div', 'chips');
    (comp.inputs || []).forEach(function(inp) { iChips.appendChild(mk('span', 'chip mono', inp)); });
    d4.appendChild(iChips);
    grid.appendChild(d4);

    var outDeps = comp['depends-on'] || [];
    var d5 = mk('div');
    d5.appendChild(mk('div', 'c4-inspector-label', 'Depends On (' + outDeps.length + ')'));
    if (outDeps.length) {
      var oChips = mk('div', 'chips');
      outDeps.forEach(function(dep) {
        var lbl = dep.target + (dep['target-name'] ? (' (' + dep['target-name'] + ')') : '') + ': ' + dep.relationship;
        var b = mk('button', 'c4-dep-btn', lbl);
        b.addEventListener('click', function() { selectComponent(dep.target); });
        oChips.appendChild(b);
      });
      d5.appendChild(oChips);
    } else {
      d5.appendChild(mk('span', 'muted', 'None declared'));
    }
    grid.appendChild(d5);

    var incoming = [];
    comps.forEach(function(other) {
      (other['depends-on'] || []).forEach(function(dep) {
        if (dep.target === comp.id) { incoming.push({ src: other, rel: dep.relationship }); }
      });
    });
    var d6 = mk('div');
    d6.appendChild(mk('div', 'c4-inspector-label', 'Incoming Dependents (' + incoming.length + ')'));
    if (incoming.length) {
      var inChips = mk('div', 'chips');
      incoming.forEach(function(item) {
        var lbl = item.src.id + ' (' + item.src.name + '): ' + item.rel;
        var b = mk('button', 'c4-dep-btn', lbl);
        b.addEventListener('click', function() { selectComponent(item.src.id); });
        inChips.appendChild(b);
      });
      d6.appendChild(inChips);
    } else {
      d6.appendChild(mk('span', 'muted', 'None'));
    }
    grid.appendChild(d6);

    insp.appendChild(grid);
    stage.appendChild(insp);
  }

  function renderC4(root) {
    var arch = data.architecture;
    if (!arch) { return; }
    var sec = mk('section', 'panel');
    var head = mk('div', 'panel-head');
    head.appendChild(mk('h2', null, 'C4 Architecture & Component Ownership'));
    var btns = mk('div', 'btn-row');
    ['context', 'container', 'components'].forEach(function(mode) {
      var b = mk('button', state.c4View === mode ? 'active' : '', mode.charAt(0).toUpperCase() + mode.slice(1));
      b.addEventListener('click', function() { state.c4View = mode; render(); });
      btns.appendChild(b);
    });
    head.appendChild(btns);
    sec.appendChild(head);

    var stage = mk('div', 'c4-stage');
    var comps = data.components || [];
    var callersSeen = {};
    var callers = [];
    var callerComps = {};
    comps.forEach(function(c) {
      if (c.caller) {
        if (!callersSeen[c.caller]) {
          callersSeen[c.caller] = true;
          callers.push(c.caller);
          callerComps[c.caller] = [];
        }
        callerComps[c.caller].push(c);
      }
    });

    var ownerId = activeStepOwnerId();
    var inspectedId = state.selectedCompId || ownerId;

    var svgWrap = mk('div', 'c4-svg-wrap');
    if (state.c4View === 'context') {
      svgWrap.appendChild(buildC4ContextSvg(arch, comps, callers, callerComps));
    } else if (state.c4View === 'container') {
      svgWrap.appendChild(buildC4ContainerSvg(arch, comps, callers, callerComps));
    } else {
      svgWrap.appendChild(buildC4ComponentsSvg(arch, comps, callers, ownerId, inspectedId));
    }
    stage.appendChild(svgWrap);

    var legend = mk('div', 'c4-svg-legend');
    var l1 = mk('span', 'c4-legend-item'); l1.appendChild(mk('span', 'c4-legend-swatch')); l1.appendChild(mk('span', null, 'Caller relationship')); legend.appendChild(l1);
    var l2 = mk('span', 'c4-legend-item'); l2.appendChild(mk('span', 'c4-legend-swatch c4-legend-swatch-dep')); l2.appendChild(mk('span', null, 'Component :depends-on')); legend.appendChild(l2);
    var l3 = mk('span', 'c4-legend-item'); l3.appendChild(mk('span', 'c4-legend-swatch c4-legend-swatch-fail')); l3.appendChild(mk('span', null, 'Failed / active-owner / selected path')); legend.appendChild(l3);
    stage.appendChild(legend);

    renderC4Inspector(stage, comps, ownerId, inspectedId);

    if (state.c4View === 'components') {
      var cards = mk('div', 'c4-cards');
      comps.forEach(function(comp) {
        var st = String(comp.status || 'healthy').toLowerCase();
        var cls = 'c4-card status-' + st + (ownerId === comp.id ? ' active-owner' : '') + (state.selectedCompId === comp.id ? ' selected' : '');
        var card = mk('button', cls);
        card.addEventListener('click', function() { selectComponent(comp.id); });
        card.appendChild(mk('div', 'c4-card-title', comp.name + ' (' + comp.id + ')'));
        card.appendChild(mk('div', 'c4-card-sub', comp.caller + ' -> ' + comp.relationship));
        var stChip = mk('span', 'chip ' + (st === 'failed' ? 'chip-fail' : (st === 'deferred' ? 'chip-defer' : 'chip-ok')), st.toUpperCase());
        var topChips = mk('div', 'chips');
        topChips.appendChild(stChip);
        (comp.inputs || []).forEach(function(inp) { topChips.appendChild(mk('span', 'chip mono', inp)); });
        (comp['depends-on'] || []).forEach(function(dep) { topChips.appendChild(mk('span', 'chip chip-dep mono', '-> ' + dep.target)); });
        card.appendChild(topChips);
        if (comp.code) { card.appendChild(mk('div', 'c4-card-sub mono', fmtCode(comp.code))); }
        cards.appendChild(card);
      });
      stage.appendChild(cards);
    }

    sec.appendChild(stage);
    root.appendChild(sec);
  }

  function renderFailurePlayer(root) {
    var fails = data.failures || [];
    var sec = mk('section', 'panel');
    sec.appendChild(mk('h2', null, 'Shortest Witnessed Disagreement Replay'));
    if (!fails.length) {
      sec.appendChild(mk('p', 'muted', 'No violated obligations in this evaluation. All declared operations and C4 components are inspectable above.'));
      root.appendChild(sec);
      return;
    }

    var grid = mk('div', 'grid2');
    var sidebar = mk('div');
    sidebar.appendChild(mk('h3', null, 'Violated Obligations (' + fails.length + ')'));
    var list = mk('div', 'fail-list');
    fails.forEach(function(f, idx) {
      var btn = mk('button', 'fail-item' + (idx === state.failIdx ? ' selected' : ''));
      btn.addEventListener('click', function() {
        stopPlay();
        state.selectedCompId = null;
        state.failIdx = idx;
        state.stepIdx = 0;
        render();
      });
      btn.appendChild(mk('div', 'c4-card-title mono', f['obligation-id'] + ' · ' + f['obligation-kind']));
      var sub = mk('div', 'chips');
      sub.appendChild(mk('span', 'chip chip-fail', f.reason));
      if (f.component && f.component.id) { sub.appendChild(mk('span', 'chip', f.component.id)); }
      if (f['fault-context']) { sub.appendChild(mk('span', 'chip chip-inject', f['fault-context']['fault-kind'])); }
      btn.appendChild(sub);
      list.appendChild(btn);
    });
    sidebar.appendChild(list);
    grid.appendChild(sidebar);

    var main = mk('div');
    var f = activeFailure();
    var steps = f['shortest-replay'] || [];
    if (f['unreachable-from-initial?']) {
      main.appendChild(mk('div', 'warn-banner', 'Unreachable from initial state: showing direct 1-step transition disagreement at the failing state/input pair.'));
    }
    if (f['fault-context']) {
      var fc = f['fault-context'];
      var fBadge = mk('div', 'chips');
      fBadge.appendChild(mk('span', 'chip chip-inject', 'FAULT: ' + fc['fault-kind']));
      fBadge.appendChild(mk('span', 'chip', 'scenario: ' + fc['scenario-id']));
      fBadge.appendChild(mk('span', 'chip', 'mode: ' + fc.mode));
      fBadge.appendChild(mk('span', 'chip', 'variant: ' + fc.variant));
      fBadge.appendChild(mk('span', 'chip chip-inject', 'inject-at: step ' + fc['inject-at']));
      main.appendChild(fBadge);
    }

    if (steps.length) {
      if (state.stepIdx < 0 || state.stepIdx >= steps.length) { state.stepIdx = steps.length - 1; }
      var st = steps[state.stepIdx];

      var ctrl = mk('div', 'panel-head');
      var bRow = mk('div', 'btn-row');
      var bPrev = mk('button', null, 'Prev');
      bPrev.disabled = state.stepIdx <= 0;
      bPrev.addEventListener('click', function() { stopPlay(); state.selectedCompId = null; state.stepIdx = Math.max(0, state.stepIdx - 1); render(); });
      var bPlay = mk('button', state.playing ? 'active' : '', state.playing ? 'Pause' : 'Play');
      bPlay.addEventListener('click', function() {
        if (state.playing) { stopPlay(); render(); return; }
        state.selectedCompId = null;
        state.playing = true;
        if (state.stepIdx >= steps.length - 1) { state.stepIdx = 0; }
        render();
        state.timer = setInterval(function() {
          var curF = activeFailure();
          var curS = curF ? (curF['shortest-replay'] || []) : [];
          if (state.stepIdx < curS.length - 1) {
            state.selectedCompId = null;
            state.stepIdx += 1;
            render();
          } else {
            stopPlay();
            render();
          }
        }, 900);
      });
      var bNext = mk('button', null, 'Next');
      bNext.disabled = state.stepIdx >= steps.length - 1;
      bNext.addEventListener('click', function() { stopPlay(); state.selectedCompId = null; state.stepIdx = Math.min(steps.length - 1, state.stepIdx + 1); render(); });
      var bReset = mk('button', null, 'Reset');
      bReset.addEventListener('click', function() { stopPlay(); state.selectedCompId = null; state.stepIdx = 0; render(); });
      var bFail = mk('button', null, 'Jump to Disagreement');
      bFail.addEventListener('click', function() { stopPlay(); state.selectedCompId = null; state.stepIdx = steps.length - 1; render(); });
      bRow.appendChild(bPrev); bRow.appendChild(bPlay); bRow.appendChild(bNext); bRow.appendChild(bReset); bRow.appendChild(bFail);
      ctrl.appendChild(bRow);
      ctrl.appendChild(mk('span', 'mono', 'Step ' + st.step + ' of ' + steps.length));
      main.appendChild(ctrl);

      var scrub = document.createElement('input');
      scrub.type = 'range';
      scrub.min = '0';
      scrub.max = String(steps.length - 1);
      scrub.value = String(state.stepIdx);
      scrub.className = 'scrubber';
      scrub.addEventListener('input', function() { stopPlay(); state.selectedCompId = null; state.stepIdx = Number(scrub.value); render(); });
      main.appendChild(scrub);

      var badges = mk('div', 'chips');
      badges.appendChild(mk('span', 'chip mono', 'before: ' + st.before));
      badges.appendChild(mk('span', 'chip mono', 'input: ' + st.input));
      if (st['injected?']) { badges.appendChild(mk('span', 'chip chip-inject', 'INJECTED FAULT STEP')); }
      if (st['forbidden-matched?']) { badges.appendChild(mk('span', 'chip chip-fail', 'FORBIDDEN TRACE MATCHED')); }
      if (st['mismatch?']) { badges.appendChild(mk('span', 'chip chip-fail', 'MISMATCH')); }
      else { badges.appendChild(mk('span', 'chip chip-ok', 'MATCH')); }
      main.appendChild(badges);

      var diff = mk('div', 'diff-grid');
      var expBox = mk('div', 'diff-box');
      expBox.appendChild(mk('h3', null, 'Expected (Declared Contract)'));
      var r1 = mk('div', 'diff-row'); r1.appendChild(mk('span', 'muted', 'Reply')); r1.appendChild(mk('span', 'mono diff-val-good', fmtVal(st['expected-reply']))); expBox.appendChild(r1);
      var r2 = mk('div', 'diff-row'); r2.appendChild(mk('span', 'muted', 'Next state')); r2.appendChild(mk('span', 'mono diff-val-good', fmtVal(st['expected-next']))); expBox.appendChild(r2);
      if (st['expected-effects'] !== undefined) {
        var r3 = mk('div', 'diff-row'); r3.appendChild(mk('span', 'muted', 'Effects')); r3.appendChild(mk('span', 'mono diff-val-good', fmtVal(st['expected-effects']))); expBox.appendChild(r3);
      }
      if (st['concrete-before'] !== undefined) {
        var rc1 = mk('div', 'diff-row'); rc1.appendChild(mk('span', 'muted', 'Concrete before')); rc1.appendChild(mk('span', 'mono', fmtVal(st['concrete-before']))); expBox.appendChild(rc1);
      }
      diff.appendChild(expBox);

      var actBox = mk('div', 'diff-box' + (st['mismatch?'] ? ' mismatch' : ''));
      actBox.appendChild(mk('h3', null, 'Actual (Observed Candidate)'));
      var repBad = st['actual-reply'] !== st['expected-reply'];
      var nxtBad = st['actual-next'] !== st['expected-next'];
      var a1 = mk('div', 'diff-row'); a1.appendChild(mk('span', 'muted', 'Reply')); a1.appendChild(mk('span', 'mono ' + (repBad ? 'diff-val-bad' : 'diff-val-good'), fmtVal(st['actual-reply']))); actBox.appendChild(a1);
      var a2 = mk('div', 'diff-row'); a2.appendChild(mk('span', 'muted', 'Next state')); a2.appendChild(mk('span', 'mono ' + (nxtBad ? 'diff-val-bad' : 'diff-val-good'), fmtVal(st['actual-next']))); actBox.appendChild(a2);
      if (st['actual-effects'] !== undefined) {
        var effBad = JSON.stringify(st['actual-effects']) !== JSON.stringify(st['expected-effects']);
        var a3 = mk('div', 'diff-row'); a3.appendChild(mk('span', 'muted', 'Effects')); a3.appendChild(mk('span', 'mono ' + (effBad ? 'diff-val-bad' : 'diff-val-good'), fmtVal(st['actual-effects']))); actBox.appendChild(a3);
      }
      if (st['concrete-after'] !== undefined) {
        var rc2 = mk('div', 'diff-row'); rc2.appendChild(mk('span', 'muted', 'Concrete after')); rc2.appendChild(mk('span', 'mono', fmtVal(st['concrete-after']))); actBox.appendChild(rc2);
      }
      diff.appendChild(actBox);
      main.appendChild(diff);

      var tbl = mk('table');
      var thead = mk('thead');
      var thr = mk('tr');
      ['Step', 'Before', 'Input', 'Expected', 'Actual', 'Status'].forEach(function(h) { thr.appendChild(mk('th', null, h)); });
      thead.appendChild(thr);
      tbl.appendChild(thead);
      var tbody = mk('tbody');
      steps.forEach(function(row, idx) {
        var tr = mk('tr', 'step-row' + (idx === state.stepIdx ? ' step-active' : '') + (row['mismatch?'] ? ' step-mismatch' : ''));
        tr.addEventListener('click', function() { stopPlay(); state.selectedCompId = null; state.stepIdx = idx; render(); });
        tr.appendChild(mk('td', 'mono', row.step));
        tr.appendChild(mk('td', 'mono', row.before));
        tr.appendChild(mk('td', 'mono', row.input));
        var expTxt = row['expected-reply'] + ' -> ' + row['expected-next'] + (row['expected-effects'] !== undefined ? ' ' + fmtVal(row['expected-effects']) : '');
        var actTxt = row['actual-reply'] + ' -> ' + row['actual-next'] + (row['actual-effects'] !== undefined ? ' ' + fmtVal(row['actual-effects']) : '');
        tr.appendChild(mk('td', 'mono', expTxt));
        tr.appendChild(mk('td', 'mono', actTxt));
        var statusTd = mk('td');
        if (row['injected?']) { statusTd.appendChild(mk('span', 'chip chip-inject', 'INJECT')); }
        if (row['mismatch?']) { statusTd.appendChild(mk('span', 'chip chip-fail', 'MISMATCH')); }
        else if (!row['injected?']) { statusTd.appendChild(mk('span', 'chip chip-ok', 'OK')); }
        tr.appendChild(statusTd);
        tbody.appendChild(tr);
      });
      tbl.appendChild(tbody);
      main.appendChild(tbl);
    } else {
      var box = mk('div', 'diff-box mismatch');
      if (f['failed-rule']) {
        box.appendChild(mk('div', 'mono', 'Failed rule: ' + fmtVal(f['failed-rule'])));
        box.appendChild(mk('div', 'mono', 'Witness: ' + fmtVal(f.witness)));
      } else if (f['failed-declarations'] && f['failed-declarations'].length) {
        f['failed-declarations'].forEach(function(fd) {
          box.appendChild(mk('div', 'mono', 'Declaration ' + fmtVal(fd.declaration) + ': ' + fmtVal(fd.reason) + ' ' + fmtVal(fd.model)));
        });
      } else {
        box.appendChild(mk('div', 'mono', 'Expected: ' + fmtVal(f.expected)));
        box.appendChild(mk('div', 'mono', 'Actual: ' + fmtVal(f.actual)));
      }
      main.appendChild(box);
    }

    var compSec = mk('div');
    compSec.appendChild(mk('h3', null, 'Responsible Component & Code Pointer'));
    if (f.component) {
      var cLoc = mk('div', 'code-loc');
      cLoc.textContent = f.component.name + ' (' + f.component.id + ') · caller: ' + f.component.caller + ' (' + f.component.relationship + ') | Code: ' + fmtCode(f.component.code);
      compSec.appendChild(cLoc);
    } else {
      compSec.appendChild(mk('p', 'muted', 'No C4 component mapped to this failure.'));
    }
    var affReqs = f['affected-requirements'] || [];
    var relObs = f['related-obligations'] || [];
    if (affReqs.length || relObs.length) {
      var relChips = mk('div', 'chips');
      affReqs.forEach(function(r) { relChips.appendChild(mk('span', 'chip', 'req: ' + r)); });
      relObs.forEach(function(o) { relChips.appendChild(mk('span', 'chip', 'related ob: ' + o)); });
      compSec.appendChild(relChips);
    }
    var drules = f['declared-rules'] || [];
    if (drules.length) {
      compSec.appendChild(mk('h3', null, 'Declared Rules for Failing Input (' + fmtVal(f['failing-input']) + ')'));
      var rtbl = mk('table');
      var rth = mk('thead');
      var rtr = mk('tr');
      ['State', 'Input', 'Reply', 'Next', 'Effects'].forEach(function(h) { rtr.appendChild(mk('th', null, h)); });
      rth.appendChild(rtr);
      rtbl.appendChild(rth);
      var rtb = mk('tbody');
      drules.forEach(function(row) {
        var tr = mk('tr');
        tr.appendChild(mk('td', 'mono', row[0]));
        tr.appendChild(mk('td', 'mono', row[1]));
        tr.appendChild(mk('td', 'mono', row[2]));
        tr.appendChild(mk('td', 'mono', row[3]));
        tr.appendChild(mk('td', 'mono', row.length > 4 ? fmtVal(row[4]) : '—'));
        rtb.appendChild(tr);
      });
      rtbl.appendChild(rtb);
      compSec.appendChild(rtbl);
    }
    main.appendChild(compSec);
    grid.appendChild(main);
    sec.appendChild(grid);
    root.appendChild(sec);
  }

  function renderFaultCampaigns(root) {
    var camps = data['fault-campaigns'] || [];
    if (!camps.length) { return; }
    var sec = mk('section', 'panel');
    sec.appendChild(mk('h2', null, 'Fault-Injection Campaigns'));
    camps.forEach(function(c) {
      sec.appendChild(mk('h3', 'mono', c['obligation-id'] + ' (model: ' + c.model + ') — ' + String(c.truth || '').toUpperCase() + ' · ' + fmtVal(c.reason)));
      var summary = mk('div', 'chips');
      summary.appendChild(mk('span', 'chip', 'Runs: ' + c.observed + '/' + c.expected));
      summary.appendChild(mk('span', 'chip', 'Detected: ' + c.detected + '/' + c['expected-detect']));
      summary.appendChild(mk('span', 'chip', 'Tolerated: ' + c.tolerated + '/' + c['expected-tolerate']));
      if (c['require-component-coverage?']) { summary.appendChild(mk('span', 'chip chip-ok', 'component-coverage required')); }
      sec.appendChild(summary);
      var tbl = mk('table');
      var thead = mk('thead');
      var thr = mk('tr');
      ['Scenario', 'Fault Kind', 'Mode', 'Inject At', 'Component', 'Status'].forEach(function(h) { thr.appendChild(mk('th', null, h)); });
      thead.appendChild(thr);
      tbl.appendChild(thead);
      var tbody = mk('tbody');
      (c.scenarios || []).forEach(function(sc) {
        var tr = mk('tr');
        tr.appendChild(mk('td', 'mono', sc.id));
        tr.appendChild(mk('td', 'mono', sc['fault-kind']));
        tr.appendChild(mk('td', 'mono', sc.mode));
        tr.appendChild(mk('td', 'mono', sc['inject-at']));
        tr.appendChild(mk('td', 'mono', sc.component || '—'));
        var st = String(sc.status || '');
        var cls = (st === 'detected' || st === 'tolerated') ? 'chip chip-ok' : ((st === 'missing' || st === 'no-baseline') ? 'chip chip-defer' : 'chip chip-fail');
        var td = mk('td'); td.appendChild(mk('span', cls, st)); tr.appendChild(td);
        tbody.appendChild(tr);
      });
      tbl.appendChild(tbody);
      sec.appendChild(tbl);
    });
    root.appendChild(sec);
  }

  function renderObligations(root) {
    var obs = data.obligations || [];
    var sec = mk('section', 'panel');
    sec.appendChild(mk('h2', null, 'All Obligations (' + obs.length + ')'));
    var tbl = mk('table');
    var thead = mk('thead');
    var thr = mk('tr');
    ['ID', 'Kind', 'Truth', 'Reason', 'Evidence Class', 'Bounded'].forEach(function(h) { thr.appendChild(mk('th', null, h)); });
    thead.appendChild(thr);
    tbl.appendChild(thead);
    var tbody = mk('tbody');
    obs.forEach(function(o) {
      var tr = mk('tr');
      tr.appendChild(mk('td', 'mono', o['obligation/id']));
      tr.appendChild(mk('td', 'mono', o['obligation/kind']));
      var trVal = String(o['obligation/truth'] || '');
      var td = mk('td');
      td.appendChild(mk('span', 'chip ' + (trVal === 'satisfied' ? 'chip-ok' : (trVal === 'violated' ? 'chip-fail' : 'chip-defer')), trVal));
      tr.appendChild(td);
      tr.appendChild(mk('td', 'mono', o['obligation/reason']));
      tr.appendChild(mk('td', 'mono', o['obligation/evidence-class']));
      tr.appendChild(mk('td', 'mono', o['obligation/bounded?'] ? 'bounded' : 'unbounded-within-model'));
      tbody.appendChild(tr);
    });
    tbl.appendChild(tbody);
    sec.appendChild(tbl);
    root.appendChild(sec);
  }

  function render() {
    clear(app);
    renderHeader(app);
    renderC4(app);
    renderFailurePlayer(app);
    renderFaultCampaigns(app);
    renderObligations(app);
  }

  render();
})();")

(defun svg-clip (text max-len)
  "Clip raw string TEXT to at most MAX-LEN characters before HTML escaping."
  (let ((s (if (stringp text) text (label text))))
    (if (> (length s) max-len)
        (concatenate 'string (subseq s 0 (max 0 (- max-len 3))) "...")
        s)))

(defun format-code-pointer-plain (code-map)
  "Return an unescaped plain-text code pointer string, or NIL if absent."
  (when (axv:ax-map-p code-map)
    (let ((file (field code-map "file"))
          (sym (field code-map "symbol"))
          (lines (field code-map "lines")))
      (format nil "~A~A~A"
              (if file (label file) "")
              (if lines (format nil ":~A" (label lines)) "")
              (if sym (format nil " (~A)" (label sym)) "")))))

(defun write-noscript-svg-defs (out)
  (format out "<defs>")
  (format out "<marker id=\"c4-ns-arrow\" viewBox=\"0 0 10 10\" refX=\"9\" refY=\"5\" markerWidth=\"7\" markerHeight=\"7\" orient=\"auto-start-reverse\"><path d=\"M 0 1 L 10 5 L 0 9 z\" fill=\"#60a5fa\"/></marker>")
  (format out "<marker id=\"c4-ns-arrow-dep\" viewBox=\"0 0 10 10\" refX=\"9\" refY=\"5\" markerWidth=\"7\" markerHeight=\"7\" orient=\"auto-start-reverse\"><path d=\"M 0 1 L 10 5 L 0 9 z\" fill=\"#a78bfa\"/></marker>")
  (format out "<marker id=\"c4-ns-arrow-fail\" viewBox=\"0 0 10 10\" refX=\"9\" refY=\"5\" markerWidth=\"7\" markerHeight=\"7\" orient=\"auto-start-reverse\"><path d=\"M 0 1 L 10 5 L 0 9 z\" fill=\"#f87171\"/></marker>")
  (format out "</defs>~%"))

(defun write-noscript-edge-label (out x y raw-text full-title anchor pill-cls)
  (let* ((clipped (svg-clip raw-text 28))
         (w (max 46 (round (+ (* (length clipped) 6.3d0) 14))))
         (h 18)
         (rx (if (string= anchor "start") x (round (- x (/ w 2)))))
         (ry (round (- y (/ h 2))))
         (tx (if (string= anchor "start") (+ rx 7) x)))
    (format out "<g class=\"c4-edge-lbl-g\"><title>~A</title><rect x=\"~D\" y=\"~D\" width=\"~D\" height=\"~D\" rx=\"4\" class=\"c4-edge-pill~A\"/><text x=\"~D\" y=\"~D\" text-anchor=\"~A\" class=\"c4-svg-edge-lbl\">~A</text></g>~%"
            (html-escape (or full-title raw-text))
            rx ry w h
            (if (and pill-cls (plusp (length pill-cls))) (concatenate 'string " " pill-cls) "")
            tx (+ ry 13) anchor
            (html-escape clipped))))

(defun render-noscript-c4-svg (out proj)
  "Emit a deterministic, strictly html-escaped static HTML5 <svg> C4 diagram inside <noscript>."
  (let ((arch (field proj "architecture")))
    (when (axv:ax-map-p arch)
      (let* ((sys (field arch "system"))
             (cont (field arch "container"))
             (sys-name (label (field sys "name")))
             (cont-name (label (field cont "name")))
             (cont-tech (label (field cont "technology")))
             (cont-purpose (label (field cont "purpose")))
             (comps (items (field proj "components")))
             (n-comps (length comps))
             (caller-seen (make-hash-table :test #'equal))
             (callers nil))
        (dolist (comp comps)
          (let ((cstr (label (field comp "caller"))))
            (unless (gethash cstr caller-seen)
              (setf (gethash cstr caller-seen) t)
              (push cstr callers))))
        (setf callers (nreverse callers))
        (format out "<section class=\"panel c4-noscript-panel\"><h2>C4 Architecture (Static Fallback)</h2><div class=\"c4-svg-wrap\">~%")
        (if (<= n-comps 16)
            (let* ((cal-x 24) (cal-w 210) (cal-h 64) (cal-gap 20) (cal-y0 96)
                   (n-callers (length callers))
                   (callers-bottom (if (plusp n-callers)
                                       (+ cal-y0 (* n-callers cal-h) (* (1- n-callers) cal-gap))
                                       180))
                   (comp-x 384) (comp-y0 96) (comp-w 300) (comp-h 88) (comp-gap 20)
                   (sys-x 344) (sys-y 18)
                   (cont-x 364) (cont-y 56)
                   (caller-pos (make-hash-table :test #'equal))
                   (comp-pos (make-hash-table :test #'equal))
                   (dep-edges nil)
                   (grid-right (+ comp-x comp-w))
                   (grid-bottom (+ comp-y0 (if (plusp n-comps)
                                               (+ (* n-comps comp-h) (* (1- n-comps) comp-gap))
                                               88))))
              (loop for cal in callers for idx from 0
                    do (setf (gethash cal caller-pos)
                             (list cal-x (+ cal-y0 (* idx (+ cal-h cal-gap))) cal-w cal-h)))
              (loop for comp in comps for idx from 0
                    do (setf (gethash (label (field comp "id")) comp-pos)
                             (list comp-x (+ comp-y0 (* idx (+ comp-h comp-gap))) comp-w comp-h comp)))
              (dolist (src comps)
                (dolist (dep (items (field src "depends-on")))
                  (let* ((tid (label (field dep "target")))
                         (dst-entry (gethash tid comp-pos)))
                    (when dst-entry
                      (push (list src (fifth dst-entry) (label (field dep "relationship"))) dep-edges)))))
              (setf dep-edges (nreverse dep-edges))
              (let* ((lane-base (+ grid-right 48))
                     (max-arc-x grid-right)
                     (arc-xs (loop for k from 0 below (length dep-edges)
                                   for ax = (+ lane-base (* (mod k 12) 26) (* (floor k 12) 14))
                                   do (when (> ax max-arc-x) (setf max-arc-x ax))
                                   collect ax))
                     (cont-right (if dep-edges (+ max-arc-x 210) (+ grid-right 24)))
                     (cont-w (- cont-right cont-x))
                     (sys-w (+ cont-w 40))
                     (svg-w (max 880 (+ sys-x sys-w 24)))
                     (cont-h (+ (- grid-bottom cont-y) 24))
                     (sys-h (+ (- (+ cont-y cont-h) sys-y) 20))
                     (svg-h (max (+ callers-bottom 24) (+ sys-y sys-h 24) 260)))
                (format out "<svg class=\"c4-svg c4-svg-noscript c4-noscript-svg\" role=\"img\" aria-label=\"~A\" viewBox=\"0 0 ~D ~D\">~%"
                        (html-escape (format nil "C4 Components static diagram for ~A" sys-name))
                        svg-w svg-h)
                (write-noscript-svg-defs out)
                (format out "<rect x=\"~D\" y=\"~D\" width=\"~D\" height=\"~D\" rx=\"10\" class=\"c4-svg-boundary-sys\"/>~%"
                        sys-x sys-y sys-w sys-h)
                (format out "<text x=\"~D\" y=\"~D\" class=\"c4-svg-boundary-lbl\"><title>~A</title>[Software System] ~A</text>~%"
                        (+ sys-x 14) (+ sys-y 24)
                        (html-escape sys-name) (html-escape (svg-clip sys-name 56)))
                (format out "<rect x=\"~D\" y=\"~D\" width=\"~D\" height=\"~D\" rx=\"9\" class=\"c4-svg-boundary-cont\"/>~%"
                        cont-x cont-y cont-w cont-h)
                (format out "<text x=\"~D\" y=\"~D\" class=\"c4-svg-boundary-lbl\"><title>~A</title>[Container: ~A] ~A</text>~%"
                        (+ cont-x 14) (+ cont-y 24)
                        (html-escape (format nil "~A [~A]" cont-name cont-tech))
                        (html-escape (svg-clip cont-tech 28))
                        (html-escape (svg-clip cont-name 44)))
                ;; Caller -> Component solid Bezier edges
                (loop for comp in comps for idx from 0
                      for cal-str = (label (field comp "caller"))
                      for cp = (gethash cal-str caller-pos)
                      for dp = (gethash (label (field comp "id")) comp-pos)
                      when (and cp dp)
                        do (let* ((st-str (string-downcase (label (field comp "status"))))
                                  (fail-p (string= st-str "failed"))
                                  (sx (+ (first cp) (third cp)))
                                  (sy (+ (second cp) (round (fourth cp) 2) (* (- (mod idx 3) 1) 8)))
                                  (dx (- (first dp) 4))
                                  (dy (+ (second dp) (round (fourth dp) 2)))
                                  (rel (label (field comp "relationship")))
                                  (cname (label (field comp "name")))
                                  (full-rel (format nil "~A -> ~A: ~A" cal-str cname rel)))
                             (format out "<path d=\"M ~D ~D C ~D ~D, ~D ~D, ~D ~D\" class=\"c4-edge~A\" marker-end=\"url(#~A)\"><title>~A</title></path>~%"
                                     sx sy (+ sx 60) sy (- dx 60) dy dx dy
                                     (if fail-p " c4-edge-fail" "")
                                     (if fail-p "c4-ns-arrow-fail" "c4-ns-arrow")
                                     (html-escape full-rel))
                             (write-noscript-edge-label out (- (round (+ sx dx) 2) 8) (round (+ sy dy) 2)
                                                        rel full-rel "middle"
                                                        (if fail-p "c4-edge-pill-fail" ""))))
                ;; Inter-component :depends-on dashed Bezier edges
                (loop for de in dep-edges for arc-x in arc-xs for k from 0
                      for src = (first de)
                      for dst = (second de)
                      for rel = (third de)
                      for sp = (gethash (label (field src "id")) comp-pos)
                      for dp = (gethash (label (field dst "id")) comp-pos)
                      when (and sp dp)
                        do (let* ((fail-p (or (axv:kw-is (field src "status") nil "failed")
                                              (axv:kw-is (field dst "status") nil "failed")))
                                  (yj (* (- (mod k 5) 2) 6))
                                  (sx (+ (first sp) (third sp)))
                                  (sy (+ (second sp) (round (* (fourth sp) 0.42d0)) yj))
                                  (dx (+ (first dp) (third dp) 4))
                                  (dy (+ (second dp) (round (* (fourth dp) 0.62d0)) yj))
                                  (mx (round (+ (* 0.125d0 (+ sx dx)) (* 0.75d0 arc-x))))
                                  (my (round (+ sy dy) 2))
                                  (full-rel (format nil "~A -> ~A: ~A"
                                                    (label (field src "name"))
                                                    (label (field dst "name"))
                                                    rel)))
                             (format out "<path d=\"M ~D ~D C ~D ~D, ~D ~D, ~D ~D\" class=\"c4-edge c4-edge-dep~A\" stroke-dasharray=\"6 4\" marker-end=\"url(#~A)\"><title>~A</title></path>~%"
                                     sx sy arc-x sy arc-x dy dx dy
                                     (if fail-p " c4-edge-fail" "")
                                     (if fail-p "c4-ns-arrow-fail" "c4-ns-arrow-dep")
                                     (html-escape full-rel))
                             (write-noscript-edge-label out (+ mx 6) my rel full-rel "start"
                                                        (if fail-p "c4-edge-pill-fail" "c4-edge-pill-dep"))))
                ;; Caller boxes
                (dolist (cal callers)
                  (let ((cp (gethash cal caller-pos)))
                    (format out "<g class=\"c4-svg-caller\"><title>~A</title><rect x=\"~D\" y=\"~D\" width=\"~D\" height=\"~D\" rx=\"8\"/><text x=\"~D\" y=\"~D\" class=\"c4-svg-stereo\">[Person / Caller]</text><text x=\"~D\" y=\"~D\" class=\"c4-svg-title\">~A</text></g>~%"
                            (html-escape (format nil "Caller: ~A" cal))
                            (first cp) (second cp) (third cp) (fourth cp)
                            (+ (first cp) 12) (+ (second cp) 22)
                            (+ (first cp) 12) (+ (second cp) 44)
                            (html-escape (svg-clip cal 24)))))
                ;; Component boxes
                (dolist (comp comps)
                  (let* ((cid (label (field comp "id")))
                         (cname (label (field comp "name")))
                         (cpurp (label (field comp "purpose")))
                         (ccal (label (field comp "caller")))
                         (crel (label (field comp "relationship")))
                         (st-raw (string-downcase (label (field comp "status"))))
                         (st-cls (cond ((string= st-raw "failed") "failed")
                                       ((string= st-raw "deferred") "deferred")
                                       (t "healthy")))
                         (st-txt-cls (cond ((string= st-cls "failed") "c4-svg-status-fail")
                                           ((string= st-cls "deferred") "c4-svg-status-defer")
                                           (t "c4-svg-status-ok")))
                         (p (gethash cid comp-pos))
                         (x (first p)) (y (second p)) (w (third p)) (h (fourth p))
                         (inps (items (field comp "inputs")))
                         (code-plain (format-code-pointer-plain (field comp "code")))
                         (meta-str (format nil "~D input~:P~A"
                                           (length inps)
                                           (if code-plain (format nil " · ~A" code-plain) "")))
                         (tip (format nil "~A (~A) [~A] — ~A | Caller: ~A -> ~A~A"
                                      cname cid (string-upcase st-cls) cpurp ccal crel
                                      (if code-plain (format nil " | Code: ~A" code-plain) ""))))
                    (format out "<g class=\"c4-node c4-comp-node status-~A\"><title>~A</title><rect x=\"~D\" y=\"~D\" width=\"~D\" height=\"~D\" rx=\"8\" class=\"c4-node-rect\"/><text x=\"~D\" y=\"~D\" class=\"c4-svg-stereo\">[Component]</text><text x=\"~D\" y=\"~D\" text-anchor=\"end\" class=\"~A c4-svg-mono\">~A</text><text x=\"~D\" y=\"~D\" class=\"c4-svg-title\">~A</text><text x=\"~D\" y=\"~D\" class=\"c4-svg-meta c4-svg-mono\">~A</text><text x=\"~D\" y=\"~D\" class=\"c4-svg-meta c4-svg-mono\">~A</text></g>~%"
                            st-cls (html-escape tip) x y w h
                            (+ x 12) (+ y 20)
                            (- (+ x w) 12) (+ y 20) st-txt-cls (string-upcase st-cls)
                            (+ x 12) (+ y 40) (html-escape (svg-clip cname 34))
                            (+ x 12) (+ y 56) (html-escape (svg-clip (format nil "(~A)" cid) 38))
                            (+ x 12) (+ y 74) (html-escape (svg-clip meta-str 42)))))
                (format out "</svg></div></section>~%")))
            ;; > 16 components: compact System + Container summary SVG
            (let* ((shown-callers (subseq callers 0 (min (length callers) 8)))
                   (extra-callers (- (length callers) (length shown-callers)))
                   (cal-x 24) (cal-w 210) (cal-h 56) (cal-gap 14) (cal-y0 40)
                   (n-rows (+ (length shown-callers) (if (plusp extra-callers) 1 0)))
                   (callers-bottom (if (plusp n-rows)
                                       (+ cal-y0 (* n-rows cal-h) (* (1- n-rows) cal-gap))
                                       140))
                   (sys-x 400) (sys-w 436) (sys-h 210)
                   (sys-y (max 24 (round (- (+ callers-bottom 24) sys-h) 2)))
                   (cont-x (+ sys-x 24)) (cont-y (+ sys-y 46)) (cont-w (- sys-w 48)) (cont-h 140)
                   (svg-w 860)
                   (svg-h (max (+ callers-bottom 24) (+ sys-y sys-h 24) 260))
                   (failed-count (count-if (lambda (c) (axv:kw-is (field c "status") nil "failed")) comps)))
              (format out "<svg class=\"c4-svg c4-svg-noscript c4-noscript-svg\" role=\"img\" aria-label=\"~A\" viewBox=\"0 0 ~D ~D\">~%"
                      (html-escape (format nil "C4 System and Container summary diagram for ~A" sys-name))
                      svg-w svg-h)
              (write-noscript-svg-defs out)
              (format out "<rect x=\"~D\" y=\"~D\" width=\"~D\" height=\"~D\" rx=\"10\" class=\"c4-svg-boundary-sys\"/>~%"
                      sys-x sys-y sys-w sys-h)
              (format out "<text x=\"~D\" y=\"~D\" class=\"c4-svg-boundary-lbl\"><title>~A</title>[Software System] ~A</text>~%"
                      (+ sys-x 14) (+ sys-y 24) (html-escape sys-name) (html-escape (svg-clip sys-name 44)))
              (loop for cal in shown-callers for idx from 0
                    for cy = (+ cal-y0 (* idx (+ cal-h cal-gap)))
                    for sy = (+ cy (round cal-h 2))
                    for ty = (+ cont-y (round (* (+ idx 1) cont-h) (+ (length shown-callers) 1)))
                    for sx = (+ cal-x cal-w)
                    do (format out "<path d=\"M ~D ~D C ~D ~D, ~D ~D, ~D ~D\" class=\"c4-edge\" marker-end=\"url(#c4-ns-arrow)\"><title>~A</title></path>~%"
                               sx sy (+ sx 60) sy (- cont-x 60) ty (- cont-x 4) ty
                               (html-escape (format nil "~A -> ~A" cal cont-name)))
                       (format out "<g class=\"c4-svg-caller\"><title>~A</title><rect x=\"~D\" y=\"~D\" width=\"~D\" height=\"~D\" rx=\"8\"/><text x=\"~D\" y=\"~D\" class=\"c4-svg-stereo\">[Person / Caller]</text><text x=\"~D\" y=\"~D\" class=\"c4-svg-title\">~A</text></g>~%"
                               (html-escape (format nil "Caller: ~A" cal))
                               cal-x cy cal-w cal-h
                               (+ cal-x 12) (+ cy 20)
                               (+ cal-x 12) (+ cy 40)
                               (html-escape (svg-clip cal 24))))
              (when (plusp extra-callers)
                (let ((cy (+ cal-y0 (* (length shown-callers) (+ cal-h cal-gap)))))
                  (format out "<g class=\"c4-svg-caller\"><rect x=\"~D\" y=\"~D\" width=\"~D\" height=\"~D\" rx=\"8\"/><text x=\"~D\" y=\"~D\" class=\"c4-svg-meta\">+~D more caller~:P</text></g>~%"
                          cal-x cy cal-w cal-h (+ cal-x 12) (+ cy 33) extra-callers)))
              (format out "<g class=\"c4-svg-cont\"><title>~A</title><rect x=\"~D\" y=\"~D\" width=\"~D\" height=\"~D\" rx=\"9\"/><text x=\"~D\" y=\"~D\" class=\"c4-svg-stereo\">[Container: ~A]</text><text x=\"~D\" y=\"~D\" class=\"c4-svg-title\">~A</text><text x=\"~D\" y=\"~D\" class=\"c4-svg-sub\">~A</text><text x=\"~D\" y=\"~D\" class=\"c4-svg-meta c4-svg-mono\">~D components · ~D failed</text></g>~%"
                      (html-escape (format nil "~A [~A] — ~A" cont-name cont-tech cont-purpose))
                      cont-x cont-y cont-w cont-h
                      (+ cont-x 14) (+ cont-y 24) (html-escape (svg-clip cont-tech 32))
                      (+ cont-x 14) (+ cont-y 48) (html-escape (svg-clip cont-name 40))
                      (+ cont-x 14) (+ cont-y 74) (html-escape (svg-clip cont-purpose 48))
                      (+ cont-x 14) (+ cont-y 110) n-comps failed-count)
              (format out "</svg></div><p class=\"muted\">Static fallback shows System/Container summary above 16 components (~D components total). Enable JavaScript for the interactive Components diagram.</p></section>~%"
                      n-comps)))))))

(defun visual-review-html (harness decision)
  "Render a strictly pure, self-contained, offline interactive HTML C4 architecture & failure-injection review."
  (let* ((proj (axarch:project-failure-review harness decision))
         (pid-esc (html-escape (label (field proj "project/id"))))
         (verdict-esc (html-escape (string-upcase (label (field proj "verdict")))))
         (cdig-esc (html-escape (label (field proj "contract/digest"))))
         (did-esc (html-escape (label (field proj "decision/id"))))
         (json-payload (json-script-safe proj)))
    (with-output-to-string (out)
      (format out "<!DOCTYPE html>~%<html lang=\"en\">~%<head>~%")
      (format out "<meta charset=\"utf-8\">~%")
      (format out "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">~%")
      (format out "<meta http-equiv=\"Content-Security-Policy\" content=\"~A\">~%" +offline-html-csp+)
      (format out "<title>Axiom C4 Architecture &amp; Failure Injection Review — ~A (~A)</title>~%" pid-esc verdict-esc)
      (format out "<style>~A</style>~%" +visual-review-css+)
      (format out "</head>~%<body>~%<div class=\"wrap\">~%")
      (format out "<div class=\"advisory\" role=\"note\">~A</div>~%" (html-escape +advisory-banner-text+))
      (format out "<svg id=\"c4-svg-ns\" width=\"0\" height=\"0\" aria-hidden=\"true\" style=\"position:absolute;width:0;height:0;overflow:hidden\"></svg>~%")
      (format out "<div id=\"axiom-app\">~%")
      (format out "<section class=\"header\"><div><h1>Axiom C4 Architecture &amp; Failure Injection Review: ~A</h1>" pid-esc)
      (format out "<div class=\"meta\"><span class=\"mono\">contract: ~A</span><span class=\"mono\">decision: ~A</span></div></div>" cdig-esc did-esc)
      (format out "<span class=\"verdict\">~A</span></section>~%" verdict-esc)
      (format out "<noscript>~%")
      (when (axv:ax-map-p (field proj "architecture"))
        (render-noscript-c4-svg out proj))
      (format out "<p class=\"muted\">Enable JavaScript to use the interactive C4 component graph and step-by-step replay player.</p>~%")
      (format out "</noscript>~%")
      (format out "</div>~%")
      (format out "<script type=\"application/json\" id=\"axiom-review-data\">~A</script>~%" json-payload)
      (format out "<script>~A</script>~%" +visual-review-js+)
      (format out "</div>~%</body>~%</html>~%"))))
