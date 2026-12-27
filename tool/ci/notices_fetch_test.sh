#!/usr/bin/env bash
# Tests what tool/notices/generate.py does with cargo-about's warnings, with a
# stand-in cargo-about and no waiting. Run by `make test-guards`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

cat > "$dir/test.py" <<'EOF'
import contextlib
import importlib.util
import io
import os
import pathlib
import sys
import time

generator, work = sys.argv[1], pathlib.Path(sys.argv[2])
spec = importlib.util.spec_from_file_location("generate", generator)
generate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(generate)

URL = "https://raw.githubusercontent.com/o/r/abc/COPYING"
NOT_FETCHED = (
    "failed to validate all files specified in clarification for crate qcms 0.3.0: "
    "unable to retrieve 'COPYING' for crate 'qcms 0.3.0' from remote git host: "
    f"429 Too Many Requests - failed to retrieve raw file from {URL}"
)
CHANGED = (
    "failed to validate all files specified in clarification for crate qcms 0.3.0: "
    "checksum mismatch, expected 'aa'"
)
OTHER = "crate 'left-pad 1.0.0' doesn't have a license field"

waits = []
time.sleep = waits.append


def run(warnings):
    """Runs the generator's cargo-about step over a stand-in that prints
    warnings[n] on its nth run, and nothing once the list ends."""
    count = work / "count"
    count.write_text("0")
    stand_in = work / "cargo-about"
    stand_in.write_text(
        f"#!{sys.executable}\n"
        "import pathlib, sys\n"
        f"count = pathlib.Path({str(count)!r})\n"
        "n = int(count.read_text())\n"
        "count.write_text(str(n + 1))\n"
        f"warnings = {warnings!r}\n"
        "if n < len(warnings):\n"
        "    sys.stderr.write('2026-01-01T00:00:00Z [\\x1b[33mWARN\\x1b[0m] '\n"
        "                     + warnings[n] + '\\x1b[0m\\n')\n"
        "pathlib.Path(sys.argv[sys.argv.index('-o') + 1]).write_text('{\"run\": %d}' % n)\n"
    )
    os.chmod(stand_in, 0o755)
    generate.tool = lambda *_args, **_kwargs: str(stand_in)
    waits.clear()
    said = io.StringIO()
    data = status = None
    with contextlib.redirect_stderr(said), contextlib.redirect_stdout(said):
        try:
            data = generate.about(generate.config(), str(work))
        except SystemExit as error:
            status = error.code
    return data, status, said.getvalue(), int(count.read_text())


def check(name, held, said):
    if not held:
        sys.exit(f"FAIL: {name}\n{said}")


data, status, said, runs = run([NOT_FETCHED])
check("one failed fetch is retried", data == {"run": 1} and runs == 2 and len(waits) == 1, said)

data, status, said, runs = run([NOT_FETCHED] * 9)
check(
    "a fetch that keeps failing fails the run",
    status == 1 and data is None and runs == 4 and waits == sorted(set(waits)) and len(waits) == 3,
    said,
)
check("it names the crate, the address and the words", all(
    part in said for part in ("qcms 0.3.0", URL, "429 Too Many Requests")
), said)

data, status, said, runs = run([OTHER])
check("another warning is shown and passes", data == {"run": 0} and runs == 1 and not waits and OTHER in said, said)

data, status, said, runs = run([CHANGED] * 9)
check(
    "a clarification that does not hold fails at once",
    status == 1 and runs == 1 and not waits and "checksum mismatch" in said,
    said,
)
EOF

python3 -I "$dir/test.py" "$here/../notices/generate.py" "$dir"
echo "notices_fetch_test: ok"
