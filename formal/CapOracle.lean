/-
cap-oracle: expand every definition of slang-capabilities.capdef twice, with
the transcribed generator (`Generator.canonical`) and with the documented
meaning (`Generator.intendedCanonical`), and print both.

Input (stdin, one definition per line, in file order, produced by
tools/cap_diff.py from the capdef file):
    <flavor> <name> [; <atom> <atom> ... ]*
flavor is `def`, `alias` or `abstract`; each `;`-group is one `+`-chain of the
`|`-separated expression.

Output, one line per definition:
    <name> | <generator conjunctions> | <user-guide reading> | <capdef-header reading>
conjunctions separated by `;`, atoms by spaces, atoms sorted by name.
-/
import Slang.Capability.Model
import Std.Data.HashMap

open Slang.Capability

structure Entry where
  flavor : String
  name : String
  expr : List (List String)

def parseLine (l : String) : Option Entry :=
  match (l.splitOn ";" : List String) with
  | [] => none
  | head :: groups =>
    match ((head : String).splitOn " ").filter (· ≠ "") with
    | [fl, nm] =>
      some { flavor := fl, name := nm,
             expr := groups.map fun (g : String) => (g.splitOn " ").filter (· ≠ "") }
    | _ => none

def maskAtoms (names : Array String) (m : Mask) : List String :=
  ((List.range names.size).filter (fun i => m.testBit i)).map (fun i => names[i]!)
    |>.mergeSort (· ≤ ·)

def showDisj (names : Array String) (D : List Mask) : String :=
  String.intercalate ";" (D.map fun m => String.intercalate " " (maskAtoms names m))

def main : IO Unit := do
  let stdin ← IO.getStdin
  let text ← stdin.readToEnd
  let entries := (text.splitOn "\n").filterMap parseLine
  -- Atom indices: every `def`, in file order.
  let atomNames : Array String := (entries.filter (·.flavor == "def")).map (·.name) |>.toArray
  let atomIdx : Std.HashMap String Nat :=
    atomNames.foldl (init := {}) fun (m : Std.HashMap String Nat) n => m.insert n m.size
  -- Name indices: every entry.
  let nameIdx : Std.HashMap String Nat :=
    entries.foldl (init := {}) fun (m : Std.HashMap String Nat) e => m.insert e.name m.size
  let abstracts := entries.filter (·.flavor == "abstract") |>.map (·.name)
  -- Key atoms: a `def` whose expression is one `+`-chain starting with an
  -- abstract name (generator getAbstractBase, capability-generator-main.cpp:204-215).
  let keyBase : Entry → Option String := fun e =>
    if e.flavor != "def" then none else
    match e.expr with
    | [a :: _] => if abstracts.contains a then some a else none
    | _ => none
  let groupOf (b : String) : List Nat :=
    entries.filterMap fun e => if keyBase e == some b then atomIdx[e.name]? else none
  let A : Generator.Atoms :=
    { groups := abstracts.map groupOf, targets := groupOf "target", stages := groupOf "stage" }
  let mut gen : Array (List Mask) := #[]
  let mut intd : Array (List Mask) := #[]
  let mut hdr : Array (List Mask) := #[]
  let mut out : Array String := #[]
  for e in entries do
    let exprIdx : List (List Nat) := e.expr.map fun c => c.map fun n => nameIdx[n]?.getD 0
    let genCanon : Nat → List Mask := fun i => gen[i]?.getD []
    let intCanon : Nat → List Mask := fun i => intd[i]?.getD []
    let hdrCanon : Nat → List Mask := fun i => hdr[i]?.getD []
    let self : Option Nat := if e.flavor == "def" then atomIdx[e.name]? else none
    let g := Generator.canonical A genCanon self exprIdx
    let i := if e.flavor == "abstract" then [0] else Generator.intendedCanonical A intCanon self exprIdx
    let h := if e.flavor == "abstract" then [0] else Generator.headerCanonical A hdrCanon self exprIdx
    gen := gen.push g
    hdr := hdr.push h
    intd := intd.push i
    out := out.push s!"{e.name} | {showDisj atomNames g} | {showDisj atomNames i} | {showDisj atomNames h}"
  IO.println (String.intercalate "\n" out.toList)
