#!/usr/bin/env python3
"""The input hash that decides whether the image has to be built (one place, tested by
tests/py/test_plan.py).

  inputs_hash.py vanilla [<rev>]     print the hash of <rev> (default HEAD)

Imported by the plan scripts: is_pipeline_only, vanilla_inputs(rev) and
nearest_image_for_inputs. (Until 2026-12-20 there were two more kinds, dx and gx, for the
variant images; the kind is still called "vanilla" because every published image carries
its hash in the label `io.github.redcodeworks.octarine-os.vanilla-inputs`, which the
promotion and the reuse step compare.)

  vanilla_inputs  hash of every committed file that is neither pipeline-only
                  (is_pipeline_only) nor docs-only (docs_only.py)

It hashes the sorted `git ls-tree -r` entries (mode, blob id, path) that pass the filter,
so it is stable and does not depend on commit ids, dates or the order of anything. A
change that touches only docs, tests or pipeline files leaves it equal.
"""

import hashlib
import os
import subprocess
import sys
from pathlib import Path

here = Path(__file__).resolve().parent
sys.path[:0] = [str(here.parent / "00-lib"), str(here)]
import ci  # noqa: E402
import docs_only  # noqa: E402
import registry  # noqa: E402


def is_pipeline_only(path: str) -> bool:
    """The pipeline-only paths: files that run in CI but are not read by any image
    build, so changing one rebuilds nothing: the publication of `latest` and the
    rollback, the failure issue, the bump automation, the daily
    prune, the required-branch and test workflows, the audit and secret-scan config, the
    git hooks. (build.yml and the scripts it calls still count: they contain the build.) The prebuilt binaries
    are no special case any more (2026-11-16): the digest pin of octarine-os-bins in the
    Containerfile is an ordinary image input, so a bump rebuilds the image on testing.
    """
    # the scripts and workflows of the pipeline itself
    if path in (
        ".github/scripts/30-publish/publish_latest.py",
        ".github/scripts/40-report/ci_issue.py",
        ".github/scripts/70-check/sanity.py",
        ".github/scripts/50-bump/prune_daily.py",
    ):
        return True

    # the prebuilt binaries have their own workflow, scripts and image (octarine-os-bins): the OS image
    # copies a PINNED digest of it, so a change here cannot change the OS image until the pin moves
    if (
        path.startswith(("bins/", ".github/scripts/80-bins/"))
        or path == ".github/workflows/bins.yml"
    ):
        return True

    # every bump script, however many there are
    if path.startswith(".github/scripts/50-bump/bump_") and path.endswith(".py"):
        return True
    # workflows that publish, roll back, bump, prune or guard branches
    if path in (
        ".github/workflows/publish-latest.yml",
        ".github/workflows/rollback-latest.yml",
        ".github/workflows/bump-pins.yml",
        ".github/workflows/prune-daily.yml",
        ".github/workflows/require-testing-branch.yml",
        ".github/workflows/test.yml",
    ):
        return True

    return path in (
        ".github/zizmor.yml",
        ".github/dependabot.yml",
        ".gitleaks.toml",
    ) or path.startswith("githooks/")


def kinds_of(path: str) -> set[str]:
    """The kinds whose hash a file belongs to (none for a pipeline-only or docs-only
    file).
    """
    # pipeline-only files rebuild nothing
    if is_pipeline_only(path):
        return set()
    return set() if docs_only.is_docs(path) else {"vanilla"}


