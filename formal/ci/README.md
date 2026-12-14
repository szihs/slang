# Checks with the compiler of a change

This folder holds the data of two checks. Each check uses a compiler that is built from the change.

- The reproduction check runs the saved reproduction of each known finding. It tells you that a known finding changed.
- The generated-program check runs many generated programs and compares each result with a Lean model. It tells you that the compiler and a model disagree in a new place.

# Reproduction check

The findings of this project each have a small saved reproduction under `formal/repro/`. The reproduction check runs these reproductions with a freshly built compiler. It then tells you if the result of a reproduction is different from the recorded result. A different result means that a pull request fixed a finding, or that the behaviour of the compiler changed in another way.

## Files

- `formal/tools/repro_check.py` is the tool. It needs Python 3 and nothing else.
- `formal/ci/manifest.json` lists the checks. One check runs one command on one reproduction.
- `formal/ci/baseline/<platform>.json` holds the recorded result of each check on one platform, for example `mac-debug` or `linux-release`.
- `formal/ci/skipped.json` lists the reproduction files that have no check, with the reason. Most of them need `slang-test`, a GPU, `dxc` or Metal.

## What a check records

A check runs `slangc`, `slangc -E`, `slangi`, or `slangc -target exe` followed by the program. A `script` check runs the `run.sh` of a reproduction folder. The tool copies the reproduction to a temporary folder and runs the command there. The output of the compiler and of the program is joined into one text. When the command writes a text file with `-o {out}.<ext>`, the tool adds that file to the text.

The tool then normalizes the text. It replaces the temporary folder, the build folder and the repository folder by placeholders. It removes trailing spaces and drops memory addresses.

The observation of a check has four parts:

- The exit status. A command that runs longer than its timeout is stopped, and the exit status is `timeout`. A crash gives `signal:SIGSEGV` or a similar name.
- `markers`: short strings that show the defect, for example an error code or wrong numbers. The tool records if each marker is in the text.
- `absent`: strings that must not be in the text while the defect is there, for example a missing diagnostic.
- A SHA-256 of the normalized text. A check with `"text": false` in the manifest has no SHA-256, because its output holds a value that changes between runs. Only its exit status and its markers are compared.

`fixed_markers` are strings that the text has when the finding is fixed, for example the expected numbers. They do not change the result class. They only add the words "looks fixed" to the report.

## Run it locally

Build the compiler first. Then run these commands from the root of the repository:

```sh
python3 formal/tools/repro_check.py check --build build/Release --repo . --platform linux-release --report report.md
python3 formal/tools/repro_check.py check --build build/Debug --repo . --platform mac-debug --only F97,F123
python3 formal/tools/repro_check.py probe --build build/Debug --repo . --only F97
python3 formal/tools/repro_check.py list
```

`--build` is the build folder that holds `bin/slangc`, `bin/slangi` and `lib/`. `--repo` is the Slang checkout, for the include folder of host programs. `--jobs` sets the number of checks that run at the same time (the default is 2). `--keep` keeps the temporary folder. `probe` prints the normalized output of each check, which helps you to choose markers.

## Result classes

- `same`: the exit status and every marker and `absent` string are as in the baseline.
- `changed`: the exit status is different, or a marker or `absent` string changed. The check fails with exit status 1. When all `fixed_markers` are present, the report says "looks fixed". Otherwise it says "changed", which can be a regression.
- `text-changed`: the exit status and the markers are as in the baseline, but the output text is different. The report lists it, but the check does not fail.
- `unstable`: the result was different between the two runs of `record`, or it changed between two runs of `check`. The report lists it, but the check does not fail.
- `new`: the check has no entry in the baseline yet. The check does not fail.
- `missing`: the reproduction file of the check is not in `formal/repro/`. A branch gets a reproduction file only after its issue is filed, so the manifest can name a file that is not there yet. The check does not fail, and `record` writes no entry for it.

