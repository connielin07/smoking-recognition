#!/bin/sh
set -eu
project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
research_tmp=$(mktemp -d "${TMPDIR:-/tmp}/research-capacity.XXXXXX")
trap 'rm -rf "$research_tmp"' EXIT
python3 - "$project_root/ios/Runner/WatchMotionBridge.swift" "$research_tmp/ResearchStorage.swift" <<'PY'
from pathlib import Path
import sys
s=Path(sys.argv[1]).read_text();Path(sys.argv[2]).write_text('import Foundation\n'+s[s.index('// Foundation-only storage'):])
PY
xcrun swiftc -O "$research_tmp/ResearchStorage.swift" "$project_root/ios/Shared/ChunkTransport.swift" "$project_root/ios/Shared/ResearchDiagnostics.swift" "$project_root/test/native_capacity_test.swift" -o "$research_tmp/test"
"$research_tmp/test"
