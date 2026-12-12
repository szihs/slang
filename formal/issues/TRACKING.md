title: [lean-verify] List of all findings and their issues
labels: lean-verify

## Summary

This issue is the list of the 162 findings that are filed as issues with the label `lean-verify`. A finding is a place where two of these sources do not agree: the Slang compiler, its tests, the language specification, and the user guide. Models in the Lean proof assistant found most of the findings. A small program shows each finding on a build of the compiler.

## How to read an issue

Each issue has the same parts, in this order:

1. The summary: what occurs and what must occur.
2. The background: the feature, for a reader who does not use it each day.
3. The intuition: a diagram with the values of the example.
4. The reproduction: a small program, the command, the expected result and the actual result.
5. The cause in the compiler, when it is known.
6. The evidence: the result on a debug build for macOS and on a release build for Linux.
7. Three questions with answers, to make sure that the reader understands the finding.

The column `Upstream` gives a related issue of the repository `shader-slang/slang`. The issue text tells you the relation.

## Findings by type

```mermaid
pie showData
  title Findings by type
  "Incorrect result at run time" : 38
  "Incorrect generated code" : 36
  "Documents and compiler differ" : 31
  "Compiler crash" : 17
  "Correct code is rejected" : 15
  "Incorrect code is accepted" : 14
  "Incorrect or missing diagnostic" : 7
  "Test defect" : 2
  "Performance" : 1
  "Compile does not stop" : 1
```

| Type                            | Number of findings |
| ------------------------------- | ------------------ |
| Incorrect result at run time    | 38                 |
| Incorrect generated code        | 36                 |
| Documents and compiler differ   | 31                 |
| Compiler crash                  | 17                 |
| Correct code is rejected        | 15                 |
| Incorrect code is accepted      | 14                 |
| Incorrect or missing diagnostic | 7                  |
| Test defect                     | 2                  |
| Performance                     | 1                  |
| Compile does not stop           | 1                  |

## Findings by area

### Struct layout

| Finding | Issue | Type                          | Title                                                                                                    | Upstream                   |
| ------- | ----- | ----------------------------- | -------------------------------------------------------------------------------------------------------- | -------------------------- |
| F1      | #185  | documents and compiler differ | The spec gives two rules for the natural layout of a struct, and they put a field at offset 9 or at 16   | `shader-slang/slang#12714` |
| F2      | #186  | documents and compiler differ | The spec's D3D constant-buffer rule for arrays puts `b` of `{ float3 a[2]; float b; }` at 24, DXC at 28  | `shader-slang/slang#12714` |
| F3      | #187  | documents and compiler differ | The spec gives `float[0]` the alignment 4, the compiler gives it 1, so the next field is at 1, not 4     | `shader-slang/slang#12714` |
| F4      | #188  | incorrect generated code      | CUDA: the IR layout gives `half3` size 6, align 2, but the prelude `__half3` has size 8, align 4         | `shader-slang/slang#13047` |
| F5      | #189  | incorrect generated code      | LLVM target: code, reflection and `sizeof` give 3 layouts for a pointer to `struct { int3 a; int b; }`   | `shader-slang/slang#12316` |
| F6      | #190  | documents and compiler differ | After an empty-struct field in a constant buffer, Slang puts the next field at 4, spec, DXC and IR at 16 | `shader-slang/slang#12316` |

### WGSL layout

| Finding | Issue | Type                          | Title                                                                                                    | Upstream                   |
| ------- | ----- | ----------------------------- | -------------------------------------------------------------------------------------------------------- | -------------------------- |
| F81     | #191  | incorrect generated code      | WGSL: an array of `half` in a uniform buffer is emitted as `array<vec8<f16>, 3>`, and WGSL has no `vec8` | none found                 |
| F82     | #192  | incorrect generated code      | WGSL: `slangc` emits a `bool` field of a uniform or storage buffer as `bool`, but WGSL forbids it        | `shader-slang/slang#13590` |
| F83     | #193  | incorrect generated code      | WGSL with `-fvk-use-dx-layout`: reflection, the intended layout and the emitted WGSL give three layouts  | `shader-slang/slang#13704` |
| F84     | #194  | compiler crash                | WGSL: `gSb[0] = gBuf;` (a constant-buffer struct into a structured buffer) gives internal error E99999   | `shader-slang/slang#13379` |
| F85     | #195  | documents and compiler differ | The WGSL chapter of the user guide says `float2x3` becomes `mat3x2`, the compiler emits `mat2x3<f32>`    | none found                 |

