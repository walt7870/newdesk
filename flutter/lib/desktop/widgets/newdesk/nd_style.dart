// NewDesk desktop home: shared colors and small building blocks.
// Light values follow design/mockup2.html; dark values derive from the
// current Theme so the existing dark theme keeps working.

import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/material.dart';
import 'package:flutter_hbb/consts.dart';

class NdPalette {
  final bool dark;
  final Color canvas;
  final Color side;
  final Color sel;
  final Color line;
  final Color line2;
  final Color group;
  final Color t1;
  final Color t2;
  final Color t3;
  final Color p;
  final Color ps;
  final Color pt;
  final Color ok;
  final Color danger;
  final Color offIcon;

  const NdPalette._({
    required this.dark,
    required this.canvas,
    required this.side,
    required this.sel,
    required this.line,
    required this.line2,
    required this.group,
    required this.t1,
    required this.t2,
    required this.t3,
    required this.p,
    required this.ps,
    required this.pt,
    required this.ok,
    required this.danger,
    required this.offIcon,
  });

  static const _light = NdPalette._(
    dark: false,
    canvas: Color(0xFFFFFFFF),
    side: Color(0xFFF5F6F8),
    sel: Color(0xFFE6E9EE),
    line: Color(0xFFE5E8EC),
    line2: Color(0xFFD0D6DD),
    // macOS 分组表单（grouped form）的组底色：比白色画布略深一档。
    group: Color(0xFFF6F7F9),
    t1: Color(0xFF1B2129),
    t2: Color(0xFF4B5764),
    t3: Color(0xFF7A8591),
    p: Color(0xFF0A6CFF),
    ps: Color(0xFFEAF2FF),
    pt: Color(0xFF1C56B0),
    ok: Color(0xFF1FA84F),
    danger: Color(0xFFC2372B),
    offIcon: Color(0xFFB8C0C9),
  );

  static NdPalette of(BuildContext context) {
    final theme = Theme.of(context);
    if (theme.brightness != Brightness.dark) return _light;
    final t1 = theme.textTheme.titleLarge?.color ?? Colors.white;
    final canvas = theme.scaffoldBackgroundColor;
    final side = theme.colorScheme.background;
    return NdPalette._(
      dark: true,
      canvas: canvas,
      side: side,
      sel: Color.alphaBlend(Colors.white.withOpacity(0.08), side),
      line: theme.dividerColor,
      line2: Color.alphaBlend(Colors.white.withOpacity(0.18), canvas),
      group: Color.alphaBlend(Colors.white.withValues(alpha: 0.045), canvas),
      t1: t1,
      t2: t1.withOpacity(0.72),
      t3: t1.withOpacity(0.5),
      p: const Color(0xFF3D8BFF),
      ps: const Color(0xFF3D8BFF).withOpacity(0.18),
      pt: const Color(0xFF8AB8FF),
      ok: const Color(0xFF35C56A),
      danger: const Color(0xFFFF6B5E),
      offIcon: Color.alphaBlend(Colors.white.withOpacity(0.22), side),
    );
  }
}

const kNdMonoFamily = 'Menlo';
const kNdMonoFallback = ['SF Mono', 'Consolas', 'monospace'];

TextStyle ndMono(double size, Color color,
        {FontWeight weight = FontWeight.w600}) =>
    TextStyle(
      fontFamily: kNdMonoFamily,
      fontFamilyFallback: kNdMonoFallback,
      fontSize: size,
      fontWeight: weight,
      color: color,
      height: 1.2,
    );

enum NdButtonKind { primary, normal, danger }

/// Button following the `.btn` styles of the mockup.
class NdButton extends StatelessWidget {
  final String text;
  final VoidCallback? onPressed;
  final NdButtonKind kind;
  final double height;
  final double fontSize;
  final bool block;
  final IconData? icon;
  final bool busy;

  const NdButton({
    Key? key,
    required this.text,
    required this.onPressed,
    this.kind = NdButtonKind.normal,
    this.height = 32,
    this.fontSize = 13,
    this.block = false,
    this.icon,
    this.busy = false,
  }) : super(key: key);

  const NdButton.small({
    Key? key,
    required this.text,
    required this.onPressed,
    this.kind = NdButtonKind.normal,
    this.block = false,
    this.icon,
    this.busy = false,
  })  : height = 26,
        fontSize = 12,
        super(key: key);

