#!/bin/sh
# F151: an internal custom derivative of module A is used in module B.
# usage: SLANG_BUILD=<slang checkout>/build/Debug sh run.sh
B=${SLANG_BUILD:?set SLANG_BUILD to a build configuration folder, for example <slang checkout>/build/Debug}/bin
export DYLD_LIBRARY_PATH=$SLANG_BUILD/lib LD_LIBRARY_PATH=$SLANG_BUILD/lib
cd "$(dirname "$0")" || exit 1
echo "--- slangi B.slang (a [Differentiable] caller in module B; the guide says E41022, the compiler prints 100)"
$B/slangi B.slang
echo "rc=$?"
echo "--- slangi B3.slang (bwd_diff applied to f directly in module B: E30600)"
$B/slangi B3.slang
echo "rc=$?"
