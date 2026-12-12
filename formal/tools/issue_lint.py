#!/usr/bin/env python3
"""Lint a fork-issue draft (formal/issues/F<n>.md) before it is filed.

Usage:  python3 -I formal/tools/issue_lint.py formal/issues/F123.md [more.md ...]
        python3 -I formal/tools/issue_lint.py --quiz-positions 123     (prints e.g. "B A C")
        python3 -I formal/tools/issue_lint.py --body formal/issues/F123.md   (prints the body only)

A draft is: header lines `title:`, `labels:`, `type:`, `repro:` (one or more), a line `---`,
then the issue body in GitHub Markdown. Exit status 0 means no ERROR lines; WARN lines
are for the writer to read and either repair or accept.

What it enforces (see formal/issues/GUIDE.md): the section order, a Mermaid diagram in a
small safe subset, reproduction code equal to the files under formal/repro/, no private
or local text, no text that GitHub turns into a link to another issue, the quiz layout,
and the ASD-STE100 writing rules that a script can test (sentence length, contractions,
semicolons, a short list of words that STE does not approve, -ing forms, passive voice).
The full STE dictionary is not available here, so the word test is partial.
"""
import hashlib, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPRO = os.path.join(os.path.dirname(HERE), "repro")

SECTIONS = ["Summary", "Background", "What occurs", "Reproduction",
            ("Cause in the compiler", "Where the documents and the compiler differ"),
            "Evidence", "Related information"]
TYPES = ["compile does not stop", "compiler crash", "incorrect result at run time",
         "incorrect generated code", "incorrect code is accepted", "correct code is rejected",
         "incorrect or missing diagnostic", "documents and compiler differ", "test defect",
         "performance"]
LABELS = {"bug", "documentation", "lean-verify"}

FORBIDDEN = [r"/Users/", r"/private/", r"/tmp/", r"scratchpad", r"PLAN\.md", r"formal/", r"\.dyn\.",
             r"owner-only"]
# More patterns (private names) are read from
# formal/issues/private_patterns.txt, one regular expression per line. That file is local
# and is not committed, so the patterns themselves do not become public.
try:
    with open(os.path.join(os.path.dirname(HERE), "issues", "private_patterns.txt"), encoding="utf-8") as _f:
        FORBIDDEN += [l.strip() for l in _f if l.strip() and not l.startswith("#")]
except OSError:
    pass
# Words that ASD-STE100 does not approve (partial list) and what to use.
UNAPPROVED = {
    "should": "must", "may": "can / it is possible that", "might": "can / it is possible that",
    "could": "can", "would": "(use the present or future tense)", "which": "that",
    "since": "because / from", "once": "when / after", "via": "through / with",
    "utilize": "use", "utilizes": "use", "utilized": "use", "perform": "do", "performs": "do",
    "performed": "do", "ensure": "make sure", "ensures": "make sure", "verify": "make sure",
    "verifies": "make sure", "require": "it is necessary / must", "requires": "it is necessary / must",
    "required": "necessary", "need": "it is necessary / must", "needs": "it is necessary / must",
    "needed": "necessary", "allow": "let", "allows": "let", "allowed": "permitted",
    "enable": "let / make possible", "enables": "let / make possible", "obtain": "get",
    "obtains": "get", "provide": "give / supply", "provides": "give / supply", "provided": "given",
    "indicate": "show", "indicates": "show", "however": "but", "therefore": "as a result",
    "thus": "as a result", "hence": "as a result", "wrong": "incorrect", "wrongly": "incorrectly",
    "happen": "occur", "happens": "occur", "happened": "occurred", "whereas": "but",
    "although": "but", "though": "but", "whilst": "while (time only)", "upon": "on / when",
    "prior": "before", "subsequent": "after / next", "subsequently": "then", "currently": "now",
    "additionally": "also", "furthermore": "also", "moreover": "also", "etc": "(give the items)",
    "e.g": "for example", "i.e": "that is", "just": "only", "simply": "only", "actually": "(delete)",
    "basically": "(delete)", "very": "(delete or give a value)", "quite": "(delete)",
    "numerous": "many", "several": "some / give the number", "multiple": "many / more than one",
    "big": "large", "little": "small", "begin": "start", "begins": "start", "commence": "start",
    "terminate": "stop", "terminates": "stop", "terminated": "stopped", "attempt": "try",
    "attempts": "try", "discover": "find", "discovered": "found", "demonstrate": "show",
    "demonstrates": "show", "encounter": "find / get", "encounters": "find / get",
    "issue": "problem / defect (the word 'issue' only for a GitHub issue)",
    "fix": "correction / correct", "fixes": "correction / correct", "fixed": "corrected",
    "bug": "defect", "crash": "(say what occurs: segmentation fault, assert, internal error)",
    "whether": "if", "despite": "(rewrite)", "regardless": "(rewrite)", "ought": "must",
    "shall": "must", "cannot": "can not is not STE either: use 'not able to' or 'does not'",
}
# 'issue', 'crash', 'bug', 'fix', 'cannot' are too useful to forbid outright: WARN only.
SOFT = {"issue", "crash", "bug", "fix", "fixes", "fixed", "cannot", "several", "multiple", "just",
        "whether", "required", "needed", "allowed", "provided", "once", "since"}
