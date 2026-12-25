#!/bin/zsh
# 测试、构建通用版本并打包 DMG。产物：dist/MacPilot.dmg
# 可选环境变量：
#   VERSION=1.2.3  覆盖版本号
#   TEAM_ID=XXXX   使用自己的 Developer ID 证书
#   ADHOC=1        不使用开发者证书（临时签名，特权助手不可用）
set -euo pipefail
cd "${0:A:h}/.."

overrides=()
[[ -n "${VERSION:-}" ]] && overrides+=("MARKETING_VERSION=$VERSION")
[[ -n "${TEAM_ID:-}" ]] && overrides+=("DEVELOPMENT_TEAM=$TEAM_ID")
[[ "${ADHOC:-0}" == 1 ]] && overrides+=("CODE_SIGN_IDENTITY=-" "DEVELOPMENT_TEAM=")

xcodegen generate --quiet
xcodebuild -project MacPilot.xcodeproj -scheme MacPilot -derivedDataPath build \
  -destination "platform=macOS" -quiet test "${overrides[@]}"
xcodebuild -project MacPilot.xcodeproj -scheme MacPilot -configuration Release -derivedDataPath build \
  -destination "generic/platform=macOS" -quiet build "${overrides[@]}"

APP=build/Build/Products/Release/MacPilot.app
codesign --verify --deep --strict "$APP"

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/MacPilot.app"
ln -s /Applications "$STAGE/Applications"
mkdir -p dist
hdiutil create -quiet -volname MacPilot -srcfolder "$STAGE" -ov -format UDZO dist/MacPilot.dmg
echo "完成：$PWD/dist/MacPilot.dmg"
