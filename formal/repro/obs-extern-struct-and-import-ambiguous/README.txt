Observation, not counted: main imports the module that exports Ext0 and also declares `extern struct Ext0 : I;`.
Run: slangc main.slang -target exe -o x
Observed (986e2f3d82): error E39999: ambiguous call to 'Ext0' with arguments of type (int), with the same
candidate listed twice. Linking the same files as separately compiled modules prints 6.
