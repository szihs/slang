/-
Syntax of the Slang IR subset that the Lean interpreter runs.

Compiler at `986e2f3d82`. The input is the textual IR that `slangc -dump-ir` prints
(`source/slang/ir/slang-ir.cpp:8063-8680`, `dumpInst` and its helpers). The shape of the
data below follows that printer:

* a module is a list of global instructions (`dumpIRModule`);
* a function is `func %name : Func(R, P...)` followed by blocks (`dumpIRGlobalValueWithCode`);
* a block is `block %name(param %p : T, ...):` followed by instructions, the last of which is
  a terminator (`dumpBlock`; docs/design/ir.md:109-131 for block parameters as phis);
* an ordinary instruction is `[@Rate] [let %id : T =] op[(operands)]`, except `call`, which
  prints its callee before the parenthesis (`dumpInstOperandList`, slang-ir.cpp:8247);
* constants and types are folded into their uses (`shouldFoldInstIntoUses`): an integer
  literal is `<int64> : T`, a float literal is `<%g> : T`, a bool literal is `true`/`false`,
  a string literal is a Slang-escaped quoted string.

Instruction names are the Lua keys of `source/slang/ir/slang-ir-insts.lua` (for example
`and` is bitwise and, `logicalAnd` is `&&`; slang-ir-insts.lua:1692-1706).
-/
namespace Slang.IR

/-- A generic parsed term: what the dump prints for an operand or a type. -/
inductive Term where
  /-- `%name`: a reference to a named instruction (value, block, function, struct, key). -/
  | ref (name : String)
  /-- An identifier with an optional parenthesised argument list, e.g. `Int`, `Vec(Float, 3 : Int)`. -/
  | app (head : String) (args : List Term)
  /-- A numeric literal `<text> : <type>`; the text is kept as printed. -/
  | num (text : String) (ty : Term)
  /-- A string literal (already unescaped). -/
  | str (s : String)
  deriving Repr, Inhabited, BEq

/-- IR types that the interpreter distinguishes. -/
inductive Ty where
  /-- `Int`, `UInt`, `Int8`..`UInt64`, `IntPtr`, `UIntPtr` (pointer-sized integers are 64 bits
  on the hosts we run). -/
  | int (width : Nat) (signed : Bool)
  | bool
  /-- `Half` (16), `Float` (32), `Double` (64). -/
  | float (width : Nat)
  | void
  | vec (elem : Ty) (n : Nat)
  /-- `Mat(T, rows, cols, layout)`: represented row by row as a value; `colMajor` is the
  layout operand (`SLANG_MATRIX_LAYOUT_COLUMN_MAJOR = 2`, include/slang.h:900-901), which
  decides how the matrix is laid out in buffer memory. -/
  | mat (elem : Ty) (rows cols : Nat) (colMajor : Bool)
  | arr (elem : Ty) (n : Nat)
  /-- A `struct` declared at module scope, by its dump name. -/
  | named (name : String)
  /-- `Ptr(T, ...)`, `OutParam(T)`, `BorrowInOutParam(T)`, `RefParam(T)`, `BorrowInParam(T)`. -/
  | ptr (elem : Ty)
  /-- `String`, `NativeString`. -/
  | str
  /-- `RWStructuredBuffer(T, ...)`, `StructuredBuffer(T, ...)` (`elem = T`) and
  `RWByteAddressBuffer`, `ByteAddressBuffer` (`elem = void`); `kind` is the dump head. -/
  | buffer (kind : String) (elem : Ty)
  /-- Anything else (kept for diagnostics). -/
  | other (head : String)
  deriving Repr, Inhabited, BEq

/-- One step of a pointer path into an aggregate. -/
inductive PathElem where
  | field (key : String)
  | index (i : Nat)
  deriving Repr, Inhabited, BEq, DecidableEq

/-- Run-time values. Integers carry their width and signedness, which the IR takes from the
instruction's type. Floats are for execution only; no theorem depends on them. -/
inductive Val where
  | int (w : Nat) (signed : Bool) (v : BitVec w)
  | bool (b : Bool)
  /-- binary16, by its bits. -/
  | f16 (b : BitVec 16)
  | f32 (x : Float32)
  | f64 (x : Float)
  | str (s : String)
  /-- Vector, array, or matrix (a list of row vectors). -/
  | arr (xs : List Val)
  /-- Struct value: field key (dump name of the `key` inst) and value, in declaration order. -/
  | struct (fs : List (String × Val))
  /-- Pointer: a store cell and a path inside the value stored there. -/
  | ptr (cell : Nat) (path : List PathElem)
  /-- A buffer resource: an index into the state's buffer table. -/
  | buf (id : Nat)
  /-- Pointer to element `idx` of structured buffer `id`, then `path` inside that element. -/
  | bptr (id : Nat) (idx : Nat) (path : List PathElem)
  | void
  /-- Contents of a `var` that has not been written. Using it in a computation is an error. -/
  | undef
  deriving Inhabited

