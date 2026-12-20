#!/usr/bin/env python3
"""Push the built bins image under ONE tag and print its manifest digest, which the signature belongs to. Usage: bins_push.py <local-image> <registry-image> <tag>

registry.push writes the digest of the manifest it pushed (retried); the registry must
then show that digest for the tag (registry.settled polls, because a read right after a
write may still answer with the previous manifest). Then the tag
bins_inputs.inputs_tag() is pointed at the same digest registry-side: it records which
inputs gave which digest (what bins_skip asks), also when an earlier build already
produced the digest. `testing` is never pushed from here: it is a registry-side copy
(move_tags.py) made after the digest was signed. Prints `digests=<digest>` and appends
it to $GITHUB_OUTPUT. Tools: podman, skopeo.
"""

import sys
from pathlib import Path

here = Path(__file__).resolve().parent
sys.path[:0] = [str(here.parent / "00-lib"), str(here)]
import bins_inputs  # noqa: E402
import ci  # noqa: E402
import registry  # noqa: E402


def main(argv=None):
    """Push, read back, tag the inputs; return 1 when the registry fails."""
    ap = ci.arg_parser(__doc__)
    ap.add_argument("local_image", help="the locally built image")
    ap.add_argument(
        "registry_image", help="registry image without a tag (registry/owner/name)"
    )
    ap.add_argument("tag", help="the one tag to push")
    args = ap.parse_args(argv)
    try:
        digest = registry.push(args.local_image, f"{args.registry_image}:{args.tag}")
        registry.settled(args.registry_image, args.tag, digest)
        inputs = bins_inputs.inputs_tag()
        registry.copy(
            f"{args.registry_image}@{digest}", f"{args.registry_image}:{inputs}"
        )
        registry.settled(args.registry_image, inputs, digest)
    except (ci.NetworkError, registry.ReadError) as e:
        ci.log.error(str(e))
        return 1
    ci.log.info(f"pushed {args.tag} and {inputs} -> {digest}")
    ci.emit("digests", digest)
    return 0


if __name__ == "__main__":
    sys.exit(main())
