#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
. scripts/ipados/apple-architecture.sh
: "${1:?Pass a booted iPad simulator UUID}"
udid="$1"
case_name="${TEST_CASE_NAME:-en-light-portrait}"
suite="${2:-all}"
case "$suite" in all|build|core|interaction|content|files|writing|studio|math|network|transfer) ;; *) echo "Unknown UI suite: $suite" >&2; exit 2 ;; esac
default_timeout=600
if [ "$suite" = all ]; then default_timeout=3600; fi
if [ "$suite" = writing ] || [ "$suite" = studio ]; then default_timeout=420; fi
mkdir -p tmp/ci/ui
options=(-project ios/XNotes.xcodeproj -scheme XNotes -destination "platform=iOS Simulator,id=$udid" -configuration Debug -derivedDataPath tmp/ipados-ui CODE_SIGNING_ALLOWED=NO "ARCHS=$SIMULATOR_ARCH" ONLY_ACTIVE_ARCH=YES 'SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG XNOTES_UI_TESTING' -parallel-testing-enabled NO)
if [ "$suite" = writing ] || [ "$suite" = studio ]; then
  # 用例仍限 240 秒；进程另留启动与 xcresult 收尾时间，避免已通过的用例被归档开销中断。
  options+=(-test-timeouts-enabled YES -default-test-execution-time-allowance 240 -maximum-test-execution-time-allowance 240)
fi
if [ "$suite" = all ] || [ "$suite" = build ]; then
  xcodebuild "${options[@]}" build-for-testing
fi
if [ "$suite" = build ]; then exit 0; fi
node scripts/ci/ui-suites.mjs --check
if [ "$suite" != all ]; then
  selected="$(node scripts/ci/ui-suites.mjs "$suite")"
  while IFS= read -r option; do options+=("$option"); done <<< "$selected"
  case_name="$case_name-$suite"
fi
# 只修复当前 Actions 作业创建的模拟器。原用例已经失败，不重试、不清空应用数据。
recovery=tmp/ci/ui/recover-device
canvas_pid=
capture_failed=0
if [ "${XNOTES_CI_DEVICE:-}" = "$udid" ] && [ -f "$recovery" ] && [ "$(cat "$recovery")" = "$udid" ]; then
  echo "Previous suite timed out. Restarting $udid before $suite."
  node scripts/ci/run-bounded.mjs 20 xcrun simctl shutdown "$udid" || echo "Shutdown incomplete. Checking boot status."
  node scripts/ci/run-bounded.mjs 60 xcrun simctl bootstatus "$udid" -b
  : > "$recovery"
fi
xcrun simctl ui "$udid" appearance "${TEST_APPEARANCE:-light}"
capture_host() {
  { date -u; df -h .; vm_stat; ps -axo rss,pcpu,comm | sort -nr | head -15; } >> "tmp/ci/ui/$case_name-host.log" 2>&1 || true
}
if [ "${XNOTES_CI_DEVICE:-}" = "$udid" ]; then
  capture_host
  # xcresult 在强制中断后可能没有元数据，另存应用已有的测试画布日志。
  xcrun simctl spawn "$udid" log stream --style compact --level debug --predicate 'process == "XNotes" AND eventMessage BEGINSWITH "Canvas "' > "tmp/ci/ui/$case_name-canvas.log" 2>&1 &
  canvas_pid=$!
fi
xcrun simctl io "$udid" recordVideo --codec=h264 "tmp/ci/ui/$case_name.mp4" > "tmp/ci/ui/$case_name-video.log" 2>&1 &
video_pid=$!
finish_video() {
  kill -INT "$video_pid" 2>/dev/null || true
  if [ -n "${canvas_pid:-}" ]; then kill -TERM "$canvas_pid" 2>/dev/null || true; fi
  # 只等待本脚本启动的录像与日志进程，避免模拟器卡死时丢掉主测试退出码。
  for pid in "$video_pid" ${canvas_pid:-}; do
    for ((i=0; i<10; i++)); do
      kill -0 "$pid" 2>/dev/null || break
      sleep 1
    done
    if kill -0 "$pid" 2>/dev/null; then
      echo "Capture process $pid did not finish" >&2
      kill -KILL "$pid" 2>/dev/null || true
      capture_failed=1
    fi
    wait "$pid" 2>/dev/null || true
  done
}
trap finish_video EXIT
set +e
# 内部期限短于 Actions 步骤期限，为中断、录像收尾和失败证据导出预留时间。
TEST_RUNNER_TEST_LANGUAGE="${TEST_LANGUAGE:-en}" TEST_RUNNER_TEST_ORIENTATION="${TEST_ORIENTATION:-portrait}" node scripts/ci/run-bounded.mjs "${UI_TEST_TIMEOUT_SECONDS:-$default_timeout}" xcodebuild "${options[@]}" -resultBundlePath "tmp/ci/ui/$case_name.xcresult" test-without-building
test_status=$?
set -e
if [ "${XNOTES_CI_DEVICE:-}" = "$udid" ]; then
  if [ "$test_status" = 124 ]; then echo "$udid" > "$recovery"; fi
  capture_host
fi
finish_video
trap - EXIT
export_status=0
if [ -d "tmp/ci/ui/$case_name.xcresult" ]; then
  xcrun xcresulttool export attachments --path "tmp/ci/ui/$case_name.xcresult" --output-path "tmp/ci/ui/$case_name-attachments" || export_status=$?
fi
# 不让中断产生的不完整结果包（例如 xcresulttool 64）覆盖原始超时 124 或测试失败。
# 测试通过但证据导出失败仍然失败，不能把缺少截图当成成功。
if [ "$test_status" -ne 0 ]; then exit "$test_status"; fi
if [ "$export_status" -ne 0 ]; then exit "$export_status"; fi
if [ "${capture_failed:-0}" -ne 0 ]; then exit 1; fi
test -s "tmp/ci/ui/$case_name.mp4"
node --input-type=module - "$case_name" "$suite" <<'NODE'
import fs from 'node:fs';
import path from 'node:path';
import {uiSuites} from './scripts/ci/ui-suites.mjs';
const directory = path.join('tmp/ci/ui', `${process.argv[2]}-attachments`);
const tests = JSON.parse(fs.readFileSync(path.join(directory, 'manifest.json'), 'utf8'));
const attachments = tests.flatMap(test => test.attachments);
const expected = process.argv[3] === 'all' ? Object.values(uiSuites).flatMap(suite => suite.screenshots) : uiSuites[process.argv[3]].screenshots;
for (const name of expected) {
  const attachment = attachments.find(item => item.suggestedHumanReadableName.startsWith(name));
  if (!attachment || attachment.isAssociatedWithFailure || fs.statSync(path.join(directory, attachment.exportedFileName)).size < 8) {
    throw new Error(`Missing successful UI screenshot: ${name}`);
  }
}
console.log('PASS: navigation, PDF and relaunch screenshots were exported');
NODE
