#!/usr/bin/env bash
# Every Flatpak preinstall list (system_files/usr/share/flatpak/preinstall.d/*.preinstall) parses like the others: only comments, blank lines, one
# `[Flatpak Preinstall <application id>]` header per app with a valid reverse-DNS id, each followed by `Branch=stable`; no application id appears twice across the lists
# (ujust flatpak-preinstall reads the headers with a pattern, flatpak itself the key file). Needs: bash, python3. Run: tests/image/preinstall-lists.sh
set -uo pipefail
here=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
python3 -I - "$here/system_files/usr/share/flatpak/preinstall.d" <<'PY'
import re, sys
from pathlib import Path
seen, bad = {}, []
for f in sorted(Path(sys.argv[1]).glob("*.preinstall")):
    lines = [l.rstrip("\n") for l in f.read_text().splitlines()]
    i = 0
    while i < len(lines):
        l = lines[i]
        if not l.strip() or l.startswith("#"):
            i += 1
            continue
        m = re.fullmatch(r"\[Flatpak Preinstall ([A-Za-z0-9_]+(\.[A-Za-z0-9_-]+){2,})\]", l)
        if not m:
            bad.append(f"{f.name}:{i+1}: not a header: {l!r}")
            i += 1
            continue
        if m.group(1) in seen:
            bad.append(f"{f.name}: {m.group(1)} is also in {seen[m.group(1)]}")
        seen[m.group(1)] = f.name
        if i + 1 >= len(lines) or lines[i + 1] != "Branch=stable":
            bad.append(f"{f.name}:{i+1}: {m.group(1)} lacks Branch=stable")
        i += 2
for b in bad:
    print("FAIL", b)
if bad or not seen:
    sys.exit(1)
print(f"ok   {len(seen)} applications in {len(list(Path(sys.argv[1]).glob('*.preinstall')))} lists parse, no duplicates")
PY
