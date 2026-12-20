#!/usr/bin/env python3
"""Resolve a FLOATING upstream image tag to a digest ONCE at the start of a run, verify its
cosign signature with the pinned public key and print the pin; the build then runs FROM that
digest, so one run uses one digest, and an image that is not signed by that key never gets
built on (fail closed). Used for the base image (through base_pin.py), the Homebrew files
image and the octarine-bins image.

Usage: upstream_pin.py --image IMAGE --tag TAG --key KEYFILE --var VAR [--what TEXT]
                       [--publisher TEXT] [--key-url URL]
       env: GITHUB_ENV / GITHUB_OUTPUT / GITHUB_STEP_SUMMARY when set

Prints and exports VAR=sha256:<manifest digest of the tag> (the sha256 of `skopeo inspect
--raw`, the way every pin here is made; GITHUB_ENV gets `VAR=<digest>`, GITHUB_OUTPUT gets
`<var lowercase>=<digest>`). Verification: the signature of IMAGE@<pin>; for a manifest LIST
whose own digest carries no signature, the linux/amd64 child it names (an index digest pins
its children, so a verified child is the one this build uses). Neither verifies: exit 1 with
an error that names a rotated key as one possible cause. Exit 1 too when the tag cannot be
resolved or read.
"""

import json
import re
import sys
from pathlib import Path

here = Path(__file__).resolve().parent
sys.path[:0] = [str(here.parent / "00-lib"), str(here)]
import ci  # noqa: E402
import registry  # noqa: E402


def amd64_child(manifest: bytes) -> str:
    """The digest of the linux/amd64 manifest a manifest list names, or ''."""
    # a body that is not JSON has no children
    try:
        children = json.loads(manifest).get("manifests") or []
    except ValueError:
        return ""
    # the first linux/amd64 entry of the manifest list, if there is one
    return next(
        (
            m.get("digest", "")
            for m in children
            if (m.get("platform") or {}).get("os") == "linux"
            and (m.get("platform") or {}).get("architecture") == "amd64"
        ),
        "",
    )


def verified_by(image: str, pin: str, manifest: bytes, key: str):
    """(what verified the pin or None, the verdicts of the failed checks, whether a
    check could not be completed): the digest itself first, then the linux/amd64 child
    of a manifest list.
    """
    errors, unfinished = [], False
    candidates = [(pin, f"the signature of {pin}")]
    child = amd64_child(manifest)

    # a plain image has no linux/amd64 child; only a well-formed digest is a candidate
    if re.fullmatch(r"sha256:[0-9a-f]{64}", child):
        candidates.append((child, f"the signature of its linux/amd64 manifest {child}"))
    # try the pin itself first, then its amd64 child
    for digest, what in candidates:
        # NotVerified is a verdict; ReadError means the check could not be completed
        try:
            registry.cosign_check(["--key", key, f"{image}@{digest}"])
            return what, errors, unfinished
        except registry.NotVerified as e:
            errors.append(str(e))
        except registry.ReadError as e:
            errors.append(str(e))
            unfinished = True
    return None, errors, unfinished


def resolve(
    image,
    tag,
    key,
    var,
    what="image",
    publisher="the publisher",
    key_url="",
    output=None,
):
    """Resolve image:tag to a digest and verify its signature.

    Receives the image, the tag, the cosign public key file, the variable name that
    carries the result (VAR), a name for messages, the publisher's name and the URL
    to compare the key with. Writes `VAR=<digest>` as the result, to GITHUB_ENV and
    GITHUB_OUTPUT (as `output`, default the lowercase variable name) and a line to the
    step summary. Returns 0, or 1 with an error that says whether the tag could not
    be read, the signature is not visible yet or the key does not match.
    """
    ref = f"{image}:{tag}"

    # a missing tag and an unreadable registry need different advice
    try:
        manifest = registry.read("raw", ref)
    except registry.ReadError:
        ci.log.error(
            f"cannot read {ref} (a registry read error after the retries, not a missing tag): re-run; nothing was built"
        )
        return 1
    except registry.Absent:
        ci.log.error(
            f"cannot resolve {ref} (does the tag exist? skopeo list-tags docker://{image})"
        )
        return 1
    pin = registry.sha256_of(manifest)
    verified, errors, unfinished = verified_by(image, pin, manifest, key)

    # no signature verified the pin: say why, from the most to the least transient cause
    if verified is None:
        joined = " ".join(errors)
        tail = ci.text(joined, 300)
        # a check that could not finish is a transient failure, not a verdict on the key
        if unfinished:
            ci.log.error(
                f"the signature of {ref} ({pin}) could not be checked after the retries (a read error, not a wrong key): re-run; nothing was built. {tail}"
            )
        elif re.search("no signatures found", joined, re.I) and not re.search(
            "no matching signatures", joined, re.I
        ):
            ci.log.error(
                f"no signature is visible for {ref} ({pin}) yet: {publisher} may still be publishing it (a re-run in a while usually passes); the build stops. {tail}"
            )
        else:
            compare = f" with {key_url}" if key_url else ""
            ci.log.error(
                f"{ref} ({pin}) is not signed by {key}: the build stops. Possible causes: {publisher} rotated its signing key (compare {key}{compare} "
                f"and replace it only after reading why), the image is unsigned, or it was replaced. {tail}"
            )
        return 1
    ci.result(f"{var}={pin}")
    ci.append_to("GITHUB_ENV", f"{var}={pin}")
    ci.append_to("GITHUB_OUTPUT", f"{output or var.lower()}={pin}")
    ci.append_to(
        "GITHUB_STEP_SUMMARY",
        f"{what}: `{ref}` resolved ONCE to `{pin}` and verified ({verified}) with `{key}`; the build is FROM that digest.",
    )
    return 0


def main(argv=None):
    """Resolve and verify one floating upstream image from the command line.

    Reads --image, --tag, --key, --var (required) and --what, --publisher, --key-url.
    Returns resolve()'s status.
    """
    ap = ci.arg_parser(__doc__)
    ap.add_argument("--image", required=True)
    ap.add_argument("--tag", required=True)
    ap.add_argument("--key", required=True)
    ap.add_argument("--var", required=True)
    ap.add_argument("--what", default="Upstream image")
    ap.add_argument("--publisher", default="the publisher")
    ap.add_argument("--key-url", default="")
    a = ap.parse_args(argv)
    return resolve(a.image, a.tag, a.key, a.var, a.what, a.publisher, a.key_url)


# run as a script, not when imported by a test
if __name__ == "__main__":
    sys.exit(main())
