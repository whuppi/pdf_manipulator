#!/usr/bin/env python3
"""merge_sizes.py <parts dir> <out file>: the measurements of the Sizes workflow's
parallel jobs, sizes-<part>/.shake_sizes.json, as one record."""

import json
import pathlib
import sys


def merge(parts: pathlib.Path) -> dict:
    merged: dict = {}
    for part in sorted(parts.glob("sizes-*/.shake_sizes.json")):
        merged.update(json.loads(part.read_text()))
    return merged


def main(argv: list) -> int:
    if len(argv) != 3:
        print("usage: merge_sizes.py <parts dir> <out file>", file=sys.stderr)
        return 2
    merged = merge(pathlib.Path(argv[1]))
    if not merged:
        print(f"merge_sizes: no sizes-*/.shake_sizes.json in {argv[1]}", file=sys.stderr)
        return 1
    text = json.dumps(merged, indent=1)
    pathlib.Path(argv[2]).write_text(text)
    print(text)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
