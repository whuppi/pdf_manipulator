#!/usr/bin/env bash
# install.sh — zig and cargo-zigbuild, the toolchain that links the Linux
# libraries of a release against the oldest glibc they support
# (tool/compile.dart). Both are prebuilt archives, pinned by version and
# sha256 in tool/versions.env, and unpacked into target/tools/.
#
#   bash tool/zig/install.sh
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=/dev/null  # runtime path; not followed at lint time
. "$root/tool/versions.env"

case "$(uname -s)-$(uname -m)" in
  # The static build: the gnu one of x64 needs a newer glibc than the floor.
  Linux-x86_64) zig_host=x86_64-linux; zb_host=x86_64-unknown-linux-musl; key=LINUX_X64 ;;
  Linux-aarch64) zig_host=aarch64-linux; zb_host=aarch64-unknown-linux-gnu; key=LINUX_ARM64 ;;
  Darwin-arm64) zig_host=aarch64-macos; zb_host=aarch64-apple-darwin; key=MACOS_ARM64 ;;
  Darwin-x86_64) zig_host=x86_64-macos; zb_host=x86_64-apple-darwin; key=MACOS_X64 ;;
  *) echo "zig/install: no pinned toolchain for $(uname -s) $(uname -m)" >&2; exit 1 ;;
esac
zig_sha="ZIG_SHA256_$key"
zb_sha="CARGO_ZIGBUILD_SHA256_$key"

tools="$root/target/tools"
zig_dir="$tools/zig-$ZIG_VERSION"
zb_dir="$tools/cargo-zigbuild-$CARGO_ZIGBUILD_VERSION"
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
mkdir -p "$tools"

# fetch <url> <sha256> <dir in the archive> <install dir>
fetch() {
  bash "$root/tool/ci_tool.sh" tool/fetch_verified.sh "$1" "$2" "$work/archive.tar.xz"
  tar -xJf "$work/archive.tar.xz" -C "$work"
  rm -rf "${4:?}"
  mv "$work/$3" "$4"
}

[ -x "$zig_dir/zig" ] || fetch \
  "https://ziglang.org/download/$ZIG_VERSION/zig-$zig_host-$ZIG_VERSION.tar.xz" \
  "${!zig_sha}" "zig-$zig_host-$ZIG_VERSION" "$zig_dir"
[ -x "$zb_dir/cargo-zigbuild" ] || fetch \
  "https://github.com/rust-cross/cargo-zigbuild/releases/download/v$CARGO_ZIGBUILD_VERSION/cargo-zigbuild-$zb_host.tar.xz" \
  "${!zb_sha}" "cargo-zigbuild-$zb_host" "$zb_dir"
"$zig_dir/zig" version
"$zb_dir/cargo-zigbuild" --version
