#!/usr/bin/env python3
"""Decide whether a push to testing needs a bins build. Usage: bins_skip.py <registry-image>   (run in a git checkout; env GITHUB_OUTPUT)

NO build when the registry already knows these inputs (bins_inputs.INPUTS) AND they gave
the image `testing` is now: the tag bins_inputs.inputs_tag() (the push step makes it)
names the same digest as `testing`, and that image verifies with cosign.pub. Prints and
exports skip=true|false. No testing image, no tag for these inputs, a tag that names
another digest (testing moved on, or the push or signing of these inputs did not finish)
or an image that does not verify all mean skip=false: build. Only a READ ERROR (the
registry or cosign could not be asked) fails the script (exit 1): a build must not be
skipped or forced on a guess.
"""

import sys
from pathlib import Path

here = Path(__file__).resolve().parent
sys.path[:0] = [str(here.parent / "00-lib"), str(here)]
import bins_inputs  # noqa: E402
import ci  # noqa: E402
import registry  # noqa: E402


def decide(image):
    """Return (skip, reason) for the inputs of HEAD."""
    tag = bins_inputs.inputs_tag()
    try:
        tested = registry.digest(image, "testing")
    except registry.Absent:
        return False, "no testing image yet"
    try:
        built = registry.digest(image, tag)
    except registry.Absent:
        return False, f"no build of these inputs yet ({tag} does not exist)"
    if built != tested:
        return (
            False,
            f"testing is not the build of these inputs ({tag} is {built}, testing is {tested})",
        )
    try:
        registry.cosign_check(["--key", "cosign.pub", f"{image}@{tested}"])
    except registry.NotVerified:
        return False, "testing does not verify with cosign.pub"
    return True, f"testing is the signed build of these inputs ({tag})"


def main(argv=None):
    """Emit skip=true|false; return 1 only for a read error."""
    ap = ci.arg_parser(__doc__)
    ap.add_argument("image", help="registry image without a tag (registry/owner/name)")
    args = ap.parse_args(argv)
    try:
        skip, reason = decide(args.image)
    except registry.ReadError as e:
        ci.log.error(f"{e}: not deciding on a guess")
        return 1
    ci.emit("skip", str(skip).lower(), f" ({reason})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
