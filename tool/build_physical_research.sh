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
flutter build ios --release --config-only --flavor research
xcodebuild -workspace ios/Runner.xcworkspace -scheme research -configuration Release-research \
    -destination 'generic/platform=iOS' -derivedDataPath tmp/physical-research \
    -allowProvisioningUpdates \
    "RESEARCH_REVISION=$research_revision" "RESEARCH_CHUNK_SECONDS=$research_chunk_seconds" build
printf '%s\n' 'Signed device bundle: tmp/physical-research/Build/Products/Release-research-iphoneos/Runner.app'
