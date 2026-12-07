#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
. scripts/ipados/apple-architecture.sh
./gradlew -p probes/kmp --project-cache-dir ../../tmp/kmp-probe-cache \
  jvmTest "${KOTLIN_HOST_TARGET}Test" "linkDebugFramework${KOTLIN_HOST_TASK}" "linkDebugFramework${KOTLIN_SIM_TASK}" --no-daemon
framework_dir="$PWD/tmp/kmp-probe-build/bin/${KOTLIN_HOST_TARGET}/debugFramework"
xcrun swiftc -F "$framework_dir" -framework XNotesCoreProbe \
  -Xlinker -rpath -Xlinker "$framework_dir" -module-cache-path tmp/swift-ios-module-cache \
  probes/kmp/swift/GeometryInterop.swift probes/kmp/swift/InteropMain.swift -o tmp/kmp-swift-interop
tmp/kmp-swift-interop
simulator_sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
xcrun swiftc -typecheck -target "${SIMULATOR_ARCH}-apple-ios15.6-simulator" -sdk "$simulator_sdk" \
  -module-cache-path tmp/swift-ios-module-cache \
  -F tmp/kmp-probe-build/bin/${KOTLIN_SIM_TARGET}/debugFramework \
  probes/kmp/swift/GeometryInterop.swift probes/kmp/swift/InteropMain.swift
