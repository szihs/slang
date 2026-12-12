/-
The capdef reader of tools/slang-capability-generator, in Lean.

Lexing follows the parts of compiler-core/slang-lexer.cpp that a capdef file
uses: identifiers, integer literals, `:` `=` `|` `+` `;`, line and block
comments, and newlines (for the doc-comment rule, which compares line
numbers). Any other character becomes an `other` token, which the parser
rejects, as the C++ parser does for any token type it does not expect.

Parsing transcribes `CapabilityDefParser`
(tools/slang-capability-generator/capability-generator-main.cpp:308-610),
including which tokens are consumed when comments are skipped, how
`///` doc comments and `[Header]` groups attach to the next `def`/`alias`,
and which diagnostics are errors (parse fails, no files written) and which
are warnings.
-/
import Std.Data.HashMap

namespace Slang.Capability.Gen

inductive Tok where
  | ident (s : String)
  | int (s : String)
  | colon | assign | bitOr | add | semi
  | lineComment (s : String)
  | blockComment
  | other (s : String)
  | eof
  deriving Repr, BEq, Inhabited

structure Token where
  tok : Tok
  line : Nat
  deriving Inhabited

def Tok.isComment : Tok → Bool
  | .lineComment _ | .blockComment => true
  | _ => false

def Tok.spell : Tok → String
  | .ident s | .int s | .other s | .lineComment s => s
  | .colon => ":" | .assign => "=" | .bitOr => "|" | .add => "+" | .semi => ";"
  | .blockComment => "/*...*/" | .eof => "end of file"

def isIdStart (c : Char) : Bool := c.isAlpha || c == '_'
def isIdChar (c : Char) : Bool := c.isAlphanum || c == '_'

/-- Count the newlines in a run of characters, treating `\r\n` as one
(`_handleNewLine`, slang-lexer.cpp). -/
def countLines : List Char → Nat
  | [] => 0
  | '\r' :: '\n' :: rest => 1 + countLines rest
  | '\r' :: rest => 1 + countLines rest
  | '\n' :: rest => 1 + countLines rest
  | _ :: rest => countLines rest

/-- Split off a block comment body up to and including `*/`; an unterminated
block comment runs to the end of the file without a diagnostic
(`_lexBlockComment`, slang-lexer.cpp:426-456). -/
def splitBlock : List Char → List Char × List Char
  | [] => ([], [])
  | '*' :: '/' :: rest => (['*', '/'], rest)
  | c :: rest => let (a, b) := splitBlock rest; (c :: a, b)