### Integer bit operations

| Finding | Issue | Type                         | Title                                                                                                   | Upstream                                             |
| ------- | ----- | ---------------------------- | ------------------------------------------------------------------------------------------------------- | ---------------------------------------------------- |
| F8      | #156  | incorrect result at run time | countbits on a negative int8_t counts the sign-extension bits: countbits(int8_t(-1)) returns 32, not 8  | none found                                           |
| F9      | #157  | incorrect result at run time | CPU target with GCC or Clang: 64-bit firstbithigh uses a 32-bit builtin, firstbithigh(1ull) returns 32  | none found                                           |
| F10     | #158  | correct code is rejected     | 8-bit and 16-bit firstbithigh, firstbitlow and reversebits do not compile for the CPU and CUDA targets  | none found                                           |
| F11     | #159  | incorrect generated code     | SPIR-V: firstbitlow on an 8-bit or 16-bit integer gives invalid SPIR-V, FindILsb gets the narrow value  | none found                                           |
| F12     | #160  | incorrect generated code     | SPIR-V: bitfieldInsert and bitfieldExtract on 8-bit and 16-bit values give invalid code or 128 for -128 | `shader-slang/slang#5858`, `shader-slang/slang#7015` |
| F13     | #161  | incorrect generated code     | bitfieldExtract(x, 0, 32) and bitfieldInsert(b, i, 0, 32) shift by 32 in HLSL, C++, CUDA, Metal, WGSL   | none found                                           |
| F14     | #162  | incorrect generated code     | GLSL target: firstbithigh(uint64_t) and reversebits on a uint64_t vector give GLSL that glslang rejects | none found                                           |

### Integer arithmetic on each target

| Finding | Issue | Type                         | Title                                                                                       | Upstream                                              |
| ------- | ----- | ---------------------------- | ------------------------------------------------------------------------------------------- | ----------------------------------------------------- |
| F39     | #165  | incorrect result at run time | 8- and 16-bit integer arithmetic does not wrap on the C++, CUDA and Metal targets           | `shader-slang/slang#14832`                            |
| F40     | #166  | incorrect result at run time | Signed `int` overflow does not wrap in the generated C++, CUDA and Metal code               | `shader-slang/slang#9388`, `shader-slang/slang#13990` |
| F41     | #167  | incorrect generated code     | Signed `%` on Vulkan uses `OpSRem`, that Vulkan leaves undefined for a negative operand     | `shader-slang/slang#1059`                             |
| F42     | #168  | incorrect result at run time | On Metal an `int8_t` constant selects the `int` version of a built-in function              | none found                                            |
| F43     | #169  | incorrect generated code     | Integer `sign` and 8- or 16-bit `abs` give code that does not compile on CPU, CUDA or Metal | `shader-slang/slang#13989`                            |

### Floating point and constant folding

| Finding | Issue | Type                         | Title                                                                                                  | Upstream                                                                           |
| ------- | ----- | ---------------------------- | ------------------------------------------------------------------------------------------------------ | ---------------------------------------------------------------------------------- |
| F7      | #155  | incorrect generated code     | Under -fp-mode precise, the compiler still changes x + 0.0 and x - (-0.0) to x, and x - x to 0.0       | `shader-slang/slang#12405`                                                         |
| F20     | #163  | incorrect generated code     | The constant fold of int64_t to float rounds two times: 2^60 + 2^36 + 1 folds to 2^60, not 2^60 + 2^37 | `shader-slang/slang#15060`                                                         |
| F21     | #164  | incorrect generated code     | The fold of double to half rounds through float: 1 + 2^-11 + 2^-40 folds to 1.0, not 1.0009765625      | `shader-slang/slang#15060`                                                         |
| F44     | #170  | incorrect result at run time | On the C++ and CUDA targets a `float` NaN constant is a `double` expression                            | `shader-slang/slang#13909`, `shader-slang/slang#14158`, `shader-slang/slang#14161` |
| F45     | #171  | incorrect generated code     | `-target exe` and `-target sharedlib` fail for an infinity constant or an `[unroll]` loop              | none found                                                                         |
| F46     | #172  | incorrect generated code     | On WGSL `matrix / scalar` becomes `matrix * (1.0 / scalar)`, that rounds differently                   | `shader-slang/slang#6751`                                                          |
| F47     | #173  | incorrect generated code     | On WGSL a `half` NaN or infinity constant is written as the undeclared names `nanh` and `infh`         | `shader-slang/slang#13672`                                                         |
| F48     | #174  | incorrect generated code     | A `half` NaN constant becomes the signaling NaN `0x7C01`                                               | `shader-slang/slang#14386`                                                         |

