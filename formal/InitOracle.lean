/-
init-oracle: expected printed values for the programs `tools/init_diff.py` generates.

Usage: init-oracle FILE   (program descriptions; see Slang/Init/Oracle.lean)
-/
import Slang.Init.Oracle

def main (args : List String) : IO UInt32 := do
  match args with
  | [path] =>
    let text ← IO.FS.readFile path
    for l in Slang.Init.Oracle.runAll text do
      IO.println l
    return 0
  | _ =>
    IO.eprintln "usage: init-oracle FILE"
    return 2
