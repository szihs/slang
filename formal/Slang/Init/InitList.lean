/-
Initializer lists `{ ... }` for structs, arrays and vectors of `int`, and what members left out
receive.

Sources:
* User guide, docs/user-guide/02-conventional-features.md:1112-1316 ("Initializer Lists"):
  `int a[2] = {1, 2}`; arrays of aggregates `{ {1,2,3}, {4,5,6} }`; the "Flattened Array
  Initializer" `float3 a[2] = {1,2,3, 4,5,6}`; for C-style structs "Partial Initializer
  Lists" (`Foo val = {1}` is `val.a = 1; val.b = 0; val.c = 0`) and "Flattened Array
  Initializer With Structs" (`Foo val[2] = {0,1,2, 3,4,5}`); `{}` on a struct without
  `__init()` zero-initializes; lines 224-240: `MyData data = {}` initializes members to their
  default values.
* Spec, specification/types-struct.md:107-113: "When an object is initialized using an
  initializer list, the default initializer of a non-static data member specifies the
  initial value when the initializer list does not provide one." Lines 224-227: in aggregate
  initialization "If the initializer list does not contain enough values, the remaining data
  members are default-initialized."
* Where the documents are silent (brace elision for a struct nested in a struct, a vector
  inside a struct given flat), the compiler's reader, source/slang/semantic-checking/
  slang-check-conversion.cpp:437-499 (`_readValueFromInitializerList`) and 1022-1466
  (`_readAggregateValueFromInitializerList`): a braced item initializes the next member
  directly; a plain item when the next member is an aggregate starts reading that aggregate
  member by member from the same list (C brace elision); a member past the end of the list
  is default-initialized.

The model: a member's default value, when it has one, wins over zero (the spec's sentence
above). Leaves are `int`. The compiler reads a list in two phases (see `initList`): the
constructor reading first, then the member-by-member reading with brace elision. The first
model of this file had only the second phase (taken from `_readAggregateValueFromInitializerList`
alone); the differential runs showed the first phase (init_s1_113, init_s1_119), and the guide's
"equivalent to calling the struct's constructor" sentence is its documented form.
-/

namespace Slang.Init.InitList

/-- Types built from `int`. A struct member may carry a default value for each of its leaves. -/
inductive Ty where
  | int
  | vec (n : Nat)
  | arr (t : Ty) (n : Nat)
  | strct (name : String) (fields : List (Ty × Option (List Int)))
deriving Repr, Inhabited

/-- An initializer list item: a value, or a braced list. -/
inductive IL where
  | e (v : Int)
  | l (items : List IL)
deriving Repr, Inhabited

/-- Number of `int` leaves of a type. -/
partial def leafCount : Ty → Nat
  | .int => 1
  | .vec n => n
  | .arr t n => n * leafCount t
  | .strct _ fs => (fs.map fun f => leafCount f.1).foldl (· + ·) 0

/-- Default leaves of a type: member defaults where given, else zero (`some` = defined). -/
partial def defaults : Ty → List (Option Int)
  | .int => [some 0]
  | .vec n => List.replicate n (some 0)
  | .arr t n => (List.replicate n (defaults t)).flatten
  | .strct _ fs => (fs.map fun f =>
      match f.2 with
      | some d => d.map some
      | none => defaults f.1).flatten

/-- The leaves of a type that is not initialized at all (`S s;` with no constructor): every
leaf undefined (spec types-struct.md:226-227, guide 02:237). -/
def undefinedLeaves (t : Ty) : List (Option Int) := List.replicate (leafCount t) none

def isAggregate : Ty → Bool
  | .int => false
  | _ => true

mutual
/-- `T x = { items }` (`_coerceInitializerList`, slang-check-conversion.cpp:1469-1543): first the
constructor reading (`ctorPhase`), and when that does not apply, the member-by-member reading
with brace elision (`legacy`). `none` = ill-formed. -/
partial def initList (t : Ty) (items : List IL) : Option (List (Option Int)) :=
  match items with
  | [] => some (defaults t)
  | _ =>
    match ctorPhase t items with
    | some r => some r
    | none => legacy t items

