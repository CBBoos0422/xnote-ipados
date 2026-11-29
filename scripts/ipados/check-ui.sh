#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${1:?Pass a booted iPad simulator UUID}"
udid="$1"
case_name="${TEST_CASE_NAME:-en-light-portrait}"
mkdir -p tmp/ci/ui
options=(-project ios/XNotes.xcodeproj -scheme XNotes -destination "platform=iOS Simulator,id=$udid" -configuration Debug -derivedDataPath tmp/ipados-ui CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES -parallel-testing-enabled NO)
xcodebuild "${options[@]}" build-for-testing
xcrun simctl ui "$udid" appearance "${TEST_APPEARANCE:-light}"
xcrun simctl io "$udid" recordVideo --codec=h264 "tmp/ci/ui/$case_name.mp4" > "tmp/ci/ui/$case_name-video.log" 2>&1 &
video_pid=$!
finish_video() {
  kill -INT "$video_pid" 2>/dev/null || true
  wait "$video_pid" || true
}
trap finish_video EXIT
set +e
TEST_RUNNER_TEST_LANGUAGE="${TEST_LANGUAGE:-en}" TEST_RUNNER_TEST_ORIENTATION="${TEST_ORIENTATION:-portrait}" xcodebuild "${options[@]}" -resultBundlePath "tmp/ci/ui/$case_name.xcresult" test-without-building
test_status=$?
set -e
finish_video
trap - EXIT
if [ -d "tmp/ci/ui/$case_name.xcresult" ]; then
  xcrun xcresulttool export attachments --path "tmp/ci/ui/$case_name.xcresult" --output-path "tmp/ci/ui/$case_name-attachments"
fi
test "$test_status" -eq 0
test -s "tmp/ci/ui/$case_name.mp4"
