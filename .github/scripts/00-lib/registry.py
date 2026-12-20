"""Every registry and signature call of the pipeline (skopeo, cosign, podman push), each
network call under `@ci.retry`, so "could not be read" is never taken for "is not
there".

Typed answers: `Absent` = skopeo said explicitly that the tag or repository does not
exist; `NotVerified` = cosign said explicitly the signature is missing or invalid. Both
are definitive, so they are NOT in a retry's `on` list and surface at once. `ReadError`
= anything else (network, TLS, 5xx, rate limit): retried, and re-raised after the last
try. `ci.NetworkError` is the same for the write calls (copy, push, sign). Callers
decide what each means: a missing candidate may mean "build instead", an unreadable
registry must never silently mean that.
"""

import hashlib
import json
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

import ci


class Absent(Exception):
    pass


class ReadError(Exception):
    pass


class NotVerified(Exception):
    pass


class MissingTool(Exception):
    """A program the call needs is not installed (not a registry problem: never retried)."""


ABSENT = re.compile(
    r"manifest unknown|name unknown|MANIFEST_UNKNOWN|NAME_UNKNOWN|not found|\b404\b|no such manifest",
    re.I,
)
# What cosign says when the signature itself is missing or wrong. A missing IMAGE or TAG
# ("image tag not found", MANIFEST_UNKNOWN) is NOT here: right after a write the
# registry may not show it yet (read-after-write lag seen on GHCR), so that is a read
# error, retried.
UNSIGNED = re.compile(
    r"no signatures found|no matching signatures|invalid signature|signature verification failed|none of the expected identities",
    re.I,
)


def inspect_once(mode, ref, linux_amd64=False):
    """ONE `skopeo inspect --raw|--config` of an image reference without docker://;
    returns the bytes. No retry (read() adds it).
    """
    flag = {"raw": "--raw", "config": "--config"}[mode]
    platform = (
        ["--override-os", "linux", "--override-arch", "amd64"] if linux_amd64 else []
    )
    proc = ci.run(
        ["skopeo", "inspect", *platform, flag, f"docker://{ref}"], capture=True
    )

    # a zero exit with output is the manifest or config
    if proc.returncode == 0 and proc.stdout:
        return proc.stdout
    err = ci.stderr_of(proc)

    # a missing manifest is a definite answer; anything else is a read error to retry
    if ABSENT.search(err):
        raise Absent(f"{ref} does not exist ({ci.text(err, 500)})")
    raise ReadError(
        f"could not read {ref} (a read error, NOT a missing image): {ci.text(err)}"
    )


@ci.retry(on=(ReadError,))
def read(mode, ref, linux_amd64=False):
    """`skopeo inspect` with the retries: raw manifest or image config bytes; raises
    Absent at once, ReadError after the last try.
    """
    return inspect_once(mode, ref, linux_amd64)


def digest(image, tag):
    """The manifest digest of image:tag: the sha256 of the raw manifest bytes, so it is
    the same for every tag that points at the same content.
    """
    return sha256_of(read("raw", f"{image}:{tag}"))


def settled(image, tag, want):
    """Read a tag back after a write until it shows the expected digest: the registry
    may answer right after a push or copy with the PREVIOUS manifest of the tag (seen on
    GHCR 2026-11-14), or fail the read for a moment. Reads READBACK_TRIES (6) times,
    READBACK_WAIT (5) seconds apart; raises ReadError naming what it saw (digest,
    absent, unreadable).
    """

    @ci.retry(
        attempts=ci.int_env("READBACK_TRIES", 6),
        delay=ci.int_env("READBACK_WAIT", 5),
        backoff=False,
        on=(ReadError,),
    )
    def read_back():
        """Read the tag once and fail unless it shows the expected digest.

        Raises ReadError naming what was seen (another digest, absent or
        unreadable), which the retry decorator turns into another poll.
        """
        # a tag that is absent or unreadable is reported as such, not as a digest
        try:
            got = sha256_of(inspect_once("raw", f"{image}:{tag}"))
        except Absent:
            got = "absent"
        except ReadError:
            got = "unreadable"

        # a stale or missing tag is a read error so that the poll tries again
        if got != want:
            raise ReadError(f"{image}:{tag} is {got}, expected {want}")

    read_back()


def require_cosign():
    """Raise MissingTool when `cosign` is not on PATH, so a missing tool reads as a
    missing tool and not as five registry retries.
    """
    if shutil.which("cosign") is None:
        raise MissingTool(
            "cosign is not installed on this runner (command not found), so nothing was "
            "verified: the job lacks its cosign setup step"
        )


