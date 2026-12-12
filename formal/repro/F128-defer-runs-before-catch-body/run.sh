#!/bin/sh
# Run from this directory: sh run.sh
B=${SLANG_BUILD:?set SLANG_BUILD to a build configuration folder, for example <slang checkout>/build/Debug}/bin
export DYLD_LIBRARY_PATH=$SLANG_BUILD/lib LD_LIBRARY_PATH=$SLANG_BUILD/lib
cd "$(dirname "$0")"
exe() { $B/slangc "$1" -target exe -o "${1%.slang}.exe" -Xgenericcpp -I${SLANG_ROOT:-$SLANG_BUILD/../..}/include 2>/dev/null && ./"${1%.slang}.exe" || echo "exe route: build or run failed (rerun the slangc line without 2>/dev/null)"; }
$B/slangi defer-order-slangi.slang
echo "rc=$? (statements-defer.md:35-38: 0 300 100 400; observed: 0 100 300 400)"
exe defer-order-after-catch.slang
$B/slangi control-no-earlier-try.slang
echo "rc=$? (control without the earlier try: 0 300 100 400)"
