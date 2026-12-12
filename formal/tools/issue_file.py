#!/usr/bin/env python3
"""File or update the GitHub issue of a finding from its draft (formal/issues/F<n>.md).

Usage:  python3 -I formal/tools/issue_file.py [--repo OWNER/NAME] [--update] formal/issues/F123.md ...

The draft must pass issue_lint.py without errors. The issue number is kept in
formal/issues/filed.json, so that a second call does not make a second issue; with
--update the title, body and labels of the existing issue are replaced.
"""
import hashlib, json, os, subprocess, sys, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import issue_lint

FILED = os.path.join(os.path.dirname(HERE), "issues", "filed.json")

def gh(*args):
    p = subprocess.run(["gh", *args], capture_output=True, text=True)
    if p.returncode != 0:
        raise SystemExit(f"gh {' '.join(args[:3])} failed: {p.stderr.strip()[:400]}")
    return p.stdout.strip()

def main(argv):
    repo, update, paths = "szihs/slang", False, []
    it = iter(argv)
    for a in it:
        if a == "--repo":
            repo = next(it)
        elif a == "--update":
            update = True
        else:
            paths.append(a)
    filed = json.load(open(FILED)) if os.path.exists(FILED) else {}
    for path in paths:
        key = os.path.basename(path)[:-3]
        errs, _ = issue_lint.lint(path)
        if errs:
            print(f"{key}: not filed, {len(errs)} lint error(s): {errs[0]}")
            continue
        hdr, body = issue_lint.split_draft(open(path, encoding="utf-8").read())
        title = hdr["title"][0]
        labels = ",".join(x.strip() for x in ",".join(hdr["labels"]).split(",") if x.strip())
        sha = hashlib.sha256((title + "\n" + body).encode()).hexdigest()[:16]
        with tempfile.NamedTemporaryFile("w", suffix=".md", delete=False, encoding="utf-8") as f:
            f.write(body)
            tmp = f.name
        try:
            if key in filed and filed[key].get("repo") == repo:
                if not update:
                    print(f"{key}: already filed as #{filed[key]['number']} (use --update to replace its text)")
                    continue
                if filed[key].get("sha") == sha:
                    print(f"{key}: #{filed[key]['number']} is up to date")
                    continue
                gh("issue", "edit", str(filed[key]["number"]), "--repo", repo, "--title", title, "--body-file", tmp, "--add-label", labels)
                filed[key].update(sha=sha, title=title, updated=time.strftime("%Y-%m-%d %H:%M"))
                print(f"{key}: updated #{filed[key]['number']}")
            else:
                url = gh("issue", "create", "--repo", repo, "--title", title, "--body-file", tmp, "--label", labels)
                num = int(url.rstrip("/").split("/")[-1])
                filed[key] = {"repo": repo, "number": num, "url": url, "title": title, "sha": sha,
                              "filed": time.strftime("%Y-%m-%d %H:%M")}
                print(f"{key}: filed as #{num} {url}")
        finally:
            os.unlink(tmp)
            with open(FILED, "w") as f:
                json.dump(filed, f, indent=1, sort_keys=True)
        time.sleep(4)   # stay far below GitHub's limit for new content

if __name__ == "__main__":
    main(sys.argv[1:])
