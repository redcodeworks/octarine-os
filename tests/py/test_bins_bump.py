"""`just bins-bump`: the manual pin bump of the octarine-os-bins image, run for real
against the fake skopeo and cosign of tests/py/fakes (a fake registry in REG). It reads
`testing`, requires the signature, finds the <date>-<sha> tag and writes the pin; any
read or verification error leaves the Containerfile untouched and exits non-zero.
"""

import hashlib
import os
import shutil
import subprocess

import pytest

from conftest import FAKES, ROOT

IMAGE = "ghcr.io/redcodeworks/octarine-os-bins"
OLD = "ARG BINS_TAG=20200101-aaaaaaa\nARG BINS_DIGEST=sha256:" + "0" * 64 + "\n"


@pytest.fixture
def work(tmp_path):
    tags = tmp_path / "reg" / IMAGE.replace("/", "_") / "tags"
    tags.mkdir(parents=True)
    (tags / "testing").write_bytes(b'{"m":1}')
    (tags / "20261220-90c7dab").write_bytes(b'{"m":1}')
    (tags / "20261101-1111111").write_bytes(b'{"m":0}')
    (tmp_path / "Containerfile").write_text(OLD)
    (tmp_path / "cosign.pub").write_text("key")
    return tmp_path


def bump(work, **env):
    # the Justfile reads the image variables from the environment (dotenv-load of config/image.env, which is relative to the working directory)
    dotenv = dict(
        line.split("=", 1)
        for line in (ROOT / "config/image.env").read_text().splitlines()
        if "=" in line and not line.startswith("#")
    )
    e = {
        **{k: v.strip().strip('"') for k, v in dotenv.items()},
        "DEFAULT_TAG": "latest",
        **os.environ,
        "PATH": f"{FAKES}:{os.environ['PATH']}",
        "REG": str(work / "reg"),
        "RETRY_DELAY": "0",
        **env,
    }
    return subprocess.run(
        [
            "just",
            "--justfile",
            str(ROOT / "Justfile"),
            "--working-directory",
            str(work),
            "bins-bump",
        ],
        capture_output=True,
        text=True,
        env=e,
    )


@pytest.mark.skipif(
    shutil.which("just") is None or shutil.which("jq") is None,
    reason="needs just and jq",
)
def test_a_signed_testing_digest_is_written_with_its_date_sha_tag(work):
    run = bump(work)
    assert run.returncode == 0, run.stderr
    digest = hashlib.sha256(b'{"m":1}').hexdigest()
    assert (
        work / "Containerfile"
    ).read_text() == f"ARG BINS_TAG=20261220-90c7dab\nARG BINS_DIGEST=sha256:{digest}\n"


@pytest.mark.skipif(
    shutil.which("just") is None or shutil.which("jq") is None,
    reason="needs just and jq",
)
@pytest.mark.parametrize(
    "env, remove",
    [
        ({"COSIGN_MODE": "badsig"}, None),  # the signature does not verify
        ({"COSIGN_MODE": "down"}, None),  # cosign cannot be asked
        ({"REG_READ_ERROR": f"{IMAGE}:testing"}, None),  # the registry cannot be read
        ({}, "testing"),  # no testing image
        ({}, "20261220-90c7dab"),  # no human tag names the digest
    ],
)
def test_any_read_or_verification_error_stops_and_changes_nothing(work, env, remove):
    if remove:
        (work / "reg" / IMAGE.replace("/", "_") / "tags" / remove).unlink()
    run = bump(work, **env)
    assert run.returncode != 0
    assert (work / "Containerfile").read_text() == OLD