### Capabilities

| Finding | Issue | Type                            | Title                                                                                                    | Upstream                   |
| ------- | ----- | ------------------------------- | -------------------------------------------------------------------------------------------------------- | -------------------------- |
| F15     | #77   | incorrect or missing diagnostic | The capability ser on HLSL asks for NVAPI and native DXR together, and native DXR code gets E41012       | `shader-slang/slang#15048` |
| F16     | #78   | incorrect or missing diagnostic | Two [require] attributes for the same target act as "and", but the user guide says they are alternatives | `shader-slang/slang#7948`  |
| F17     | #79   | incorrect or missing diagnostic | raytracing_lss asks for the LSS capability in an any-hit shader but not in a closest-hit shader          | none found                 |
| F18     | #80   | documents and compiler differ   | The user guide reads \| in capabilities as "or", but the compiler merges alternatives on one target      | `shader-slang/slang#7948`  |

### The `slangi` interpreter and the test runner

| Finding | Issue | Type                         | Title                                                                                                   | Upstream                   |
| ------- | ----- | ---------------------------- | ------------------------------------------------------------------------------------------------------- | -------------------------- |
| F22     | #81   | incorrect result at run time | slangi converts a value to bool with a plain cast, so bool(2u) == true is false and bool(0.5f) is false | none found                 |
| F23     | #82   | incorrect result at run time | slangi reads a shift count with the type of the left operand: uint64_t2(1, 1) << uint2(1, 2) is (2, 1)  | none found                 |
| F24     | #83   | incorrect result at run time | slangi gives incorrect values for arithmetic between a vector or matrix and a scalar: int3(1, 2, 3) * 4 | none found                 |
| F25     | #84   | incorrect result at run time | slangi printf drops a conversion at the end of the format, reads %ld as 32 bits, does not parse + # h   | `shader-slang/slang#12964` |
| F27     | #85   | test defect                  | Options on an INTERPRET test line have no effect: slang-test gives them to the program, not to slangi   | none found                 |
| F55     | #96   | correct code is rejected     | Unary minus on a float matrix does not compile on the CPU target: no member named 'rows' in 'Vector'    | `shader-slang/slang#14185` |
| F67     | #97   | test defect                  | slang-test does not check the output lines of a compute test past the end of its stored expectation     | none found                 |

### Conversions, operators and overload resolution

| Finding | Issue | Type                            | Title                                                                                                    | Upstream                                                                           |
| ------- | ----- | ------------------------------- | -------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------- |
| F33     | #86   | correct code is rejected        | `static const bool s = 2 && 4;` is rejected, and the type of `int && int` depends on where it is written | `shader-slang/slang#9855`                                                          |
| F34     | #87   | incorrect or missing diagnostic | Scalar to matrix conversion rejects `half` to `float2x2` and narrows `float` to `half2x2` silently       | none found                                                                         |
| F35     | #88   | documents and compiler differ   | Warning E30082 occurs on operator operands, but the specification limits it to function-call arguments   | none found                                                                         |
| F36     | #89   | documents and compiler differ   | The specification omits 13 implicit conversions that the compiler accepts, such as `int8_t` to `uint`    | none found                                                                         |
| F37     | #90   | documents and compiler differ   | Two pages of the specification disagree on the `*` operator for a matrix and a vector                    | `shader-slang/slang#14546`                                                         |
| F38     | #91   | documents and compiler differ   | The specification signatures give `bool << 1` the type `bool` and accept float operands of `<<` and `&`  | `shader-slang/slang#11648`                                                         |
| F51     | #92   | incorrect result at run time    | `c ? m : i` with an `int16_t` matrix and an `int` cuts the `int` to 16 bits with no warning              | none found                                                                         |
| F52     | #93   | incorrect code is accepted      | With `extern` and `export` overloads, the result of overload resolution depends on the declaration order | none found                                                                         |
| F53     | #94   | incorrect generated code        | `printf` after a loop loses its arguments in the C++, CUDA and HLSL output                               | `shader-slang/slang#11157`, `shader-slang/slang#11159`, `shader-slang/slang#11162` |
| F54     | #95   | documents and compiler differ   | The specification says Slang 2026 has no comma operator, but the compiler keeps it outside parentheses   | none found                                                                         |

