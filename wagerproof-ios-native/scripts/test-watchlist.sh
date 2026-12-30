#!/bin/bash
# Run from any directory on macOS. No app build, simulator, fixtures or network needed.
set -euo pipefail

scripts="$(cd "$(dirname "$0")" && pwd)"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/wagerproof-watchlist.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT

swiftc -target "$(uname -m)-apple-macosx15.0" \
    "$scripts/../WagerproofKit/Sources/WagerproofModels/WatchlistFinal.swift" \
    "$scripts/../Wagerproof/Features/Watchlist/WatchlistPick.swift" \
    "$scripts/../WagerproofKit/Sources/WagerproofServices/BetslipLinksService.swift" \
    "$scripts/../Wagerproof/Features/Watchlist/WatchlistCoverage.swift" \
    "$scripts/WatchlistTests.swift" \
    -o "$scratch/watchlist-tests"
"$scratch/watchlist-tests"
