"""The scripts that decide what the pipeline builds, promotes or reuses (inputs_hash,
plan_promote, plan_vanilla_reuse) in real git repositories against the fake
registry.
"""

import subprocess
from pathlib import Path

import pytest

from conftest import git, script

IMAGE = "ghcr.io/redcodeworks/octarine-os"
# the digests of the floating Homebrew files and octarine-bins images this run resolved, and the labels an image built on them carries
BREW, BINS = "sha256:" + "b" * 64, "sha256:" + "c" * 64
UPSTREAM = {"org.octarineos.upstream-brew": BREW, "org.octarineos.upstream-bins": BINS}


def commit(repo, message, **files):
    """Commit the files of the `files` dict (path: text)"""
    files = {**files.pop("files", {}), **files}

    # write each file, creating its directories
    for name, text in files.items():
        path = repo / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
    git(repo, "add", "-A")
    git(repo, "commit", "-qm", message)
    return git(repo, "rev-parse", "HEAD")


def hashes(repo, rev="HEAD"):
    """Return the 1-tuple (vanilla,) with the image input hash of a revision, as
    inputs_hash.py prints it.
    """
    return (script("inputs_hash.py", "vanilla", rev, cwd=repo).stdout.strip(),)


@pytest.fixture
def repo(tmp_path):
    """A repository on branch testing with one file in each input group (image, docs,
    tests and pipeline-only).
    """
    r = tmp_path / "repo"
    r.mkdir()
    git(r, "init", "-q", "-b", "testing", ".")
    commit(
        r,
        "base",
        files={
            "system_files/x": "a",
            "README.md": "a",
            "docs/n.md": "a",
            "tests/t.sh": "a",
            ".github/workflows/test.yml": "a",
        },
    )
    return r


@pytest.mark.parametrize(
    "change, moves",
    [
        ({"README.md": "b"}, ()),  # docs: no image input
        ({"docs/n.md": "b"}, ()),
        ({"tests/t.sh": "b"}, ()),  # tests are no input of any image
        ({".github/workflows/test.yml": "b"}, ()),  # pipeline-only
        ({".github/workflows/promote-to-main.yml": "b"}, ()),  # the promotion workflow
        ({".github/scripts/90-promote/promote_pr.py": "b"}, ()),  # and its script
        ({"system_files/x": "b"}, (0,)),  # the default image
    ],
)
def test_which_input_hashes_a_change_moves(repo, change, moves):
    """Which input hashes a change moves."""
    before = hashes(repo)
    commit(repo, "change", files=change)
    after = hashes(repo)
    # the indexes of the hashes that changed
    assert tuple(i for i in range(1) if before[i] != after[i]) == moves


def test_an_unknown_revision_fails(repo):
    """An unknown revision fails."""
    p = script("inputs_hash.py", "vanilla", "nope", cwd=repo)
    assert p.returncode == 1 and "unknown revision" in p.stderr


def outputs(p):
    """Parse the `key=value` lines of a script's stdout into a dict."""
    # only lines with an = carry a result
    return dict(line.split("=", 1) for line in p.stdout.splitlines() if "=" in line)


def short(repo, rev):
    """Return the 7-character short sha of a revision."""
    return git(repo, "rev-parse", "--short=7", rev)


@pytest.fixture
def merged(repo):
    """main = base; testing = base + code commit + docs-only tip; main merged testing (a
    merge commit whose second parent is the docs-only tip).
    """
    git(repo, "branch", "-m", "main")
    git(repo, "checkout", "-q", "-b", "testing")
    code = commit(repo, "code", files={"system_files/x": "b"})
    docs = commit(repo, "docs", files={"README.md": "b"})
    git(repo, "checkout", "-q", "main")
    git(repo, "merge", "-q", "--no-ff", "-m", "promote", "testing")
    return {
        "repo": repo,
        "code": code,
        "docs": docs,
        "after": git(repo, "rev-parse", "HEAD"),
    }


def promote(m, **extra):
    """Run plan_promote.py for the merge commit of the `merged` fixture.

    Extra keyword arguments add or override environment variables.
    """
    return script(
        "plan_promote.py",
        "push",
        "refs/heads/main",
        m["after"],
        cwd=m["repo"],
        extra={"PROMOTE_ENABLED": "true", "IMAGE": IMAGE, **extra},
    )


def test_a_docs_only_testing_tip_promotes_the_image_of_the_commit_behind_it(
    merged, reg
):
    """A docs only testing tip promotes the image of the commit behind it."""
    reg.put(IMAGE, f"testing-{short(merged['repo'], merged['code'])}", "tested")
    out = outputs(promote(merged))
    assert (
        out["promote"] == "true"
        and out["source_tag"] == f"testing-{short(merged['repo'], merged['code'])}"
        and out["source_digest"] == reg.tag(IMAGE, out["source_tag"])
    )


