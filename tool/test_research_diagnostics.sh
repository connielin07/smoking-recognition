#!/bin/sh
set -eu
project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
diag_tmp=$(mktemp -d "${TMPDIR:-/tmp}/smoking-diagnostics-tests.XXXXXX")
trap 'rm -rf "$diag_tmp"' EXIT
xcrun swiftc -D RESEARCH_DIAGNOSTICS "$project_root/ios/Shared/ResearchDiagnostics.swift" "$project_root/test/native_diagnostics_test.swift" -o "$diag_tmp/tests"
RESEARCH_TRACE_DIRECTORY="$diag_tmp/traces" "$diag_tmp/tests" --fixture-fault
