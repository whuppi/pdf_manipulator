#!/usr/bin/env python3
"""Writes and checks NOTICES, the licence notices of the code the release
binaries are built from, and runs the licence allowlist over the same crates.

    generate.py write    regenerate NOTICES            (make notices)
    generate.py check    fail when NOTICES is stale    (make check-notices)
    generate.py deny     cargo-deny over the allowlist (make check-licenses)
    generate.py advisories
                         cargo-deny over the advisory database, for the lock the
                         release is built from (make check-advisories)

The input is tool/notices/notices.toml (the allowlist, the targets, the crates
that ship no licence file, the fonts and the notices no lockfile lists),
build.json (the feature sets), tool/versions.env (the Rust version and the
tool versions), engine/Cargo.lock (the crates the release is built from) and the pinned Rust
toolchain's own COPYRIGHT-library.html (the standard library). cargo-about,
cargo-deny and the brotli command line (which decompresses the compiled-in fonts
for their checksums) are installed at their pinned versions under target/tools.

NOTICES is in Flutter's licence file format (flutter_tools'
license_collector.dart): blocks separated by a line of 80 hyphens, each block
the names it covers, one per line, a blank line, and the text. Flutter reads
NOTICES before LICENSE, so the first block is this package's own licence.
"""

import hashlib
import html
import json
import datetime
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import tomllib

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TOOLS = os.path.join(ROOT, "target", "tools")
SEPARATOR = "\n" + "-" * 80 + "\n"
# The crate the shipped libraries are built from: its lock is what ships.
MANIFEST = "engine/Cargo.toml"
OWN_CRATE = "pdf_manipulator_engine"
# A line that names a copyright holder, as opposed to the licence's own words
# "the above copyright notice" and "copyright holders be liable".
HOLDER = re.compile(r"^\W*(?:Copyright|COPYRIGHT|\(c\)|©)(?!\s+(?:HOLDER|OWNER|notice))", re.M)


def fail(message):
    print(f"notices: {message}", file=sys.stderr)
    sys.exit(1)


def path(*parts):
    return os.path.join(ROOT, *parts)


def read(relative):
    with open(path(relative), encoding="utf-8") as f:
        return f.read()


def versions_env():
    values = {}
    for line in read("tool/versions.env").splitlines():
        match = re.match(r'^([A-Z0-9_]+)="([^"]*)"\s*$', line)
        if match:
            values[match.group(1)] = match.group(2)
    return values


def config():
    with open(path("tool/notices/notices.toml"), "rb") as f:
        return tomllib.load(f)


def features():
    """Both feature sets of build.json, joined: a crate that either build
    compiles is in the notices, and an extra one only makes them longer."""
    build = json.loads(read("build.json"))["features"]
    joined = []
    for name in sorted(build):
        for feature in build[name].split(","):
            if feature not in joined:
                joined.append(feature)
    return joined


def normalise(text):
    lines = [line.rstrip() for line in text.replace("\r\n", "\n").replace("\r", "\n").split("\n")]
    return "\n".join(lines).strip("\n")


# ── tools ────────────────────────────────────────────────────────────────


def tool(name, version, extra=()):
    """The pinned release of a cargo tool, installed under target/tools."""
    binary = os.path.join(TOOLS, "bin", name)
    if os.path.exists(binary):
        out = subprocess.run([binary, "--version"], capture_output=True, text=True).stdout
        if out.split()[-1:] == [version]:
            return binary
    print(f"notices: installing {name} {version} under target/tools", flush=True)
    subprocess.run(
        ["cargo", "install", "--locked", "--force", "--root", TOOLS, *extra, f"{name}@{version}"],
        check=True,
    )
    return binary


# ── cargo-about ──────────────────────────────────────────────────────────


def toml_string(value):
    return json.dumps(value)


def about_config(cfg):
    lines = [
        "accepted = [" + ", ".join(toml_string(x) for x in cfg["licenses"]["accepted"]) + "]",
        "targets = [" + ", ".join(toml_string(x) for x in cfg["build"]["targets"]) + "]",
        "ignore-build-dependencies = true",
        "ignore-dev-dependencies = true",
        "",
    ]
    for entry in cfg.get("clarify", []):
        crate = entry["crate"]
        lines.append(f"[{toml_string(crate)}.clarify]")
        lines.append(f"license = {toml_string(entry['license'])}")
        lines.append("")
        for kind in ("files", "git"):
            for file in entry.get(kind, []):
                lines.append(f"[[{toml_string(crate)}.clarify.{kind}]]")
                for key in ("path", "license", "checksum", "start", "end"):
                    if key in file:
                        lines.append(f"{key} = {toml_string(file[key])}")
                lines.append("")
    return "\n".join(lines)


