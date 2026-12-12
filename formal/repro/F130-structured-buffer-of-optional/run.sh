#!/bin/sh
# Run from this directory: sh run.sh
B=${SLANG_BUILD:?set SLANG_BUILD to a build configuration folder, for example <slang checkout>/build/Debug}/bin
export DYLD_LIBRARY_PATH=$SLANG_BUILD/lib LD_LIBRARY_PATH=$SLANG_BUILD/lib
cd "$(dirname "$0")"
$B/slangc structured-buffer-of-optional.slang -target hlsl -entry main -stage compute -o o.hlsl
echo "hlsl rc=$? (types-optional.md:142 says this is not supported; observed: accepted)"
SLANG_RUN_SPIRV_VALIDATION=1 $B/slangc structured-buffer-of-optional.slang -target spirv -entry main -stage compute -o o.spv
echo "spirv rc=$?"
dxc -T cs_6_2 -E main o.hlsl -Fo o.dxil
echo "dxc rc=$?"
