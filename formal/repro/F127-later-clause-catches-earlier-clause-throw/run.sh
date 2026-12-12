#!/bin/sh
# Run from this directory: sh run.sh
B=${SLANG_BUILD:?set SLANG_BUILD to a build configuration folder, for example <slang checkout>/build/Debug}/bin
export DYLD_LIBRARY_PATH=$SLANG_BUILD/lib LD_LIBRARY_PATH=$SLANG_BUILD/lib
cd "$(dirname "$0")"
exe() { $B/slangc "$1" -target exe -o "${1%.slang}.exe" -Xgenericcpp -I${SLANG_ROOT:-$SLANG_BUILD/../..}/include 2>/dev/null && ./"${1%.slang}.exe" || echo "exe route: build or run failed (rerun the slangc line without 2>/dev/null)"; }
$B/slangi sibling-clause-catches.slang
echo "rc=$? (spec: 1 3; observed: 1 2 20)"
exe sibling-exe.slang
$B/slangi catch-all-then-typed.slang
echo "rc=$? (the clause after a catch-all runs: 2 5 20; the spec calls it unreachable)"
$B/slangi catch-after-catch-all-accepted.slang
echo "rc=$? (a clause after a catch-all is accepted without a warning)"
