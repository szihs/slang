#!/bin/sh
# Run from this directory: sh run.sh
B=${SLANG_BUILD:?set SLANG_BUILD to a build configuration folder, for example <slang checkout>/build/Debug}/bin
export DYLD_LIBRARY_PATH=$SLANG_BUILD/lib LD_LIBRARY_PATH=$SLANG_BUILD/lib
cd "$(dirname "$0")"
$B/slangi throw-to-catch-all.slang
echo "rc=$? (expected 2 3; debug build: assert slang-ir-sccp.cpp(1524) param)"
SLANG_ASSERT=release-assert-only $B/slangi throw-to-catch-all.slang
echo "rc=$? (139: segmentation fault, as on a release build)"
$B/slangi control-try-to-catch-all.slang
echo "rc=$? (control: 2 3)"
$B/slangi control-throw-to-typed-catch.slang
echo "rc=$? (control: 2 3)"
