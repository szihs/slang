Two modules export the same link-time constant. slangc links them with no diagnostic and the
value depends on the order of the modules on the command line.

  for m in c1 c2 main; do slangc $m.slang -o $m.slang-module; done
  slangc c1.slang-module c2.slang-module main.slang-module -target exe -o o.exe && ./o.exe

Observed at 986e2f3d82 (Mac) and ea72807df1 (Linux):
  c1 c2 main => 3
  c2 c1 main => 4
  main c1 c2 => 4
  main c2 c1 => 3
A test run saw the same with an exported type. Public issue: shader-slang/slang#13319 (open),
which reports it for a link-time type.