/-- Lex a capdef file. Each step consumes at least one character, so the
input length bounds the number of steps; `fuel` counts them. -/
def lexAux : Nat → List Char → Nat → Array Token → Array Token
  | 0, _, line, acc => acc.push ⟨.eof, line⟩
  | _ + 1, [], line, acc => acc.push ⟨.eof, line⟩
  | fuel + 1, c :: cs, line, acc =>
    match c, cs with
    | '\r', '\n' :: rest => lexAux fuel rest (line + 1) acc
    | '\r', rest => lexAux fuel rest (line + 1) acc
    | '\n', rest => lexAux fuel rest (line + 1) acc
    | ' ', rest => lexAux fuel rest line acc
    | '\t', rest => lexAux fuel rest line acc
    | '/', '/' :: rest =>
      let (body, rest') := rest.span (fun ch => ch != '\n' && ch != '\r')
      lexAux fuel rest' line (acc.push ⟨.lineComment ("//" ++ String.ofList body), line⟩)
    | '/', '*' :: rest =>
      let (body, rest') := splitBlock rest
      lexAux fuel rest' (line + countLines body) (acc.push ⟨.blockComment, line⟩)
    | ':', ':' :: rest => lexAux fuel rest line (acc.push ⟨.other "::", line⟩)
    | ':', rest => lexAux fuel rest line (acc.push ⟨.colon, line⟩)
    | '=', '=' :: rest => lexAux fuel rest line (acc.push ⟨.other "==", line⟩)
    | '=', rest => lexAux fuel rest line (acc.push ⟨.assign, line⟩)
    | '|', '|' :: rest => lexAux fuel rest line (acc.push ⟨.other "||", line⟩)
    | '|', '=' :: rest => lexAux fuel rest line (acc.push ⟨.other "|=", line⟩)
    | '|', rest => lexAux fuel rest line (acc.push ⟨.bitOr, line⟩)
    | '+', '+' :: rest => lexAux fuel rest line (acc.push ⟨.other "++", line⟩)
    | '+', '=' :: rest => lexAux fuel rest line (acc.push ⟨.other "+=", line⟩)
    | '+', rest => lexAux fuel rest line (acc.push ⟨.add, line⟩)
    | ';', rest => lexAux fuel rest line (acc.push ⟨.semi, line⟩)
    | c, rest =>
      if isIdStart c then
        let (body, rest') := rest.span isIdChar
        lexAux fuel rest' line (acc.push ⟨.ident (String.ofList (c :: body)), line⟩)
      else if c.isDigit then
        let (body, rest') := rest.span (fun ch => isIdChar ch || ch == '.')
        let s := String.ofList (c :: body)
        let t := if body.all Char.isDigit then Tok.int s else Tok.other s
        lexAux fuel rest' line (acc.push ⟨t, line⟩)
      else lexAux fuel rest line (acc.push ⟨.other (String.singleton c), line⟩)

def lex (s : String) : Array Token :=
  let cs := s.toList
  lexAux (cs.length + 1) cs 1 #[]

inductive Flavor where
  | normal | abstract | alias
  deriving BEq, Repr, Inhabited

/-- `AutoDocHeaderGroup` (:73-83): 0 Targets, 1 Stages, 2 Versions,
3 Extensions, 4 Compound, 5 Other; `none` is `Invalid`. -/
abbrev Group := Option Nat

structure Def where
  flavor : Flavor
  name : String
  /-- The `|`-separated alternatives, each a `+`-chain of earlier definitions
  (indices into the definition list). -/
  expr : List (List Nat)
  rank : Int
  doc : String
  group : Group
  deriving Inhabited

inductive Severity where
  | warning | error
  deriving BEq

structure Diag where
  sev : Severity
  line : Nat
  msg : String

def Diag.render (d : Diag) : String :=
  s!"capdef({d.line}): {if d.sev == .error then "error" else "warning"}: {d.msg}"

/-- Drop the first `n` characters. -/
def dropN (s : String) (n : Nat) : String := String.ofList (s.toList.drop n)

def asciiLower (s : String) : String := s.map Char.toLower

/-- `getAutoDocHeaderGroupFromTag` (:133-155), case-insensitive. -/
def groupOfTag (tag : String) : Option Nat :=
  match asciiLower tag with
  | "other" => some 5
  | "target" => some 0
  | "stage" => some 1
  | "ext" => some 3
  | "version" => some 2
  | "compound" => some 4
  | _ => none

/-- `UnownedStringSlice::trim` (core/slang-string.cpp:192-202): spaces and tabs
only. -/
def trimHoriz (s : String) : String :=
  let h : Char → Bool := fun c => c == ' ' || c == '\t'
  String.ofList ((s.toList.dropWhile h).reverse.dropWhile h).reverse

structure PState where
  toks : Array Token
  pos : Nat := 0
  diags : Array Diag := #[]
  defs : Array Def := #[]
  names : Std.HashMap String Nat := {}
  docComment : String := ""
  docGroup : Group := some 5
  docLine : Nat := 0

abbrev P := ExceptT Unit (StateM PState)

def cur : P Token := do
  let s ← get
  return s.toks[s.pos]?.getD ⟨.eof, 0⟩

/-- `TokenReader::advanceToken`: return the current token and move on; at the
end the reader stays on the end-of-file token. -/
def advance : P Token := do
  let t ← cur
  modify fun s => { s with pos := if s.pos + 1 < s.toks.size then s.pos + 1 else s.pos }
  return t

def diag (sev : Severity) (line : Nat) (msg : String) : P Unit :=
  modify fun s => { s with diags := s.diags.push ⟨sev, line, msg⟩ }

def fail (line : Nat) (msg : String) : P α := do
  diag .error line msg
  throw ()

/-- Skip comment tokens. Each call consumes at most the remaining tokens. -/
def skipComments : P Unit := do
  let n := (← get).toks.size
  for _ in [0:n] do
    if (← cur).tok.isComment then discard advance else break

/-- `advanceIf<SkipComments>` (:324-342): comments before the next token are
consumed whether or not the token matches. -/
def advanceIf (p : Tok → Bool) : P Bool := do
  skipComments
  if p (← cur).tok then discard advance; return true else return false

/-- `readToken<SkipComments>` (:344-364). -/
def readTok (p : Tok → Bool) (what : String) : P Token := do
  skipComments
  let t ← advance
  if p t.tok then return t
  else fail t.line s!"unexpected '{t.tok.spell}', expected {what}"

def isIdent : Tok → Bool | .ident _ => true | _ => false
def identName : Tok → String | .ident s => s | _ => ""

/-- `parseConjunction` (:373-394): names must already be defined, so a
definition cannot refer to itself or to a later one. -/
def parseConj : P (List Nat) := do
  let n := (← get).toks.size
  let mut acc : Array Nat := #[]
  for _ in [0:n + 1] do
    let t ← readTok isIdent "identifier"
    match (← get).names[identName t.tok]? with
    | some i => acc := acc.push i
    | none => fail t.line s!"undefined identifier '{identName t.tok}'"
    if !(← advanceIf (· == .add)) then break
  return acc.toList

/-- `parseExpr` (:396-408). -/
def parseExpr : P (List (List Nat)) := do
  let n := (← get).toks.size
  let mut acc : Array (List Nat) := #[]
  for _ in [0:n + 1] do
    acc := acc.push (← parseConj)
    if !(← advanceIf (· == .bitOr)) then break
  return acc.toList

def isInternal (name : String) : Bool := name.startsWith "_"

/-- Handle a line comment token in the doc-comment state (:489-534). -/
def onLineComment (t : Token) (text : String) : P Unit := do
  let content := dropN text 2
  if content.startsWith "/" then
    modify fun s => { s with docLine := t.line }
    let content := trimHoriz (dropN content 1)
    if content.startsWith "[" then
      let rest := dropN content 1
      match rest.toList.findIdx? (· == ']') with
      | some k =>
        let tag := String.ofList (rest.toList.take k)
        let g := groupOfTag tag
        if g.isNone then diag .warning t.line s!"invalid doc comment header '{tag}'"
        modify fun s => { s with docGroup := g }
        return
      | none => pure ()
    modify fun s => { s with docComment := s.docComment ++ "> " ++ content ++ "\n" }

/-- One iteration of the `parseDefs` loop (:460-604). Returns `false` at the
end of the file. -/
def parseOne : P Bool := do
  let t ← advance
  let s ← get
  if !(s.docLine + 1 == t.line) then
    modify fun s => { s with docComment := "", docGroup := some 5 }
  let flavor? : Option Flavor := match t.tok with
    | .ident "alias" => some .alias
    | .ident "abstract" => some .abstract
    | .ident "def" => some .normal
    | _ => none
  match flavor?, t.tok with
  | none, .blockComment => return true
  | none, .lineComment text => onLineComment t text; return true
  | none, .eof => return false
  | none, tok => fail t.line s!"unexpected token '{tok.spell}'"
  | some flavor, _ =>
    let nameTok ← readTok isIdent "identifier"
    let name := identName nameTok.tok
    let mut expr : List (List Nat) := []
    let mut rank : Int := 0
    let mut doc : String := ""
    let mut group : Group := some 5
    match flavor with
    | .normal =>
      if ← advanceIf (· == .colon) then expr ← parseExpr
      if ← advanceIf (· == .assign) then
        let r ← readTok (fun | .int _ => true | _ => false) "integer literal"
        rank := (match r.tok with | .int s => s.toInt? | _ => none).getD 0
      doc := (← get).docComment
      group := (← get).docGroup
      if doc.isEmpty && !isInternal name then
        diag .warning t.line s!"'{name}' requires a doc comment"
    | .alias =>
      discard <| readTok (· == .assign) "'='"
      expr ← parseExpr
      doc := (← get).docComment
      group := (← get).docGroup
      if doc.isEmpty && !isInternal name then
        diag .warning t.line s!"'{name}' requires a doc comment"
    | .abstract =>
      if ← advanceIf (· == .colon) then expr ← parseExpr
    discard <| readTok (· == .semi) "';'"
    let s ← get
    if s.names.contains name then fail t.line s!"redefinition of '{name}'"
    set { s with defs := s.defs.push { flavor, name, expr, rank, doc, group },
                 names := s.names.insert name s.defs.size }
    return true

/-- `validateInternalAtomExternalAtomPair` (:410-446): an `_x` needs an `x`. -/
def checkPairs : P Unit := do
  let defs := (← get).defs
  let keyOf (d : Def) := if isInternal d.name then dropN d.name 1 else d.name
  let counts : Std.HashMap String Nat := defs.foldl (init := {}) fun m d =>
    if d.flavor == .abstract then m else m.insert (keyOf d) (m.getD (keyOf d) 0 + 1)
  for d in defs do
    if d.flavor != .abstract && isInternal d.name && counts.getD (keyOf d) 0 == 1 then
      diag .error 0 s!"'{d.name}' has no external counterpart '{keyOf d}'"

/-- `parseDefs` (:453-609). Every token is consumed by at most one iteration,
so `toks.size + 1` iterations are enough. -/
def parseDefs : P Unit := do
  let n := (← get).toks.size
  for _ in [0:n + 1] do
    if !(← parseOne) then break
  checkPairs
  if (← get).diags.any (·.sev == .error) then throw ()

/-- Parse a capdef file: on success the definitions and the warnings, on
failure the diagnostics (the C++ tool then exits 1 and writes nothing). -/
def parseCapdef (text : String) : Except (Array Diag) (Array Def × Array Diag) :=
  match (parseDefs.run).run { toks := lex text } with
  | (.ok (), s) => .ok (s.defs, s.diags)
  | (.error (), s) => .error s.diags

end Slang.Capability.Gen
