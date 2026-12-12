/-
Oracle for formal/tools/lex_diff.py. Reads one request per line on stdin and
prints one JSON object per line:

  lit <0|1> <spelling>   numeric literal (second field: preceded by unary minus)
  chr <spelling>         character literal, quotes included
  pp <tokens...>         `#if` expression, tokens separated by spaces

The spec model is `Slang.Lex.Spec`, the implementation model `Slang.Lex.Impl`,
the `#if` models `Slang.Lex.PP.Impl` and `Slang.Lex.PP.C`.
-/
import Slang.Lex.Spec
import Slang.Lex.Impl
import Slang.Lex.PP

open Slang.Lex

def jStr (s : String) : String := "\"" ++ (s.replace "\\" "\\\\" |>.replace "\"" "\\\"") ++ "\""
def jOpt {α} (f : α → String) : Option α → String
  | some a => f a
  | none => "null"
def jList (xs : List Nat) : String := "[" ++ ",".intercalate (xs.map toString) ++ "]"

def litReq (neg : Bool) (s : String) : String :=
  let sp := Spec.outcome s.toList neg
  let im := Impl.outcome s.toList neg
  let spJ := jOpt (fun (t, b, w) =>
    "{\"ty\":" ++ jStr t.name ++ ",\"bits\":" ++ toString b ++ ",\"warn\":" ++ toString w ++ "}") sp
  let imJ := "{\"accepted\":" ++ toString im.accepted ++ ",\"ty\":" ++ jOpt (fun t => jStr (Ty.name t)) im.ty ++
    ",\"bits\":" ++ toString im.bits ++ ",\"diags\":" ++ jList im.diags ++ "}"
  "{\"spec\":" ++ spJ ++ ",\"impl\":" ++ imJ ++ "}"

def chrReq (s : String) : String :=
  "{\"spec\":" ++ jOpt toString (Spec.charLit s.toList) ++ ",\"impl\":" ++
    jOpt toString (Impl.charLit s.toList) ++ "}"

def ppReq (s : String) : String :=
  let ((v, err), c) := PP.cmpIf s
  "{\"impl\":{\"value\":" ++ toString v ++ ",\"error\":" ++ toString err ++ "},\"c\":" ++
    jOpt toString c ++ "}"

partial def loop (h : IO.FS.Stream) (o : IO.FS.Stream) : IO Unit := do
  let line ← h.getLine
  if line.isEmpty then return
  let line : String := String.ofList (line.toList.reverse.dropWhile (fun c => c == '\n' || c == '\r') |>.reverse)
  let out :=
    if line.startsWith "lit " then
      let rest := String.ofList (line.toList.drop 4)
      litReq (rest.startsWith "1") (String.ofList (rest.toList.drop 2))
    else if line.startsWith "chr " then chrReq (String.ofList (line.toList.drop 4))
    else if line.startsWith "pp " then ppReq (String.ofList (line.toList.drop 3))
    else "{\"error\":\"bad request\"}"
  o.putStrLn out
  o.flush
  loop h o

def main : IO Unit := do
  loop (← IO.getStdin) (← IO.getStdout)
