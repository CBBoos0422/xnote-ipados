#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p tmp/ci
. scripts/ipados/apple-architecture.sh
test -d "$DEVELOPER_DIR"
if [ -n "${GITHUB_ENV:-}" ]; then
  printf 'SIMULATOR_ARCH=%s\nKOTLIN_SIM_TARGET=%s\n' "$SIMULATOR_ARCH" "$KOTLIN_SIM_TARGET" >> "$GITHUB_ENV"
fi
{
  git rev-parse HEAD
  printf 'ImageOS=%s ImageVersion=%s\n' "${ImageOS:-local}" "${ImageVersion:-local}"
  sw_vers
  uname -m
  printf 'Simulator=%s Kotlin=%s Device=iosArm64\n' "$SIMULATOR_ARCH" "$KOTLIN_SIM_TARGET"
  xcodebuild -version
  xcrun swift --version
  xcodebuild -showsdks
} 2>&1 | tee tmp/ci/environment.log
