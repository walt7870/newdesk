# NewDesk 本机编译环境（每条命令前 source）
export FLUTTER_HOME="$HOME/.vfox/cache/flutter/v-3.44.9/flutter-3.44.9"
export PATH="$(brew --prefix gnu-sed)/libexec/gnubin:$FLUTTER_HOME/bin:$HOME/.cargo/bin:$PATH"
export VCPKG_ROOT="$HOME/project/tools/vcpkg"
export MACOSX_DEPLOYMENT_TARGET=12.3
export LLVM_CONFIG_PATH="$(brew --prefix llvm)/bin/llvm-config"
export LIBCLANG_PATH="$(brew --prefix llvm)/lib"
