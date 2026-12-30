/- Reachable-state refinement for deterministic machines. Lean 4.8.0. -/
import Lean
set_option autoImplicit false

namespace Refinement
variable {A C I O : Type}
abbrev Model (A I O : Type) := A → I → O × A
abbrev Table (C I O : Type) := C → I → Option (O × C)

def run (spec : Model A I O) (s : A) : List I → List O × A
  | [] => ([], s)
  | i :: tail =>
    let (o, n) := spec s i
    let (os, last) := run spec n tail
    (o :: os, last)

def observe (step : Table C I O) (s : C) : List I → Option (List O × C)
  | [] => some ([], s)
  | i :: tail => do
    let (o, n) ← step s i
    let (os, last) ← observe step n tail
    return (o :: os, last)

inductive Reachable (step : Table C I O) (start : C) : C → Prop where
  | initial : Reachable step start start
  | next {s n : C} {i : I} {o : O} :
    Reachable step start s → step s i = some (o, n) → Reachable step start n

def Agrees (spec : Model A I O) (step : Table C I O) (project : C → A)
    (s : C) (a : A) (word : List I) : Prop :=
  ∃ os last, observe step s word = some (os, last) ∧ run spec a word = (os, project last)

/-- A missing reachable edge cannot satisfy the step premise. No premise
    constrains a row whose source is unreachable from the observed start. -/
theorem all_words (spec : Model A I O) (step : Table C I O) (project : C → A)
    (observed pinned : C) (initial : A)
    (start : observed = pinned) (aligned : project pinned = initial)
    (checked : ∀ s, Reachable step observed s → ∀ i,
      ∃ o n, step s i = some (o, n) ∧ spec (project s) i = (o, project n))
    (word : List I) : Agrees spec step project observed initial word := by
  rw [← aligned, ← start]
  suffices ∀ s, Reachable step observed s → Agrees spec step project s (project s) word
    from this observed .initial
  induction word with
  | nil => exact fun s _ => ⟨[], s, rfl, rfl⟩
  | cons i tail ih =>
    intro s reached
    obtain ⟨o, n, edge, rule⟩ := checked s reached i
    obtain ⟨os, last, rows, replies⟩ := ih n (.next reached edge)
    refine ⟨o :: os, last, ?_, ?_⟩
    · rw [observe, edge]
      exact congrArg (fun r => Option.bind r fun p => some (o :: p.1, p.2)) rows
    · rw [run, rule]
      exact congrArg (fun p => (o :: p.1, p.2)) replies
end Refinement

namespace Fare
open Refinement Lean
inductive State where | valid | spent deriving ToJson
inductive Concrete where | ready | spent0 | spent1 | spent2 | spent3 deriving ToJson
inductive Input where | tap | reload deriving ToJson
inductive Reply where | admitted | loaded | rejected deriving ToJson
open State Concrete Input Reply

def project : Concrete → State
  | ready => valid
  | _ => spent

def spec : Model State Input Reply
  | valid, tap => (admitted, spent)
  | spent, reload => (loaded, valid)
  | s, _ => (rejected, s)

def reader (late : Bool) : Model Concrete Input Reply
  | ready, tap => (admitted, spent0)
  | ready, reload => (rejected, ready)
  | _, reload => (loaded, ready)
  | spent0, tap => (rejected, spent1)
  | spent1, tap => (rejected, spent2)
  | spent2, tap => (rejected, spent3)
  | spent3, tap => if late then (admitted, spent0) else (rejected, spent3)

def table (late : Bool) : Table Concrete Input Reply := fun s i => some (reader late s i)

theorem healthy (word : List Input) : Agrees spec (table false) project ready valid word := by
  apply all_words spec (table false) project ready ready valid rfl rfl
  intro s _ i
  refine ⟨(reader false s i).1, (reader false s i).2, rfl, ?_⟩
  cases s <;> cases i <;> rfl

def witness := [tap, tap, tap, tap, tap]

theorem shorter (word : List Input) (h : word.length < 5) :
    Agrees spec (table true) project ready valid word := by
  have same : observe (table true) ready word = observe (table false) ready word := by
    match word with
    | [] => rfl
    | [a] => cases a <;> rfl
    | [a, b] => cases a <;> cases b <;> rfl
    | [a, b, c] => cases a <;> cases b <;> cases c <;> rfl
    | [a, b, c, d] => cases a <;> cases b <;> cases c <;> cases d <;> rfl
    | _ :: _ :: _ :: _ :: _ :: _ => contradiction
  unfold Agrees
  rw [same]
  exact healthy word

theorem late_fails : ¬ Agrees spec (table true) project ready valid witness := by
  rintro ⟨os, last, rows, replies⟩
  cases rows
  cases replies

-- Export the same definitions for the optional comparison with the local example.
def states := [valid, spent]
def concrete := [ready, spent0, spent1, spent2, spent3]
def inputs := [tap, reload]
theorem covers_states (s : State) : s ∈ states := by
  cases s <;> solve_by_elim only [List.Mem.head, List.Mem.tail]
theorem covers_concrete (s : Concrete) : s ∈ concrete := by
  cases s <;> solve_by_elim only [List.Mem.head, List.Mem.tail]
theorem covers_inputs (i : Input) : i ∈ inputs := by
  cases i <;> solve_by_elim only [List.Mem.head, List.Mem.tail]

def rows {S : Type} [ToJson S] (domain : List S) (step : Model S Input Reply) : Json :=
  toJson (domain.bind fun s => inputs.map fun i =>
    [toJson s, toJson i, toJson (step s i).1, toJson (step s i).2])

def data := Json.mkObj [
  ("initial", toJson valid), ("start", toJson ready), ("inputs", toJson inputs),
  ("projection", toJson (concrete.map fun s => (s, project s))),
  ("contract", rows states spec), ("healthy", rows concrete (reader false)),
  ("late", rows concrete (reader true)), ("witness", toJson witness)]
end Fare

def main : IO Unit := IO.println Fare.data.compress
