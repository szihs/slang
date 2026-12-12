/-
diffflow-oracle: reads one generated program (an s-expression) from the file named on the
command line, or from standard input, runs the model `Slang.DiffFlow` and prints

  primal <y1> <y2> ...              the outputs (exec)
  fwd <x> <dy1> <dy2> ...           forward mode (fexec) for the unit tangent on input slot x
  bwd <y> <dx1> <dx2> ...           reverse mode (rexec + bwd) for the unit adjoint on output y
  itersok <true|false>              every [MaxIters] bound held (itersOK)
  ints <v1> ...                     final values of the requested integer slots
  maxabs <v>                        largest |value| in the final r store (exactness check)

or `error <message>`. Program grammar:

  (prog N (rinit (x v)...) (iinit (k v)...) (inputs x...) (outputs y...) (ints k...) STMT)
  STMT := (skip) | (seq S...) | (rset x E) | (aset base len I E) | (iset k I) | (if C S S)
        | (loop M C S S) | (brk) | (cont) | (ret) | (blk S) | (call S)
        | (for M i I I S) | (while M C S) | (dowhile M f S C) | (switch k I ((l S)...) S)
  M := - | n
  I := (ilit c) | (ivar k) | (i+ I I) | (i- I I) | (i* I I)
  E := (c v) | (v x) | (arr base len I) | (ofint I) | (+ E E) | (- E E) | (* E E) | (neg E)
  C := (rlt E E) | (rle E E) | (ilt I I) | (ile I I) | (ieq I I) | (not C) | (and C C)
     | (or C C) | (tt)
-/
import Slang.DiffFlow.Core

open Slang.DiffFlow

inductive SX where
  | atom (s : String)
  | list (xs : List SX)
  deriving Inhabited

partial def tokenize (s : String) : List String :=
  let s := s.replace "(" " ( " |>.replace ")" " ) "
  let s := s.replace "\n" " " |>.replace "\t" " " |>.replace "\r" " "
  (s.splitOn " ").filter (· ≠ "")

partial def parseSX : List String → Except String (SX × List String)
  | [] => .error "unexpected end"
  | "(" :: rest =>
    let rec go (acc : List SX) : List String → Except String (SX × List String)
      | ")" :: r => .ok (.list acc.reverse, r)
      | [] => .error "missing )"
      | toks => do
        let (x, r) ← parseSX toks
        go (x :: acc) r
    go [] rest
  | ")" :: _ => .error "unexpected )"
  | a :: rest => .ok (.atom a, rest)

def toInt (s : String) : Except String Int :=
  match s.toInt? with
  | some v => .ok v
  | none => .error s!"not an integer: {s}"

def toNat (s : String) : Except String Nat :=
  match s.toNat? with
  | some v => .ok v
  | none => .error s!"not a natural: {s}"

partial def pI : SX → Except String IExpr
  | .list [.atom "ilit", .atom c] => return .lit (← toInt c)
  | .list [.atom "ivar", .atom k] => return .var (← toNat k)
  | .list [.atom "i+", a, b] => return .add (← pI a) (← pI b)
  | .list [.atom "i-", a, b] => return .sub (← pI a) (← pI b)
  | .list [.atom "i*", a, b] => return .mul (← pI a) (← pI b)
  | _ => .error "bad int expression"

partial def pE : SX → Except String RExpr
  | .list [.atom "c", .atom c] => return .lit (← toInt c)
  | .list [.atom "v", .atom x] => return .var (← toNat x)
  | .list [.atom "arr", .atom b, .atom l, i] => return .arr (← toNat b) (← toNat l) (← pI i)
  | .list [.atom "ofint", i] => return .ofInt (← pI i)
  | .list [.atom "+", a, b] => return .add (← pE a) (← pE b)
  | .list [.atom "-", a, b] => return .sub (← pE a) (← pE b)
  | .list [.atom "*", a, b] => return .mul (← pE a) (← pE b)
  | .list [.atom "neg", a] => return .neg (← pE a)
  | _ => .error "bad float expression"

partial def pC : SX → Except String Cond
  | .list [.atom "rlt", a, b] => return .rlt (← pE a) (← pE b)
  | .list [.atom "rle", a, b] => return .rle (← pE a) (← pE b)
  | .list [.atom "ilt", a, b] => return .ilt (← pI a) (← pI b)
  | .list [.atom "ile", a, b] => return .ile (← pI a) (← pI b)
  | .list [.atom "ieq", a, b] => return .ieq (← pI a) (← pI b)
  | .list [.atom "not", a] => return .not (← pC a)
  | .list [.atom "and", a, b] => return .and (← pC a) (← pC b)
  | .list [.atom "or", a, b] => return .or (← pC a) (← pC b)
  | .list [.atom "tt"] => return .tt
  | _ => .error "bad condition"