def about(cfg, work):
    binary = tool("cargo-about", versions_env()["CARGO_ABOUT_VERSION"], ("--features", "cli"))
    config_path = os.path.join(work, "about.toml")
    out_path = os.path.join(work, "about.json")
    with open(config_path, "w", encoding="utf-8") as f:
        f.write(about_config(cfg))
    command = [
        binary, "generate", "--config", config_path, "--manifest-path", path(MANIFEST),
        "--features", " ".join(features()), "--locked", "--format", "json", "-o", out_path,
    ]
    run_clarified(command)
    with open(out_path, encoding="utf-8") as f:
        return json.load(f)


# cargo-about only warns when a clarification fails, then goes on with the
# generic licence template, so a run that warned of one is never used.
CLARIFICATION_FAILED = re.compile(
    r"failed to validate all files specified in clarification for crate (.+?): (.+)"
)
# The words of the reason when the text was not fetched: another try may get it.
NOT_FETCHED = "unable to retrieve"
RETRY_WAITS = (5, 10, 20)


def run_clarified(command):
    """Runs cargo-about until every clarification held, trying a failed fetch
    again after each of RETRY_WAITS seconds. Its warnings are printed."""
    for wait in (*RETRY_WAITS, None):
        result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True)
        if result.returncode != 0:
            fail("cargo-about failed:\n" + result.stdout + result.stderr)
        log = re.sub(r"\x1b\[[0-9;]*m", "", result.stderr)
        failed = CLARIFICATION_FAILED.findall(log)
        if not failed:
            print(log, end="", file=sys.stderr)
            return
        words = "\n".join(f"  {crate}: {reason}" for crate, reason in failed)
        if any(NOT_FETCHED not in reason for _, reason in failed):
            fail("a clarification of notices.toml does not hold. cargo-about:\n" + words)
        if wait is None:
            fail(
                f"a licence text could not be fetched in {len(RETRY_WAITS) + 1} tries. "
                "cargo-about:\n" + words
            )
        print(f"notices: a licence text was not fetched, trying again in {wait} s:\n{words}", file=sys.stderr)
        time.sleep(wait)


def crate_blocks(cfg, data):
    """One block per distinct licence text, naming every crate under it."""
    excluded = {e["crate"]: e for e in cfg.get("separate", [])}
    templates = {(e["crate"], e["license"]) for e in cfg.get("template", [])}
    clarified = {e["crate"] for e in cfg.get("clarify", [])}
    groups = {}
    for lic in data["licenses"]:
        text = normalise(lic["text"])
        for used in lic["used_by"]:
            crate = used["crate"]
            name = crate["name"]
            # The crate that wraps the fork is this package's own code, under
            # the licence of the first block.
            if name == OWN_CRATE:
                continue
            if name in excluded:
                if not excluded[name]["names"][0].startswith(f"{name} {crate['version']}"):
                    fail(
                        f"{name} is now {crate['version']}; read its licence files again and "
                        f"update its [[separate]] entry in notices.toml"
                    )
                continue
            if lic["source_path"] is None and (name, lic["id"]) not in templates and name not in clarified:
                fail(
                    f"{name} {crate['version']}: no licence file was found and the text is the "
                    f"generic {lic['id']} template. Clarify it in notices.toml with its own file."
                )
            if "<year>" in text or "<copyright holders>" in text or "<owner>" in text:
                if (name, lic["id"]) not in templates:
                    fail(f"{name} {crate['version']}: the {lic['id']} text still has a placeholder")
            label = f"{name} {crate['version']}"
            if not HOLDER.search(text) and (name, lic["id"]) not in templates:
                authors = ", ".join(a for a in crate.get("authors", []))
                if authors:
                    label += f" ({authors})"
            groups.setdefault(text, set()).add(label)
    return [(sorted(names), text) for text, names in groups.items()]


# ── the Rust standard library ────────────────────────────────────────────


