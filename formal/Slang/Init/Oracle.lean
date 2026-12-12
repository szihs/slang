/-
The program descriptions that `tools/init_diff.py` generates, and the values each one must
print, computed from the three models (BitField, Enum, InitList).

Input: a text file of programs. Each program starts with `prog NAME` and `kind bf|enum|init`;
the remaining lines depend on the kind (see `tools/init_diff.py`, which writes them). Output:
one line per program, `NAME v1 v2 ...`, where `U` marks a value the documents leave undefined.
Enum programs print two lines, `NAME.spec` (the spec's rule) and `NAME.impl` (the compiler's
rule from source), so the harness can tell a document disagreement from a miscompile.
-/
import Slang.Init.BitField
import Slang.Init.Enum
import Slang.Init.InitList

namespace Slang.Init.Oracle
open Slang.Init

def words (s : String) : List String := (s.splitOn " ").filter (· ≠ "")

def int! (s : String) : Int := s.toInt?.getD 0
def nat! (s : String) : Nat := s.toNat?.getD 0

def intTy (bits sgn : String) : BitField.IntTy := ⟨nat! bits, sgn == "s"⟩

def showV : Option Int → String
  | some v => toString v
  | none => "U"

/-! ## Bit fields -/

def runBF (ls : List (List String)) : List String := Id.run do
  let mut ms : Array BitField.Member := #[]
  for l in ls do
    match l with
    | ["m", "b", b, s, w] => ms := ms.push (.bit (intTy b s) (nat! w))
    | ["m", "p", b, s] => ms := ms.push (.plain (intTy b s))
    | _ => pure ()
  let mlist := ms.toList
  let gs := BitField.pack mlist
  let mut v := BitField.zeroVal mlist gs
  let mut out : Array String := #[]
  let mut saved := v
  for l in ls do
    match l with
    | ["init", "zero"] => v := BitField.zeroVal mlist gs
    | "init" :: "list" :: vals =>
      -- An initializer list fills the ordinary members in order; the bit fields stay zero
      -- (tests/language-feature/bitfield/default-init-mixed.slang:40, `Mixed32 m1 = {7}`).
      v := BitField.zeroVal mlist gs
      let mut k := 0
      let mut idx := 0
      for m in mlist do
        match m with
        | .plain _ =>
          if h : k < vals.length then
            v := BitField.setField mlist gs v idx (int! vals[k])
          k := k + 1
        | _ => pure ()
        idx := idx + 1
    | ["op", "set", i, x] => v := BitField.setField mlist gs v (nat! i) (int! x)
    | ["op", "add", i, x] =>
      v := BitField.setField mlist gs v (nat! i) (BitField.getField mlist gs v (nat! i) + int! x)
    | ["op", "inout", i, x] =>
      v := BitField.setField mlist gs v (nat! i) (BitField.getField mlist gs v (nat! i) + int! x)
    | ["op", "inc", i] =>
      v := BitField.setField mlist gs v (nat! i) (BitField.getField mlist gs v (nat! i) + 1)
    | ["op", "dec", i] =>
      v := BitField.setField mlist gs v (nat! i) (BitField.getField mlist gs v (nat! i) - 1)
    | ["op", "save"] => saved := v
    | ["op", "restore"] => v := saved
    | ["read", i] => out := out.push (toString (BitField.getField mlist gs v (nat! i)))
    | ["raw", u] => out := out.push (toString (v.words[nat! u]!).2)
    | ["size"] => out := out.push (toString (BitField.sizeOf mlist gs))
    | _ => pure ()
  return out.toList

/-- Layout description (for the report): one `unit:offset:width` per member, `-` for plain. -/
def layoutBF (ls : List (List String)) : String := Id.run do
  let mut ms : Array BitField.Member := #[]
  for l in ls do
    match l with
    | ["m", "b", b, s, w] => ms := ms.push (.bit (intTy b s) (nat! w))
    | ["m", "p", b, s] => ms := ms.push (.plain (intTy b s))
    | _ => pure ()
  let gs := BitField.pack ms.toList
  let parts := (List.range ms.size).map fun i =>
    match BitField.placeOf gs i with
    | some p => s!"{p.unit}:{p.offset}:{p.width}"
    | none => "-"
  let units := gs.map fun g => toString (BitField.roundUnit g.backing)
  return " ".intercalate parts ++ " | " ++ " ".intercalate units

