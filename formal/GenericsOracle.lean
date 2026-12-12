/-
generics-oracle: reads programs of the `Slang.Generics` calculus from stdin and prints, for
every query, the result of the substitution semantics (`evalS`, the spec reading) and of the
dictionary-passing semantics (`evalD`, the compiler's design), plus the well-formedness
conditions that fail.  `formal/tools/generics_diff.py oracle` writes the same programs as
Slang source, runs them, and compares.

Input, one record per line (all names are natural numbers):
  P <id>              start a program
  R i m               interface i requires m
  D i m <expr>        default body of m in interface i
  M c m <expr>        type c provides member m
  C c i               type c conforms to i
  G i m <expr>        extension<T : i> T { m }
  F i <expr>          next generic function, constraint i
  Q c x <expr>        query: evaluate <expr> on concrete receiver c with argument x
  E                   end of program: print one line per query
Programs of the extended calculus (`Slang.Generics.Ext`) start with `X <id>` instead of
`P <id>`; R, D, M, C, G, Q, E are read as above, and in addition
  S i j               interface i inherits j (the list must be transitive)
  A i t j             interface i requires associatedtype t : j
  T c t c'            type c defines associated type t as c'
  W k i1 .. ik <expr> next generic function, with the k constraints i1 .. ik
Ext expressions add `assoc t m e` (`T.A_t.m(e)`).
Expressions in prefix form: lit k | arg | add e e | mul e e | self m e | on c m e |
gen f e | genAt f c e.  Output: `<id> <q> S=<int|none> D=<int|none> wf=<conds>`.
-/
import Slang.Generics.Core
import Slang.Generics.Check
import Slang.Generics.Ext
import Slang.Generics.ExtCheck

open Slang.Generics

/-- Prefix-form parser; `n` bounds the recursion depth (the token count is enough). -/
def parseExpr : Nat → List String → Option (Expr × List String)
  | 0, _ => none
  | n + 1, ts =>
    match ts with
    | "lit" :: k :: rest => k.toInt?.map (fun v => (.lit v, rest))
    | "arg" :: rest => some (.arg, rest)
    | "add" :: rest => do
      let (a, r1) ← parseExpr n rest
      let (b, r2) ← parseExpr n r1
      pure (.add a b, r2)
    | "mul" :: rest => do
      let (a, r1) ← parseExpr n rest
      let (b, r2) ← parseExpr n r1
      pure (.mul a b, r2)
    | "self" :: m :: rest => do
      let (a, r) ← parseExpr n rest
      pure (.self m.toNat! a, r)
    | "on" :: c :: m :: rest => do
      let (a, r) ← parseExpr n rest
      pure (.on c.toNat! m.toNat! a, r)
    | "gen" :: f :: rest => do
      let (a, r) ← parseExpr n rest
      pure (.gen f.toNat! a, r)
    | "genAt" :: f :: c :: rest => do
      let (a, r) ← parseExpr n rest
      pure (.genAt f.toNat! c.toNat! a, r)
    | _ => none

def parseE (ts : List String) : Expr :=
  match parseExpr (ts.length + 1) ts with
  | some (e, []) => e
  | _ => .lit 0

def parseX : Nat → List String → Option (Ext.Expr × List String)
  | 0, _ => none
  | n + 1, ts =>
    match ts with
    | "lit" :: k :: rest => k.toInt?.map (fun v => (.lit v, rest))
    | "arg" :: rest => some (.arg, rest)
    | "add" :: rest => do
      let (a, r1) ← parseX n rest
      let (b, r2) ← parseX n r1
      pure (.add a b, r2)
    | "mul" :: rest => do
      let (a, r1) ← parseX n rest
      let (b, r2) ← parseX n r1
      pure (.mul a b, r2)
    | "self" :: m :: rest => do
      let (a, r) ← parseX n rest
      pure (.self m.toNat! a, r)
    | "on" :: c :: m :: rest => do
      let (a, r) ← parseX n rest
      pure (.on c.toNat! m.toNat! a, r)
    | "assoc" :: t :: m :: rest => do
      let (a, r) ← parseX n rest
      pure (.assoc t.toNat! m.toNat! a, r)
    | "gen" :: f :: rest => do
      let (a, r) ← parseX n rest
      pure (.gen f.toNat! a, r)
    | "genAt" :: f :: c :: rest => do
      let (a, r) ← parseX n rest
      pure (.genAt f.toNat! c.toNat! a, r)
    | _ => none

def parseXE (ts : List String) : Ext.Expr :=
  match parseX (ts.length + 1) ts with
  | some (e, []) => e
  | _ => .lit 0

def showRes : Option Int → String
  | some v => toString v
  | none => "none"

structure St where
  id : String := ""
  ext : Bool := false
  P : Program := {}
  X : Ext.Program := {}
  qs : List (Nat × Int × Expr) := []
  xqs : List (Nat × Int × Ext.Expr) := []

def fuel : Nat := 400

def extStep (st : St) (ts : List String) : IO St :=
  let X := st.X
  match ts with
  | ["S", i, j] => pure { st with X := { X with supers := X.supers ++ [(i.toNat!, j.toNat!)] } }
  | ["R", i, m] => pure { st with X := { X with reqs := X.reqs ++ [(i.toNat!, m.toNat!)] } }
  | ["A", i, t, j] => pure { st with X := { X with assocs := X.assocs ++ [(i.toNat!, t.toNat!, j.toNat!)] } }
  | ["T", c, t, c'] => pure { st with X := { X with atys := X.atys ++ [(c.toNat!, t.toNat!, c'.toNat!)] } }
  | "D" :: i :: m :: e => pure { st with X := { X with dflts := X.dflts ++ [(i.toNat!, m.toNat!, parseXE e)] } }
  | "M" :: c :: m :: e => pure { st with X := { X with mems := X.mems ++ [(c.toNat!, m.toNat!, parseXE e)] } }
  | ["C", c, i] => pure { st with X := { X with confs := X.confs ++ [(c.toNat!, i.toNat!)] } }
  | "G" :: i :: m :: e => pure { st with X := { X with gexts := X.gexts ++ [(i.toNat!, m.toNat!, parseXE e)] } }
  | "W" :: k :: rest =>
    let n := k.toNat!
    pure { st with X := { X with gfuns := X.gfuns ++ [((rest.take n).map String.toNat!, parseXE (rest.drop n))] } }
  | "Q" :: c :: x :: e => pure { st with xqs := st.xqs ++ [(c.toNat!, x.toInt!, parseXE e)] }
  | ["E"] => do
    let fails := Ext.wfFailures st.X
    let w := if fails.isEmpty then "ok" else ",".intercalate fails
    let mut k := 0
    for (c, x, e) in st.xqs do
      let s := Ext.evalS st.X fuel c x e
      let d := Ext.evalD st.X fuel (.con c) x e
      IO.println s!"{st.id} {k} S={showRes s} D={showRes d} wf={w}"
      k := k + 1
    pure {}
  | _ => pure st