The option `--fail-on` sets the classes that make `check` exit with status 1. The default is `changed`. For example, `--fail-on changed,new,missing` also fails when a check has no baseline entry or no reproduction file.

When the first run of a check is different from the baseline, the tool runs it a second time. This prevents a false result from a slow or busy machine.

## Update the baseline after a fix

A pull request that fixes a finding makes its checks `changed`. This is intentional, but the baseline must be updated on purpose. Record the checks of that finding again with the compiler of the pull request:

```sh
python3 formal/tools/repro_check.py record --build build/Release --repo . --platform linux-release --only F97
```

`record --only` replaces only the entries of the selected checks and keeps the others. It also keeps the note of the baseline file unless you give `--note`. Commit the new baseline file with the pull request, and say in the description which findings it fixes. When you add a check to the manifest, record it with `--only` in the same way.

To record a new platform, run `record` without `--only`. It runs each check two times and marks a check `unstable` when the two runs give different results.

## Update the baseline after a merge of upstream master

The branch `lean-verify` gets the new commits of upstream master by a merge. A merge can change results: upstream fixed a finding, or the line numbers in the output moved.

1. Merge upstream master into the branch, and build the compiler of the merged tree.
2. Run `check`. Examine each `changed` check: an upstream commit fixed the finding, or the behaviour changed in another way. A `text-changed` check has the same exit status and markers. Compare its old and new text with `probe` if you must know what moved.
3. Record all checks again, and name the commit in the note:

```sh
python3 formal/tools/repro_check.py record --build build/Release --repo . --platform linux-release --note "Release build, Linux x86_64, upstream master at commit <commit>"
```

4. Commit the new baseline file together with the merge.

The baselines of the two platforms can be at different commits. The note in each baseline file names the commit of its build.

## Limits

- The check only sees what its markers describe. A change that does not touch the exit status or a marker is only `text-changed`.
- Some reproductions read memory that has no value, or depend on the host C++ compiler. Their markers avoid these values, so the check sees less of the defect.
- A debug build can stop at an assertion where a release build crashes or prints a result. Each platform has its own baseline for this reason. Do not compare a debug baseline with a release build.
- Findings that need `slang-test`, a GPU, CUDA, Metal, `dxc` or `glslangValidator` have no check. `skipped.json` lists them.
- The LLVM checks need a build with the LLVM back end (`slang-llvm`). Without it, these checks record an error.

# Generated-program check

A harness in `formal/tools/` makes many small Slang programs for one area. For each program, a Lean model gives the expected result and the compiler gives the real result. The harness makes the same programs each time, because the seed is fixed. The check tells you if the set of differences between the compiler and the models is not the recorded set.

## Files

- `formal/tools/gen_check.py` is the tool. It needs Python 3, a build of the compiler, and the Lean oracle programs.
- `formal/ci/generated.json` lists the runs. One run is one harness with its options and its seed. The tool replaces each name in braces, for example `{slangc}` or `{seed}`, by its value.
- `formal/ci/generated/<platform>.json` holds the recorded result of each run on one platform.
- `formal/tools/*_diff.py` are the harnesses. The option `--summary FILE` makes a harness write its result as a JSON file.

## The runs

| Run                | Lean program    | What it compares                                                                                                                        |
| ------------------ | --------------- | --------------------------------------------------------------------------------------------------------------------------------------- |
| `layout.row-plain` | `layout-oracle` | The offsets of generated structs in SPIR-V and in the reflection JSON, for four layout configurations                                   |
| `conv.scalars`     | `conv-oracle`   | Implicit conversions, the choice of an overload and the result type of an operator, for each pair of scalar types. The set is complete. |
| `fold.integers`    | `fold-oracle`   | Integer expressions that the front end folds, that the IR folds, and that the interpreter computes                                      |
| `bits.cpu`         | `bits-oracle`   | The integer bit operations of the core module, as a host executable and in the interpreter                                              |

The four runs make 131,488 comparisons on the Linux release build.

## What a run records

The summary of a harness has four parts:

