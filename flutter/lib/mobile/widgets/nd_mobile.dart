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
  final canvas = dark ? const Color(0xff111419) : const Color(0xfff4f6fa);
  final surface = dark ? const Color(0xff1e222a) : Colors.white;
  scheme = scheme.copyWith(
    surface: surface,
    surfaceContainerLow: surface,
    surfaceContainerHighest:
        dark ? const Color(0xff2a303b) : const Color(0xffedf1f7),
    onSurface: dark ? const Color(0xfff5f7fa) : const Color(0xff1b2129),
    onSurfaceVariant: dark ? const Color(0xffb4bdcb) : const Color(0xff606c7d),
    primaryContainer: dark ? const Color(0xff173664) : const Color(0xffeaf2ff),
    onPrimaryContainer:
        dark ? const Color(0xff93bdff) : const Color(0xff125ccb),
    outlineVariant: dark ? const Color(0xff373e49) : const Color(0xffe5e8ec),
  );
  final buttonShape =
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(13));
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: canvas,
    visualDensity: VisualDensity.standard,
    extensions: base.extensions.values,
    appBarTheme: AppBarTheme(
      backgroundColor: canvas,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.4),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 62,
      labelPadding: const EdgeInsets.only(bottom: 4),
      elevation: 0,
      backgroundColor: Colors.transparent,
      indicatorColor: Colors.transparent,
      iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
          size: 23,
          color: states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.onSurfaceVariant)),
      labelTextStyle: WidgetStateProperty.resolveWith((states) => TextStyle(
          fontSize: 11,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w600
              : FontWeight.w500,
          color: states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.onSurfaceVariant)),
    ),
    filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
            shape: buttonShape,
            minimumSize: const Size(64, 50),
            textStyle:
                const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
    outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
            shape: buttonShape, minimumSize: const Size(64, 48))),
    listTileTheme: ListTileThemeData(
        iconColor: scheme.onSurfaceVariant,
        horizontalTitleGap: 12,
        titleTextStyle: TextStyle(
            color: scheme.onSurface, fontWeight: FontWeight.w600, fontSize: 15),
        subtitleTextStyle: TextStyle(
            color: scheme.onSurfaceVariant, fontSize: 13, height: 1.45)),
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

/// Paired displays in the signed-out and screen-sharing views.
class NdDeviceArt extends StatelessWidget {
  final bool sharing;
  const NdDeviceArt({super.key, this.sharing = false});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget display(bool phone) {
      return Container(
        width: phone ? 47 : 132,
        height: phone ? 84 : 86,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(phone ? 11 : 9),
            color: const Color(0xff243556),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x27214693),
                  offset: Offset(0, 6),
                  blurRadius: 13)
            ]),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(phone ? 7 : 5),
          child: DecoratedBox(
            decoration: BoxDecoration(
                gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: phone
                        ? const [Color(0xff70ddff), Color(0xff2460e6)]
                        : const [
                            Color(0xff102d77),
                            Color(0xff0863f8),
                            Color(0xff68cfff)
                          ])),
            child: Stack(alignment: Alignment.center, children: [
              Positioned(
                  left: phone ? 10 : 38,
                  top: phone ? 28 : 24,
                  child: Transform.rotate(
                      angle: -.45,
                      child: Container(
                          width: 130,
                          height: 100,
                          decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: .16),
                              borderRadius: BorderRadius.circular(34))))),
              if (phone)
                const Positioned(
                    top: 3,
                    child: Icon(Icons.horizontal_rule_rounded,
                        size: 13, color: Color(0xff243556))),
              if (phone == sharing)
                Icon(
                    sharing
                        ? Icons.screen_share_outlined
                        : Icons.swap_horiz_rounded,
                    size: phone ? 23 : 38,
                    color: Colors.white),
            ]),
          ),
        ),
      );
    }

    return ExcludeSemantics(
        child: Center(
            child: SizedBox(
      width: 218,
      height: 142,
      child: Stack(alignment: Alignment.center, children: [
        Container(
            width: 210,
            height: 125,
            decoration: BoxDecoration(
                shape: BoxShape.circle, color: cs.primaryContainer)),
        Positioned(
            bottom: 14,
            left: 70,
            child: Container(
                width: 38, height: 22, color: const Color(0xff93a4bb))),
        Positioned(
            bottom: 12,
            left: 56,
            child: Container(
                width: 66,
                height: 5,
                decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    color: const Color(0xffc1cedd)))),
        Positioned(left: 23, bottom: 30, child: display(false)),
        Positioned(right: 25, bottom: 10, child: display(true)),
      ]),
    )));
  }
}
