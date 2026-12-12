/-
`ir-interp`: run the entry point of a Slang IR dump with the Lean evaluator.

Usage: `ir-interp <dump-file> [--pass <name>] [--fuel <n>] [--parse-only] [--arg <s>]...
[--compute <binding-file>]`
(`--compute` runs a compute entry point over the dispatch and buffers the binding file gives,
see `Slang.IR.Compute`, and prints the output buffers as render-test does;
`--undef-reads zero|ones` makes a read of a variable before it is written yield zero or all
ones instead of stopping with undefined behaviour;
`--uninit-ones` picks all-ones instead of zero for `LoadFromUninitializedMemory`;
`--arg` gives the strings an entry point `main(int argc, NativeString* argv)` receives.)

The dump is what `slangc -dump-ir-after <pass>` writes to stderr. The section printed after
`<pass>` (default `checkUnevaluableConstExprInsts`, the last pass the `slangvm` target runs
before bytecode emission, slang-emit.cpp:1981-1993) is parsed; with no such header the whole
file is parsed.

Output: the program's printf output on stdout. On stderr, one status line
`IR-INTERP: ok exit=<n>` or `IR-INTERP: error <message>`, preceded by one
`IR-INTERP-NOTE: <text>` line per unspecified-behaviour choice the run relied on.
-/
import Slang.IR.Parse
import Slang.IR.Eval
import Slang.IR.Compute

open Slang.IR

def exitValue : Val → Int
  | .int _ s v => intValue s v
  | _ => 0

def main (args : List String) : IO UInt32 := do
  let rec opts (as : List String) (pass : String) (fuel : Nat) (parseOnly : Bool) (file : Option String)
      (pargs : List String) : String × Nat × Bool × Option String × List String :=
    match as with
    | "--pass" :: p :: rest => opts rest p fuel parseOnly file pargs
    | "--fuel" :: n :: rest => opts rest pass (n.toNat?.getD fuel) parseOnly file pargs
    | "--parse-only" :: rest => opts rest pass fuel true file pargs
    | "--uninit-ones" :: rest => opts rest pass fuel parseOnly file (pargs ++ ["\x00uninit-ones"])
    | "--arg" :: a :: rest => opts rest pass fuel parseOnly file (pargs ++ [a])
    | "--undef-reads" :: v :: rest => opts rest pass fuel parseOnly file (pargs ++ ["\x00undef=" ++ v])
    | "--compute" :: b :: rest => opts rest pass fuel parseOnly file (pargs ++ ["\x00compute=" ++ b])
    | f :: rest => opts rest pass fuel parseOnly (some f) pargs
    | [] => (pass, fuel, parseOnly, file, pargs)
  let (pass, fuel, parseOnly, file, pargs) := opts args "checkUnevaluableConstExprInsts" 10000000 false none []
  let some file := file | IO.eprintln "usage: ir-interp <dump-file> [--pass P] [--fuel N]"; return 2
  let text ← IO.FS.readFile file
  let body := (Parse.sectionAfter text pass).getD text
  match Parse.parseModule body with
  | .error e =>
    IO.eprintln s!"IR-INTERP: error parse: {e}"
    return 3
  | .ok m =>
    if parseOnly then
      IO.println s!"structs={m.structs.length} globals={m.globals.length} funcs={m.funcs.length} skipped={m.skipped}"
      for f in m.funcs do
        IO.println s!"func %{f.name} hint={f.hint} entry={f.isEntry} blocks={f.blocks.length} insts={(f.blocks.map (·.insts.length)).sum}"
      return 0
    if let some cb := pargs.find? (·.startsWith "\x00compute=") then
      let spec := Compute.parseSpec (← IO.FS.readFile (cb.drop "\x00compute=".length).toString)
      let undefReads : Option Bool :=
        if pargs.contains "\x00undef=zero" then some false
        else if pargs.contains "\x00undef=ones" then some true else none
      match Compute.run m fuel spec undefReads (pargs.contains "\x00uninit-ones") with
      | .error e =>
        IO.eprintln s!"IR-INTERP: error {e.show}"
        return 1
      | .ok (out, st) =>
        IO.print out
        unless st.out.isEmpty do IO.eprint ("IR-INTERP-PRINTF: " ++ st.out)
        for n in st.notes do IO.eprintln s!"IR-INTERP-NOTE: {n}"
        IO.eprintln "IR-INTERP: ok exit=0"
        return 0
    let ones := pargs.contains "\x00uninit-ones"
    let pargs := pargs.filter (· != "\x00uninit-ones")
    match runModule m fuel pargs ones with
    | .error e =>
      IO.eprintln s!"IR-INTERP: error {e.show}"
      return 1
    | .ok (v, st) =>
      IO.print st.out
      (← IO.getStdout).flush
      for n in st.notes do IO.eprintln s!"IR-INTERP-NOTE: {n}"
      IO.eprintln s!"IR-INTERP: ok exit={exitValue v}"
      return 0
