/-
cap-gen: a drop-in for tools/slang-capability-generator, written in Lean.

    cap-gen <capdef> [--target-directory DIR] [--doc PATH]

Reads the capdef file, and writes into DIR (default: the capdef's directory)
  slang-generated-capability-defs.h
  slang-generated-capability-defs-impl.h
  slang-lookup-capability-defs.cpp
and the user-guide page to PATH. The behaviour of `main`
(capability-generator-main.cpp:1399-1479) is kept: a parse error writes
nothing and exits 1; an error found while expanding definitions (20005,
20006) still writes every file and exits 1; warnings do not change the exit
code; files whose content is unchanged (ignoring leading and trailing spaces
and tabs) are not rewritten.

The canonical representations come from `Slang.Capability.Generator`
(`canonicalD`, `canonicalize`), the functions the theorems in
Slang/Capability/ are about.
-/
import Slang.Capability.Gen.Emit
import Slang.Capability.Gen.PerfectHash
import Slang.Capability.Gen.Theorems

open Slang.Capability.Gen

def argAfter (args : List String) (flag : String) : Option String :=
  match args with
  | a :: b :: rest => if a == flag then some b else argAfter (b :: rest) flag
  | _ => none

/-- What `File::writeAllText` puts on disk: it goes through
`StreamWriter::writeSlice` (core/slang-text-io.cpp:33-67), which turns `\r` into
the platform newline, turns `\n` into the platform newline unless it follows
`\r`, and drops a `\n` at index 0 (the test is `i > 0 && slice[i - 1] != '\r'`).
The documentation page starts with `\n`, so its first line is lost. -/
def textModeBytes (content : String) : String :=
  let nl := if System.Platform.isWindows then "\r\n" else "\n"
  let cs := content.toList
  let rec go : Option Char → List Char → List String
    | _, [] => []
    | _, '\r' :: rest => nl :: go (some '\r') rest
    | prev, '\n' :: rest =>
      (if prev.isSome && prev != some '\r' then nl else "") :: go (some '\n') rest
    | _, c :: rest => String.singleton c :: go (some c) rest
  String.join (go none cs)

/-- `writeIfChanged` (:1387-1397). -/
def writeIfChanged (path : System.FilePath) (content : String) : IO Unit := do
  if ← path.pathExists then
    let old ← IO.FS.readFile path
    if trimHoriz old == trimHoriz content then return
  IO.FS.writeFile path (textModeBytes content)

/-- `File::writeAllTextIfChanged` (core/slang-io.cpp), used for the lookup file. -/
def writeIfDifferent (path : System.FilePath) (content : String) : IO Unit := do
  if ← path.pathExists then
    if (← IO.FS.readFile path) == content then return
  IO.FS.writeFile path content

def main (args : List String) : IO UInt32 := do
  let stderr ← IO.getStderr
  let some inPath := args.head? | do
    stderr.putStrLn "Usage: cap-gen <capdef> [--target-directory DIR] [--doc PATH]"
    return 1
  -- The C++ tool scans argv[0..argc-2], so a flag in the last position has no value.
  let targetDir : System.FilePath :=
    (argAfter args "--target-directory").getD ((System.FilePath.mk inPath).parent.getD ".").toString
  let docPath := (argAfter args "--doc").getD ""
  let text ← try IO.FS.readFile inPath catch e => do
    stderr.putStrLn s!"cap-gen: cannot read {inPath}: {e}"
    return 1
  match parseCapdef text with
  | .error diags =>
    for d in diags do stderr.putStrLn d.render
    return 1
  | .ok (defs, warnings) =>
    let c := Ctx.make defs
    let (canon, genError) := c.canonicals
    let header := c.header
    let impl := c.impl canon
    let mut diags := warnings
    if genError then
      diags := diags.push ⟨.error, 0, "error while expanding definitions (20005 or 20006)"⟩
    let docExists ← if docPath.isEmpty then pure false else (System.FilePath.mk docPath).pathExists
    if !docExists then
      diags := diags.push ⟨.warning, 0, s!"could not find valid documentation output path '{docPath}'"⟩
    writeIfChanged (targetDir / "slang-generated-capability-defs.h") header
    writeIfChanged (targetDir / "slang-generated-capability-defs-impl.h") impl
    if !docPath.isEmpty then writeIfChanged docPath c.doc
    match PerfectHash.build (defs.toList.map (·.name)) with
    | none =>
      diags := diags.push ⟨.error, 0, "Unable to find a non-overlapping hash function."⟩
      for d in diags do stderr.putStrLn d.render
      return 1
    | some (salts, dest) =>
      writeIfDifferent (targetDir / "slang-lookup-capability-defs.cpp") (PerfectHash.emit salts dest)
      for d in diags do stderr.putStrLn d.render
      return if diags.any (·.sev == .error) then 1 else 0
