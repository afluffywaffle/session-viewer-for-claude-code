#!/bin/bash
# Tries the auto-clear rules on made-up sessions. Nothing is typed or cleared.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$(mktemp -d)"
trap 'rm -r "$OUT"' EXIT
cp tests/test_autorules.swift "$OUT/main.swift" # swiftc only runs top-level code from a file of this name
xcrun swiftc -swift-version 5 app/autorules.swift "$OUT/main.swift" -o "$OUT/test"
"$OUT/test"
