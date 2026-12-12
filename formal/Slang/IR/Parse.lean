/-
Parser for the textual IR printed by `slangc -dump-ir` (compiler at `986e2f3d82`).

The printer is `source/slang/ir/slang-ir.cpp:7878-8680`. Facts about it that the parser
relies on, with the printer function that establishes each:

* `dumpInstBody` (8530): an instruction is `[decorations] [@rate] [let  %id\t: T\t= ] expr`,
  where `let` is printed iff the instruction has a result type or uses.
* `dumpInstExpr` (8420): an integer literal prints as `<int64> : T` (`IntegerLiteralValue`,
  so a `UInt64` above 2^63 prints negative), a float literal as `<%g> : T`
  (`String::append(double)` defaults to `"%g"`, slang-string.h:549, so only six significant
  digits survive), a bool literal as `true`/`false`, a string with the Slang escape style
  (`dumpEncodeString`, 8063: `\b\f\n\r\a\t\v\'\"\\` and octal for other bytes), a pointer
  literal as `<ptr>`; every other folded instruction prints as `name(operands)`.
* `dumpInstOperandList` (8247): no parentheses when there are no operands; `call` prints its
  callee before the parenthesis.
* `dumpBlock` (8160): `block %b(` params `):` or `block %b:`; params are
  `[decorations] param %p\t: T` separated by `,`.
* `dumpIRGlobalValueWithCode` (8212): `func %f\t: T` then `;` (declaration) or `{ blocks }`.
* `dumpIRParentInst` (8291): `struct %s\t: Type[(operands)]` then `;` or `{ children }`.
* `createName` (7990): name hints are scrubbed to `[A-Za-z0-9_]` and made unique by a numeric
  suffix; a hint that ends in a digit gets `_` appended first, so names do not collide.

The parser is a `partial def` (allowed for the driver); nothing proved talks about it.
Known limits: float literals carry only the six digits `%g` printed; `Half` is read but not
executed; anything not listed in `Ty`/`Op` is kept as `other` and reported by the interpreter.
-/
import Slang.IR.Syntax
import Slang.IR.FloatBits

namespace Slang.IR.Parse

open Slang.IR

inductive Tok where
  | ident (s : String)
  | ref (s : String)
  | num (s : String)
  | str (s : String)
  | sym (c : Char)
  deriving Repr, Inhabited, BEq

def Tok.show : Tok → String
  | .ident s => s | .ref s => "%" ++ s | .num s => s | .str s => s!"\"{s}\"" | .sym c => c.toString

private def isIdChar (c : Char) : Bool := c.isAlphanum || c == '_'

/-- Decode the Slang escape style used by `dumpEncodeString` into bytes, then UTF-8. -/
private partial def lexString (cs : Array Char) (i : Nat) (acc : Array UInt8) :
    Except String (String × Nat) :=
  if h : i < cs.size then
    let c := cs[i]
    if c == '"' then
      match String.fromUTF8? (ByteArray.mk acc) with
      | some s => .ok (s, i + 1)
      | none => .error "string literal is not UTF-8"
    else if c == '\\' then
      if h2 : i + 1 < cs.size then
        let e := cs[i+1]
        let simple : Option UInt8 := match e with
          | 'n' => some 10 | 't' => some 9 | 'r' => some 13 | 'b' => some 8 | 'f' => some 12
          | 'a' => some 7 | 'v' => some 11 | '\'' => some 39 | '"' => some 34 | '\\' => some 92
          | _ => none
        match simple with
        | some b => lexString cs (i + 2) (acc.push b)
        | none =>
          if e.isDigit then
            -- octal, at most three digits
            let rec oct (j : Nat) (n : Nat) (k : Nat) : Nat × Nat :=
              if k < 3 ∧ j < cs.size ∧ cs[j]! ≥ '0' ∧ cs[j]! ≤ '7' then
                oct (j + 1) (n * 8 + (cs[j]!.toNat - '0'.toNat)) (k + 1)
              else (n, j)
            let (n, j) := oct (i + 1) 0 0
            lexString cs j (acc.push n.toUInt8)
          else .error s!"unknown escape \\{e}"
      else .error "unterminated escape"
    else
      -- re-encode the character as UTF-8 bytes
      let bs := c.toString.toUTF8
      lexString cs (i + 1) (acc ++ bs.data)
  else .error "unterminated string"