### Literals and the preprocessor

| Finding | Issue | Type                            | Title                                                                                                    | Upstream                   |
| ------- | ----- | ------------------------------- | -------------------------------------------------------------------------------------------------------- | -------------------------- |
| F56     | #137  | incorrect result at run time    | A C-style cast of a character literal or of `~0` to a scalar type gives 0, for example `(int)'A'` is 0   | `shader-slang/slang#12045` |
| F57     | #138  | compiler crash                  | Two `##` operators in a row in a macro body stop the compiler with an internal error                     | none found                 |
| F58     | #139  | correct code is rejected        | `#if !F`, with `F` a function-like macro, makes the preprocessor take the next line into the directive   | none found                 |
| F59     | #140  | incorrect generated code        | In `#if`, the operator `^` binds less tightly than `\|`, so `#if 1 \| 1 ^ 1` is false                    | none found                 |
| F60     | #141  | incorrect generated code        | `#if` uses 32-bit signed values, reads `0X10` and `0b11` as 0, and rejects `?:`, `+1` and `0 && (1/0)`   | `shader-slang/slang#13545` |
| F61     | #142  | incorrect or missing diagnostic | A block comment that is not closed before the end of the file gives no diagnostic                        | none found                 |
| F62     | #143  | incorrect generated code        | The compiler rounds a decimal `half` literal two times, to `double` and then to `half`                   | `shader-slang/slang#12042` |
| F63     | #144  | incorrect code is accepted      | The lexer accepts `0x`, `0b`, hex floats without the exponent `p`, and `0x#INF`, unlike the spec grammar | none found                 |
| F64     | #145  | correct code is rejected        | A decimal float literal that starts with `0`, such as `09.5` or `0123e5`, is lexed as octal and rejected | none found                 |
| F65     | #146  | incorrect or missing diagnostic | An octal escape above 255 in a character literal, such as `'\777'`, gives no diagnostic                  | `shader-slang/slang#11291` |
| F66     | #147  | documents and compiler differ   | Two files of the spec disagree on integer literals: octal `010`, the suffix `l`, and `_` between digits  | none found                 |

### Interfaces and generics

| Finding | Issue | Type                          | Title                                                                                                    | Upstream                   |
| ------- | ----- | ----------------------------- | -------------------------------------------------------------------------------------------------------- | -------------------------- |
| F68     | #98   | compiler crash                | slangc stops with a segmentation fault when an interface value goes to a base interface two levels up    | `shader-slang/slang#14537` |
| F69     | #99   | incorrect result at run time  | A member of a generic extension hides the own member of the type in generic code and in interface calls  | `shader-slang/slang#8665`  |
| F70     | #100  | incorrect code is accepted    | A type can conform to one interface two times with no diagnostic, and the file order selects the methods | `shader-slang/slang#9660`  |
| F71     | #101  | incorrect code is accepted    | Two modules can export the same link-time name, and the order of the modules selects the definition      | `shader-slang/slang#13319` |
| F72     | #102  | correct code is rejected      | The operators << and >> do not exist for a generic type T : IInteger or T : ILogical                     | `shader-slang/slang#14401` |
| F73     | #103  | incorrect code is accepted    | An extension member replaces a default method of an interface with no override keyword and no diagnostic | `shader-slang/slang#9660`  |
| F74     | #104  | documents and compiler differ | Three generics rules differ in specification and compiler: half in inference, static const types, packs  | none found                 |
| F75     | #105  | documents and compiler differ | Six statements in user guide chapters 6 and 10 do not agree with the compiler                            | none found                 |
| F76     | #106  | compiler crash                | A debug build asserts "Invalid op" for a static const requirement read through an interface value        | `shader-slang/slang#12430` |
| F77     | #107  | documents and compiler differ | A derived interface can not override a default method, and a redeclaration makes a second requirement    | none found                 |
| F78     | #108  | incorrect result at run time  | createDynamicObject of a type not in the -conformance list gives an object of a different type           | `shader-slang/slang#14698` |
| F79     | #109  | correct code is rejected      | The operator ?: rejects two values of the same interface type                                            | none found                 |
| F80     | #110  | incorrect result at run time  | A constructor that an extension adds to an enum is not called when its parameter is a different enum     | none found                 |

