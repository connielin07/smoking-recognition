#!/bin/sh
set -eu
project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
chunk_tmp=$(mktemp -d "${TMPDIR:-/tmp}/smoking-chunk-tests.XXXXXX")
trap 'rm -rf "$chunk_tmp"' EXIT
python3 - "$project_root/ios/Runner/WatchMotionBridge.swift" "$chunk_tmp/ResearchStorage.swift" <<'PY'
from pathlib import Path
import sys
source = Path(sys.argv[1]).read_text()
Path(sys.argv[2]).write_text('import Foundation\n' + source[source.index('// Foundation-only storage'):])
PY
xcrun swiftc "$chunk_tmp/ResearchStorage.swift" "$project_root/ios/Shared/ChunkTransport.swift" "$project_root/ios/Shared/ResearchDiagnostics.swift" "$project_root/test/native_chunk_transport_test.swift" -o "$chunk_tmp/tests"
"$chunk_tmp/tests"

xcrun swiftc -D RESEARCH_DIAGNOSTICS "$chunk_tmp/ResearchStorage.swift" "$project_root/ios/Shared/ChunkTransport.swift" "$project_root/ios/Shared/ResearchDiagnostics.swift" "$project_root/test/native_chunk_transport_test.swift" -o "$chunk_tmp/research-tests"
RESEARCH_TRACE_DIRECTORY="$chunk_tmp/traces" "$chunk_tmp/research-tests"
