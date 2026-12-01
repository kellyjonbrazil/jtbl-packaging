#!/bin/bash

# Build jtbl for 64-bit Windows from Linux or macOS: the .zip archive and the
# .msi installer. See README.md in this folder.
#
# usage:
# build-windows.sh <version>
#
# e.g.:
# build-windows.sh 1.6.0
#
# Writes jtbl-<version>-windows.zip and jtbl-<version>.msi to $HOME/dist, the
# names the PyOxidizer Windows build used, with checksums as the other
# builds write them: jtbl-<version>-windows.sha256 for the executable in the
# zip, like the Linux and macOS binaries, and jtbl-<version>.msi.sha256 for the
# installer, like the RPM and DEB packages.
#
# Optional environment variables:
#   JTBL_DIST            output folder (default: $HOME/dist)
#   STATIC_PYTHON_CACHE  where downloads are unpacked, shared with the other
#                        projects built this way (default:
#                        $HOME/.cache/static-python)
#   JTBL_SITE_DIR        folder with jtbl and its dependencies already
#                        installed for Windows; skips the pip step (offline
#                        builds, unreleased versions)
#   JTBL_OPTIMIZE        bytecode optimization level: 2 (default) leaves out
#                        docstrings, which jtbl does not use; 1 keeps them
#   JTBL_NO_MSI          set to 1 to make only the zip archive

set -euo pipefail

if [[ ${1:-} == "" ]]; then
    echo "Please enter the version to build."
    exit 1
fi

NAME=jtbl
VERSION=$1
WINDOWS_TRIPLE=x86_64-pc-windows-msvc

source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

DIST=${JTBL_DIST:-$HOME/dist}
# One folder per target, so builds for different targets can run at once.
BUILD=$HERE/build/$WINDOWS_TRIPLE

# The MSI is written by wixl, from msitools. Check for it before the long part.
if [[ ${JTBL_NO_MSI:-} != 1 ]] && ! command -v wixl > /dev/null; then
    fail "wixl is needed to make the .msi. Install msitools (macOS: brew install" \
        "msitools; Debian/Ubuntu: apt install wixl; Fedora: dnf install msitools)," \
        "or set JTBL_NO_MSI=1 to make only the zip."
fi

# This machine's CPython runs pip and build.py. It must be the same version
# as the Windows CPython, because build.py embeds bytecode.
PYTHON=$(fetch python)/python/bin/python3
WINDOWS_PYTHON=$(TRIPLE=$WINDOWS_TRIPLE && fetch python)/python
MINGW=$(fetch mingw)
MINGW=$(echo "$MINGW"/llvm-mingw-*)
[[ -x $MINGW/bin/x86_64-w64-mingw32-clang ]] || fail "no llvm-mingw toolchain in $MINGW"

rm -rf "$BUILD"
mkdir -p "$BUILD"

if [[ ${JTBL_SITE_DIR:-} != "" ]]; then
    SITE=$JTBL_SITE_DIR
else
    # Wheels for Windows: pip resolves the dependencies as on Windows and
    # never compiles anything here.
    SITE=$BUILD/site
    PY_MINOR=$("$PYTHON" -I -c 'import sys; print("%d%d" % sys.version_info[:2])')
    "$PYTHON" -m pip install --disable-pip-version-check --no-compile \
        --platform win_amd64 --implementation cp --python-version "$PY_MINOR" \
        --abi "cp$PY_MINOR" --only-binary=:all: \
        --target "$SITE" -r "$HERE/requirements.txt" "$NAME==$VERSION"
fi

"$PYTHON" -I "$HERE/build-windows.py" \
    --version "$VERSION" \
    --optimize "${JTBL_OPTIMIZE:-2}" \
    --python "$WINDOWS_PYTHON" \
    --mingw "$MINGW" \
    --site "$SITE" \
    --build "$BUILD" \
    --dist "$DIST"

STAGE=$BUILD/$NAME-$VERSION-windows

# jtbl.exe cannot run here, but Wine can run it, if it is installed.
if command -v wine > /dev/null; then
    echo
    echo "Checking the binary under Wine..."
    app() { WINEDEBUG=-all wine "$STAGE/$NAME.exe" "$@" | tr -d '\r'; }
    about=$(app -v 2>&1 || true)
    echo "$about" | sed -n '1p'
    [[ $(awk 'NR == 1 { print $NF }' <<< "$about") == "$VERSION" ]] \
        || fail "the binary is not jtbl $VERSION"
    [[ $(echo '[{"a":1,"b":"x"}]' | app -m) == $'|   a | b   |\n|-----|-----|\n|   1 | x   |' ]] \
        || fail "markdown tables do not work"
    [[ $(echo '[{"a":1,"b":"x"}]' | app --csv | tr -d '\r') == $'a,b\n1,x' ]] || fail "CSV output does not work"
else
    echo
    echo "note: jtbl.exe was not run, as Wine is not installed. Check it on Windows."
fi

# The checksum of the executable, as for the Linux and macOS binaries.
(cd "$STAGE" && $SHA256 "$NAME.exe") > "$DIST/$NAME-$VERSION-windows.sha256"

if [[ ${JTBL_NO_MSI:-} != 1 ]]; then
    wixl -a x64 -o "$DIST/$NAME-$VERSION.msi" "$BUILD/$NAME.wxs"
    (cd "$DIST" && $SHA256 "$NAME-$VERSION.msi") > "$DIST/$NAME-$VERSION.msi.sha256"
    echo
    echo "Built $DIST/$NAME-$VERSION-windows.zip and $DIST/$NAME-$VERSION.msi"
else
    echo
    echo "Built $DIST/$NAME-$VERSION-windows.zip"
fi