partial def lex (cs : Array Char) (i : Nat) (acc : Array Tok) : Except String (Array Tok) :=
  if h : i < cs.size then
    let c := cs[i]
    if c.isWhitespace then lex cs (i + 1) acc
    else if c == '%' then
      let j := (List.range (cs.size - i - 1)).foldl (init := (i + 1, true)) (fun (j, go) _ =>
        if go && j < cs.size && isIdChar cs[j]! then (j + 1, true) else (j, false)) |>.1
      lex cs j (acc.push (.ref (String.ofList (cs.extract (i + 1) j).toList)))
    else if c.isAlpha || c == '_' then
      let rec go (j : Nat) : Nat := if j < cs.size ∧ isIdChar cs[j]! then go (j + 1) else j
      let j := go i
      lex cs j (acc.push (.ident (String.ofList (cs.extract i j).toList)))
    else if c.isDigit then
      let rec digits (j : Nat) : Nat := if j < cs.size ∧ cs[j]!.isDigit then digits (j + 1) else j
      let j := digits i
      let j := if j < cs.size ∧ cs[j]! == '.' then digits (j + 1) else j
      let j := if j < cs.size ∧ (cs[j]! == 'e' || cs[j]! == 'E') then
          let k := if j + 1 < cs.size ∧ (cs[j+1]! == '+' || cs[j+1]! == '-') then j + 2 else j + 1
          digits k
        else j
      lex cs j (acc.push (.num (String.ofList (cs.extract i j).toList)))
    else if c == '"' then
      match lexString cs (i + 1) #[] with
      | .ok (s, j) => lex cs j (acc.push (.str s))
      | .error e => .error e
    else if c == '<' then
      -- `<null>`, `<ptr>`, `<binary blob>`, `<unavailable disassembler>`
      let rec close (j : Nat) : Nat := if j < cs.size ∧ cs[j]! != '>' then close (j + 1) else j
      let j := close i
      lex cs (j + 1) (acc.push (.ident (String.ofList (cs.extract i (j + 1)).toList)))
    else lex cs (i + 1) (acc.push (.sym c))
  else .ok acc

/-! ## Token-stream parser -/

structure PState where
  toks : Array Tok
  pos : Nat

abbrev P := StateT PState (Except String)

def peek : P (Option Tok) := do
  let s ← get
  return s.toks[s.pos]?

def peekAt (k : Nat) : P (Option Tok) := do
  let s ← get
  return s.toks[s.pos + k]?

def advance : P Unit := modify fun s => { s with pos := s.pos + 1 }

def fail {α} (msg : String) : P α := do
  let s ← get
  let ctx := (s.toks.extract s.pos (s.pos + 8)).toList.map Tok.show
  throw s!"{msg} at token {s.pos}: {ctx}"

def next : P Tok := do
  match ← peek with
  | some t => advance; return t
  | none => fail "unexpected end of input"

def expectSym (c : Char) : P Unit := do
  match ← next with
  | .sym d => if c == d then pure () else fail s!"expected '{c}'"
  | _ => fail s!"expected '{c}'"

def isSym (c : Char) : P Bool := do
  match ← peek with
  | some (.sym d) => return c == d
  | _ => return false

def isIdent (s : String) : P Bool := do
  match ← peek with
  | some (.ident t) => return s == t
  | _ => return false

/-- `%name`, or `_`, which `dumpID` (slang-ir.cpp:8045) prints for an instruction with no
result type and no uses (an unused `Void` parameter, an unnamed `generic`). -/
def expectRef : P String := do
  match ← next with
  | .ref s => return s
  | .ident "_" => return "_"
  | _ => fail "expected %name"

/-- Skip a balanced bracketed group starting at an opening symbol. -/
partial def skipBalanced (openC closeC : Char) : P Unit := do
  expectSym openC
  let rec go (depth : Nat) : P Unit := do
    match ← next with
    | .sym c =>
      if c == openC then go (depth + 1)
      else if c == closeC then (if depth == 0 then pure () else go (depth - 1))
      else go depth
    | _ => go depth
  go 0

