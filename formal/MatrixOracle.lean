import Slang.Matrix.Eval

/-!
`matrix-oracle FILE`: FILE holds programs, each introduced by a line
`#prog NAME` and followed by statements of `Slang.Matrix.Eval`.  For each
program it prints `#prog NAME` and then `ok N1 N2 ...` (the printed numbers),
`ub MSG` (the program has undefined or unusable behaviour and is discarded) or
`err MSG` (the program is malformed: a harness bug).
-/

open Slang.Matrix.Eval

def flush (name : String) (lines : Array String) : IO Unit := do
  if name.isEmpty then return
  IO.println s!"#prog {name}"
  match run lines.toList with
  | .ok out => IO.println ("ok" ++ String.join (out.toList.map (fun x => s!" {x}")))
  | .error e => IO.println e

def main (args : List String) : IO UInt32 := do
  let some path := args.head? | do IO.eprintln "usage: matrix-oracle FILE"; return 2
  let text ← IO.FS.readFile path
  let mut name := ""
  let mut cur : Array String := #[]
  for l in text.splitOn "\n" do
    if l.startsWith "#prog " then
      flush name cur
      name := (l.drop 6).trimAscii.toString
      cur := #[]
    else cur := cur.push l
  flush name cur
  return 0