def _inputs(kind: str, rev: str = "HEAD") -> str:
    """The hash of one kind (only vanilla) at <rev>; SystemExit(1) for an unknown
    revision.
    """
    # an unknown revision is the caller's mistake: fail clearly instead of hashing
    # nothing
    if (
        subprocess.run(
            ["git", "rev-parse", "--verify", "--quiet", f"{rev}^{{tree}}"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        ).returncode
        != 0
    ):
        ci.log.error(f"inputs-hash: unknown revision '{rev}'")
        raise SystemExit(1)
    tree = subprocess.run(
        ["git", "ls-tree", "-r", "--full-tree", rev],
        stdout=subprocess.PIPE,
        text=True,
        check=True,
    ).stdout
    # one (mode/type/object, path) pair per tracked file at the revision
    entries = (entry.partition("\t") for entry in tree.splitlines())
    # keep the files that belong to this kind, as bytes so sorting matches LC_ALL=C
    lines = [
        f"{meta}\t{path}\n".encode()
        for meta, _, path in entries
        if kind in kinds_of(path)
    ]
    return hashlib.sha256(
        b"".join(sorted(lines))
    ).hexdigest()  # sorted bytes, like LC_ALL=C sort


def vanilla_inputs(rev="HEAD"):
    """The hash of the default-image inputs at a revision (default HEAD).

    Returns a sha256 hex string; exits 1 through _inputs for an unknown revision.
    """
    return _inputs("vanilla", rev)


class NoImage(Exception):
    """No tested image covers the commit (walk ended, a default-image change lies
    between, no tag): the message says why.
    """


class Unreadable(Exception):
    """The registry could not be read while looking: never to be taken for "no image"."""


def lookup(tag: str) -> str:
    """The digest of `testing-<sha>` of the image named by $IMAGE. Raises
    registry.Absent or registry.ReadError.
    """
    return registry.digest(os.environ["IMAGE"], tag)


def nearest_image_for_inputs(tip: str, lookup_fn=None) -> tuple[str, str]:
    """Walk the first-parent history back from <tip> (itself included) and find the
    nearest commit that has a published image `testing-<short sha>` (lookup_fn(tag)
    returns the digest, raises registry.Absent or registry.ReadError; default:
    `lookup`). The walk stops, without a match, at the first commit whose vanilla_inputs
    differ from <tip>'s (a default-image change lies between). Returns (tag, digest);
    raises NoImage (with the reason) or Unreadable.
    """
    lookup_fn = lookup_fn or lookup
    maximum = int(os.environ.get("MAX_WALK") or 50)
    want = vanilla_inputs(tip)

    # walk the first-parent history from the tip, nearest commit first
    for n, c in enumerate(ci.git("rev-list", "--first-parent", tip).split()):
        # give up after MAX_WALK commits instead of walking the whole history
        if n > maximum:
            raise NoImage(f"no image within {maximum} commits")
        # a change to the default-image inputs means older images were built from other
        # content
        if vanilla_inputs(c) != want:
            raise NoImage(
                f"a default-image change lies between {tip} and the nearest commit with an image"
            )
        # git abbreviates by length: try the default and the 7-character form of the tag
        for sha in (
            ci.git("rev-parse", "--short", c),
            ci.git("rev-parse", "--short=7", c),
        ):
            # ask the registry for the image of this commit
            try:
                digest = lookup_fn(f"testing-{sha}")
            except registry.Absent:
                # the lookup contract: 3 = the tag does not exist (keep walking)
                continue
            except registry.ReadError as e:
                # anything else = the registry could not be read: that is an ERROR,
                # never "no image"
                raise Unreadable(
                    f"could not read the registry while looking for testing-{sha} ({e}): not treating that as a missing image"
                )
            # a digest means the tag exists and points at an image
            if digest:
                return f"testing-{sha}", digest
    raise NoImage("no testing image found")


def main(argv=None):
    """Print the input hash of one kind.

    Receives the kind (vanilla) and an optional revision (default HEAD);
    writes the sha256 as the result. Returns 0; an unknown revision exits 1.
    """
    ap = ci.arg_parser(__doc__)
    ap.add_argument("kind", choices=["vanilla"])
    ap.add_argument("rev", nargs="?", default="HEAD")
    args = ap.parse_args(argv)
    ci.result(_inputs(args.kind, args.rev))
    return 0


# run as a script, not when imported by a test
if __name__ == "__main__":
    sys.exit(main())