- `total`: the number of comparisons.
- `items`: each observation that the implementation model does not predict. The key names the generated case, for example `run mismatch k=cast t=int d=bool x=100`. The value is the category of the difference, for example `run mismatch cast int bool`.
- `classes`: counts for the report.
- `details`: the text of some differences for the report.

The baseline holds `total`, `items` and `classes` for each run, and the check compares `total` and `items`. An item is a known difference: the compiler does not do what the model says, and the difference is recorded. The Linux release baseline has no item for the layout run and the conversion run. It has 112 items for the folding run, all in the interpreter: 110 conversions to `bool` (finding 22) and 2 logical-not operations on a 64-bit value whose low half is zero. It has 48 items for the bit-operation run: the interpreter does not run these operations.

Some values are not items, because they are not stable. For example, the result of an operation that has undefined behaviour in the generated C++ is counted in `classes` only.

## Run it locally

Build the compiler and the four oracle programs first. Then run the commands from the root of the repository:

```sh
(cd formal && lake build layout-oracle conv-oracle fold-oracle bits-oracle)
python3 formal/tools/gen_check.py check --build build/Release --repo . --platform linux-release --report report.md
python3 formal/tools/gen_check.py check --build build/Debug --repo . --platform mac-debug --only fold
python3 formal/tools/gen_check.py list
```

`--oracles` is the folder of the oracle programs (the default is `formal/.lake/build/bin`). `--only` selects runs by their id or by their area. `--jobs` sets the number of compilations that run at the same time (the default is 4). `--keep` keeps the temporary folder.

## Result classes of a run

- `same`: the number of comparisons and the items are as in the baseline.
- `changed`: the number of comparisons is different, an item is new, an item is gone, or an item has another category. The check fails with exit status 1. A new item is a regression or a new finding. An item that is gone means that the change corrected a known difference. The report lists the new items and the items that are gone.
- `failed`: the harness wrote no summary, for example because an oracle program is missing. The check fails.
- `unstable`: two runs gave different results. The report lists it, but the check does not fail.
- `new`: the run has no entry in the baseline yet. The check does not fail.
- `explored` and `new-category`: only with `--seed`, see below.

When the first run is different from the baseline, the tool runs the harness a second time, as the reproduction check does.

## Other programs with `--seed`

`check --seed N` makes other programs than the recorded ones. The keys of the items then mean nothing, so the tool compares only the categories:

- `explored`: each difference has a category that the baseline has. The check does not fail.
- `new-category`: a difference has a category that the baseline does not have. The check fails. Examine the difference: it can be a new finding.

A run with `"seed": null` has a complete set of cases, so `--seed` does not change it.

The workflow has the input `seed` for this. Start the workflow by hand ("Run workflow") and give a number. A schedule cannot start it: GitHub runs a scheduled workflow only from the default branch of a repository, and this workflow is only on the branch `lean-verify`.

## Update the baseline of the generated programs

Record a run again when a change corrects a known difference, when a harness or a model changes, or after a merge of upstream master that changes a result:

```sh
python3 formal/tools/gen_check.py record --build build/Release --repo . --platform linux-release --only fold
```

`record` runs each harness two times. An item that is in only one of the two runs goes into the list `unstable` of the run, and `check` ignores it. `record --only` replaces only the selected runs and keeps the note of the file unless you give `--note`. Commit the new baseline file with the change, and say in the description what changed.

The workflow can also record on the hosted runner: start it by hand with the input `record`. The job uploads the file `recorded-generated-linux-release.json`.

## Limits of the generated-program check

- A harness only makes the programs that its generator knows. A defect in another shape of program is not found.
- The check compares with the model of the implementation, not with the specification. A known difference between the implementation and the specification stays in its issue, and this check does not report it again.
- When the compiler and a model differ, one of them is wrong, or the specification does not decide. A person must examine a new item before the baseline changes.
- The four runs are the fast areas. The other harnesses need more time or more tools, and they are not in the list.
