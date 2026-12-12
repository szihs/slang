/-
Reader for the program text that `tools/param_diff.py` writes.

  prog   := (prog (globals N) (inputs v...) fn...)        function 0 is main
  fn     := (fn NLOCALS (params (MODE SIZE)...) (body S...))   MODE: in | out | inout
  S      := (set P X) | (adds P X) | (do X) | (emit X) | (ret X)
  P      := (g BASE SIZE (STRIDE X)...) | (l BASE SIZE (STRIDE X)...) | (swz P...) | (acc P K)
  X      := (lit N) | (inp K) | (rd P) | (add X X) | (sub X X) | (mul X X) | (mod X N)
          | (call F A...) | (pinc P) | (ppre P)
  A      := (e X) | (p P)
-/
import Slang.Param.Interp

namespace Slang.Param.SExpr
open Slang.Param.Interp

inductive Sx | atom (s : String) | list (xs : List Sx)
  deriving Inhabited

partial def tokenize (s : String) : List String :=
  let rec go (cs : List Char) (cur : String) (acc : Array String) : Array String :=
    match cs with
    | [] => if cur.isEmpty then acc else acc.push cur
    | c :: rest =>
      if c == '(' || c == ')' then
        let acc := if cur.isEmpty then acc else acc.push cur
        go rest "" (acc.push (String.singleton c))
      else if c.isWhitespace then
        go rest "" (if cur.isEmpty then acc else acc.push cur)
      else go rest (cur.push c) acc
  (go s.toList "" #[]).toList

partial def parseSx : List String → Except String (Sx × List String)
  | "(" :: rest => do
    let mut xs : Array Sx := #[]
    let mut r := rest
    repeat
      match r with
      | ")" :: r' => return (.list xs.toList, r')
      | [] => throw "unbalanced"
      | _ =>
        let (x, r') ← parseSx r
        xs := xs.push x
        r := r'
    throw "unreachable"
  | ")" :: _ => throw "unexpected )"
  | t :: rest => return (.atom t, rest)
  | [] => throw "empty"

def toInt : Sx → Except String Int
  | .atom s => match s.toInt? with
    | some v => return v
    | none => throw s!"not an integer: {s}"
  | _ => throw "expected an integer"

def toNat (x : Sx) : Except String Nat := do
  let v ← toInt x
  if v < 0 then throw "expected a natural number" else return v.toNat

mutual
partial def toPlace : Sx → Except String Place
  | .list (.atom "g" :: b :: n :: dyn) => mkVar true b n dyn
  | .list (.atom "l" :: b :: n :: dyn) => mkVar false b n dyn
  | .list (.atom "swz" :: ps) => return .swz (← ps.mapM toPlace)
  | .list [.atom "acc", q, k] => return .acc (← toPlace q) (← toInt k)
  | _ => throw "bad place"

partial def mkVar (glob : Bool) (b n : Sx) (dyn : List Sx) : Except String Place := do
  let ds ← dyn.mapM fun d => match d with
    | .list [s, x] => do return ((← toNat s), (← toX x))
    | _ => throw "bad index"
  return .var glob (← toNat b) (← toNat n) ds

partial def toX : Sx → Except String X
  | .list [.atom "lit", n] => return .lit (← toInt n)
  | .list [.atom "inp", k] => return .inp (← toNat k)
  | .list [.atom "rd", q] => return .rd (← toPlace q)
  | .list [.atom "add", a, b] => return .add (← toX a) (← toX b)
  | .list [.atom "sub", a, b] => return .sub (← toX a) (← toX b)
  | .list [.atom "mul", a, b] => return .mul (← toX a) (← toX b)
  | .list [.atom "mod", a, n] => return .md (← toX a) (← toNat n)
  | .list (.atom "call" :: f :: args) => return .call (← toNat f) (← args.mapM toArg)
  | .list [.atom "pinc", q] => return .pinc (← toPlace q)
  | .list [.atom "ppre", q] => return .ppre (← toPlace q)
  | _ => throw "bad expression"

partial def toArg : Sx → Except String Arg
  | .list [.atom "e", x] => return .e (← toX x)
  | .list [.atom "p", q] => return .p (← toPlace q)
  | _ => throw "bad argument"
end

def toS : Sx → Except String S
  | .list [.atom "set", q, x] => return .set (← toPlace q) (← toX x)
  | .list [.atom "adds", q, x] => return .adds (← toPlace q) (← toX x)
  | .list [.atom "do", x] => return .exp (← toX x)
  | .list [.atom "emit", x] => return .emit (← toX x)
  | .list [.atom "ret", x] => return .ret (← toX x)
  | _ => throw "bad statement"

def toMode : String → Except String Mode
  | "in" => return .inn
  | "out" => return .out
  | "inout" => return .inout
  | m => throw s!"bad mode {m}"

def toFunc : Sx → Except String Func
  | .list [.atom "fn", n, .list (.atom "params" :: ps), .list (.atom "body" :: ss)] => do
    let params ← ps.mapM fun q => match q with
      | .list [.atom m, sz] => do return ((← toMode m), (← toNat sz))
      | _ => throw "bad parameter"
    return { nlocals := ← toNat n, params := params, body := ← ss.mapM toS }
  | _ => throw "bad function"

def toProg : Sx → Except String Prog
  | .list (.atom "prog" :: .list [.atom "globals", n] :: .list (.atom "inputs" :: vs) :: fs) => do
    return { nglobals := ← toNat n, inputs := (← vs.mapM toInt).toArray,
             funcs := (← fs.mapM toFunc).toArray }
  | _ => throw "bad program"

def parseProg (s : String) : Except String Prog := do
  let (x, rest) ← parseSx (tokenize s)
  if !rest.isEmpty then throw "trailing text"
  toProg x

end Slang.Param.SExpr
