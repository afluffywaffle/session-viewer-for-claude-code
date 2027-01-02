#!/bin/bash
# Tries the usage line on made-up numbers.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$(mktemp -d)"
trap 'rm -r "$OUT"' EXIT
cp tests/test_usage.swift "$OUT/main.swift" # swiftc only runs top-level code from a file of this name
xcrun swiftc -swift-version 5 app/usage.swift "$OUT/main.swift" -o "$OUT/test"
"$OUT/test"
