#!/bin/sh
set -eu
project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
settings_tmp=$(mktemp -d "${TMPDIR:-/tmp}/smoking-settings-tests.XXXXXX")
trap 'rm -rf "$settings_tmp"' EXIT
xcrun swiftc "$project_root/ios/WatchApp/WatchCaptureSettings.swift" "$project_root/test/native_watch_capture_settings_test.swift" -o "$settings_tmp/tests"
"$settings_tmp/tests"
