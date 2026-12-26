// NewDesk in-session toolbar: shared building blocks for the redesigned
// desktop remote toolbar (labeled buttons, dividers, connection status chip).
// Only presentation lives here; session actions stay in remote_toolbar.dart.

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../common/shared_state.dart';
import '../../../models/model.dart';
import '../../../models/platform_model.dart';
import 'nd_style.dart';

/// Visual state of a toolbar button.
enum NdToolTone {
  /// Neutral: icon/label in secondary text color, subtle fill on hover.
  normal,

  /// On / open: primary tint (pinned, overlay visible, call connected).
  active,

  /// Destructive action (disconnect): danger text, danger tint on hover.
  danger,

  /// Ongoing state that needs attention (recording, call waiting).
  dangerActive,
}

/// Tells toolbar buttons whether they may show their text label.
/// Labels are hidden when the toolbar is docked on a vertical edge.
class NdToolbarLayout extends InheritedWidget {
  final bool showLabels;
  const NdToolbarLayout(
      {super.key, required this.showLabels, required super.child});

  static bool labelsOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<NdToolbarLayout>()
          ?.showLabels ??
      false;

  @override
  bool updateShouldNotify(NdToolbarLayout oldWidget) =>
      oldWidget.showLabels != showLabels;
}

const double kNdToolIconSize = 18;
const Color _kNdRelayLight = Color(0xFFD97A00);
const Color _kNdRelayDark = Color(0xFFFFB34D);

/// Icon + optional label face of a toolbar button. Hover/open state is owned
/// by the hosting button (MenuItemButton / SubmenuButton).
class NdToolFace extends StatelessWidget {
  final IconData icon;
  final String? label;
  final NdToolTone tone;
  final bool hover;
  final bool open;

  const NdToolFace({
    super.key,
    required this.icon,
    this.label,
    this.tone = NdToolTone.normal,
    this.hover = false,
    this.open = false,
  });

  @override
  Widget build(BuildContext context) {
    final c = NdPalette.of(context);
    final showLabel = label != null && NdToolbarLayout.labelsOf(context);
    final isDanger =
        tone == NdToolTone.danger || tone == NdToolTone.dangerActive;
    final isActive = tone == NdToolTone.active || open;

    final Color fg;
    if (isDanger) {
      fg = c.danger;
    } else if (isActive) {
      fg = c.p;
    } else {
      fg = hover ? c.t1 : c.t2;
    }

    Color bg = Colors.transparent;
    if (tone == NdToolTone.dangerActive) {
      bg = c.danger.withValues(alpha: hover ? 0.18 : 0.12);
    } else if (isDanger) {
      if (hover) bg = c.danger.withValues(alpha: 0.10);
    } else if (isActive) {
      bg = hover ? Color.alphaBlend(c.p.withValues(alpha: 0.08), c.ps) : c.ps;
    } else if (hover) {
      bg = c.t1.withValues(alpha: c.dark ? 0.10 : 0.06);
    }

    final iconWidget = Icon(icon, size: kNdToolIconSize, color: fg);
    final Widget content = showLabel
        ? Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              iconWidget,
              const SizedBox(height: 2),
              Text(
                label!,
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.15,
                  fontWeight: FontWeight.w500,
                  color: fg,
                ),
              ),
            ],
          )
        : iconWidget;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      constraints: showLabel
          ? const BoxConstraints(minWidth: 44, minHeight: 44, maxHeight: 44)
          : const BoxConstraints.tightFor(width: 34, height: 34),
      padding: showLabel
          ? const EdgeInsets.symmetric(horizontal: 7)
          : EdgeInsets.zero,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: content,
    );
  }
}

/// Thin separator between toolbar groups; orientation follows the toolbar.
class NdToolDivider extends StatelessWidget {
  final bool vertical;
  const NdToolDivider({super.key, required this.vertical});

  @override
  Widget build(BuildContext context) {
    final c = NdPalette.of(context);
    return vertical
        ? Container(
            width: 20,
            height: 1,
            margin: const EdgeInsets.symmetric(vertical: 4),
            color: c.line,
          )
        : Container(
            width: 1,
            height: 24,
            margin: const EdgeInsets.symmetric(horizontal: 4),
            color: c.line,
          );
  }
}

/// Connection status chip: direct/relay dot + text, lock when encrypted, and
/// the latest measured latency from the quality monitor (only when reported).
/// Tapping toggles inline quality measurements.
class NdConnStatusChip extends StatefulWidget {
  final String id;
  final FFI ffi;

  /// Toolbar docked on a vertical edge: compact form, no text.
  final bool vertical;

  const NdConnStatusChip({
    super.key,
    required this.id,
    required this.ffi,
    required this.vertical,
  });

  @override
  State<NdConnStatusChip> createState() => _NdConnStatusChipState();
}

class _NdConnStatusChipState extends State<NdConnStatusChip> {
  bool _hover = false;