mutual
partial def parseTerm : P Term := do
  match ← next with
  | .ref s => return .ref s
  | .str s => return .str s
  | .num t =>
    expectSym ':'
    let ty ← parseTerm
    return .num t ty
  | .sym '-' =>
    let t ← match ← next with
      | .num t => pure t
      | .ident t => pure t
      | _ => fail "expected number after '-'"
    expectSym ':'
    let ty ← parseTerm
    return .num ("-" ++ t) ty
  | .ident s =>
    if (s == "nan" || s == "inf") && (← isSym ':') then
      expectSym ':'
      let ty ← parseTerm
      return .num s ty
    else if ← isSym '(' then
      let args ← parseArgs
      return .app s args
    else return .app s []
  | t => fail s!"unexpected token {t.show} in term"

partial def parseArgs : P (List Term) := do
  expectSym '('
  if ← isSym ')' then advance; return []
  let rec go (acc : Array Term) : P (List Term) := do
    let t ← parseTerm
    let acc := acc.push t
    if ← isSym ',' then advance; go acc
    else expectSym ')'; return acc.toList
  go #[]
end

/-! ## From terms to types and operands -/

def intTyOf? : String → Option (Nat × Bool)
  | "Int" => some (32, true) | "UInt" => some (32, false)
  | "Int8" => some (8, true) | "UInt8" => some (8, false)
  | "Int16" => some (16, true) | "UInt16" => some (16, false)
  | "Int64" => some (64, true) | "UInt64" => some (64, false)
  | "IntPtr" => some (64, true) | "UIntPtr" => some (64, false)
  | _ => none

def termNat? : Term → Option Nat
  | .num t _ => t.toNat?
  | _ => none

partial def toTy : Term → Ty
  | .ref n => .named n
  | .app h args =>
    match intTyOf? h with
    | some (w, s) => .int w s
    | none =>
      match h, args with
      | "Bool", _ => .bool
      | "Half", _ => .float 16
      | "Float", _ => .float 32
      | "Double", _ => .float 64
      | "Void", _ => .void
      | "String", _ => .str
      | "NativeString", _ => .str
      | "Vec", [t, n] => match termNat? n with
        | some k => .vec (toTy t) k
        | none => .other "Vec(generic size)"
      | "Mat", t :: r :: c :: rest => match termNat? r, termNat? c with
        | some r, some c => .mat (toTy t) r c (match rest with | [l] => termNat? l == some 2 | _ => false)
        | _, _ => .other "Mat(generic size)"
      | "Array", [t, n] => match termNat? n with
        | some k => .arr (toTy t) k
        | none => .other "Array(generic size)"
      | "Ptr", t :: _ => .ptr (toTy t)
      | "OutParam", t :: _ => .ptr (toTy t)
      | "BorrowInOutParam", t :: _ => .ptr (toTy t)
      | "BorrowInParam", t :: _ => .ptr (toTy t)
      | "RefParam", t :: _ => .ptr (toTy t)
      | "InOutParam", t :: _ => .ptr (toTy t)
      -- A constant buffer or parameter block is used through `get_field_addr`/`load` like a
      -- pointer to its element (`%globalParams : ConstantBuffer(%GlobalParams, ...)`).
      | "RateQualified", [_, t] => toTy t
      | "ConstantBuffer", t :: _ => .ptr (toTy t)
      | "ParameterBlock", t :: _ => .ptr (toTy t)
      | "RWStructuredBuffer", t :: _ => .buffer h (toTy t)
      | "StructuredBuffer", t :: _ => .buffer h (toTy t)
      | "RasterizerOrderedStructuredBuffer", t :: _ => .buffer h (toTy t)
      | "RWByteAddressBuffer", _ => .buffer h .void
      | "ByteAddressBuffer", _ => .buffer h .void
      | "RasterizerOrderedByteAddressBuffer", _ => .buffer h .void
      | h, _ => .other h
  | _ => .other "?"