/-! ## Enums -/

def runEnum (ls : List (List String)) : List String × List String := Id.run do
  let mut t : BitField.IntTy := ⟨32, true⟩
  let mut flags := false
  let mut cases : Array (Option Int) := #[]
  for l in ls do
    match l with
    | ["tag", b, s] => t := intTy b s
    | ["flags", f] => flags := f == "1"
    | ["case", "_"] => cases := cases.push none
    | ["case", v] => cases := cases.push (some (int! v))
    | _ => pure ()
  let sv := Enum.specValues t flags cases.toList
  let iv := Enum.implValues t flags cases.toList
  let render (vals : List Int) : List String := Id.run do
    let mut out : Array String := #[]
    for l in ls do
      match l with
      | ["val", i] => out := out.push (toString (vals[nat! i]!))
      | ["cast", v] => out := out.push (toString (Enum.roundTrip t (int! v)))
      | ["or", i, j] =>
        let a := BitVec.ofInt 64 (vals[nat! i]!)
        let b := BitVec.ofInt 64 (vals[nat! j]!)
        out := out.push (toString (Enum.wrapTo t (a ||| b).toInt))
      | ["sw", v] =>
        let x := Enum.wrapTo t (int! v)
        let idx := (vals.findIdx? (· == x)).map (fun n => (n : Int)) |>.getD (-1)
        out := out.push (toString idx)
      | ["cmp", i, j] => out := out.push (if vals[nat! i]! < vals[nat! j]! then "1" else "0")
      | ["eq", i, j] => out := out.push (if vals[nat! i]! == vals[nat! j]! then "1" else "0")
      | _ => pure ()
    return out.toList
  return (render sv, render iv)

/-! ## Initialization -/

/-- Tokens of an initializer list: `{`, `}`, integers. Commas are optional separators. -/
def tokens (ws : List String) : List String :=
  (ws.flatMap fun w => ((w.replace "{" " { ").replace "}" " } ").replace "," " " |> words)

partial def parseItems : List String → List InitList.IL × List String
  | [] => ([], [])
  | "}" :: rest => ([], rest)
  | "{" :: rest =>
    let (inner, r1) := parseItems rest
    let (more, r2) := parseItems r1
    (.l inner :: more, r2)
  | x :: rest =>
    let (more, r) := parseItems rest
    (.e (int! x) :: more, r)

structure SDef where
  fields : Array (InitList.Ty × Option (List Int)) := #[]
  ctor : Array (List String) := #[]
  user : Bool := false
deriving Inhabited

partial def parseTy (defs : List (String × SDef)) (s : String) : InitList.Ty :=
  match s.splitOn "[" with
  | [base] =>
    if base == "int" then .int
    else if base.startsWith "int" then .vec (nat! (base.drop 3).toString)
    else match defs.lookup base with
      | some d => .strct base d.fields.toList
      | none => .int
  | parts =>
    let base := parts.head!
    let dims := parts.tail.map fun p => nat! ((p.dropEnd 1).toString)
    -- `T a[N][M]` is an array of N arrays of M.
    dims.foldr (fun n acc => .arr acc n) (parseTy defs base)

