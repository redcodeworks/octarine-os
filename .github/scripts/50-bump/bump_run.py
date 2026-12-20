#!/usr/bin/env python3
"""The weekly bump check of ONE pin: decide (the decision scripts of its kind) and, when
something is newer, write the pin into the working tree and make ONE commit for it (its
message ends with the row of the pull request's table: pin | from | to | what changed
upstream | days the new value has existed). Usage: bump_run.py chunkah

bump_weekly.py runs every pin one after the other, each on its own branch cut from
testing, and opens one independent pull request per pin. Exits non-zero when the pin's
check FAILED (a registry that cannot be reached, a signature that does not verify, a bad
pin); the working tree is restored then. Prints one line per pin (also into the job
summary). Run from the repository root on a clean checkout, with GH_TOKEN set, a git
identity, and skopeo, cosign and just for the kinds that use them.

Kinds: the image digest pin of chunkah (bump_pin.py), the only one. The Homebrew files
image and the octarine-bins image have no pin since 2026-12-20: they float and each run
resolves and verifies them (10-plan/upstream_pin.py); the scx, extest, Ghostty and
builder pins live in the octarine-bins repository.
"""

import json
import os
import subprocess
import sys
import tempfile
import time
from pathlib import Path

here = Path(__file__).resolve().parent
sys.path[:0] = [str(here.parent / "00-lib"), str(here)]
import ci  # noqa: E402
import registry  # noqa: E402

HERE = Path(__file__).resolve().parent


class Fail(Exception):
    """The pin's check failed: `str(e)` is the status line."""


def say(line):
    """Log a line and add it to the job summary.

    Receives the line; it is logged and appended to the summary as a list item.
    """
    ci.log.info(line)
    ci.append_to("GITHUB_STEP_SUMMARY", f"- {line}")


def days(iso: str) -> str:
    """An ISO date -> whole days since then, or "unknown"."""
    # an unparsable date counts as unknown, not as an error
    try:
        return str((int(time.time()) - ci.epoch(iso)) // 86400)
    except ValueError, TypeError:
        return "unknown"


def image_age(ref: str) -> str:
    """Days since the linux/amd64 image of `ref` was created, or "unknown"."""
    # a missing or unreadable config only means the age is unknown
    try:
        return days(
            json.loads(registry.read("config", ref, linux_amd64=True)).get("created")
            or ""
        )
    except registry.Absent, registry.ReadError, ValueError, AttributeError:
        return days("")


class Pin:
    """One pin check: what is pinned now, what is proposed and how it ended."""

    def __init__(self, name):
        """Start a pin check with nothing to bump.

        Receives the pin name (chunkah); `current`, `proposed` and
        `status` fill the commit table row and the summary line.
        """
        self.name = name
        self.current = self.proposed = "-"
        self.status = "nothing to bump"
        self.files = []

    def fail(self, msg):
        """Record a failure and abort the pin.

        Receives the message; logs it, keeps it as the status line and raises
        Fail, which main turns into a restored tree and exit 1.
        """
        ci.log.error(f"{self.name}: {msg}")
        self.status = msg
        raise Fail(msg)

    def commit_pin(self, subject, upstream, age):
        """The pin was written; check that only its files changed, commit them."""
        changed = ci.git("diff", "--name-only").split()

        # the writer must have changed something
        if not changed:
            self.fail(f"the writer changed nothing for {self.proposed}")
        # only the files that belong to this pin may change
        for f in changed:
            # a stray change means the writer did more than it should
            if f not in self.files:
                self.fail(
                    f"the writer changed {f}, which is not one of the pin files ({' '.join(self.files)})"
                )
        ci.git(
            "commit",
            "-q",
            "-a",
            "-m",
            f"{subject}\n\n{self.name} | {self.current} | {self.proposed} | {upstream} | {age}",
        )
        self.status = f"moved {self.current} to {self.proposed}"

    def chunkah(self):
        """Check the chunkah pin: run bump_pin.py and commit the new digest it wrote.

        Raises Fail when the check failed; sets the status to "nothing to bump"
        when the pin equals latest.
        """
        self.files = ["config/chunkah.env"]
        ref = "quay.io/coreos/chunkah:latest"
        src = f"{ref}, keyless cosign signature verified"

        # bump_pin.py reports through a GITHUB_OUTPUT file of its own
        with tempfile.TemporaryDirectory() as d:
            go = Path(d) / "out"
            go.touch()
            rc = subprocess.run(
                [sys.executable, "-I", str(HERE / "bump_pin.py"), self.name],
                env={**os.environ, "GITHUB_OUTPUT": str(go)},
            ).returncode
            lines = go.read_text().splitlines()

        def read_out(key):
            """Return the last value written for a key in the captured output, or "".

            Receives the key name.
            """
            # the same key may be written more than once; the last write wins
            vals = [ln.split("=", 1)[1] for ln in lines if ln.startswith(f"{key}=")]
            return vals[-1] if vals else ""

        result, old, new, tag = (
            read_out("result"),
            read_out("previous"),
            read_out("digest"),
            read_out("tag"),
        )
        self.current = old[:19]

        # exit 0 (current) and 10 (changed) are the only successful results
        if rc not in (0, 10):
            self.fail(f"the check failed ({result or f'exit {rc}'})")
        # an equal pin has nothing to commit
        if result == "equal":
            self.status = "nothing to bump: the pin equals latest"
        else:
            self.proposed = f"{tag} {new[:19]}"
            self.commit_pin(
                f"Bump the {self.name} pin to latest ({tag})", src, image_age(ref)
            )


def main(argv=None):
    """Run one pin check and report it in the step summary.

    Receives the pin name (chunkah). Returns 0 after a check (bumped
    or nothing to bump) and 1 after a failure, with the working tree restored.
    """
    ap = ci.arg_parser(__doc__)
    ap.add_argument("pin", help="chunkah")
    pin = Pin(ap.parse_args(argv).pin)

    # any failure restores the working tree and ends with a FAILED summary line
    try:
        # the check starts from a clean tree so that only the writer's change is
        # committed
        if subprocess.run(["git", "diff", "--quiet"]).returncode != 0:
            pin.fail("the working tree is not clean")
        kinds = {"chunkah": pin.chunkah}
        # only chunkah has a check
        if pin.name not in kinds:
            pin.fail(f"unknown pin '{pin.name}'")
        kinds[pin.name]()
    except Fail:
        ci.run(["git", "checkout", "-q", "--", "."], stderr=subprocess.DEVNULL)
        say(f"`{pin.name}`: FAILED, {pin.status}")
        return 1
    say(f"`{pin.name}`: {pin.status}")
    return 0


# run as a script, not when imported by a test
if __name__ == "__main__":
    sys.exit(main())
