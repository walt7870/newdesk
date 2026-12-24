// NewDesk 安卓端的 Material 3 主题与几个通用小部件。
//
// 全局主题 MyTheme.lightTheme/darkTheme 仍是 Material 2，并且桌面共用，所以这里不改它，
// 只在移动端页面外层用 [NdMobileTheme] 包一层 M3 主题（种子色与主色都是品牌色 #0A6CFF）。
// 由全局导航弹出的对话框仍沿用全局主题。

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/peer_model.dart';

ThemeData? _ndLight;
ThemeData? _ndDark;

ThemeData _buildNdMobileTheme(ThemeData base) {
  final dark = base.brightness == Brightness.dark;
  var scheme = ColorScheme.fromSeed(
      seedColor: MyTheme.accent, brightness: base.brightness);
  if (!dark) {
    // 浅色下主色直接用品牌色（白底对比度约 4.9:1）；深色用种子生成的浅蓝，保证对比度。
    scheme = scheme.copyWith(primary: MyTheme.accent, onPrimary: Colors.white);
  }
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    visualDensity: VisualDensity.standard,
    // 现有移动端组件会取这些扩展（颜色、标签栏），必须带上。
    extensions: base.extensions.values,
    appBarTheme: const AppBarTheme(centerTitle: false),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

/// The NewDesk mobile Material 3 theme for the current brightness.
ThemeData ndMobileTheme(BuildContext context) {
  final base = Theme.of(context);
  if (base.useMaterial3) return base; // already wrapped
  if (base.brightness == Brightness.dark) {
    return _ndDark ??= _buildNdMobileTheme(base);
  }
  return _ndLight ??= _buildNdMobileTheme(base);
}

/// The dark NewDesk mobile theme, used for controls drawn over the (always
/// dark) remote canvas.
ThemeData ndMobileDarkTheme() =>
    _ndDark ??= _buildNdMobileTheme(MyTheme.darkTheme);

/// Wraps [child] in the NewDesk mobile Material 3 theme.
class NdMobileTheme extends StatelessWidget {
  final Widget child;
  const NdMobileTheme({Key? key, required this.child}) : super(key: key);

  @override
  Widget build(BuildContext context) =>
      Theme(data: ndMobileTheme(context), child: child);
}

/// Display name of a peer: alias, then hostname, then the formatted ID.
String ndMobilePeerName(Peer p) {
  if (p.alias.trim().isNotEmpty) return p.alias.trim();
  if (p.hostname.trim().isNotEmpty) return p.hostname.trim();
  return formatID(p.id);
}

String ndMobilePlatformLabel(String platform) {
  switch (platform) {
    case kPeerPlatformWindows:
      return 'Windows';
    case kPeerPlatformMacOS:
      return 'macOS';
    case kPeerPlatformLinux:
      return 'Linux';
    case kPeerPlatformAndroid:
      return 'Android';
    default:
      return platform;
  }
}

IconData ndMobilePlatformIcon(String platform) {
  switch (platform) {
    case kPeerPlatformWindows:
      return Icons.window_rounded;
    case kPeerPlatformMacOS:
      return Icons.laptop_mac_rounded;
    case kPeerPlatformLinux:
      return Icons.terminal_rounded;
    case kPeerPlatformAndroid:
      return Icons.phone_android_rounded;
    default:
      return Icons.desktop_windows_outlined;
  }
}

/// Online state colors. The state is always also shown as text.
Color ndOnlineColor(bool online) =>
    online ? const Color(0xFF1E9E4A) : const Color(0xFF8A939D);

/// Section title in a list, M3 "title small" in the primary color.
class NdSectionHeader extends StatelessWidget {
  final String title;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;
  const NdSectionHeader(this.title,
      {Key? key,
      this.trailing,
      this.padding = const EdgeInsets.fromLTRB(16, 16, 8, 4)})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: padding,
      child: Row(children: [
        Expanded(
          child: Text(title,
              style: theme.textTheme.titleSmall
                  ?.copyWith(color: theme.colorScheme.primary)),
        ),
        if (trailing != null) trailing!,
      ]),
    );
  }
}

/// Empty / error / not-signed-in placeholder with an optional recovery action.
class NdStateView extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? text;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool error;
  final bool loading;
  const NdStateView({
    Key? key,
    required this.icon,
    required this.title,
    this.text,
    this.actionLabel,
    this.onAction,
    this.error = false,
    this.loading = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (loading)
            const SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(strokeWidth: 3))
          else
            Icon(icon, size: 40, color: error ? cs.error : cs.outline),
          const SizedBox(height: 16),
          Text(title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium
                  ?.copyWith(color: error ? cs.error : cs.onSurface)),
          if (text != null && text!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(text!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: cs.onSurfaceVariant)),
          ],
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 16),
            FilledButton.tonal(onPressed: onAction, child: Text(actionLabel!)),
          ],
        ],
      ),
    );
  }
}
