# Build an mtlrun spec from the TEST_INPUT lines of a slang-test file.
# Buffers get Metal indices in declaration order (checked against the MSL).
import re, sys
src = open(sys.argv[1]).read()
out = []
for i, m in enumerate(re.finditer(r'//TEST_INPUT:ubuffer\(data=\[([^\]]*)\][^)]*\)', src)):
    words = m.group(1).split()
    out.append("buf %d %d %s" % (i, len(words), " ".join(words)))
print("\n".join(out))
