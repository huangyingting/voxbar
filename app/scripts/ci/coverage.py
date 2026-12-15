"""CI: reports line coverage in the job summary and fails if it drops
below the floor (raise the floor when coverage goes up for good).

Usage: python3 -I coverage.py lcov <lcov.info> <floor %> <title>
       python3 -I coverage.py go <go tool cover -func output> <floor %> <title>
"""
import os
import sys

kind, path, floor, title = sys.argv[1], sys.argv[2], float(sys.argv[3]), sys.argv[4]
rows = []
if kind == "lcov":
    files, current = {}, None
    for line in open(path, encoding="utf-8"):
        if line.startswith("SF:"):
            current = line[3:].strip()
            files[current] = [0, 0]
        elif line.startswith("LF:"):
            files[current][0] = int(line[3:])
        elif line.startswith("LH:"):
            files[current][1] = int(line[3:])
    found = sum(v[0] for v in files.values())
    hit = sum(v[1] for v in files.values())
    total = 100.0 * hit / max(found, 1)
    groups = {}
    for f, (lf, lh) in files.items():
        g = "/".join(f.split("/")[:2])  # lib/services, lib/ui, …
        a = groups.setdefault(g, [0, 0])
        a[0] += lf
        a[1] += lh
    rows = [(g, 100.0 * lh / max(lf, 1)) for g, (lf, lh) in sorted(groups.items())]
else:
    total = None
    for line in open(path, encoding="utf-8"):
        parts = line.split()
        if line.startswith("total:"):
            total = float(parts[-1].rstrip("%"))
    if total is None:
        sys.exit("no total line in " + path)

report = [f"### {title}: {total:.1f}% of lines (floor {floor:.0f}%)", ""]
if rows:
    report += ["| Folder | Lines covered |", "| --- | ---: |"]
    report += [f"| `{g}` | {p:.1f}% |" for g, p in rows]
print("\n".join(report))
summary = os.environ.get("GITHUB_STEP_SUMMARY")
if summary:
    with open(summary, "a", encoding="utf-8") as out:
        out.write("\n".join(report) + "\n\n")
if total < floor:
    sys.exit(f"{title}: coverage {total:.1f}% is below the floor of {floor:.0f}%")
