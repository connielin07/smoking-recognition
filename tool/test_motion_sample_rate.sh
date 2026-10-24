#!/bin/sh
set -eu
project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
rate_tmp=$(mktemp -d "${TMPDIR:-/tmp}/smoking-rate-tests.XXXXXX")
trap 'rm -rf "$rate_tmp"' EXIT
xcrun swiftc "$project_root/ios/WatchApp/MotionSampleRate.swift" "$project_root/test/native_motion_sample_rate_test.swift" -o "$rate_tmp/tests"
"$rate_tmp/tests"
