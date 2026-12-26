#!/bin/bash
# Run the nine standalone suites with the Swift compiler supplied by Xcode.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d "${TMPDIR:-/tmp}/listay-tests.XXXXXXXX")"
trap 'rm -rf -- "$tmp"' EXIT
deck=(Listay/ReviewDeck.swift)
model=("${deck[@]}" Listay/DailyMix.swift Listay/SessionLog.swift Listay/Albums.swift
       Listay/PhotoRoom.swift Listay/NearbyIndex.swift Listay/VisualMatch.swift Listay/SimilarSearch.swift)
run_suite() {
  local name="$1"
  shift
  printf '\n— %s —\n' "$name"
  xcrun --sdk macosx swiftc -swift-version 5 "$@" "Tests/$name.swift" -o "$tmp/$name"
  "$tmp/$name"
}
run_suite main "${deck[@]}"
run_suite DemoTests "${model[@]}"
run_suite AlbumTests "${model[@]}"
run_suite BasketTests "${model[@]}"
run_suite EveningTests "${deck[@]}" Listay/SessionLog.swift Listay/Evening.swift
run_suite MixTests "${deck[@]}" Listay/DailyMix.swift
run_suite VisualMatchTests Listay/VisualMatch.swift
run_suite NearbyIndexTests "${deck[@]}" Listay/NearbyIndex.swift
run_suite ComparisonTests "${model[@]}"
printf '\nAll 9 suites passed.\n'
