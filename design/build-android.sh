#!/bin/bash
# NewDesk 安卓 arm64-v8a release APK 本机编译（照 CI build-rustdesk-android 的步骤）。
# 服务器地址在这里，公钥从本机已有的 RustDesk 配置里现读（不写进仓库、不打印）。
# 签名：android/key.properties，或 $NEWDESK_ANDROID_SIGNING（默认 ~/.newdesk/android-signing.properties），
#       都没有时 gradle 不配 release 签名（见 flutter/android/app/build.gradle）。
#
# 可选环境变量：
#   ANDROID_HOME        默认 ~/Library/Android/sdk
#   ANDROID_NDK_HOME    默认 $ANDROID_HOME/ndk/28.2.13676358（CI 用 r28c）
#   CARGO_TARGET_DIR    cargo 产物目录，默认仓库内 target/（不要和 macOS 编译共用：工具链不同、互相加锁）
#   RUST_TOOLCHAIN      默认 1.75（同 CI）
#   SKIP_VCPKG=1        已装好依赖时跳过 vcpkg
#   SKIP_RUST=1         只重打 APK，复用已拷进 jniLibs 的 so
#   NEWDESK_CN_MIRROR=1 国内网络：Flutter 引擎走 storage.flutter-io.cn，maven 走阿里云镜像
#                       （独立 GRADLE_USER_HOME=target/gradle-home，下载缓存和 wrapper 软链回 ~/.gradle）
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$(pwd)
source design/env.sh
# env.sh 是给 macOS 编译用的，安卓交叉编译不需要部署目标
unset MACOSX_DEPLOYMENT_TARGET
# 本机没有系统 JDK，用 vfox 的 JDK（Gradle 8.11 / AGP 8.10 需要 17+）
export JAVA_HOME="${JAVA_HOME:-$(cd "$HOME/.vfox/sdks/java" && pwd -P)}"
export PATH="$JAVA_HOME/bin:$PATH"

export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
# 外部环境里的 ANDROID_NDK_HOME 可能指向已删除的版本，不存在就改用 28.2
[ -d "${ANDROID_NDK_HOME:-}" ] || ANDROID_NDK_HOME="$ANDROID_HOME/ndk/28.2.13676358"
export ANDROID_NDK_HOME
export ANDROID_NDK_ROOT="$ANDROID_NDK_HOME"
RUST_TOOLCHAIN="${RUST_TOOLCHAIN:-1.75}"
TARGET=aarch64-linux-android
ABI=arm64-v8a
TRIPLET=arm64-android
TARGET_DIR="${CARGO_TARGET_DIR:-$ROOT/target}"
t0=$(date +%s)
step() { echo "== [$(( $(date +%s) - t0 ))s] $*"; }

