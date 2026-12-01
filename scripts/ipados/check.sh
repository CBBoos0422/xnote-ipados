#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
. scripts/ipados/apple-architecture.sh
mkdir -p tmp
ruby scripts/ipados/audit-portability.rb > tmp/ipados-portability.json
status=0
case "${1:-}" in
  '') swift test --package-path ios --scratch-path tmp/ipados-swift-build --disable-sandbox || status=$? ;;
  --app-only) ;; # CI 在独立、必需的 swift-unit job 运行单测。
  *) echo "Unknown check mode: $1" >&2; exit 2 ;;
esac
# 单测失败仍收集应用编译证据，但整个检查必须保留失败状态。
xcodebuild -project ios/XNotes.xcodeproj -scheme XNotes -sdk iphonesimulator \
  -configuration Debug -derivedDataPath tmp/ipados-derived CODE_SIGNING_ALLOWED=NO "ARCHS=$SIMULATOR_ARCH" ONLY_ACTIVE_ARCH=YES build || status=$?
exit "$status"
