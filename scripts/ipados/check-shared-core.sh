#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
. scripts/ipados/apple-architecture.sh
./gradlew -p shared --project-cache-dir ../tmp/shared-core-cache \
  jvmTest "${KOTLIN_HOST_TARGET}Test" "linkDebugFramework${KOTLIN_HOST_TASK}" "linkDebugFramework${KOTLIN_SIM_TASK}" linkDebugFrameworkIosArm64 --no-daemon --stacktrace
framework_dir="$PWD/tmp/shared-core-build/bin/${KOTLIN_HOST_TARGET}/debugFramework"
xcrun swiftc -parse-as-library -F "$framework_dir" -framework XNotesCore -lc++ \
  -I ios/Sources/CZlib -module-cache-path tmp/shared-swift-cache \
  ios/Sources/NoteArchive/NoteArchive.swift shared/interop/SharedCoreInterop.swift -o tmp/shared-macos-interop
tmp/shared-macos-interop
