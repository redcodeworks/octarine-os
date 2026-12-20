#!/usr/bin/env python3
"""Resolve the FLOATING base image (${BASE_IMAGE}:${FEDORA_VERSION}, Universal Blue's
silverblue-main) to a digest ONCE at the start of a run, verify its cosign signature
with the pinned Universal Blue key and print the pin; the build then runs FROM that
digest, so one run uses one base, and a base that is not signed by that key never gets
built on (fail closed). A thin caller of upstream_pin.py, which holds the logic (the
Homebrew files image and the octarine-bins image use it too).

Usage: base_pin.py     env: BASE_IMAGE, FEDORA_VERSION, KEY (default
                       keys/ublue-os-main-cosign.pub), GITHUB_ENV / GITHUB_STEP_SUMMARY
                       / GITHUB_OUTPUT when set

Prints and exports BASE_PIN=sha256:<manifest digest of the tag>; exit 1 when the tag
cannot be resolved or no signature verifies (see upstream_pin.py).
"""

import os
import sys
from pathlib import Path

here = Path(__file__).resolve().parent
sys.path[:0] = [str(here.parent / "00-lib"), str(here)]
import ci  # noqa: E402
import upstream_pin  # noqa: E402


def main(argv=None):
    """Resolve the base image tag to a digest and verify its signature.

    Reads BASE_IMAGE, FEDORA_VERSION and optionally KEY. Returns 0, or 1 with an
    error from upstream_pin.resolve (the Fedora release must be a number).
    """
    ci.arg_parser(__doc__).parse_args(argv)
    image, ver = os.environ["BASE_IMAGE"], os.environ["FEDORA_VERSION"]
    key = os.environ.get("KEY") or "keys/ublue-os-main-cosign.pub"

    # the tag is the Fedora release number
    if not ver.isdigit():  # a Fedora release number
        ci.log.error(f"FEDORA_VERSION '{ver}' is not a number")
        return 1
    return upstream_pin.resolve(
        image,
        ver,
        key,
        "BASE_PIN",
        what="Base image",
        publisher="Universal Blue",
        key_url="https://github.com/ublue-os/main/blob/main/cosign.pub",
        output="pin",
    )


# run as a script, not when imported by a test
if __name__ == "__main__":
    sys.exit(main())
