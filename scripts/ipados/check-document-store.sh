#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${1:?Pass a booted simulator UUID}"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
modules="$PWD/tmp/ios-document-modules"
framework="$PWD/tmp/shared-core-build/bin/iosSimulatorArm64/debugFramework"
mkdir -p "$modules"
options=(-swift-version 6 -target arm64-apple-ios15.6-simulator -sdk "$sdk" -module-cache-path tmp/swift-ios-module-cache -I ios/Sources/CZlib -I "$modules" -L "$modules" -Xlinker -rpath -Xlinker "$modules")
xcrun swiftc "${options[@]}" -emit-module -emit-library -module-name NoteArchive ios/Sources/NoteArchive/NoteArchive.swift -emit-module-path "$modules/NoteArchive.swiftmodule" -o "$modules/libNoteArchive.dylib"
xcrun swiftc "${options[@]}" -enable-testing -emit-module -emit-library -module-name DocumentStore -lNoteArchive ios/Sources/DocumentStore/DocumentRepository.swift -emit-module-path "$modules/DocumentStore.swiftmodule" -o "$modules/libDocumentStore.dylib"
xcrun swiftc "${options[@]}" -parse-as-library -F "$framework" -framework XNotesCore -lc++ -lNoteArchive -lDocumentStore probes/ios/DocumentStoreMain.swift -o tmp/ios-document-store-probe
directory="$PWD/tmp/ci/document-recovery-${TEST_CASE_NAME:-default}"
set +e
xcrun simctl spawn "$1" "$PWD/tmp/ios-document-store-probe" prepare "$directory"
status=$?
set -e
test "$status" -eq 23
xcrun simctl spawn "$1" "$PWD/tmp/ios-document-store-probe" recover "$directory"
