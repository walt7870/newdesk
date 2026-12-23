# NewDesk 品牌化说明

NewDesk 是基于 RustDesk 1.5.5 的定制客户端（AGPL-3.0）。本文记录改名、内置服务器、
关闭官方更新、图标，以及和官方 RustDesk 同时安装时的情况。

## 1. 改名的实现

### 程序名 `APP_NAME`

不修改子模块 `libs/hbb_common`，也不走官方 custom client（`custom.txt` + 官方签名）。
在 `src/common.rs` 新增：

- `NEWDESK_APP_NAME = "NewDesk"`
- `load_newdesk_config()`：把 `hbb_common::config::APP_NAME`（`RwLock<String>`）设为 `NewDesk`，
  并写入内置服务器配置（见第 2 节）。用 `std::sync::Once` 包裹，可以重复调用，只生效一次。

调用位置（都在各入口的第一行，早于任何 `Config` / `LocalConfig` 读取和日志初始化）：

| 入口 | 文件 | 覆盖的进程 |
| --- | --- | --- |
| `core_main()` 第一行 | `src/core_main.rs` | 桌面端所有进程：macOS 的 Swift `rustdesk_core_main()`、`--server`、`--tray`、`--cm`、sciter 版 `main` |
| `main()`（macOS service 二进制） | `src/service.rs` | macOS LaunchDaemon（root） |
| `main()`（flutter 特性下的 rustdesk 二进制） | `src/main.rs` | 该二进制 |
| `initialize()` 第一行 | `src/flutter_ffi.rs` | Flutter 的 `main_init`（桌面与 Android 的 Dart 侧） |
| `Java_ffi_FFI_startServer` 第一行 | `src/flutter_ffi.rs` | Android 开机自启、只有 Service 没有 Flutter 时 |
| `load_custom_client()` 第一行 | `src/common.rs` | 兜底：所有原本调用它的地方（含 Windows） |

为什么足够早：`Config`、`Config2`、`LocalConfig` 都是 `lazy_static`，第一次读取时按
`APP_NAME` 拼出文件路径并缓存；IPC 路径、日志路径也在用时按 `APP_NAME` 计算。上面这些入口
都先于 `global_init()`、`init_log()`、`load_custom_client()`，所以第一次读配置时名字已经是
NewDesk。

`ORG` 保持 `com.carriez` 不变：`src/platform/macos.rs` 里 LaunchAgent/LaunchDaemon 的路径写死为
`com.carriez.{APP_NAME}_server/_service`，和 `get_full_name()`（`ORG.APP_NAME`）必须一致。

`APP_NAME != "RustDesk"` 后 `is_custom_client()` 为 true，带来下列现成的定制客户端行为：

- 翻译里的 "RustDesk" 由 `src/lang.rs` 自动替换为 NewDesk（`powered_by_me`，即 "Powered by RustDesk"，
  这条致谢保留）；
- 桌面和移动端首页显示 "Powered by RustDesk"；
- 设置里隐藏「启动时检查更新」；
- Flutter 的 `defaultOption*` 走定制客户端的取值（例如关闭开关时显式存 `N`）；
- macOS 的 root 自动更新、Windows MSI 更新等走定制客户端分支。

### macOS

| 文件 | 改动 |
| --- | --- |
| `flutter/macos/Runner/Configs/AppInfo.xcconfig` | `PRODUCT_NAME = NewDesk`，`PRODUCT_BUNDLE_IDENTIFIER = cn.niuwancheng.newdesk` |
| `flutter/macos/Runner.xcodeproj/project.pbxproj` | target 级 `PRODUCT_BUNDLE_IDENTIFIER`（Debug/Release/Profile 三处，会覆盖 xcconfig）改为 `cn.niuwancheng.newdesk`；产物引用 `NewDesk.app` |
| `flutter/macos/Runner.xcodeproj/xcshareddata/xcschemes/Runner.xcscheme` | `BuildableName = "NewDesk.app"` |
| `flutter/macos/Runner/Base.lproj/MainMenu.xib` | `customModule="NewDesk"`（Swift 模块名随 PRODUCT_NAME 变，不改会找不到 AppDelegate/MainFlutterWindow） |
| `flutter/macos/Runner/Info.plist` | 增加 `CFBundleDisplayName = $(PRODUCT_NAME)`；URL scheme 暂不改（见第 5 节） |
| `build.py` | `build_flutter_dmg` 拷 service 到 `NewDesk.app`；dmg 名（注释块里）和 sciter 版打包路径改为 NewDesk / `newdesk-<版本>.dmg` |
| `Cargo.toml` | `[package.metadata.bundle]` 的 `name = "NewDesk"`、`identifier = "cn.niuwancheng.newdesk"`（只影响 sciter 版 `cargo bundle`） |

