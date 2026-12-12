Two modules export the same function with different bodies; the link succeeds and the result depends on the order.
Run (each module precompiled first with: slangc <m>.slang -o <m>.slang-module):
  slangc c1.slang-module c2.slang-module main.slang-module -target exe -o x && ./x
Observed (986e2f3d82): order c1 c2 main prints 12; c2 c1 main prints 20; main c1 c2 prints 20; main c2 c1 prints 12.
Expected: a duplicate-definition error. Public issue #13319 (open) covers constants and types.
