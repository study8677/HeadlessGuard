#!/usr/bin/env bash
set -euo pipefail
unset CDPATH

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
if (( $# > 1 )) || [[ $# == 1 && ! $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo 'Expected a numeric MAJOR.MINOR.PATCH version' >&2
    exit 64
fi
VERSION=$(plutil -extract CFBundleShortVersionString raw -o - "$ROOT_DIR/packaging/Info.plist")
if [[ ! $VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ${1-$VERSION} != "$VERSION" ]]; then
    echo 'Release version must match Info.plist' >&2
    exit 64
fi
ARCH="$(uname -m)"
case "$ARCH" in
    arm64|x86_64) ;;
    *) echo "Unsupported architecture" >&2; exit 1 ;;
esac

"$ROOT_DIR/scripts/build-app.sh"
DIST="$ROOT_DIR/dist"
ARCHIVE="HeadlessGuard-v$VERSION-macOS-$ARCH.zip"
for name in "$ARCHIVE" SHA256SUMS.txt; do
    if [[ -L $DIST/$name || -d $DIST/$name ]]; then
        echo "Unsafe archive destination" >&2
        exit 1
    fi
done
work=$(mktemp -d "$DIST/.package.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
ditto -c -k --sequesterRsrc --keepParent "$DIST/Headless Guard.app" "$work/$ARCHIVE"
(
    cd "$work"
    shasum -a 256 "$ARCHIVE" > SHA256SUMS.txt
    shasum -a 256 -c SHA256SUMS.txt
)
mv -f "$work/$ARCHIVE" "$DIST/$ARCHIVE"
mv -f "$work/SHA256SUMS.txt" "$DIST/SHA256SUMS.txt"
printf '%s/%s\n' "$DIST" "$ARCHIVE"
