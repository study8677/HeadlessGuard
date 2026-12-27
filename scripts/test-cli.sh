#!/usr/bin/env bash
set -euo pipefail

cli=${1:?Provide the path to the built headless-guard CLI}

expect_usage_error() {
    local status=0
    "$cli" "$@" </dev/null >/dev/null 2>&1 || status=$?
    if [[ $status != 64 ]]; then
        printf 'Expected usage error, got %s for %s\n' "$status" "$*" >&2
        exit 1
    fi
}

expect_usage_error rescue --dry-run --pid
expect_usage_error rescue --dry-run --pid invalid
expect_usage_error clean --dry-run --pid 1
expect_usage_error rescue --dry-run --pid 2147483648
expect_usage_error rescue --dry-run --pid 10 --pid 11
expect_usage_error rescue --dry-run --unknown
expect_usage_error watch --interval 9223372036854775807
expect_usage_error watch --older-than 30

"$cli" doctor
"$cli" scan --json | python3 -c '
import json, sys
sessions = json.load(sys.stdin)
assert isinstance(sessions, list)
for session in sessions:
    for row in [session["rootProcess"], *session["browserProcesses"], *session["processes"]]:
        assert row["commandLine"] == "[redacted]"
'
"$cli" rescue --dry-run --pid 2147483647
