#!/usr/bin/env python3
"""Print the component matrix of the bins build as JSON and export it. Usage: bins_matrix.py

The names come from bins/components.tsv (the one list of components, also read by
assemble.sh and the layout checker): `{"component": ["scx", "extest", "ghostty"]}` is
what the `build` job's matrix reads, so a new component is a line in that file (plus its
stage in bins/Containerfile and its ARG in the assemble stage). Exported as the step
output `matrix`. Run from the repository root.
"""

import json
import sys
from pathlib import Path

here = Path(__file__).resolve().parent
sys.path[:0] = [str(here.parent / "00-lib"), str(here)]
import ci  # noqa: E402
from bins_layout import table_names  # noqa: E402


def main(argv=None):
    """Export the matrix; return 1 for an empty component list."""
    ci.arg_parser(__doc__).parse_args(argv)
    names = table_names("bins/components.tsv")
    if not names:
        ci.log.error("bins/components.tsv names no component")
        return 1
    ci.emit("matrix", json.dumps({"component": names}, separators=(",", ":")))
    return 0


if __name__ == "__main__":
    sys.exit(main())
