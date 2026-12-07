#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
. scripts/ipados/apple-architecture.sh
: "${1:?Pass a booted simulator UUID}"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
modules="$PWD/tmp/ios-document-modules"
framework="$PWD/tmp/shared-core-build/bin/${KOTLIN_SIM_TARGET}/debugFramework"
mkdir -p "$modules"
options=(-swift-version 6 -target "${SIMULATOR_ARCH}-apple-ios15.6-simulator" -sdk "$sdk" -module-cache-path tmp/swift-ios-module-cache -I ios/Sources/CZlib -I "$modules" -L "$modules" -Xlinker -rpath -Xlinker "$modules")
xcrun swiftc "${options[@]}" -emit-module -emit-library -module-name NoteArchive ios/Sources/NoteArchive/NoteArchive.swift -emit-module-path "$modules/NoteArchive.swiftmodule" -o "$modules/libNoteArchive.dylib"
xcrun swiftc "${options[@]}" -emit-module -emit-library -module-name LocalStorage ios/Sources/LocalStorage/*.swift -emit-module-path "$modules/LocalStorage.swiftmodule" -o "$modules/libLocalStorage.dylib"
xcrun swiftc "${options[@]}" -enable-testing -emit-module -emit-library -module-name DocumentStore -lNoteArchive -lLocalStorage ios/Sources/DocumentStore/*.swift -emit-module-path "$modules/DocumentStore.swiftmodule" -o "$modules/libDocumentStore.dylib"
xcrun swiftc "${options[@]}" -parse-as-library -F "$framework" -framework XNotesCore -lc++ -lNoteArchive -lLocalStorage -lDocumentStore probes/ios/DocumentStoreMain.swift -o tmp/ios-document-store-probe
directory="$PWD/tmp/ci/document-recovery-${TEST_CASE_NAME:-default}"
set +e
xcrun simctl spawn "$1" "$PWD/tmp/ios-document-store-probe" prepare "$directory"
status=$?
set -e
test "$status" -eq 23
xcrun simctl spawn "$1" "$PWD/tmp/ios-document-store-probe" recover "$directory"
for scenario in published abandoned; do
  pdf_directory="$PWD/tmp/ci/pdf-publication-${TEST_CASE_NAME:-default}-$scenario"
  set +e
  xcrun simctl spawn "$1" "$PWD/tmp/ios-document-store-probe" "pdf-prepare-$scenario" "$pdf_directory"
  status=$?
  set -e
  test "$status" -eq 24
  xcrun simctl spawn "$1" "$PWD/tmp/ios-document-store-probe" "pdf-recover-$scenario" "$pdf_directory"
done