def parse_copyright_page(page):
    """The two lists of COPYRIGHT-library.html: the files of the Rust tree
    with their licences and copyright lines, and the crates the library
    vendors with their licence files."""
    start = page.index('id="in-tree-files"')
    middle = page.index('id="out-of-tree-dependencies"')
    tree = []
    for found in re.finditer(
        r"<b>File/Directory:</b>\s*<code>(.*?)</code>(.*?)(?=<b>File/Directory:</b>|\Z)",
        page[start:middle],
        re.S,
    ):
        body = found.group(2)
        licence = re.search(r"<b>License:</b>\s*(.*?)</p>", body, re.S)
        copyrights = []
        for line in re.findall(r"<b>Copyright:</b>\s*(.*?)</p>", body, re.S):
            line = html.unescape(line).strip()
            if line and line not in copyrights:
                copyrights.append(line)
        tree.append(
            {
                "path": html.unescape(found.group(1)),
                "license": html.unescape(licence.group(1)).strip() if licence else "",
                "copyright": copyrights,
            }
        )
    crates = []
    for found in re.finditer(r"<h3>\W*(\S+)</h3>(.*?)(?=<h3>|\Z)", page[middle:], re.S):
        files = {}
        for name, text in re.findall(
            r"<summary><code>(.*?)</code></summary>\s*<pre>(.*?)</pre>", found.group(2), re.S
        ):
            files[html.unescape(name)] = html.unescape(text)
        crates.append({"name": found.group(1), "files": files})
    return tree, crates


def rustc(version):
    """The pinned toolchain's rustc, which must be that Rust version."""
    program = "rustc"
    if shutil.which("rustup"):
        found = subprocess.run(
            ["rustup", "which", "--toolchain", version, "rustc"], capture_output=True, text=True
        )
        if found.returncode == 0:
            program = found.stdout.strip()
    out = subprocess.run([program, "--version"], capture_output=True, text=True).stdout
    if not out.startswith(f"rustc {version}."):
        fail(f"RUST_VERSION is {version} but {program} is '{out.strip()}'; install the pinned toolchain")
    return program


def std_blocks(version):
    program = rustc(version)
    sysroot = subprocess.run([program, "--print", "sysroot"], capture_output=True, text=True).stdout.strip()
    docs = os.path.join(sysroot, "share", "doc", "rust")
    with open(os.path.join(docs, "COPYRIGHT-library.html"), encoding="utf-8") as f:
        tree, crates = parse_copyright_page(f.read())

    def licence(name):
        with open(os.path.join(docs, "licenses", name + ".txt"), encoding="utf-8") as f:
            return normalise(f.read())

    # The toolchain's MIT.txt is the SPDX template; its holders are the copyright lines below.
    mit = normalise("\n".join(line for line in licence("MIT").split("\n") if "<year>" not in line))
    owner = f"The Rust standard library, Rust {version}"
    lines = [
        "The Rust standard library (std, core, alloc and the code it carries) is statically",
        "linked into every binary of the engine. It is licensed under Apache-2.0 or MIT, at",
        "the option of the user; this package elects MIT. The copyright lines are those of",
        f"COPYRIGHT-library.html of Rust {version}:",
        "",
    ]
    for entry in tree:
        lines.append(f"{entry['path']} ({entry['license']})")
        for copyright in entry["copyright"]:
            lines.append(f"    Copyright: {copyright}")
    lines += ["", "The MIT license:", "", mit]
    if any("Unicode-3.0" in e["license"] for e in tree):
        lines += ["", "The Unicode license, for library/core/src/unicode/unicode_data.rs:", "", licence("Unicode-3.0")]
    if any("BSD-2-Clause" in e["license"] for e in tree):
        lines += ["", "The BSD 2-Clause license, for library/std/src/sys/sync/mutex/fuchsia.rs:", "", licence("BSD-2-Clause")]
    blocks = [([owner], "\n".join(lines))]

    groups = {}
    for crate in crates:
        texts = []
        for file, text in crate["files"].items():
            low = file.lower()
            if low in ("license-mit", "license", "copyright"):
                texts.append(normalise(text))
        for text in texts:
            groups.setdefault(text, set()).add(f"rust std: {crate['name']}")
    blocks += [(sorted(names), text) for text, names in groups.items()]
    return blocks


# ── fonts ────────────────────────────────────────────────────────────────