/-- Parse `[-]digits[.digits][e[+-]digits]` into `(mantissa, negative, decimalExponent)`,
with the value `mantissa * 10^decimalExponent`. -/
def parseDecimal (s : String) : Option (Bool × Nat × Int) := do
  let (neg, s) := if s.startsWith "-" then (true, s.drop 1) else (false, s)
  let s := s.toString
  let (mant, ex) := match s.splitOn "e" with
    | [m, e] => (m, e)
    | _ => match s.splitOn "E" with
      | [m, e] => (m, e)
      | _ => (s, "0")
  let ex := if ex.startsWith "+" then (ex.drop 1).toString else ex
  let e ← ex.toInt?
  let (ip, fp) := match mant.splitOn "." with
    | [a, b] => (a, b)
    | _ => (mant, "")
  let digits := ip ++ fp
  let m ← (if digits.isEmpty then some 0 else digits.toNat?)
  return (neg, m, e - fp.length)

def floatOfDecimal (neg : Bool) (m : Nat) (e : Int) : Float :=
  let mag := if e ≥ 0 then Float.ofScientific (m * 10 ^ e.toNat) false 0
    else Float.ofScientific m true e.natAbs
  if neg then -mag else mag

def float32OfDecimal (neg : Bool) (m : Nat) (e : Int) : Float32 :=
  let mag := if e ≥ 0 then Float32.ofScientific (m * 10 ^ e.toNat) false 0
    else Float32.ofScientific m true e.natAbs
  if neg then -mag else mag

def floatLit (w : Nat) (t : String) : Option Val :=
  let special : Option Float := match t with
    | "nan" | "-nan" => some (0.0 / 0.0)
    | "inf" => some (1.0 / 0.0)
    | "-inf" => some (-1.0 / 0.0)
    | _ => none
  match special with
  | some f => if w == 64 then some (.f64 f) else if w == 32 then some (.f32 f.toFloat32)
    else if w == 16 then some (.f16 (FloatBits.halfOfDouble f)) else none
  | none => do
    let (neg, m, e) ← parseDecimal t
    if w == 64 then some (.f64 (floatOfDecimal neg m e))
    else if w == 32 then some (.f32 (float32OfDecimal neg m e))
    else if w == 16 then some (.f16 (FloatBits.halfOfDouble (floatOfDecimal neg m e)))
    else none

def typeHeads : List String :=
  ["Int", "UInt", "Int8", "UInt8", "Int16", "UInt16", "Int64", "UInt64", "IntPtr", "UIntPtr",
   "Bool", "Half", "Float", "Double", "Void", "String", "NativeString", "Vec", "Mat", "Array",
   "Ptr", "OutParam", "BorrowInOutParam", "BorrowInParam", "RefParam", "InOutParam"]

def toOperand (t : Term) : Operand :=
  match t with
  | .ref n => .ref n
  | .str s => .lit (.str s)
  | .app "true" [] => .lit (.bool true)
  | .app "false" [] => .lit (.bool false)
  | .app "void_constant" [] => .lit .void
  | .num txt ty =>
    match toTy ty with
    | .int w s => match txt.toInt? with
      | some i => .lit (.int w s (BitVec.ofInt w i))
      | none => .other t
    | .bool => match txt.toInt? with
      | some i => .lit (.bool (i != 0))
      | none => .other t
    | .float w => match floatLit w txt with
      | some v => .lit v
      | none => .other t
    | _ => .other t
  | .app h _ => if typeHeads.contains h then .ty (toTy t) else .other t

/-! ## Instructions, blocks, functions, module -/

structure Decos where
  hint : Option String := none
  entry : Bool := false
  semantic : Option String := none
  numThreads : Option (Nat × Nat × Nat) := none

/-- Read decorations `[...]`, keeping `nameHint` and `entryPoint`. -/
partial def parseDecos (d : Decos := {}) : P Decos := do
  if ← isSym '[' then
    advance
    let t ← parseTerm
    expectSym ']'
    let d := match t with
      | .app "nameHint" [.str s] => { d with hint := some s }
      | .app "entryPoint" _ => { d with entry := true }
      | .app "semantic" (.str s :: _) => { d with semantic := some s }
      | .app "numThreads" [x, y, z] => match termNat? x, termNat? y, termNat? z with
        | some x, some y, some z => { d with numThreads := some (x, y, z) }
        | _, _, _ => d
      | _ => d
    parseDecos d
  else return d

def skipRate : P Unit := do
  if ← isSym '@' then
    advance
    let _ ← parseTerm
    pure ()

