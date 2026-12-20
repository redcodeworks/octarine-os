"""promote_pr.py (the Promote to main workflow): nothing to promote, create, amend, refuse
two open PRs or a long title, the guard check run, an API error. The script runs as a real
subprocess against the fake GitHub API.
"""

import pytest

from conftest import pull, script

TIP = "c" * 40
RUNS = f"/repos/o/r/commits/{TIP}/check-runs"
CHECK = lambda name, conclusion="success", status="completed", id=1: {  # noqa: E731
    "id": id,
    "name": name,
    "status": status,
    "conclusion": conclusion,
    "html_url": f"https://example.test/run/{id}",
}


def commit(sha, message):
    """One commit of a compare answer."""
    return {"sha": sha, "commit": {"message": message}}


@pytest.fixture
def state(github):
    """A fake repo: testing is 2 commits ahead of main, the tip has green checks.

    Returns the fake API; tests adjust `routes` and `prs`.
    """
    github.routes["/repos/o/r/branches/testing"] = {"commit": {"sha": TIP}}
    github.routes[f"/repos/o/r/compare/main...{TIP}"] = {
        "ahead_by": 2,
        "commits": [
            commit("a" * 40, "Fix the thing (#12)\n\nlong text"),
            commit("b" * 40, "Add another thing"),
        ],
    }
    github.routes[RUNS] = {
        "check_runs": [
            CHECK("Build and push image", id=1),
            CHECK(
                "Sign and verify images", status="in_progress", conclusion=None, id=2
            ),
        ]
    }
    # the head commit of the pull request the fake answers with
    sha = pull(1, "testing", "main")["head"]["sha"]
    github.routes[f"/repos/o/r/commits/{sha}/check-runs"] = {"check_runs": []}
    github.head_sha = sha
    return github


def promote(**extra):
    """Run the script with the fake API's environment (set by the `github` fixture)."""
    return script("promote_pr.py", extra=extra)


def writes(api):
    """The requests that changed something."""
    return [r for r in api.requests if r[0] != "GET"]


def test_nothing_to_promote_changes_nothing(state):
    """No commit ahead and no open PR: says so, exit 0, no write."""
    state.routes[f"/repos/o/r/compare/main...{TIP}"] = {"ahead_by": 0, "commits": []}
    p = promote()
    assert p.returncode == 0
    assert p.stdout.splitlines()[-1].startswith("NOTHING")
    assert not writes(state)


def test_creates_the_pr_and_posts_the_guard_check(state):
    """No open PR: one is created from testing into main, with the commit list and the
    check table, and require-testing-branch is posted on its head commit.
    """
    p = promote()
    assert p.returncode == 0, p.stderr
    assert p.stdout.splitlines()[-1] == "CREATED #100 https://example.test/pull/100"
    assert state.created == [
        (
            "testing",
            "Promote testing to main: 2 changes, tip ccccccc: Fix the thing (#12); Add another thing",
        )
    ]
    [check] = state.check_runs
    assert check["name"] == "require-testing-branch"
    assert check["conclusion"] == "success" and check["head_sha"] == state.head_sha
    assert "Promote to main workflow" in check["output"]["title"]


def test_the_body_lists_commits_and_check_states(state):
    """The body carries sha, subject, PR number, the tip, and green/pending/missing."""
    state.prs.append(pull(7, "testing", "main"))
    state.routes[RUNS] = {"check_runs": [CHECK("Build and push image")]}
    p = promote(TITLE="Mine")
    assert p.returncode == 0, p.stderr
    [(number, body)] = state.amended
    assert number == 7 and body["title"] == "Mine"
    text = body["body"]
    assert "- `aaaaaaa` Fix the thing (#12) (PR #12)" in text
    assert "- `bbbbbbb` Add another thing" in text
    assert f"`{TIP}`" in text
    assert "| Build and push image | [green]" in text
    assert "| Sign and verify images | missing |" in text
    assert text.rstrip().endswith("Opened by the Promote to main workflow")


def test_amends_the_single_open_pr(state):
    """One open PR: amended, never a second one created."""
    state.prs.append(pull(7, "testing", "main"))
    p = promote()
    assert p.returncode == 0
    assert p.stdout.splitlines()[-1].startswith("AMENDED #7 ")
    assert not state.created and len(state.amended) == 1


def test_one_commit_title_is_its_subject(state):
    """One commit: the title is its subject."""
    state.routes[f"/repos/o/r/compare/main...{TIP}"] = {
        "ahead_by": 1,
        "commits": [commit("a" * 40, "Only change (#3)")],
    }
    promote()
    assert state.created == [("testing", "Only change (#3)")]


def test_a_long_derived_title_is_capped(state):
    """A derived title never exceeds 140 characters."""
    state.routes[f"/repos/o/r/compare/main...{TIP}"] = {
        "ahead_by": 1,
        "commits": [commit("a" * 40, "x" * 300)],
    }
    promote()
    assert len(state.created[0][1]) == 140


def test_two_open_prs_are_refused(state):
    """Two open PRs: exit 1, a clear message, nothing written."""
    state.prs += [pull(7, "testing", "main"), pull(8, "testing", "main")]
    p = promote()
    assert p.returncode == 1 and "expected one" in p.stderr
    assert not writes(state)


def test_a_title_over_140_characters_is_refused(state):
    """A given title over 140 characters: exit 2 before any request."""
    p = promote(TITLE="t" * 141)
    assert p.returncode == 2 and "140 at most" in p.stderr
    assert not state.requests


def test_the_guard_check_is_not_posted_twice(state):
    """The head commit already carries this workflow's successful check: no second one."""
    state.prs.append(pull(7, "testing", "main"))
    state.routes[f"/repos/o/r/commits/{state.head_sha}/check-runs"] = {
        "check_runs": [
            {
                **CHECK("require-testing-branch"),
                "output": {
                    "title": "Posted by the Promote to main workflow (promote_pr.py)"
                },
            }
        ]
    }
    assert promote().returncode == 0
    assert not state.check_runs


def test_a_foreign_head_repository_gets_no_check(state):
    """The condition of the real guard fails (head repository elsewhere): nothing posted."""
    foreign = pull(7, "testing", "main")
    foreign["head"]["repo"]["full_name"] = "someone/else"
    state.prs.append(foreign)
    promote()
    assert not state.check_runs


def test_an_api_error_stops_with_exit_1_and_writes_nothing(state):
    """The compare call fails (404): exit 1, nothing created, amended or posted."""
    del state.routes[f"/repos/o/r/compare/main...{TIP}"]
    p = promote()
    assert p.returncode == 1 and "GitHub API error" in p.stderr
    assert not writes(state)


def test_dry_run_writes_nothing(state):
    """DRY_RUN prints the action and writes nothing."""
    p = promote(DRY_RUN="1")
    assert p.returncode == 0
    assert p.stdout.splitlines()[-1].startswith("CREATED (dry run)")
    assert not writes(state)
