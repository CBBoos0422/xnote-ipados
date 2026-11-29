#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p tmp/ci
# 探针的 Native 与模拟器目标均为 ARM64；工具链不匹配时明确失败。
test "$(uname -m)" = arm64
test -d "$DEVELOPER_DIR"
{
  git rev-parse HEAD
  printf 'ImageOS=%s ImageVersion=%s\n' "${ImageOS:-local}" "${ImageVersion:-local}"
  sw_vers
  uname -m
  xcodebuild -version
  xcrun swift --version
  xcodebuild -showsdks
} 2>&1 | tee tmp/ci/environment.log
xcrun simctl list --json > tmp/ci/simulators.json
