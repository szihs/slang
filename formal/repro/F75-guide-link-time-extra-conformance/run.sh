#!/bin/sh
# F75 (6): user guide chapter 10 says "both the name and type conformance clauses must match exactly
# between an `export` and an `extern` declaration". Here the export has one more conformance (J).
# Observed (dc29aa6389, Mac debug): the link succeeds and the program prints 7.
# Usage: SLANG_BUILD=<build dir> sh run.sh
set -e
B=${SLANG_BUILD:?set SLANG_BUILD}
export DYLD_LIBRARY_PATH=$B/lib LD_LIBRARY_PATH=$B/lib
W=$(mktemp -d)
cp common.slang impl.slang main.slang "$W"
cd "$W"
for m in common impl main; do "$B/bin/slangc" $m.slang -o $m.slang-module; done
"$B/bin/slangc" common.slang-module impl.slang-module main.slang-module -target exe -o o.exe -Xgenericcpp -I"$B/../../include"
./o.exe
cd /
rm -rf "$W"
