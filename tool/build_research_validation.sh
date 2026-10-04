#!/bin/sh
set -eu
cd -- "$(dirname -- "$0")/.."
flutter build ios --simulator --debug --dart-define=RESEARCH_DIAGNOSTICS=true
mkdir -p tmp/research-validation
cp -R build/ios/iphonesimulator/Runner.app tmp/research-validation/
xcodebuild -project ios/Runner.xcodeproj -scheme SmokingWatch -sdk watchsimulator -configuration Debug -derivedDataPath /tmp/smoking-validation-watch CODE_SIGNING_ALLOWED=NO 'SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG RESEARCH_DIAGNOSTICS' build
