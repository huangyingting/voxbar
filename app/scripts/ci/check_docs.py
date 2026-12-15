"""CI: every relative link in the repository's Markdown points at a file
that exists, and every #anchor at a heading in it.

Usage (from the repository root): python3 -I app/scripts/ci/check_docs.py
"""
import os
import re
import subprocess
import sys

files = subprocess.run(["git", "ls-files", "*.md"], capture_output=True, text=True,
                       check=True).stdout.split()
files = [f for f in files if "/third_party/" not in f]


def slug(heading):
    """GitHub's anchor for a heading."""
    s = re.sub(r"\]\([^)]*\)", "", heading)  # [text](url) keeps its text
    s = s.strip().lower()
    s = re.sub(r"[^\w\- ]", "", s)
    return s.replace(" ", "-")


def anchors(path):
    found = set()
    in_code = False
    for line in open(path, encoding="utf-8"):
        if line.startswith("```"):
            in_code = not in_code
        elif not in_code and line.startswith("#"):
            found.add(slug(line.lstrip("#")))
    return found


bad = []
for f in files:
    text = open(f, encoding="utf-8").read()
    text = re.sub(r"```.*?```", "", text, flags=re.S)
    for m in re.finditer(r"\]\(([^)\s]+)\)", text):
        target = m.group(1)
        if target.startswith(("http://", "https://", "mailto:")):
            continue
        path, _, anchor = target.partition("#")
        dest = os.path.normpath(os.path.join(os.path.dirname(f), path)) if path else f
        if not os.path.exists(dest):
            bad.append(f"{f}: {target} (no such file)")
        elif anchor and dest.endswith(".md") and anchor not in anchors(dest):
            bad.append(f"{f}: {target} (no such heading)")

for b in bad:
    print(b)
if bad:
    sys.exit(f"{len(bad)} broken link(s)")
print(f"Links in {len(files)} Markdown files are fine.")