@ci.retry(on=(ReadError,), attempts=5)
def _cosign_verify(args):
    """One `cosign verify <args>` under the retry of read errors (see cosign_check)."""
    proc = ci.run(["cosign", "verify", *args], capture=True)

    # exit 0 means the signature verified
    if proc.returncode == 0:
        return
    err = ci.stderr_of(proc)

    # text that says the signature is missing or wrong is a verdict, not a flaky read
    if UNSIGNED.search(err):
        raise NotVerified(f"not verified: {ci.text(err)}")
    raise ReadError(
        f"could not complete the verification (a read error, NOT a bad signature): {ci.text(err)}"
    )


def cosign_check(args):
    """`cosign verify <args>`: returns when verified, raises MissingTool at once when
    cosign is not installed, NotVerified at once (cosign said the signature is missing
    or wrong) or ReadError after the retries (it could not complete, or the image or tag
    is not visible yet: 5 tries, 5 to 20 s apart).
    """
    require_cosign()
    return _cosign_verify(args)


def write(cmd, quiet=False):
    """One network command that changes something; its stdout passes through (`quiet`:
    is discarded), a failure raises NetworkError. The decorated calls below are the only
    users.
    """
    proc = ci.run(
        cmd, stdout=subprocess.DEVNULL if quiet else None, stderr=subprocess.PIPE
    )

    # a failed command must not pass silently: raise with the stderr tail
    if proc.returncode != 0:
        raise ci.NetworkError(
            f"{' '.join(cmd[:2])} failed (exit {proc.returncode}): {ci.text(ci.stderr_of(proc), 200)}"
        )


@ci.retry(on=(ci.NetworkError,))
def copy(source, target):
    """Registry-side copy of a digest to a tag (same digest, same signature): `skopeo
    copy --all --preserve-digests`.
    """
    write(
        [
            "skopeo",
            "copy",
            "--all",
            "--preserve-digests",
            f"docker://{source}",
            f"docker://{target}",
        ]
    )


@ci.retry(on=(ci.NetworkError,))
def push(local_image, target):
    """`podman push` of a local image; returns the manifest digest podman reports (a
    push is idempotent for the same content).
    """
    # a temporary directory holds the digest file podman writes
    with tempfile.TemporaryDirectory() as tmp:
        digestfile = Path(tmp) / "digest"
        write(["podman", "push", f"--digestfile={digestfile}", local_image, target])
        value = digestfile.read_text().strip() if digestfile.exists() else ""

    # podman must have reported a well-formed digest
    if not re.fullmatch(r"sha256:[0-9a-f]{64}", value):
        raise ci.NetworkError(f"podman push gave no digest for {target} ('{value}')")
    return value


@ci.retry(on=(ci.NetworkError,))
def pull(reference):
    """`podman pull`, quietly (its output would end up in the stdout of a script that
    prints a reference).
    """
    write(["podman", "pull", reference], quiet=True)


@ci.retry(on=(ci.NetworkError,), attempts=5)
def sign(reference):
    """`cosign sign` of image@digest with the key in COSIGN_PRIVATE_KEY, in the old
    bundle format (https://github.com/containers/container-libs/issues/388).
    """
    write(
        [
            "cosign",
            "sign",
            "-y",
            "--new-bundle-format=false",
            "--use-signing-config=false",
            "--key",
            "env://COSIGN_PRIVATE_KEY",
            reference,
        ]
    )


@ci.retry(on=(ReadError, NotVerified), attempts=5)
def _cosign_verify_fresh(args):
    """One verification of a fresh write under the retry of read errors and of a
    missing signature (see cosign_check_fresh).
    """
    return _cosign_verify.__wrapped__(args)


def cosign_check_fresh(args):
    """`cosign verify` of something written seconds ago (a signature just made, a tag
    just copied): the registry may not show it yet, so "no signatures found" is retried
    too (5 tries, 5 to 20 s apart) before it counts as NotVerified. A wrong signature
    fails the same way, only later. A missing cosign raises MissingTool at once.
    """
    require_cosign()
    return _cosign_verify_fresh(args)


def labels(config: bytes) -> dict:
    """The labels of an image config JSON.

    Receives the raw config bytes; returns the Labels dict (empty when the image has
    none).
    """
    return (json.loads(config).get("config") or {}).get("Labels") or {}


def sha256_of(raw: bytes) -> str:
    """Return the `sha256:<hex>` digest of the given bytes (for a raw manifest, the
    digest the registry knows it by).
    """
    return "sha256:" + hashlib.sha256(raw).hexdigest()