可执行文件名随 PRODUCT_NAME 变为 `NewDesk.app/Contents/MacOS/NewDesk`。
`src/platform/privileges_scripts/*.plist|*.scpt` 不用改：安装、更新、卸载时都经过
`correct_app_name()`，把 `RustDesk`/`rustdesk` 替换成 `NewDesk`/`newdesk`，把 `com.carriez.rustdesk`
替换成实际 bundle id。所以 **App 必须放在 `/Applications/NewDesk.app`**（plist 里写死了这个路径）。

### Android

| 文件 | 改动 |
| --- | --- |
| `flutter/android/app/build.gradle` | `applicationId "cn.niuwancheng.newdesk"`；`namespace` 和 Kotlin 包名 `com.carriez.flutter_hbb` **不改**（JNI 符号 `Java_ffi_FFI_*`、`R` 类都依赖它） |
| `flutter/android/app/src/main/AndroidManifest.xml` | 应用 label `NewDesk`，无障碍服务 label `NewDesk Input`；`package` 属性和 `DEBUG_BOOT_COMPLETED` action 不改 |
| `res/values/strings.xml` | `app_name` 等三条文案 |
| `res/values/ic_launcher_background.xml` | 自适应图标背景 `#0a6cff` |
| `MainService.kt` / `BootReceiver.kt` | 通知标题、通知渠道名称/描述、开机 Toast 文案（通知渠道 id `RustDesk`、虚拟显示名 `RustDeskVD` 是内部标识，不改） |

### 其他用户可见文案

- `flutter/lib/desktop/widgets/tabbar_widget.dart`：Windows/Linux 标题栏里写死的 "RustDesk" 改为
  `bind.mainGetAppNameSync()`（macOS 上这段不显示）。
- `flutter/lib/mobile/pages/settings_page.dart`：「关于」里的 `rustdesk.com` 链接文字改为
  `Based on RustDesk · rustdesk.com`（保留致谢和来源链接）。
- 窗口标题、`GetMaterialApp.title`、托盘 tooltip、"About RustDesk" 等都来自 `APP_NAME` 或翻译，自动变成 NewDesk。

### 故意没改的 "RustDesk"

- AGPL 版权、许可声明、`PRODUCT_COPYRIGHT`、"Powered by RustDesk"（`powered_by_me`）致谢。
- crate 名 `rustdesk`、lib 名 `librustdesk`、`hbb_name`、`liblibrustdesk.dylib`：Flutter 按这些名字加载动态库。
- Kotlin 包名、Android `namespace`、Swift 插件名 `RustDeskPlugin`、MethodChannel `org.rustdesk.rustdesk/host`、
  `RustDeskMultiWindow` 等内部标识。
- 日志前缀、注释、测试数据。
- Windows/Linux 打包脚本（deb/rpm/PKGBUILD/MSI）里的名字：本次不处理。
- `flutter/lib/desktop/pages`、`flutter/lib/common/widgets` 下的界面代码由另一个任务处理，本次不碰，
  其中仍有：设置页「关于」的 rustdesk.com 官网/隐私链接（`desktop_setting_page.dart` 约 2666、2674 行）、
  首页更新卡片里的 rustdesk.com/download 和 GitHub releases 链接（`desktop_home_page.dart` 约 449、465 行，
  定制客户端下不显示）、安装页隐私链接（`install_page.dart` 约 236 行）、Linux 文档链接、
  `desktop/pages/connection_page.dart` 的 pricing 链接。

## 2. 内置服务器配置（编译期环境变量）

值不写进源码，`load_newdesk_config()` 用 `option_env!` 在**编译期**读取：

| 环境变量 | 写入的选项 | 示例 |
| --- | --- | --- |
| `NEWDESK_RENDEZVOUS` | `custom-rendezvous-server`（ID 服务器） | `desk.niuwancheng.cn` |
| `NEWDESK_RELAY` | `relay-server`（中继服务器） | `desk.niuwancheng.cn` |
| `NEWDESK_API` | `api-server` | `https://desk.niuwancheng.cn` |
| `NEWDESK_KEY` | `key`（hbbs 公钥） | 编译时注入，不要写进仓库 |

- 没设或为空的项不内置，行为与官方一致。
- 写入 `DEFAULT_SETTINGS`：用户仍可在「ID/中继服务器」里改；用户清空某项会回落到内置值；
  与内置值相同的选项不会写进配置文件。需要锁死不让改时再换成 `OVERWRITE_SETTINGS`。
