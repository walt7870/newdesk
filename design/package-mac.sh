#!/bin/bash
# 把已编好的 NewDesk.app 打成 .pkg 安装器（标准安装向导）和 .dmg。用法：design/package-mac.sh [输出目录]
set -euo pipefail
cd "$(dirname "$0")/.."
APP=flutter/build/macos/Build/Products/Release/NewDesk.app
[ -d "$APP" ] || { echo "先运行 design/build-mac.sh" >&2; exit 1; }
VER=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")
OUT=${1:-dist}; mkdir -p "$OUT"; WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/root"; ditto "$APP" "$WORK/root/NewDesk.app"
# 重新做一次干净的 ad-hoc 签名：去掉 Xcode 开发签名带的 get-task-allow 和 hardened runtime，
# 整个包内所有代码签名一致，避免别的 Mac 上因签名/库校验不一致而启动即退出。
codesign --force --deep --sign - --entitlements flutter/macos/Runner/Release.entitlements --timestamp=none "$WORK/root/NewDesk.app"
codesign --verify --deep --strict "$WORK/root/NewDesk.app"
APP="$WORK/root/NewDesk.app"
pkgbuild --analyze --root "$WORK/root" "$WORK/comp.plist" >/dev/null
/usr/libexec/PlistBuddy -c 'Set :0:BundleIsRelocatable false' "$WORK/comp.plist" 2>/dev/null || /usr/libexec/PlistBuddy -c 'Add :0:BundleIsRelocatable bool false' "$WORK/comp.plist"
pkgbuild --root "$WORK/root" --component-plist "$WORK/comp.plist" --install-location /Applications \
  --identifier cn.niuwancheng.newdesk --version "$VER" --scripts design/pkg/scripts "$WORK/newdesk-component.pkg" >/dev/null
sed "s/__VERSION__/$VER/" design/pkg/distribution.xml > "$WORK/distribution.xml"
productbuild --distribution "$WORK/distribution.xml" --resources design/pkg/resources --package-path "$WORK" "$OUT/NewDesk-$VER-arm64.pkg" >/dev/null
rm -f "$OUT/NewDesk-$VER-arm64.dmg"
create-dmg --skip-jenkins --volname NewDesk --icon-size 100 --icon NewDesk.app 170 170 --hide-extension NewDesk.app --app-drop-link 470 170 "$OUT/NewDesk-$VER-arm64.dmg" "$APP" >/dev/null
for f in "$OUT/NewDesk-$VER-arm64.pkg" "$OUT/NewDesk-$VER-arm64.dmg"; do shasum -a 256 "$f" | awk '{print $1}' > "$f.sha256"; done
ls -la "$OUT"
