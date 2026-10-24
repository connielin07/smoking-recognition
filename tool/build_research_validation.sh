#!/bin/sh
set -eu
cd -- "$(dirname -- "$0")/.."
research_revision=$(git rev-parse --short HEAD)
if ! git diff --quiet; then research_revision="$research_revision-dirty"; fi
research_build_dir=$(mktemp -d "${TMPDIR:-/tmp}/smoking-validation-phone.XXXXXX")
trap 'rm -rf "$research_build_dir"' EXIT
flutter build ios --simulator --debug --config-only --dart-define=RESEARCH_DIAGNOSTICS=true
xcodebuild -workspace ios/Runner.xcworkspace -scheme Runner -sdk iphonesimulator -configuration Debug \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$research_build_dir" \
    CODE_SIGNING_ALLOWED=NO 'SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG RESEARCH_DIAGNOSTICS' \
    WATCH_CAPTURE_INFO_PLIST=WatchApp/ResearchInfo.plist WATCH_CAPTURE_ENTITLEMENTS=WatchApp/Research.entitlements \
    "RESEARCH_REVISION=$research_revision" build
mkdir -p tmp/research-validation
cp -R "$research_build_dir/Build/Products/Debug-iphonesimulator/Runner.app" tmp/research-validation/
xcodebuild -project ios/Runner.xcodeproj -scheme SmokingWatch -sdk watchsimulator -configuration Debug -derivedDataPath /tmp/smoking-validation-watch CODE_SIGNING_ALLOWED=NO 'SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG RESEARCH_DIAGNOSTICS' WATCH_CAPTURE_INFO_PLIST=WatchApp/ResearchInfo.plist WATCH_CAPTURE_ENTITLEMENTS=WatchApp/Research.entitlements "RESEARCH_REVISION=$research_revision" build
