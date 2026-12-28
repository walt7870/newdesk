#!/bin/bash
# 把 dist/ 里的安装包发布到 desk-hub 下载目录（本机构建后上传；服务器上不编译）。
#
#   design/publish.sh mac       # dist/NewDesk-<ver>-arm64.dmg / .pkg
#   design/publish.sh android   # flutter/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
#   design/publish.sh android --preview  # 实际上传、生成差分并校验，保留线上版本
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
    if [ "$#" -gt 2 ] || { [ "$#" = 2 ] && [ "$2" != --preview ]; }; then
      echo "用法：$0 android [--preview]" >&2
      exit 2
    fi
    export JAVA_HOME="${JAVA_HOME:-$(mise where java)}"
    src=flutter/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
    bt="${ANDROID_HOME:-$HOME/Library/Android/sdk}/build-tools/36.0.0"
    badging="$("$bt/aapt" dump badging "$src")"
    # Flutter 按 ABI 分包时为 arm64-v8a 增加 2000。
    expected="package: name='cn.niuwancheng.newdesk' versionCode='$((2000 + BUILD))' versionName='$VER'"
    if [[ "$badging" != "$expected"* || "$badging" != *"native-code: 'arm64-v8a'"* ]]; then
      echo "APK 包名、ABI 或版本与目标不一致，请重新构建 $VER ($BUILD)" >&2
      exit 1
    fi
    certs="$("$bt/apksigner" verify --print-certs "$src")"
    expected_cert=5c06377e1da88d15c5462d531f20a08ed36f05b8e1d824b19501f3c77bd8ccb6
    if [[ "$(awk '/certificate SHA-256 digest:/ {print $NF}' <<< "$certs")" != "$expected_cert" ]]; then
      echo "APK 与 NewDesk 正式签名不一致，无法覆盖安装" >&2
      exit 1
    fi
    name="NewDesk-$VER-arm64.apk"
    [ "$VER" = 1.5.5 ] && [ "$BUILD" -lt 1000 ] || exit 1
    digest=$(shasum -a 256 "$src" | cut -d' ' -f1)
    stage=$(ssh "$HOST" 'mktemp -d /opt/desk-hub/.android.XXXXXXXX')
    [[ "$stage" =~ ^/opt/desk-hub/\.android\.[a-zA-Z0-9]{8}$ ]] || exit 1
    trap 'ssh "$HOST" "rm -rf -- $stage" || echo "请检查临时上传目录 $stage" >&2' EXIT
    scp -q "$src" "$HOST:$stage/$name"
    preview=""
    if [ "${2:-}" = --preview ]; then preview=--preview; fi
    ssh "$HOST" "nice -n 15 python3 - $stage $BUILD $digest $preview" < design/publish-android.py
    [ -z "$preview" ] || exit 0
    mkdir -p dist
    cp "$src" "dist/$name"
    echo "$digest" > "dist/$name.sha256"
    echo "$BUILD" > "dist/$name.build"
    if [ -z "${DEPLOY_HOST:-}" ]; then
      curl -fsS --retry 2 --max-time 15 'https://desk.niuwancheng.cn/api/client-update?platform=android-arm64' |
        python3 -c 'import json, sys
info = json.load(sys.stdin)
if info.get("version") != sys.argv[1] or info.get("build") != int(sys.argv[2]):
    sys.exit("已上传，线上更新接口与目标版本不一致，请核对后再操作")' "$VER" "$BUILD"
    fi
    exit 0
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
