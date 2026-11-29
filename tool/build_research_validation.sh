#!/bin/sh
set -eu
cd -- "$(dirname -- "$0")/.."
research_revision=$(git rev-parse --short HEAD)
if ! git diff --quiet; then research_revision="$research_revision-dirty"; fi
research_build_dir=$(mktemp -d "${TMPDIR:-/tmp}/smoking-validation-phone.XXXXXX")
trap 'rm -rf "$research_build_dir"' EXIT
flutter build ios --simulator --debug --config-only --flavor research
xcodebuild -workspace ios/Runner.xcworkspace -scheme research -sdk iphonesimulator -configuration Debug-research \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$research_build_dir" \
    CODE_SIGNING_ALLOWED=NO \
    "RESEARCH_REVISION=$research_revision" build
mkdir -p tmp/research-validation
cp -R "$research_build_dir/Build/Products/Debug-research-iphonesimulator/Runner.app" tmp/research-validation/
xcodebuild -project ios/Runner.xcodeproj -scheme SmokingWatch-Research -sdk watchsimulator -configuration Debug-research -derivedDataPath /tmp/smoking-validation-watch CODE_SIGNING_ALLOWED=NO "RESEARCH_REVISION=$research_revision" build