### Vectors and matrices

| Finding | Issue | Type                          | Title                                                                                                   | Upstream                   |
| ------- | ----- | ----------------------------- | ------------------------------------------------------------------------------------------------------- | -------------------------- |
| F86     | #175  | incorrect generated code      | `mul` on an integer or bool matrix gives GLSL, Metal and WGSL code that multiplies a vector by an array | none found                 |
| F87     | #176  | incorrect generated code      | `transpose` of a bool matrix gives `OpTranspose` on an array, and the SPIR-V is not valid               | none found                 |
| F88     | #177  | incorrect result at run time  | On the LLVM target, a conversion of an integer vector or matrix to `bool` keeps only the low bit        | none found                 |
| F89     | #178  | incorrect result at run time  | On LLVM, a `bool` vector in memory loses elements: the vector store packs bits, elements use bytes      | none found                 |
| F90     | #179  | documents and compiler differ | The user guide says the CPU targets ignore the matrix layout setting, but `cpu` and `llvm` obey it      | none found                 |
| F91     | #180  | incorrect generated code      | On Metal, `mul(m, float4(float(s)))` gives text that the Metal compiler reads as a function-type cast   | none found                 |
| F92     | #181  | correct code is rejected      | Metal and WGSL reject `a / b` for two matrices with E56102, but the spec defines it element by element  | `shader-slang/slang#14187` |
| F93     | #182  | documents and compiler differ | Vectors and matrices: the spec, the user guide and the compiler differ on three rules                   | `shader-slang/slang#4395`  |

### Parameter passing and order of evaluation

| Finding | Issue | Type                          | Title                                                                                                | Upstream   |
| ------- | ----- | ----------------------------- | ---------------------------------------------------------------------------------------------------- | ---------- |
| F94     | #183  | incorrect result at run time  | `slangi` stops when a helper passes an array or struct as `inout` and the callee writes element 2    | none found |
| F95     | #184  | documents and compiler differ | A global passed as `inout` to a function that also uses it gives 18 on CPU and Vulkan, 9 through DXC | none found |

### Initialization, enums and bit fields

| Finding | Issue | Type                          | Title                                                                                                    | Upstream                   |
| ------- | ----- | ----------------------------- | -------------------------------------------------------------------------------------------------------- | -------------------------- |
| F96     | #148  | documents and compiler differ | The user guide example `this = {};` in a default constructor makes the constructor call itself           | `shader-slang/slang#14340` |
| F97     | #149  | incorrect result at run time  | The default value of a `const` member of a struct is not applied, so the member has no value             | none found                 |
| F98     | #150  | incorrect generated code      | GLSL target: a `switch` on an 8, 16 or 64 bit integer gives GLSL text that glslang rejects               | none found                 |
| F99     | #151  | documents and compiler differ | The meaning of an initializer list for a struct with a vector member changes with the number of elements | none found                 |
| F100    | #152  | documents and compiler differ | The spec rule for `[Flags]` enums gives 0 after a zero value, but the compiler gives 1                   | none found                 |
| F101    | #153  | incorrect code is accepted    | `let x : int;` without an initial value compiles, but the spec says it is an error                       | none found                 |

### Control flow and statements

