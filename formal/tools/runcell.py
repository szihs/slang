# runcell.py <slangc> <cell.slang> <target> [timeout] : run one compile with a time limit, print status + first lines
import subprocess, sys, os, time
slangc, cell, target = sys.argv[1], sys.argv[2], sys.argv[3]
limit = float(sys.argv[4]) if len(sys.argv) > 4 else 60
env = dict(os.environ, SLANG_RUN_SPIRV_VALIDATION='1')
out = '/dev/null'
t0 = time.time()
try:
    p = subprocess.run([slangc, cell, '-target', target, '-stage', 'compute', '-entry', 'computeMain', '-o', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'out.' + target)],
                       capture_output=True, text=True, timeout=limit, env=env)
    rc = p.returncode
    txt = (p.stdout + p.stderr)
    lines = [l for l in txt.splitlines() if l.strip()][:int(os.environ.get('NLINES', '3'))]
    print(f"[{os.path.basename(cell)} -> {target}] exit={rc} ({time.time()-t0:.1f}s)")
    for l in lines: print("    " + l[:230])
except subprocess.TimeoutExpired:
    print(f"[{os.path.basename(cell)} -> {target}] TIMEOUT after {limit:.0f}s")