K=$(grep -E '^\s*key = ' "$HOME/Library/Preferences/com.carriez.RustDesk/RustDesk2.toml" | head -1 | sed -E "s/^\s*key = '?\"?([^'\"]*)'?\"?.*/\1/")
[ ${#K} -gt 20 ] || { echo "没读到服务器公钥" >&2; exit 1; }
export NEWDESK_KEY="$K" NEWDESK_RENDEZVOUS=desk.niuwancheng.cn:8002 NEWDESK_RELAY=desk.niuwancheng.cn:8003 NEWDESK_API=https://desk.niuwancheng.cn
unset K

# 1. vcpkg 依赖（--clean-after-build 会连 downloads 一起清，重跑时会重新下载源码包）。装到独立的 installed-android，避免 manifest 安装时动到 installed/ 里 macOS 的 arm64-osx；
#    hwcodec 的 build.rs 只认 $VCPKG_ROOT/installed/<triplet>，所以再软链过去。
if [ "${SKIP_VCPKG:-}" != 1 ]; then
  step "vcpkg install --triplet $TRIPLET"
  "$VCPKG_ROOT/vcpkg" install --triplet "$TRIPLET" \
    --x-install-root="$VCPKG_ROOT/installed-android" --clean-after-build
fi
mkdir -p "$VCPKG_ROOT/installed"
ln -sfn "$VCPKG_ROOT/installed-android/$TRIPLET" "$VCPKG_ROOT/installed/$TRIPLET"
export VCPKG_INSTALLED_ROOT="$VCPKG_ROOT/installed-android"

# 2. Rust 动态库
JNI="flutter/android/app/src/main/jniLibs/$ABI"
if [ "${SKIP_RUST:-}" != 1 ]; then
  step "cargo ndk build ($RUST_TOOLCHAIN, $TARGET)"
  rustup target add --toolchain "$RUST_TOOLCHAIN" "$TARGET" >/dev/null
  # bindgen 用的是 Homebrew 的 libclang（NDK 自带的是 x86_64，arm64 进程加载不了），要显式给 NDK sysroot
  # libsodium-sys 用 ./configure 从源码编译，不读 cargo-ndk 设的 AR_<target>；不给 AR 会落到 macOS 的 ar，
  # 生成空的 libsodium.a（链接时报 crypto_sign_ed25519_open 未定义）。llvm-ar 对宿主 Mach-O 也能用。
  # 不用 ~/.cargo/config.toml 里的 sccache：它会把首次编出的空 libsodium.a 连同 rlib 一起缓存复用
  export RUSTC_WRAPPER= CARGO_BUILD_RUSTC_WRAPPER=
  export AR="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/darwin-x86_64/bin/llvm-ar"
  export RANLIB="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/darwin-x86_64/bin/llvm-ranlib"
  export BINDGEN_EXTRA_CLANG_ARGS_aarch64_linux_android="--target=$TARGET --sysroot=$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/darwin-x86_64/sysroot"
  cargo "+$RUST_TOOLCHAIN" ndk --platform 21 --target "$TARGET" build --locked --release --features flutter,hwcodec
  mkdir -p "$JNI"
  cp "$TARGET_DIR/$TARGET/release/liblibrustdesk.so" "$JNI/librustdesk.so"
  cp "$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/darwin-x86_64/sysroot/usr/lib/$TARGET/libc++_shared.so" "$JNI/"
fi
[ -f "$JNI/librustdesk.so" ] || { echo "缺少 $JNI/librustdesk.so" >&2; exit 1; }

# 3. APK
# gradle 默认用 `cargo metadata` 找 rustls-platform-verifier 的 maven 目录，它会拉取所有平台的 git 依赖
# （wezterm 及其子模块），网络慢时卡很久；这里按 Cargo.lock 的版本直接在 cargo 注册表里找。
RPV=$(awk '/^name = "rustls-platform-verifier-android"/{getline; gsub(/version = |"/,""); print; exit}' Cargo.lock)
RPV_DIR=$(ls -d "${CARGO_HOME:-$HOME/.cargo}"/registry/src/*/"rustls-platform-verifier-android-$RPV"/maven 2>/dev/null | head -1 || true)
[ -n "$RPV_DIR" ] && export RUSTLS_PLATFORM_VERIFIER_MAVEN_DIR="$RPV_DIR"
if [ "${NEWDESK_CN_MIRROR:-}" = 1 ]; then
  export FLUTTER_STORAGE_BASE_URL="${FLUTTER_STORAGE_BASE_URL:-https://storage.flutter-io.cn}"
  export GRADLE_USER_HOME="$ROOT/target/gradle-home"
  mkdir -p "$GRADLE_USER_HOME/init.d" "$GRADLE_USER_HOME/caches" "$HOME/.gradle/caches/modules-2" "$HOME/.gradle/wrapper"
  ln -sfn "$HOME/.gradle/wrapper" "$GRADLE_USER_HOME/wrapper"
  ln -sfn "$HOME/.gradle/caches/modules-2" "$GRADLE_USER_HOME/caches/modules-2"
  cp design/gradle/cn-mirror.init.gradle "$GRADLE_USER_HOME/init.d/"
fi
step "flutter build apk --release (android-arm64)"
cd flutter
flutter pub get --enforce-lockfile
# Flutter 3.29 起删除了 v1 插件接口 PluginRegistry.Registrar。uni_links（RustDesk 的 git 分支，无新版）
# 还留着只给 v1 用的静态 registerWith，安卓编译会报找不到符号；v2 走 onAttachedToEngine，删掉它不影响功能。
python3 - <<'PY'
import glob, os, re
for f in glob.glob(os.path.expanduser("~/.pub-cache/git/uni_links-*/uni_links/android/src/main/java/name/avioli/unilinks/UniLinksPlugin.java")):
    s = open(f).read()
    n = re.sub(r"\n    /\*\* Plugin registration\. \*/\n    public static void registerWith\(@NonNull PluginRegistry\.Registrar registrar\) \{.*?\n    \}\n", "\n", s, flags=re.S)
    if n != s:
        open(f, "w").write(n); print("patched", os.path.basename(f))
PY
flutter build apk --release --target-platform android-arm64 --split-per-abi
APK="$ROOT/flutter/build/app/outputs/flutter-apk/app-$ABI-release.apk"
step "完成：$APK"
ls -lh "$APK"
shasum -a 256 "$APK"