/-- The constructor reading: the guide's rule that "using an initializer list to create a struct
typed value is equivalent to calling the struct's constructor using the elements in the
initializer list as arguments" (02-conventional-features.md:1159-1161), which the compiler tries
first for every struct, C-style or not (`createInvokeExprForSynthesizedCtor`, :936-1020, with
`useCStyleInitialization` true by default, ast/slang-ast-expr.h:178). The synthesized constructor
has one parameter per member, each with a default (02:989-1004), so it applies when there are
at most as many items as members and each item converts to its member: a scalar converts to
`int` and, by splatting, to a vector; it does not convert to an array or a struct. A vector
`intN` behaves the same way through its own constructors: `{x}` is `intN(x)` (a splat) and `n`
scalars are the elementwise constructor. -/
partial def ctorPhase (t : Ty) (items : List IL) : Option (List (Option Int)) :=
  match t with
  | .vec n =>
    match items with
    | [.e v] => some (List.replicate n (some v))
    | _ =>
      if items.length = n && items.all (fun x => match x with | .e _ => true | _ => false) then
        some (items.map fun x => match x with | .e v => some v | _ => none)
      else none
  | .strct _ fs =>
    if fs.length < items.length then none
    else ctorArgs fs items
  | _ => none

partial def ctorArgs (fs : List (Ty × Option (List Int))) (items : List IL) :
    Option (List (Option Int)) :=
  match fs, items with
  | [], _ => some []
  | (ft, d) :: rest, [] => do
    let r ← ctorArgs rest []
    some ((match d with | some dv => dv.map some | none => defaults ft) ++ r)
  | (ft, _) :: rest, it :: its => do
    let a ← (match ft, it with
      | .int, .e v => some [some v]
      | .vec n, .e v => some (List.replicate n (some v))
      | _, .l sub => initList ft sub
      | _, _ => none)
    let r ← ctorArgs rest its
    some (a ++ r)

/-- The member-by-member reading (`_readAggregateValueFromInitializerList`); the whole list must
be used, else "too many initializers". -/
partial def legacy (t : Ty) (items : List IL) : Option (List (Option Int)) := do
  let (ls, j) ← readAgg t items.toArray 0
  if j < items.length then none else some ls

/-- `_readValueFromInitializerList`: read one value of type `t` from `items` at `i`. A braced item
is used directly (`shouldUseInitializerDirectly`, :392-435), i.e. coerced as a whole list; a plain
item for an aggregate starts reading that aggregate from the same list (brace elision). -/
partial def readValue (t : Ty) (dflt : Option (List Int)) (items : Array IL) (i : Nat) :
    Option (List (Option Int) × Nat) :=
  if h : i < items.size then
    match items[i], isAggregate t with
    | .e v, false => some ([some v], i + 1)
    | .l sub, _ => do
      let ls ← initList t sub
      some (ls, i + 1)
    | .e _, true => readAgg t items i
  else
    some (match dflt with
      | some d => d.map some
      | none => defaults t, i)

/-- `_readAggregateValueFromInitializerList`: read the members of `t` one after another. -/
partial def readAgg (t : Ty) (items : Array IL) (i : Nat) : Option (List (Option Int) × Nat) :=
  match t with
  | .int => readValue .int none items i
  | .vec n => readMany (List.replicate n (Ty.int, none)) items i
  | .arr et n => readMany (List.replicate n (et, none)) items i
  | .strct _ fs => readMany fs items i

partial def readMany (fs : List (Ty × Option (List Int))) (items : Array IL) (i : Nat) :
    Option (List (Option Int) × Nat) :=
  match fs with
  | [] => some ([], i)
  | (ft, d) :: rest => do
    let (a, j) ← readValue ft d items i
    let (b, k) ← readMany rest items j
    some (a ++ b, k)
end

/-- The spec's reading of aggregate initialization (types-struct.md:224-227): one value per data
member, in order; members past the end take their default. Used only to report where the
compiler's two-phase rule differs from it. -/
def specReading (t : Ty) (items : List IL) : Option (List (Option Int)) := ctorPhase t items

/-- The element count of `T a[] = { items }`: one element per braced item, or the number of
flat leaves divided by the element's leaf count, rounded up (types-array.md:87-92). -/
def inferCount (et : Ty) (items : List IL) : Nat :=
  let c := leafCount et
  if items.all (fun x => match x with | .l _ => true | _ => false) then items.length
  else (items.length + c - 1) / c


end Slang.Init.InitList
