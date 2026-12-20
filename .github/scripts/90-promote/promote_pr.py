#!/usr/bin/env python3
"""Open or amend the ONE pull request from testing into main, and post its guard check.

Usage: promote_pr.py   (env GITHUB_TOKEN, GITHUB_REPOSITORY; optional TITLE, DRY_RUN)

The state is read from GitHub every time: no commit that main lacks and no open PR is
"nothing to promote" (exit 0); exactly one open PR from testing into main has its title
and body replaced (AMENDED); none open creates one (CREATED); more than one open stops
with exit 1 and changes nothing; a TITLE over 140 characters stops with exit 2 before
anything is read. The last line printed is `CREATED|AMENDED|NOTHING #N url`.

The default title comes from the commits of main..testing: one commit gives its subject,
several give `Promote testing to main: N changes, tip <sha7>: <first two subjects>`, all
capped at 140 characters. The body lists the commits, the tip and a table of the checks
that main requires, read from the tip commit (information only: the ruleset still blocks
the merge, and nothing here merges or enables auto-merge).

Why a check run is posted: the repository uses only GITHUB_TOKEN, and a pull request
created or edited with it starts NO workflow, so the required check
`require-testing-branch` (require-testing-branch.yml, trigger pull_request into main) would
never run and the PR could never merge. Like bump_checks.py, this script posts the check
run through the Checks API (`checks: write`), after verifying the SAME condition the guard
verifies on the PR it just wrote (head ref testing, head repository this repository, base
main). The real guard workflow is untouched; a failed verification posts nothing. The
other required checks (`Build and push image`, `Sign and verify images`) are commit
checks of the testing tip, produced by the push to testing, so they are already attached
to the PR's head commit (the same commit).

A GitHub API error ends the script with exit 1; reads come first, so an error before the
write changes nothing. DRY_RUN=1 prints the action and the body and writes nothing.
"""

import os
import re
import sys
from pathlib import Path

here = Path(__file__).resolve().parent
sys.path[:0] = [str(here.parent / "00-lib"), str(here)]
import ci  # noqa: E402
from githubkit.exception import RequestError, RequestFailed  # noqa: E402

TITLE_MAX = 140
GUARD = "require-testing-branch"
MARKER = "Posted by the Promote to main workflow (promote_pr.py)"
# the checks main requires besides the guard (ruleset "main: pull request, merge commit, checks")
REQUIRED = ("Build and push image", "Sign and verify images")
SIGNATURE = "Opened by the Promote to main workflow"
MAX_COMMITS = 100


def subject(commit):
    """The first line of a commit's message."""
    return commit["commit"]["message"].splitlines()[0].strip()


def cap(text, limit=TITLE_MAX):
    """`text` cut to `limit` characters (an ellipsis marks a cut)."""
    # short enough: unchanged
    if len(text) <= limit:
        return text
    return text[: limit - 1].rstrip() + "\u2026"


def default_title(commits, tip):
    """The title derived from the commits (oldest first) and the tip sha."""
    subjects = [subject(c) for c in commits]
    # one commit: its own subject
    if len(subjects) == 1:
        return cap(subjects[0])
    head = f"Promote testing to main: {len(subjects)} changes, tip {tip[:7]}"
    return cap(f"{head}: {'; '.join(subjects[:2])}")


def check_state(runs, name):
    """(status word, url or None) of the newest check run called `name`.

    green (success), skipped (a skipped or neutral job counts as passed for a required
    check), pending (not completed), red: <conclusion>, or missing (no run at all).
    """
    mine = sorted((r for r in runs if r.get("name") == name), key=lambda r: r["id"])
    # nothing of that name on the commit
    if not mine:
        return "missing", None
    run = mine[-1]
    url = run.get("html_url")
    # still queued or running
    if run.get("status") != "completed":
        return "pending", url
    conclusion = run.get("conclusion")
    if conclusion == "success":
        return "green", url
    if conclusion in ("skipped", "neutral"):
        return "skipped (counts as passed)", url
    return f"red: {conclusion}", url


def commit_line(commit):
    """One list item: short sha, subject and the PR number of a squash subject."""
    text = subject(commit)
    pr = re.search(r"\(#(\d+)\)\s*$", text)
    suffix = f" (PR #{pr.group(1)})" if pr else ""
    return f"- `{commit['sha'][:7]}` {text}{suffix}"


def build_body(commits, ahead, tip, runs):
    """The pull request body: commits, tip, check table, signature line."""
    lines = [f"## Carries {ahead} commit(s) from testing", ""]
    lines += [commit_line(c) for c in commits[:MAX_COMMITS]]
    # the compare answer lists at most MAX_COMMITS here
    if ahead > MAX_COMMITS:
        lines.append(f"- and {ahead - MAX_COMMITS} more (see the Commits tab)")
    lines += [
        "",
        f"Tip of testing: `{tip}`",
        "",
        "## Checks main requires, on the tip commit",
        "",
        "| Check | State |",
        "|---|---|",
    ]
    for name in REQUIRED:
        state, url = check_state(runs, name)
        lines.append(f"| {name} | {f'[{state}]({url})' if url else state} |")
    lines += [
        f"| {GUARD} | posted by this workflow right after this PR was written |",
        "",
        "This table is information from when the PR was written; the ruleset on main still",
        "decides and blocks the merge until every required check is green. Nothing here merges",
        "the PR or enables auto-merge.",
        "",
        SIGNATURE,
    ]
    return "\n".join(lines) + "\n"


