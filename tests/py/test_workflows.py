"""Static checks of the workflows for mistakes that only show on the first real run:
a job that needs cosign without installing it (every job starts on a fresh runner, a tool
set up in another job is not there; found 2026-12-20 on #379) and a job that reads
another job's output it does not depend on or that the other job does not declare.
"""

import re
from pathlib import Path

import pytest
import yaml

ROOT = Path(__file__).resolve().parents[2]
WORKFLOWS = sorted((ROOT / ".github" / "workflows").glob("*.yml"))

# what needs cosign on PATH: the command itself, and the scripts and recipes that call it
NEEDS_COSIGN = re.compile(
    r"(^|[\s;&|(])cosign\s+(verify|sign)\b"
    r"|\b(base_pin|upstream_pin|cosign_check|chunkah_ref|publish_latest)\.py\b"
    r"|retry\.py\s+(-\S+\s+\S+\s+)*cosign\b"
    r"|\bjust\s+rechunk\b"
)


def code(run: str) -> str:
    """The text of a `run` block without its comment lines."""
    return "\n".join(ln for ln in run.splitlines() if not ln.lstrip().startswith("#"))


def jobs_missing_cosign(workflow: dict) -> list[str]:
    """Names of the jobs with a step that needs cosign before any step that sets it up."""
    bad = []
    for name, job in (workflow.get("jobs") or {}).items():
        ready = False
        for step in job.get("steps") or []:
            uses, with_ = step.get("uses", ""), step.get("with") or {}
            if uses.endswith("actions/setup-tool") and with_.get("tool") == "cosign":
                ready = True
            if NEEDS_COSIGN.search(code(step.get("run", ""))) and not ready:
                bad.append(f"{name}: {step.get('name')}")
    return bad


@pytest.mark.parametrize("path", WORKFLOWS, ids=lambda p: p.name)
def test_every_job_that_needs_cosign_installs_it_first(path):
    """A job that runs cosign, or a script or recipe that calls it, sets cosign up
    earlier in the same job.
    """
    assert jobs_missing_cosign(yaml.safe_load(path.read_text())) == []


def test_the_cosign_check_fails_on_a_job_without_the_setup_step():
    """The check itself: a job without the step, or with it after the first use, is
    reported; one with it first is not.
    """
    setup = {"uses": "./.github/actions/setup-tool", "with": {"tool": "cosign"}}
    use = {"name": "pin", "run": "uv run python -I .github/scripts/10-plan/base_pin.py"}
    comment = {"run": "# cosign verify is mentioned here only"}
    assert jobs_missing_cosign({"jobs": {"a": {"steps": [use]}}}) == ["a: pin"]
    assert jobs_missing_cosign({"jobs": {"a": {"steps": [use, setup]}}}) == ["a: pin"]
    assert jobs_missing_cosign({"jobs": {"a": {"steps": [comment, setup, use]}}}) == []


@pytest.mark.parametrize("path", WORKFLOWS, ids=lambda p: p.name)
def test_needs_outputs_come_from_a_needed_job_that_declares_them(path):
    """Every `needs.<job>.outputs.<name>` names a job in this job's `needs` and an output
    that job declares.
    """
    jobs = yaml.safe_load(path.read_text()).get("jobs") or {}
    for name, job in jobs.items():
        needs = job.get("needs") or []
        needs = [needs] if isinstance(needs, str) else needs
        for ref_job, output in re.findall(
            r"needs\.([\w-]+)\.outputs\.([\w-]+)", yaml.safe_dump(job)
        ):
            assert ref_job in needs, f"{name} reads needs.{ref_job} without needing it"
            assert output in (jobs[ref_job].get("outputs") or {}), (
                f"{name} reads {ref_job}'s undeclared output {output}"
            )
