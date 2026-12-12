import Slang.DiffSig.Core
import Slang.DiffSig.Rules
/-
diffsig-oracle: predictions of the model in `Slang.DiffSig` for the programs that
`formal/tools/diffsig_diff.py` generates.

Input (stdin), one case per line:

  S <name> <mode> <ty> <dir> <nd> <ret> <retnd>
      mode  fwd | bwd | ff (fwd_diff(fwd_diff f)) | bf (bwd_diff(fwd_diff f))
      ty    f32 f64 f16 v2 m22 a2 S F C int tup      (type of parameter p0)
      dir   in out inout                                  nd   0 | 1   (p0 is `no_diff`)
      ret   f32 v2 F int void                             retnd 0 | 1
  B <name> <dead> <store> <ret>      body-rule case; expressions in prefix form, `_` separated:
      x0 x1 lit<k> add mul callD callN callNI noDiff detach treat

The generated function is

  [Differentiable] R f(DIR [no_diff] T p0, float x)
  { float s = [sigma(p0) +] 2.0 * x;  float t = s * s;  [p0 = mk(t);]  return mkR(t); }

with sigma(p0) the sum of all scalar components of p0 (read only for `in` / `inout`), mk(t) the
value of T whose float components are t (no_diff fields and int fields 0), and the write to a
`no_diff` p0 going through `detach(t)` (the twin `ndassign` leaves `detach` out). Inputs: every
component of p0 is 1, x is 2, every input tangent is 1, every seed of `bwd_diff` is 1.

Output, per S case:
  CASE <name> <accept|reject> <reason>
  ARG <p0|x|dres> <dir> <kind>       kind: plain pair pair2 diff absent ptr
  EXP <slang expression> <integer>    in the order the program must print them
  TWIN <twin> <accept|reject>
  END
per B case:
  BODY <name> <accept|reject> <primal> <derivative>
-/
open Slang.DiffSig

deriving instance Inhabited for Slang.DiffSig.Mode

/-- Scalar components of a parameter type: (path, is a differentiable component). -/
def comps : String → List (String × Bool)
  | "f32" | "f64" | "f16" => [("", true)]
  | "v2" => [(".x", true), (".y", true)]
  | "m22" => [("[0][0]", true), ("[0][1]", true), ("[1][0]", true), ("[1][1]", true)]
  | "a2" => [("[0]", true), ("[1]", true)]
  | "S" => [(".a", true), (".b", false), (".c", false)]
  | "F" => [(".x", true), (".y", true)]
  | "C" => [(".v", true)]
  | "tup" => [("._0", true), ("._1", true)]
  | "int" => [("", false)]
  | _ => []

/-- Paths of the components of `T.Differential` (one per differentiable component). -/
def dcomps : String → List String
  | "C" => [".y"]
  | t => ((comps t).filter (·.2)).map (·.1)

def tyOf : String → Ty
  | "f32" => .scalar .f32
  | "f64" => .scalar .f64
  | "f16" => .scalar .f16
  | "v2" => .vec .f32 2
  | "m22" => .mat .f32 2 2
  | "a2" => .arr (.scalar .f32) 2
  | "S" => .strct "S" true [(false, .scalar .f32), (true, .scalar .f32), (false, .scalar .i32)]
  | "F" => .strct "F" true [(false, .scalar .f32), (false, .scalar .f32)]
  | "C" => .custom "C" (.strct "CD" true [(false, .scalar .f32)])
  | "tup" => .tuple [.scalar .f32, .scalar .f32]
  | "int" => .scalar .i32
  | "void" => .void
  | _ => .void

def dirOf : String → Dir
  | "out" => .out
  | "inout" => .inout
  | _ => .inn

def dirName : Dir → String
  | .inn => "in" | .out => "out" | .inout => "inout" | .ref => "ref"

/-- How an argument is passed, from its type in the derivative signature. -/
def kindOf (orig : Ty) (t : Ty) : String :=
  match t with
  | .pair (.pair _) => "pair2"
  | .pair _ => "pair"
  | .ptrPair _ => "ptr"
  | _ => if isDiff orig && !(tyEq t orig) then "diff" else "plain"

structure Case where
  name : String
  mode : String
  ty : String
  dir : String
  nd : Bool
  ret : String
  retnd : Bool

def sigOf (c : Case) : Sig :=
  { params := [{ dir := dirOf c.dir, noDiff := c.nd, ty := tyOf c.ty },
               { dir := .inn, noDiff := false, ty := .scalar .f32 }],
    ret := tyOf c.ret, retNoDiff := c.retnd }

def modesOf : String → List Mode
  | "fwd" => [.fwd] | "bwd" => [.bwd] | "ff" => [.fwd, .fwd] | "bf" => [.fwd, .bwd] | _ => []

