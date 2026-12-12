/-
The bytecode VM's result for every binary and unary integer operation, as used by the
differential test. Built from the per-operator transcriptions in `Slang.Fold.VM`
(`source/slang/slang-vm-inst-impl.cpp:18-140`).

`+`, `-`, `*`, unary `-` on `int` and `int64_t` are C++ signed arithmetic, whose overflow is
undefined behaviour in C++; we take the wrapped value. Narrower types are promoted to `int`
first, so their arithmetic does not overflow and the conversion back wraps. Comparisons,
bitwise and logical operators are the C++ operators on the operand type.

`/` and `%` by zero are undefined behaviour in the C++ of the VM (on x86 a trap), so
`vmBin` gives `none` there and the differential test does not run them.
-/
import Slang.Fold.Ref

namespace Slang.Fold

def vmBin (op : BinOp) (t ct : MType) (x y : BitVec 64) : Option (BitVec 64) :=
  let a := x.setWidth t.width
  let b := y.setWidth t.width
  let cnt := y.setWidth ct.width
  match op with
  | .div => if b == 0 then none else some (ext t (VM.div t.signed a b))
  | .rem => if b == 0 then none else some (ext t (VM.rem t.signed a b))
  | .shl => some (ext t (VM.shl ct.signed a cnt))
  | .shr => some (ext t (VM.shr t.signed ct.signed a cnt))
  | _ => some (refBinVal op t ct x y)

def vmUn (op : UnOp) (t : MType) (x : BitVec 64) : BitVec 64 := refUnVal op t x

end Slang.Fold
