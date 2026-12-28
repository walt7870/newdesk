// NewDesk 自己的升级提示（不查 RustDesk 官方）。
//
// - 启动时和之后每 6 小时 `GET {api}/api/client-update?platform=...`，拿到服务器上安装包的构建号；
//   比本机构建号（pubspec 的 +N，见 [ndBuildNumber]）大就提示「有新版本」。
// - 点「更新」：`POST {api}/api/client-update`（Bearer 令牌）拿一次性安装命令 / 下载地址。
//   Mac：后台运行官网同一套一键安装（校验、覆盖、重启服务、重新打开；签名不变，系统授权保留）。
//   安卓：应用内合成并验证 APK，由系统安装。
//   没登录或接口不可用时，打开官网下载区。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

import '../utils/http_service.dart' as http;

const String _kNdDownloadPage = 'https://desk.niuwancheng.cn/#download';
const Duration _kCheckInterval = Duration(hours: 6);

enum NdUpdatePhase { idle, preparing, running, failed }

enum NdCheckPhase { idle, checking, checked, failed }

class NdUpdate {
  NdUpdate._();

  /// 服务器上更新的构建号；0 表示没有新版本（或还没查到）。
  static final latestBuild = 0.obs;
  static final checkPhase = NdCheckPhase.idle.obs;
  static DateTime? _lastCheck;
  static final phase = NdUpdatePhase.idle.obs;
  static final error = ''.obs;
  static Timer? _timer;
  static const _installer = MethodChannel('newdesk/update');
  static final status = ''.obs;

  static String get platform {
    if (isMacOS) return 'macos-arm64';
    if (isAndroid) return 'android-arm64';
    return '';
  }

  static int get currentBuild => int.tryParse(ndBuildNumber) ?? 0;

  /// 有新版本时显示的版本文字，如「1.5.5 (75)」。
  static String get latestLabel => '$version (${latestBuild.value})';

  static void start() {
    if (_timer != null || platform.isEmpty) return;
    if (isAndroid) {
      _installer.setMethodCallHandler((call) async {
        if (call.method == 'status') status.value = call.arguments as String;
      });
    }
    Timer(const Duration(seconds: 5), checkIfDue);
    _timer = Timer.periodic(_kCheckInterval, (_) => check());
  }

  static void checkIfDue() {
    final last = _lastCheck;
    final interval = checkPhase.value == NdCheckPhase.failed
        ? const Duration(seconds: 15)
        : const Duration(minutes: 5);
    if (last == null || DateTime.now().difference(last) >= interval) {
      unawaited(check());
    }
  }

  static Future<void> check() async {
    if (platform.isEmpty || checkPhase.value == NdCheckPhase.checking) return;
    final cur = currentBuild;
    if (cur <= 0) {
      checkPhase.value = NdCheckPhase.failed;
      return;
    }
    checkPhase.value = NdCheckPhase.checking;
    _lastCheck = DateTime.now();
    try {
      final api = await bind.mainGetApiServer();
      if (api.isEmpty) throw StateError('Missing update server');
      final r = await http
          .get(Uri.parse('$api/api/client-update?platform=$platform'));
      if (r.statusCode != 200) throw HttpException('HTTP ${r.statusCode}');
      final b = jsonDecode(r.body)['build'];
      if (b is! int || b <= 0) throw const FormatException('Invalid build');
      if (b != latestBuild.value && phase.value == NdUpdatePhase.idle) {
        status.value = '';
      }
      latestBuild.value = b > cur ? b : 0;
      checkPhase.value = NdCheckPhase.checked;
    } catch (e) {
      checkPhase.value = NdCheckPhase.failed;
      debugPrint('NewDesk update check failed: $e');
    }
  }

  /// 一键安装命令只接受这个形状，拼进 shell 前再核一遍，防止被注入别的命令。
  static final _cmdPattern =
      RegExp(r'^curl -fsSL https://[A-Za-z0-9.\-:]+/i/[0-9a-f]{32} \| bash$');

  static Future<void> apply() async {
    if (phase.value == NdUpdatePhase.preparing ||
        phase.value == NdUpdatePhase.running) {
      return;
    }
    status.value = '正在获取更新…';
    phase.value = NdUpdatePhase.preparing;
    error.value = '';
    try {
      final api = await bind.mainGetApiServer();
      final token = bind.mainGetLocalOption(key: 'access_token');
      if (api.isEmpty || token.isEmpty) {
        // 没登录拿不到一次性链接：去官网下载
        await _openDownloadPage();
        status.value = '';
        phase.value = NdUpdatePhase.idle;
        return;
      }
      final r = await http.post(Uri.parse('$api/api/client-update'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
          },
          body: jsonEncode({
            'platform': platform,
            if (isAndroid) 'from_build': currentBuild,
          }));
      if (r.statusCode == 401) {
        await _openDownloadPage();
        status.value = '';
        phase.value = NdUpdatePhase.idle;
        return;
      }
      if (r.statusCode != 200) {
        throw '服务器暂时不可用（HTTP ${r.statusCode}）';
      }
      final j = jsonDecode(r.body);
      if (isMacOS) {
        final cmd = (j['command'] ?? '').toString();
        if (!_cmdPattern.hasMatch(cmd)) throw '服务器返回的安装命令格式不对';
        final home = Platform.environment['HOME'] ?? '';
        final log = '$home/Library/Logs/NewDesk/update.log';
        // 脱离 NewDesk 运行：安装脚本会退出并重新打开 NewDesk
        await Process.start(
            '/bin/bash',
            [
              '-c',
              'mkdir -p "\$(dirname "\$1")"; { date; $cmd; } >>"\$1" 2>&1',
              'newdesk-update',
              log,
            ],
            mode: ProcessStartMode.detached);
        phase.value = NdUpdatePhase.running;
      } else if (isAndroid && j['sha256'] != null) {
        await _installer.invokeMethod<void>('update', r.body);
        status.value = '已校验安装包，请确认安装';
        phase.value = NdUpdatePhase.idle;
      } else {
        final url = (j['url'] ?? '').toString();
        final u = Uri.tryParse(url);
        if (u == null || u.scheme != 'https') throw '服务器返回的下载地址不对';
        if (!await launchUrl(u, mode: LaunchMode.externalApplication)) {
          throw '没能打开浏览器下载';
        }
        status.value = '';
        phase.value = NdUpdatePhase.idle;
      }
    } catch (e) {
      error.value = switch (e) {
        PlatformException() => e.message ?? '请稍后重试',
        _ when isAndroid => '暂时无法更新，请检查网络后重试',
        _ => e.toString(),
      };
      phase.value = NdUpdatePhase.failed;
    }
  }

  static Future<void> _openDownloadPage() async {
    await launchUrl(Uri.parse(_kNdDownloadPage),
        mode: LaunchMode.externalApplication);
  }
}
