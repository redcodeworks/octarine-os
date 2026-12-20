"""The bins image layout, writer into reader: the REAL assembler (bins/lib/assemble.sh,
the `assemble` stage of bins/Containerfile) writes COMPONENTS and the combined
LICENSES/SOURCE/BUILDINFO around fake component directories, and the layout checker reads
the listing of the result with the real bins/components.tsv and the real scheduler
manifest. The layout is what build_files/install-binaries.sh reads. Also: every pin file
of bins/ parses with the real parser.
"""

import shutil
import subprocess
import sys

import pytest

from conftest import ROOT

sys.path.insert(0, str(ROOT / ".github/scripts/80-bins"))
from bins_layout import check, table_names  # noqa: E402

BINS = ROOT / "bins"
SCHEDULERS = table_names(BINS / "scx/schedulers.tsv")
COMPONENTS = table_names(BINS / "components.tsv")


def assemble(img, *flags):
    return subprocess.run(
        [
            "bash",
            str(BINS / "lib/assemble.sh"),
            *flags,
            str(img),
            str(BINS / "components.tsv"),
        ],
        capture_output=True,
        text=True,
    )


def listing(img):
    return sorted(str(p.relative_to(img)) for p in img.rglob("*"))


@pytest.fixture
def img(tmp_path):
    """A component tree as the build stages leave it, assembled by the real assemble.sh."""
    d = tmp_path / "img"
    for sub in (
        "scx/bin",
        "scx/LICENSES",
        "extest/lib",
        "extest/lib64",
        "extest/LICENSES",
        "ghostty/root/usr/bin",
        "ghostty/root/usr/share/applications",
        "ghostty/LICENSES",
    ):
        (d / sub).mkdir(parents=True)
    for n in SCHEDULERS:
        (d / "scx/bin" / n).write_text("#!/bin/sh\n")
    shutil.copy(BINS / "scx/schedulers.tsv", d / "scx/schedulers.tsv")
    (d / "extest/lib/libextest.so").write_text("32")
    (d / "extest/lib64/libextest.so").write_text("64")
    (d / "ghostty/root/usr/bin/ghostty").write_text("")
    (
        d / "ghostty/root/usr/share/applications/com.mitchellh.ghostty.desktop"
    ).write_text("")
    (d / "ghostty/FILES").write_text(
        "usr/bin/ghostty\nusr/share/applications/com.mitchellh.ghostty.desktop\n"
    )
    for c in COMPONENTS:
        (d / c / "LICENSES" / f"{c}-LICENSE").write_text(c)
        (d / c / "SOURCE").write_text("src")
        (d / c / "BUILDINFO").write_text("build")
    assert assemble(d).returncode == 0
    return d


def problems(img):
    return check(listing(img), SCHEDULERS, COMPONENTS)


def test_assembled_image_passes_and_components_are_one_per_line(img):
    assert problems(img) == []
    assert (img / "COMPONENTS").read_text().split() == COMPONENTS


def remove_scheduler(img):
    (img / "scx/bin" / SCHEDULERS[0]).unlink()


def remove_components_file(img):
    (img / "COMPONENTS").unlink()


def add_stray_directory(img):
    (img / "stray").mkdir()
    (img / "stray/file").write_text("x")


@pytest.mark.parametrize(
    "mutate,expected",
    [
        (remove_scheduler, f"the binaries image lacks scx/bin/{SCHEDULERS[0]}"),
        (remove_components_file, "the binaries image lacks COMPONENTS"),
        (
            add_stray_directory,
            "the binaries image holds unexpected top-level entries: stray",
        ),
    ],
)
def test_a_damaged_image_fails_and_names_the_problem(img, mutate, expected):
    mutate(img)
    assert problems(img) == [expected]


def test_the_assembler_refuses_an_empty_component_list(tmp_path):
    d = tmp_path / "empty"
    d.mkdir()
    (tmp_path / "none.tsv").write_text("# no component\n")
    run = subprocess.run(
        ["bash", str(BINS / "lib/assemble.sh"), str(d), str(tmp_path / "none.tsv")],
        capture_output=True,
    )
    assert run.returncode != 0


@pytest.mark.parametrize("name", COMPONENTS)
def test_every_component_pin_parses_and_names_a_commit(name):
    """upstream-env.sh is the one parser of the pin files; the build fails on a pin without a 40-digit commit."""
    out = subprocess.run(
        [
            "bash",
            "-c",
            f'source "{BINS}/lib/upstream-env.sh"; upstream_env_load "{BINS}/{name}/upstream.env"; echo "$UPSTREAM_COMMIT"',
        ],
        capture_output=True,
        text=True,
    )
    assert out.returncode == 0, out.stderr
    assert len(out.stdout.strip()) == 40


def test_the_matrix_lists_the_components_of_components_tsv():
    """The CI matrix is read from the same file the assembler and the checker read."""
    import json

    from conftest import script

    run = script("bins_matrix.py", cwd=ROOT)
    assert run.returncode == 0, run.stderr
    assert json.loads(run.stdout.strip().removeprefix("matrix=")) == {
        "component": COMPONENTS
    }
