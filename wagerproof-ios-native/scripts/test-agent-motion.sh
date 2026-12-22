#!/bin/bash
# Run from any directory on macOS. No app build, simulator, fixtures or network needed.
set -euo pipefail

scripts="$(cd "$(dirname "$0")" && pwd)"
components="$scripts/../Wagerproof/Features/Agents/Components"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/wagerproof-motion.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT

swiftc -O -framework SwiftUI -target "$(uname -m)-apple-macosx14.0" \
    "$components/AgentChoreography.swift" \
    "$components/AgentProjection.swift" \
    "$scripts/AgentMotionTests.swift" \
    -o "$scratch/agent-motion-tests"
"$scratch/agent-motion-tests"