| Finding | Issue | Type                          | Title                                                                                                | Upstream                   |
| ------- | ----- | ----------------------------- | ---------------------------------------------------------------------------------------------------- | -------------------------- |
| F102    | #111  | incorrect generated code      | A switch case that falls through into a case with only `break` gives invalid SPIR-V                  | `shader-slang/slang#7096`  |
| F103    | #112  | incorrect generated code      | A `continue` in `do { } while (false)` gives invalid SPIR-V                                          | `shader-slang/slang#7047`  |
| F104    | #113  | incorrect generated code      | A deferred assignment of a `?:` with a constant condition loses its value, and SPIR-V output crashes | none found                 |
| F105    | #114  | compiler crash                | A labelled `break` out of a `switch` on a constant gives the internal error "The key already exists" | `shader-slang/slang#8685`  |
| F106    | #115  | incorrect generated code      | With debug info, C++ and CUDA output read an undeclared `st_1` after a `continue` in a `switch` case | none found                 |
| F107    | #116  | correct code is rejected      | `[ForceUnroll]` with the literal bound 3 fails after a `switch` with fall-through and `break L3`     | `shader-slang/slang#12473` |
| F108    | #117  | performance                   | SPIR-V inlines each call that passes on an `inout` parameter, and a 25 KB program takes 25+ minutes  | none found                 |
| F109    | #118  | documents and compiler differ | The user guide says that Slang does not support `throw`, but the next chapter documents `throw`      | none found                 |

### Lambdas

| Finding | Issue | Type                       | Title                                                                                             | Upstream                  |
| ------- | ----- | -------------------------- | ------------------------------------------------------------------------------------------------- | ------------------------- |
| F110    | #154  | incorrect code is accepted | A lambda in a `[mutating]` method can assign a member of `this`, and the compiler drops the write | `shader-slang/slang#8220` |

### Modules, visibility and name lookup

| Finding | Issue | Type                          | Title                                                                                                  | Upstream                                               |
| ------- | ----- | ----------------------------- | ------------------------------------------------------------------------------------------------------ | ------------------------------------------------------ |
| F111    | #119  | incorrect result at run time  | Two modules with the same name share their internal functions, and a call goes to the incorrect one    | none found                                             |
| F112    | #120  | incorrect code is accepted    | A function defined in the primary file and again in an included file of one module gives no error      | none found                                             |
| F113    | #121  | incorrect result at run time  | In a method of a struct, a global function wins over a member that an extension adds to the struct     | `shader-slang/slang#13750`, `shader-slang/slang#13956` |
| F114    | #122  | incorrect result at run time  | A field initializer calls the global function, not the member function with the same name              | `shader-slang/slang#13750`, `shader-slang/slang#13956` |
| F115    | #123  | correct code is rejected      | `__exported import` in a file that the module includes with `__include` exports nothing                | `shader-slang/slang#8803`                              |
| F116    | #124  | incorrect code is accepted    | A public generic function can have a constraint on an internal interface, and other modules call it    | none found                                             |
| F117    | #125  | documents and compiler differ | Guide and spec give opposite visibility rules for a member that satisfies an interface requirement     | none found                                             |
| F118    | #126  | incorrect code is accepted    | A nested `private` struct gives no error, but then its own outer struct does not see it                | none found                                             |
| F119    | #127  | documents and compiler differ | The spec says an `import` applies only to its own file, but the compiler applies it to the full module | none found                                             |
| F120    | #128  | documents and compiler differ | The user guide's three conditions for a legacy module are not the conditions that the compiler uses    | none found                                             |
| F121    | #129  | incorrect code is accepted    | `import` inside a namespace is accepted and makes the module visible outside the namespace too         | none found                                             |
| F122    | #130  | documents and compiler differ | User guide chapter 4: two examples give diagnostics, and the visibility of an extension is not given   | none found                                             |

### Error handling, `defer` and `Optional`

| Finding | Issue | Type                          | Title                                                                                              | Upstream                   |
| ------- | ----- | ----------------------------- | -------------------------------------------------------------------------------------------------- | -------------------------- |
| F123    | #75   | compile does not stop         | The compiler does not stop when an error goes through two catch clauses that do not match          | `shader-slang/slang#12362` |
| F124    | #76   | incorrect code is accepted    | A throw statement in a catch body is not checked against the throws clause of the function         | `shader-slang/slang#13490` |
| F125    | #131  | compiler crash                | A throw statement straight to a catch-all clause gives an assert or a segmentation fault           | `shader-slang/slang#12361` |
| F126    | #132  | compiler crash                | A do/catch statement in a defer body gives a segmentation fault when its do body can not throw     | none found                 |
| F127    | #133  | incorrect result at run time  | A later catch clause of the same do statement gets an error from the body of an earlier clause     | none found                 |
| F128    | #134  | incorrect result at run time  | A deferred statement runs before the catch body when a try comes before the defer in the do body   | none found                 |
| F129    | #135  | documents and compiler differ | The user guide says if (let x = c) works on Conditional<T, hasValue>, but the compiler rejects it  | none found                 |
| F130    | #136  | documents and compiler differ | The specification says StructuredBuffer<Optional<T>> is not supported, but the compiler accepts it | none found                 |