/-- The arguments of the derivative call: for p0, x and (bwd) the result derivative. -/
def argLines (c : Case) : List String :=
  let s := sigOf c
  let d := applyModes (modesOf c.mode) s
  let origs := s.params
  -- pair the transformed parameters with the originals: bwd drops non-differentiable `out`
  let p0 := origs[0]!
  let x := origs[1]!
  let lastMode := (modesOf c.mode).getLast!
  let rest := d.params
  let (p0Line, rest) :=
    if lastMode == .bwd && (applyModes ((modesOf c.mode).dropLast) s).params[0]!.kind == .nd
        && p0.dir == .out then
      ("ARG p0 out absent", rest)
    else
      let q := rest[0]!
      (s!"ARG p0 {dirName q.dir} {kindOf p0.ty q.ty}", rest.drop 1)
  let q := rest[0]!
  let xLine := s!"ARG x {dirName q.dir} {kindOf x.ty q.ty}"
  let rest := rest.drop 1
  let dLine := match rest with
    | [] => []
    | q :: _ => [s!"ARG dres in {kindOf s.ret q.ty}"]
  [p0Line, xLine] ++ dLine

def ncomp (t : String) : Int := (comps t).length
def ndiff (t : String) : Int := ((comps t).filter (·.2)).length

/-- Expected printed values, as (expression, value). -/
def expected (c : Case) : List (String × Int) := Id.run do
  let s := sigOf c
  let p0k := s.params[0]!.kind
  let read := c.dir == "in" || c.dir == "inout"
  let written := c.dir == "out" || c.dir == "inout"
  let s0 : Int := (if read then ncomp c.ty else 0) + 4
  let t := s0 * s0
  let ds : Int := (if read && p0k == .val then ndiff c.ty else 0) + 2
  let retd := s.retDiff
  -- primal value of component i of mk(t)
  let mkv (ty : String) (isd : Bool) : Int := if isd then t else (if ty == "int" then t else 0)
  let mut out : List (String × Int) := []
  if c.mode == "fwd" then
    let dt := 2 * s0 * ds
    if c.ret != "void" then
      if retd then
        for (pth, _) in comps c.ret do out := out ++ [(s!"r.p{pth}", t)]
        for pth in dcomps c.ret do out := out ++ [(s!"r.d{pth}", dt)]
      else
        for (pth, isd) in comps c.ret do out := out ++ [(s!"r{pth}", mkv c.ret isd)]
    if written then
      if p0k == .val then
        for (pth, isd) in comps c.ty do out := out ++ [(s!"p0.p{pth}", mkv c.ty isd)]
        for pth in dcomps c.ty do out := out ++ [(s!"p0.d{pth}", dt)]
      else
        for (pth, isd) in comps c.ty do out := out ++ [(s!"p0{pth}", mkv c.ty isd)]
    out := out ++ [("px.p", 2), ("px.d", 1)]
  else if c.mode == "bwd" then
    let g : Int := (if retd then ndiff c.ret else 0) +
                   (if written && p0k == .val then ndiff c.ty else 0)
    out := out ++ [("px.p", 2), ("px.d", 4 * s0 * g)]
    if p0k == .val && read then
      for (pth, _) in comps c.ty do out := out ++ [(s!"p0.p{pth}", 1)]
      for pth in dcomps c.ty do out := out ++ [(s!"p0.d{pth}", 2 * s0 * g)]
  else if c.mode == "ff" then
    -- every tangent is 1, second-order tangents 0: t.p.p = s0^2, t.p.d = t.d.p = 2 s0 ds,
    -- t.d.d = 2 ds^2.
    let a := 2 * s0 * ds
    let b := 2 * ds * ds
    let four (pre : String) (pth : String) : List (String × Int) :=
      [(s!"{pre}.p.p{pth}", t), (s!"{pre}.p.d{pth}", a), (s!"{pre}.d.p{pth}", a), (s!"{pre}.d.d{pth}", b)]
    if c.ret != "void" then
      if retd then
        for (pth, _) in comps c.ret do out := out ++ four "r" pth
      else
        for (pth, isd) in comps c.ret do out := out ++ [(s!"r{pth}", mkv c.ret isd)]
    if written then
      if p0k == .val then
        for (pth, isd) in comps c.ty do
          if isd then out := out ++ four "p0" pth
          else out := out ++ [(s!"p0.p.p{pth}", mkv c.ty isd)]
      else
        for (pth, isd) in comps c.ty do out := out ++ [(s!"p0{pth}", mkv c.ty isd)]
  else if c.mode == "bf" then
    -- only dir = in is generated. L = sum over diff result components of (sp * t + sd * dt),
    -- sp = sd = 1; dt = 2 s ds where ds = sum of tangents of the differentiable inputs.
    -- dL/d(x.p) = n (2 s 2 + 2 * 2 * ds), dL/d(x.d) = n (2 s 2), and for each differentiable
    -- component of p0 the same with 1 in place of 2.
    let n : Int := if retd then ndiff c.ret else 0
    out := out ++ [("px.d.p", n * (4 * s0 + 4 * ds)), ("px.d.d", n * 4 * s0)]
    if p0k == .val && read then
      for pth in dcomps c.ty do
        out := out ++ [(s!"p0.d.p{pth}", n * (2 * s0 + 2 * ds)), (s!"p0.d.d{pth}", n * 2 * s0)]
  return out

