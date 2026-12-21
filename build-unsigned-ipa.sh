#!/usr/bin/env bash
# 在 macOS 上编出「未签名 ipa」：给 LiveContainer 直接装，或给 Sideloadly/AltStore 重签。
# 用法：bash build-unsigned-ipa.sh     产物：build/ipa/Reader-unsigned.ipa
set -euo pipefail
cd "$(dirname "$0")"

if command -v xcodegen >/dev/null 2>&1; then
  XCODEGEN="xcodegen"
elif [ -x /opt/homebrew/bin/xcodegen ]; then
  XCODEGEN="/opt/homebrew/bin/xcodegen"
elif [ -x /usr/local/bin/xcodegen ]; then
  XCODEGEN="/usr/local/bin/xcodegen"
else
  echo "缺少 xcodegen，先安装：brew install xcodegen" >&2
  exit 1
fi

# 有源页面就顺手同步一次（iOS/ 与 网页版/ 平级时）
if [ -f "../网页版/epub分支/reader-prototype.html" ] && command -v python3 >/dev/null 2>&1; then
  python3 sync_page.py
fi

"$XCODEGEN" generate

xcodebuild \
  -project Reader.xcodeproj \
  -scheme Reader \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build

APP="build/Build/Products/Release-iphoneos/Reader.app"
if [ ! -d "$APP" ]; then
  echo "构建产物不存在：$APP" >&2
  exit 1
fi

rm -rf build/ipa
mkdir -p build/ipa/Payload
cp -R "$APP" build/ipa/Payload/
( cd build/ipa && zip -qry Reader-unsigned.ipa Payload )
echo "OK: $(pwd)/build/ipa/Reader-unsigned.ipa"