ING_OK = {"string", "strings", "thing", "things", "nothing", "something", "anything", "everything",
          "during", "floating", "warning", "warnings", "setting", "settings", "padding", "binding",
          "bindings", "spelling", "meaning", "meanings", "missing", "following", "remaining",
          "ring", "bring", "king", "single", "being", "heading", "building", "mapping", "ordering",
          "nesting", "casting", "rounding", "testing", "lowering", "inlining", "unrolling", "folding",
          "linking", "shadowing", "swizzling", "overloading", "checking", "parsing", "matching",
          "indexing", "packing", "caching", "logging", "tracing", "timing", "opening", "closing",
          "beginning", "ending", "reading", "writing", "listing", "blocking", "calling", "typing",
          "encoding", "decoding", "aliasing", "debugging", "wing", "sing", "spring", "sibling", "siblings",
          "finding", "findings", "handling", "shading", "rendering", "tracing", "swizzling"}
PASSIVE = re.compile(r"\b(is|are|was|were|be|been|being)\s+(not\s+)?([a-z]+ed|given|shown|written|taken|done|made|found|kept|seen|chosen|thrown|caught|read|put|set|lost|sent|built|held|run)\b", re.I)

def quiz_positions(n):
    return " ".join("ABC"[int(hashlib.sha256(f"F{n}-q{q}".encode()).hexdigest(), 16) % 3] for q in (1, 2, 3))

def split_draft(text):
    head, sep, body = text.partition("\n---\n")
    if not sep:
        return None, None
    hdr = {}
    for line in head.splitlines():
        if not line.strip():
            continue
        k, _, v = line.partition(":")
        hdr.setdefault(k.strip(), []).append(v.strip())
    return hdr, body

def strip_leading_comments(src):
    lines = src.splitlines()
    while lines and (lines[0].lstrip().startswith("//") or not lines[0].strip()):
        lines.pop(0)
    return "\n".join(l.rstrip() for l in lines).strip()