- `get_api_server_`：`api-server` 取自 `Config::get_option`，会读到 `DEFAULT_SETTINGS` 里的内置值，
  不会走到 `https://admin.rustdesk.com`。只设 `NEWDESK_RENDEZVOUS` 不设 `NEWDESK_API` 时，会推导为
  `http://<rendezvous>:21114`。
- 环境变量要在执行 `cargo build`（`build.py` 会调用它；Android 是 cargo ndk）的那个 shell 里设置。
  rustc 会记录 `option_env!` 依赖的变量，改了值会触发重新编译。

示例：

```sh
export NEWDESK_RENDEZVOUS=desk.niuwancheng.cn
export NEWDESK_RELAY=desk.niuwancheng.cn
export NEWDESK_API=https://desk.niuwancheng.cn
export NEWDESK_KEY='<hbbs 公钥>'
python3 build.py --flutter
```

验证：编译后在设置的「ID/中继服务器」对话框里应看到这四项；或
`strings target/release/liblibrustdesk.dylib | grep desk.niuwancheng.cn`。

注意：使用非 `rustdesk.com` 的服务器时，RustDesk 默认关闭 UDP 打洞、IPv6 打洞和 WebRTC
（`common.rs` 的 `get_local_option`），可在设置里手动打开。审计（audit）和设备同步（sync）会发往内置 API。

## 3. 关闭官方更新检查

- `src/common.rs` 的 `do_check_software_update()` 开头：`is_custom_client()` 时清空更新地址并直接返回，
  不再请求 `https://api.rustdesk.com/version/latest`。所有更新路径都经过它：
  `check_software_update()`（GUI 启动检查）、`updater::check_update()`（Windows 自动更新、手动检查）、
  `updater::check_update_as_root()`（macOS root 自动更新）。
- 这些入口原本也已有定制客户端判断：`check_software_update()`、Flutter `checkUpdate()`（`common.dart`）
  不再注册更新事件；macOS `check_update_as_root()` 跳过；桌面设置隐藏「启动时检查更新」；
  首页更新卡片、移动端更新按钮在定制客户端下都不显示。
- macOS 的 `MainMenu.xib` 里没有「检查更新」菜单项，无需改动。

## 4. 图标

主图 `res/newdesk-icon.svg`：蓝底 `#0a6cff` 圆角方形，白色线条两块屏幕错位叠放，前屏右下有小圆点；
前屏外圈留一圈底色间隙，让两块屏分得开。重新生成：

```sh
node design/gen-icons.mjs
# 需要时指定依赖路径：
PLAYWRIGHT_MODULE=/path/to/playwright/index.mjs CHROMIUM_PATH=/path/to/chrome-headless-shell node design/gen-icons.mjs
# 额外输出预览图（不进仓库）：
PREVIEW_DIR=/tmp/newdesk-preview node design/gen-icons.mjs
```

脚本用 Playwright 渲染 SVG，用 `iconutil` 生成 icns；瓷砖小于 40px 时改用对齐像素网格的画法
（整数线宽，16px 去掉圆点），保证 16px 也能认出。透明底单色图用 SVG mask 镂空。

生成的文件：

| 文件 | 用途 |
| --- | --- |
| `res/newdesk-icon.svg`、`res/scalable.svg`、`flutter/assets/icon.svg` | 主图 / Linux 矢量图标 / Flutter 应用内图标（`loadIcon`），无 filter/style，flutter_svg 可渲染 |
| `flutter/macos/Runner/AppIcon.icns` | macOS App 图标，完整 16–1024 iconset；1024 画布内主体 824、四周留 100，64px 以上带轻微阴影 |
| `res/mac-icon.png` | macOS 1024 图（flutter_launcher_icons 源图） |
| `res/mac-tray-dark-x2.png`（60px）、`res/mac-tray-light-x2.png`（48px） | macOS 菜单栏模板图，黑色透明底（`tray.rs` 以 template 方式使用 dark-x2） |
| `res/icon.png`、`res/32x32.png`、`res/64x64.png`、`res/128x128.png`、`res/128x128@2x.png` | 通用图标（Linux 包、cargo bundle、launcher icons 源图） |
| `res/icon.ico`、`res/tray-icon.ico`、`flutter/windows/runner/resources/app_icon.ico` | Windows（PNG 内嵌 ICO，顺带保持一致） |
| `flutter/android/app/src/main/res/mipmap-*/ic_launcher.png`、`ic_launcher_round.png` | Android 旧式方形 / 圆形启动图标 |
| `.../mipmap-*/ic_launcher_foreground.png` | 自适应图标前景，透明底白色，在 66dp 安全区内；monochrome 层复用它 |
| `.../mipmap-*/ic_stat_logo.png` | 通知小图标，透明底白色 |