def guard_holds(pr, repo):
    """The condition require-testing-branch.yml verifies, on a PR answer."""
    head, base = pr["head"], pr["base"]
    return (
        head["ref"] == "testing"
        and (head.get("repo") or {}).get("full_name") == repo
        and base["ref"] == "main"
    )


def post_guard(gh, repo, pr):
    """Post the `require-testing-branch` success on the PR's head commit.

    Returns a one-line note. Posts nothing when the guard condition does not hold or
    when the commit already carries this workflow's successful run of that name.
    """
    sha = pr["head"]["sha"]
    # the condition fails: no check, the PR stays blocked (fail closed)
    if not guard_holds(pr, repo):
        ci.log.error(
            f"PR #{pr['number']} is not testing -> main of {repo}: no check posted"
        )
        return "guard condition not met, no check posted"
    runs = gh.request(
        "GET", f"/repos/{repo}/commits/{sha}/check-runs", params={"per_page": 100}
    ).json()["check_runs"]
    # idempotent: this workflow already posted it on this commit
    if any(
        r["name"] == GUARD
        and r.get("conclusion") == "success"
        and (r.get("output") or {}).get("title") == MARKER
        for r in runs
    ):
        return f"{GUARD} already posted on {sha[:7]}"
    gh.request(
        "POST",
        f"/repos/{repo}/check-runs",
        json={
            "name": GUARD,
            "head_sha": sha,
            "status": "completed",
            "conclusion": "success",
            "output": {
                "title": MARKER,
                "summary": f"PR #{pr['number']} is from `testing` of {repo} into `main`, "
                "the condition require-testing-branch.yml verifies. A pull request written "
                "with GITHUB_TOKEN starts no workflow, so this check run stands in for it.",
            },
        },
    )
    return f"posted {GUARD}=success on {sha[:7]}"


def main():
    """Read the state, create or amend the promotion PR, post the guard check."""
    title = os.environ.get("TITLE", "").strip()
    # refuse before reading anything
    if len(title) > TITLE_MAX:
        ci.log.error(f"the title is {len(title)} characters, {TITLE_MAX} at most")
        return 2
    repo = os.environ["GITHUB_REPOSITORY"]
    owner = repo.split("/")[0]
    dry = os.environ.get("DRY_RUN", "") not in ("", "0", "false")
    gh = ci.github()

    # ---- reads (a failure here changes nothing)
    pulls = gh.request(
        "GET",
        f"/repos/{repo}/pulls",
        params={
            "state": "open",
            "base": "main",
            "head": f"{owner}:testing",
            "per_page": 100,
        },
    ).json()
    open_prs = [
        p for p in pulls if p["head"]["ref"] == "testing" and p["base"]["ref"] == "main"
    ]
    tip = gh.request("GET", f"/repos/{repo}/branches/testing").json()["commit"]["sha"]
    cmp = gh.request(
        "GET", f"/repos/{repo}/compare/main...{tip}", params={"per_page": MAX_COMMITS}
    ).json()
    ahead, commits = cmp["ahead_by"], cmp["commits"]

    # the one-promotion-PR rule is broken: the owner decides
    if len(open_prs) > 1:
        listing = ", ".join(f"#{p['number']}" for p in open_prs)
        ci.log.error(
            f"{len(open_prs)} open PRs from testing into main ({listing}): expected one, nothing touched"
        )
        return 1
    # nothing to carry and nothing open
    if not open_prs and ahead == 0:
        line = f"NOTHING testing has no commits that main lacks and no promotion PR is open in {repo}"
        ci.summary(line)
        ci.result(line)
        return 0

    runs = gh.request(
        "GET", f"/repos/{repo}/commits/{tip}/check-runs", params={"per_page": 100}
    ).json()["check_runs"]
    # no title given: derive it (an open PR without new commits has no commit to quote)
    if not title:
        title = (
            default_title(commits, tip)
            if commits
            else f"Promote testing to main (tip {tip[:7]})"
        )
    body = build_body(commits, ahead, tip, runs)

    # ---- writes
    if dry:
        ci.result(f"title: {title}\n\n{body}")
        action = "AMENDED" if open_prs else "CREATED"
        line = f"{action} (dry run) {'#' + str(open_prs[0]['number']) if open_prs else 'a new promotion PR'} in {repo}"
        ci.summary(line)
        ci.result(line)
        return 0
    if open_prs:
        pr = gh.request(
            "PATCH",
            f"/repos/{repo}/pulls/{open_prs[0]['number']}",
            json={"title": title, "body": body},
        ).json()
        action = "AMENDED"
    else:
        pr = gh.request(
            "POST",
            f"/repos/{repo}/pulls",
            json={"title": title, "head": "testing", "base": "main", "body": body},
        ).json()
        action = "CREATED"
    ci.summary(f"{action} #{pr['number']} {pr['html_url']}")
    ci.summary(f"- {post_guard(gh, repo, pr)}")
    ci.result(f"{action} #{pr['number']} {pr['html_url']}")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (RequestFailed, RequestError) as e:
        ci.log.error(f"GitHub API error: {e}")
        sys.exit(1)
