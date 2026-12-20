"""The scripts that move tags, pin the base, verify refs, file issues and open bump pull
requests, run as real subprocesses against the fake registry, fake
cosign/podman/sbverify and the fake GitHub API.
"""

import json
import os
import subprocess
import sys

import pytest

from conftest import FAKES, fixture, git, make_repo, pull, script, script_path

D = "sha256:" + "a" * 64


# ---- retry.py
def test_retry_gives_the_last_exit_status_after_the_tries(fakes, tmp_path):
    """Retry gives the last exit status after the tries."""
    p = script(
        "retry.py",
        "-n",
        "3",
        "-d",
        "0",
        "--",
        sys.executable,
        "-c",
        "import sys; sys.exit(7)",
    )
    assert p.returncode == 7 and "failed (exit 7)" in p.stderr


def test_retry_runs_until_a_try_succeeds(fakes, tmp_path):
    """Retry runs until a try succeeds."""
    marker = tmp_path / "n"
    code = f"import pathlib, sys; f = pathlib.Path({str(marker)!r}); n = int(f.read_text() or 0) + 1 if f.exists() else 1; f.write_text(str(n)); sys.exit(0 if n >= 3 else 1)"
    p = script("retry.py", "-d", "0", sys.executable, "-c", code)
    assert p.returncode == 0 and marker.read_text() == "3"


# ---- registry_read, registry_digest, cosign_check: the exit contract the workflow
# steps read
@pytest.mark.parametrize(
    "mode, code", [("ok", 0), ("absent", 3), ("down", 4), ("empty", 4)]
)
def test_registry_read_exit_contract(fakes, mode, code):
    """Registry read exit contract."""
    open(fakes["STATE"] + "/t", "w").write('{"manifest":1}')
    assert (
        script(
            "registry_read.py", "raw", "ghcr.io/o/i:t", extra={"MODE": mode}
        ).returncode
        == code
    )


@pytest.mark.parametrize(
    "mode, code", [("ok", 0), ("nosig", 5), ("badsig", 5), ("down", 4)]
)
def test_cosign_check_exit_contract(fakes, mode, code):
    """Cosign check exit contract."""
    assert (
        script(
            "cosign_check.py",
            "--key",
            "k",
            "ghcr.io/o/i@sha256:x",
            extra={"COSIGN_MODE": mode},
        ).returncode
        == code
    )


def test_registry_digest_prints_the_digest_of_the_tag(reg):
    """Registry digest prints the digest of the tag."""
    d = reg.put("ghcr.io/o/i", "t", "manifest")
    p = script("registry_digest.py", "ghcr.io/o/i", "t")
    assert p.returncode == 0 and p.stdout.strip() == d
    assert script("registry_digest.py", "ghcr.io/o/i", "missing").returncode == 3


# ---- move_tags
def test_move_tags_ends_every_tag_on_the_signed_digest(reg):
    """Move tags ends every tag on the signed digest."""
    image = "ghcr.io/o/i"
    d = reg.put(image, "testing-20261116", "signed")
    reg.put(image, "testing", "old")
    p = script("move_tags.py", image, d, "testing", "testing-x")
    assert p.returncode == 0 and reg.tag(image, "testing") == d == reg.tag(
        image, "testing-x"
    )


def test_move_tags_fails_and_leaves_the_tag_when_the_copy_fails(reg):
    """Move tags fails and leaves the tag when the copy fails."""
    old = reg.put("ghcr.io/o/i", "testing", "old")
    p = script(
        "move_tags.py", "ghcr.io/o/i", D, "testing"
    )  # D is no manifest of the registry: the copy fails
    assert p.returncode == 1 and reg.tag("ghcr.io/o/i", "testing") == old


def test_move_tags_without_tags_does_nothing_and_a_bad_digest_is_refused(reg):
    """Move tags without tags does nothing and a bad digest is refused."""
    assert script("move_tags.py", "ghcr.io/o/i", D).returncode == 0
    assert script("move_tags.py", "ghcr.io/o/i", "nope", "testing").returncode == 1


