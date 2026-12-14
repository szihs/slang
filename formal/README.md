# Lean models beside the Slang compiler

This folder is an experiment. It holds Lean 4 models of parts of the Slang
language, programs that compare the compiler with the models, and the
reproductions of the differences that the comparison found.

The folder is only on the branch `lean-verify` of this fork. It is not part of
`shader-slang/slang`, and a change that goes upstream does not include it.

## What is here

| Path                                           | Contents                                                                                                                             |
| ---------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------ |
| `Slang/`                                       | The Lean models and their theorems, one folder for each area                                                                         |
| `*Oracle.lean`, `IrInterp.lean`, `CapGen.lean` | Lean executables. Each one prints the answer of a model for an input file.                                                           |
| `tools/`                                       | Python programs. Each one generates Slang programs for an area, runs the compiler, and compares the output with the Lean executable. |
| `repro/`                                       | One small program or folder for each finding, with the command and the result                                                        |
| `issues/`                                      | The text of the GitHub issues (label `lean-verify`), the guide for that text, and the checker                                        |
| `ci/`                                          | The checks on the saved reproductions and on generated programs, the recorded results for each platform, and the instructions        |
| `lakefile.toml`, `lean-toolchain`              | The Lake project. Lean 4.36.0, no Mathlib.                                                                                           |

## Areas

| Area                                                             | Folder              | Lean files | Theorems |
| ---------------------------------------------------------------- | ------------------- | ---------- | -------- |
| Struct layout (C, std140, std430, D3D constant buffers, WGSL)    | `Slang/Layout/`     | 13         | 183      |
| Integer bit operations                                           | `Slang/Bits/`       | 5          | 312      |
| Constant folding                                                 | `Slang/Fold/`       | 8          | 59       |
| Capabilities                                                     | `Slang/Capability/` | 11         | 95       |
| IR meaning (interpreter for a part of the IR)                    | `Slang/IR/`         | 10         | 29       |
| Conversions and overload resolution                              | `Slang/Conv/`       | 5          | 49       |
| Floating-point constants                                         | `Slang/Float/`      | 4          | 46       |
| Literals and the preprocessor                                    | `Slang/Lex/`        | 8          | 33       |
| Interfaces and generics                                          | `Slang/Generics/`   | 6          | 38       |
| Vectors and matrices                                             | `Slang/Matrix/`     | 3          | 26       |
| Parameter passing and order of evaluation                        | `Slang/Param/`      | 5          | 26       |
| Initialization, enums and bit fields                             | `Slang/Init/`       | 4          | 17       |
| Lambdas                                                          | `Slang/Lambda/`     | 2          | 21       |
| Modules, visibility and name lookup                              | `Slang/Modules/`    | 5          | 55       |
| Error handling and `defer`                                       | `Slang/Errors/`     | 5          | 34       |
| Automatic differentiation: signatures and type rules             | `Slang/DiffSig/`    | 3          | 33       |
| Automatic differentiation: derivative rules of the core module   | `Slang/DiffRules/`  | 2          | 63       |
| Automatic differentiation: forward and backward mode of programs | `Slang/Diff/`       | 3          | 52       |
| Automatic differentiation: loops, branches and early exits       | `Slang/DiffFlow/`   | 2          | 27       |
| Total                                                            |                     | 104        | 1198     |

A theorem here is a statement about a model, checked by the Lean kernel. No
file uses `sorry`, an added axiom, `native_decide` or `unsafe`. A theorem says
nothing about the compiler until a test connects the two. The tools in `tools/`
make that connection: they run generated programs on the compiler and compare
the output with the model.

## Build

1. Install `elan` (the Lean version manager).
2. Run `lake build` in this folder. Lake reads the Lean version from `lean-toolchain`.

## Run a reproduction

Set `SLANG_BUILD` to a build configuration folder of a Slang checkout, for
example `<checkout>/build/Debug`. Then run the script of the finding:

```
SLANG_BUILD=<checkout>/build/Debug sh repro/F123-catch-search-never-returns/run.sh
```

A single `.slang` file in `repro/` has its command in the first comment line.

## Run a comparison tool

Each tool has the commands `gen`, `run` and `report`, and most have `shrink`.
The first lines of each tool give its options. Example:

```
lake build errors-oracle
python3 tools/errors_diff.py gen out --seed 7 --count 50
python3 tools/errors_diff.py run out --runners slangi,exe
python3 tools/errors_diff.py report out
```

The tools read `SLANG_ROOT` (default: the checkout that contains this folder)
and write temporary files below `LEAN_VERIFY_SCRATCH` (default `/tmp/lean-verify`).
Some runners are for macOS only (Metal, MoltenVK).

## Checks on this branch

The workflow `.github/workflows/lean-verify.yml` runs for each push to this
branch and for each pull request that has this branch as its base. A pull
request branch does not have to contain this folder: GitHub runs the workflow
on the merge of the pull request with this branch. The workflow has three
checks.

1. **Lean models and proofs build.** The job builds all models, theorems and
   executables, and it refuses `sorry`, `native_decide`, an added axiom and
   `unsafe`.
2. **Saved reproductions with the compiler of this change.** The job builds
   `slangc` and `slangi` from the change. Then it runs the saved reproductions
   and compares each result with the recorded result in `ci/baseline/`. The job
   fails when a result is different: the change corrected a finding, or it
   changed the behaviour of the compiler in another way.
3. **Generated programs against the Lean models with the compiler of this
   change.** The job builds the compiler in the same way, and it builds four
   Lean oracle programs. Then four tools of `tools/` make programs with a fixed
   seed for struct layout, conversions, constant folding and bit operations.
   The job compares each result of the compiler with the result of the Lean
   model, and it compares the set of differences with the recorded set in
   `ci/generated/`. The job fails when a difference is new or a known
   difference is gone.

`ci/README.md` tells you how to read the reports and how to record a new
result. To run the generated programs with another seed, start the workflow by
hand and give the input `seed`.
