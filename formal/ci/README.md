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
