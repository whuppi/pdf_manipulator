#!/usr/bin/env bash
# check.sh <release dir> <x64|arm64> — loads the Linux engine of one
# architecture on the oldest systems it supports, with their own loader, in
# containers. Two things are proven:
#
#   - the released library of <release dir> (linux-<arch>/libpdf_manipulator_engine.so,
#     as tool/compile.dart writes it) loads and starts an executor;
#   - a library built the same way with test-support survives a panic: the
#     answer is the engine-dead error, the process lives, and a new executor
#     opens a document.
#
# The second is the unwinder's proof: zig links its own, not libgcc_s. Needs
# docker able to run the architecture, and Dart and Rust.
set -euo pipefail

release="${1:?usage: check.sh <release dir> <x64|arm64>}"
arch="${2:?usage: check.sh <release dir> <x64|arm64>}"
case "$arch" in
  x64) triple=x86_64-linux-gnu; platform=linux/amd64 ;;
  arm64) triple=aarch64-linux-gnu; platform=linux/arm64 ;;
  *) echo "linux_load: x64 or arm64, not $arch" >&2; exit 2 ;;
esac

root="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=/dev/null  # runtime path; not followed at lint time
. "$root/tool/versions.env"
lib=libpdf_manipulator_engine.so
released="$release/linux-$arch/$lib"
[ -f "$released" ] || { echo "linux_load: no $released" >&2; exit 1; }

work=$(mktemp -d)
container="pdfm-linux-load-$arch-$$"
cleanup() {
  docker rm -f "$container" > /dev/null 2>&1 || true
  rm -rf "${work:?}"
}
trap cleanup EXIT

bash "$root/tool/zig/install.sh" > /dev/null
(cd "$root" && COMPILE_OUTPUT_DIR="$work/build" ${DART:-dart} tool/compile.dart linux-probe "$arch")
(cd "$root" && ${DART:-dart} run tool/linux_load/requests.dart "$work")
"$root/target/tools/zig-$ZIG_VERSION/zig" cc -target "$triple.$LINUX_GLIBC_FLOOR" -O1 \
  "$root/tool/linux_load/load_check.c" -ldl -lpthread -o "$work/load_check"
cp "$released" "$work/released.so"
cp "$work/build/linux-$arch-probe/$lib" "$work/probe.so"
cat > "$work/run.sh" <<'EOF'
set -e
cd "$(dirname "$0")"
. /etc/os-release
echo "== $PRETTY_NAME, $(uname -m)"
./load_check load ./released.so
./load_check panic ./probe.so doc.pdf open.bin panic.bin
EOF

# The oldest glibc 2.28 system with a current life, and Ubuntu's oldest.
for image in almalinux:8 ubuntu:20.04; do
  docker create --platform "$platform" --name "$container" "$image" sh /load/run.sh > /dev/null
  docker cp "$work" "$container:/load"
  docker start -a "$container"
  docker rm "$container" > /dev/null
done
echo "linux_load: $arch ok"
