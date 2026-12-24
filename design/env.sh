# NewDesk 本机编译环境（每条命令前 source）
# Flutter 归 mise 管（~/.config/mise/conf.d/mobile.toml），固定 3.44.9
export FLUTTER_HOME="$(mise where flutter@3.44.9)"
export PATH="$(brew --prefix gnu-sed)/libexec/gnubin:$FLUTTER_HOME/bin:$HOME/.cargo/bin:$PATH"
export VCPKG_ROOT="$HOME/project/tools/vcpkg"
export MACOSX_DEPLOYMENT_TARGET=12.3
export LLVM_CONFIG_PATH="$(brew --prefix llvm)/bin/llvm-config"
export LIBCLANG_PATH="$(brew --prefix llvm)/lib"
