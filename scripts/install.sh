#!/usr/bin/env bash
set -euo pipefail
unset CDPATH

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
# shellcheck source=scripts/bundle.sh
source "$ROOT_DIR/scripts/bundle.sh"
prepare_bundle "${HEADLESS_GUARD_INSTALL_DIR:-$HOME/Applications}"
"$ROOT_DIR/scripts/build-app.sh"
ditto "$ROOT_DIR/dist/Headless Guard.app" "$staged"
publish_bundle
open "$destination"
printf 'Installed Headless Guard to %s\n' "$destination"
