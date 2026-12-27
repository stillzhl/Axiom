/- Local obligations and finite runs for a single atomic dispatcher.
   Read the declarations in Review before the concrete service example.
   Checked with Lean 4.8.0. No external package is required. -/
import Lean
set_option autoImplicit false

namespace Review
variable {State Input Reply Component : Type}
abbrev Step (S I O : Type) := S → I → O × S

/-- Preserve the ordered replies and the final state, including on the empty word. -/
def run (step : Step State Input Reply) (s : State) : List Input → List Reply × State
  | [] => ([], s)
  | i :: tail =>
    let (out, next) := step s i
    let (outs, last) := run step next tail
    (out :: outs, last)

/-- An owner function is a total, single-valued assignment on the input domain.
    A handler need only meet the contract on the inputs assigned to it. -/
def Local (owner : Input → Component) (handler : Component → Step State Input Reply)
    (spec : Step State Input Reply) (c : Component) : Prop :=
  ∀ s i, owner i = c → handler c s i = spec s i

/-- Dispatch is a semantic premise, independent of the ownership diagram.
    Exact checked outcomes include the entire successor state. -/
theorem local_iff_table (owner : Input → Component)
    (handler : Component → Step State Input Reply) (candidate spec : Step State Input Reply)
    (dispatch : ∀ s i, candidate s i = handler (owner i) s i) :
    (∀ c, Local owner handler spec c) ↔ ∀ s i, candidate s i = spec s i := by
  constructor
  · intro localOk s i
    exact (dispatch s i).trans (localOk (owner i) s i rfl)
  · intro table c s i assigned
    subst c
    exact (dispatch s i).symm.trans (table s i)

/-- Quantifying over every starting state captures the stronger requirement
    of equal tables, including rows unreachable from the chosen start. -/
theorem table_iff_runs (candidate spec : Step State Input Reply) :
    (∀ s i, candidate s i = spec s i) ↔
    ∀ s word, run candidate s word = run spec s word := by
  constructor
  · intro same s word
    induction word generalizing s with
    | nil => rfl
    | cons i tail ih => simp only [run, same s i, ih]
  · intro same s i
    have one := same s [i]
    cases e : candidate s i with
    | mk o t =>
      cases f : spec s i with
      | mk p u =>
        simp [run, e, f] at one
        exact Prod.ext one.left one.right

theorem by_component (owner : Input → Component)
    (handler : Component → Step State Input Reply) (candidate spec : Step State Input Reply)
    (dispatch : ∀ s i, candidate s i = handler (owner i) s i)
    (checked : ∀ c, Local owner handler spec c)
    (start expected : State) (same_start : start = expected) (word : List Input) :
    run candidate start word = run spec expected word := by
  subst expected
  exact (table_iff_runs candidate spec).mp
    ((local_iff_table owner handler candidate spec dispatch).mp checked) start word
end Review

namespace Service
open Review Lean
inductive State where | serving | down | waiting | transferred deriving DecidableEq, ToJson
inductive Input where | crash | reboot | promote | oldWrite | newWrite deriving DecidableEq, ToJson
inductive Reply where | stopped | reopened | promoted | written | rejected deriving DecidableEq, ToJson
inductive Component where | recovery | write_guard deriving DecidableEq, ToJson
open State Input Reply Component

def owner : Input → Component
  | crash | reboot | promote => recovery
  | oldWrite | newWrite => write_guard

def spec : Step State Input Reply
  | serving, crash => (stopped, down)
  | down, reboot => (reopened, waiting)
  | waiting, promote => (promoted, transferred)
  | serving, oldWrite => (written, serving)
  | transferred, newWrite => (written, transferred)
  | s, _ => (rejected, s)

def handle (broken : Bool) : Component → Step State Input Reply
  | recovery, s, crash => if s = serving then (stopped, down) else (rejected, s)
  | recovery, s, reboot => if s = down then (reopened, waiting) else (rejected, s)
  | recovery, s, promote =>
    if s = waiting ∧ broken = false then (promoted, transferred) else (rejected, s)
  | write_guard, s, oldWrite => (if s = serving then written else rejected, s)
  | write_guard, s, newWrite => (if s = transferred then written else rejected, s)
  | _, s, _ => (rejected, s)

def model (broken : Bool) : Step State Input Reply :=
  fun s i => handle broken (owner i) s i

theorem healthy_handlers : ∀ c, Local owner (handle false) spec c := by
  intro c s i assigned
  subst c
  cases s <;> cases i <;> decide

theorem good_all_words (word : List Input) :
    run (model false) serving word = run spec serving word :=
  by_component owner (handle false) (model false) spec (fun _ _ => rfl)
    healthy_handlers serving serving rfl word

theorem broken_recovery : ¬ Local owner (handle true) spec recovery := by
  intro ok
  have wrong := ok waiting promote rfl
  contradiction

theorem broken_guard_still_correct : Local owner (handle true) spec write_guard := by
  intro s i assigned
  cases i <;> cases s <;> first | contradiction | decide

def handover := [crash, reboot, promote, oldWrite, newWrite]
def required := [stopped, reopened, promoted, rejected, written]
def forbidden := [stopped, reopened, promoted, written, written]

theorem healthy_write : run (model false) serving [oldWrite] = ([written], serving) := by decide
theorem good_failover : run (model false) serving handover = (required, transferred) := by decide
theorem good_avoids_stale : (run (model false) serving handover).1 ≠ forbidden := by decide
theorem broken_passes_negative : (run (model true) serving handover).1 ≠ forbidden := by decide
theorem broken_fails_positive : run (model true) serving handover ≠ (required, transferred) := by decide

-- Export finite values for calibration. No runtime code or model is imported into a proof.
def states := [serving, down, waiting, transferred]
def inputs := [crash, reboot, promote, oldWrite, newWrite]
theorem covers_states (s : State) : s ∈ states := by cases s <;> decide
theorem covers_inputs (i : Input) : i ∈ inputs := by cases i <;> decide

def table (f : Step State Input Reply) : Json :=
  toJson (states.bind (fun s => inputs.map fun i =>
    [toJson s, toJson i, toJson (f s i).1, toJson (f s i).2]))
def data : Json := Json.mkObj [
  ("initial", toJson serving), ("states", toJson states), ("inputs", toJson inputs),
  ("owners", toJson (inputs.map owner)), ("contract", table spec),
  ("good", table (model false)), ("broken", table (model true)),
  ("handover", toJson handover), ("required", toJson required), ("forbidden", toJson forbidden)]
end Service

def main : IO Unit := IO.println Service.data.compress