def brotli_binary():
    """The pinned release of the brotli command line, installed under
    target/tools. It has no --version, so the installed list is what says
    which release is there."""
    version = versions_env()["BROTLI_VERSION"]
    binary = os.path.join(TOOLS, "bin", "brotli")
    listing = subprocess.run(
        ["cargo", "install", "--list", "--root", TOOLS], capture_output=True, text=True
    ).stdout
    if os.path.exists(binary) and f"brotli v{version}:" in listing:
        return binary
    print(f"notices: installing brotli {version} under target/tools", flush=True)
    subprocess.run(
        ["cargo", "install", "--locked", "--force", "--root", TOOLS, f"brotli@{version}"],
        check=True,
    )
    return binary


def decompressed_sha256(binary, compressed):
    """The SHA-256 of the file a compiled-in font decompresses to."""
    with tempfile.TemporaryDirectory() as work:
        out = os.path.join(work, "face")
        result = subprocess.run([binary, compressed, out], capture_output=True, text=True)
        if result.returncode != 0:
            fail(f"{os.path.basename(compressed)} does not decompress:\n" + result.stdout + result.stderr)
        with open(out, "rb") as f:
            return hashlib.sha256(f.read()).hexdigest()


def font_blocks(cfg):
    fonts = cfg["fonts"]
    directory = path(fonts["dir"])
    packed = sorted(f for f in os.listdir(directory) if f.endswith(".face"))
    found = [f.removesuffix(".face") + ".ttf" for f in packed]
    listed = sorted(name for group in fonts["group"] for name in group["sha256"])
    if found != listed:
        fail(f"the fonts in {fonts['dir']} are {found}, notices.toml lists {listed}")
    binary = brotli_binary()
    blocks = []
    for group in fonts["group"]:
        names = sorted(group["sha256"])
        for name in names:
            digest = decompressed_sha256(binary, os.path.join(directory, name.removesuffix(".ttf") + ".face"))
            if digest != group["sha256"][name]:
                fail(f"{name} changed (sha256 {digest}); read its licence, then update notices.toml")
        lead = f"{group['name']}, compiled into the engine, and on the web served from fonts/ beside the worker ({len(names)} file{'s' if len(names) != 1 else ''}):\n" + "\n".join(
            f"    {name}" for name in names
        )
        blocks.append(([group["name"]], lead + "\n\n" + normalise(read(group["licence"]))))
    return blocks
    binary = brotli_binary()
    blocks = []
    for group in fonts["group"]:
        names = sorted(group["sha256"])
        for name in names:
            digest = decompressed_sha256(binary, os.path.join(directory, name + ".br"))
            if digest != group["sha256"][name]:
                fail(f"{name} changed (sha256 {digest}); read its licence, then update notices.toml")
        lead = f"{group['name']}, compiled into the engine ({len(names)} file{'s' if len(names) != 1 else ''}):\n" + "\n".join(
            f"    {name}" for name in names
        )
        blocks.append(([group["name"]], lead + "\n\n" + normalise(read(group["licence"]))))
    return blocks


# ── the output intent profile ────────────────────────────────────────────


def profile_check(cfg):
    """The profile the conversion embeds is the one whose licence was read."""
    profile = cfg["profile"]
    with open(path(profile["file"]), "rb") as f:
        data = f.read()
    digest = hashlib.sha256(data).hexdigest()
    if digest != profile["sha256"]:
        fail(
            f"{profile['file']} changed (sha256 {digest}); read the licence of the new profile, "
            f"then record its source, licence and checksum in notices.toml"
        )
    count = int.from_bytes(data[128:132], "big")
    for i in range(count):
        entry = data[132 + 12 * i : 144 + 12 * i]
        if entry[:4] == b"cprt":
            offset = int.from_bytes(entry[4:8], "big")
            size = int.from_bytes(entry[8:12], "big")
            tag = data[offset + 8 : offset + size].rstrip(b"\0").decode("ascii", "replace")
            if tag != profile["copyright_tag"]:
                fail(f"the copyright tag of the profile is '{tag}', notices.toml has '{profile['copyright_tag']}'")
            return
    fail("the output intent profile has no copyright tag")


# ── assembly ─────────────────────────────────────────────────────────────


