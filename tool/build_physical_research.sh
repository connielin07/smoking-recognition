#!/bin/sh
set -eu
cd -- "$(dirname -- "$0")/.."
research_chunk_seconds=${RESEARCH_CHUNK_SECONDS:-1800}
case "$research_chunk_seconds" in 1800|3600) ;; *) echo 'RESEARCH_CHUNK_SECONDS must be 1800 or 3600' >&2; exit 1 ;; esac
if [ "$research_chunk_seconds" = 3600 ] && [ "${RESEARCH_30_MIN_PASSED:-}" != yes ]; then
    echo 'One-hour build requires RESEARCH_30_MIN_PASSED=yes after actual 30-minute acceptance.' >&2
    exit 1
fi
research_revision=$(git rev-parse --short HEAD)
if [ -n "$(git status --porcelain)" ]; then research_revision="$research_revision-dirty"; fi
flutter build ios --release --config-only --dart-define=RESEARCH_DIAGNOSTICS=true
xcodebuild -workspace ios/Runner.xcworkspace -scheme Runner -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath tmp/physical-research \
    -allowProvisioningUpdates 'SWIFT_ACTIVE_COMPILATION_CONDITIONS=RESEARCH_DIAGNOSTICS' \
    WATCH_CAPTURE_INFO_PLIST=WatchApp/ResearchInfo.plist WATCH_CAPTURE_ENTITLEMENTS=WatchApp/Research.entitlements \
    "RESEARCH_REVISION=$research_revision" "RESEARCH_CHUNK_SECONDS=$research_chunk_seconds" build
printf '%s\n' 'Signed device bundle: tmp/physical-research/Build/Products/Release-iphoneos/Runner.app'