# ---- base_pin
BASE = "ghcr.io/ublue-os/silverblue-main"


@pytest.fixture
def pin(reg, tmp_path):
    """A fake registry with a base image, a key file and a runner for base_pin.py.

    Returns the runner; the runner clears the output files, runs the script and
    returns the process.
    """
    reg.put(BASE, "45", '{"schemaVersion":2,"layers":[]}')
    (tmp_path / "key.pub").write_text("key\n")

    def run(**extra):
        """Run base_pin.py with the test environment plus the given variables."""
        # start every run with empty output files
        for name in ("env", "sum"):
            (tmp_path / name).write_text("")
        return script(
            "base_pin.py",
            extra={
                "BASE_IMAGE": BASE,
                "FEDORA_VERSION": "45",
                "KEY": str(tmp_path / "key.pub"),
                "GITHUB_ENV": str(tmp_path / "env"),
                "GITHUB_STEP_SUMMARY": str(tmp_path / "sum"),
                **extra,
            },
        )

    run.reg, run.tmp = reg, tmp_path
    return run


def test_a_signed_base_is_pinned_once_and_exported(pin):
    """A signed base is pinned once and exported."""
    p = pin()
    digest = pin.reg.tag(BASE, "45")
    assert (
        p.returncode == 0
        and f"BASE_PIN={digest}" in p.stdout
        and (pin.tmp / "env").read_text().strip() == f"BASE_PIN={digest}"
        and "resolved ONCE" in (pin.tmp / "sum").read_text()
    )


@pytest.mark.parametrize(
    "mode, message",
    [
        ("badsig", "is not signed by"),
        ("nosig", "no signature is visible"),
        ("down", "could not be checked"),
    ],
)
def test_an_unverified_base_fails_the_build_and_exports_nothing(pin, mode, message):
    """An unverified base fails the build and exports nothing."""
    p = pin(COSIGN_MODE=mode)
    assert (
        p.returncode == 1
        and message in p.stderr
        and (pin.tmp / "env").read_text() == ""
    )


def test_an_unreadable_registry_is_a_read_error_not_a_missing_tag(pin):
    """An unreadable registry is a read error not a missing tag."""
    p = pin(REG_READ_ERROR=BASE)
    assert (
        p.returncode == 1
        and "registry read error" in p.stderr
        and "cannot resolve" not in p.stderr
    )


# ---- upstream_pin (the Homebrew files image and the octarine-bins image float)
BREW_IMAGE = "ghcr.io/ublue-os/brew"
BINS_IMAGE = "ghcr.io/redcodeworks/octarine-bins"


@pytest.fixture
def upin(reg, tmp_path):
    """A fake registry with a brew image and an octarine-bins image at `latest`, and a
    runner for upstream_pin.py. Returns the runner (extra environment variables as
    keyword arguments; image, var and key default to the brew image).
    """
    reg.put(BREW_IMAGE, "latest", '{"schemaVersion":2,"layers":["brew"]}')
    reg.put(BINS_IMAGE, "latest", '{"schemaVersion":2,"layers":["bins"]}')
    (tmp_path / "key.pub").write_text("key\n")

    def run(image=BREW_IMAGE, var="BREW_PIN", **extra):
        """Run upstream_pin.py for an image with the test environment plus the given variables."""
        # start every run with empty output files
        for name in ("env", "out", "sum"):
            (tmp_path / name).write_text("")
        return script(
            "upstream_pin.py",
            "--image",
            image,
            "--tag",
            "latest",
            "--key",
            str(tmp_path / "key.pub"),
            "--var",
            var,
            extra={
                "GITHUB_ENV": str(tmp_path / "env"),
                "GITHUB_OUTPUT": str(tmp_path / "out"),
                "GITHUB_STEP_SUMMARY": str(tmp_path / "sum"),
                **extra,
            },
        )

    run.reg, run.tmp = reg, tmp_path
    return run