partial def loop (h : IO.FS.Stream) (st : St) : IO Unit := do
  let line ← h.getLine
  if line.isEmpty then return
  let ts := ((line.replace "\n" "").replace "\r" "" |>.splitOn " ").filter (· ≠ "")
  let st ← if st.ext then extStep st ts else match ts with
    | ["P", id] => pure { id := id }
    | ["X", id] => pure { id := id, ext := true }
    | ["R", i, m] => pure { st with P := { st.P with reqs := st.P.reqs ++ [(i.toNat!, m.toNat!)] } }
    | "D" :: i :: m :: e => pure { st with P := { st.P with dflts := st.P.dflts ++ [(i.toNat!, m.toNat!, parseE e)] } }
    | "M" :: c :: m :: e => pure { st with P := { st.P with mems := st.P.mems ++ [(c.toNat!, m.toNat!, parseE e)] } }
    | ["C", c, i] => pure { st with P := { st.P with confs := st.P.confs ++ [(c.toNat!, i.toNat!)] } }
    | "G" :: i :: m :: e => pure { st with P := { st.P with gexts := st.P.gexts ++ [(i.toNat!, m.toNat!, parseE e)] } }
    | "F" :: i :: e => pure { st with P := { st.P with gfuns := st.P.gfuns ++ [(i.toNat!, parseE e)] } }
    | "Q" :: c :: x :: e => pure { st with qs := st.qs ++ [(c.toNat!, x.toInt!, parseE e)] }
    | ["E"] => do
      let fails := wfFailures st.P
      let w := if fails.isEmpty then "ok" else ",".intercalate fails
      let mut k := 0
      for (c, x, e) in st.qs do
        let s := evalS st.P fuel c x e
        let d := evalD st.P fuel (.con c) x e
        IO.println s!"{st.id} {k} S={showRes s} D={showRes d} wf={w}"
        k := k + 1
      pure {}
    | _ => pure st
  loop h st

def main : IO Unit := do
  loop (← IO.getStdin) {}