/-- Off-by-one twins of a case; every one must be rejected except where the rules model says
otherwise (`ndassign`: storing the derivative-carrying `t` into a `no_diff` p0 without `detach`,
rejected by guide:798). -/
def twins (c : Case) : List (String × Bool) := Id.run do
  let s := sigOf c
  let p0k := s.params[0]!.kind
  let mut tw : List (String × Bool) := [("plainpair", false)]
  if c.mode == "bwd" || c.mode == "bf" then
    tw := tw ++ [("rvalue", false)]
    if (if c.mode == "bwd" then s.retDiff else (fwdSig s).retDiff) then tw := tw ++ [("nodres", false)]
    else tw := tw ++ [("extradres", false)]
  if p0k == .nd && !(c.mode == "bwd" && c.dir == "out") then tw := tw ++ [("pairnd", false)]
  if c.nd && (c.dir == "out" || c.dir == "inout") && c.ty != "int" then tw := tw ++ [("ndassign", false)]
  return tw

def verdict (c : Case) : Bool × String :=
  let s := sigOf c
  if !sigOK s then (false, "sig")
  else if !chainOK (modesOf c.mode) then (false, "chain")
  else (true, "ok")

/-! Body-rule cases -/

open Slang.DiffSig.Rules in
partial def parseEx (ts : List String) : Option (Ex × List String) :=
  match ts with
  | [] => none
  | t :: rest =>
    if t == "x0" then some (.x0, rest)
    else if t == "x1" then some (.x1, rest)
    else if t.startsWith "lit" then some (.lit ((t.drop 3).toString.toInt!), rest)
    else if t == "add" || t == "mul" then do
      let (a, r1) ← parseEx rest
      let (b, r2) ← parseEx r1
      some (if t == "add" then .add a b else .mul a b, r2)
    else do
      let (a, r1) ← parseEx rest
      let e : Ex := match t with
        | "callD" => .callD a | "callN" => .callN a | "callNI" => .callNI a
        | "noDiff" => .noDiff a | "detach" => .detach a | _ => .treat a
      some (e, r1)

open Slang.DiffSig.Rules in
def body (w : List String) : Option (String × Body) := do
  let name ← w[1]?
  let (d, _) ← parseEx ((w[2]?.getD "").splitOn "_")
  let (st, _) ← parseEx ((w[3]?.getD "").splitOn "_")
  let (r, _) ← parseEx ((w[4]?.getD "").splitOn "_")
  some (name, { dead := d, store := st, ret := r })

def caseOf (w : List String) : Option Case := do
  some { name := ← w[1]?, mode := ← w[2]?, ty := ← w[3]?, dir := ← w[4]?, nd := (← w[5]?) == "1",
         ret := ← w[6]?, retnd := (← w[7]?) == "1" }

partial def loop (h : IO.FS.Stream) (o : IO.FS.Stream) : IO Unit := do
  let line ← h.getLine
  if line.isEmpty then return
  let w := (line.trimAscii.toString.splitOn " ").filter (· ≠ "")
  match w[0]? with
  | some "S" =>
    match caseOf w with
    | some c =>
      let (ok, why) := verdict c
      o.putStrLn s!"CASE {c.name} {if ok then "accept" else "reject"} {why}"
      for l in argLines c do o.putStrLn l
      for (e, v) in expected c do o.putStrLn s!"EXP {e} {v}"
      for (t, ok) in twins c do o.putStrLn s!"TWIN {t} {if ok then "accept" else "reject"}"
      o.putStrLn "END"
    | none => o.putStrLn s!"BAD {line.trimAscii}"
  | some "B" =>
    match body w with
    | some (n, b) =>
      let (p, d) := b.fwdResult 2 1 3
      o.putStrLn s!"BODY {n} {if b.rejected then "reject" else "accept"} {p} {d} {if b.rejectedC then "reject" else "accept"}"
    | none => o.putStrLn s!"BAD {line.trimAscii}"
  | _ => pure ()
  loop h o

def main (_args : List String) : IO UInt32 := do
  loop (← IO.getStdin) (← IO.getStdout)
  return 0
