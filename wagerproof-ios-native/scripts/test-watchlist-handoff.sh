#!/bin/bash
# Run from any directory on macOS. No app build, simulator, sample file or network needed.
set -euo pipefail

scripts="$(cd "$(dirname "$0")" && pwd)"
watchlist="$scripts/../Wagerproof/Features/Watchlist"
scratch="$(mktemp -d "/tmp/wagerproof-handoff.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
target="$(uname -m)-apple-macosx15.0"

# The real models module, so team names go through the app's own tables.
cd "$scratch"
find "$scripts/../WagerproofKit/Sources/WagerproofModels" -name '*.swift' -print0 |
    xargs -0 swiftc -swift-version 5 -wmo -Onone -suppress-warnings -parse-as-library -target "$target" \
        -module-name WagerproofModels -emit-library -emit-module -o "$scratch/libWagerproofModels.dylib" \
        -Xlinker -install_name -Xlinker "$scratch/libWagerproofModels.dylib"

swiftc -swift-version 5 -D DEBUG -target "$target" -I "$scratch" -L "$scratch" -lWagerproofModels \
    "$watchlist/WatchlistPick.swift" "$watchlist/WatchlistBookHandoff.swift" "$scripts/WatchlistHandoffTests.swift" \
    -o "$scratch/tests"
"$scratch/tests"