@pytest.mark.parametrize(
    "image, var", [(BREW_IMAGE, "BREW_PIN"), (BINS_IMAGE, "BINS_PIN")]
)
def test_a_signed_floating_image_is_pinned_once_exported_and_logged(upin, image, var):
    """A signed floating image is pinned once, exported to the environment and the step output."""
    p = upin(image=image, var=var)
    digest = upin.reg.tag(image, "latest")
    assert p.returncode == 0 and f"{var}={digest}" in p.stdout
    assert (upin.tmp / "env").read_text().strip() == f"{var}={digest}"
    assert (upin.tmp / "out").read_text().strip() == f"{var.lower()}={digest}"
    assert "resolved ONCE" in (upin.tmp / "sum").read_text()


@pytest.mark.parametrize(
    "mode, message",
    [
        ("badsig", "is not signed by"),
        ("nosig", "no signature is visible"),
        ("down", "could not be checked"),
    ],
)
def test_an_unverified_floating_image_fails_closed_and_exports_nothing(
    upin, mode, message
):
    """An image whose signature does not verify exports nothing and fails."""
    p = upin(COSIGN_MODE=mode)
    assert (
        p.returncode == 1
        and message in p.stderr
        and (upin.tmp / "env").read_text() == ""
        and (upin.tmp / "out").read_text() == ""
    )


def test_an_unreadable_or_missing_floating_tag_fails_closed(upin):
    """A registry read error and a missing tag both stop the build, with different advice."""
    p = upin(REG_READ_ERROR=BINS_IMAGE, image=BINS_IMAGE, var="BINS_PIN")
    assert p.returncode == 1 and "registry read error" in p.stderr
    p = upin(image="ghcr.io/ublue-os/nothing", var="X_PIN")
    assert p.returncode == 1 and "cannot resolve" in p.stderr
    assert (upin.tmp / "env").read_text() == ""


def test_a_manifest_list_is_verified_through_its_amd64_child(upin):
    """A manifest list without a signature of its own is accepted when its linux/amd64
    child is signed, and refused when neither is.
    """
    child = "sha256:" + "e" * 64
    lst = json.dumps(
        {
            "manifests": [
                {
                    "digest": "sha256:" + "f" * 64,
                    "platform": {"os": "linux", "architecture": "arm64"},
                },
                {"digest": child, "platform": {"os": "linux", "architecture": "amd64"}},
            ]
        }
    )
    digest = upin.reg.put(BREW_IMAGE, "latest", lst)
    p = upin(COSIGN_BAD_REF=digest)
    assert p.returncode == 0 and f"BREW_PIN={digest}" in p.stdout
    assert "linux/amd64 manifest" in (upin.tmp / "sum").read_text()
    p = upin(COSIGN_MODE="badsig")
    assert p.returncode == 1 and "is not signed by" in p.stderr


# ---- chunkah_ref
@pytest.fixture
def chunkah(tmp_path, fakes):
    """A chunkah pin file with a digest, in a temporary directory; returns its path."""
    env = tmp_path / "chunkah.env"
    env.write_text(
        f"CHUNKAH_IMAGE=quay.io/coreos/chunkah\nCHUNKAH_TAG=latest\nCHUNKAH_DIGEST={D}\n"
    )
    return env


def test_chunkah_ref_verifies_keyless_and_prints_the_pinned_reference(chunkah, fakes):
    """Chunkah ref verifies keyless and prints the pinned reference."""
    p = script("chunkah_ref.py", str(chunkah))
    assert p.returncode == 0 and p.stdout.strip() == f"quay.io/coreos/chunkah@{D}"
    log = open(fakes["LOG"]).read()
    assert (
        "--certificate-oidc-issuer https://token.actions.githubusercontent.com" in log
        and "podman pull" in log
    )


def test_chunkah_ref_refuses_an_unverified_image_without_pulling_it(chunkah, fakes):
    """Chunkah ref refuses an unverified image without pulling it."""
    p = script("chunkah_ref.py", str(chunkah), extra={"COSIGN_MODE": "badsig"})
    assert (
        p.returncode == 1
        and "not trusted" in p.stderr
        and "podman" not in open(fakes["LOG"]).read()
    )


