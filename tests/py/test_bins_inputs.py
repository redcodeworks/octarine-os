"""The inputs tag of the bins image: it names the files the image is built from and moves
only with them (the real script on a real repository).
"""

import pytest

from conftest import git, script


@pytest.fixture
def repo(tmp_path):
    r = tmp_path / "repo"
    r.mkdir()
    git(r, "init", "-q", "-b", "testing", ".")
    for name, text in {
        "bins/scx/upstream.env": "a",
        ".github/workflows/bins.yml": "a",
        ".github/scripts/80-bins/bins_layout.py": "a",
        ".github/scripts/80-bins/bins_push.py": "a",
        "Justfile": "a",
        "system_files/x": "a",
        "docs/n.md": "a",
    }.items():
        (r / name).parent.mkdir(parents=True, exist_ok=True)
        (r / name).write_text(text)
    git(r, "add", ".")
    git(r, "commit", "-q", "-m", "base")
    return r


def tag(repo):
    out = script("bins_inputs.py", cwd=repo).stdout.strip()
    assert out.startswith("inputs-") and len(out) == len("inputs-") + 24
    return out


@pytest.mark.parametrize(
    "path, moves",
    [
        ("bins/scx/upstream.env", True),
        ("bins/new-file", True),
        (".github/workflows/bins.yml", True),
        (".github/scripts/80-bins/bins_push.py", True),
        ("Justfile", False),  # an unrelated recipe change must not rebuild the binaries
        ("system_files/x", False),
        ("docs/n.md", False),
    ],
)
def test_the_inputs_tag_moves_only_with_the_bins_inputs(repo, path, moves):
    before = tag(repo)
    (repo / path).parent.mkdir(parents=True, exist_ok=True)
    (repo / path).write_text("changed")
    git(repo, "add", ".")
    git(repo, "commit", "-q", "-m", "change")
    assert (tag(repo) != before) is moves
