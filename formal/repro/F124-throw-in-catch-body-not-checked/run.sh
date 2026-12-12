#!/bin/sh
# Run from this directory: sh run.sh
B=${SLANG_BUILD:?set SLANG_BUILD to a build configuration folder, for example <slang checkout>/build/Debug}/bin
export DYLD_LIBRARY_PATH=$SLANG_BUILD/lib LD_LIBRARY_PATH=$SLANG_BUILD/lib
cd "$(dirname "$0")"
$B/slangi rethrow-in-nonthrowing.slang
echo "rc=$? (debug build: assert slang-ir-lower-error-handling.cpp(170) throwAttr)"
SLANG_ASSERT=release-assert-only $B/slangi rethrow-in-nonthrowing.slang
echo "rc=$? (139: segmentation fault, as on a release build)"
$B/slangi rethrow-wrong-type.slang
echo "rc=$? (accepted, prints 5 9: an EA value caught as EB)"
$B/slangi rethrow-struct-as-int.slang
echo "rc=$? (accepted, prints 11 9: a struct caught as int)"
$B/slangc rethrow-struct-as-int.slang -target hlsl -entry main -stage compute -o r.hlsl && dxc -T cs_6_2 -E main r.hlsl -Fo r.dxil
echo "rc=$? (dxc: too many elements in vector initialization)"
$B/slangi control-throw-direct-wrong-type.slang
echo "rc=$? (control: the same throw outside a catch body is E30116)"
$B/slangi control-throw-direct-nonthrowing.slang
echo "rc=$? (control: E30115)"