/-- Operands as the interpreter sees them. -/
inductive Operand where
  | ref (name : String)
  | lit (v : Val)
  | ty (t : Ty)
  /-- A folded operand the interpreter does not understand. -/
  | other (t : Term)
  deriving Inhabited

inductive BinOp where
  | add | sub | mul | div | irem | frem | shl | shr
  | bitAnd | bitOr | bitXor | logicalAnd | logicalOr
  | eq | ne | lt | le | gt | ge
  deriving Repr, Inhabited, BEq, DecidableEq

inductive UnOp where
  | neg | not | bitNot
  deriving Repr, Inhabited, BEq, DecidableEq

inductive CastOp where
  | intCast | floatCast | castIntToFloat | castFloatToInt | bitCast
  deriving Repr, Inhabited, BEq, DecidableEq

/-- Non-terminator instruction opcodes. `other` keeps the dump name of anything unsupported. -/
inductive Op where
  | bin (o : BinOp)
  | un (o : UnOp)
  | cast (o : CastOp)
  | select
  | makeStruct | makeVector | makeArray | makeArrayFromElement | makeVectorFromScalar
  | makeMatrix | makeMatrixFromScalar
  /-- `makeTuple` and `makeValuePack` (slang-ir-insts.lua:1180-1182): an ordered tuple of the
  operands, which `lowerTuples` later turns into a `makeStruct`. -/
  | makeTuple
  | getField | getFieldAddr | getElement | getElementPtr | getOffsetPtr | swizzle
  | var | load | store | call | printf
  | loadFromUninitializedMemory | defaultConstruct
  | other (name : String)
  deriving Repr, Inhabited, BEq

/-- An ordinary instruction. `res` is `none` when the dump prints no `let`. -/
structure Inst where
  res : Option String
  ty : Ty
  op : Op
  args : List Operand
  deriving Inhabited

/-- Terminators (slang-ir-insts.lua:1556-1640). -/
inductive Terminator where
  | ret (v : Operand)
  | br (target : String) (args : List Operand)
  /-- `loop <target> <break> <continue> args...`: control goes to `target` with `args`. -/
  | loop (target brk cont : String) (args : List Operand)
  | ifElse (cond : Operand) (t f merge : String)
  | condBr (cond : Operand) (t f : String)
  /-- `switch <val> <break> <default> (<caseVal> <caseBlock>)*`. -/
  | switch (v : Operand) (brk dflt : String) (cases : List (Operand × String))
  | unreachable
  | missingReturn
  /-- `GenericAsm("<template>")`: the body of a core-module function whose target code is a
  call into the C++ prelude, e.g. `$P_max($0, $1)` (slang-ir-insts.lua `GenericAsm`). -/
  | asm (template : String)
  | other (name : String)
  deriving Inhabited

structure Block where
  name : String
  params : List (String × Ty)
  insts : List Inst
  term : Terminator
  /-- `semantic("SV_...")` decoration of each parameter, in order (entry points only). -/
  sems : List (Option String) := []
  deriving Inhabited

structure Func where
  name : String
  /-- Name hint or entry point name, if the dump gives one. -/
  hint : Option String
  isEntry : Bool
  retTy : Ty
  blocks : List Block
  /-- `numThreads(x, y, z)` decoration. -/
  numThreads : Option (Nat × Nat × Nat) := none
  deriving Inhabited

structure StructDecl where
  name : String
  fields : List (String × Ty)
  deriving Inhabited

structure Module where
  structs : List StructDecl
  /-- Module-scope `let` instructions (constants such as printf argument tuples). -/
  globals : List Inst
  funcs : List Func
  /-- Top-level forms the parser skipped (`generic`, `witness_table`, ...), by head word. -/
  skipped : List String
  /-- `nameHint` of module-scope `let`s (struct keys, `global_param`s): dump name ↦ hint. -/
  hints : List (String × String) := []
  /-- `global_var %x : Ptr(T) [{ initializer blocks }]`: name, pointee type, initializer. -/
  gvars : List (String × Ty × List Block) := []
  deriving Inhabited

