/-
param-oracle: reads a generated program (s-expression, see `Slang.Param.SExpr`) from the file
named on the command line, or from standard input, and prints one line per meaning:

  <meaning> <v1> <v2> ...        or        <meaning> error <message>

Meanings: copy/{lr,rl}/{wblr,wbrl}/{pre,post}, ref/{lr,rl}, borrow/{lr,rl} (see
`Slang.Param.Interp.Config`).
-/
import Slang.Param.SExpr

open Slang.Param

def main (args : List String) : IO UInt32 := do
  let text ← match args with
    | [f] => IO.FS.readFile f
    | _ => (← IO.getStdin).readToEnd
  match SExpr.parseProg text with
  | .error e =>
    IO.eprintln s!"parse error: {e}"
    return 2
  | .ok p =>
    for c in Interp.allConfigs do
      match Interp.run p c with
      | .ok vs => IO.println (String.intercalate " " (c.name :: vs.map toString))
      | .error e => IO.println s!"{c.name} error {e}"
    return 0