/-- `op[(args)]`, with `call %f(args)` special-cased. Returns the op name and operands. -/
def parseOpExpr : P (String × List Term) := do
  match ← next with
  | .ident name =>
    if name == "call" then
      let callee ← parseTerm
      let args ← if ← isSym '(' then parseArgs else pure []
      return (name, callee :: args)
    else
      let args ← if ← isSym '(' then parseArgs else pure []
      return (name, args)
  | t => fail s!"expected instruction name, got {t.show}"

/-- One instruction line: `[@rate] [let %id : T =] expr`. -/
def parseInstLine : P (Option String × Term × String × List Term) := do
  let _ ← parseDecos
  skipRate
  if ← isIdent "let" then
    advance
    let id ← expectRef
    expectSym ':'
    let ty ← parseTerm
    expectSym '='
    let (op, args) ← parseOpExpr
    return (some id, ty, op, args)
  else
    let (op, args) ← parseOpExpr
    return (none, .app "Void" [], op, args)

def refName : Term → Option String
  | .ref n => some n
  | _ => none

def termToTerminator (op : String) (args : List Term) : Option Terminator :=
  let ops := args.map toOperand
  match op, args with
  | "return_val", [v] => some (.ret (toOperand v))
  | "unconditionalBranch", t :: rest => (refName t).map fun t => .br t (rest.map toOperand)
  | "loop", t :: b :: c :: rest => do
      return .loop (← refName t) (← refName b) (← refName c) (rest.map toOperand)
  | "ifElse", [c, t, f, m] => do
      return .ifElse (toOperand c) (← refName t) (← refName f) (← refName m)
  | "conditionalBranch", [c, t, f] => do
      return .condBr (toOperand c) (← refName t) (← refName f)
  | "switch", v :: b :: d :: rest => do
      let rec pairs : List Term → Option (List (Operand × String))
        | [] => some []
        | cv :: cb :: more => do return (toOperand cv, ← refName cb) :: (← pairs more)
        | _ => none
      return .switch (toOperand v) (← refName b) (← refName d) (← pairs rest)
  | "unreachable", [] => some .unreachable
  | "missingReturn", [] => some .missingReturn
  | "GenericAsm", .str t :: _ => some (.asm t)
  | op, _ =>
      let _ := ops
      if ["throw", "tryCall", "targetSwitch", "defer", "yield", "GenericAsm"].contains op then
        some (.other op) else none

def isTerminatorName (op : String) : Bool :=
  ["return_val", "unconditionalBranch", "loop", "ifElse", "conditionalBranch", "switch",
   "unreachable", "missingReturn", "throw", "tryCall", "targetSwitch", "defer", "yield",
   "GenericAsm"].contains op

partial def parseBlock : P Block := do
  let _ ← parseDecos
  unless ← isIdent "block" do fail "expected block"
  advance
  let name ← expectRef
  let mut params : Array ((String × Ty) × Option String) := #[]
  if ← isSym '(' then
    advance
    let rec go (acc : Array ((String × Ty) × Option String)) : P (Array ((String × Ty) × Option String)) := do
      let d ← parseDecos
      unless ← isIdent "param" do fail "expected param"
      advance
      let p ← expectRef
      expectSym ':'
      let t ← parseTerm
      let acc := acc.push ((p, toTy t), d.semantic)
      if ← isSym ',' then advance; go acc
      else expectSym ')'; return acc
    params ← go #[]
  expectSym ':'
  let rec body (acc : Array Inst) : P (List Inst × Terminator) := do
    let (res, ty, op, args) ← parseInstLine
    if isTerminatorName op then
      match termToTerminator op args with
      | some t => return (acc.toList, t)
      | none => fail s!"malformed terminator {op}"
    else
      let inst : Inst := { res, ty := toTy ty, op := Op.ofName op, args := args.map toOperand }
      body (acc.push inst)
  let (insts, term) ← body #[]
  return { name, params := params.toList.map (·.1), insts, term, sems := params.toList.map (·.2) }

partial def parseBlocks (acc : Array Block) : P (List Block) := do
  if ← isSym '}' then advance; return acc.toList
  let b ← parseBlock
  parseBlocks (acc.push b)

/-- `field(%key, T)` children of a struct. -/
partial def parseFields (acc : Array (String × Ty)) : P (List (String × Ty)) := do
  if ← isSym '}' then advance; return acc.toList
  let (_, _, op, args) ← parseInstLine
  match op, args with
  | "field", [.ref k, t] => parseFields (acc.push (k, toTy t))
  | _, _ => parseFields acc

