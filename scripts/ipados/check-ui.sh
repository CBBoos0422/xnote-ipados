#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
. scripts/ipados/apple-architecture.sh
: "${1:?Pass a booted iPad simulator UUID}"
udid="$1"
case_name="${TEST_CASE_NAME:-en-light-portrait}"
mkdir -p tmp/ci/ui
options=(-project ios/XNotes.xcodeproj -scheme XNotes -destination "platform=iOS Simulator,id=$udid" -configuration Debug -derivedDataPath tmp/ipados-ui CODE_SIGNING_ALLOWED=NO "ARCHS=$SIMULATOR_ARCH" ONLY_ACTIVE_ARCH=YES 'SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG XNOTES_UI_TESTING' -parallel-testing-enabled NO)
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
node - "$case_name" <<'NODE'
const fs = require('node:fs');
const path = require('node:path');
const directory = path.join('tmp/ci/ui', `${process.argv[2]}-attachments`);
const tests = JSON.parse(fs.readFileSync(path.join(directory, 'manifest.json'), 'utf8'));
const attachments = tests.flatMap(test => test.attachments);
for (const name of ['01-input_', '02-pdf-empty_', '03-relaunch_', '01-document-created_', '02-document-saved_', '03-document-reopened_', '04-background-save-reopened_', '05-page-history-reopened_', '06-paged-ink-reopened_', '07-workspace-home_', '08-workspace-floating-tools_', '09-workspace-sidebar_', '10-workspace-rotated_', '11-pdf-ink-portable_', '12-canvas-layers_', '13-brush-lasso_', '14-pdf-pages-recovered_', '15-page-management_', '16-library-management_']) {
  const attachment = attachments.find(item => item.suggestedHumanReadableName.startsWith(name));
  if (!attachment || attachment.isAssociatedWithFailure || fs.statSync(path.join(directory, attachment.exportedFileName)).size < 8) {
    throw new Error(`Missing successful UI screenshot: ${name}`);
  }
}
console.log('PASS: navigation, PDF and relaunch screenshots were exported');
NODE
