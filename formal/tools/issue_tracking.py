#!/usr/bin/env python3
"""Write the text of the tracking issue, formal/issues/TRACKING.md.

Usage:  python3 -I formal/tools/issue_tracking.py

The tracking issue lists every finding that is filed as an issue, by area, with the type
of the finding and the related upstream issue. The data comes from formal/issues/filed.json
(issue numbers and titles) and from the header line of each issue text (type, upstream).
The numbers in NO_ISSUE have no issue, and the list says why where a reason is public.
"""
import collections, json, os, re

HERE = os.path.dirname(os.path.abspath(__file__))
ISSUES = os.path.join(os.path.dirname(HERE), "issues")

# Area name and the finding numbers in it. A number that is not here goes to the last area.
AREAS = [
    ("Struct layout", list(range(1, 7))),
    ("WGSL layout", list(range(81, 86))),
    ("Integer bit operations", list(range(8, 15))),
    ("Integer arithmetic on each target", list(range(39, 44))),
    ("Floating point and constant folding", [7] + list(range(19, 22)) + list(range(44, 49))),
    ("Capabilities", list(range(15, 19))),
    ("The `slangi` interpreter and the test runner", list(range(22, 28)) + [55, 67]),
    ("Conversions, operators and overload resolution", list(range(33, 39)) + list(range(51, 55))),
    ("Literals and the preprocessor", list(range(56, 67))),
    ("Interfaces and generics", list(range(68, 81))),
    ("Vectors and matrices", list(range(86, 94))),
    ("Parameter passing and order of evaluation", [94, 95]),
    ("Initialization, enums and bit fields", list(range(96, 102))),
    ("Control flow and statements", list(range(102, 110))),
    ("Lambdas", [110]),
    ("Modules, visibility and name lookup", list(range(111, 123))),
    ("Error handling, `defer` and `Optional`", list(range(123, 131))),
    ("Automatic differentiation", []),
]
NO_ISSUE = {
    19: "Upstream corrected this defect on 2026-12-11 (`shader-slang/slang#14833`). It does not occur on the latest build.",
    26: "Withdrawn. The specification permits the result that the finding reported.",
}
NOT_LISTED = [28, 29, 30, 31, 32, 49, 50]


def header(key):
    t = open(os.path.join(ISSUES, key + ".md"), encoding="utf-8").read()
    m = re.search(r"\*\*Finding \d+\.\*\* Type: ([^.]*)\. Upstream issue: (.*)", t)
    typ = m.group(1).strip() if m else ""
    ups = re.findall(r"`shader-slang/slang#\d+`", m.group(2)) if m else []
    return typ, ", ".join(dict.fromkeys(ups)) if ups else "none found"


def main():
    filed = json.load(open(os.path.join(ISSUES, "filed.json")))
    rows = {}
    types = collections.Counter()
    for key, v in filed.items():
        n = int(key[1:])
        typ, ups = header(key)
        title = re.sub(r"^\[F\d+\]\s*", "", v["title"]).replace("|", "\\|")
        rows[n] = (v["number"], typ, title, ups)
        types[typ] += 1
    placed = set()
    sections = []
    for name, nums in AREAS:
        mine = [n for n in nums if n in rows]
        if name == AREAS[-1][0]:
            mine = sorted(n for n in rows if n not in placed)
        placed.update(mine)
        if mine:
            sections.append((name, mine))
    assert placed == set(rows), sorted(set(rows) - placed)
    out = []
    out.append("title: [lean-verify] List of all findings and their issues")
    out.append("labels: lean-verify")
    out.append("")
    out.append("## Summary")
    out.append("")
    out.append(
        f"This issue is the list of the {len(rows)} findings that are filed as issues with the label `lean-verify`. "
        "A finding is a place where two of these sources do not agree: the Slang compiler, its tests, "
        "the language specification, and the user guide. Models in the Lean proof assistant found "
        "most of the findings. A small program shows each finding on a build of the compiler."
    )
    out.append("")
    out.append("## How to read an issue")
    out.append("")
    out.append("Each issue has the same parts, in this order:")
    out.append("")
    out.append("1. The summary: what occurs and what must occur.")
    out.append("2. The background: the feature, for a reader who does not use it each day.")
    out.append("3. The intuition: a diagram with the values of the example.")
    out.append("4. The reproduction: a small program, the command, the expected result and the actual result.")
    out.append("5. The cause in the compiler, when it is known.")
    out.append("6. The evidence: the result on a debug build for macOS and on a release build for Linux.")
    out.append("7. Three questions with answers, to make sure that the reader understands the finding.")
    out.append("")
    out.append("The column `Upstream` gives a related issue of the repository `shader-slang/slang`. The issue text tells you the relation.")
    out.append("")
    out.append("## Findings by type")
    out.append("")
    out.append("```mermaid")
    out.append("pie showData")
    out.append("  title Findings by type")
    for typ, c in types.most_common():
        out.append(f'  "{typ.capitalize()}" : {c}')
    out.append("```")
    out.append("")
    out.append("| Type | Number of findings |")
    out.append("| --- | --- |")
    for typ, c in types.most_common():
        out.append(f"| {typ.capitalize()} | {c} |")
    out.append("")
    out.append("## Findings by area")
    out.append("")
    for name, mine in sections:
        out.append(f"### {name}")
        out.append("")
        out.append("| Finding | Issue | Type | Title | Upstream |")
        out.append("| --- | --- | --- | --- | --- |")
        for n in mine:
            num, typ, title, ups = rows[n]
            out.append(f"| F{n} | #{num} | {typ} | {title} | {ups} |")
        out.append("")
    out.append("## Numbers that have no issue")
    out.append("")
    for n, why in sorted(NO_ISSUE.items()):
        if n not in rows:
            out.append(f"- F{n}: {why}")
    missing = [n for n in NOT_LISTED if n not in rows]
    if missing:
        out.append(f"- {', '.join('F%d' % n for n in missing)}: these numbers are not in this list.")
    out.append("")
    out.append("## The builds")
    out.append("")
    builds = json.load(open(os.path.join(ISSUES, "builds.json")))
    for b in builds if isinstance(builds, list) else builds.values():
        label = b["label"] if isinstance(b, dict) else str(b)
        out.append(f"- {label}")
    out.append("")
    out.append("## The models and the checks")
    out.append("")
    out.append(
        "The Lean models, the comparison tools and the reproductions are on the branch `lean-verify` of this "
        "repository, in the folder `formal/`. The file `formal/README.md` gives the contents of the folder. "
        "Two checks run for each pull request that has the branch `lean-verify` as its base:"
    )
    out.append("")
    out.append("1. The Lean models and proofs build.")
    out.append(
        "2. The saved reproductions run with the compiler of the change. The check fails when a result is different "
        "from the recorded result. Then the change corrected a finding, or it changed the behaviour of the compiler "
        "in a different way. The file `formal/ci/README.md` gives the procedure."
    )
    out.append("")
    out.append("AI assistance: an AI assistant wrote this list from the texts of the issues.")
    out.append("")
    path = os.path.join(ISSUES, "TRACKING.md")
    open(path, "w", encoding="utf-8").write("\n".join(out))
    print("wrote", path, "findings:", len(rows), "areas:", len(sections))


if __name__ == "__main__":
    main()
