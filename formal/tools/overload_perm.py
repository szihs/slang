# perm.py <slangc> : compile the 6 orders of the three f declarations of A2 and print each outcome
import itertools, subprocess, sys, os
decls = ['R1_ f(int8_t x) { return {}; }', '[OverloadRank(1)] extern R1_ f(int8_t x);', 'R2_ f(int16_t x) { return {}; }']
for perm in itertools.permutations(range(3)):
    src = 'struct Z_ {}; struct R1_ {}; struct R2_ {};\n' + '\n'.join(decls[i] for i in perm) + '\nvoid t() { Z_ z = f(1); }\nvoid main() {}\n'
    fn = 'a2_%d%d%d.slang' % perm
    open(fn, 'w').write(src)
    p = subprocess.run([sys.argv[1], fn, '-target', 'spirv-asm', '-stage', 'compute', '-entry', 'main', '-o', 'x.spv'], capture_output=True, text=True)
    out = p.stdout + p.stderr
    if 'ambiguous' in out: res = 'ambiguous'
    elif "got 'R1_'" in out: res = 'R1_'
    elif "got 'R2_'" in out: res = 'R2_'
    else: res = 'other: ' + out[:200].replace('\n', ' | ')
    print(perm, res)