def test_chunkah_ref_refuses_a_floating_pin_before_cosign_runs(tmp_path, fakes):
    """Chunkah ref refuses a floating pin before cosign runs."""
    bad = tmp_path / "bad.env"
    bad.write_text("CHUNKAH_IMAGE=quay.io/coreos/chunkah\nCHUNKAH_DIGEST=latest\n")
    p = script("chunkah_ref.py", str(bad))
    assert p.returncode == 1 and not os.path.exists(fakes["LOG"])


def test_chunkah_ref_fails_on_a_missing_file(tmp_path, fakes):
    """Chunkah ref fails on a missing file."""
    assert script("chunkah_ref.py", str(tmp_path / "missing.env")).returncode == 1


# ---- ci_issue (fake GitHub API)
ENV = {
    "SHA": "0123456789abcdef0123456789abcdef01234567",
    "RUN_URL": "https://example/run/9",
    "NOW": "2026-11-14",
    "NEEDS_JSON": '{"plan":{"result":"success"},"build":{"result":"failure"},"sign":{"result":"skipped"}}',
}


def test_the_first_failure_opens_one_issue_with_the_label_and_the_failed_job(
    github, fakes
):
    """The first failure opens one issue with the label and the failed job."""
    p = script("ci_issue.py", "fail", extra=ENV)
    assert (
        p.returncode == 0
        and len(github.opened) == 1
        and github.labels == ["ci-failure-dx"]
        and not github.comments
    )
    issue = github.opened[0]
    assert (
        issue["labels"] == ["ci-failure-dx"]
        and issue["title"] == "dx/latest not published: latest 0123456"
        and "Failed job(s): build" in issue["body"]
        and "https://example/run/9" in issue["body"]
    )


def test_a_failure_with_an_open_issue_comments_and_opens_no_second_one(github, fakes):
    """A failure with an open issue comments and opens no second one."""
    github.issues = [fixture("issue", number=41)]
    p = script("ci_issue.py", "fail", extra=ENV)
    assert (
        p.returncode == 0
        and not github.opened
        and github.comments[0][0].endswith("/issues/41/comments")
        and "Failed again (2026-11-14): https://example/run/9" in github.comments[0][1]
    )


def test_the_failure_text_links_the_job_and_quotes_the_cause_and_warning_count():
    """The issue text links the failed job, quotes the first error and counts warnings;
    it is empty when the run could not be read or nothing failed.
    """
    import importlib.util

    spec = importlib.util.spec_from_file_location(
        "ci_issue", script_path("ci_issue.py")
    )
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    info = {
        "job": "Build and push image",
        "step": "Smoke test image",
        "url": "https://x/job/2",
        "error": "boom",
        "warnings": 7,
    }
    text = mod.cause_text(info)
    assert "[Build and push image](https://x/job/2)" in text
    assert "step: Smoke test image" in text and "boom" in text
    assert "Warnings in this run: 7" in text
    assert mod.cause_text(None) == "" and mod.cause_text({**info, "job": ""}) == ""


def test_a_recovery_comments_and_closes_the_issue(github, fakes):
    """A recovery comments and closes the issue."""
    github.issues = [fixture("issue", number=41)]
    assert script("ci_issue.py", "recover", extra=ENV).returncode == 0
    assert (
        "recovered: https://example/run/9" in github.comments[0][1]
        and github.updates[0][0].endswith("/issues/41")
        and github.updates[0][1] == {"state": "closed"}
    )


def test_a_recovery_without_an_open_issue_does_nothing(github, fakes):
    """A recovery without an open issue does nothing."""
    p = script("ci_issue.py", "recover", extra=ENV)
    assert (
        p.returncode == 0
        and not github.comments
        and not github.updates
        and "nothing to close" in p.stderr
    )