  Future<void> _toggleQualityMonitor() async {
    final sessionId = widget.ffi.sessionId;
    // Same option and refresh as the 「显示质量监测」 toggle in the display menu.
    await bind.sessionToggleOption(
        sessionId: sessionId, value: 'show-quality-monitor');
    widget.ffi.qualityMonitorModel.checkShowQualityMonitor(sessionId);
  }

  @override
  Widget build(BuildContext context) {
    final tag = ConnectionTypeState.tag(widget.id);
    if (!Get.isRegistered<ConnectionType>(tag: tag)) {
      return const SizedBox.shrink();
    }
    final ct = ConnectionTypeState.find(widget.id);
    return Obx(() {
      // Read every observable before the validity check so Obx subscribes.
      final secureStr = ct.secure.value;
      final directStr = ct.direct.value;
      ct.stream_type.value;
      if (!ct.isValid()) return const SizedBox.shrink();
      final direct = directStr == ConnectionType.strDirect;
      final secure = secureStr == ConnectionType.strSecure;
      return ListenableBuilder(
        listenable: widget.ffi.qualityMonitorModel,
        builder: (context, _) => _buildChip(context, direct, secure),
      );
    });
  }

  Widget _buildChip(BuildContext context, bool direct, bool secure) {
    final c = NdPalette.of(context);
    final qm = widget.ffi.qualityMonitorModel;
    // Only show a latency the session actually measured (TestDelay).
    final parsedDelay = int.tryParse(qm.data.delay ?? '');
    final delay = (parsedDelay != null && parsedDelay > 0) ? parsedDelay : null;
    final shown = qm.show;
    final dotColor = direct ? c.ok : (c.dark ? _kNdRelayDark : _kNdRelayLight);
    final modeText = direct ? '直连' : '中转';
    final lockIcon = secure ? Icons.lock_rounded : Icons.lock_open_rounded;
    final lockColor = secure ? c.t3 : c.danger;

    final tip = StringBuffer(direct ? '直连：与对方设备点对点连接' : '中转：经服务器转发');
    tip.write(secure ? '\n连接已加密' : '\n连接未加密');
    if (delay != null) tip.write('\n延迟 $delay ms');
    final data = qm.data;
    if (shown) {
      if (data.fps != null) tip.write('\n帧率 ${data.fps} FPS');
      if (data.speed != null) tip.write('\n网速 ${data.speed}');
      if (data.targetBitrate != null) {
        tip.write('\n目标码率 ${data.targetBitrate} kbps');
      }
      if (data.codecFormat != null) tip.write('\n编码 ${data.codecFormat}');
      if (data.chroma != null) tip.write('\n色度采样 ${data.chroma}');
      if (qm.webrtcTransport != null) tip.write('\n传输 ${qm.webrtcTransport}');
    }
    tip.write(shown ? '\n点击隐藏连接质量' : '\n点击显示连接质量');

    final dot = Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
    );
    final textStyle = TextStyle(
      fontSize: 12,
      height: 1.2,
      fontWeight: FontWeight.w500,
      color: c.t1,
    );

    Widget metric(String text, double width) => SizedBox(
          width: width,
          child: Text(text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: textStyle.copyWith(
                color: c.t2,
                fontFeatures: const [FontFeature.tabularFigures()],
              )),
        );

    final Widget content = widget.vertical
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              dot,
              const SizedBox(height: 5),
              Icon(lockIcon, size: 13, color: lockColor),
            ],
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              dot,
              const SizedBox(width: 6),
              Text(modeText, style: textStyle),
              const SizedBox(width: 4),
              Icon(lockIcon, size: 13, color: lockColor),
              if (delay != null) metric('$delay ms', 55),
              if (shown && data.fps != null) metric('${data.fps} FPS', 58),
              if (shown && data.speed != null) metric(data.speed!, 90),
            ],
          );

    Color bg = Colors.transparent;
    if (shown) {
      bg = c.ps;
    } else if (_hover) {
      bg = c.t1.withValues(alpha: c.dark ? 0.10 : 0.06);
    }

    return Tooltip(
      message: tip.toString(),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _toggleQualityMonitor,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            constraints: widget.vertical
                ? const BoxConstraints(minWidth: 34, minHeight: 40)
                : const BoxConstraints(minHeight: 32),
            padding: widget.vertical
                ? const EdgeInsets.symmetric(vertical: 6)
                : const EdgeInsets.symmetric(horizontal: 10),
            margin: widget.vertical
                ? const EdgeInsets.symmetric(vertical: 2)
                : const EdgeInsets.symmetric(horizontal: 2),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(8),
            ),
            // Shrink-wrap both axes, including the bounded cross axis of
            // the toolbar scroll view, while centering in the minimum size.
            child: Center(widthFactor: 1, heightFactor: 1, child: content),
          ),
        ),
      ),
    );
  }
}
