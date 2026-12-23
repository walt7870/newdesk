// NewDesk：macOS 系统权限（屏幕录制 / 辅助功能 / 输入监控）的检测、修复与重启。
//
// macOS 按「签名身份」记录授权。旧版本（开发签名、ad-hoc 签名）留下的授权记录绑定的是旧签名，
// 系统设置里开关显示已打开，但对新版本不生效（tccd 日志：Failed to match existing code requirement）。
// 这里在签名身份变化后自动清掉未生效的旧记录，并给用户一个「重新授权」的手动入口。
import 'dart:io';

import 'package:flutter_hbb/models/platform_model.dart';

const kNdBundleId = 'cn.niuwancheng.newdesk';

class MacPerms {
  final bool screen;
  final bool accessibility;
  final bool input;
  const MacPerms(this.screen, this.accessibility, this.input);

  static MacPerms read() => MacPerms(
        bind.mainIsCanScreenRecording(prompt: false),
        bind.mainIsProcessTrusted(prompt: false),
        bind.mainIsCanInputMonitoring(prompt: false),
      );

  String get key => '$screen$accessibility$input';

  @override
  bool operator ==(Object other) => other is MacPerms && other.key == key;
  @override
  int get hashCode => key.hashCode;
}

/// NewDesk.app 的路径（…/NewDesk.app/Contents/MacOS/NewDesk 往上三级）。
String? macAppBundlePath() {
  final exe = Platform.resolvedExecutable;
  final i = exe.indexOf('.app/Contents/MacOS/');
  if (i < 0) return null;
  return exe.substring(0, i + 4);
}

Future<String?> _designatedRequirement(String app) async {
  try {
    final r = await Process.run('/usr/bin/codesign', ['-d', '-r-', app]);
    final out = '${r.stdout}\n${r.stderr}';
    for (final line in out.split('\n')) {
      final t = line.trim();
      if (t.startsWith('designated =>')) return t;
    }
  } catch (_) {}
  return null;
}

Future<void> _tccReset(List<String> services) async {
  for (final s in services) {
    try {
      await Process.run('/usr/bin/tccutil', ['reset', s, kNdBundleId]);
    } catch (_) {}
  }
}

File _markerFile() {
  final home = Platform.environment['HOME'] ?? '';
  return File('$home/Library/Application Support/$kNdBundleId/tcc-identity');
}

/// 启动时调用：签名身份和上次记录的不一样时，清掉还没生效的授权记录（已生效的不动）。
Future<void> macFixStaleGrantsOnStartup() async {
  if (!Platform.isMacOS) return;
  final app = macAppBundlePath();
  if (app == null) return;
  final dr = await _designatedRequirement(app);
  if (dr == null || dr.contains('cdhash')) return; // ad-hoc 签名每版都变，记了也没用
  final marker = _markerFile();
  String old = '';
  try {
    old = marker.existsSync() ? marker.readAsStringSync().trim() : '';
  } catch (_) {}
  if (old == dr) return;
  final p = MacPerms.read();
  final stale = <String>[
    if (!p.screen) 'ScreenCapture',
    if (!p.accessibility) ...['Accessibility', 'PostEvent'],
    if (!p.input) 'ListenEvent',
  ];
  await _tccReset(stale);
  try {
    marker.parent.createSync(recursive: true);
    marker.writeAsStringSync('$dr\n');
  } catch (_) {}
}

/// 「重新授权」：清掉 NewDesk 的全部相关授权记录，再重新向系统申请，让 NewDesk 重新出现在列表里。
Future<void> macResetAndRequestPermissions({required bool incoming}) async {
  await _tccReset(['ScreenCapture', 'Accessibility', 'PostEvent', 'ListenEvent']);
  await Future.delayed(const Duration(milliseconds: 300));
  if (incoming) {
    bind.mainIsCanScreenRecording(prompt: true);
    bind.mainIsProcessTrusted(prompt: true);
  }
}

Future<void> macOpenPrivacyPane(String anchor) async {
  await Process.run('/usr/bin/open',
      ['x-apple.systempreferences:com.apple.preference.security?$anchor']);
}

/// 「重新打开 NewDesk」：屏幕录制授权要重启进程才生效。连同后台服务进程一起重启。
Future<void> macRelaunch() async {
  final app = macAppBundlePath();
  if (app == null) return;
  await Process.start(
    '/bin/sh',
    [
      '-c',
      // 等主进程退出后再打开；后台服务（LaunchAgent 的 --server）由 launchd 自动拉起。
      'sleep 1; /usr/bin/pkill -f "\$1/Contents/MacOS/NewDesk --server"; '
          'for i in 1 2 3 4 5 6 7 8 9 10; do /usr/bin/pgrep -f "^\$1/Contents/MacOS/NewDesk\$" >/dev/null || break; sleep 0.5; done; '
          '/usr/bin/open -n "\$1"',
      'sh',
      app,
    ],
    mode: ProcessStartMode.detached,
  );
  exit(0);
}
