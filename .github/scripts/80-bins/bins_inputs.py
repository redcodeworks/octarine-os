#!/usr/bin/env python3
"""The inputs of the bins image and the registry tag that names them (one place, tested
by tests/py/test_bins.py). Usage: bins_inputs.py [<rev>]   (prints the tag)

The inputs are the files the image is built from: bins/ itself, the workflow that builds
it and the two scripts that check and push it. The tag is `inputs-` and 24 hex digits of
the sha256 of `git ls-tree -r <rev> -- <inputs>` (modes, blob ids and paths), so the same
files give the same tag in any commit. It is a tag, not a label: a label would be part
of the image digest, and the digest must change only when the content does. The push
step points the tag at the digest it pushed; bins_skip.py asks the registry which digest
these inputs gave. The Justfile is NOT an input (an unrelated recipe change would
otherwise rebuild the binaries): change `bins-build` and dispatch the workflow by hand.
"""

import hashlib
import subprocess
import sys
from pathlib import Path

sys.path[:0] = [str(Path(__file__).resolve().parents[1] / "00-lib")]
import ci  # noqa: E402

INPUTS = [
    "bins",
    ".github/workflows/bins.yml",
    ".github/scripts/80-bins/bins_layout.py",
    ".github/scripts/80-bins/bins_push.py",
]


def inputs_tag(commit: str = "HEAD") -> str:
    """The registry tag naming the inputs at <commit>."""
    out = subprocess.run(
        ["git", "ls-tree", "-r", commit, "--", *INPUTS],
        check=True,
        capture_output=True,
    ).stdout
    return "inputs-" + hashlib.sha256(out).hexdigest()[:24]


def main(argv=None):
    """Print the inputs tag of a revision (default HEAD)."""
    ap = ci.arg_parser(__doc__)
    ap.add_argument("rev", nargs="?", default="HEAD")
    ci.result(inputs_tag(ap.parse_args(argv).rev))
    return 0


if __name__ == "__main__":
    sys.exit(main())
