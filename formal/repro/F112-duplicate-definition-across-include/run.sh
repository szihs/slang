#!/bin/sh
# Run from this directory: sh run.sh
B=${SLANG_BUILD:?set SLANG_BUILD to a build configuration folder, for example <slang checkout>/build/Debug}/bin
export DYLD_LIBRARY_PATH=$SLANG_BUILD/lib LD_LIBRARY_PATH=$SLANG_BUILD/lib
cd "$(dirname "$0")"
exe() { $B/slangc "$1" -target exe -o "${1%.slang}.exe" -Xgenericcpp -I${SLANG_ROOT:-$SLANG_BUILD/../..}/include 2>/dev/null && ./"${1%.slang}.exe" || echo "exe route: build or run failed (rerun the slangc line without 2>/dev/null)"; }
$B/slangi u.slang
exe ux.slang
$B/slangi u1.slang
