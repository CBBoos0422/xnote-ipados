#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
source_sha="$(git rev-parse HEAD)"
build_number="${GITHUB_RUN_NUMBER:-1}"
[[ "$build_number" =~ ^[1-9][0-9]*$ ]]
test -f tmp/shared-core-build/bin/iosArm64/debugFramework/XNotesCore.framework/XNotesCore
mkdir -p tmp/device-package tmp/ci

# 使用已经验证的 Debug 配置，但不编译 XNOTES_UI_TESTING 入口；签名只在用户的 Windows 进行。
xcodebuild -project ios/XNotes.xcodeproj -scheme XNotes -configuration Debug \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath tmp/ipados-device-package \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  'SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG' CURRENT_PROJECT_VERSION="$build_number" \
  INFOPLIST_KEY_CFBundleDisplayName='XNotes Preview' build

app="$PWD/tmp/ipados-device-package/Build/Products/Debug-iphoneos/XNotes.app"
test -d "$app"
test "$(xcrun lipo -archs "$app/XNotes")" = arm64
xcrun vtool -show-build "$app/XNotes" | tee tmp/ci/device-mach-o.txt
grep -q 'platform IOS$' tmp/ci/device-mach-o.txt
# 每次采用全新暂存目录，不复用上次 Payload，也不删除其他编译产物。
stage="$(mktemp -d "$PWD/tmp/device-stage.XXXXXX")"
mkdir "$stage/Payload"
ditto "$app" "$stage/Payload/XNotes.app"
# Xcode 自动 Info.plist 不接受任意自定义 INFOPLIST_KEY；在尚未签名的暂存副本显式写入。
python3 - "$stage/Payload/XNotes.app/Info.plist" "$source_sha" <<'PY'
import pathlib, plistlib, sys
path = pathlib.Path(sys.argv[1])
info = plistlib.loads(path.read_bytes())
info['XNotesSourceRevision'] = sys.argv[2]
path.write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
PY
ipa="$PWD/tmp/device-package/XNotes-iPad-${source_sha:0:8}-unsigned.ipa"
test ! -e "$ipa"
(cd "$stage" && /usr/bin/zip -qry "$ipa" Payload)
python3 scripts/ipados/verify-device-package.py "$ipa" "$source_sha" "$build_number"
(
  cd tmp/device-package
  shasum -a 256 "$(basename "$ipa")" > SHA256SUMS.txt
)
python3 - "$source_sha" "$build_number" "$ipa" <<'PY'
import json, os, pathlib, subprocess, sys
data = dict(source_sha=sys.argv[1], build_number=sys.argv[2], ipa=pathlib.Path(sys.argv[3]).name,
            bundle_id='com.xnotes.ipados.probe', configuration='Debug', architecture='arm64',
            minimum_ipados='15.6', ui_test_hooks=False, signing='unsigned; sign locally before installation',
            workflow_run=os.environ.get('GITHUB_RUN_ID'),
            xcode=subprocess.check_output(['xcodebuild', '-version'], text=True).strip())
pathlib.Path('tmp/device-package/build-info.json').write_text(json.dumps(data, indent=2) + '\n')
PY
cat > tmp/device-package/INSTALL.txt <<'EOF'
XNotes Preview — iPad device test build

This ARM64 IPA is unsigned. It cannot be installed by tapping the file on iPad.
Sign/install with your own Apple account using Sideloadly on Windows, then enable
Developer Mode and trust your developer profile on the iPad as prompted.
Keep the same Apple account and bundle identifier for later updates. Back up notes
with Export library backup (.xnotebook); do not uninstall to refresh signing.

Free signing normally expires after 7 days. Refresh through the signing tool.
No Apple credentials, provisioning profiles or private keys are included.
This Debug build excludes automated UI test hooks. Real device tests remain required.
EOF
