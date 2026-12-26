#!/usr/bin/env bash
# Installs the pinned veraPDF (tool/versions.env) for `make test-audit`.
# Needs Java. The installer is fetched through fetch_verified.sh, so a byte that
# differs from the pinned sha256 is refused.
# Usage:  bash tool/audit/install_verapdf.sh
# Result: ${VERAPDF_HOME:-<repo>/target/verapdf}/<version>/verapdf
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=/dev/null  # runtime path; not followed at lint time
. "$ROOT/tool/versions.env"

command -v java >/dev/null 2>&1 || { echo "veraPDF needs Java: install a JDK" >&2; exit 1; }

DEST="${VERAPDF_HOME:-$ROOT/target/verapdf}/$VERAPDF_VERSION"
URL="https://software.verapdf.org/releases/${VERAPDF_VERSION%.*}/verapdf-greenfield-$VERAPDF_VERSION-installer.zip"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

bash "$ROOT/tool/ci_tool.sh" tool/fetch_verified.sh "$URL" "$VERAPDF_SHA256_INSTALLER" "$WORK/installer.zip"
mkdir "$WORK/unpacked"
bash "$ROOT/tool/ci_tool.sh" tool/ci/unpack_zip.sh "$WORK/installer.zip" "$WORK/unpacked"

INSTALLER="$(find "$WORK/unpacked" -name verapdf-install -type f | sed -n 1p)"
[ -n "$INSTALLER" ] || { echo "verapdf-install not found in the installer archive" >&2; exit 1; }

# The "Automated installation" file of https://docs.verapdf.org/install/, with
# the install path set and the documentation and sample plugins left out.
cat > "$(dirname "$INSTALLER")/auto-install.xml" <<EOF
<AutomatedInstallation langpack="eng">
    <com.izforge.izpack.panels.htmlhello.HTMLHelloPanel id="welcome"/>
    <com.izforge.izpack.panels.target.TargetPanel id="install_dir">
        <installpath>$DEST</installpath>
    </com.izforge.izpack.panels.target.TargetPanel>
    <com.izforge.izpack.panels.packs.PacksPanel id="sdk_pack_select">
        <pack index="0" name="veraPDF GUI" selected="true"/>
        <pack index="1" name="veraPDF CLI" selected="true"/>
        <pack index="2" name="veraPDF Documentation" selected="false"/>
        <pack index="3" name="veraPDF Sample Plugins" selected="false"/>
    </com.izforge.izpack.panels.packs.PacksPanel>
    <com.izforge.izpack.panels.install.InstallPanel id="install"/>
    <com.izforge.izpack.panels.finish.FinishPanel id="finish"/>
</AutomatedInstallation>
EOF

(cd "$(dirname "$INSTALLER")" && sh ./verapdf-install ./auto-install.xml)

"$DEST/verapdf" --version