# ---- secureboot_check
@pytest.fixture
def secureboot(tmp_path, fakes):
    """A throwaway signing key and kernel file, with a runner for secureboot_check.py.

    Returns the runner; the url argument picks which downloaded file is the key.
    """
    key = tmp_path / "key.der"
    subprocess.run(
        [
            "openssl",
            "req",
            "-x509",
            "-newkey",
            "rsa:2048",
            "-nodes",
            "-subj",
            "/O=Test/CN=ublue kernel",
            "-days",
            "2",
            "-outform",
            "DER",
            "-out",
            str(key),
            "-keyout",
            str(tmp_path / "k"),
        ],
        check=True,
        capture_output=True,
    )
    (tmp_path / "junk.der").write_text("junk\n")
    (tmp_path / "vmlinuz").write_text("kernel\n")

    def run(url="key.der", **extra):
        """Run secureboot_check.py against the test kernel with the given key file and
        variables.
        """
        return script(
            "secureboot_check.py",
            "img:test",
            extra={
                "KERNEL_FILE": str(tmp_path / "vmlinuz"),
                "UBLUE_KEY_URL": f"file://{tmp_path / url}",
                **extra,
            },
        )

    run.log = fakes["LOG"]
    return run


def test_a_kernel_that_verifies_against_the_downloaded_key_passes(secureboot):
    """A kernel that verifies against the downloaded key passes."""
    p = secureboot()
    log = open(secureboot.log).read()
    assert (
        p.returncode == 0
        and "verifies against the Universal Blue" in p.stderr
        and "Fingerprint=" in p.stderr
        and "sbverify --list" in log
        and log.count("sbverify --cert") == 1
    )


def test_a_kernel_that_does_not_verify_fails_the_build_and_lists_the_signatures(
    secureboot,
):
    """A kernel that does not verify fails the build and lists the signatures."""
    p = secureboot(SB_FAIL="1")
    assert (
        p.returncode == 1
        and "Secureboot Signature Failed" in p.stderr
        and "kernel-signer" in p.stdout
    )


@pytest.mark.parametrize(
    "url, message",
    [("missing.der", "could not download"), ("junk.der", "not a DER certificate")],
)
def test_a_bad_key_download_fails_clearly_without_running_the_verification(
    secureboot, url, message
):
    """A bad key download fails clearly without running the verification."""
    p = secureboot(url)
    assert (
        p.returncode == 1
        and message in p.stderr
        and "sbverify --cert"
        not in (open(secureboot.log).read() if os.path.exists(secureboot.log) else "")
    )


# ---- prune_daily
def versions(n):
    """Build n fake package versions the way the packages API lists them (id, name,
    creation time and three tags each).
    """

    def dg(k):
        """Return the 64-digit hex digest string for the number k."""
        return format(k, "064x")

    out = []

    # one version per number, each with a daily tag and two alias tags
    for k in range(1, n + 1):
        d = f"202601{min(k, 28):02d}"
        out.append(
            {
                "id": 100 + k,
                "name": "sha256:" + dg(k),
                "created_at": f"2026-01-{min(k, 28):02d}T{k % 24:02d}:00:00Z",
                "metadata": {
                    "container": {
                        "tags": [f"daily-{d}", f"latest-{d}-abcdef{k % 10}", d]
                    }
                },
            }
        )
    return out


def prune(vs, **env):
    """Run prune_daily.py with the versions as JSON on stdin and the given environment;
    returns the process.

    Extra keyword arguments add or override environment variables.
    """
    return subprocess.run(
        [sys.executable, "-I", str(script_path("prune_daily.py"))],
        input=json.dumps(vs),
        capture_output=True,
        text=True,
        env={**os.environ, **env},
    )


def test_prune_keeps_the_newest_fourteen_daily_builds():
    """Prune keeps the newest fourteen daily builds."""
    p = prune(versions(20))
    assert (
        p.returncode == 0
        and p.stderr.count("DELETE image") == 6
        and "Dry run: 6 versions would be deleted." in p.stderr
    )


def test_prune_never_deletes_a_protected_digest_or_a_version_with_another_tag():
    """Prune never deletes a protected digest or a version with another tag."""
    vs = versions(20)
    vs[0]["metadata"]["container"]["tags"].append("latest")
    p = prune(vs, PROTECT=vs[1]["name"])
    assert p.stderr.count("DELETE image") == 4


