#!/bin/bash
# NewDesk macOS 本机编译。服务器地址在这里，公钥从本机已有的 RustDesk 配置里现读（不写进仓库）。
set -euo pipefail
cd "$(dirname "$0")/.."
source design/env.sh
K=$(grep -E '^\s*key = ' "$HOME/Library/Preferences/com.carriez.RustDesk/RustDesk2.toml" | head -1 | sed -E "s/^\s*key = '?\"?([^'\"]*)'?\"?.*/\1/")
[ ${#K} -gt 20 ] || { echo "没读到服务器公钥" >&2; exit 1; }
export NEWDESK_KEY="$K" NEWDESK_RENDEZVOUS=desk.niuwancheng.cn:8002 NEWDESK_RELAY=desk.niuwancheng.cn:8003 NEWDESK_API=https://desk.niuwancheng.cn
export NEWDESK_ICE=stun:desk.niuwancheng.cn:8007
./build.py --flutter --hwcodec --unix-file-copy-paste