def funcRetTy : Term → Ty
  | .app "Func" (r :: _) => toTy r
  | _ => .other "?"

partial def parseModuleItems (m : Module) : P Module := do
  match ← peek with
  | none => return { m with structs := m.structs.reverse, globals := m.globals.reverse,
                            funcs := m.funcs.reverse, skipped := m.skipped.reverse,
                            gvars := m.gvars.reverse }
  | some _ =>
    let d ← parseDecos
    skipRate
    match ← peek with
    | some (.ident "func") =>
      advance
      let name ← expectRef
      expectSym ':'
      let ty ← parseTerm
      if ← isSym ';' then
        advance
        let f : Func := { name, hint := d.hint, isEntry := d.entry, retTy := funcRetTy ty, blocks := [] }
        parseModuleItems { m with funcs := f :: m.funcs }
      else
        expectSym '{'
        let blocks ← parseBlocks #[]
        let f : Func := { name, hint := d.hint, isEntry := d.entry, retTy := funcRetTy ty, blocks,
                          numThreads := d.numThreads }
        parseModuleItems { m with funcs := f :: m.funcs }
    | some (.ident "struct") =>
      advance
      let name ← expectRef
      expectSym ':'
      let _ ← parseTerm
      if ← isSym '(' then let _ ← parseArgs
      if ← isSym ';' then
        advance
        parseModuleItems { m with structs := { name, fields := [] } :: m.structs }
      else
        expectSym '{'
        let fields ← parseFields #[]
        parseModuleItems { m with structs := { name, fields } :: m.structs }
    | some (.ident "let") =>
      let (res, ty, op, args) ← parseInstLine
      let inst : Inst := { res, ty := toTy ty, op := Op.ofName op, args := args.map toOperand }
      let hints := match res, d.hint with
        | some r, some h => (r, h) :: m.hints
        | _, _ => m.hints
      parseModuleItems { m with globals := inst :: m.globals, hints }
    | some (.ident "global_var") =>
      advance
      let name ← expectRef
      expectSym ':'
      let ty ← parseTerm
      let blocks ← if ← isSym '{' then (do advance; parseBlocks #[]) else
        (do if ← isSym ';' then advance
            pure [])
      let hints := match d.hint with
        | some h => (name, h) :: m.hints
        | none => m.hints
      parseModuleItems { m with gvars := (name, (match toTy ty with | .ptr t => t | t => t), blocks) :: m.gvars, hints }
    | some (.ident h) =>
      -- `global_var %x : T { ... }`, `generic %g : T { ... }`, `witness_table %w : T(...) {}`,
      -- or a bare expression such as `Poison`.
      match ← peekAt 1 with
      | some (.ref _) | some (.ident "_") =>
        advance
        let _ ← expectRef
        expectSym ':'
        let _ ← parseTerm
        if ← isSym '(' then let _ ← parseArgs
        if ← isSym ';' then advance
        else if ← isSym '{' then skipBalanced '{' '}'
        parseModuleItems { m with skipped := h :: m.skipped }
      | _ =>
        let _ ← parseOpExpr
        parseModuleItems m
    | some t => fail s!"unexpected top-level token {t.show}"
    | none => parseModuleItems m

/-- Cut the section printed after pass `pass` (the last one, if the pass ran several times). -/
def rtrim (s : String) : String :=
  String.ofList (s.toList.reverse.dropWhile Char.isWhitespace).reverse

def sectionAfter (text : String) (pass : String) : Option String :=
  let lines := text.splitOn "\n"
  let header := s!"### AFTER {pass}:"
  let idxs := (lines.zipIdx).filterMap fun (l, i) => if rtrim l == header then some i else none
  match idxs.getLast? with
  | none => none
  | some i =>
    let rest := lines.drop (i + 1)
    let body := rest.takeWhile (fun l => rtrim l != "###")
    some ("\n".intercalate body)

def parseModule (text : String) : Except String Module := do
  let toks ← lex text.toList.toArray 0 #[]
  let (m, _) ← (parseModuleItems { structs := [], globals := [], funcs := [], skipped := [] }).run
    { toks, pos := 0 }
  return m

end Slang.IR.Parse
