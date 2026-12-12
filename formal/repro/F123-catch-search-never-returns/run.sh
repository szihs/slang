#!/bin/sh
# Run from this directory: sh run.sh
B=${SLANG_BUILD:?set SLANG_BUILD to a build configuration folder, for example <slang checkout>/build/Debug}/bin
export DYLD_LIBRARY_PATH=$SLANG_BUILD/lib LD_LIBRARY_PATH=$SLANG_BUILD/lib
cd "$(dirname "$0")"
T="timeout 40" # the hang cases never finish; 124 means stopped by the timeout
$T $B/slangi hang-two-unmatched.slang
echo "rc=$? (expected output 3 0; observed: never finishes)"
$T $B/slangc hang-two-unmatched.slang -target hlsl -entry main -stage compute -o /dev/null
echo "rc=$?"
$T $B/slangc hang-spec-example.slang -target spirv -o /dev/null
echo "rc=$? (the example of statements-do-catch.md:46-122)"
$B/slangi control-one-unmatched.slang
echo "rc=$? (control with one unmatched clause: 3 0)"
