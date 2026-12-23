#!/bin/bash
# 把已编好的 NewDesk.app 打成 .pkg 安装器（标准安装向导）和 .dmg。用法：design/package-mac.sh [输出目录]
set -euo pipefail
cd "$(dirname "$0")/.."
APP=flutter/build/macos/Build/Products/Release/NewDesk.app
[ -d "$APP" ] || { echo "先运行 design/build-mac.sh" >&2; exit 1; }
VER=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")
OUT=${1:-dist}; mkdir -p "$OUT"; WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/root"; ditto "$APP" "$WORK/root/NewDesk.app"
# 重新签名：整包统一签名，去掉 Xcode 开发签名带的 get-task-allow 与 hardened runtime。
# 有本机固定签名证书（~/.newdesk/signing.keychain-db，自签名，仅用于让签名身份跨版本不变）就用它：
# 这样 macOS 的「屏幕录制 / 辅助功能」授权在升级后仍然有效；没有就退回 ad-hoc（每次升级要重新授权）。
ENT=flutter/macos/Runner/Release.entitlements
KC="$HOME/.newdesk/signing.keychain-db"; KCP="$HOME/.newdesk/signing-keychain.pass"
SIGN_ID=-; SIGN_ARGS=()
if [ -f "$KC" ] && [ -f "$KCP" ]; then
  security unlock-keychain -p "$(cat "$KCP")" "$KC"
  SIGN_ID=$(security find-identity -p codesigning "$KC" | awk '/"NewDesk Signing"/{print $2; exit}')
  SIGN_ARGS=(--keychain "$KC")
fi
R="$WORK/root/NewDesk.app/Contents"
if [ "$SIGN_ID" = "-" ]; then
  codesign --force --deep --sign - --entitlements "$ENT" --timestamp=none "$WORK/root/NewDesk.app"
else
  # 由内向外：先框架和动态库，再辅助程序，最后主程序（带固定的 designated requirement）
  find "$R/Frameworks" -maxdepth 1 \( -name '*.framework' -o -name '*.dylib' \) -print0 |
    xargs -0 -n1 codesign --force "${SIGN_ARGS[@]}" --sign "$SIGN_ID" --timestamp=none
  for f in "$R"/MacOS/*; do [ "$(basename "$f")" = NewDesk ] || codesign --force "${SIGN_ARGS[@]}" --sign "$SIGN_ID" --timestamp=none "$f"; done
  codesign --force "${SIGN_ARGS[@]}" --sign "$SIGN_ID" --timestamp=none --entitlements "$ENT" \
    -r="designated => identifier \"cn.niuwancheng.newdesk\" and certificate leaf = H\"$SIGN_ID\"" "$WORK/root/NewDesk.app"
fi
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
