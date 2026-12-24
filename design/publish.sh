#!/bin/bash
# 把 dist/ 里的安装包发布到 desk-hub 下载目录（本机构建后上传；服务器上不编译）。
#
#   design/publish.sh mac       # dist/NewDesk-<ver>-arm64.dmg / .pkg
#   design/publish.sh android   # flutter/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
#
# 每个文件：先在 /opt/backups/desk-dl-<时间> 备份线上旧文件 → 上传到临时目录 → 服务器上核对 SHA-256 →
# 写 <文件>.sha256 与 <文件>.build（构建号取自 flutter/pubspec.yaml 的 +N；客户端据此提示升级）→ 原子替换。
set -euo pipefail
cd "$(dirname "$0")/.."

HOST="${DEPLOY_HOST:-root@117.72.10.198}"
DL=/opt/desk-hub/dl
VER_LINE="$(grep -E '^version: ' flutter/pubspec.yaml | head -1)"
VER="${VER_LINE#version: }"; VER="${VER%%+*}"
BUILD="${VER_LINE##*+}"
[[ "$BUILD" =~ ^[0-9]+$ ]] || { echo "pubspec 里没有构建号（version: x.y.z+N）" >&2; exit 1; }

case "${1:-}" in
  mac)
    files=("dist/NewDesk-$VER-arm64.dmg" "dist/NewDesk-$VER-arm64.pkg")
    M="$(mktemp -d)"
    hdiutil attach -nobrowse -readonly -quiet -mountpoint "$M" "${files[0]}"
    got="$(defaults read "$M/NewDesk.app/Contents/Info.plist" CFBundleVersion)"
    hdiutil detach -quiet "$M"
    [ "$got" = "$BUILD" ] || { echo "dmg 里的构建号是 $got，pubspec 是 $BUILD：先重新编译打包" >&2; exit 1; }
    ;;
  android)
    src=flutter/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
    mkdir -p dist
    cp "$src" "dist/NewDesk-$VER-arm64.apk"
    files=("dist/NewDesk-$VER-arm64.apk")
    ;;
  *) echo "用法：$0 mac|android" >&2; exit 2 ;;
esac

TS="$(date +%Y%m%d-%H%M%S)"
names=()
for f in "${files[@]}"; do
  [ -f "$f" ] || { echo "缺少 $f" >&2; exit 1; }
  shasum -a 256 "$f" | cut -d' ' -f1 > "$f.sha256"
  echo "$BUILD" > "$f.build"
  names+=("$(basename "$f")")
done

ssh "$HOST" "set -e; mkdir -p /opt/backups/desk-dl-$TS $DL/.upload-tmp
  for n in ${names[*]}; do for x in \"\$n\" \"\$n.sha256\" \"\$n.build\"; do [ -f $DL/\$x ] && cp -a $DL/\$x /opt/backups/desk-dl-$TS/ || true; done; done"
for f in "${files[@]}"; do scp -q "$f" "$f.sha256" "$f.build" "$HOST:$DL/.upload-tmp/"; done
ssh "$HOST" "set -e; cd $DL/.upload-tmp
  for n in ${names[*]}; do [ \"\$(sha256sum \$n | cut -d' ' -f1)\" = \"\$(cut -d' ' -f1 \$n.sha256)\" ] || { echo \"校验失败 \$n\"; exit 1; }; done
  for n in ${names[*]}; do mv -f \$n ../; mv -f \$n.sha256 ../; mv -f \$n.build ../; done
  cd .. && rmdir .upload-tmp"
echo "已发布 ${names[*]}：$VER ($BUILD)，旧文件备份在 /opt/backups/desk-dl-$TS"
