#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
./gradlew -p shared --project-cache-dir ../tmp/shared-core-cache \
  jvmTest macosArm64Test linkDebugFrameworkMacosArm64 linkDebugFrameworkIosSimulatorArm64 linkDebugFrameworkIosArm64 --no-daemon --stacktrace
framework_dir="$PWD/tmp/shared-core-build/bin/macosArm64/debugFramework"
xcrun swiftc -parse-as-library -F "$framework_dir" -framework XNotesCore -lc++ \
  -module-cache-path tmp/shared-swift-cache shared/interop/SharedCoreInterop.swift -o tmp/shared-macos-interop
tmp/shared-macos-interop