/-- Leaves after a user constructor `__init(int x)` runs: defaults first, then the body
(spec types-struct.md:163-165: "Before the body executes, the fields of this have been
initialized to their default values if defaults have been specified"). -/
def runCtor (fs : List (InitList.Ty × Option (List Int))) (body : List (List String)) (x : Int) :
    List (Option Int) := Id.run do
  let mut leaves : Array (Option Int) := #[]
  for (t, d) in fs do
    match d with
    | some vs => leaves := leaves ++ (vs.map some).toArray
    | none => leaves := leaves ++ (InitList.undefinedLeaves t).toArray
  for st in body do
    match st with
    | [i, "x", k] => leaves := leaves.set! (nat! i) (some (x + int! k))
    | [i, "f", j, k] => leaves := leaves.set! (nat! i) ((leaves[nat! j]!).map (· + int! k))
    | _ => pure ()
  return leaves.toList

def runInit (ls : List (List String)) : List String := Id.run do
  let mut defs : List (String × SDef) := []
  let mut cur : Option (String × SDef) := none
  let mut leaves : Array (Option Int) := #[]
  let mut ok := true
  for l in ls do
    match l, cur with
    | ["struct", n], _ => cur := some (n, {})
    | ["end"], some c => defs := defs ++ [c]; cur := none
    | "f" :: t :: rest, some (n, d) =>
      let ty := parseTy defs t
      let dflt := match rest with
        | "d" :: vs => some (vs.map int!)
        | _ => none
      cur := some (n, { d with fields := d.fields.push (ty, dflt) })
    | "c" :: st, some (n, d) => cur := some (n, { d with ctor := d.ctor.push st })
    | ["u"], some (n, d) => cur := some (n, { d with user := true })
    | "var" :: t :: form :: rest, none =>
      let ty := parseTy defs t
      let sdef := (defs.lookup t).getD {}
      match form with
      | "list" =>
        let (items, _) := parseItems (tokens rest)
        let items := match items with
          | [.l inner] => inner
          | other => other
        if sdef.user then
          -- A struct with `__init(int x)`: `S s = {x}` calls the constructor.
          match items with
          | [.e x] => leaves := (runCtor sdef.fields.toList sdef.ctor.toList x).toArray
          | _ => ok := false
        else
          match InitList.initList ty items with
          | some r => leaves := r.toArray
          | none => ok := false
      | "empty" =>
        leaves := (InitList.defaults ty).toArray
      | "ctor" =>
        if sdef.user then
          leaves := (runCtor sdef.fields.toList sdef.ctor.toList (int! rest.head!)).toArray
        else
          -- The synthesized constructor: one argument per member, members past the last
          -- argument take their default (guide 02-conventional-features.md:989-1004).
          let (items, _) := parseItems (tokens rest)
          match InitList.initList ty (items.map fun it => match it with
              | .e v => .l [.e v]
              | other => other) with
          | some r => leaves := r.toArray
          | none => ok := false
      | "none" => leaves := (InitList.undefinedLeaves ty).toArray
      | _ => ok := false
    | ["op", "add", i, v], none =>
      leaves := leaves.set! (nat! i) ((leaves[nat! i]!).map (· + int! v))
    | _, _ => pure ()
  if !ok then return ["ILLFORMED"]
  return leaves.toList.map showV

def run (name kind : String) (ls : List (List String)) : List String :=
  match kind with
  | "bf" => [name ++ " " ++ " ".intercalate (runBF ls), name ++ ".layout " ++ layoutBF ls]
  | "enum" =>
    let (s, i) := runEnum ls
    [name ++ ".spec " ++ " ".intercalate s, name ++ ".impl " ++ " ".intercalate i]
  | "init" => [name ++ " " ++ " ".intercalate (runInit ls)]
  | _ => [name ++ " UNKNOWN-KIND"]

/-- Split the input into programs and evaluate each. -/
def runAll (text : String) : List String := Id.run do
  let mut out : Array String := #[]
  let mut name := ""
  let mut kind := ""
  let mut body : Array (List String) := #[]
  for line in (text.splitOn "\n") ++ ["prog __end__"] do
    let ws := words line
    match ws with
    | ["prog", n] =>
      if name != "" then out := out ++ (run name kind body.toList).toArray
      name := n; kind := ""; body := #[]
    | ["kind", k] => kind := k
    | [] => pure ()
    | _ => body := body.push ws
  return out.toList

end Slang.Init.Oracle
