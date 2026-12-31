#!/usr/bin/env bash
# check.sh — on a Linux host, proves that an engine built the release's way
# survives a panic: the answer is the engine-dead error, the process lives, and
# a new executor opens a document. zig links its own unwinder, not libgcc_s, so
# a change of zig, cargo-zigbuild, the Rust pin or the panic settings needs
# this run.
#
# Builds the host's architecture with test-support, then drives it through the C
# ABI with unwind_check.c. Needs Dart and Rust.
set -euo pipefail

[ "$(uname -s)" = Linux ] || { echo "linux_unwind: needs a Linux host, not $(uname -s)" >&2; exit 2; }
case "$(uname -m)" in
  x86_64) arch=x64; triple=x86_64-linux-gnu ;;
  aarch64) arch=arm64; triple=aarch64-linux-gnu ;;
  *) echo "linux_unwind: x64 or arm64, not $(uname -m)" >&2; exit 2 ;;
esac

root="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=/dev/null  # runtime path; not followed at lint time
. "$root/tool/versions.env"

work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT

bash "$root/tool/zig/install.sh" > /dev/null
(cd "$root" && COMPILE_OUTPUT_DIR="$work/build" ${DART:-dart} tool/compile.dart linux-probe "$arch")
(cd "$root" && ${DART:-dart} tool/linux_unwind/requests.dart "$work")
"$root/target/tools/zig-$ZIG_VERSION/zig" cc -target "$triple.$LINUX_GLIBC_FLOOR" -O1 \
  "$root/tool/linux_unwind/unwind_check.c" -ldl -lpthread -o "$work/unwind_check"
"$work/unwind_check" "$work/build/linux-$arch-probe/libpdf_manipulator_engine.so" \
  "$work/doc.pdf" "$work/open.bin" "$work/panic.bin"
