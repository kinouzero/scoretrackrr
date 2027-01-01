#!/usr/bin/env bash
# Exercise the exact JavaScriptCore bridge and native storage without a simulator.
set -euo pipefail
cd "$(dirname "$0")/../.."
test -s dist/native/scoretrackrr.js || { echo "Run pnpm build first." >&2; exit 1; }
scratch=$(mktemp -d "${TMPDIR:-/tmp}/scoretrackrr-tests.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
# Parse the test target once while retaining debug assertions and unoptimized code.
xcrun --sdk macosx swiftc -whole-module-optimization -Onone \
  ios/App/App/{Engine,RGBColor,CameraMath,RemoteActions,LiveScoreState,ScoreDraft,CloudDrive,CloudPreferences,StatsData,Store,Board,Audio,PackArchive,SoundPacks,ProfilePhoto}.swift \
  ios/Tests/*.swift -o "$scratch/EngineTests"
"$scratch/EngineTests" "$scratch"
