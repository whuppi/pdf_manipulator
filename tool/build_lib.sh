# shellcheck shell=bash
# Shared helpers — ONLY functions used by 2+ scripts belong here.
# Single-use functions stay in their own script. Source, don't execute.
#
#   source "$(dirname "$0")/build_lib.sh"
#
# Requires: PKG_ROOT set by the caller (defaults to ".").

# Ensure a Rust target is installed. Probe rustc itself first — a target
# installed by ANY toolchain manager (rustup, distro package, nix) has a
# target-libdir. Only fall back to rustup, and only when rustup exists;
# a rustup-less toolchain missing the target gets instructions, not a
# "rustup: command not found" (issue #176).
ensure_target() {
  local libdir
  # target-libdir prints the WOULD-BE path (exit 0) even for uninstalled
  # targets — only the directory actually existing proves installation.
  libdir=$(rustc --print target-libdir --target "$1" 2>/dev/null)
  if [ -n "$libdir" ] && [ -d "$libdir" ]; then
    return 0  # passes: the target is installed
  fi
  if command -v rustup >/dev/null 2>&1; then
    echo "  Installing Rust target: $1"
    # Explicit exit — this library must not rely on callers having set -e.
    rustup target add "$1" || {
      echo "Error: rustup target add $1 failed." >&2
      exit 1
    }
    return  # passes: rustup added the target, or the script ended above
  fi
  echo "Error: Rust target '$1' is not installed and rustup is not" >&2
  echo "available to add it. Install the target through your Rust" >&2
  echo "toolchain's own manager, or install rustup: https://rustup.rs" >&2
  exit 1
}

# The single install gate for every standalone tool that is NOT a toolchain
# manager (binaryen, wasm-bindgen, cross-compilers). The caller does its own
# presence/version check, then calls this only when the tool is missing:
#   on CI   → run <installer>
#   locally → print <instructions> (one per line), exit 1, never auto-install
# Route every such tool through here; don't re-hand-roll the CI-vs-local check
# per site. Pass installer args via a one-shot env prefix, e.g.
#   WB_VERSION="$v" provide_tool _install_wasm_bindgen "Run: cargo install ..."
provide_tool() {
  local installer="$1"; shift
  if [ -n "${CI:-}" ]; then
    "$installer"
    return  # passes: the status is the installer's own
  fi
  echo "Error: required tool not found. Install it:" >&2
  local line
  for line in "$@"; do echo "  $line" >&2; done
  exit 1
}

# Gate for tools that ship on every GitHub runner but aren't cleanly
# auto-installable (gh, jq). Present → use it. Missing → error with
# instructions and exit 1: on CI that means a broken runner image; locally
# the dev installs it. No auto-install path — unlike provide_tool, which is
# for tools CI genuinely has to fetch.
require_present() {
  local cmd="$1"; shift
  command -v "$cmd" >/dev/null 2>&1 && return 0  # passes: the tool is there
  echo "Error: '$cmd' not found. Install it:" >&2
  local line
  for line in "$@"; do echo "  $line" >&2; done
  exit 1
}

# A whole Rust toolchain of exactly version $1, for a tool that is not the
# engine (the engine builds on RUST_VERSION). CI installs it; a developer is
# told the command, as for any tool the dev installs.
ensure_toolchain() {
  rustup run "$1" rustc --version >/dev/null 2>&1 && return 0  # passes: the toolchain is installed
  if [ -n "${CI:-}" ] && command -v rustup >/dev/null 2>&1; then
    echo "  Installing Rust toolchain: $1"
    rustup toolchain install "$1" --profile minimal || {
      echo "Error: rustup toolchain install $1 failed." >&2
      exit 1
    }
    return 0  # passes: rustup installed it, or the script ended above
  fi
  echo "Error: Rust $1 is not installed. Install it:" >&2
  echo "  rustup toolchain install $1 --profile minimal" >&2
  exit 1
}

# jq is one of those pre-installed tools.
ensure_jq() {
  require_present jq \
    "macOS:   brew install jq" \
    "Linux:   sudo apt-get install jq" \
    "Windows: choco install jq"
}

# Read a value from a JSON file by jq path (defaults to build.json). jq does
# the parse, so nested paths work: json_get '.features.native'. Errors if the
# path is absent or null.
#   crate=$(json_get '.crate')
#   feat=$(json_get '.features.native')
json_get() {
  local expr="$1" file="${2:-${PKG_ROOT:-.}/build.json}"
  ensure_jq
  jq -er "$expr" "$file" 2>/dev/null || {
    echo "Error: '$expr' not found in $file" >&2
    exit 1
  }
}

# The upstream tag vendor/<fork> was cut from, made present in that checkout.
# A patch branch names it (`<name>/X.Y.Z-patches`). On any other branch, and
# on CI's detached checkout, build.json names pdf_oxide's and
# tool/fork_notices.tsv every other fork's. CI's submodules are shallow and
# hold no tags, so a missing one is fetched. No base, or a tag that cannot be
# fetched, fails: a check without its base would pass whatever it was given.
#   tag=$(fork_base_tag pdf_oxide)
fork_base_tag() {
  local fork="$1" root="${PKG_ROOT:-.}" dir branch tag
  dir="$root/vendor/$fork"
  # Without its own .git, git would answer for the package around it.
  if [ ! -e "$dir/.git" ]; then
    echo "vendor/$fork: not checked out, so it has no base tag: git submodule update --init vendor/$fork" >&2
    return 1
  fi
  branch=$(git -C "$dir" rev-parse --abbrev-ref HEAD) || return 1
  if [[ "$branch" == */*-patches ]]; then
    branch="${branch##*/}"
    tag="v${branch%-patches}"
  elif [ "$fork" = pdf_oxide ]; then
    tag=$(json_get '.baseTag' "$root/build.json") || return 1
  else
    tag=$(awk -F'\t' -v path="vendor/$fork" \
      '$1 == path { print $2; found = 1; exit } END { exit !found }' \
      "$root/tool/fork_notices.tsv") || {
      echo "vendor/$fork: no base tag for it in tool/fork_notices.tsv" >&2
      return 1
    }
  fi
  if ! git -C "$dir" rev-parse -q --verify "refs/tags/$tag" >/dev/null; then
    git -C "$dir" -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=60 \
      fetch --quiet --depth=1 origin "refs/tags/$tag:refs/tags/$tag" || {
      echo "vendor/$fork: no tag $tag, its base, and it could not be fetched" >&2
      return 1
    }
  fi
  echo "$tag"
}

# sha256 of a file. GNU coreutils ships sha256sum; macOS ships
# `shasum -a 256`. Use whichever exists; print the bare hash. Feed the file on
# stdin, never as a path argument: both escape the output line — a backslash
# before the digest — when the filename contains a backslash, as every Windows
# Git Bash path does. Stdin keeps the filename out of the output entirely.
sha256_file() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum < "$1" | awk '{print $1}'
  else
    shasum -a 256 < "$1" | awk '{print $1}'
  fi
}

# Highest version-named subdirectory of $1 (e.g. an Android NDK dir), or
# nothing. Portable version-sort (older BSD sort lacks the V flag): sort the
# basenames by dotted numeric fields. Prints the full path.
latest_version_subdir() {
  local base="$1" name
  name=$(ls "$base" 2>/dev/null | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)
  [ -n "$name" ] && printf '%s\n' "$base/$name"
}
