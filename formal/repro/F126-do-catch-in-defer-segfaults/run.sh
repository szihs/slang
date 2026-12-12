#!/bin/sh
# Run from this directory: sh run.sh
B=${SLANG_BUILD:?set SLANG_BUILD to a build configuration folder, for example <slang checkout>/build/Debug}/bin
export DYLD_LIBRARY_PATH=$SLANG_BUILD/lib LD_LIBRARY_PATH=$SLANG_BUILD/lib
cd "$(dirname "$0")"
for f in defer-catch-unreachable-handler a-empty-handler b-body-has-stmt d-catch-all f-defer-used-after; do
  $B/slangc $f.slang -target spirv -entry main -stage compute -o /dev/null
  echo "$f spirv rc=$? (139: segmentation fault)"
  $B/slangi $f.slang
  echo "$f slangi rc=$?"
done
$B/slangi control-body-has-try.slang
echo "rc=$? (control, the do body has a try: 1 5)"
$B/slangi control-no-defer.slang
echo "rc=$? (control, the same do/catch outside defer: 0)"