def test_no_tested_image_means_build(merged, reg):
    """No tested image means build."""
    assert outputs(promote(merged))["promote"] == "false"


def test_a_default_image_change_between_the_tip_and_the_image_means_build(merged, reg):
    """A default image change between the tip and the image means build."""
    reg.put(IMAGE, f"testing-{short(merged['repo'], merged['code'] + '~1')}", "older")
    assert outputs(promote(merged))["promote"] == "false"


def test_an_unreadable_registry_fails_the_plan_instead_of_rebuilding_untested_content(
    merged, reg
):
    """An unreadable registry fails the plan instead of rebuilding untested content."""
    p = promote(merged, REG_READ_ERROR=IMAGE)
    assert (
        p.returncode == 1
        and "cannot decide" in p.stderr
        and "promote=true" not in p.stdout
    )


@pytest.mark.parametrize("extra", [{"PROMOTE_ENABLED": "false"}])
def test_promotion_can_be_disabled(merged, reg, extra):
    """Promotion can be disabled."""
    reg.put(IMAGE, f"testing-{short(merged['repo'], merged['code'])}", "tested")
    assert outputs(promote(merged, **extra))["promote"] == "false"


def test_a_push_that_is_not_a_merge_does_not_promote(merged, reg):
    """A push that is not a merge does not promote."""
    p = script(
        "plan_promote.py",
        "push",
        "refs/heads/main",
        merged["code"],
        cwd=merged["repo"],
        extra={"PROMOTE_ENABLED": "true", "IMAGE": IMAGE},
    )
    assert outputs(p)["promote"] == "false"


def reuse(repo, after, **extra):
    """Run plan_vanilla_reuse.py for a commit on testing.

    Extra keyword arguments add or override environment variables.
    """
    return script(
        "plan_vanilla_reuse.py",
        "push",
        "refs/heads/testing",
        after,
        cwd=repo,
        extra={"IMAGE": IMAGE, "BREW_NOW": BREW, "BINS_NOW": BINS, **extra},
    )


def test_a_docs_only_change_reuses_the_default_image_of_the_commit_behind(repo, reg):
    """A docs only change reuses the default image of the commit behind."""
    code = commit(repo, "code", files={"system_files/x": "b"})
    reg.put(IMAGE, f"testing-{short(repo, code)}", "tested", labels=UPSTREAM)
    tip = commit(repo, "docs", files={"README.md": "b"})
    out = outputs(reuse(repo, tip))
    assert (
        out["reuse"] == "true" and out["source_tag"] == f"testing-{short(repo, code)}"
    )


@pytest.mark.parametrize(
    "labels, extra",
    [
        ({**UPSTREAM, "org.octarineos.upstream-brew": "sha256:" + "d" * 64}, {}),
        ({**UPSTREAM, "org.octarineos.upstream-bins": "sha256:" + "d" * 64}, {}),
        ({}, {}),  # an image from before the labels
        (UPSTREAM, {"BREW_NOW": "sha256:" + "d" * 64}),  # brew moved since
        (UPSTREAM, {"BINS_NOW": "sha256:" + "d" * 64}),  # bins moved since
        (UPSTREAM, {"BREW_NOW": ""}),  # this run resolved nothing: never reuse
    ],
)
def test_a_moved_or_unknown_upstream_digest_builds_instead_of_reusing(
    repo, reg, labels, extra
):
    """A floating image that moved (or an image without the labels) is no reason to
    keep an older image: nothing in the repository shows the change.
    """
    code = commit(repo, "code", files={"system_files/x": "b"})
    reg.put(IMAGE, f"testing-{short(repo, code)}", "tested", labels=labels)
    tip = commit(repo, "docs", files={"README.md": "b"})
    p = reuse(repo, tip, **extra)
    assert p.returncode == 0 and outputs(p)["reuse"] == "false"


def test_a_default_image_change_at_the_tip_builds(repo, reg):
    """A default image change at the tip builds."""
    code = commit(repo, "code", files={"system_files/x": "b"})
    reg.put(IMAGE, f"testing-{short(repo, code)}", "tested")
    tip = commit(repo, "more code", files={"system_files/x": "c"})
    assert outputs(reuse(repo, tip))["reuse"] == "false"


def test_an_unreadable_registry_builds_instead_of_reusing(repo, reg):
    """An unreadable registry builds instead of reusing."""
    tip = commit(repo, "docs", files={"README.md": "b"})
    p = reuse(repo, tip, REG_READ_ERROR=IMAGE)
    assert (
        p.returncode == 0
        and outputs(p)["reuse"] == "false"
        and "building instead" in p.stderr
    )


def test_only_a_push_to_testing_reuses(repo, reg):
    """Only a push to testing reuses."""
    p = script(
        "plan_vanilla_reuse.py",
        "push",
        "refs/heads/main",
        "HEAD",
        cwd=repo,
        extra={"IMAGE": IMAGE},
    )
    assert outputs(p)["reuse"] == "false"