def pM : SX → Except String (Option Nat)
  | .atom "-" => .ok none
  | .atom n => return some (← toNat n)
  | _ => .error "bad MaxIters"

partial def pS : SX → Except String Stmt
  | .list [.atom "skip"] => return .skip
  | .list (.atom "seq" :: xs) => do
    let ss ← xs.mapM pS
    return ss.foldr (fun a acc => match acc with | .skip => a | _ => .seq a acc) .skip
  | .list [.atom "rset", .atom x, e] => return .rset (← toNat x) (← pE e)
  | .list [.atom "aset", .atom b, .atom l, i, e] => return .aset (← toNat b) (← toNat l) (← pI i) (← pE e)
  | .list [.atom "iset", .atom k, i] => return .iset (← toNat k) (← pI i)
  | .list [.atom "if", c, a, b] => return .ite (← pC c) (← pS a) (← pS b)
  | .list [.atom "loop", m, c, b, k] => return .loop (← pM m) (← pC c) (← pS b) (← pS k)
  | .list [.atom "brk"] => return .brk
  | .list [.atom "cont"] => return .cont
  | .list [.atom "ret"] => return .ret
  | .list [.atom "blk", b] => return .blk (← pS b)
  | .list [.atom "call", b] => return .call (← pS b)
  | .list [.atom "for", m, .atom i, lo, hi, b] =>
    return forS (← pM m) (← toNat i) (← pI lo) (← pI hi) (← pS b)
  | .list [.atom "while", m, c, b] => return whileS (← pM m) (← pC c) (← pS b)
  | .list [.atom "dowhile", m, .atom f, b, c] => return doWhileS (← pM m) (← toNat f) (← pS b) (← pC c)
  | .list [.atom "switch", .atom k, e, .list cs, d] => do
    let cases ← cs.mapM (fun x => match x with
      | .list [.atom l, s] => do return ((← toInt l), (← pS s))
      | _ => .error "bad case")
    return switchS (← toNat k) (← pI e) cases (← pS d)
  | _ => .error "bad statement"

def pairs : SX → Except String (List (Nat × Int))
  | .list xs => xs.mapM (fun x => match x with
      | .list [.atom a, .atom b] => do return ((← toNat a), (← toInt b))
      | _ => .error "bad pair")
  | _ => .error "bad pair list"

def nats : SX → Except String (List Nat)
  | .list (_ :: xs) => xs.mapM (fun x => match x with | .atom a => toNat a | _ => .error "bad nat")
  | _ => .error "bad list"

def fuel : Nat := 10000000

def initEnv (ps : List (Nat × Int)) : Env := fun k => (ps.find? (·.1 == k)).map (·.2) |>.getD 0

def runProg (text : String) : Except String (List String) := do
  let (sx, _) ← parseSX (tokenize text)
  match sx with
  | .list [.atom "prog", .atom nS, .list (.atom "rinit" :: ri), .list (.atom "iinit" :: ii),
           inp, outp, intsS, body] => do
    let N ← toNat nS
    let r0 := initEnv (← pairs (.list ri))
    let i0 := initEnv (← pairs (.list ii))
    let ins ← nats inp
    let outs ← nats outp
    let ints ← nats intsS
    let s ← pS body
    let st : St := ⟨r0, i0⟩
    let mut lines : List String := []
    match exec fuel s st with
    | none => throw "out of fuel"
    | some (_, st1) =>
      lines := lines ++ ["primal " ++ " ".intercalate (outs.map (fun y => toString (st1.r y)))]
      for x in ins do
        match fexec fuel s st (single x 1) with
        | none => throw "fexec out of fuel"
        | some (_, _, t1) =>
          lines := lines ++ [s!"fwd {x} " ++ " ".intercalate (outs.map (fun y => toString (t1 y)))]
      for y in outs do
        match rev fuel s st (single y 1) with
        | none => throw "rev out of fuel"
        | some (_, _, a) =>
          lines := lines ++ [s!"bwd {y} " ++ " ".intercalate (ins.map (fun x => toString (a x)))]
      match rexec fuel s st with
      | none => throw "rexec out of fuel"
      | some (_, _, tp) => lines := lines ++ [s!"itersok {itersOK s tp}"]
      lines := lines ++ ["ints " ++ " ".intercalate (ints.map (fun k => toString (st1.i k)))]
      let mx := (List.range N).foldl (fun m k => max m (st1.r k).natAbs) 0
      lines := lines ++ [s!"maxabs {mx}"]
      return lines
  | _ => throw "bad program header"

def main (args : List String) : IO UInt32 := do
  let text ← match args with
    | [f] => IO.FS.readFile f
    | _ => (← IO.getStdin).readToEnd
  match runProg text with
  | .ok ls => for l in ls do IO.println l
              return 0
  | .error e => IO.println s!"error {e}"; return 1