def test_prune_refuses_more_deletions_than_the_limit():
    """Prune refuses more deletions than the limit."""
    p = prune(versions(60))
    assert p.returncode != 0 and "Refusing to delete" in p.stderr


def test_prune_plan_lists_only_octarine_os_and_protects_the_digest_behind_latest(
    reg, tmp_path
):
    """The prune plan names ONE package and protects the digest behind its latest."""
    d = reg.put("ghcr.io/o/octarine-os", "latest", "manifest")
    out = tmp_path / "out"
    p = script(
        "prune_plan.py", extra={"OWNER": "O", "GITHUB_OUTPUT": str(out)}
    )
    assert p.returncode == 0, p.stderr
    assert out.read_text().splitlines() == ['names=["octarine-os"]', f"protect={d}"]


def test_prune_plan_stops_when_latest_cannot_be_read(reg, tmp_path):
    """A missing or unreadable `latest` fails the plan: nothing is pruned blind."""
    out = tmp_path / "out"
    # no latest in the registry (the dx and gx images are gone the same way)
    p = script("prune_plan.py", extra={"OWNER": "o", "GITHUB_OUTPUT": str(out)})
    assert p.returncode == 1 and "cannot read ghcr.io/o/octarine-os:latest" in p.stderr
    assert not out.exists()
    # a registry that is down
    reg.put("ghcr.io/o/octarine-os", "latest", "manifest")
    p = script(
        "prune_plan.py",
        extra={
            "OWNER": "o",
            "GITHUB_OUTPUT": str(out),
            "REG_READ_ERROR": "ghcr.io/o/octarine-os:latest",
        },
    )
    assert p.returncode == 1 and not out.exists()


def test_prune_with_dry_run_off_deletes_through_the_api(github):
    """Prune with dry run off deletes through the api."""
    p = prune(
        versions(16),
        DRY_RUN="false",
        API_BASE="users/o/packages/container/i",
        GITHUB_API_URL=github.url,
        GITHUB_TOKEN="t",
    )
    # only two versions are old enough to delete: newest first
    assert p.returncode == 0 and [r for r in github.requests if r[0] == "DELETE"] == [
        ("DELETE", "/users/o/packages/container/i/versions/102"),
        ("DELETE", "/users/o/packages/container/i/versions/101"),
    ]


# ---- sanity.py: the suite matrix of test.yml against the directories of tests/
def test_sanity_names_a_test_directory_missing_from_the_suite_matrix(
    tmp_path, monkeypatch
):
    """A tests/<dir> with shell suites that the matrix lacks, a matrix entry without
    suites and a stray tests/*.sh are all reported; matching trees report nothing.
    """
    import importlib.util

    spec = importlib.util.spec_from_file_location(
        "sanity", script_path("sanity.py")
    )
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)

    wf = tmp_path / ".github" / "workflows"
    wf.mkdir(parents=True)
    (wf / "test.yml").write_text(
        "jobs:\n  suite:\n    strategy:\n      matrix:\n        group: [a, b]\n"
    )
    (tmp_path / "tests" / "a").mkdir(parents=True)
    (tmp_path / "tests" / "a" / "x.sh").write_text("")
    monkeypatch.chdir(tmp_path)

    # b is in the matrix without suites
    assert [m for m in mod.bad_test_groups() if "tests/b" in m]
    (tmp_path / "tests" / "b").mkdir()
    (tmp_path / "tests" / "b" / "y.sh").write_text("")
    assert mod.bad_test_groups() == []
    # a new directory the matrix does not name, and a stray file
    (tmp_path / "tests" / "c").mkdir()
    (tmp_path / "tests" / "c" / "z.sh").write_text("")
    (tmp_path / "tests" / "stray.sh").write_text("")
    found = mod.bad_test_groups()
    assert any("tests/c holds shell suites" in m for m in found)
    assert any("tests/stray.sh is outside a group" in m for m in found)
