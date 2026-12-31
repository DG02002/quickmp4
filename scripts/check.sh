#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

swift format lint --recursive --strict --parallel Package.swift Sources Tests
if grep -rnE '(^|[^:])//|/\*' Sources Tests; then
  echo "Remove these comments. Put what the code can't show in docs/internals." >&2
  exit 1
fi
swift test
swift build -c release --arch arm64 -Xswiftc -cross-module-optimization
