/-
Scalar types shared by the spec model and the implementation model.

Sources:
* spec types-fundamental.md:57-100 (bool, 8/16/32/64-bit signed and unsigned integers,
  half/float/double).
* implementation: source/slang-core-module/slang-embedded-core-module-source.cpp:77-157
  (`kBaseTypes`, which also carries intptr_t/uintptr_t; those are not spec types and are
  left out here).
-/
namespace Slang.Conv

inductive Scalar where
  | bool
  | i8 | i16 | i32 | i64
  | u8 | u16 | u32 | u64
  | f16 | f32 | f64
  deriving DecidableEq, Repr, Inhabited

namespace Scalar

def all : List Scalar := [bool, i8, i16, i32, i64, u8, u16, u32, u64, f16, f32, f64]

theorem mem_all (s : Scalar) : s ∈ all := by cases s <;> simp [all]

instance decForall (P : Scalar → Prop) [DecidablePred P] : Decidable (∀ s, P s) :=
  decidable_of_iff (∀ s ∈ all, P s) ⟨fun h s => h s (mem_all s), fun h s _ => h s⟩

instance decExists (P : Scalar → Prop) [DecidablePred P] : Decidable (∃ s, P s) :=
  decidable_of_iff (∃ s ∈ all, P s)
    ⟨fun ⟨s, _, h⟩ => ⟨s, h⟩, fun ⟨s, h⟩ => ⟨s, mem_all s, h⟩⟩

/-- Slang spelling (core.meta.slang type names). -/
def name : Scalar → String
  | bool => "bool" | i8 => "int8_t" | i16 => "int16_t" | i32 => "int" | i64 => "int64_t"
  | u8 => "uint8_t" | u16 => "uint16_t" | u32 => "uint" | u64 => "uint64_t"
  | f16 => "half" | f32 => "float" | f64 => "double"

def ofName? (s : String) : Option Scalar := all.find? (fun t => t.name == s)

def isInt : Scalar → Bool
  | i8 | i16 | i32 | i64 | u8 | u16 | u32 | u64 => true
  | _ => false

def isSigned : Scalar → Bool
  | i8 | i16 | i32 | i64 => true
  | _ => false

def isUnsigned (s : Scalar) : Bool := s.isInt && !s.isSigned

def isFloat : Scalar → Bool
  | f16 | f32 | f64 => true
  | _ => false

/-- Width in bits (bool given 0: spec types-fundamental.md:61 makes its size target-defined). -/
def width : Scalar → Nat
  | bool => 0
  | i8 | u8 => 8
  | i16 | u16 | f16 => 16
  | i32 | u32 | f32 => 32
  | i64 | u64 | f64 => 64

end Scalar
end Slang.Conv
