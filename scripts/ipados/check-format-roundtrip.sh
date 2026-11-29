#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${1:?Pass a booted simulator UUID}"
classpath="$(node -e 'const fs=require("node:fs"),p=require("node:path"); process.stdout.write(fs.readFileSync("tmp/format-oracle/classpath.txt","utf8").trim().split("\n").map(f=>p.resolve("tmp/format-oracle",f)).join(p.delimiter))')"
output="$PWD/tmp/ci/format-roundtrip-${TEST_CASE_NAME:-default}"
mkdir -p "$output"
for fixture in "$PWD"/compatibility-tests/fixtures/*.xnote "$PWD"/compatibility-tests/fixtures/*.xcanvas; do
  previous="$fixture"
  name="$(basename "$fixture")"
  for round in 1 2; do
    ios="$output/$name.ios-$round"
    android="$output/$name.android-$round"
    xcrun simctl spawn "$1" "$PWD/tmp/shared-ios-interop" "$previous" "$ios"
    java -cp "$classpath" com.xnotes.format.FormatRoundTripOracle "$fixture" "$ios" "$android" "$round"
    previous="$android"
  done
  # 第二次 Android 写出后再由 iPad 读取，覆盖链路末端。
  xcrun simctl spawn "$1" "$PWD/tmp/shared-ios-interop" "$previous" "$output/$name.ios-reopen"
done
echo 'PASS: two iPad archive / independent Android codec rounds for all eight golden documents'