def lint(path):
    errs, warns = [], []
    E, W = errs.append, warns.append
    text = open(path, encoding="utf-8").read()
    hdr, body = split_draft(text)
    if hdr is None:
        return ["no '---' line between the header and the body"], []
    m = re.match(r"F(\d+)\.md$", os.path.basename(path))
    n = int(m.group(1)) if m else None
    title = (hdr.get("title") or [""])[0]
    if n is not None and not title.startswith(f"[F{n}] "):
        E(f"title must start with '[F{n}] '")
    if len(title) > 110:
        E(f"title has {len(title)} characters (limit 110)")
    if title.endswith("."):
        E("title must not end with a period")
    labels = set(x.strip() for x in ",".join(hdr.get("labels", [])).split(",") if x.strip())
    if not labels or not labels <= LABELS or "lean-verify" not in labels:
        E(f"labels must be from {sorted(LABELS)} and include lean-verify; got {sorted(labels)}")
    typ = (hdr.get("type") or [""])[0]
    if typ not in TYPES:
        E(f"type must be one of {TYPES}")
    if len(body) > 60000:
        E(f"body has {len(body)} characters (limit 60000)")

    # --- fenced blocks ---
    fences = list(re.finditer(r"^```([A-Za-z0-9_+-]*)[ \t]*\n(.*?)^```[ \t]*$", body, re.S | re.M))
    if body.count("```") != 2 * len(fences):
        E("unbalanced ``` fences")
    prose = body
    for f in reversed(fences):
        prose = prose[:f.start()] + "\n\n" + prose[f.end():]
    mermaids = [f for f in fences if f.group(1) == "mermaid"]
    if not 1 <= len(mermaids) <= 3:
        E(f"need 1 to 3 mermaid diagrams, found {len(mermaids)}")
    for f in mermaids:
        src = f.group(2)
        first = src.strip().splitlines()[0].strip() if src.strip() else ""
        if not re.match(r"(flowchart (TD|LR|TB)|sequenceDiagram)$", first):
            E(f"mermaid: first line must be 'flowchart TD', 'flowchart LR' or 'sequenceDiagram', got {first!r}")
        for lab in re.findall(r'"([^"\n]*)"', src):
            bad = set(re.findall(r"[<>{}|#;`\\\[\]]", lab))
            if bad:
                E(f"mermaid: label {lab!r} has characters {sorted(bad)} that can break the diagram")
            if len(lab) > 70:
                W(f"mermaid: label {lab[:40]!r}... has {len(lab)} characters (keep labels short)")
        if first.startswith("flowchart"):
            for line in src.splitlines()[1:]:
                s = line.strip()
                if not s or s.startswith(("%%", "subgraph", "end", "classDef", "class ", "style ", "linkStyle", "direction")):
                    continue
                # every bracketed label must be quoted
                for br in re.findall(r"[\[\(\{]+([^\]\)\}\n]*)[\]\)\}]+", s):
                    if br and not (br.startswith('"') and br.endswith('"')):
                        E(f"mermaid: put the label in double quotes: {s!r}")
                        break
                if "--" in s and "|" in s:
                    E(f"mermaid: write edge labels as -- \"text\" -->, not |text|: {s!r}")
        else:
            for line in src.splitlines()[1:]:
                s = line.strip()
                if re.search(r"[;#]", s):
                    E(f"mermaid: no ';' or '#' in a sequence diagram line: {s!r}")
        if len(src.splitlines()) > 40:
            W("mermaid: diagram has more than 40 lines; a smaller diagram is easier to read")

    # --- reproduction code must equal the saved files ---
    repro_names = hdr.get("repro", [])
    if not repro_names:
        E("header needs at least one 'repro:' line (path under formal/repro/)")
    files = {}
    for r in repro_names:
        p = os.path.join(REPRO, r)
        if os.path.isdir(p):
            for root, _, fs in os.walk(p):
                for fn in fs:
                    files[fn] = os.path.join(root, fn)
        elif os.path.isfile(p):
            files[os.path.basename(p)] = p
        else:
            E(f"repro path not found: formal/repro/{r}")
    code_blocks = [f for f in fences if f.group(1) in ("slang", "hlsl", "glsl", "c", "cpp", "wgsl", "metal")]
    n_checked = 0
    for f in fences:
        if f.group(1) != "slang":
            continue
        before = body[:f.start()].rstrip().splitlines()[-1] if body[:f.start()].strip() else ""
        mm = re.match(r"(File|Extract of file) `([^`]+)`", before)
        if not mm:
            E("every ```slang block needs a line 'File `name`:' or 'Extract of file `name`:' directly before it")
            continue
        kind, name = mm.group(1), os.path.basename(mm.group(2))
        cands = [p for fn, p in files.items() if fn == name or fn.endswith("-" + name) or fn == name.replace(".slang", "") + ".slang"]
        if not cands:
            E(f"```slang block names `{name}`, which is not among the repro files {sorted(files)[:8]}")
            continue
        saved = strip_leading_comments(open(cands[0], encoding="utf-8").read())
        shown = "\n".join(l.rstrip() for l in f.group(2).splitlines()).strip()
        n_checked += 1
        if kind == "File":
            if strip_leading_comments(shown) != saved:
                E(f"code shown for `{name}` is not equal to formal/repro file {os.path.relpath(cands[0], REPRO)} (leading // comment lines are ignored)")
        else:
            pos = 0
            saved_lines = saved.splitlines()
            for line in shown.splitlines():
                if line.strip() in ("// ...", "...", ""):
                    continue
                try:
                    pos = saved_lines.index(line, pos) + 1
                except ValueError:
                    E(f"extract of `{name}`: line not in the saved file (in order): {line.strip()[:60]!r}")
                    break
    if n_checked == 0:
        E("no ```slang block with the reproduction source")

    # --- structure ---
    heads = re.findall(r"^## (.+?)\s*$", prose, re.M)
    want = [s if isinstance(s, str) else s[0] for s in SECTIONS]
    norm = []
    for h in heads:
        for s in SECTIONS:
            if (isinstance(s, tuple) and h in s) or h == s:
                norm.append(s if isinstance(s, str) else s[0])
                break
        else:
            E(f"unexpected section heading '## {h}'")
    if norm != want:
        E(f"sections must be, in order: {want}; found {heads}")
    if not re.search(r"^\*\*Finding \d+\.\*\*", body.lstrip()):
        E("body must start with '**Finding <n>.**' and the type line")
    if not re.search(r"\| *Build *\|", body):
        E("Evidence needs a table with a 'Build' column")
    try:
        import json
        builds = json.load(open(os.path.join(os.path.dirname(HERE), "issues", "builds.json")))
    except OSError:
        builds = []
    for b in builds:
        if b["label"] not in body:
            E(f"Evidence must have a row for the build: {b['label']}")
    last = [l for l in body.strip().splitlines() if l.strip()][-1]
    if not last.startswith("AI assistance:"):
        E("last line must start with 'AI assistance:'")

    # --- quiz ---
    qm = re.search(r"<details><summary>Quiz: three questions</summary>\n\n(.*?)\n\n</details>\s*\n+AI assistance:", body, re.S)
    if not qm:
        E("quiz block missing or malformed: '<details><summary>Quiz: three questions</summary>', blank line, questions, blank line, '</details>', then the AI assistance line")
    else:
        quiz = qm.group(1)
        answers = re.findall(r"<details><summary>Answer</summary>\n\n[ \t]*\*\*([ABC])\.\*\*", quiz)
        if len(answers) != 3:
            E(f"quiz needs 3 answers of the form '<details><summary>Answer</summary>', blank line, '**B.** reason'; found {len(answers)}")
        elif n is not None and " ".join(answers) != quiz_positions(n):
            E(f"quiz answers are {' '.join(answers)}; they must be {quiz_positions(n)} (from --quiz-positions {n})")
        for q in (1, 2, 3):
            if not re.search(rf"^{q}\. ", quiz, re.M):
                E(f"quiz question {q} must start a line with '{q}. '")
        if len(re.findall(r"^\s+- [ABC]\. ", quiz, re.M)) != 9:
            E("each quiz question needs three options written as indented list items '- A. ', '- B. ', '- C. '")

    # --- private text and unwanted links (whole body, code included) ---
    for pat in FORBIDDEN:
        mm = re.search(pat, body)
        if mm:
            E(f"private or local text: {body[max(0, mm.start()-30):mm.end()+20]!r}")
    no_code = re.sub(r"`[^`\n]*`", " CODE ", prose)
    for mm in re.finditer(r"(?<![\w/])#\d+\b", no_code):
        E(f"bare issue number {mm.group(0)!r} outside backticks: GitHub links it to an issue of this repository")
    for mm in re.finditer(r"[\w.-]+/[\w.-]+#\d+", no_code):
        E(f"{mm.group(0)!r} outside backticks: GitHub would add a cross-reference on that issue")
    for mm in re.finditer(r"https?://\S+", no_code):
        if re.search(r"github\.com/[^/]+/[^/]+/(issues|pull|discussions)/\d+", mm.group(0)):
            E(f"link to an issue or pull request ({mm.group(0)[:60]}): write it in backticks as owner/repo#N")
        else:
            W(f"link in the text: {mm.group(0)[:70]}")
    for mm in re.finditer(r"(?<![\w`])@[A-Za-z][\w-]*", no_code):
        E(f"{mm.group(0)!r} outside backticks: GitHub would notify that account")
    if re.search(r"[–—]", body):
        E("long dash in the text: use a comma, a colon or a new sentence")

    # --- STE writing rules on the prose ---
    t = no_code
    t = re.sub(r"<[^>\n]+>", " ", t)
    t = re.sub(r"^#+ .*$", "", t, flags=re.M)
    t = re.sub(r"^\|[-: |]+\|\s*$", "", t, flags=re.M)
    units = []
    for line in t.splitlines():
        line = line.strip()
        if not line:
            continue
        if line.startswith("|"):
            units += [c.strip() for c in line.strip("|").split("|")]
        else:
            units.append(re.sub(r"^(\d+\.|[-*]|[ABC]\.)\s+", "", line))
    sentences = []
    for u in units:
        u = re.sub(r"\*\*|__", "", u)
        u = re.sub(r"^(- )?[ABC]\. ", "", u)
        for s in re.split(r"(?<=[.?!])\s+|(?<=:)\s+(?=[A-Z])", u):
            s = s.strip()
            if s:
                sentences.append(s)
    for s in sentences:
        words = re.findall(r"[A-Za-z0-9_'-]+", s)
        if len(words) > 25:
            E(f"sentence has {len(words)} words (STE limit 25): {s[:90]!r}")
        elif len(words) > 20:
            W(f"sentence has {len(words)} words (20 is the limit for an instruction): {s[:70]!r}")
        if ";" in s:
            E(f"semicolon in a sentence (write two sentences): {s[:70]!r}")
        if re.search(r"\b\w+n't\b|\b(it|that|there|what|here)'s\b|\b\w+'(re|ll|ve|d)\b", s, re.I):
            E(f"contraction: {s[:70]!r}")
        for w in words:
            lw = w.lower().strip("'")
            if lw == "issue" and re.search(r"(upstream|github|public|open|closed|this|the|an|that) issues?\b|issues? `", s, re.I):
                continue
            if lw in UNAPPROVED:
                (W if lw in SOFT else E)(f"STE: '{w}' is not approved, use: {UNAPPROVED[lw]}  [{s[:60]!r}]")
            if lw.endswith("ing") and len(lw) > 4 and lw not in ING_OK and w != "CODE":
                W(f"STE: -ing form '{w}' (permitted only in a technical name): {s[:60]!r}")
        pm = PASSIVE.search(s)
        if pm:
            W(f"STE: passive voice '{pm.group(0)}' (use the active voice where the doer is known): {s[:60]!r}")
    paras = [p for p in re.split(r"\n\s*\n", t) if p.strip() and not p.strip().startswith("|")]
    for p in paras:
        k = len(re.findall(r"[.?!](\s|$)", p))
        if k > 6 and not re.match(r"\s*(\d+\.|[-*]) ", p):
            E(f"paragraph has {k} sentences (STE limit 6): {p.strip()[:60]!r}")
    return errs, warns

def main(argv):
    if len(argv) >= 2 and argv[0] == "--quiz-positions":
        print(quiz_positions(int(argv[1].lstrip("F"))))
        return 0
    if len(argv) >= 2 and argv[0] == "--body":
        _, body = split_draft(open(argv[1], encoding="utf-8").read())
        sys.stdout.write(body)
        return 0
    bad = 0
    for p in argv:
        errs, warns = lint(p)
        for e in errs:
            print(f"{p}: ERROR: {e}")
        for w in warns:
            print(f"{p}: WARN: {w}")
        print(f"{p}: {len(errs)} error(s), {len(warns)} warning(s)")
        bad += bool(errs)
    return 1 if bad else 0

if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
