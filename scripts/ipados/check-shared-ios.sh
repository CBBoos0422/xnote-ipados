#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
. scripts/ipados/apple-architecture.sh
: "${1:?Pass the UUID of a booted iPad simulator}"
framework_dir="$PWD/tmp/shared-core-build/bin/${KOTLIN_SIM_TARGET}/debugFramework"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
xcrun --sdk iphonesimulator swiftc -parse-as-library -target "${SIMULATOR_ARCH}-apple-ios15.6-simulator" -sdk "$sdk" \
  -F "$framework_dir" -framework XNotesCore -lc++ -module-cache-path tmp/shared-swift-ios-cache \
  -I ios/Sources/CZlib ios/Sources/NoteArchive/NoteArchive.swift \
  shared/interop/SharedCoreInterop.swift -o tmp/shared-ios-interop
xcrun simctl spawn "$1" "$PWD/tmp/shared-ios-interop"
output="$PWD/tmp/ci/ios-archive-${TEST_CASE_NAME:-default}"
mkdir -p "$output"
for fixture in "$PWD"/compatibility-tests/fixtures/*.xnote "$PWD"/compatibility-tests/fixtures/*.xcanvas; do
  xcrun simctl spawn "$1" "$PWD/tmp/shared-ios-interop" "$fixture" "$output/$(basename "$fixture")"
done
