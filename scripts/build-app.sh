#!/usr/bin/env bash
set -euo pipefail
unset CDPATH

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
# shellcheck source=scripts/bundle.sh
source "$ROOT_DIR/scripts/bundle.sh"
cd "$ROOT_DIR"
prepare_bundle "$ROOT_DIR/dist"
swift build -c release --product HeadlessGuardApp
BIN_DIR="$(swift build -c release --show-bin-path)"

CONTENTS="$staged/Contents"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"
cp "$BIN_DIR/HeadlessGuardApp" "$CONTENTS/MacOS/HeadlessGuardApp"
cp "$ROOT_DIR/packaging/Info.plist" "$CONTENTS/Info.plist"
cp "$ROOT_DIR/LICENSE" "$CONTENTS/Resources/LICENSE"
"$ROOT_DIR/scripts/make-icon.sh" "$ROOT_DIR/assets/app-icon.png" "$CONTENTS/Resources/AppIcon.icns"
codesign --force --sign - "$staged"
publish_bundle
printf '%s\n' "$destination"
