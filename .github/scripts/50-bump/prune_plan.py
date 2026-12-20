#!/usr/bin/env python3
"""The plan of the weekly prune: which package to prune and which images must survive.

Prints the plan and, with GITHUB_OUTPUT set, writes `names=<json array>` and
`protect=<space separated sha256 digests>`. The only package is octarine-os (one image
since 2026-12-20); the digest behind its `latest` must never be deleted. A failed or
missing lookup of that digest fails the run (status 1): never prune without knowing what
is live.

Environment: OWNER (the repository owner, any case). Usage: prune_plan.py
"""

import json
import os
import re
import sys
from pathlib import Path

here = Path(__file__).resolve().parent
sys.path[:0] = [str(here.parent / "00-lib"), str(here)]
import ci  # noqa: E402
import registry  # noqa: E402

# The only list of packages to prune.
NAMES = ["octarine-os"]


def main(argv=None):
    """Resolve the digest behind `latest` of every package of the plan.

    Returns 0 after writing the `names` and `protect` outputs; returns 1, logging why,
    when the owner is missing or the `latest` of a package cannot be read.
    """
    ci.arg_parser(__doc__).parse_args(argv)
    owner = os.environ.get("OWNER", "").lower()
    # without an owner no image reference can be built
    if not owner:
        ci.log.error("OWNER is not set")
        return 1
    protect = []

    # the digest behind each image's own `latest` stays
    for name in NAMES:
        image = f"ghcr.io/{owner}/{name}"
        # any failed lookup stops the run
        try:
            digest = registry.digest(image, "latest")
        except (registry.Absent, registry.ReadError) as e:
            ci.log.error(f"cannot read {image}:latest: {e}")
            return 1
        # a digest that is not a sha256 must not go into a protect list
        if not re.fullmatch(r"sha256:[0-9a-f]{64}", digest):
            ci.log.error(f"{image}:latest gave no sha256 digest ('{digest}')")
            return 1
        protect.append(digest)
    ci.log.info(f"Protected: {' '.join(protect)}")
    ci.append_to("GITHUB_OUTPUT", f"names={json.dumps(NAMES, separators=(',', ':'))}")
    ci.append_to("GITHUB_OUTPUT", f"protect={' '.join(protect)}")
    return 0


# run as a script, not when imported by a test
if __name__ == "__main__":
    sys.exit(main())