def block(names, text):
    for name in names:
        if "\n" in name or not name:
            fail(f"a notice name must be one non-empty line: {name!r}")
    text = text.strip("\n")
    for line in text.split("\n"):
        if line == "-" * 80:
            fail("a licence text holds a line of 80 hyphens, which Flutter reads as a block separator")
    return "\n".join(names) + "\n\n" + text


def assemble(cfg, data):
    versions = versions_env()
    profile_check(cfg)
    own = [(["pdf_manipulator"], normalise(read("LICENSE")))]
    statics = [(e["names"], normalise(e["text"])) for e in cfg.get("block", [])]
    separate = [(e["names"], normalise(e["text"])) for e in cfg.get("separate", [])]
    rest = (
        crate_blocks(cfg, data)
        + std_blocks(versions["RUST_VERSION"])
        + font_blocks(cfg)
        + statics
        + separate
    )
    rest.sort(key=lambda b: (b[0][0].lower(), b[1]))
    return SEPARATOR.join(block(n, t) for n, t in own + rest) + "\n"


def generate():
    cfg = config()
    with tempfile.TemporaryDirectory() as work:
        data = about(cfg, work)
    return assemble(cfg, data)


# ── cargo-deny ───────────────────────────────────────────────────────────


def deny(cfg):
    versions = versions_env()
    binary = tool("cargo-deny", versions["CARGO_DENY_VERSION"])
    with tempfile.TemporaryDirectory() as work:
        config_path = os.path.join(work, "deny.toml")
        with open(config_path, "w", encoding="utf-8") as f:
            f.write(
                "[graph]\n"
                "targets = [" + ", ".join(toml_string(t) for t in cfg["build"]["targets"]) + "]\n"
                "exclude-dev = true\n\n"
                "[licenses]\n"
                "allow = [" + ", ".join(toml_string(x) for x in cfg["licenses"]["accepted"]) + "]\n"
                "confidence-threshold = 0.8\n"
            )
        result = subprocess.run(
            [
                binary, "--manifest-path", path(MANIFEST), "--features", ",".join(features()),
                "--config", config_path, "--locked", "check", "licenses",
            ],
            cwd=ROOT,
        )
    sys.exit(result.returncode)


def advisories(cfg):
    """A known vulnerability, an unsound, unmaintained or yanked crate in the
    lock fails, but the ones notices.toml names with their reason, until the
    date it gives each."""
    versions = versions_env()
    binary = tool("cargo-deny", versions["CARGO_DENY_VERSION"])
    today = datetime.date.today().isoformat()
    ignored = ", ".join(
        "{ id = " + toml_string(e["id"]) + ", reason = " + toml_string(e["reason"]) + " }"
        for e in cfg["advisories"]["ignored"]
        # A row past its date is not passed on, so its advisory fails again.
        if today < e["expiry"]
    )
    with tempfile.TemporaryDirectory() as work:
        config_path = os.path.join(work, "deny.toml")
        with open(config_path, "w", encoding="utf-8") as f:
            f.write(
                "[graph]\n"
                "targets = [" + ", ".join(toml_string(t) for t in cfg["build"]["targets"]) + "]\n"
                "exclude-dev = true\n\n"
                "[advisories]\n"
                "version = 2\n"
                'unmaintained = "all"\n'
                'unsound = "all"\n'
                'yanked = "deny"\n'
                "ignore = [" + ignored + "]\n"
            )
        result = subprocess.run(
            [
                binary, "--manifest-path", path(MANIFEST), "--features", ",".join(features()),
                "--config", config_path, "--locked", "check", "advisories",
            ],
            cwd=ROOT,
        )
    sys.exit(result.returncode)


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else ""
    if mode == "deny":
        deny(config())
    elif mode == "advisories":
        advisories(config())
    elif mode in ("write", "check"):
        notices = generate()
        if mode == "write":
            with open(path("NOTICES"), "w", encoding="utf-8", newline="\n") as f:
                f.write(notices)
            print(f"notices: wrote NOTICES, {len(notices):,} bytes")
        else:
            with open(path("NOTICES"), encoding="utf-8", newline="") as f:
                current = f.read()
            if current != notices:
                fail("NOTICES is stale: the lockfile, the toolchain, a font or notices.toml changed. Run `make notices` and commit it.")
            print("notices: NOTICES is current")
    else:
        fail("usage: generate.py write|check|deny")


if __name__ == "__main__":
    main()
