/-
The program descriptions that `tools/modules_diff.py` generates, and the outcome each use must
have under the compiler's rules (`C`), the documented rules (`D`), and the two single-rule
variants (`CS`: compiler with the spec's per-file `import`; `CI`: compiler with the intended
scope ranking).

Input lines (one program between `prog NAME` and `end`):
  mod ID PRIMARYFILE LEGACY(0|1) V2026(0|1)
  decl ID NAME KIND VIS PARENT MOD FILE [late]
      KIND: fn:N | val | ty | ns | agg | ext:T | iface      VIS: pub | int | priv | -
      PARENT: a declaration id or -
  import MOD FILE TARGET EXPORTED(0|1)
  using FILE NS
  use MOD FILE CONTAINER NAME CALL FORM
      CONTAINER: a declaration id or -   CALL: argument count or -
      FORM: bare | mem:AGG | qual:NS
Output: one line per program, `NAME C=tag[:id] D=tag[:id] CS=... CI=...`.
-/
import Slang.Modules.Core

namespace Slang.Modules.Oracle
open Slang.Modules

def words (s : String) : List String := (s.splitOn " ").filter (· ≠ "")

def nat! (s : String) : Nat := s.toNat?.getD 0

def optNat (s : String) : Option Nat := if s == "-" then none else s.toNat?

def kind! (s : String) : Kind :=
  match s.splitOn ":" with
  | ["fn", n] => .fn (nat! n)
  | ["ext", t] => .ext (nat! t)
  | ["val"] => .val
  | ["ty"] => .ty
  | ["ns"] => .ns
  | ["agg"] => .agg
  | ["iface"] => .iface
  | _ => .val

def vis! (s : String) : Option Vis :=
  match s with
  | "pub" => some .pub
  | "int" => some .intern
  | "priv" => some .priv
  | _ => none

def form! (s : String) : Form :=
  match s.splitOn ":" with
  | ["mem", a] => .member (nat! a)
  | ["qual", n] => .qual n
  | _ => .bare

def showO : Outcome → String
  | .ok i => "ok:" ++ toString i
  | o => o.tag

structure Acc where
  name : String := ""
  prog : Program := { mods := [], decls := [], imports := [], usings := [] }
  uses : List Use := []

def runProg (a : Acc) : String :=
  let v := viewOf a.prog
  let one (u : Use) : String :=
    s!"C={showO (resolveC v u)} D={showO (resolveD v u)} CS={showO (resolveCS v u)} CI={showO (resolveCI v u)}"
  a.name ++ " " ++ String.intercalate " | " (a.uses.reverse.map one)

def runAll (text : String) : List String := Id.run do
  let mut out : Array String := #[]
  let mut a : Acc := {}
  for line in text.splitOn "\n" do
    match words line with
    | ["prog", n] => a := { name := n }
    | ["mod", i, f, l, v] =>
      a := { a with prog := { a.prog with mods := a.prog.mods ++ [⟨nat! i, nat! f, l == "1", v == "1"⟩] } }
    | "decl" :: i :: n :: k :: vs :: par :: m :: f :: rest =>
      let d : Decl := { id := nat! i, name := n, kind := kind! k, vis := vis! vs, parent := optNat par,
                        mod := nat! m, file := nat! f, late := rest == ["late"] }
      a := { a with prog := { a.prog with decls := a.prog.decls ++ [d] } }
    | ["import", m, f, t, e] =>
      a := { a with prog := { a.prog with imports := a.prog.imports ++ [⟨nat! m, nat! f, nat! t, e == "1"⟩] } }
    | ["using", f, n] =>
      a := { a with prog := { a.prog with usings := a.prog.usings ++ [⟨nat! f, n⟩] } }
    | "use" :: m :: f :: c :: n :: call :: form :: rest =>
      a := { a with uses := { mod := nat! m, file := nat! f, container := optNat c, name := n,
                              call := optNat call, form := form! form,
                              tyCall := rest == ["tycall"] } :: a.uses }
    | ["end"] => out := out.push (runProg a)
    | _ => pure ()
  return out.toList

end Slang.Modules.Oracle
