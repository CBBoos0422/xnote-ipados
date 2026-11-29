#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
: "${1:?Pass the UUID of a booted iPad simulator}"
framework_dir="$PWD/tmp/shared-core-build/bin/iosSimulatorArm64/debugFramework"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
xcrun --sdk iphonesimulator swiftc -parse-as-library -target arm64-apple-ios15.6-simulator -sdk "$sdk" \
  -F "$framework_dir" -framework XNotesCore -lc++ -module-cache-path tmp/shared-swift-ios-cache \
  shared/interop/SharedCoreInterop.swift -o tmp/shared-ios-interop
xcrun simctl spawn "$1" "$PWD/tmp/shared-ios-interop"
