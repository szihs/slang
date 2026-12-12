#!/bin/sh
# F71: two modules give one link-time name two different definitions. The link succeeds with no
# diagnostic, and the order of the modules on the command line selects the definition.
# Observed (dc29aa6389, Mac debug):
#   const_a const_b const_main -> 3     const_b const_a const_main -> 4
#   const_main const_a const_b -> 4     const_main const_b const_a -> 3
#   fn_a fn_b fn_main -> 12             fn_b fn_a fn_main -> 20
#   fn_main fn_a fn_b -> 20             fn_main fn_b fn_a -> 12
#   ext_m1 ext_main -> 1 1              ext_main ext_m1 -> 2 2
# Usage: SLANG_BUILD=<build dir> sh run.sh
B=${SLANG_BUILD:?set SLANG_BUILD}
export DYLD_LIBRARY_PATH=$B/lib LD_LIBRARY_PATH=$B/lib
W=$(mktemp -d)
cp ./*.slang "$W"
cd "$W" || exit 1
for m in const_a const_b const_main fn_a fn_b fn_main ext_m1 ext_main; do
  "$B/bin/slangc" $m.slang -o $m.slang-module 2>/dev/null || echo "module $m failed"
done
link() {
  args=""
  for m in "$@"; do args="$args $m.slang-module"; done
  "$B/bin/slangc" $args -target exe -o o.exe -Xgenericcpp -I"$B/../../include" >log.txt 2>&1
  echo "$* -> slangc exit $? -> $(./o.exe | tr '\n' ' ')"
  rm -f o.exe
}
link const_a const_b const_main
link const_b const_a const_main
link const_main const_a const_b
link const_main const_b const_a
link fn_a fn_b fn_main
link fn_b fn_a fn_main
link fn_main fn_a fn_b
link fn_main fn_b fn_a
link ext_m1 ext_main
link ext_main ext_m1
cd /
rm -rf "$W"