说明：本仓库的 macOS 工程没有 `Assets.xcassets/AppIcon.appiconset`，实际使用的是
`Runner/AppIcon.icns`（Info.plist 的 `CFBundleIconFile`），所以覆盖的是 icns。
`flutter/assets/icon.png` 不存在，`tray.rs` 才会回落到模板图；不要添加这个文件，否则菜单栏会出现彩色方块。
iOS、Web 图标未处理。

## 5. 和官方 RustDesk 同时安装

| 项目 | 官方 RustDesk | NewDesk |
| --- | --- | --- |
| macOS bundle id | `com.carriez.rustdesk` | `cn.niuwancheng.newdesk` |
| macOS App 路径 | `/Applications/RustDesk.app` | `/Applications/NewDesk.app` |
| macOS 配置目录 | `~/Library/Preferences/com.carriez.RustDesk/` | `~/Library/Preferences/com.carriez.NewDesk/` |
| macOS 日志 | `~/Library/Logs/RustDesk` | `~/Library/Logs/NewDesk` |
| IPC | `/tmp/RustDesk-<uid>`、`/tmp/RustDesk-service` | `/tmp/NewDesk-<uid>`、`/tmp/NewDesk-service` |
| LaunchAgent / LaunchDaemon | `com.carriez.RustDesk_server` / `_service` | `com.carriez.NewDesk_server` / `_service` |
| Android 包名 | `com.carriez.flutter_hbb` | `cn.niuwancheng.newdesk` |
| Android 配置 | 各自的应用私有目录 | 同左 |

两者配置、ID、密码、服务互不影响，可以同时运行。NewDesk 首次启动会生成新的设备 ID。
macOS 的录屏、辅助功能权限按 bundle id 记录，NewDesk 需要单独授权。

### URL scheme（暂时保留 `rustdesk://`，有已知问题）

`Info.plist` 的 `CFBundleURLSchemes` 和 `AndroidManifest.xml` 的 `android:scheme` 仍注册 `rustdesk`。
但代码里的链接前缀由 `get_uri_prefix()` 按程序名生成，已经变成 `newdesk://`：

- **NewDesk 自己的深链实际失效**：系统送来的 `rustdesk://…` 过不了 Flutter `onUrlSchemeReceived` /
  `handleUriLink` 的前缀判断，会被忽略；而 `newdesk://` 没有注册，系统不会交给 NewDesk。
- **两个都装时抢 scheme**：两者都声明 `rustdesk`，macOS LaunchServices / Android 选哪个不确定
  （Android 会弹选择框）。如果落到 NewDesk，链接会被忽略；官方 RustDesk 的深链也可能因此失效。

后续要启用深链时，把 Info.plist 和 AndroidManifest 里的 scheme 改为 `newdesk`
（与 `get_uri_prefix()` 一致），就既能用又不和官方冲突。

## 6. 仍会访问 rustdesk.com 的地方

| 位置 | 情况 |
| --- | --- |
| `hbb_common` `RENDEZVOUS_SERVERS = rs-ny.rustdesk.com`、`RS_PUB_KEY` | 只在没设 `NEWDESK_RENDEZVOUS` / `NEWDESK_KEY` 时使用 |
| `get_api_server_` 的 `https://admin.rustdesk.com` | 只在 API 和 rendezvous 都没设时使用 |
| `api.rustdesk.com/version/latest` | 已拦截（第 3 节） |
| 「Powered by RustDesk」点击打开 `https://rustdesk.com` | 用户主动点击，致谢保留 |
| 移动端「关于」、隐私声明链接 | 用户主动点击 |
| 桌面设置页、首页、安装页的官网/隐私/下载/文档链接 | 用户主动点击，界面代码由另一个任务处理 |
| `src/client.rs` 的 Linux 文档链接、sciter 旧界面（`src/ui/*.tis`） | 用户主动点击；sciter 界面不用于 Flutter 版 |
| WebRTC STUN（cloudflare、google 等，`hbb_common/src/webrtc.rs`） | 不是 rustdesk.com；只有开启 WebRTC 才用 |

## 7. 编译后需要验证

- macOS：App 名、Dock/访达图标、菜单栏模板图深浅色；`~/Library/Preferences/com.carriez.NewDesk/` 生成；
  安装服务后 `/Library/LaunchDaemons/com.carriez.NewDesk_service.plist` 内容正确、服务能启动；
  xib 的 `customModule="NewDesk"` 正确加载 AppDelegate（启动不黑屏）。
- 设置里 ID/中继/API/Key 显示内置值；能连上 `desk.niuwancheng.cn`；日志里没有对 api.rustdesk.com 的请求。
- Android：applicationId 变更后的签名、安装、无障碍服务、录屏权限、开机自启（`startServer` 路径）、
  自适应图标和单色主题图标。
