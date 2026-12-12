/-
Sets of capability atoms as bit masks.

The compiler stores a set of atoms as a `UIntSet` (`CapabilityAtomSet`,
source/slang/slang-capability.h:60), a bit vector indexed by the atom's enum
value. We use a `Nat` with the same reading: atom `i` is in the set when bit
`i` is set. The operations the compiler uses on these sets are union
(`UIntSet::add`, `unionWith`) and containment (`UIntSet::contains`), which are
`|||` and `Mask.sub` here.
-/

namespace Slang.Capability

abbrev Mask := Nat

namespace Mask

/-- `a ⊆ b`: every atom of `a` is in `b`. Mirrors `UIntSet::contains(other)`
(true when `other` is a subset of `this`), with the arguments the other way
round. -/
def sub (a b : Mask) : Prop := a ||| b = b

instance (a b : Mask) : Decidable (sub a b) := inferInstanceAs (Decidable (a ||| b = b))

def subb (a b : Mask) : Bool := a ||| b == b

theorem subb_iff (a b : Mask) : subb a b = true ↔ sub a b := by
  simp [subb, sub]

/-- The mask with exactly atom `i`. -/
def atom (i : Nat) : Mask := 1 <<< i

/-- Atom `i` is in `m`. -/
def has (m : Mask) (i : Nat) : Bool := m.testBit i

theorem sub_refl (a : Mask) : sub a a := Nat.or_self a

theorem sub_trans {a b c : Mask} (h1 : sub a b) (h2 : sub b c) : sub a c := by
  unfold sub at *
  rw [← h2, ← Nat.or_assoc, h1]

theorem sub_or_left (a b : Mask) : sub a (a ||| b) := by
  unfold sub; rw [← Nat.or_assoc, Nat.or_self]

theorem sub_or_right (a b : Mask) : sub b (a ||| b) := by
  unfold sub; rw [Nat.or_comm a b, ← Nat.or_assoc, Nat.or_self]

theorem or_sub {a b c : Mask} (h1 : sub a c) (h2 : sub b c) : sub (a ||| b) c := by
  unfold sub at *
  rw [Nat.or_assoc, h2, h1]

theorem sub_of_or_sub_left {a b c : Mask} (h : sub (a ||| b) c) : sub a c :=
  sub_trans (sub_or_left a b) h

theorem sub_of_or_sub_right {a b c : Mask} (h : sub (a ||| b) c) : sub b c :=
  sub_trans (sub_or_right a b) h

theorem sub_antisymm {a b : Mask} (h1 : sub a b) (h2 : sub b a) : a = b := by
  unfold sub at *
  rw [← h1, Nat.or_comm, h2]

theorem zero_sub (a : Mask) : sub 0 a := Nat.zero_or a

theorem sub_or_mono {a b c d : Mask} (h1 : sub a c) (h2 : sub b d) : sub (a ||| b) (c ||| d) :=
  or_sub (sub_trans h1 (sub_or_left c d)) (sub_trans h2 (sub_or_right c d))

/-- Bit reading of `sub`. -/
theorem has_of_sub {a b : Mask} (h : sub a b) {i : Nat} (hi : a.testBit i = true) :
    b.testBit i = true := by
  unfold sub at h
  rw [← h, Nat.testBit_or, hi]; rfl

end Mask

end Slang.Capability
