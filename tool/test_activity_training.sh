#!/bin/sh
set -eu
cd -- "$(dirname -- "$0")/.."
activity_test_dir=$(mktemp -d "${TMPDIR:-/tmp}/activity-training.XXXXXX")
trap 'rm -rf "$activity_test_dir"' EXIT
xcrun swiftc -O ios/Runner/ActivityTrainer.swift test/activity_trainer_test.swift -o "$activity_test_dir/tests"
"$activity_test_dir/tests" "$@"
