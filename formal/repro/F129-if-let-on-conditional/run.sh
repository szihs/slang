#!/bin/sh
# Run from this directory: sh run.sh
B=${SLANG_BUILD:?set SLANG_BUILD to a build configuration folder, for example <slang checkout>/build/Debug}/bin
export DYLD_LIBRARY_PATH=$SLANG_BUILD/lib LD_LIBRARY_PATH=$SLANG_BUILD/lib
cd "$(dirname "$0")"
$B/slangi if-let-conditional.slang
echo "rc=$? (guide 03-convenience-features.md:572-573 says this form is allowed; observed E30027)"
$B/slangi control-if-let-optional.slang
echo "rc=$? (control: 7 9)"
$B/slangi control-conditional-get.slang
echo "rc=$? (control with .get(): 7 9)"
