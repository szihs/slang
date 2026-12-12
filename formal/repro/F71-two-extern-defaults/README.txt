Two modules give the same extern constant different default values; the link succeeds and the order decides.
Run (each module precompiled first): slangc m1.slang-module main.slang-module -target exe -o x && ./x
Observed (986e2f3d82): order m1 main prints 1 1; order main m1 prints 2 2.
