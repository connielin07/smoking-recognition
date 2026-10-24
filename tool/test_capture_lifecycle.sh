#!/bin/sh
set -eu
project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
capture_tmp=$(mktemp -d "${TMPDIR:-/tmp}/smoking-capture-tests.XXXXXX")
trap 'rm -rf "$capture_tmp"' EXIT
xcrun swiftc "$project_root/ios/WatchApp/CaptureLifecycle.swift" "$project_root/test/native_capture_lifecycle_test.swift" -o "$capture_tmp/tests"
"$capture_tmp/tests"