  @override
  Widget build(BuildContext context) {
    final c = NdPalette.of(context);
    final enabled = onPressed != null;
    final Color bg;
    final Color fg;
    final Color border;
    switch (kind) {
      case NdButtonKind.primary:
        bg = c.p;
        fg = Colors.white;
        border = c.p;
        break;
      case NdButtonKind.danger:
        bg = c.canvas;
        fg = c.danger;
        border = c.line2;
        break;
      case NdButtonKind.normal:
        bg = c.canvas;
        fg = c.t1;
        border = c.line2;
        break;
    }
    final radius = BorderRadius.circular(height <= 28 ? 6 : 7);
    final content = Row(
      mainAxisSize: block ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (busy)
          SizedBox(
            width: fontSize,
            height: fontSize,
            child: CircularProgressIndicator(strokeWidth: 2, color: fg),
          ).marginOnlyRight(8)
        else if (icon != null)
          Icon(icon, size: fontSize + 2, color: fg).marginOnlyRight(6),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: fontSize, fontWeight: FontWeight.w500, color: fg),
          ),
        ),
      ],
    );
    return Opacity(
      opacity: enabled || busy ? 1 : 0.55,
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
            borderRadius: radius, side: BorderSide(color: border)),
        child: InkWell(
          borderRadius: radius,
          onTap: onPressed,
          child: Container(
            height: height,
            padding: EdgeInsets.symmetric(horizontal: height <= 28 ? 10 : 14),
            child: content,
          ),
        ),
      ),
    );
  }
}

extension _MarginRight on Widget {
  Widget marginOnlyRight(double v) =>
      Padding(padding: EdgeInsets.only(right: v), child: this);
}

/// Bordered box (`.box` in the mockup).
class NdBox extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  const NdBox(
      {Key? key, required this.child, this.padding = const EdgeInsets.all(20)})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    final c = NdPalette.of(context);
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: c.canvas,
        border: Border.all(color: c.line),
        borderRadius: BorderRadius.circular(12),
      ),
      child: child,
    );
  }
}

/// Short platform label for display.
String ndPlatformLabel(String platform) {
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

IconData ndPlatformIcon(String platform) {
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

Color ndPlatformColor(String platform) {
  switch (platform) {
    case kPeerPlatformWindows:
      return const Color(0xFF0EA5E9);
    case kPeerPlatformMacOS:
      return const Color(0xFF3B82F6);
    case kPeerPlatformLinux:
      return const Color(0xFF8B5CF6);
    case kPeerPlatformAndroid:
      return const Color(0xFF22A35A);
    default:
      return const Color(0xFF6B7280);
  }
}

/// Rounded square with a platform glyph (`.os` in the mockup).
class NdOsBadge extends StatelessWidget {
  final String platform;
  final bool online;
  final double size;
  const NdOsBadge(
      {Key? key, required this.platform, required this.online, this.size = 24})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    final c = NdPalette.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: online ? ndPlatformColor(platform) : c.offIcon,
        borderRadius: BorderRadius.circular(size * 0.27),
      ),
      child:
          Icon(ndPlatformIcon(platform), size: size * 0.6, color: Colors.white),
    );
  }
}

/// Square colored icon used for the "远程协助" entries.
class NdSquareIcon extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;
  const NdSquareIcon(
      {Key? key, required this.icon, required this.color, this.size = 24})
      : super(key: key);

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
            color: color, borderRadius: BorderRadius.circular(size * 0.27)),
        child: Icon(icon, size: size * 0.6, color: Colors.white),
      );
}

/// Persistent inline error with an optional retry action.
class NdErrorText extends StatelessWidget {
  final String message;
  final String actionText;
  final VoidCallback? onAction;
  final bool compact;
  const NdErrorText(
      {Key? key,
      required this.message,
      this.actionText = '重试',
      this.onAction,
      this.compact = false})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    final c = NdPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2, right: 6),
              child: Icon(Icons.error_outline,
                  size: compact ? 14 : 16, color: c.danger),
            ),
            Expanded(
              child: Text(message,
                  style:
                      TextStyle(fontSize: compact ? 12 : 13, color: c.danger)),
            ),
          ],
        ),
        if (onAction != null)
          Padding(
            padding: EdgeInsets.only(top: compact ? 8 : 12),
            child: NdButton.small(text: actionText, onPressed: onAction),
          ),
      ],
    );
  }
}

/// macOS 风格的小号开关（系统设置里的 toggle 尺寸，约 36×22）。
/// 用 Flutter 自带的 CupertinoSwitch，不引入新依赖；Windows/Linux 同样可用。
class NdSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;
  const NdSwitch({Key? key, required this.value, required this.onChanged})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    final c = NdPalette.of(context);
    return SizedBox(
      width: 36,
      height: 22,
      child: FittedBox(
        fit: BoxFit.contain,
        child: CupertinoSwitch(
          value: value,
          onChanged: onChanged,
          activeTrackColor: c.p,
          inactiveTrackColor: c.dark
              ? Colors.white.withValues(alpha: 0.16)
              : const Color(0xFFDADDE2),
        ),
      ),
    );
  }
}