### Automatic differentiation

| Finding | Issue | Type                            | Title                                                                                                   | Upstream                                               |
| ------- | ----- | ------------------------------- | ------------------------------------------------------------------------------------------------------- | ------------------------------------------------------ |
| F131    | #196  | incorrect result at run time    | `fwd_diff(pow)` and `bwd_diff(pow)` give the value 0 and the derivative 0 when the base is below 1e-6   | none found                                             |
| F132    | #197  | incorrect result at run time    | The derivatives of `sqrt`, `rcp` and `length` are incorrect near zero because of a limit of 1e-7        | none found                                             |
| F133    | #198  | incorrect result at run time    | `bwd_diff(lerp)` writes the value of `y` into the value part of `s`                                     | none found                                             |
| F134    | #199  | incorrect result at run time    | The derivative of `fmod(x, y)` in `y` is always 0                                                       | `shader-slang/slang#10071`                             |
| F135    | #200  | compiler crash                  | The `float` operator `%` in a `[Differentiable]` function gives internal error E99999 on each target    | none found                                             |
| F136    | #201  | correct code is rejected        | The user guide lists `smoothstep` as differentiable, but the compiler rejects it with E41022            | none found                                             |
| F137    | #202  | incorrect result at run time    | For `clamp` with the lower bound above the upper bound, the forward and backward rules disagree         | none found                                             |
| F138    | #203  | incorrect or missing diagnostic | `asfloat(asuint(x))` in a `[Differentiable]` function gives the derivative 0 with no diagnostic         | none found                                             |
| F139    | #204  | incorrect generated code        | HLSL output calls `asinh`, `acosh`, `atanh` of a matrix and `fma` of `float3`, and `dxc` rejects them   | none found                                             |
| F140    | #205  | incorrect generated code        | `asinh`, `acosh` and `atanh` of a `double` do not compile on the host C++ target                        | none found                                             |
| F141    | #217  | incorrect generated code        | `dst()` has no implementation outside HLSL: E29000 on SPIR-V, an undeclared `dst` in GLSL, Metal, C++   | none found                                             |
| F142    | #218  | incorrect generated code        | `sin` of a `double` gives SPIR-V that `spirv-val` rejects: GLSL.std.450 `Sin` with a 64-bit result      | `shader-slang/slang#14061`                             |
| F143    | #219  | incorrect generated code        | Arithmetic on a `half` vector does not compile on the host C++ target                                   | none found                                             |
| F144    | #220  | incorrect result at run time    | A function with only `[BackwardDerivative]` gets the forward derivative 0, with no diagnostic           | none found                                             |
| F145    | #221  | compiler crash                  | `bwd_diff(fwd_diff(f))` applied directly stops the compiler: an assert, or a segmentation fault         | none found                                             |
| F146    | #222  | compiler crash                  | An `IDifferentiablePtrType` `out` parameter gives no diagnostic, and `bwd_diff` then stops at an assert | `shader-slang/slang#6086`, `shader-slang/slang#12393`  |
| F147    | #223  | incorrect result at run time    | The derivative through a lambda capture is lost: `fwd_diff` gives 0, not 2, with only a warning         | none found                                             |
| F148    | #224  | correct code is rejected        | A `no_diff` result type on a `[Differentiable]` function makes each `return` an error E30019            | none found                                             |
| F149    | #225  | correct code is rejected        | `extension MyType : IDifferentiable {}` gives `MyType` a `Differential` without fields, then E41031     | none found                                             |
| F150    | #226  | documents and compiler differ   | With `[PrimalSubstitute]`, the value part of `fwd_diff` comes from the substitute, against the guide    | none found                                             |
| F151    | #206  | incorrect code is accepted      | An `internal` custom backward derivative of module A is used by a differentiable caller in module B     | none found                                             |
| F152    | #207  | correct code is rejected        | The second-order differential of a `Tuple` has the element type `float.Differential`, not `float`       | none found                                             |
| F153    | #208  | correct code is rejected        | The derivative data-flow check rejects calls and stores that lose no derivative                         | none found                                             |
| F154    | #209  | documents and compiler differ   | The guide gives the forward derivative of a function with an `out` parameter without that parameter     | none found                                             |
| F155    | #210  | documents and compiler differ   | Five statements on automatic differentiation in the guide and a design note are not correct             | none found                                             |
| F156    | #211  | incorrect result at run time    | A store of a constant into an `inout` parameter keeps the old derivative in `fwd_diff` and `bwd_diff`   | none found                                             |
| F157    | #212  | incorrect result at run time    | A local set to a constant and given as `inout` to a call has an uninitialized derivative in `fwd_diff`  | none found                                             |
| F158    | #213  | incorrect result at run time    | `bwd_diff` loses part of a gradient when an array is read at a variable index and at a constant index   | none found                                             |
| F159    | #214  | incorrect result at run time    | `bwd_diff` gives an incorrect gradient on C++, LLVM and Metal when a branch changes a vector component  | none found                                             |
| F160    | #215  | incorrect result at run time    | `slangi` gives an incorrect derivative for a recursive differentiable function, with no diagnostic      | `shader-slang/slang#10066`, `shader-slang/slang#14340` |
| F161    | #216  | compiler crash                  | An array with a `no_diff` parameter element and an assignment under a branch stops code generation      | `shader-slang/slang#10882`                             |
| F162    | #232  | incorrect result at run time    | `bwd_diff` drops the last iteration of a `while (cond)` loop that ends through a `break` in its body    | none found                                             |
| F163    | #233  | incorrect result at run time    | `bwd_diff` uses the `return` after a `while (cond)` loop when a `return` inside the loop ran            | none found                                             |
| F164    | #234  | compiler crash                  | `bwd_diff` of a `while` loop with `&&` in its condition gives an assert or a segmentation fault         | none found                                             |
| F165    | #235  | compiler crash                  | `bwd_diff` of a `while` loop with `continue` gives a segmentation fault from unbounded recursion        | none found                                             |
| F166    | #236  | compiler crash                  | `bwd_diff` of a `switch` with fall-through gives an assert or a segmentation fault                      | none found                                             |
| F167    | #227  | incorrect generated code        | A `do` loop that runs one time and has a conditional `break` gives SPIR-V that the validator rejects    | `shader-slang/slang#7047`                              |
| F168    | #228  | compiler crash                  | With `-g`, `bwd_diff` of a `[ForceUnroll]` loop over two nested loops stops with an internal error      | none found                                             |
| F169    | #229  | compiler crash                  | `discard` in a differentiated function gives "Slang internal compiler error" with no explanation        | none found                                             |
| F170    | #230  | compiler crash                  | A `[Differentiable]` function that `throws` gives three errors about a hidden interface, then an assert | none found                                             |
| F171    | #231  | incorrect code is accepted      | The compiler accepts `[MaxIters(-1)]` with no diagnostic, and the backward derivative then fails        | none found                                             |

## Numbers that have no issue

- F19: Upstream corrected this defect on 2026-12-11 (`shader-slang/slang#14833`). It does not occur on the latest build.
- F26: Withdrawn. The specification permits the result that the finding reported.
- F28, F29, F30, F31, F32, F49, F50: these numbers are not in this list.

## The builds

- Debug build, macOS arm64, upstream master at commit dc29aa6389 (2026-12-12)
- Release build, Linux x86_64, upstream master at commit dc29aa6389 (2026-12-12)

## The models and the checks

The Lean models, the comparison tools and the reproductions are on the branch `lean-verify` of this repository, in the folder `formal/`. The file `formal/README.md` gives the contents of the folder. Two checks run for each pull request that has the branch `lean-verify` as its base:

1. The Lean models and proofs build.
2. The saved reproductions run with the compiler of the change. The check fails when a result is different from the recorded result. Then the change corrected a finding, or it changed the behaviour of the compiler in a different way. The file `formal/ci/README.md` gives the procedure.

AI assistance: an AI assistant wrote this list from the texts of the issues.