def Module.findFunc? (m : Module) (n : String) : Option Func :=
  m.funcs.find? (·.name == n)

def Module.findStruct? (m : Module) (n : String) : Option StructDecl :=
  m.structs.find? (·.name == n)

def Func.findBlock? (f : Func) (n : String) : Option Block :=
  f.blocks.find? (·.name == n)

/-- Dump name of every opcode, for reports. -/
def BinOp.name : BinOp → String
  | .add => "add" | .sub => "sub" | .mul => "mul" | .div => "div" | .irem => "irem"
  | .frem => "frem" | .shl => "shl" | .shr => "shr" | .bitAnd => "and" | .bitOr => "or"
  | .bitXor => "xor" | .logicalAnd => "logicalAnd" | .logicalOr => "logicalOr"
  | .eq => "cmpEQ" | .ne => "cmpNE" | .lt => "cmpLT" | .le => "cmpLE" | .gt => "cmpGT"
  | .ge => "cmpGE"

def Op.ofName : String → Op
  | "add" => .bin .add | "sub" => .bin .sub | "mul" => .bin .mul | "div" => .bin .div
  | "irem" => .bin .irem | "frem" => .bin .frem | "shl" => .bin .shl | "shr" => .bin .shr
  | "and" => .bin .bitAnd | "or" => .bin .bitOr | "xor" => .bin .bitXor
  | "logicalAnd" => .bin .logicalAnd | "logicalOr" => .bin .logicalOr
  | "cmpEQ" => .bin .eq | "cmpNE" => .bin .ne | "cmpLT" => .bin .lt | "cmpLE" => .bin .le
  | "cmpGT" => .bin .gt | "cmpGE" => .bin .ge
  | "neg" => .un .neg | "not" => .un .not | "bitnot" => .un .bitNot
  | "intCast" => .cast .intCast | "floatCast" => .cast .floatCast
  | "castIntToFloat" => .cast .castIntToFloat | "castFloatToInt" => .cast .castFloatToInt
  | "bitCast" => .cast .bitCast
  | "select" => .select
  | "makeStruct" => .makeStruct | "makeVector" => .makeVector | "makeArray" => .makeArray
  | "makeArrayFromElement" => .makeArrayFromElement
  | "makeVectorFromScalar" | "MakeVectorFromScalar" => .makeVectorFromScalar
  | "makeTuple" | "makeValuePack" => .makeTuple
  | "makeMatrix" => .makeMatrix | "makeMatrixFromScalar" => .makeMatrixFromScalar
  | "get_field" => .getField | "get_field_addr" => .getFieldAddr
  | "getElement" => .getElement | "getElementPtr" => .getElementPtr
  | "getOffsetPtr" => .getOffsetPtr | "swizzle" => .swizzle
  | "var" => .var | "load" => .load | "store" => .store | "call" => .call | "Printf" => .printf
  | "LoadFromUninitializedMemory" => .loadFromUninitializedMemory
  | "defaultConstruct" => .defaultConstruct
  | s => .other s

def Op.name : Op → String
  | .bin o => o.name
  | .un .neg => "neg" | .un .not => "not" | .un .bitNot => "bitnot"
  | .cast .intCast => "intCast" | .cast .floatCast => "floatCast"
  | .cast .castIntToFloat => "castIntToFloat" | .cast .castFloatToInt => "castFloatToInt"
  | .cast .bitCast => "bitCast"
  | .select => "select"
  | .makeStruct => "makeStruct" | .makeVector => "makeVector" | .makeArray => "makeArray"
  | .makeArrayFromElement => "makeArrayFromElement"
  | .makeVectorFromScalar => "MakeVectorFromScalar"
  | .makeTuple => "makeTuple"
  | .makeMatrix => "makeMatrix" | .makeMatrixFromScalar => "makeMatrixFromScalar"
  | .getField => "get_field" | .getFieldAddr => "get_field_addr"
  | .getElement => "getElement" | .getElementPtr => "getElementPtr"
  | .getOffsetPtr => "getOffsetPtr" | .swizzle => "swizzle"
  | .var => "var" | .load => "load" | .store => "store" | .call => "call" | .printf => "Printf"
  | .loadFromUninitializedMemory => "LoadFromUninitializedMemory"
  | .defaultConstruct => "defaultConstruct"
  | .other s => s

end Slang.IR
