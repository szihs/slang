/-
The input language of `errors-oracle` and its evaluation.

A file holds programs. Each program is a line `prog NAME`, then one line `fn T TOKENS...`
per function (in index order; `T` is the error type id, or `-` for a function that does not
throw), then one line `main TOKENS...`. TOKENS is the prefix form of a statement:

  expressions  lit N | var X | bin (add|sub|mul|lt|eq) A B | and A B | or A B | cond C A B
               | call F A | try F A | none | some A | has A | val A
  statements   skip | seq A B | set X E | emit E | if C A B | iflet X E A B | while C S
               | brk | cont | ret E | throw TY E | block S | defer S
               | catch S K H1 ... HK      with each H = `h TY X S` or `h * X S` (catch-all)

For every program the oracle prints two lines:
  NAME spec   OUTCOME : V1 V2 ...    (deferred statements run after the catch body, ac = true)
  NAME unwind OUTCOME : V1 V2 ...    (deferred statements run as the error leaves, ac = false)
where the values are the printed integers and OUTCOME is `norm`, `brk`, `cont`, `ret`,
`thrw TY V` or `stuck`.
-/
import Slang.Errors.Model

namespace Slang.Errors.Oracle

open Slang.Errors

abbrev P := StateT (List String) (Except String)

def next : P String := do
  match (← get) with
  | [] => throw "unexpected end of input"
  | t :: ts => set ts; pure t

def nat : P Nat := do
  let t ← next
  match t.toNat? with
  | some n => pure n
  | none => throw s!"expected a number, got {t}"

def int : P Int := do
  let t ← next
  match t.toInt? with
  | some n => pure n
  | none => throw s!"expected an integer, got {t}"

partial def expr : P Expr := do
  match (← next) with
  | "lit" => return .lit (← int)
  | "var" => return .var (← nat)
  | "bin" =>
    let op ← match (← next) with
      | "add" => pure BinOp.add | "sub" => pure .sub | "mul" => pure .mul
      | "lt" => pure .lt | "eq" => pure .eq
      | o => throw s!"bad operator {o}"
    let a ← expr; let b ← expr
    return .bin op a b
  | "and" => do let a ← expr; let b ← expr; return .land a b
  | "or" => do let a ← expr; let b ← expr; return .lor a b
  | "cond" => do let c ← expr; let a ← expr; let b ← expr; return .cond c a b
  | "call" => do let f ← nat; let a ← expr; return .call f a
  | "try" => do let f ← nat; let a ← expr; return .tryCall f a
  | "none" => return .none
  | "some" => return .some (← expr)
  | "has" => return .hasValue (← expr)
  | "val" => return .value (← expr)
  | t => throw s!"bad expression token {t}"

mutual
partial def stmt : P Stmt := do
  match (← next) with
  | "skip" => return .skip
  | "seq" => do let a ← stmt; let b ← stmt; return .seq a b
  | "set" => do let x ← nat; let e ← expr; return .assign x e
  | "emit" => return .emit (← expr)
  | "if" => do let c ← expr; let a ← stmt; let b ← stmt; return .ite c a b
  | "iflet" => do let x ← nat; let e ← expr; let a ← stmt; let b ← stmt; return .ifLet x e a b
  | "while" => do let c ← expr; let b ← stmt; return .while c b
  | "brk" => return .brk
  | "cont" => return .cont
  | "ret" => return .ret (← expr)
  | "throw" => do let ty ← nat; let e ← expr; return .throw ty e
  | "block" => return .block (← stmt)
  | "defer" => return .defer (← stmt)
  | "catch" => do
    let body ← stmt
    let k ← nat
    let hs ← handlers k
    return .doCatch body hs
  | t => throw s!"bad statement token {t}"

partial def handlers : Nat → P Handlers
  | 0 => pure .nil
  | k + 1 => do
    let h ← next
    if h != "h" then throw s!"expected h, got {h}"
    let tyTok ← next
    let ty ← if tyTok == "*" then pure none else
      match tyTok.toNat? with
      | some n => pure (some n)
      | none => throw s!"bad clause type {tyTok}"
    let x ← nat
    let s ← stmt
    let rest ← handlers k
    return .cons ty x s rest
end

def parseStmt (toks : List String) : Except String Stmt := do
  let (s, rest) ← stmt.run toks
  if rest.isEmpty then pure s else throw s!"trailing tokens: {rest}"

def outcome : D.Out → String
  | .norm => "norm"
  | .brk => "brk"
  | .cont => "cont"
  | .ret _ => "ret"
  | .thrw e _ => s!"thrw {e.ty} {e.v}"
  | .stuck => "stuck"

def fuel : Nat := 4000

def runProgram (name : String) (fns : List Fn) (main : Stmt) : List String :=
  let p : Prog := ⟨fns, main⟩
  [true, false].map fun ac =>
    let (o, t) := D.run ac p fuel
    s!"{name} {if ac then "spec" else "unwind"} {outcome o} : {" ".intercalate (t.map toString)}"

partial def runAll (text : String) : List String := Id.run do
  let mut out : Array String := #[]
  let mut name : Option String := none
  let mut fns : Array Fn := #[]
  for line in text.splitOn "\n" do
    let toks := (line.splitOn " ").filter (· ≠ "")
    match toks with
    | "prog" :: n :: _ =>
      name := some n
      fns := #[]
    | "fn" :: ty :: rest =>
      match parseStmt rest with
      | .ok s => fns := fns.push ⟨if ty == "-" then none else ty.toNat?, s⟩
      | .error e => out := out.push s!"{name.getD "?"} parse-error {e}"
    | "main" :: rest =>
      match parseStmt rest with
      | .ok s => out := out ++ (runProgram (name.getD "?") fns.toList s).toArray
      | .error e => out := out.push s!"{name.getD "?"} parse-error {e}"
    | _ => pure ()
  return out.toList

end Slang.Errors.Oracle
